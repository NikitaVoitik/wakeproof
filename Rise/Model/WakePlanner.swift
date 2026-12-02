import CryptoKit
import Foundation

/// One morning's wake-up: the main alarm at `occurrence`, then backups every
/// `interval` seconds from `backupsStart` until the missions are done.
///
/// `count == nil` means "until done": the chain has no last backup. AlarmKit only
/// holds a limited number of alarms, so the scheduler keeps a rolling window of
/// the next few armed and tops it up whenever Rise runs (every Stop runs it).
struct WakeSession: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable {
        /// The alarm itself: finish the missions.
        case mission
        /// The wake-up check after the missions: `occurrence` is when it rings, and
        /// the backups start two minutes later unless you confirm you're up.
        case check
    }

    /// An open-ended chain still gives up eventually, so a forgotten phone doesn't ring all day.
    static let openEndedLimit: TimeInterval = 4 * 3600

    var occurrence: Date
    var backupsStart: Date
    var count: Int?
    var interval: TimeInterval
    var completed: Bool = false
    var phase: Phase = .mission
    /// When the mission screen first opened this morning (for the history).
    var startedAt: Date?
    /// Backups that rang before the chain was last pushed out by a mission.
    var rungBefore: Int = 0
    /// When those earlier backups rang (for the history map).
    var rungTimes: [Date] = []
    /// 0 for the first try this morning; +1 each time a missed wake-up check restarts mission one.
    var attempt: Int = 0
    /// Where this occurrence's chain stands, so a relaunch resumes the same layer and target.
    var progress: MissionProgress?
    /// When a missed wake-up check closed and restarted the chain (this attempt's start).
    var checkMissedAt: Date?

    init(occurrence: Date, backupsStart: Date, count: Int?, interval: TimeInterval, completed: Bool = false, phase: Phase = .mission) {
        self.occurrence = occurrence
        self.backupsStart = backupsStart
        self.count = count
        self.interval = interval
        self.completed = completed
        self.phase = phase
    }

    private enum CodingKeys: String, CodingKey { case occurrence, backupsStart, count, interval, completed, phase, startedAt, rungBefore, rungTimes, attempt, progress, checkMissedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        occurrence = try c.decode(Date.self, forKey: .occurrence)
        backupsStart = try c.decode(Date.self, forKey: .backupsStart)
        count = try c.decodeIfPresent(Int.self, forKey: .count)
        interval = try c.decode(TimeInterval.self, forKey: .interval)
        completed = try c.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        phase = try c.decodeIfPresent(Phase.self, forKey: .phase) ?? .mission
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt)
        rungBefore = try c.decodeIfPresent(Int.self, forKey: .rungBefore) ?? 0
        rungTimes = (try? c.decodeIfPresent([Date].self, forKey: .rungTimes)) ?? []
        attempt = (try? c.decodeIfPresent(Int.self, forKey: .attempt)) ?? 0
        progress = try? c.decodeIfPresent(MissionProgress.self, forKey: .progress)
        checkMissedAt = try? c.decodeIfPresent(Date.self, forKey: .checkMissedAt)
    }

    /// Every backup that has rung this session, with its time, across mission deferrals.
    func rungBackupDates(at now: Date) -> [Date] {
        rungTimes + (0..<firedBackups(at: now)).map(backupDate)
    }

    /// Every backup that has rung this session, across mission deferrals.
    func totalRung(at now: Date) -> Int { rungBefore + firedBackups(at: now) }

    var isOpenEnded: Bool { count == nil }

    func backupDate(_ index: Int) -> Date { backupsStart.addingTimeInterval(Double(index) * interval) }

    /// How many backups exist in total (open-ended: up to the give-up point).
    private var totalBackups: Int {
        if let count { return max(count, 0) }
        return max(Int(Self.openEndedLimit / max(interval, 1)), 0)
    }

    /// For fixed chains: every backup. For open-ended ones: up to the give-up point.
    var backupDates: [Date] { (0..<totalBackups).map(backupDate) }

    /// The next `limit` backups after `now`, with their index in the chain.
    func upcomingBackups(after now: Date, limit: Int) -> [(index: Int, date: Date)] {
        guard limit > 0 else { return [] }
        let elapsed = now.timeIntervalSince(backupsStart)
        var index = elapsed < 0 ? 0 : Int(elapsed / max(interval, 1))
        var result: [(Int, Date)] = []
        while result.count < limit, index < totalBackups {
            let date = backupDate(index)
            if date > now { result.append((index, date)) }
            index += 1
        }
        return result
    }

    func nextBackup(after now: Date) -> Date? { upcomingBackups(after: now, limit: 1).first?.date }

    /// Backups that have already rung.
    func firedBackups(at now: Date) -> Int {
        guard now >= backupsStart else { return 0 }
        return min(Int(now.timeIntervalSince(backupsStart) / max(interval, 1)) + 1, totalBackups)
    }

    /// Backups still to come; nil when the chain is open-ended.
    func remainingBackups(at now: Date) -> Int? {
        guard count != nil else { return nil }
        return totalBackups - firedBackups(at: now)
    }

    /// When the last alarm of this session rings.
    var end: Date { totalBackups > 0 ? backupDate(totalBackups - 1) : occurrence }

    /// The main alarm (or the check) has rung and isn't dealt with yet.
    func isActive(at now: Date) -> Bool {
        !completed && occurrence <= now && now <= end.addingTimeInterval(60)
    }

    /// The chain rang and was never finished, and its backups are spent: it stays open, silently,
    /// until it is finished or the day has clearly moved on.
    func isUnfinished(at now: Date) -> Bool {
        !completed && phase == .mission && occurrence <= now && !isActive(at: now)
            && now < occurrence.addingTimeInterval(WakePlanner.unfinishedLimit)
    }

    /// The wake-up check rang and its confirmation window closed without "I'm up".
    func checkLapsed(at now: Date) -> Bool {
        phase == .check && !completed && now >= backupsStart
    }

    /// A wake-up check that hasn't rung yet.
    func isCheckPending(at now: Date) -> Bool {
        phase == .check && !completed && now < occurrence
    }

    /// Ringing the check: you may confirm without a mission until the backups start.
    func acceptsConfirmation(at now: Date) -> Bool {
        phase == .check && !completed && occurrence <= now && now < backupsStart
    }
}

