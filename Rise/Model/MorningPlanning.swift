import Foundation

// MARK: Planning (pure)

extension PersistedState {
    /// The scheduling decisions a sync makes, without AlarmKit (testable):
    /// - settles the clock;
    /// - spent Naps and quick alarms go, unless a morning or a promised check still needs them;
    /// - a one-off switches itself off once it has rung (its morning and check stay);
    /// - each alarm's morning is planned: a ringing morning or a pending check is kept whatever
    ///   the switch says, otherwise the next occurrence of the alarm as it is now.
    /// Mornings of erased alarms stay open until finished or stopped.
    mutating func reconcile(now: Date, calendar: Calendar = .current) {
        settle(now: now)
        let snapshot = self
        configs.removeAll { c in
            c.isQuick && (c.oneShotDate ?? .distantPast) <= now
                && snapshot.sessions[c.id].map { $0.isActive(at: now) || $0.isCheckPending(at: now) } != true
                && snapshot.morning(for: c.id, at: now) == nil   // an unfinished Nap keeps its chain
        }
        for index in configs.indices {
            var config = configs[index]
            let existing = sessions[config.id]
            if config.enabled, !config.repeats, let date = config.oneShotDate, date <= now,
               existing.map({ $0.isActive(at: now) || $0.isCheckPending(at: now) }) != true {
                config.enabled = false
                configs[index] = config
            }
            sessions[config.id] = WakePlanner.plan(config: config, existing: existing, now: now, calendar: calendar)
        }
        let ids = Set(configs.map(\.id))
        for (id, s) in sessions where !ids.contains(id) {
            if !(s.isActive(at: now) || s.isCheckPending(at: now)) { sessions[id] = nil }
        }
    }
}

extension PersistedState {
    /// Erased alarms whose morning is still ringing or owes a check: their chain is kept as it
    /// rang (the held config), so sync keeps their backups armed until the morning ends.
    func openOrphans(now: Date) -> [AlarmConfig] {
        let ids = Set(configs.map(\.id))
        return sessions.compactMap { id, s in
            guard !ids.contains(id), s.isActive(at: now) || s.isCheckPending(at: now), var held = s.held else { return nil }
            held.id = id
            return held
        }
        .sorted { $0.id.uuidString < $1.id.uuidString }
    }
}

/// What the system actually holds for a chain, as Rise can state it truthfully.
enum ChainCoverage: Equatable, Sendable {
    /// No backups were asked for.
    case noBackups
    /// Backups are planned but none is armed.
    case none(planned: Int?)
    /// Fewer armed than the chain still promises.
    case partial(armed: Int, of: Int)
    /// Every remaining backup is armed, the last at `through`.
    case full(count: Int, through: Date)
    /// Until done: armed through `through`; Rise arms more while it is open.
    case rolling(through: Date)

    init(_ s: WakeSession, now: Date) {
        if s.count == 0 { self = .noBackups; return }
        let ahead = s.armed.values.filter { $0 > now }
        guard let last = ahead.max() else { self = .none(planned: s.plannedAhead(after: now)); return }
        guard let planned = s.plannedAhead(after: now) else { self = .rolling(through: last); return }
        if planned == 0 { self = .noBackups; return }
        self = ahead.count < planned ? .partial(armed: ahead.count, of: planned) : .full(count: planned, through: last)
    }
}

/// Test alarms, each under its own request identity: arming, live or withdrawn. A cancel that
/// lands while AlarmKit is still answering is remembered, so a late acceptance is cancelled at
/// once; no request can withdraw another.
struct TestAlarmLedger: Equatable, Sendable {
    enum Answer: Equatable { case keep, withdraw }

    private(set) var arming: Set<UUID> = []
    private(set) var armed: Set<UUID> = []
    private(set) var withdrawn: Set<UUID> = []

    /// Arming or armed (what a sync must not sweep away).
    var live: Set<UUID> { arming.union(armed) }

    mutating func begin(_ id: UUID) {
        withdrawn.remove(id)
        arming.insert(id)
    }

    /// AlarmKit accepted `id`: keep it, or cancel it now if it was withdrawn meanwhile.
    mutating func accepted(_ id: UUID) -> Answer {
        arming.remove(id)
        if withdrawn.contains(id) { return .withdraw }
        armed.insert(id)
        return .keep
    }

    mutating func failed(_ id: UUID) {
        arming.remove(id)
        armed.remove(id)
    }

    /// Withdraws one request. Returns whether there was anything of it to cancel.
    @discardableResult
    mutating func withdraw(_ id: UUID) -> Bool {
        guard arming.contains(id) || armed.contains(id) else { return false }
        arming.remove(id)
        armed.remove(id)
        withdrawn.insert(id)
        return true
    }
}
