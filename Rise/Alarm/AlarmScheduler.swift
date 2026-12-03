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
        /// `morning`: the check this appointment was armed for, carried by its system action.
        case check(id: UUID, date: Date, config: AlarmConfig, morning: MorningKey?)
        case deadline(id: UUID, date: Date, config: AlarmConfig, morning: MorningKey?)
        case backup(id: UUID, date: Date, config: AlarmConfig, number: Int, total: Int?, afterCheck: Bool)
        var id: UUID {
            switch self {
            case .main(let c): c.id
            case .check(let id, _, _, _), .deadline(let id, _, _, _), .backup(let id, _, _, _, _, _): id
            }
        }
    }

    private static func performSync(store: AlarmStore, now: Date) async {
        guard manager.authorizationState == .authorized else {
            // Nothing can be armed: the finale says so instead of waiting on an answer.
            store.mutate { noteArmingProblem(&$0, .denied) }
            return
        }
        let live: [UUID: Alarm]
        do {
            live = Dictionary(try manager.alarms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        } catch {
            log.error("Reading alarms failed: \(error.localizedDescription)")
            store.mutate {
                noteArmingProblem(&$0, .unverified)
                noteMainUnverified(&$0, now: now)
            }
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
                    jobs.append(.check(id: id, date: date, config: config, morning: session?.key(config.id)))
                } else if id == deadlineID {
                    jobs.append(.deadline(id: id, date: date, config: config, morning: session?.key(config.id)))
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
        // Each main ring's answer, kept apart from "couldn't be read": a refusal only when AlarmKit gave one.
        for case .main(let config) in jobs {
            state.mainArming[config.id] = results[config.id] == true ? nil : .refused
        }
        for job in jobs where results[job.id] == true {
            switch job {
            case .main(let config):
                state.scheduledMain[config.id] = config.mainSignature
            case .check(let id, let date, let config, _), .deadline(let id, let date, let config, _):
                state.scheduledBackups[config.id, default: [:]][id] = date
            case .backup(let id, let date, let config, _, _, _):
                state.scheduledBackups[config.id, default: [:]][id] = date
                // Only what AlarmKit accepted can ring: the chain remembers it by index.
                if let session = state.sessions[config.id], let i = session.index(of: date) {
                    state.sessions[config.id]?.armed[i] = date
                }
            }
        }

        state.mainArming = state.mainArming.filter { id, _ in configIDs.contains(id) && state.scheduledMain[id] == nil }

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
        // The finale's check becomes a promise only from AlarmKit's answer, appointment by appointment.
        let refused = Set(jobs.filter { results[$0.id] == false }.map(\.id))
        Self.noteArming(&current, refused: refused)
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

    /// What a check left on screen does once its window has closed.
    enum LapsedCheckRoute: Equatable {
        /// Still open (or a preview): nothing to do.
        case stay
        /// Mission one of its own restarted attempt.
        case open(MorningKey)
        /// Its morning has ended (finished, stopped, cleared): the cover goes.
        case dismiss
    }

    /// Decided from the check's own occurrence and attempt only, never by alarm ID (which would
    /// find whichever morning of the alarm is open, or nothing, again and again).
    static func lapsedCheckRoute(check: MorningKey?, state: PersistedState, now: Date) -> LapsedCheckRoute {
        guard let check else { return .stay }
        if let s = state.session(check), s.phase == .check, !s.completed, now < s.confirmBy { return .stay }
        if let next = state.successor(ofCheck: check, at: now) { return .open(next) }
        return .dismiss
    }

    /// A lapsed check on screen hands over exactly once: to its own restarted attempt, or, when
    /// that morning has ended, by taking its cover down. Only while that check is still what is on
    /// screen, so a repeated call (its timer, its appearance, the button) does nothing more.
    static func leaveLapsedCheck(_ check: MorningKey?) {
        let store = AlarmStore.shared
        let now = Date()
        store.settle(now: now)
        guard let check, let current = store.pendingMission, current.isCheck, current.morning == check else { return }
        switch lapsedCheckRoute(check: check, state: store.state, now: now) {
        case .stay: break
        case .open(let next): beginMission(configID: next.configID, morning: next)
        case .dismiss: present(nil)
        }
    }

    /// What foregrounding does to the screen.
    enum ForegroundAction: Equatable {
        /// Leave the screen as it is.
        case keep
        /// Put this morning (or finale) on screen.
        case show(PendingMission)
        /// A lapsed check whose morning has ended: its cover goes, nothing else opens in its place.
        case dismiss
    }

    /// On foreground. A screen bound to a morning that is still open, or showing that morning's own
    /// finale, stays. A check left on screen past its deadline follows its own identity only: mission
    /// one of the attempt it restarted into, or, when that morning has ended, its cover goes. Any other
    /// screen whose morning has ended gives way to the open morning.
    static func foregroundAction(current: PendingMission?, entry: PendingMission?, state: PersistedState, now: Date) -> ForegroundAction {
        if let current, current.isCheck, !current.preview, let check = current.morning {
            switch lapsedCheckRoute(check: check, state: state, now: now) {
            case .stay: return .keep
            case .open(let next):
                guard let own = state.entry(morning: next, at: now) else { return .dismiss }
                return .show(own)
            case .dismiss:
                return .dismiss
            }
        }
        guard let entry else { return .keep }
        guard let current else { return .show(entry) }
        guard !current.preview, let key = current.morning else { return .keep }
        if let f = state.finish, f.morning == key, f.restorable(at: now) { return .keep }
        if let s = state.session(key), !s.completed, !(s.phase == .check && now >= s.confirmBy) { return .keep }
        if entry.morning == key, entry.isCheck == current.isCheck { return .keep }
        return .show(entry)
    }

    /// `foregroundAction` as the screen to show (nil: leave it, or take a lapsed check's cover down).
    static func foregroundRoute(current: PendingMission?, entry: PendingMission?, state: PersistedState, now: Date) -> PendingMission? {
        if case .show(let m) = foregroundAction(current: current, entry: entry, state: state, now: now) { return m }
        return nil
    }

    /// "touch to arm again": asks the phone again for exactly what this morning still holds unarmed,
    /// at the original appointments (the chain never moves), then reads the engraving back from what
    /// it now holds. The morning's layer, target and entry are left as they are.
    @discardableResult
    static func armAgain(_ morning: MorningKey?, store: AlarmStore = .shared,
                         arm: @MainActor (AlarmStore) async -> Void = { _ in await sync() }) async -> String? {
        await arm(store)
        let now = Date()
        guard let morning, let s = store.state.morning(morning, at: now) ?? store.state.session(morning) else { return nil }
        return FoilText.armedLimit(s, now: now)
    }

    /// What arming again asks for: the morning's backups (and a promised check with its deadline)
    /// not yet held by the phone, each at its original appointment.
    static func outstandingAppointments(_ state: PersistedState, morning: MorningKey, now: Date) -> [UUID: Date] {
        let id = morning.configID
        guard let s = state.sessions[id], s.key(id) == morning else { return [:] }
        var want = WakePlanner.desiredBackups(configID: id, session: s, now: now)
        for (alarm, date) in WakePlanner.checkAppointments(s, configID: id, now: now) { want[alarm] = date }
        let held = state.scheduledBackups[id] ?? [:]
        return want.filter { held[$0.key] != $0.value }
    }

    /// Siri's answer for a Nap, from what the phone actually holds for its main alarm after the sync.
    /// A refusal only when AlarmKit gave one; otherwise (it couldn't be read) unconfirmed. Either way
    /// the retry is named where it is: beside the Nap's ridge.
    static func napDialog(_ config: AlarmConfig, state: PersistedState) -> String {
        guard state.scheduledMain[config.id] != config.mainSignature else {
            return "Nap set for \(config.timeText). Hold the sheet for three seconds to stop it."
        }
        if state.mainArming[config.id] == .refused {
            return "The Nap for \(config.timeText) isn't armed: the phone refused it. Open Meet Me Here, touch the Nap's ridge, then \u{201C}\(FoilText.armAgain)\u{201D}."
        }
        return "The phone didn't confirm the Nap for \(config.timeText), so it may not ring. Open Meet Me Here, touch the Nap's ridge, then \u{201C}\(FoilText.checkAgain)\u{201D}."
    }

    /// AlarmKit couldn't be read: every main ring the phone isn't known to hold is unconfirmed (never
    /// called refused).
    static func noteMainUnverified(_ state: inout PersistedState, now: Date) {
        for c in state.configs where FoilText.wantsMain(c, now: now) && state.scheduledMain[c.id] != c.mainSignature {
            state.mainArming[c.id] = .unverified
        }
    }

    /// A Nap from Siri (or any shortcut): the sheet's own construction, on the whole minute, named
    /// `Nap`, with the Nap defaults (never another alarm's missions). A +20 at 06:23:47 rings 06:43:00.
    @discardableResult
    static func addNap(minutes: Int, now: Date = Date()) async -> AlarmConfig {
        let config = FoilDefaults.nap(minutes: minutes, now: now)
        AlarmStore.shared.upsert(config)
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
        if clearPending { AlarmStore.shared.pendingMission = nil }
        finish(configID: configID, testID: testID, morning: morning, escaped: escaped, touch: touch, print: print)
        if configID != nil { await sync() }
    }

    /// Finishes a morning synchronously, at the instant it happens (the last target met, the check
    /// answered, the stop held through): silences that morning's chain, withdraws its backups,
    /// records it and persists the finish with the check it actually arms. Returns that receipt
    /// (nil when nothing was finished: a test alarm, or a morning no longer open). The caller
    /// syncs AlarmKit behind it.
    @discardableResult
    static func finish(configID: UUID?, testID: UUID? = nil, morning: MorningKey? = nil, escaped: Bool,
                       touch: CGPoint? = nil, print: TouchPrint? = nil, contact: FinishContact? = nil,
                       now: Date = Date()) -> FinishReceipt? {
        let store = AlarmStore.shared
        guard let configID else {
            if let test = testID {
                cancelTestAlarm(id: test)
                // Its finale still reads the snapshot: kept until that closes, else forgotten now.
                FoilTestChain.finished(test, onScreen: store.pendingMission?.testID)
            }
            return nil
        }
        let key = morning ?? store.boundMorning(for: configID)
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
        var done = false
        store.mutate { state in
            done = Self.complete(&state, configID: configID, morning: key, now: now, escaped: escaped, touch: touch,
                                 print: print, contact: contact)
        }
        // The morning's held reference photos go once nothing needs them any more.
        for p in photosBefore.subtracting(store.state.photosInUse) { PhotoStore.delete(p) }
        return done ? store.state.finish : nil
    }

    /// The pure part of finishing a morning (testable): records what happened on that morning
    /// and attempt, arms the wake-up check the finale promises (after a ringing, silent or
    /// restarted attempt alike) and releases the rest of that chain. Returns whether it acted.
    @discardableResult
    static func complete(_ state: inout PersistedState, configID: UUID, morning key: MorningKey? = nil, now: Date,
                         escaped: Bool, touch: CGPoint? = nil, print: TouchPrint? = nil, contact: FinishContact? = nil) -> Bool {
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
        // The finish as it happened, with the check it actually arms (none when suppressed).
        state.finish = FinishReceipt(morning: skey, label: config.displayLabel, at: now, escaped: escaped,
                                     wasCheck: session.phase == .check, checkAt: check?.occurrence, ringAt: morningAt,
                                     x: touch.map { Double($0.x) }, y: touch.map { Double($0.y) },
                                     contact: escaped ? nil : contact, print: escaped ? nil : print)
        // The intended appointments are saved now; whether AlarmKit accepted each one is
        // filled in by the sync that submits them (`noteArming`), never assumed here.
        state.finish?.deadlineAt = check?.deadline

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
                // its history at the stop. The stop establishes only itself: the check is marked as
                // rung only if Rise actually saw its alert (or its own action), at that time.
                if let seen = session.checkObservation {
                    state.mark(configID: configID, morningAt: morningAt,
                               WakeMark(kind: .checkRang, at: session.occurrence, attempt: attempt, observedAt: seen.at, evidence: seen.evidence))
                }
                var stop = finish
                stop.appointment = session.occurrence
                state.mark(configID: configID, morningAt: morningAt, stop)
                if let i = state.recordIndex(configID: configID, morningAt: morningAt) {
                    state.history[i].outcome = .escaped
                    state.history[i].check = nil
                    state.history[i].checkMinutes = 0
                    state.history[i].doneAt = now
                }
            } else if session.acceptsConfirmation(at: now) {
                state.recordCheck(configID: configID, morningAt: morningAt, attempt: attempt, .passed, checkAt: session.occurrence, at: now,
                                  observed: session.checkObservation)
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

    // MARK: System actions

    /// One press of an alarm's own button (Stop, or Mission / "I'm up"), as AlarmKit hands it back:
    /// the alarm ID (one ID is reused by a check, deadline or backup across every morning), and the
    /// identity the alarm was armed with: its morning (`MorningKey.token`) and its appointment.
    struct SystemAction: Equatable {
        enum Kind: Equatable { case stop, mission }
        var kind: Kind
        var alarmID: String
        var configID: String = ""
        var morning: String = ""
        /// The fixed appointment it was armed for (seconds since the reference date; "" for the
        /// recurring main alarm and for anything armed by an older build).
        var appointment: String = ""
    }

    enum SystemRoute: Equatable {
        case none
        case test(UUID)
        case open(configID: UUID, morning: MorningKey)
        case leaveLapsed(MorningKey)
    }

    /// What a system action does, decided before anything is silenced or written.
    struct SystemEffects: Equatable {
        /// The alarm to silence (nil: leave whatever now rings under that ID alone).
        var stop: UUID?
        var route: SystemRoute = .none
        /// The action belongs to no morning it can open (late, ended or unknown): the foreground entry
        /// it causes must not put another morning on screen in its place.
        var holdScreen = false
    }

    /// Whether the press is this alarm's own appointment, read before anything is stopped or noted.
    /// A late press from another morning (Monday's check delivered while Tuesday's rings under the
    /// same ID) is not: a different appointment now holds the ID, or its morning is not the one armed.
    static func identifies(_ a: SystemAction, alarm id: UUID, config: UUID?, state: PersistedState) -> Bool {
        guard let config else { return true }
        let checkID = WakePlanner.checkID(configID: config)
        let checkish = id == checkID || id == WakePlanner.deadlineID(configID: config)
        if let t = Double(a.appointment), let stored = state.scheduledBackups[config]?[id],
           abs(stored.timeIntervalSinceReferenceDate - t) > 0.5 {
            return false
        }
        guard checkish else { return true }
        // A check or deadline without a readable morning (armed by an older build) is never taken for
        // whichever morning now holds its ID.
        guard let armedFor = MorningKey(configID: config, token: a.morning) else { return false }
        // The check now armed under the ID is another morning's.
        if let stored = state.scheduledBackups[config]?[checkID], abs(stored.timeIntervalSince(armedFor.occurrence)) > 0.5 {
            return false
        }
        return true
    }

    /// The live path of both system buttons (`StopAlarmIntent`, `StartMissionIntent`): identity first,
    /// then the stop and the observed ring, then where the app goes. Pure over `state`.
    static func systemAction(_ a: SystemAction, state: inout PersistedState, now: Date) -> SystemEffects {
        guard let id = UUID(uuidString: a.alarmID) else { return SystemEffects() }
        let evidence: RingEvidence = a.kind == .stop ? .stopped : .opened
        if a.configID.hasPrefix("test:") {
            noteRing(&state, alarmID: id, at: now, evidence: evidence)
            let test = UUID(uuidString: String(a.configID.dropFirst(5)))
            return SystemEffects(stop: id, route: a.kind == .mission ? test.map { .test($0) } ?? .none : .none)
        }
        let config = UUID(uuidString: a.configID)
        let own = identifies(a, alarm: id, config: config, state: state)
        var fx = SystemEffects()
        if own {
            fx.stop = id
            noteRing(&state, alarmID: id, at: now, evidence: evidence)
        }
        guard a.kind == .mission, let config else { return fx }
        let checkish = id == WakePlanner.checkID(configID: config) || id == WakePlanner.deadlineID(configID: config)
        let armedFor = MorningKey(configID: config, token: a.morning)
        // Bound to the morning of the alarm that rang. A check or deadline carries the morning that
        // armed it: that check, else its own restarted attempt once. Another morning's late press opens
        // nothing by alarm ID.
        if own || checkish, let key = state.resolveRing(alarm: id, configID: config, armedFor: armedFor, at: now) {
            fx.route = .open(configID: config, morning: key)
        } else if let armedFor {
            fx.route = .leaveLapsed(armedFor)
        }
        if case .open = fx.route {} else { fx.holdScreen = !own || checkish }
        return fx
    }

    /// Runs a system action against the store: silences only what it identified, then routes.
    static func runSystemAction(_ a: SystemAction, store: AlarmStore = .shared,
                                stop: (UUID) -> Void = { try? AlarmManager.shared.stop(id: $0) }) {
        let now = Date()
        var st = store.state
        let fx = systemAction(a, state: &st, now: now)
        store.mutate { $0 = st }
        if let id = fx.stop { stop(id) }
        if let restore = lateActionScreen(fx, current: store.pendingMission, last: lastForegroundEntry, now: now) {
            present(restore)
        }
        if fx.holdScreen { lateActionHold = now.addingTimeInterval(lateActionWindow) }
        switch fx.route {
        case .none: break
        case .test(let t): beginTest(id: t)
        case .open(let c, let key): beginMission(configID: c, morning: key)
        case .leaveLapsed(let key): leaveLapsedCheck(key)
        }
    }

    /// How long a late action's own foreground entry is held off (the app comes forward on it).
    static let lateActionWindow: TimeInterval = 3
    /// Until when foreground entry leaves the screen alone for a late action.
    static var lateActionHold: Date?
    /// The last morning foreground entry put on screen, and what was there before it.
    struct ForegroundEntry: Equatable {
        var at: Date
        var before: PendingMission?
        var shown: PendingMission?
    }
    static var lastForegroundEntry: ForegroundEntry?

    /// Foreground entry while a late action holds the screen: it opens nothing in the action's place.
    /// Ordinary app entry (no hold) is unchanged.
    static func foregroundEntry(_ action: ForegroundAction, hold: Date?, now: Date) -> ForegroundAction {
        if let hold, now < hold, case .show = action { return .keep }
        return action
    }

    /// A late action arriving just after the foreground entry it caused had already put another
    /// morning up: that screen goes back to what was there before (`.some(nil)`: the week). nil: leave it.
    static func lateActionScreen(_ fx: SystemEffects, current: PendingMission?, last: ForegroundEntry?, now: Date) -> PendingMission?? {
        guard fx.holdScreen, let last, now.timeIntervalSince(last.at) < lateActionWindow,
              let shown = last.shown, current?.morning == shown.morning, current?.isCheck == shown.isCheck else { return nil }
        return .some(last.before)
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
            // A check's own alert (or its own system action): kept on the check at the time Rise saw
            // it, the appointment unchanged. Only the check this appointment was armed for.
            if alarmID == WakePlanner.checkID(configID: configID) {
                var candidates: [WakeSession] = []
                if let s = state.sessions[configID] { candidates.append(s) }
                candidates += state.unfinished[configID] ?? []
                if let s = candidates.first(where: { $0.phase == .check && $0.occurrence == date && $0.checkObservedAt == nil }) {
                    state.updateMorning(s.key(configID), at: now) { $0.checkObservedAt = now; $0.checkEvidence = evidence }
                }
                return
            }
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

    /// After a sync: the open finale's check (and its missed-check deadline) is held only when the
    /// phone accepted it at the intended time; `refused` names the submissions AlarmKit turned down.
    /// A sync that got no answer from AlarmKit at all: the finish's check stays at its intended
    /// times (the next sync asks for them again) and the finale names the reason. An appointment
    /// already accepted keeps its answer.
    static func noteArmingProblem(_ state: inout PersistedState, _ problem: FinishReceipt.ArmingProblem) {
        guard var finish = state.finish, finish.checkAt != nil, !finish.checkHeld else { return }
        finish.armingProblem = problem
        state.finish = finish
    }

    static func noteArming(_ state: inout PersistedState, refused: Set<UUID>) {
        guard var finish = state.finish, finish.checkAt != nil else { return }
        finish.noteArming(scheduled: state.scheduledBackups[finish.morning.configID] ?? [:], failed: refused)
        state.finish = finish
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

    static func scheduleTestAlarm(id: UUID, in seconds: TimeInterval = 10) async throws {
        testLedger.begin(id)
        let snapshot = FoilTestChain.snapshot(id: id)
        let configuration = AlarmManager.AlarmConfiguration<RiseMetadata>.alarm(
            schedule: .fixed(Date().addingTimeInterval(seconds)),
            attributes: attributes(title: "Meet Me Here test · \(snapshot?.displayLabel ?? "chain")", button: "Mission",
                                   mission: snapshot?.mission ?? .math, configID: nil, isBackup: false),
            stopIntent: StopAlarmIntent(alarmID: id.uuidString),
            secondaryIntent: StartMissionIntent(alarmID: id.uuidString, configID: "test:" + id.uuidString),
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
        case .check(let id, let date, let config, let morning):
            return await submit(id: id, schedule: .fixed(date), title: "Wake-up check: still up?",
                                button: "I'm up", mission: .none, config: config, isBackup: true, morning: morning)
        case .deadline(let id, let date, let config, let morning):
            return await submit(id: id, schedule: .fixed(date), title: "Missed the wake-up check · mission one again",
                                button: config.mission == .none ? "I'm up" : "Mission",
                                mission: config.mission, config: config, isBackup: true, morning: morning)
        case .backup(let id, let date, let config, let number, let total, let afterCheck):
            let count = total.map { "\(number)/\($0)" } ?? "#\(number)"
            let title = afterCheck ? "Missed the wake-up check (\(count))" : "Still in bed? (\(count))"
            return await submit(id: id, schedule: .fixed(date), title: title,
                                button: config.mission == .none ? "I'm up" : "Mission",
                                mission: config.mission, config: config, isBackup: true)
        }
    }

    /// A fixed appointment as the text a system action carries ("" for a recurring schedule).
    static func appointment(_ schedule: Alarm.Schedule) -> String {
        if case .fixed(let date) = schedule { return String(date.timeIntervalSinceReferenceDate) }
        return ""
    }

    private static func submit(id: UUID, schedule: Alarm.Schedule, title: String, button: String,
                               mission: MissionKind, config: AlarmConfig, isBackup: Bool, morning: MorningKey? = nil) async -> Bool {
        let configuration = AlarmManager.AlarmConfiguration<RiseMetadata>.alarm(
            schedule: schedule,
            attributes: attributes(title: title, button: button, mission: mission, configID: config.id, isBackup: isBackup),
            stopIntent: StopAlarmIntent(alarmID: id.uuidString, configID: config.id.uuidString, morning: morning?.token ?? "",
                                        appointment: Self.appointment(schedule)),
            secondaryIntent: StartMissionIntent(alarmID: id.uuidString, configID: config.id.uuidString, morning: morning?.token ?? "",
                                                appointment: Self.appointment(schedule)),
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
