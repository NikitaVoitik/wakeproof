import Foundation
import Observation

/// A lapsed wake-up check and the one attempt it restarted into: the same morning (`morningAt`,
/// its first ring), the next attempt, first ringing at the check's deadline.
struct CheckHandover: Codable, Equatable, Sendable {
    var check: MorningKey
    var morningAt: Date?
    var successor: MorningKey
    /// The check's system action (its alert or its deadline) has opened the successor: a later
    /// delivery of either opens nothing more.
    var actionOpened: Bool? = nil
}

/// What became of the last request to arm an alarm's main ring, when the phone does not hold it.
enum MainArming: String, Codable, Sendable {
    /// AlarmKit answered and refused it.
    case refused
    /// AlarmKit couldn't be read: nothing is known either way.
    case unverified
}

/// Persisted app state. Everything lives in one small JSON blob in UserDefaults.
struct PersistedState: Codable {
    var configs: [AlarmConfig] = []
    /// Current wake session per config ID.
    var sessions: [UUID: WakeSession] = [:]
    /// What has been handed to AlarmKit, so syncs only touch what changed.
    var scheduledMain: [UUID: String] = [:]          // config ID -> mainSignature
    var scheduledBackups: [UUID: [UUID: Date]] = [:] // config ID -> backup ID -> fire date
    /// Past mornings, oldest first.
    var history: [WakeRecord] = []
    /// Chains that rang, ran out of backups and were never finished, oldest first per config:
    /// still open, silently, each with its own chain and target, until it is finished or stopped.
    /// A later ring of the same alarm never evicts one.
    var unfinished: [UUID: [WakeSession]] = [:]
    /// The morning the person last opened (from an alarm, Resume, the crease or capture), with its
    /// attempt: kept through Week, backgrounding and relaunch, so every entry returns to it while
    /// it is open.
    var selected: MorningKey?
    /// The latest finish, persisted at the instant its last target was met (its time, input and
    /// the check it actually armed), so a kill during the release reopens that same finale.
    var finish: FinishReceipt?
    /// Each lapsed wake-up check, written when it lapses: its own morning and the exact attempt it
    /// restarted into. A check hands over only along this, never to another morning of the alarm.
    var handovers: [CheckHandover] = []
    /// Per alarm, why the phone doesn't hold its main ring after the last sync (absent: held, or
    /// never asked).
    var mainArming: [UUID: MainArming] = [:]

    init() {}

    private enum CodingKeys: String, CodingKey { case configs, sessions, scheduledMain, scheduledBackups, history, unfinished, selected, finish, handovers, mainArming }

