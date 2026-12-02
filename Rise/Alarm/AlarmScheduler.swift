import ActivityKit
@preconcurrency import AlarmKit
import Foundation
import SwiftUI
import os

struct RiseMetadata: AlarmMetadata {
    var configID: UUID?
    var mission: MissionKind
    var isBackup: Bool
}

/// The only place that talks to AlarmKit.
///
/// Everything is pushed to the system up front: the app never runs in the background
/// and never plays audio. iOS rings the alarms itself, even if the app is killed.
@MainActor
enum AlarmScheduler {
    /// Test alarms armed this run, each under its own identity: one test's late cancellation
    /// can only ever withdraw itself.
    private(set) static var liveTests: Set<UUID> = []
    private static let log = Logger(subsystem: "dev.nikitavoitik.rise", category: "scheduler")
    private static var manager: AlarmManager { .shared }
    private static var tail: Task<Void, Never>?

    // MARK: Authorization

    static var authorization: AlarmManager.AuthorizationState { manager.authorizationState }

    @discardableResult
    static func requestAuthorization() async -> Bool {
        switch manager.authorizationState {
        case .authorized: return true
        case .denied: return false
        case .notDetermined:
            return (try? await manager.requestAuthorization()) == .authorized
        @unknown default: return false
        }
    }

    // MARK: Sync

