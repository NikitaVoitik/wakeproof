import ActivityKit
@preconcurrency import AlarmKit
import Foundation
import SwiftUI
import os

struct RiseMetadata: AlarmMetadata {
    var configID: UUID?
    var mission: MissionKind
    var isBackup: Bool
    /// A "TEST 10s" run of `configID`'s alarm: opens its real chain, records nothing.
    var isTest: Bool = false

    init(configID: UUID?, mission: MissionKind, isBackup: Bool, isTest: Bool = false) {
        self.configID = configID
        self.mission = mission
        self.isBackup = isBackup
        self.isTest = isTest
    }

    private enum CodingKeys: String, CodingKey { case configID, mission, isBackup, isTest }

    /// Alarms scheduled by older builds have no `isTest`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configID = try c.decodeIfPresent(UUID.self, forKey: .configID)
        mission = try c.decode(MissionKind.self, forKey: .mission)
        isBackup = try c.decodeIfPresent(Bool.self, forKey: .isBackup) ?? false
        isTest = try c.decodeIfPresent(Bool.self, forKey: .isTest) ?? false
    }
}

/// The only place that talks to AlarmKit.
///
/// Everything is pushed to the system up front: the app never runs in the background
/// and never plays audio. iOS rings the alarms itself, even if the app is killed.
@MainActor
enum AlarmScheduler {
    static let testAlarmID = UUID(uuidString: "00000000-0000-4000-8000-0000000007E5")!
    /// Warm optical amber (#F0A442), the chamber's candle light.
    static let tint = Color(red: 0xF0 / 255, green: 0xA4 / 255, blue: 0x42 / 255)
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

        // Mornings that ended without the missions being done go in the history.
        for config in state.configs {
            guard let s = state.sessions[config.id], !s.completed, s.occurrence <= now,
                  !s.isActive(at: now), !s.isCheckPending(at: now) else { continue }
            switch s.phase {
            case .mission:
                state.record(WakeRecord(configID: config.id, label: config.displayLabel, missions: config.missionSteps,
                                        ringAt: s.occurrence, startedAt: s.startedAt, doneAt: nil,
                                        backupsRung: s.totalRung(at: s.end), outcome: .unfinished))
            case .check:
                state.recordCheck(configID: config.id, .missed)
            }
            state.sessions[config.id]?.completed = true
        }

