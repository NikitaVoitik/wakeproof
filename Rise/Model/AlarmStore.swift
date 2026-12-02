import Foundation
import Observation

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
    /// Chains that rang, ran out of backups and were never finished: still open, silently.
    var unfinished: [UUID: WakeSession] = [:]

    init() {}

    private enum CodingKeys: String, CodingKey { case configs, sessions, scheduledMain, scheduledBackups, history, unfinished }

    /// Every field optional, so state saved by an older build still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configs = try c.decodeIfPresent([AlarmConfig].self, forKey: .configs) ?? []
        sessions = try c.decodeIfPresent([UUID: WakeSession].self, forKey: .sessions) ?? [:]
        scheduledMain = try c.decodeIfPresent([UUID: String].self, forKey: .scheduledMain) ?? [:]
        scheduledBackups = try c.decodeIfPresent([UUID: [UUID: Date]].self, forKey: .scheduledBackups) ?? [:]
        history = (try? c.decodeIfPresent([WakeRecord].self, forKey: .history)) ?? []
        unfinished = (try? c.decodeIfPresent([UUID: WakeSession].self, forKey: .unfinished)) ?? [:]
    }

    /// The morning a config is in right now: ringing (or its check), else a silent unfinished chain.
    func morning(for id: UUID, at now: Date) -> WakeSession? {
        if let s = sessions[id], s.isActive(at: now) || s.checkLapsed(at: now) { return s }
        if let s = unfinished[id], s.isUnfinished(at: now) { return s }
        return nil
    }

    /// Brings stored mornings up to date with the clock. Pure state, no AlarmKit:
    /// - a lapsed wake-up check records its miss once and restarts mission one;
    /// - a chain whose backups ran out moves aside, still open, so the next morning can be planned;
    /// - an unfinished chain that outlived its day goes into the history as unfinished.
    mutating func settle(now: Date) {
        for config in configs {
            guard let s = sessions[config.id] else { continue }
            if s.checkLapsed(at: now) {
                recordCheck(configID: config.id, .missed, checkAt: s.occurrence, at: s.backupsStart)
                sessions[config.id] = WakePlanner.restartAfterMissedCheck(s, config: config)
            } else if s.isUnfinished(at: now) {
                unfinished[config.id] = s
                sessions[config.id]?.completed = true
            }
        }
        // An unfinished morning stays open until it is finished or stopped; only its own alarm's
        // next ring takes over from it (and then it goes into the history as unfinished).
        for (id, s) in unfinished where s.completed || sessions[id].map({ $0.occurrence > s.occurrence && $0.occurrence <= now }) == true {
            unfinished[id] = nil
            guard !s.completed, let config = configs.first(where: { $0.id == id }) else { continue }
            if s.attempt > 0 {
                // The morning is already in the history from its first attempt: this attempt's
                // rings join it, and its end stays open.
                for m in Self.ringMarks(s, at: s.end) { mark(configID: id, m) }
                continue
            }
            var r = WakeRecord(configID: id, label: config.displayLabel, missions: config.missionSteps,
                               ringAt: s.occurrence, startedAt: s.startedAt, doneAt: nil,
                               backupsRung: s.armedPassed(at: s.end).count, outcome: .unfinished)
            r.marks = Self.ringMarks(s, at: s.end)
            record(r)
        }
    }

    /// The backups a session saw ring, as marks of its attempt (only observed rings carry a time).
    static func ringMarks(_ s: WakeSession, at now: Date) -> [WakeMark] {
        s.observed.filter { $0.value <= now }.sorted { $0.key < $1.key }
            .map { WakeMark(kind: .backup, at: $0.value, attempt: s.attempt) }
    }

    /// Writes into whichever morning (ringing or unfinished) the config is in.
    mutating func updateMorning(_ id: UUID, at now: Date, _ body: (inout WakeSession) -> Void) {
        if var s = sessions[id], s.isActive(at: now) || s.checkLapsed(at: now) {
            body(&s); sessions[id] = s
        } else if var s = unfinished[id], s.isUnfinished(at: now) {
            body(&s); unfinished[id] = s
        }
    }

    /// Releases layer `layer` and moves on — only if that layer is the current one, so a
    /// double tap (or a stale screen) cannot advance twice. Returns whether it advanced.
    @discardableResult
    mutating func advance(_ id: UUID, from layer: Int, at now: Date) -> Bool {
        var advanced = false
        updateMorning(id, at: now) { s in
            let current = s.progress?.solved ?? 0
            guard current == layer else { return }
            s.progress = MissionProgress(solved: layer + 1)
            advanced = true
        }
        return advanced
    }

    /// Log a morning, keeping the list bounded.
    mutating func record(_ entry: WakeRecord) {
        history.append(entry)
        if history.count > WakeRecord.limit { history.removeFirst(history.count - WakeRecord.limit) }
    }

    /// The wake-up check result belongs to the morning it followed.
    mutating func recordCheck(configID: UUID, _ result: WakeRecord.Check, checkAt: Date? = nil, at: Date? = nil) {
        guard let index = history.lastIndex(where: { $0.configID == configID }) else { return }
        history[index].check = result
        // Attempt marks: kept on the same morning, so a restart retains what came before.
        guard let checkAt, let at else { return }
        var marks = history[index].marks ?? []
        let attempt = sessions[configID]?.attempt ?? 0
        marks.append(WakeMark(kind: .checkRang, at: checkAt, attempt: attempt))
        if result == .passed {
            marks.append(WakeMark(kind: .checkPassed, at: at, attempt: attempt))
        } else {
            marks.append(WakeMark(kind: .checkMissed, at: checkAt.addingTimeInterval(WakePlanner.checkWindow), attempt: attempt))
        }
        history[index].marks = marks
    }

    /// Adds one event to the latest morning of a config (the restart's finish, an emergency, a confirming touch).
    mutating func mark(configID: UUID, _ mark: WakeMark) {
        guard let index = history.lastIndex(where: { $0.configID == configID }) else { return }
        history[index].marks = (history[index].marks ?? []) + [mark]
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
    var pendingMission: PendingMission?

    /// Missions already solved in this morning's chain (by config ID). Backed by the persisted
    /// progress of the occurrence itself, so a relaunch resumes where the morning stands.
    var missionProgress: [UUID: Int] {
        get {
            let now = Date()
            var out: [UUID: Int] = [:]
            for c in state.configs { if let p = state.morning(for: c.id, at: now)?.progress { out[c.id] = p.solved } }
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

    func progress(for id: UUID, now: Date = Date()) -> MissionProgress? { state.morning(for: id, at: now)?.progress }

    /// Keeps the current layer's target, partial progress and entered input (same layer only).
    func saveProgress(for id: UUID, layer: Int, target: String?, partial: Double?, entry: String? = nil, now: Date = Date()) {
        mutate { st in
            st.updateMorning(id, at: now) { s in
                guard (s.progress?.solved ?? 0) == layer else { return }
                s.progress = MissionProgress(solved: layer, target: target, partial: partial, entry: entry)
            }
        }
    }

    /// Brings the stored mornings up to date with the clock (see PersistedState.settle).
    func settle(now: Date = Date()) {
        var next = state
        next.settle(now: now)
        if next.sessions != state.sessions || next.unfinished != state.unfinished || next.history != state.history {
            mutate { $0 = next }
        }
    }

    /// Mornings still open: ringing ones first, then silent unfinished chains.
    func openMornings(now: Date = Date()) -> [(AlarmConfig, WakeSession)] {
        configs.compactMap { c in state.morning(for: c.id, at: now).map { (c, $0) } }
            .sorted { $0.1.isActive(at: now) && !$1.1.isActive(at: now) }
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
        if !config.repeats {
            // Re-arm a one-shot for the next time its hour:minute comes around.
            let now = Date()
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
        if let photo = config(id: id)?.photoID { PhotoStore.delete(photo) }
        state.configs.removeAll { $0.id == id }
        state.sessions[id] = nil
        save()
    }

    func mutate(_ body: (inout PersistedState) -> Void) {
        body(&state)
        save()
    }

    /// Configs whose alarm has rung and whose mission is still open: ringing chains first, then
    /// silent unfinished ones. Every entry point (launch, Resume, a backup, the week) goes
    /// through this, so they all reach the same occurrence and attempt.
    func activeSessions(now: Date = Date()) -> [(AlarmConfig, WakeSession)] {
        openMornings(now: now).filter { !$0.1.checkLapsed(at: now) && $0.1.phase == .mission }
    }

    /// Wake-up checks that haven't rung yet.
    func pendingChecks(now: Date = Date()) -> [(AlarmConfig, WakeSession)] {
        configs.compactMap { config in
            guard let session = state.sessions[config.id], session.isCheckPending(at: now) else { return nil }
            return (config, session)
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: Self.key)
        }
    }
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

    var mission: MissionKind { steps.first?.kind ?? .none }
}