    /// Every field optional, so state saved by an older build still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configs = try c.decodeIfPresent([AlarmConfig].self, forKey: .configs) ?? []
        sessions = try c.decodeIfPresent([UUID: WakeSession].self, forKey: .sessions) ?? [:]
        scheduledMain = try c.decodeIfPresent([UUID: String].self, forKey: .scheduledMain) ?? [:]
        scheduledBackups = try c.decodeIfPresent([UUID: [UUID: Date]].self, forKey: .scheduledBackups) ?? [:]
        history = (try? c.decodeIfPresent([WakeRecord].self, forKey: .history)) ?? []
        if let list = try? c.decodeIfPresent([UUID: [WakeSession]].self, forKey: .unfinished) {
            unfinished = list
        } else if let single = try? c.decodeIfPresent([UUID: WakeSession].self, forKey: .unfinished) {
            // Older builds kept one per alarm.
            unfinished = single.mapValues { [$0] }
        }
        selected = try? c.decodeIfPresent(MorningKey.self, forKey: .selected)
        finish = try? c.decodeIfPresent(FinishReceipt.self, forKey: .finish)
        handovers = (try? c.decodeIfPresent([CheckHandover].self, forKey: .handovers)) ?? []
        mainArming = (try? c.decodeIfPresent([UUID: MainArming].self, forKey: .mainArming)) ?? [:]
    }

    func config(_ id: UUID) -> AlarmConfig? { configs.first { $0.id == id } }

    // MARK: Open mornings

    /// Every open morning of one alarm: the ringing one (its check ringing, or spent and not yet
    /// settled) first, then silent unfinished ones, oldest first.
    func mornings(for id: UUID, at now: Date) -> [WakeSession] {
        var out: [WakeSession] = []
        if let s = sessions[id], s.isActive(at: now) || s.checkLapsed(at: now) || s.isUnfinished(at: now) { out.append(s) }
        let silent = (unfinished[id] ?? []).filter { !$0.completed }.sorted { $0.occurrence < $1.occurrence }
        for s in silent where !out.contains(where: { $0.key(id) == s.key(id) }) { out.append(s) }
        return out
    }

    /// The morning a config is in right now: ringing (or its check), else a silent unfinished chain.
    func morning(for id: UUID, at now: Date) -> WakeSession? { mornings(for: id, at: now).first }

    /// One particular morning and attempt, if it is still open.
    func morning(_ key: MorningKey, at now: Date) -> WakeSession? {
        mornings(for: key.configID, at: now).first { $0.key(key.configID) == key }
    }

    /// All open mornings: ringing ones first (soonest first), then silent unfinished ones (oldest first).
    /// Includes mornings whose alarm has since been erased: they stay open until finished or stopped.
    func openMornings(at now: Date) -> [(id: UUID, session: WakeSession)] {
        let ids = Set(configs.map(\.id)).union(sessions.keys).union(unfinished.keys)
        let all = ids.flatMap { id in mornings(for: id, at: now).map { (id: id, session: $0) } }
        return all.sorted { a, b in
            let ra = a.session.isActive(at: now), rb = b.session.isActive(at: now)
            if ra != rb { return ra }
            return a.session.occurrence < b.session.occurrence
        }
    }

    /// The morning a particular AlarmKit alarm belongs to: the main ring, a backup of a chain, or
    /// a check and its deadline. nil when no open morning owns it (the caller then falls back to
    /// the alarm's open morning).
    func morningKey(alarm alarmID: UUID, configID: UUID, armedFor: MorningKey? = nil, at now: Date) -> MorningKey? {
        // A check's own alert or its deadline: only the morning that armed it, carried by the action
        // itself. Its check while still open, else that check's own restarted attempt (nil when that
        // morning has ended). Without that identity (an action armed by an older build) nothing.
        if alarmID == WakePlanner.checkID(configID: configID) || alarmID == WakePlanner.deadlineID(configID: configID) {
            guard let armedFor, armedFor.configID == configID else { return nil }
            var all = mornings(for: configID, at: now)
            if let s = sessions[configID], !s.completed, !all.contains(where: { $0.key(configID) == s.key(configID) }) { all.append(s) }
            if let own = all.first(where: { $0.key(configID) == armedFor }), own.phase == .check, !own.completed { return armedFor }
            return successor(ofCheck: armedFor, at: now)
        }
        let date = scheduledBackups[configID]?[alarmID]
        var candidates = mornings(for: configID, at: now)
        if let s = sessions[configID], !s.completed, !candidates.contains(where: { $0.key(configID) == s.key(configID) }) { candidates.append(s) }
        for s in candidates {
            if alarmID == configID, s.attempt == 0, s.phase == .mission { return s.key(configID) }
            if let date, s.index(of: date) != nil, s.armed.values.contains(date) { return s.key(configID) }
        }
        if let date {
            for s in candidates where s.index(of: date) != nil { return s.key(configID) }
        }
        return nil
    }

    /// The occurrence a main ring arriving at `now` belongs to: the alarm's latest scheduled time
    /// at or before `now` (within a week). A recurring alarm keeps one AlarmKit ID for every
    /// occurrence, so the ID alone never says which morning rang.
    static func dueOccurrence(of c: AlarmConfig, at now: Date, calendar: Calendar = .current) -> Date? {
        var next = WakePlanner.nextOccurrence(of: c, after: now.addingTimeInterval(-8 * 86_400), calendar: calendar)
        var last: Date?
        var guardCount = 0
        while let d = next, d <= now, guardCount < 64 {
            last = d
            next = WakePlanner.nextOccurrence(of: c, after: d, calendar: calendar)
            guardCount += 1
        }
        return last
    }

    /// The morning an incoming ring opens. A backup, check or deadline belongs to the morning that
    /// armed it (`morningKey`). The main alarm belongs to its due occurrence: an earlier morning
    /// of the same alarm left unfinished stays open on its own, and is never what Tuesday's ring
    /// opens. When the app was closed through the ring, that occurrence's morning is started here
    /// (held as the alarm is now), so Tuesday rings as Tuesday. Settles first.
    mutating func resolveRing(alarm alarmID: UUID, configID: UUID, armedFor: MorningKey? = nil, at now: Date) -> MorningKey? {
        settle(now: now)
        if alarmID == WakePlanner.checkID(configID: configID) || alarmID == WakePlanner.deadlineID(configID: configID) {
            guard let key = morningKey(alarm: alarmID, configID: configID, armedFor: armedFor, at: now) else { return nil }
            guard let armedFor, key != armedFor else { return key }
            // The restarted attempt opens once from the check's system actions, then never again.
            guard let i = handovers.lastIndex(where: { $0.check == armedFor }), handovers[i].actionOpened != true else { return nil }
            handovers[i].actionOpened = true
            return key
        }
        guard alarmID == configID, let c = config(configID), let due = Self.dueOccurrence(of: c, at: now) else {
            return morningKey(alarm: alarmID, configID: configID, at: now)
        }
        // That occurrence's own morning, at its latest open attempt.
        var candidates = mornings(for: configID, at: now)
        if let s = sessions[configID], !s.completed, !candidates.contains(where: { $0.key(configID) == s.key(configID) }) { candidates.append(s) }
        if let own = candidates.filter({ $0.morningAt == due && $0.phase == .mission }).max(by: { $0.attempt < $1.attempt }) {
            return own.key(configID)
        }
        // Already finished or stopped (it has a record and no open morning): nothing to reopen.
        if history.contains(where: { $0.configID == configID && $0.ringAt == due }) { return nil }
        // Rang while Rise was closed: this occurrence starts now, beside any earlier open morning.
        let interval = TimeInterval(max(c.backupIntervalMinutes, 1) * 60)
        var fresh = WakeSession(occurrence: due, backupsStart: due.addingTimeInterval(interval),
                                count: WakePlanner.backupCount(for: c), interval: interval)
        fresh.held = c
        fresh.origin = due
        if let s = sessions[configID], !s.completed {
            guard s.phase == .mission else {
                // A promised check of an earlier morning keeps its place; this one waits beside it.
                var list = unfinished[configID] ?? []
                list.append(fresh)
                unfinished[configID] = list
                return fresh.key(configID)
            }
            var list = unfinished[configID] ?? []
            if !list.contains(where: { $0.key(configID) == s.key(configID) }) { list.append(s) }
            unfinished[configID] = list
        }
        sessions[configID] = fresh
        return fresh.key(configID)
    }

    /// The morning a lapsed check hands over to: its own restarted attempt (the same morning,
    /// attempt + 1), while it is open. nil when that morning has ended (finished, stopped or
    /// cleared): the check's cover then goes, rather than opening another morning of the alarm.
    /// Only the attempt recorded when this very check lapsed counts (its morning and its
    /// deadline): another morning's restarted attempt with the same attempt number never does.
    func successor(ofCheck key: MorningKey, at now: Date) -> MorningKey? {
        guard let h = handovers.last(where: { $0.check == key }) else { return nil }
        let id = key.configID
        var all = mornings(for: id, at: now)
        if let s = sessions[id], !s.completed, !all.contains(where: { $0.key(id) == s.key(id) }) { all.append(s) }
        guard let next = all.first(where: { $0.key(id) == h.successor }), next.phase == .mission, !next.completed,
              h.morningAt == nil || next.morningAt == h.morningAt else { return nil }
        return h.successor
    }

    /// A promised check that has not rung yet, as one particular morning (so its emergency stop
    /// can cancel it before it rings).
    func pendingCheck(_ key: MorningKey, at now: Date) -> WakeSession? {
        guard let s = sessions[key.configID], s.key(key.configID) == key, s.isCheckPending(at: now) else { return nil }
        return s
    }

    /// The alarm an open morning belongs to, as it was when it rang.
    func heldConfig(_ id: UUID, _ s: WakeSession) -> AlarmConfig? { s.held ?? config(id) }

    /// What opening Rise (or a ring's button, Resume or the week's crease) shows: the open morning
    /// to resume, bound to its occurrence and attempt. Call after `settle`.
    func entry(configID: UUID? = nil, morning key: MorningKey? = nil, at now: Date) -> PendingMission? {
        let candidates: [(id: UUID, session: WakeSession)]
        if let key {
            candidates = morning(key, at: now).map { [(key.configID, $0)] } ?? []
        } else if let configID {
            candidates = Self.selectedFirst(mornings(for: configID, at: now).map { (configID, $0) }, selected)
        } else {
            // Foreground entry returns to the morning last opened while it is still open.
            candidates = Self.selectedFirst(openMornings(at: now), selected)
        }
        guard let (id, s) = candidates.first else {
            // Nothing open: a finish that was killed during its release reopens its own finale
            // (its time, contact and the check it actually armed), until it is seen.
            if key == nil, configID == nil, let f = finish, f.restorable(at: now) {
                let steps = (sessions[f.morning.configID]?.held ?? config(f.morning.configID))?.missionSteps ?? []
                return PendingMission(configID: f.morning.configID, steps: steps, startAt: steps.count, morning: f.morning, finish: f)
            }
            return nil
        }
        if s.acceptsConfirmation(at: now) {
            return PendingMission(configID: id, steps: [], isCheck: true, morning: s.key(id))
        }
        guard s.phase == .mission, let c = heldConfig(id, s) else { return nil }
        let steps = c.missionSteps
        // A last layer committed before its release finished resumes as finished (startAt == count).
        return PendingMission(configID: id, steps: steps, startAt: min(s.progress?.solved ?? 0, steps.count),
                              morning: s.key(id))
    }

    /// The selected morning first (when it is still among them), the rest in their own order.
    static func selectedFirst(_ list: [(id: UUID, session: WakeSession)], _ selected: MorningKey?) -> [(id: UUID, session: WakeSession)] {
        guard let selected, let i = list.firstIndex(where: { $0.id == selected.configID && $0.session.key($0.id) == selected }) else { return list }
        var out = list
        out.insert(out.remove(at: i), at: 0)
        return out
    }

    /// Reference photos something still needs: every alarm's, and every open morning's (its chain
    /// is held until it is finished or stopped, even if the alarm's photo was replaced or erased).
    var photosInUse: Set<String> {
        func photos(_ c: AlarmConfig?) -> [String] {
            guard let c else { return [] }
            return c.missions.compactMap(\.photoID) + [c.photoID].compactMap { $0 }
        }
        var out = Set(configs.flatMap(photos))
        for s in sessions.values where !s.completed { out.formUnion(photos(s.held)) }
        for list in unfinished.values { for s in list where !s.completed { out.formUnion(photos(s.held)) } }
        return out
    }

    /// The next moment the stored mornings change on their own (a chain going quiet, a check's
    /// window closing, a check or alarm starting to ring, an open-ended chain's armed backup
    /// passing and needing replenishing). Rise settles and re-arms then while it is open.
    func nextDeadline(after now: Date) -> Date? {
        var out: [Date] = []
        for s in sessions.values where !s.completed {
            if s.occurrence > now { out.append(s.occurrence) }
            if s.phase == .check { out.append(s.confirmBy) }
            if s.phase == .mission { out.append(s.end.addingTimeInterval(61)) }
            if s.count == nil, let next = s.nextArmed(after: now) { out.append(next.addingTimeInterval(1)) }
        }
        return out.filter { $0 > now }.min()
    }

    // MARK: Settling

    /// Brings stored mornings up to date with the clock. Pure state, no AlarmKit:
    /// - a morning that has started ringing holds the alarm as it was (chain, targets, photos, print);
    /// - a lapsed wake-up check records its miss once and restarts mission one, adopting the
    ///   appointments armed with the check;
    /// - a chain whose backups ran out moves aside, still open, so the next morning can be planned.
    ///   It stays open until it is finished or stopped: no later ring evicts it.
    mutating func settle(now: Date) {
        for id in Array(sessions.keys) {
            guard var s = sessions[id] else { continue }
            if !s.completed, s.occurrence <= now {
                var changed = false
                if s.held == nil, let c = config(id) { s.held = c; changed = true }
                // A ringing chain is its own morning; a check (older state, no origin) is not.
                if s.origin == nil, s.phase == .mission { s.origin = s.occurrence; changed = true }
                if changed { sessions[id] = s }
            }
            if s.checkLapsed(at: now) {
                recordCheck(configID: id, morningAt: s.recordMorning, attempt: s.attempt, .missed, checkAt: s.occurrence, at: s.confirmBy,
                            observed: s.checkObservation)
                if let c = config(id) ?? s.held {
                    let restarted = WakePlanner.restartAfterMissedCheck(s, config: c)
                    sessions[id] = restarted
                    noteHandover(CheckHandover(check: s.key(id), morningAt: s.origin, successor: restarted.key(id)))
                    // The selection follows its morning into the restarted attempt.
                    if selected == s.key(id) { selected = restarted.key(id) }
                } else {
                    sessions[id]?.completed = true
                }
            } else if s.isUnfinished(at: now) {
                var list = unfinished[id] ?? []
                if !list.contains(where: { $0.key(id) == s.key(id) }) { list.append(s) }
                unfinished[id] = list
                sessions[id]?.completed = true
            }
        }
        for (id, list) in unfinished {
            let open = list.filter { !$0.completed }
            unfinished[id] = open.isEmpty ? nil : open
        }
    }

    /// Remembers where a lapsed check went (a short, bounded list: a check on screen only needs
    /// its own entry for the length of one morning).
    mutating func noteHandover(_ h: CheckHandover) {
        handovers.removeAll { $0.check == h.check }
        handovers.append(h)
        if handovers.count > 16 { handovers.removeFirst(handovers.count - 16) }
    }

    /// The backups an attempt saw ring (with the appointment, its ordinal, when Rise saw it and
    /// how), plus the armed ones whose delivery is unknown.
    static func ringMarks(_ s: WakeSession, at now: Date) -> [WakeMark] {
        var marks: [WakeMark] = []
        for (i, seen) in s.observed.sorted(by: { $0.key < $1.key }) where seen <= now.addingTimeInterval(1) {
            marks.append(WakeMark(kind: .backup, at: s.backupDate(i), attempt: s.attempt, ordinal: i + 1,
                                  observedAt: seen, evidence: s.evidence[i]))
        }
        for (i, date) in s.armedPassed(at: now).sorted(by: { $0.key < $1.key }) where s.observed[i] == nil {
            marks.append(WakeMark(kind: .armed, at: date, attempt: s.attempt, ordinal: i + 1))
        }
        return marks
    }

    // MARK: Writing to one morning

    /// Writes into one particular morning (ringing or unfinished) and attempt.
    mutating func updateMorning(_ key: MorningKey, at now: Date, _ body: (inout WakeSession) -> Void) {
        let id = key.configID
        if var s = sessions[id], s.key(id) == key, !s.completed {
            body(&s); sessions[id] = s
        } else if var list = unfinished[id], let i = list.firstIndex(where: { $0.key(id) == key }) {
            body(&list[i]); unfinished[id] = list
        }
    }

    /// Writes into whichever morning (ringing or unfinished) the config is in.
    mutating func updateMorning(_ id: UUID, at now: Date, _ body: (inout WakeSession) -> Void) {
        guard let s = morning(for: id, at: now) else { return }
        updateMorning(s.key(id), at: now, body)
    }

    /// A layer's partial input, written only into its own morning and attempt, at its own layer.
    mutating func saveProgress(_ key: MorningKey, layer: Int, target: String?, partial: Double?, entry: String?, at now: Date) {
        updateMorning(key, at: now) { s in
            guard (s.progress?.solved ?? 0) == layer else { return }
            s.progress = MissionProgress(solved: layer, target: target, partial: partial, entry: entry)
        }
    }

    /// One morning and attempt as stored, open or not (nil once it has been replaced or cleared).
    func session(_ key: MorningKey) -> WakeSession? {
        let id = key.configID
        if let s = sessions[id], s.key(id) == key { return s }
        return unfinished[id]?.first { $0.key(id) == key }
    }

    /// Releases layer `layer` and moves on — only if that layer is the current one, so a
    /// double tap (or a stale screen) cannot advance twice. Returns whether it advanced.
    @discardableResult
    mutating func advance(_ key: MorningKey, from layer: Int, at now: Date) -> Bool {
        var advanced = false
        updateMorning(key, at: now) { s in
            let current = s.progress?.solved ?? 0
            guard current == layer else { return }
            s.progress = MissionProgress(solved: layer + 1)
            advanced = true
        }
        return advanced
    }

    @discardableResult
    mutating func advance(_ id: UUID, from layer: Int, at now: Date) -> Bool {
        guard let s = morning(for: id, at: now) else { return false }
        return advance(s.key(id), from: layer, at: now)
    }

    /// Erases an alarm. A morning it is in stays open (with the chain it rang with) until it is
    /// finished or stopped.
    mutating func removeAlarm(_ id: UUID, now: Date) {
        settle(now: now)
        configs.removeAll { $0.id == id }
        if let s = sessions[id], !(s.isActive(at: now) || s.checkLapsed(at: now)) { sessions[id] = nil }
    }

    // MARK: History

    /// Log a morning, keeping the list bounded.
    mutating func record(_ entry: WakeRecord) {
        history.append(entry)
        if history.count > WakeRecord.limit { history.removeFirst(history.count - WakeRecord.limit) }
    }

    /// The record of one morning (its first ring). Only when no morning is named (older state)
    /// is it the alarm's latest; a named morning never falls back to another date's record.
    func recordIndex(configID: UUID, morningAt: Date?) -> Int? {
        guard let morningAt else { return history.lastIndex { $0.configID == configID } }
        return history.lastIndex { $0.configID == configID && $0.ringAt == morningAt }
    }

    /// The wake-up check result belongs to the morning and attempt it followed. Each leaves exactly
    /// what it establishes: an answer in Rise its answer at its own time, an elapsed window its
    /// miss. Neither proves when (or whether) the check's alert was delivered, so neither writes a
    /// ring. Only an alert Rise actually saw (`observed`) is kept, at the time it was seen, as with
    /// the backups; otherwise the appointment stays open.
    mutating func recordCheck(configID: UUID, morningAt: Date? = nil, attempt: Int = 0, _ result: WakeRecord.Check,
                              checkAt: Date? = nil, at: Date? = nil, observed: (at: Date, evidence: RingEvidence)? = nil) {
        guard let index = recordIndex(configID: configID, morningAt: morningAt) else { return }
        history[index].check = result
        guard let checkAt, let at else { return }
        var marks = history[index].marks ?? []
        if let observed {
            marks.append(WakeMark(kind: .checkRang, at: checkAt, attempt: attempt, observedAt: observed.at, evidence: observed.evidence))
        }
        marks.append(WakeMark(kind: result == .passed ? .checkPassed : .checkMissed, at: at, attempt: attempt, appointment: checkAt))
        history[index].marks = marks
    }

    /// Adds events to one morning's record (by default the alarm's latest), skipping ones already there.
    mutating func mark(configID: UUID, morningAt: Date? = nil, _ marks: WakeMark...) {
        guard let index = recordIndex(configID: configID, morningAt: morningAt) else { return }
        var all = history[index].marks ?? []
        for m in marks where !all.contains(m) { all.append(m) }
        history[index].marks = all
    }

    // MARK: Merging a sync's results

    /// A sync plans against a snapshot (`base`) and waits for AlarmKit; meanwhile the person may
    /// solve a layer, finish, stop or edit. Its results (`planned`) are merged into the current
    /// state instead of overwriting it: newer progress, completion and edits win, and only what
    /// AlarmKit accepted is added to the morning it was armed for. Returns alarms that were
    /// accepted for a morning that has since ended (to cancel).
    @discardableResult
    static func mergeSync(_ current: inout PersistedState, base: PersistedState, planned: PersistedState) -> [UUID] {
        // Configs: what the sync changed (a spent Nap removed, a rung one-off switched off) applies
        // only to alarms nobody edited meanwhile.
        var configs: [AlarmConfig] = []
        for c in current.configs {
            let b = base.config(c.id)
            if b == c {
                if let p = planned.config(c.id) { configs.append(p) }
            } else {
                configs.append(c)
            }
        }
        current.configs = configs
        current.scheduledMain = planned.scheduledMain
        // A check that lapsed inside the plan keeps the identity of where it went.
        for h in planned.handovers where !current.handovers.contains(where: { $0.check == h.check }) { current.noteHandover(h) }
        current.mainArming = planned.mainArming

        var stale: [UUID] = []
        let ids = Set(current.sessions.keys).union(planned.sessions.keys).union(base.sessions.keys)
            .union(planned.scheduledBackups.keys).union(current.scheduledBackups.keys)
        for id in ids {
            let c = current.sessions[id], b = base.sessions[id], p = planned.sessions[id]
            let fromPlan: Bool
            if c == b {
                current.sessions[id] = p
                fromPlan = true
            } else if var c, let p, c.key(id) == p.key(id), c.phase == p.phase, !c.completed {
                // Same morning, newer progress: add only what AlarmKit accepted or withdrew.
                let before = b?.armed ?? [:]
                for k in before.keys where p.armed[k] == nil { c.armed[k] = nil }
                for (k, v) in p.armed where before[k] != v { c.armed[k] = v }
                current.sessions[id] = c
                fromPlan = true
            } else {
                fromPlan = false
            }
            if fromPlan, current.scheduledBackups[id] == base.scheduledBackups[id] {
                current.scheduledBackups[id] = planned.scheduledBackups[id]
            } else {
                // The morning ended (or was re-planned) while this sync was out: whatever it got
                // accepted for the old morning must not ring.
                let kept = current.scheduledBackups[id] ?? [:]
                for (alarm, date) in planned.scheduledBackups[id] ?? [:] where kept[alarm] != date && base.scheduledBackups[id]?[alarm] != date {
                    stale.append(alarm)
                }
            }
        }
        return stale
    }
}