        // Quick alarms disappear once they've rung and been dealt with.
        state.configs.removeAll { c in
            c.isQuick && (c.oneShotDate ?? .distantPast) <= now
                && state.sessions[c.id].map { $0.isActive(at: now) || $0.isCheckPending(at: now) } != true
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
            case .check(let id, let date, let config), .backup(let id, let date, let config, _, _, _):
                state.scheduledBackups[config.id, default: [:]][id] = date
            }
        }

        // Anything AlarmKit still holds that we don't know about (e.g. after a
        // crash mid-sync) gets removed, unless it is ringing right now.
        let known = Set(state.scheduledMain.keys)
            .union(state.scheduledBackups.values.flatMap(\.keys))
            .union([testAlarmID])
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
            present(testMission(for: nil))
            return
        }
        let now = Date()
        let session = store.session(for: configID).flatMap { $0.isActive(at: now) ? $0 : nil }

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
                                   startAt: store.missionProgress[configID] ?? 0))
        }
        if let session {
            store.mutate { $0.sessions[configID] = WakePlanner.deferForMission(session, now: now) }
            Task { await sync() }
        }
    }

    /// The test alarm's "Mission" button: that alarm's real chain (or its Dawn
    /// Gate), as a test run. Touches no session, backup or history.
    static func beginTestMission(configID: UUID?, store: AlarmStore = .shared) {
        let mission = testMission(for: configID.flatMap(store.config(id:)))
        if store === AlarmStore.shared { present(mission) } else { store.pendingMission = mission }
    }

    /// What a test alarm opens: the alarm's own chain, or a generic Math mission
    /// when it isn't tied to (or no longer has) a stored alarm.
    static func testMission(for config: AlarmConfig?) -> PendingMission {
        guard let config else { return PendingMission(configID: nil, steps: [MissionStep(kind: .math)], isTest: true) }
        return PendingMission(configID: config.id, steps: config.missionSteps, isTest: true)
    }

    /// A test run is solved (or escaped): silence the test alarm and nothing else.
    static func finishTestMission(store: AlarmStore = .shared, clearPending: Bool = true) {
        if clearPending { store.pendingMission = nil }
        try? manager.stop(id: testAlarmID)
        cancel(testAlarmID)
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

    /// One mission of a chain is done: remember it and give the next one fresh time.
    static func missionStepDone(configID: UUID?, completed: Int) {
        let store = AlarmStore.shared
        guard let configID else { return }
        store.missionProgress[configID] = completed
        let now = Date()
        if let session = store.session(for: configID), session.isActive(at: now) {
            store.mutate { $0.sessions[configID] = WakePlanner.deferForMission(session, now: now) }
            Task { await sync() }
        }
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
    static func completeMission(configID: UUID?, clearPending: Bool = true, escaped: Bool = false) async {
        let store = AlarmStore.shared
        if clearPending { store.pendingMission = nil }
        guard let configID else {
            try? manager.stop(id: testAlarmID)
            return
        }
        try? manager.stop(id: configID)
        for id in Array(store.state.scheduledBackups[configID]?.keys ?? [UUID: Date]().keys) {
            try? manager.stop(id: id)
            cancel(id)
        }
        store.missionProgress[configID] = nil
        let now = Date()
        store.mutate { state in
            let session = state.sessions[configID]
            let config = state.configs.first(where: { $0.id == configID })
            if let session, let config, session.isActive(at: now) {
                switch session.phase {
                case .mission:
                    let check = escaped ? nil : WakePlanner.checkSession(for: config, completedAt: now)
                    state.record(WakeRecord(configID: configID, label: config.displayLabel, missions: config.missionSteps,
                                            ringAt: session.occurrence, startedAt: session.startedAt ?? now, doneAt: now,
                                            backupsRung: session.totalRung(at: now), outcome: escaped ? .escaped : .done,
                                            checkMinutes: check == nil ? 0 : config.wakeCheckMinutes))
                    if let check {
                        state.sessions[configID] = check
                        state.scheduledBackups[configID] = nil
                        return
                    }
                case .check:
                    state.recordCheck(configID: configID, session.acceptsConfirmation(at: now) && !escaped ? .passed : .missed)
                }
            }
            state.sessions[configID]?.completed = true
            state.scheduledBackups[configID] = nil
        }
        await sync()
    }

    // MARK: Test

    /// "TEST 10s": ring this alarm `seconds` from now with its real label, mission
    /// button and config, tagged as a test. The test uses its own AlarmKit ID, so
    /// the alarm's real schedule and backups are left alone, and solving it
    /// records nothing (see `beginTestMission`). `nil` rings a generic test alarm.
    static func scheduleTestAlarm(for config: AlarmConfig?, in seconds: TimeInterval = 10, now: Date = Date()) async throws {
        cancel(testAlarmID)
        let request = testAlarmRequest(for: config)
        let configuration = AlarmManager.AlarmConfiguration<RiseMetadata>.alarm(
            schedule: .fixed(now.addingTimeInterval(seconds)),
            attributes: attributes(title: request.title, button: request.button, metadata: request.metadata),
            stopIntent: StopAlarmIntent(alarmID: testAlarmID.uuidString),
            secondaryIntent: StartMissionIntent(alarmID: testAlarmID.uuidString, configID: config?.id.uuidString ?? "", isTest: true),
            sound: .default
        )
        _ = try await manager.schedule(id: testAlarmID, configuration: configuration)
    }

    @available(*, deprecated, message: "Test the alarm you're on: scheduleTestAlarm(for:in:).")
    static func scheduleTestAlarm(in seconds: TimeInterval = 10) async throws {
        try await scheduleTestAlarm(for: nil, in: seconds)
    }

    /// What the system shows for a test alarm (pure, for tests).
    static func testAlarmRequest(for config: AlarmConfig?) -> (title: String, button: String, metadata: RiseMetadata) {
        guard let config else {
            return ("Rise test alarm", "Mission", RiseMetadata(configID: nil, mission: .math, isBackup: false, isTest: true))
        }
        return ("Test · \(config.displayLabel)", config.mission == .none ? "I'm up" : "Mission",
                RiseMetadata(configID: config.id, mission: config.mission, isBackup: false, isTest: true))
    }

    /// Abort a pending test alarm before it rings.
    static func cancelTestAlarm() {
        cancel(testAlarmID)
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
            attributes: attributes(title: title, button: button,
                                   metadata: RiseMetadata(configID: config.id, mission: mission, isBackup: isBackup)),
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

    private static func attributes(title: String, button text: String, metadata: RiseMetadata) -> AlarmAttributes<RiseMetadata> {
        let button = AlarmButton(
            text: LocalizedStringResource(stringLiteral: text),
            textColor: .white,
            systemImageName: metadata.mission.systemImage
        )
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: title),
            secondaryButton: button,
            secondaryButtonBehavior: .custom
        )
        return AlarmAttributes(
            presentation: AlarmPresentation(alert: alert),
            metadata: metadata,
            tintColor: tint
        )
    }

    private static func cancel(_ id: UUID) {
        try? manager.cancel(id: id)
    }
}
