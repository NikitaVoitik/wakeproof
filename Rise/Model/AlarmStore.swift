import Foundation
import Observation

/// Persisted app state. Everything lives in one small JSON blob in UserDefaults,
/// mirrored to the Keychain so alarms come back after the app is deleted and reinstalled.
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
    private let vault: BackupVault

    private(set) var state: PersistedState

    /// Set by the "Mission" alarm button (or the in-app banner); the UI presents the mission.
    var pendingMission: PendingMission?

    /// Missions already solved in this morning's chain (by config ID), so hiding
    /// the mission screen doesn't make you start over. Not persisted on purpose.
    var missionProgress: [UUID: Int] = [:]

    init(defaults: UserDefaults = .standard, vault: BackupVault = KeychainVault()) {
        self.defaults = defaults
        self.vault = vault
        if let data = defaults.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode(PersistedState.self, from: data) {
            state = decoded
            // Builds before the backup existed never wrote one.
            vault.write(data, Self.key)
        } else if let data = vault.read(Self.key),
                  var restored = try? JSONDecoder().decode(PersistedState.self, from: data) {
            // Fresh install over a deleted Rise: iOS dropped its alarms with the app,
            // so nothing is armed. The next sync arms them again once alarms are allowed.
            restored.scheduledMain = [:]
            restored.scheduledBackups = [:]
            state = restored
            save()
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

    /// How long before it rings an alarm stops taking changes.
    static let lockLead: TimeInterval = 60 * 60

    /// An alarm can't be switched off, deleted or edited from an hour before it
    /// rings until its missions (and wake-up check) are done, so a half-asleep you
    /// can't talk your way out of it. Returns when it unlocks, or nil if it isn't locked.
    func lockedUntil(_ config: AlarmConfig, now: Date = Date()) -> Date? {
        guard config.enabled else { return nil }
        if let s = state.sessions[config.id], s.isActive(at: now) || s.isCheckPending(at: now) {
            return s.end.addingTimeInterval(60)
        }
        guard let next = WakePlanner.nextOccurrence(of: config, after: now),
              next.timeIntervalSince(now) <= Self.lockLead else { return nil }
        return next
    }

    func isLocked(_ id: UUID, now: Date = Date()) -> Bool {
        config(id: id).flatMap { lockedUntil($0, now: now) } != nil
    }

    /// Saves a new or changed alarm. Refuses changes to a locked one (returns false).
    @discardableResult
    func upsert(_ config: AlarmConfig) -> Bool {
        if isLocked(config.id) { return false }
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
        return true
    }

    /// Deletes an alarm unless it's locked (returns false).
    @discardableResult
    func delete(id: UUID) -> Bool {
        if isLocked(id) { return false }
        if let photo = config(id: id)?.photoID { PhotoStore.delete(photo) }
        state.configs.removeAll { $0.id == id }
        state.sessions[id] = nil
        save()
        return true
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
            vault.write(data, Self.key)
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

    var mission: MissionKind { steps.first?.kind ?? .none }
}