@MainActor
@Observable
final class AlarmStore {
    static let shared = AlarmStore()

    private static let key = "rise.state.v1"
    private let defaults: UserDefaults

    private(set) var state: PersistedState

    /// Set by the "Mission" alarm button (or the in-app banner); the UI presents the mission.
    var pendingMission: PendingMission? {
        didSet {
            if let key = pendingMission?.morning, pendingMission?.preview == false { selectedMorning = key }
            // A finished test's screen (its finale) closed: its snapshot and photo copies go.
            if let old = oldValue?.testID, old != pendingMission?.testID { FoilTestChain.closed(old) }
        }
    }

    /// The morning the person last opened (from an alarm, Resume, the crease or capture): it keeps
    /// the reserved lower strip, the crease and Resume while the week is in view, and foreground
    /// entry returns to it, until it closes. Persisted (Week, backgrounding and relaunch keep it).
    var selectedMorning: MorningKey? {
        get { state.selected }
        set { if newValue != state.selected { mutate { $0.selected = newValue } } }
    }

    /// The finale has been seen: a later launch does not reopen it.
    func finaleSeen() {
        guard let f = state.finish, !f.seen else { return }
        mutate { $0.finish?.seen = true }
    }

    /// The morning an action on `id` belongs to: the one on screen, else the alarm's open morning.
    func boundMorning(for id: UUID, now: Date = Date()) -> MorningKey? {
        if let p = pendingMission, p.configID == id, !p.preview, let key = p.morning { return key }
        return state.morning(for: id, at: now)?.key(id)
    }