/// Pure scheduling logic, kept free of AlarmKit so it can be unit-tested.
enum WakePlanner {
    /// Seconds you get to finish a mission before the next backup rings.
    static let missionGrace: TimeInterval = 120
    /// Backups that stay armed while a mission is in progress, even if the
    /// original chain was almost used up.
    static let minimumBackupsDuringMission = 3

    static func nextOccurrence(of config: AlarmConfig, after date: Date, calendar: Calendar = .current) -> Date? {
        guard config.repeats else {
            guard let oneShot = config.oneShotDate, oneShot > date else { return nil }
            return oneShot
        }
        return config.weekdays.compactMap { day in
            calendar.nextDate(
                after: date,
                matching: DateComponents(hour: config.hour, minute: config.minute, second: 0, weekday: day.rawValue),
                matchingPolicy: .nextTime
            )
        }.min()
    }

    /// The next date matching hour:minute, used when a one-shot alarm is (re)enabled.
    static func nextDate(hour: Int, minute: Int, after date: Date, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime)
    }

    /// Seconds between a wake-up check ringing and its backups starting.
    static let checkWindow: TimeInterval = 120
    /// Backups armed ahead of time for an open-ended chain, when the budget allows.
    static let openEndedWindow = 20

    static func backupCount(for config: AlarmConfig) -> Int? {
        config.backupsUntilDone ? nil : max(config.backupCount, 0)
    }

    static func freshSession(for config: AlarmConfig, after now: Date, calendar: Calendar = .current) -> WakeSession? {
        guard let occurrence = nextOccurrence(of: config, after: now, calendar: calendar) else { return nil }
        let interval = TimeInterval(max(config.backupIntervalMinutes, 1) * 60)
        return WakeSession(
            occurrence: occurrence,
            backupsStart: occurrence.addingTimeInterval(interval),
            count: backupCount(for: config),
            interval: interval
        )
    }

    /// The wake-up check that follows finished missions, or nil when it's off.
    static func checkSession(for config: AlarmConfig, completedAt now: Date) -> WakeSession? {
        guard config.wakeCheckMinutes > 0 else { return nil }
        let check = now.addingTimeInterval(TimeInterval(config.wakeCheckMinutes * 60))
        return WakeSession(
            occurrence: check,
            backupsStart: check.addingTimeInterval(checkWindow),
            count: backupCount(for: config),
            interval: TimeInterval(max(config.backupIntervalMinutes, 1) * 60),
            phase: .check
        )
    }

    /// Decide which session should be armed right now.
    /// - Keeps a session whose main alarm already rang and whose mission is still open.
    /// - Otherwise plans the next occurrence from the current config (so edits apply immediately).
    static func plan(config: AlarmConfig, existing: WakeSession?, now: Date, calendar: Calendar = .current) -> WakeSession? {
        guard config.enabled else { return nil }
        if let existing, existing.isActive(at: now) || existing.isCheckPending(at: now) {
            return existing
        }
        return freshSession(for: config, after: now, calendar: calendar)
    }

    /// Called when the mission screen opens: push the remaining backups out so the
    /// next one doesn't interrupt the mission, but keep enough of them armed that
    /// walking away from the mission still gets you woken up.
    static func deferForMission(_ session: WakeSession, now: Date) -> WakeSession {
        // A check's confirmation deadline is absolute; a spent chain stays silent.
        guard session.phase == .mission, session.isActive(at: now) else { return session }
        var s = session
        s.rungBefore = session.totalRung(at: now)
        s.rungTimes = session.rungBackupDates(at: now)
        if s.startedAt == nil { s.startedAt = now }
        if let remaining = session.remainingBackups(at: now) {
            s.count = max(remaining, minimumBackupsDuringMission)
        }
        s.backupsStart = now.addingTimeInterval(missionGrace)
        return s
    }

    /// How long an unfinished, silent chain stays open for finishing late.
    static let unfinishedLimit: TimeInterval = 16 * 3600

    /// A lapsed wake-up check: the confirmation closes and mission one returns with a fresh
    /// backup plan starting at the deadline (the alarms the check already armed). The earlier
    /// attempt stays in the history; this is attempt + 1.
    static func restartAfterMissedCheck(_ session: WakeSession, config: AlarmConfig) -> WakeSession {
        let deadline = session.backupsStart
        var s = WakeSession(occurrence: deadline, backupsStart: deadline, count: backupCount(for: config),
                            interval: TimeInterval(max(config.backupIntervalMinutes, 1) * 60))
        s.attempt = session.attempt + 1
        s.checkMissedAt = deadline
        return s
    }

    /// Backup alarm IDs are derived from the config ID so they can be found and
    /// cancelled later without extra bookkeeping.
    static func backupID(configID: UUID, index: Int) -> UUID {
        let digest = SHA256.hash(data: Data("\(configID.uuidString)#backup#\(index)".utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50 // version 5-style
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // RFC 4122 variant
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// The wake-up check's own alarm.
    static func checkID(configID: UUID) -> UUID { backupID(configID: configID, index: -1) }

    /// How many backups a session would like armed right now.
    static func wantedBackups(_ session: WakeSession, now: Date) -> Int {
        session.remainingBackups(at: now) ?? openEndedWindow
    }

    /// The backup IDs for a session, paired with their fire dates. Only future ones, at most `limit`.
    static func desiredBackups(configID: UUID, session: WakeSession, now: Date, limit: Int = .max) -> [UUID: Date] {
        var result: [UUID: Date] = [:]
        for (index, date) in session.upcomingBackups(after: now, limit: min(limit, 500)) {
            result[backupID(configID: configID, index: index)] = date
        }
        return result
    }

    /// Splits the AlarmKit budget between sessions: everyone gets a few, then the
    /// soonest sessions are filled up first. Returns backups per config ID.
    static func allocate(budget: Int, wants: [(id: UUID, at: Date, want: Int)], floor: Int = 5) -> [UUID: Int] {
        var left = max(budget, 0)
        var result: [UUID: Int] = [:]
        let ordered = wants.sorted { $0.at < $1.at }
        for w in ordered {
            let n = min(w.want, floor, left)
            result[w.id] = n
            left -= n
        }
        for w in ordered where left > 0 {
            let extra = min(w.want - (result[w.id] ?? 0), left)
            result[w.id, default: 0] += extra
            left -= extra
        }
        return result
    }
}

/// Where one occurrence's mission chain stands. Persisted inside its session, so it belongs to
/// that morning and that attempt, and survives relaunch.
struct MissionProgress: Codable, Equatable, Sendable {
    /// Layers already released.
    var solved: Int = 0
    /// The current layer's target (an equation, a sequence, a layout), encoded by the mission.
    var target: String?
    /// Meaningful partial progress on the current layer (steps walked, cycles shaken, tiles entered).
    var partial: Double?

    init(solved: Int = 0, target: String? = nil, partial: Double? = nil) {
        self.solved = solved
        self.target = target
        self.partial = partial
    }
}