    /// Bring AlarmKit in line with the stored configs. Serialized so overlapping
    /// calls (app launch + intent) don't race.
    static func sync(now: @escaping @Sendable () -> Date = { Date() }) async {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            await performSync(store: .shared, now: now())
        }
        tail = task
        await task.value
    }

    /// AlarmKit holds a limited number of alarms per app (around 64, not published).
    /// Rise stays well under it and spreads what's left over the backup chains.
    static let alarmBudget = 50

    private enum Job {
        case main(AlarmConfig)
        case check(id: UUID, date: Date, config: AlarmConfig)
        case backup(id: UUID, date: Date, config: AlarmConfig, number: Int, total: Int?, afterCheck: Bool)
        var id: UUID {
            switch self {
            case .main(let c): c.id
            case .check(let id, _, _), .backup(let id, _, _, _, _, _): id
            }
        }
    }

    private static func performSync(store: AlarmStore, now: Date) async {
        guard manager.authorizationState == .authorized else { return }
        let live: [UUID: Alarm]
        do {
            live = Dictionary(try manager.alarms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        } catch {
            log.error("Reading alarms failed: \(error.localizedDescription)")
            return
        }
        func isAlerting(_ id: UUID) -> Bool { live[id]?.state == .alerting }

        var state = store.state

        // Lapsed checks restart mission one; spent chains move aside, still open; stale ones are logged.
        state.settle(now: now)

        // Quick alarms disappear once they've rung and been dealt with.
        let snapshot = state
        state.configs.removeAll { c in
            c.isQuick && (c.oneShotDate ?? .distantPast) <= now
                && snapshot.sessions[c.id].map { $0.isActive(at: now) || $0.isCheckPending(at: now) } != true
                && snapshot.morning(for: c.id, at: now) == nil   // an unfinished Nap keeps its chain
        }
        let configIDs = Set(state.configs.map(\.id))

        // Forget alarms of deleted configs.
        for (configID, _) in state.scheduledMain where !configIDs.contains(configID) {
            cancel(configID)
            state.scheduledMain[configID] = nil
        }
        for (configID, backups) in state.scheduledBackups where !configIDs.contains(configID) {
            backups.keys.forEach(cancel)
            state.scheduledBackups[configID] = nil
        }
        for configID in state.sessions.keys where !configIDs.contains(configID) {
            state.sessions[configID] = nil
        }

        var jobs: [Job] = []
        var mains = 0

        // Pass 1: main alarms and this morning's session per config.
        for index in state.configs.indices {
            var config = state.configs[index]
            let existing = state.sessions[config.id]

            // A one-shot alarm switches itself off once its session (and wake-up check) is over.
            if config.enabled, !config.repeats, let date = config.oneShotDate, date <= now,
               existing.map({ $0.isActive(at: now) || $0.isCheckPending(at: now) }) != true {
                config.enabled = false
                state.configs[index] = config
            }

            let wantsMain = config.enabled && (config.repeats || (config.oneShotDate ?? .distantPast) > now)
            if wantsMain {
                mains += 1
                if (state.scheduledMain[config.id] != config.mainSignature || live[config.id] == nil), !isAlerting(config.id) {
                    cancel(config.id)
                    state.scheduledMain[config.id] = nil
                    jobs.append(.main(config))
                }
            } else if state.scheduledMain[config.id] != nil, !isAlerting(config.id) {
                cancel(config.id)
                state.scheduledMain[config.id] = nil
            }

            state.sessions[config.id] = WakePlanner.plan(config: config, existing: existing, now: now)
        }

        // Pass 2: share the remaining AlarmKit budget between the backup chains.
        let pendingChecks = state.sessions.values.filter { $0.isCheckPending(at: now) }.count
        let wants = state.configs.compactMap { config -> (id: UUID, at: Date, want: Int)? in
            guard let session = state.sessions[config.id] else { return nil }
            return (config.id, session.backupsStart, WakePlanner.wantedBackups(session, now: now))
        }
        let allowance = WakePlanner.allocate(budget: alarmBudget - mains - pendingChecks, wants: wants)

        for config in state.configs {
            let session = state.sessions[config.id]
            var desired = session.map {
                WakePlanner.desiredBackups(configID: config.id, session: $0, now: now, limit: allowance[config.id] ?? 0)
            } ?? [:]
            let checkID = WakePlanner.checkID(configID: config.id)
            if let session, session.isCheckPending(at: now) {
                desired[checkID] = session.occurrence
            }
            var current = state.scheduledBackups[config.id] ?? [:]

            for (id, date) in current where desired[id] != date {
                if isAlerting(id) && session?.isActive(at: now) == true { continue }
                cancel(id)
                current[id] = nil
                if date > now, let i = session?.index(of: date) { state.sessions[config.id]?.armed[i] = nil }
            }
            for (id, date) in desired where current[id] != date || live[id] == nil {
                cancel(id)
                current[id] = nil
                if id == checkID {
                    jobs.append(.check(id: id, date: date, config: config))
                } else if let session {
                    let number = Int((date.timeIntervalSince(session.backupsStart) / max(session.interval, 1)).rounded()) + 1
                    jobs.append(.backup(id: id, date: date, config: config, number: number,
                                        total: session.count, afterCheck: session.phase == .check))
                }
            }
            state.scheduledBackups[config.id] = current.isEmpty ? nil : current
        }

        // Hand everything to AlarmKit at once instead of one round trip per alarm.
        let results = await withTaskGroup(of: (UUID, Bool).self) { group in
            for job in jobs {
                group.addTask { @MainActor in (job.id, await submit(job)) }
            }
            var done: [UUID: Bool] = [:]
            for await (id, ok) in group { done[id] = ok }
            return done
        }
        for job in jobs where results[job.id] == true {
            switch job {
            case .main(let config):
                state.scheduledMain[config.id] = config.mainSignature
            case .check(let id, let date, let config):
                state.scheduledBackups[config.id, default: [:]][id] = date
            case .backup(let id, let date, let config, _, _, _):
                state.scheduledBackups[config.id, default: [:]][id] = date
                // Only what AlarmKit accepted can ring: the chain remembers it by index.
                if let session = state.sessions[config.id], let i = session.index(of: date) {
                    state.sessions[config.id]?.armed[i] = date
                }
            }
        }

        // Anything AlarmKit still holds that we don't know about (e.g. after a
        // crash mid-sync) gets removed, unless it is ringing right now.
        let known = Set(state.scheduledMain.keys)
            .union(state.scheduledBackups.values.flatMap(\.keys))
            .union(liveTests)
        for (id, alarm) in live where !known.contains(id) && alarm.state != .alerting {
            cancel(id)
        }

        store.mutate { $0 = state }
    }

    // MARK: Missions

    /// The alarm's "Mission" button, opening the app while it rings, or the in-app
    /// banner. Shows the mission immediately; rescheduling happens behind it.
    static func beginMission(configID: UUID?) {
        let store = AlarmStore.shared
        guard let configID, let config = store.config(id: configID) else {
            present(PendingMission(configID: nil, steps: [MissionStep(kind: .math)]))
            return
        }
        let now = Date()
        store.settle(now: now)
        let session = store.state.morning(for: configID, at: now)

        if let session, session.acceptsConfirmation(at: now) {
            if store.pendingMission?.configID != configID || store.pendingMission?.isCheck != true {
                present(PendingMission(configID: configID, steps: [], isCheck: true))
            }
            return
        }
        // Already on screen (the app opened and the intent fired): keep its progress.
        if let current = store.pendingMission, current.configID == configID, !current.preview, !current.isCheck {
            // nothing to present
        } else {
            present(PendingMission(configID: configID, steps: config.missionSteps,
                                   startAt: session?.progress?.solved ?? 0))
        }
        // The appointments stay exactly where they were placed: opening the mission only notes when
        // the morning was first opened.
        store.mutate { st in st.updateMorning(configID, at: now) { if $0.startedAt == nil { $0.startedAt = now } } }
    }

    /// "Ring in 20 minutes": a one-shot alarm that removes itself afterwards.
    /// Uses the missions and backups of your next regular alarm, so it's as hard to ignore.
    @discardableResult
    static func addQuickAlarm(minutes: Int, now: Date = Date()) async -> AlarmConfig {
        let store = AlarmStore.shared
        let date = now.addingTimeInterval(TimeInterval(minutes * 60))
        var config = AlarmConfig()
        if let template = store.configs.first(where: { $0.enabled && !$0.isQuick }) {
            config.missions = template.missions.filter { $0.kind != .scan && $0.kind != .photo }
            if config.missions.isEmpty { config.missions = [MissionStep(kind: .math)] }
            config.backupsUntilDone = template.backupsUntilDone
            config.backupCount = template.backupCount
            config.backupIntervalMinutes = template.backupIntervalMinutes
        }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        config.hour = parts.hour ?? 0
        config.minute = parts.minute ?? 0
        config.weekdays = []
        config.oneShotDate = date
        config.label = "Quick · \(minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min")"
        config.isQuick = true
        store.upsert(config)
        await sync()
        return config
    }

    /// One mission of a chain is done: remember it (the backups keep their appointments).
    /// Bound to its layer: releasing layer 1 twice (a double tap) advances once.
    @discardableResult
    static func missionStepDone(configID: UUID?, layer: Int) -> Bool {
        let store = AlarmStore.shared
        guard let configID else { return true }
        let now = Date()
        var advanced = false
        store.mutate { advanced = $0.advance(configID, from: layer, at: now) }
        return advanced
    }

    /// Older callers pass the number of layers solved so far.
    static func missionStepDone(configID: UUID?, completed: Int) {
        missionStepDone(configID: configID, layer: completed - 1)
    }

    /// Present without the slide-up: at 7 a.m. the mission should just be there.
    static func present(_ mission: PendingMission?) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { AlarmStore.shared.pendingMission = mission }
    }

    /// Missions solved (or the wake-up check confirmed): silence everything for this
    /// morning, arm the wake-up check if there is one, and arm the next morning.
    /// Pass `clearPending: false` to keep the mission screen up (for its finale);
    /// the caller then clears `pendingMission` itself.
    static func completeMission(configID: UUID?, testID: UUID? = nil, clearPending: Bool = true, escaped: Bool = false, touch: CGPoint? = nil, print: TouchPrint? = nil) async {
        let store = AlarmStore.shared
        if clearPending { store.pendingMission = nil }
        guard let configID else {
            if let test = testID { cancelTestAlarm(id: test) }
            return
        }
        try? manager.stop(id: configID)
        for id in Array(store.state.scheduledBackups[configID]?.keys ?? [UUID: Date]().keys) {
            try? manager.stop(id: id)
            cancel(id)
        }
        let now = Date()
        store.mutate { state in
            Self.complete(&state, configID: configID, now: now, escaped: escaped, touch: touch, print: print)
        }
        await sync()
    }

    /// The pure part of finishing a morning (testable): records what happened, arms the wake-up
    /// check the finale promises (after a ringing, silent or restarted attempt alike) and
    /// releases the rest of the chain.
    static func complete(_ state: inout PersistedState, configID: UUID, now: Date, escaped: Bool, touch: CGPoint? = nil, print: TouchPrint? = nil) {
        state.settle(now: now)
        guard let config = state.configs.first(where: { $0.id == configID }) else {
            state.scheduledBackups[configID] = nil
            return
        }
        let ringing = state.sessions[configID].flatMap { $0.isActive(at: now) || $0.checkLapsed(at: now) ? $0 : nil }
        let silent = state.unfinished[configID].flatMap { $0.isUnfinished(at: now) ? $0 : nil }
        guard let session = ringing ?? silent else {
            state.scheduledBackups[configID] = nil
            return
        }
        var armedCheck = false
        defer {
            if ringing != nil, !armedCheck {
                state.sessions[configID]?.completed = true
                state.sessions[configID]?.progress = nil
            }
            state.unfinished[configID] = nil
            state.scheduledBackups[configID] = nil
        }
        let check = escaped ? nil : WakePlanner.checkSession(for: config, completedAt: now)
        func armCheck() {
            guard let check else { return }
            state.sessions[configID] = check
            armedCheck = true
        }
        switch session.phase {
        case .mission where session.attempt > 0:
            // The restarted chain after a missed check: its rings and end join the same morning.
            for m in PersistedState.ringMarks(session, at: now) { state.mark(configID: configID, m) }
            state.mark(configID: configID, WakeMark(kind: escaped ? .emergency : .restartDone, at: now, attempt: session.attempt))
            if let i = state.history.lastIndex(where: { $0.configID == configID }) {
                if escaped { state.history[i].outcome = .escaped; state.history[i].doneAt = now }
                state.history[i].checkMinutes = check == nil ? state.history[i].checkMinutes : config.wakeCheckMinutes
            }
            armCheck()
            if armedCheck { state.sessions[configID]?.attempt = session.attempt }
        case .mission:
            var record = WakeRecord(configID: configID, label: config.displayLabel, missions: config.missionSteps,
                                    ringAt: session.occurrence, startedAt: session.startedAt ?? now, doneAt: now,
                                    backupsRung: session.armedPassed(at: now).count, outcome: escaped ? .escaped : .done,
                                    checkMinutes: check == nil ? 0 : config.wakeCheckMinutes)
            record.marks = PersistedState.ringMarks(session, at: now)
                + (escaped ? [WakeMark(kind: .emergency, at: now, attempt: 0)] : [])
            state.record(record)
            armCheck()
        case .check:
            if escaped {
                // An emergency during the check cancels the occurrence and cuts its history at the stop.
                state.mark(configID: configID, WakeMark(kind: .checkRang, at: session.occurrence, attempt: session.attempt))
                state.mark(configID: configID, WakeMark(kind: .emergency, at: now, attempt: session.attempt))
                if let i = state.history.lastIndex(where: { $0.configID == configID }) {
                    state.history[i].outcome = .escaped
                    state.history[i].check = nil
                    state.history[i].checkMinutes = 0
                    state.history[i].doneAt = now
                }
            } else if session.acceptsConfirmation(at: now) {
                state.recordCheck(configID: configID, .passed, checkAt: session.occurrence, at: now)
                if let i = state.history.lastIndex(where: { $0.configID == configID }),
                   let k = state.history[i].marks?.lastIndex(where: { $0.kind == .checkPassed }) {
                    if let touch {
                        state.history[i].marks?[k].x = touch.x
                        state.history[i].marks?[k].y = touch.y
                    }
                    state.history[i].marks?[k].print = print
                }
            }
        }
    }

    // MARK: Observed rings

    /// A ring Rise can identify (the alarm's own Mission/Stop action, or an alert seen in the
    /// foreground): kept on its chain with the time it rang.
    static func noteRing(alarmID: UUID, at now: Date = Date()) {
        let store = AlarmStore.shared
        store.mutate { Self.noteRing(&$0, alarmID: alarmID, at: now) }
    }

    static func noteRing(_ state: inout PersistedState, alarmID: UUID, at now: Date) {
        for (configID, backups) in state.scheduledBackups {
            guard let date = backups[alarmID], date <= now.addingTimeInterval(1) else { continue }
            for apply in [true, false] {
                // The ringing chain, or one that has since gone quiet.
                if apply, var s = state.sessions[configID], let i = s.index(of: date), s.armed[i] != nil {
                    if s.observed[i] == nil { s.observed[i] = date; state.sessions[configID] = s }
                    return
                }
                if !apply, var s = state.unfinished[configID], let i = s.index(of: date), s.armed[i] != nil {
                    if s.observed[i] == nil { s.observed[i] = date; state.unfinished[configID] = s }
                    return
                }
            }
        }
    }

    /// While Rise is in the foreground, alerts it can see are kept as observed rings.
    static func observeAlerts() async {
        for await alarms in manager.alarmUpdates {
            for alarm in alarms where alarm.state == .alerting { noteRing(alarmID: alarm.id) }
        }
    }

    // MARK: Test

    static func scheduleTestAlarm(id: UUID, in seconds: TimeInterval = 10) async throws {
        liveTests.insert(id)
        let snapshot = FoilTestChain.snapshot(id: id)
        let configuration = AlarmManager.AlarmConfiguration<RiseMetadata>.alarm(
            schedule: .fixed(Date().addingTimeInterval(seconds)),
            attributes: attributes(title: "Rise test · \(snapshot?.displayLabel ?? "chain")", button: "Mission",
                                   mission: snapshot?.mission ?? .math, configID: nil, isBackup: false),
            stopIntent: StopAlarmIntent(alarmID: id.uuidString),
            secondaryIntent: StartMissionIntent(alarmID: id.uuidString, configID: "test:" + id.uuidString),
            sound: .default
        )
        do {
            _ = try await manager.schedule(id: id, configuration: configuration)
        } catch {
            liveTests.remove(id)
            throw error
        }
    }

    /// Withdraws one pending test alarm (the visible cancel during its ten seconds). Only ever that one.
    static func cancelTestAlarm(id: UUID) {
        guard liveTests.contains(id) else { return }
        try? manager.stop(id: id)
        cancel(id)
        liveTests.remove(id)
    }

    /// The test alarm's Mission button: its own frozen chain.
    static func beginTest(id: UUID) {
        let steps = FoilTestChain.snapshot(id: id)?.missionSteps ?? FoilTestChain.load()
        present(PendingMission(configID: nil, steps: steps, testID: id))
    }

    // MARK: AlarmKit plumbing

    private static func submit(_ job: Job) async -> Bool {
        switch job {
        case .main(let config):
            let schedule: Alarm.Schedule
            if config.repeats {
                schedule = .relative(.init(
                    time: .init(hour: config.hour, minute: config.minute),
                    repeats: .weekly(config.weekdays.sorted().map(\.localeWeekday))
                ))
            } else if let date = config.oneShotDate {
                schedule = .fixed(date)
            } else {
                return false
            }
            return await submit(id: config.id, schedule: schedule, title: config.displayLabel,
                                button: config.mission == .none ? "I'm up" : "Mission",
                                mission: config.mission, config: config, isBackup: false)
        case .check(let id, let date, let config):
            return await submit(id: id, schedule: .fixed(date), title: "Wake-up check: still up?",
                                button: "I'm up", mission: .none, config: config, isBackup: true)
        case .backup(let id, let date, let config, let number, let total, let afterCheck):
            let count = total.map { "\(number)/\($0)" } ?? "#\(number)"
            let title = afterCheck ? "Missed the wake-up check (\(count))" : "Still in bed? (\(count))"
            return await submit(id: id, schedule: .fixed(date), title: title,
                                button: config.mission == .none ? "I'm up" : "Mission",
                                mission: config.mission, config: config, isBackup: true)
        }
    }

    private static func submit(id: UUID, schedule: Alarm.Schedule, title: String, button: String,
                               mission: MissionKind, config: AlarmConfig, isBackup: Bool) async -> Bool {
        let configuration = AlarmManager.AlarmConfiguration<RiseMetadata>.alarm(
            schedule: schedule,
            attributes: attributes(title: title, button: button, mission: mission, configID: config.id, isBackup: isBackup),
            stopIntent: StopAlarmIntent(alarmID: id.uuidString),
            secondaryIntent: StartMissionIntent(alarmID: id.uuidString, configID: config.id.uuidString),
            sound: .default
        )
        do {
            _ = try await manager.schedule(id: id, configuration: configuration)
            return true
        } catch {
            log.error("Scheduling \(id) failed: \(String(describing: error))")
            return false
        }
    }

    private static func attributes(title: String, button text: String, mission: MissionKind, configID: UUID?, isBackup: Bool) -> AlarmAttributes<RiseMetadata> {
        let button = AlarmButton(
            text: LocalizedStringResource(stringLiteral: text),
            textColor: .white,
            systemImageName: mission.systemImage
        )
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: title),
            secondaryButton: button,
            secondaryButtonBehavior: .custom
        )
        return AlarmAttributes(
            presentation: AlarmPresentation(alert: alert),
            metadata: RiseMetadata(configID: configID, mission: mission, isBackup: isBackup),
            tintColor: Color(red: 1, green: 0.408, blue: 0.22) // Palette.signal (light)
        )
    }

    private static func cancel(_ id: UUID) {
        try? manager.cancel(id: id)
    }
}