    /// Missions already solved in this morning's chain (by config ID). Backed by the persisted
    /// progress of the occurrence itself, so a relaunch resumes where the morning stands.
    var missionProgress: [UUID: Int] {
        get {
            let now = Date()
            var out: [UUID: Int] = [:]
            for c in state.configs { if let p = progress(for: c.id, now: now) { out[c.id] = p.solved } }
            return out
        }
        set {
            let now = Date()
            mutate { st in
                for c in st.configs where newValue[c.id] != st.morning(for: c.id, at: now)?.progress?.solved {
                    st.updateMorning(c.id, at: now) { $0.progress = newValue[c.id].map { MissionProgress(solved: $0) } }
                }
            }
        }
    }

    /// A layer's saved progress. Named by the morning (occurrence and attempt) its layer was opened
    /// for, it reads only that morning, never another morning or attempt of the same alarm.
    func progress(for id: UUID, morning: MorningKey? = nil, now: Date = Date()) -> MissionProgress? {
        (morning ?? boundMorning(for: id, now: now)).flatMap { state.morning($0, at: now) }?.progress
    }

    /// Keeps the current layer's target, partial progress and entered input. Bound to the morning,
    /// attempt and layer that produced it: a queued write (a step count, a motion sample, an entry)
    /// that arrives after that morning restarted, or after another morning took the screen, lands
    /// nowhere.
    func saveProgress(for id: UUID, layer: Int, target: String?, partial: Double?, entry: String? = nil,
                      morning: MorningKey? = nil, now: Date = Date()) {
        guard let key = morning ?? boundMorning(for: id, now: now) else { return }
        mutate { $0.saveProgress(key, layer: layer, target: target, partial: partial, entry: entry, at: now) }
    }

