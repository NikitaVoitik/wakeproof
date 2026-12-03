import ActivityKit
@preconcurrency import AlarmKit
import Foundation
import SwiftUI
import os

struct RiseMetadata: AlarmMetadata {
    var configID: UUID?
    var mission: MissionKind
    var isBackup: Bool
    /// A test alarm (either design's Test) of `configID`'s alarm: opens its frozen chain, records nothing.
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
        case deadline(id: UUID, date: Date, config: AlarmConfig)
        case backup(id: UUID, date: Date, config: AlarmConfig, number: Int, total: Int?, afterCheck: Bool)
        var id: UUID {
            switch self {
            case .main(let c): c.id
            case .check(let id, _, _), .deadline(let id, _, _), .backup(let id, _, _, _, _, _): id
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

        // The clock first, synchronously, on the stored state itself: lapsed checks restart
        // mission one, spent chains move aside (still open).
        store.settle(now: now)
        let base = store.state
        var state = base
        // Spent Naps go, rung one-offs switch off, and each alarm's morning is planned.
        state.reconcile(now: now)
        // Only what AlarmKit actually holds counts as armed from here on.
        state.dropStaleReceipts(live: Set(live.keys), now: now)
        let configIDs = Set(state.configs.map(\.id))
        // An erased alarm whose morning is still open keeps ringing its chain as it rang, until
        // that morning is finished or stopped.
        let orphans = state.openOrphans(now: now)
        let chainConfigs = state.configs + orphans
        let chainIDs = configIDs.union(orphans.map(\.id))

        // Forget alarms of deleted configs.
        for (configID, _) in state.scheduledMain where !configIDs.contains(configID) {
            cancel(configID)
            state.scheduledMain[configID] = nil
        }
        for (configID, backups) in state.scheduledBackups where !chainIDs.contains(configID) {
            backups.keys.forEach(cancel)
            state.scheduledBackups[configID] = nil
        }

        var jobs: [Job] = []
        var mains = 0

        // Pass 1: main alarms.
        for config in state.configs {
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
        }

        // Pass 2: share the remaining AlarmKit budget between the backup chains. A promised
        // check takes two (the check and its deadline) before any backup.
        let pendingChecks = state.sessions.values.filter { $0.holdsCheckAppointments(at: now) }.count * 2
        let wants = chainConfigs.compactMap { config -> (id: UUID, at: Date, want: Int)? in
            guard let session = state.sessions[config.id] else { return nil }
            return (config.id, session.backupsStart, WakePlanner.wantedBackups(session, now: now))
        }
        let allowance = WakePlanner.allocate(budget: alarmBudget - mains - pendingChecks, wants: wants)

        for config in chainConfigs {
            let session = state.sessions[config.id]
            var desired = session.map {
                WakePlanner.desiredBackups(configID: config.id, session: $0, now: now, limit: allowance[config.id] ?? 0)
            } ?? [:]
            let checkID = WakePlanner.checkID(configID: config.id)
            let deadlineID = WakePlanner.deadlineID(configID: config.id)
            if let session {
                // Armed before Rise leaves and kept through the answer window: the check, the
                // missed-check deadline (the fresh attempt's first ring) and that attempt's
                // configured backups (above). A foreground sync while the check rings never drops
                // the deadline.
                for (id, date) in WakePlanner.checkAppointments(session, configID: config.id, now: now) { desired[id] = date }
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
                } else if id == deadlineID {
                    jobs.append(.deadline(id: id, date: date, config: config))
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
            case .check(let id, let date, let config), .deadline(let id, let date, let config):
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

        // Merged into the state as it is now (the person may have solved, finished or edited
        // while AlarmKit answered), never written over it.
        var current = store.state
        let stale = PersistedState.mergeSync(&current, base: base, planned: state)
        stale.forEach(cancel)
        current.settle(now: Date())
        store.mutate { $0 = current }
    }

    // MARK: Missions

    /// Opening Rise, the alarm's "Mission" button, Resume, the week's crease: settles the clock
    /// synchronously, then shows the open morning (bound to its occurrence and attempt).
    /// Rescheduling happens behind it.
    static func beginMission(configID: UUID?, morning: MorningKey? = nil) {
        let store = AlarmStore.shared
        let now = Date()
        store.settle(now: now)
        guard let entry = store.state.entry(configID: configID, morning: morning, at: now) else {
            if configID == nil, morning == nil { present(PendingMission(configID: nil, steps: [MissionStep(kind: .math)])) }
            return
        }
        // Already on screen (the app opened and the intent fired): keep it.
        if let current = store.pendingMission, current.morning == entry.morning, current.isCheck == entry.isCheck, !current.preview {
            // nothing to present
        } else {
            present(entry)
        }
        // The appointments stay exactly where they were placed: opening the mission only notes when
        // the morning was first opened.
        if let key = entry.morning, !entry.isCheck {
            store.mutate { st in st.updateMorning(key, at: now) { if $0.startedAt == nil { $0.startedAt = now } } }
        }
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
    /// Bound to its morning and layer: releasing layer 1 twice (a double tap) advances once.
    @discardableResult
    static func missionStepDone(configID: UUID?, layer: Int, morning: MorningKey? = nil) -> Bool {
        let store = AlarmStore.shared
        guard let configID else { return true }
        let now = Date()
        guard let key = morning ?? store.boundMorning(for: configID, now: now) else { return false }
        var advanced = false
        store.mutate { advanced = $0.advance(key, from: layer, at: now) }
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

    /// Missions solved (or the wake-up check confirmed, or the emergency stop held): silence
    /// that morning, arm the wake-up check if there is one, and arm the next morning.
    /// Bound to `morning` (default: the one on screen, else the alarm's open morning): a stale
    /// screen or strip can't finish a different occurrence or attempt.
    /// Pass `clearPending: false` to keep the mission screen up (for its finale);
    /// the caller then clears `pendingMission` itself.
    static func completeMission(configID: UUID?, testID: UUID? = nil, morning: MorningKey? = nil, clearPending: Bool = true,
                                escaped: Bool = false, touch: CGPoint? = nil, print: TouchPrint? = nil) async {
        let store = AlarmStore.shared
        let key = configID.flatMap { morning ?? store.boundMorning(for: $0) }
        if clearPending { store.pendingMission = nil }
        guard let configID else {
            finishTest(id: testID, store: store, clearPending: false)
            return
        }
        let now = Date()
        store.settle(now: now)
        // Only the ringing chain's own alarms are silenced (never another morning's).
        if let ringing = store.state.sessions[configID], !ringing.completed, key == nil || ringing.key(configID) == key {
            try? manager.stop(id: configID)
            for id in Array(store.state.scheduledBackups[configID]?.keys ?? [UUID: Date]().keys) {
                try? manager.stop(id: id)
                cancel(id)
            }
        }
        let photosBefore = store.state.photosInUse
        store.mutate { state in
            Self.complete(&state, configID: configID, morning: key, now: now, escaped: escaped, touch: touch, print: print)
        }
        // The morning's held reference photos go once nothing needs them any more.
        for p in photosBefore.subtracting(store.state.photosInUse) { PhotoStore.delete(p) }
        await sync()
    }

    /// The pure part of finishing a morning (testable): records what happened on that morning
    /// and attempt, arms the wake-up check the finale promises (after a ringing, silent or
    /// restarted attempt alike) and releases the rest of that chain. Returns whether it acted.
    @discardableResult
    static func complete(_ state: inout PersistedState, configID: UUID, morning key: MorningKey? = nil, now: Date,
                         escaped: Bool, touch: CGPoint? = nil, print: TouchPrint? = nil) -> Bool {
        state.settle(now: now)
        // An open morning, or a promised check that has not rung yet (its stop cancels it).
        let target = key.map { state.morning($0, at: now) ?? state.pendingCheck($0, at: now) }
            ?? state.morning(for: configID, at: now)
            ?? state.sessions[configID].flatMap { $0.isCheckPending(at: now) ? $0 : nil }
        guard let session = target, let config = state.heldConfig(configID, session) else { return false }
        let skey = session.key(configID)
        let ringing = state.sessions[configID].map { $0.key(configID) == skey && !$0.completed } ?? false
        let morningAt = session.morningAt
        let attempt = session.attempt

        // Release this morning (and only this one).
        if ringing {
            state.sessions[configID]?.completed = true
            state.sessions[configID]?.progress = nil
            state.scheduledBackups[configID] = nil
        }
        if var list = state.unfinished[configID] {
            list.removeAll { $0.key(configID) == skey }
            state.unfinished[configID] = list.isEmpty ? nil : list
        }

        // A promised check, unless another of this alarm's mornings is ringing right now.
        let otherRinging = !ringing && (state.sessions[configID].map { !$0.completed && ($0.isActive(at: now) || $0.isCheckPending(at: now)) } ?? false)
        let wantsCheck = !escaped && session.phase == .mission && !otherRinging
        var check = wantsCheck ? WakePlanner.checkSession(for: config, completedAt: now) : nil
        check?.origin = morningAt
        check?.held = config
        check?.attempt = attempt

        let finish = WakeMark(kind: escaped ? .emergency : .finished, at: now, attempt: attempt, print: escaped ? nil : print)
        switch session.phase {
        case .mission:
            let rings = PersistedState.ringMarks(session, at: now)
            let joined = attempt == 0 ? nil : state.recordIndex(configID: configID, morningAt: morningAt)
            if joined == nil {
                var record = WakeRecord(configID: configID, label: config.displayLabel, missions: config.missionSteps,
                                        ringAt: morningAt, startedAt: session.startedAt ?? now, doneAt: now,
                                        backupsRung: session.observed.count, outcome: escaped ? .escaped : .done,
                                        checkMinutes: check == nil ? 0 : config.wakeCheckMinutes)
                record.marks = rings + [finish]
                record.eveningPrint = config.touchPrint
                record.backupsUnknown = rings.filter { $0.kind == .armed }.count
                state.record(record)
            } else {
                // A restarted attempt: its rings and its end join the same morning's record.
                var marks = rings + [finish]
                if !escaped { marks.append(WakeMark(kind: .restartDone, at: now, attempt: attempt)) }
                for m in marks { state.mark(configID: configID, morningAt: morningAt, m) }
                if let i = state.recordIndex(configID: configID, morningAt: morningAt) {
                    state.history[i].backupsRung += session.observed.count
                    state.history[i].backupsUnknown = (state.history[i].backupsUnknown ?? 0) + rings.filter { $0.kind == .armed }.count
                    if escaped { state.history[i].outcome = .escaped; state.history[i].doneAt = now }
                    if check != nil { state.history[i].checkMinutes = config.wakeCheckMinutes }
                }
            }
            if let check { state.sessions[configID] = check }
        case .check:
            if escaped {
                // An emergency during the check (or before it rings) cancels the occurrence and cuts
                // its history at the stop. The check is marked as rung only if its time had come.
                if session.occurrence <= now {
                    state.mark(configID: configID, morningAt: morningAt, WakeMark(kind: .checkRang, at: session.occurrence, attempt: attempt))
                }
                state.mark(configID: configID, morningAt: morningAt, finish)
                if let i = state.recordIndex(configID: configID, morningAt: morningAt) {
                    state.history[i].outcome = .escaped
                    state.history[i].check = nil
                    state.history[i].checkMinutes = 0
                    state.history[i].doneAt = now
                }
            } else if session.acceptsConfirmation(at: now) {
                state.recordCheck(configID: configID, morningAt: morningAt, attempt: attempt, .passed, checkAt: session.occurrence, at: now)
                if let i = state.recordIndex(configID: configID, morningAt: morningAt),
                   let k = state.history[i].marks?.lastIndex(where: { $0.kind == .checkPassed }) {
                    if let touch {
                        state.history[i].marks?[k].x = touch.x
                        state.history[i].marks?[k].y = touch.y
                    }
                    state.history[i].marks?[k].print = print
                }
            }
        }
        return true
    }

    // MARK: Observed rings

    /// A ring Rise can identify (the alarm's own Mission/Stop action, or an alert seen in the
    /// foreground): kept on its chain with when Rise saw it and how.
    static func noteRing(alarmID: UUID, at now: Date = Date(), evidence: RingEvidence = .alerting) {
        let store = AlarmStore.shared
        store.mutate { Self.noteRing(&$0, alarmID: alarmID, at: now, evidence: evidence) }
    }

    static func noteRing(_ state: inout PersistedState, alarmID: UUID, at now: Date, evidence: RingEvidence = .alerting) {
        for (configID, backups) in state.scheduledBackups {
            guard let date = backups[alarmID], date <= now.addingTimeInterval(1) else { continue }
            // The ringing chain (or its check's), or one that has since gone quiet.
            var candidates: [WakeSession] = []
            if let s = state.sessions[configID] { candidates.append(s) }
            candidates += state.unfinished[configID] ?? []
            for s in candidates {
                guard let i = s.index(of: date), s.armed[i] != nil, s.observed[i] == nil else { continue }
                // The appointment stays `date`; what Rise knows is that it saw it now.
                state.updateMorning(s.key(configID), at: now) { $0.observed[i] = now; $0.evidence[i] = evidence }
                return
            }
        }
    }

    /// While Rise is in the foreground, alerts it can see are kept as observed rings.
    static func observeAlerts() async {
        for await alarms in manager.alarmUpdates {
            for alarm in alarms where alarm.state == .alerting { noteRing(alarmID: alarm.id, evidence: .alerting) }
        }
    }

    // MARK: Test

    /// Each test request under its own identity, and what became of it.
    private(set) static var testLedger = TestAlarmLedger()
    /// Test alarms armed (or arming) this run.
    static var liveTests: Set<UUID> { testLedger.live }

    /// Either design's Test: freezes `config` (its chain, an independent copy of its photos, its
    /// codes and phrase) under a new request identity, then arms that test's alarm. The alarm's
    /// real schedule, backups and history are never touched. `nil` rings a generic test (the
    /// default chain). Returns the test's identity, to withdraw it (`withdrawTest`).
    @discardableResult
    static func scheduleTestAlarm(for config: AlarmConfig?, id: UUID = UUID(), in seconds: TimeInterval = 10) async throws -> UUID {
        if let config { FoilTestChain.saveSnapshot(config, id: id) }
        try await scheduleTestAlarm(id: id, in: seconds)
        return id
    }

    /// Arms test `id`, whose alarm was already frozen under that identity (`FoilTestChain`).
    static func scheduleTestAlarm(id: UUID, in seconds: TimeInterval = 10) async throws {
        testLedger.begin(id)
        let request = testAlarmRequest(for: FoilTestChain.snapshot(id: id))
        let configuration = AlarmManager.AlarmConfiguration<RiseMetadata>.alarm(
            schedule: .fixed(Date().addingTimeInterval(seconds)),
            attributes: attributes(title: request.title, button: request.button, metadata: request.metadata),
            stopIntent: StopAlarmIntent(alarmID: id.uuidString),
            secondaryIntent: StartMissionIntent(alarmID: id.uuidString, configID: "test:" + id.uuidString, isTest: true),
            sound: .default
        )
        do {
            _ = try await manager.schedule(id: id, configuration: configuration)
        } catch {
            testLedger.failed(id)
            throw error
        }
        // Withdrawn while AlarmKit was still answering: the late acceptance is cancelled now.
        if testLedger.accepted(id) == .withdraw {
            try? manager.stop(id: id)
            cancel(id)
            throw CancellationError()
        }
    }

    /// Withdraws one test alarm (the visible cancel during its ten seconds). Only ever that one,
    /// and it stays withdrawn even if AlarmKit accepts it afterwards.
    static func cancelTestAlarm(id: UUID) {
        guard testLedger.withdraw(id) else { return }
        try? manager.stop(id: id)
        cancel(id)
    }

    /// Withdraws a test before it rings and forgets its frozen alarm (and photo copies).
    static func withdrawTest(id: UUID) {
        cancelTestAlarm(id: id)
        FoilTestChain.discard(id: id)
    }

    /// The test alarm's Mission button (or a simulated test): its own frozen chain, bound to no
    /// morning (`configID` nil), so nothing it does can reach a real occurrence.
    static func beginTest(id: UUID, store: AlarmStore = .shared, defaults: UserDefaults = .standard) {
        let mission = testMission(id: id, defaults: defaults)
        if store === AlarmStore.shared { present(mission) } else { store.pendingMission = mission }
    }

    /// What a test opens: the frozen alarm's chain (an empty chain is its Dawn Gate / hold), or
    /// the default chain when nothing was frozen under `id`.
    static func testMission(id: UUID, defaults: UserDefaults = .standard) -> PendingMission {
        let steps = FoilTestChain.snapshot(id: id, defaults: defaults)?.missionSteps ?? FoilTestChain.load(defaults: defaults)
        return PendingMission(configID: nil, steps: steps, testID: id)
    }

    /// A test run is solved (or escaped): silence that test's alarm and nothing else (it may be
    /// from before a relaunch, so it is stopped whatever this run's ledger knows). Its frozen
    /// alarm goes once its finale closes.
    static func finishTest(id: UUID?, store: AlarmStore = .shared, clearPending: Bool = true) {
        if clearPending { store.pendingMission = nil }
        guard let id else { return }
        testLedger.withdraw(id)
        try? manager.stop(id: id)
        cancel(id)
        store.testFinished(id)
    }

    /// What the system shows for a test alarm (pure, for tests).
    static func testAlarmRequest(for config: AlarmConfig?) -> (title: String, button: String, metadata: RiseMetadata) {
        guard let config else {
            return ("Rise test alarm", "Mission", RiseMetadata(configID: nil, mission: .math, isBackup: false, isTest: true))
        }
        return ("Test · \(config.displayLabel)", config.mission == .none ? "I'm up" : "Mission",
                RiseMetadata(configID: config.id, mission: config.mission, isBackup: false, isTest: true))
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
        case .deadline(let id, let date, let config):
            return await submit(id: id, schedule: .fixed(date), title: "Missed the wake-up check · mission one again",
                                button: config.mission == .none ? "I'm up" : "Mission",
                                mission: config.mission, config: config, isBackup: true)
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
