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

    init() {}

    private enum CodingKeys: String, CodingKey { case configs, sessions, scheduledMain, scheduledBackups, history }

    /// Every field optional, so state saved by an older build still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configs = try c.decodeIfPresent([AlarmConfig].self, forKey: .configs) ?? []
        sessions = try c.decodeIfPresent([UUID: WakeSession].self, forKey: .sessions) ?? [:]
        scheduledMain = try c.decodeIfPresent([UUID: String].self, forKey: .scheduledMain) ?? [:]
        scheduledBackups = try c.decodeIfPresent([UUID: [UUID: Date]].self, forKey: .scheduledBackups) ?? [:]
        history = (try? c.decodeIfPresent([WakeRecord].self, forKey: .history)) ?? []
    }

    /// Log a morning, keeping the list bounded.
    mutating func record(_ entry: WakeRecord) {
        history.append(entry)
        if history.count > WakeRecord.limit { history.removeFirst(history.count - WakeRecord.limit) }
    }

    /// The wake-up check result belongs to the morning it followed.
    mutating func recordCheck(configID: UUID, _ result: WakeRecord.Check) {
        guard let index = history.lastIndex(where: { $0.configID == configID }) else { return }
        history[index].check = result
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

    /// Missions already solved in this morning's chain (by config ID), so hiding
    /// the mission screen doesn't make you start over. Not persisted on purpose.
    var missionProgress: [UUID: Int] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode(PersistedState.self, from: data) {
            state = decoded
        } else {
            state = PersistedState()
        }
        migrateCausticExtras()
    }

    /// Key of the retired Caustic sidecar (custom phrase, Hard scan codes, empty
    /// chains), now stored on `AlarmConfig` itself.
    static let legacyCausticExtrasKey = "rise.caustic.extras.v1"

    private struct LegacyCausticExtra: Decodable {
        var phrase: String?
        var extraCodes: [String]?
        var dawnGate: Bool?
    }

    /// Fold the old Caustic sidecar into the configs once, then delete it.
    private func migrateCausticExtras() {
        guard let data = defaults.data(forKey: Self.legacyCausticExtrasKey) else { return }
        defer { defaults.removeObject(forKey: Self.legacyCausticExtrasKey) }
        guard let extras = try? JSONDecoder().decode([UUID: LegacyCausticExtra].self, from: data) else { return }
        var changed = false
        for index in state.configs.indices {
            guard let extra = extras[state.configs[index].id] else { continue }
            var c = state.configs[index]
            if c.typingPhrase == nil, let phrase = extra.phrase, !phrase.isEmpty { c.typingPhrase = phrase }
            if c.scanExtraCodes.isEmpty, let codes = extra.extraCodes, !codes.isEmpty {
                c.scanExtraCodes = Array(codes.filter { $0 != c.scanPayload }.suffix(AlarmConfig.maxScanCodes - 1))
            }
            // The old decoder turned an empty chain back into the default; the
            // sidecar remembered it was empty. A different chain was set elsewhere and wins.
            if extra.dawnGate == true, c.missions == AlarmConfig.defaultMissions { c.missions = [] }
            if c != state.configs[index] {
                state.configs[index] = c
                changed = true
            }
        }
        if changed { save() }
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

    /// Configs whose alarm has rung and whose mission is still open.
    func activeSessions(now: Date = Date()) -> [(AlarmConfig, WakeSession)] {
        configs.compactMap { config in
            guard let session = state.sessions[config.id], session.isActive(at: now) else { return nil }
            return (config, session)
        }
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
    /// nil for a generic test alarm that isn't tied to a stored alarm.
    let configID: UUID?
    /// The missions to solve, in order.
    var steps: [MissionStep]
    /// Missions of the chain already solved before this screen opened.
    var startAt: Int = 0
    /// The wake-up check's confirmation (no mission) rather than the mission chain.
    var isCheck: Bool = false
    /// Trying the mission from the home screen: nothing is cancelled when it's solved.
    var preview: Bool = false
    /// Opened from a test alarm ("TEST 10s"): the alarm's real chain, but solving
    /// it only silences the test alarm. No history, no sessions, no backups touched.
    var isTest: Bool = false

    /// Preview or test: a run that must not touch this morning's alarms or history.
    var isPractice: Bool { preview || isTest }

    var mission: MissionKind { steps.first?.kind ?? .none }
}