    /// The morning an incoming ring opens, starting its occurrence's morning if the app was
    /// closed through it (see PersistedState.resolveRing).
    func resolveRing(alarm: UUID, configID: UUID, armedFor: MorningKey? = nil, now: Date = Date()) -> MorningKey? {
        var next = state
        let key = next.resolveRing(alarm: alarm, configID: configID, armedFor: armedFor, at: now)
        if next.sessions != state.sessions || next.unfinished != state.unfinished || next.history != state.history
            || next.handovers != state.handovers {
            mutate { $0 = next }
        }
        return key
    }

    /// Brings the stored mornings up to date with the clock (see PersistedState.settle).
    func settle(now: Date = Date()) {
        var next = state
        next.settle(now: now)
        if next.sessions != state.sessions || next.unfinished != state.unfinished || next.history != state.history {
            mutate { $0 = next }
        }
    }

    /// Mornings still open: ringing ones first, then silent unfinished chains (with the alarm as it rang).
    func openMornings(now: Date = Date()) -> [(AlarmConfig, WakeSession)] {
        state.openMornings(at: now).compactMap { m in state.heldConfig(m.id, m.session).map { ($0, m.session) } }
    }

    /// Everything the emergency stop covers: open mornings, then promised checks that haven't rung.
    func outstandingMornings(now: Date = Date()) -> [(AlarmConfig, WakeSession)] {
        Self.selectedFirst(openMornings(now: now) + pendingChecks(now: now).map { c, s in (s.held ?? c, s) }, selectedMorning)
    }

    /// The opened morning first (when it is still among them), the rest in their own order.
    static func selectedFirst(_ list: [(AlarmConfig, WakeSession)], _ selected: MorningKey?) -> [(AlarmConfig, WakeSession)] {
        guard let selected, let i = list.firstIndex(where: { $0.0.id == selected.configID && $0.1.key(selected.configID) == selected }) else { return list }
        var out = list
        let s = out.remove(at: i)
        out.insert(s, at: 0)
        return out
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode(PersistedState.self, from: data) {
            state = decoded
        } else {
            state = PersistedState()
        }
    }

    var configs: [AlarmConfig] {
        state.configs.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }

    func config(id: UUID) -> AlarmConfig? {
        state.configs.first { $0.id == id }
    }

    func session(for id: UUID) -> WakeSession? { state.sessions[id] }

    func upsert(_ config: AlarmConfig) {
        var config = config
        let now = Date()
        // A morning already ringing holds the alarm as it rang before the edit lands.
        state.settle(now: now)
        if !config.repeats {
            // Re-arm a one-shot for the next time its hour:minute comes around.
            let stale: Bool = {
                guard let date = config.oneShotDate, date > now else { return true }
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                return parts.hour != config.hour || parts.minute != config.minute
            }()
            if config.enabled, stale {
                config.oneShotDate = WakePlanner.nextDate(hour: config.hour, minute: config.minute, after: now)
            }
        } else {
            config.oneShotDate = nil
        }
        if let index = state.configs.firstIndex(where: { $0.id == config.id }) {
            state.configs[index] = config
        } else {
            state.configs.append(config)
        }
        save()
    }

    func delete(id: UUID) {
        let photos = [config(id: id)?.photoID].compactMap { $0 } + (config(id: id)?.missions.compactMap(\.photoID) ?? [])
        state.removeAlarm(id, now: Date())
        for p in Set(photos).subtracting(state.photosInUse) { PhotoStore.delete(p) }
        save()
    }

    func mutate(_ body: (inout PersistedState) -> Void) {
        body(&state)
        save()
    }

    /// Open mornings a person can act on (ringing chains, a ringing check, silent unfinished ones):
    /// every entry point (launch, Resume, a backup, the week's crease) reaches the same
    /// occurrence and attempt through this.
    func activeSessions(now: Date = Date()) -> [(AlarmConfig, WakeSession)] {
        Self.selectedFirst(openMornings(now: now).filter { !$0.1.checkLapsed(at: now) }, selectedMorning)
    }

    /// Wake-up checks that haven't rung yet.
    func pendingChecks(now: Date = Date()) -> [(AlarmConfig, WakeSession)] {
        state.sessions.compactMap { id, session in
            guard session.isCheckPending(at: now), let config = state.heldConfig(id, session) else { return nil }
            return (config, session)
        }
        .sorted { $0.1.occurrence < $1.1.occurrence }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: Self.key)
        }
    }
}

/// A morning's finish, persisted at the instant it happened (the last target met, the check
/// answered, the emergency stop held through): when, with what contact, and the check it actually
/// armed. The finale reads this rather than recomputing it, so a kill during the release, or a
/// reopening minutes later, shows the same finish and the same check.
struct FinishReceipt: Codable, Equatable, Sendable {
    var morning: MorningKey
    var label: String
    var at: Date
    var escaped: Bool
    var wasCheck: Bool
    /// The wake-up check this finish armed. nil: none (off, an escape, a check answered), or
    /// suppressed because another morning of the same alarm is ringing or owes its own check.
    var checkAt: Date?
    /// The morning's first ring.
    var ringAt: Date
    /// The finishing contact, as measured: normalized position, and radius and slip in points.
    var x: Double?
    var y: Double?
    var contact: FinishContact?
    var print: TouchPrint?
    /// The finale was shown to the end (or dismissed): nothing to reopen.
    var seen = false
    /// The missed-check deadline intended with the check (the restarted attempt's first ring).
    var deadlineAt: Date? = nil
    /// Whether AlarmKit accepted the check itself, and its missed-check deadline (nil: no answer
    /// yet). `checkAt` is the intended time, saved at the finish; only acceptance makes it a promise.
    var checkArmed: Bool? = nil
    var deadlineArmed: Bool? = nil
    /// How the last layer was finished: true without a finger (Walk, Shake, Scan as such), false by
    /// touch (a Math substitute included). Kept so a relaunched finale shows the same meeting.
    var handsFree: Bool? = nil
    /// Why AlarmKit gave no answer at all for the latest attempt to arm (nil: it answered, or
    /// hasn't been asked yet).
    var armingProblem: ArmingProblem? = nil

    enum ArmingProblem: String, Codable, Sendable {
        /// Alarms are not allowed for the app: nothing was submitted.
        case denied
        /// The phone's alarms could not be read back, so nothing can be verified.
        case unverified
    }

    /// What the finale engraves about the check, one or two lines: its time only once the phone
    /// holds both the check and its deadline; while AlarmKit answers, that it is being armed;
    /// otherwise what actually happened (permission denied, an unverified result, or exactly the
    /// appointments refused, both named when both are missing). nil: no check was intended.
    var checkLine: String? {
        guard let checkAt else { return nil }
        let at = FoilText.time(checkAt)
        let deadline = deadlineAt.map { FoilText.time($0) }
        // Read inside the app: the second line is what touching it does there.
        switch armingProblem {
        case .denied: return "Check at \(at) not armed · alarms are off\nTouch here to open Settings"
        case .unverified: return "Check at \(at) · not confirmed by the phone\nTouch here to check again"
        case nil: break
        }
        let checkMissing = checkArmed == false
        let deadlineMissing = deadlineArmed == false && deadline != nil
        if checkMissing, deadlineMissing, let deadline {
            return "Check \(at) and missed-check \(deadline) not armed\nTouch here to arm them again"
        }
        if checkMissing { return "Check at \(at) not armed\nTouch here to arm it again" }
        if deadlineMissing, let deadline {
            return "Check at \(at) · missed-check \(deadline) not armed\nTouch here to arm it again"
        }
        return checkHeld ? "Check at \(at)" : "Check at \(at) · arming"
    }

    /// What touching the finale's check line does, when it reports a problem.
    enum CheckAction: Equatable { case openSettings, armAgain }

    var checkAction: CheckAction? {
        guard checkAt != nil else { return nil }
        if armingProblem == .denied { return .openSettings }
        if armingProblem == .unverified || checkArmed == false || (deadlineArmed == false && deadlineAt != nil) { return .armAgain }
        return nil
    }

    /// The phone holds every appointment the check needs.
    var checkHeld: Bool { checkAt != nil && checkArmed == true && (deadlineAt == nil || deadlineArmed == true) }

    /// Folds AlarmKit's answer into the receipt: `scheduled` is what the alarm holds after a sync,
    /// `failed` what was submitted and refused. A refusal keeps the intended time; a later sync
    /// accepted at that same time makes it held.
    mutating func noteArming(scheduled: [UUID: Date], failed: Set<UUID>) {
        let checkID = WakePlanner.checkID(configID: morning.configID)
        let deadlineID = WakePlanner.deadlineID(configID: morning.configID)
        // AlarmKit answered: whatever kept it from answering before no longer applies.
        armingProblem = nil
        if let checkAt {
            if scheduled[checkID] == checkAt { checkArmed = true } else if failed.contains(checkID) { checkArmed = false }
        }
        if let deadlineAt {
            if scheduled[deadlineID] == deadlineAt { deadlineArmed = true } else if failed.contains(deadlineID) { deadlineArmed = false }
        }
    }

    /// How long a finish killed during its release still reopens as its finale.
    static let restoreWindow: TimeInterval = 15 * 60

    /// Reopened as the finale: not yet seen, recent, and its check (if any) still to come. A check
    /// already ringing or lapsed takes over through its own morning instead.
    func restorable(at now: Date) -> Bool {
        !seen && now >= at && now < at.addingTimeInterval(Self.restoreWindow) && checkAt.map { now < $0 } ?? true
    }
}

/// A waking contact's size and slip on the glass (points).
struct FinishContact: Codable, Equatable, Sendable {
    var radius: Double
    var dx: Double
    var dy: Double
}

struct PendingMission: Identifiable, Equatable {
    let id = UUID()
    /// nil for the "test alarm".
    let configID: UUID?
    /// The missions to solve, in order.
    var steps: [MissionStep]
    /// Missions of the chain already solved before this screen opened.
    var startAt: Int = 0
    /// The wake-up check's confirmation (no mission) rather than the mission chain.
    var isCheck: Bool = false
    /// Trying the mission from the home screen: nothing is cancelled when it's solved.
    var preview: Bool = false
    /// A test alarm's own identity (its frozen chain and its AlarmKit alarm).
    var testID: UUID? = nil
    /// The occurrence and attempt this screen belongs to: progress, completion and the
    /// emergency stop act on it and nothing else.
    var morning: MorningKey? = nil
    /// Reopening a finish killed during its release: its own finale, from what was persisted.
    var finish: FinishReceipt? = nil

    var mission: MissionKind { steps.first?.kind ?? .none }

    /// Every layer was committed (a kill during the last release): nothing is left but finishing.
    var allSolved: Bool { !isCheck && !preview && configID != nil && !steps.isEmpty && startAt >= steps.count }
}
