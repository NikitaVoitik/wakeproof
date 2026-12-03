import CryptoKit
import Foundation

/// One morning's wake-up: the main alarm at `occurrence`, then backups every
/// `interval` seconds from `backupsStart`, exactly where the person placed them.
/// Nothing moves them: opening the mission, solving a layer or reopening from a
/// backup keeps every appointment. Completion or an emergency releases the rest.
///
/// `count == nil` means "until done": the chain has no last backup. AlarmKit holds a
/// limited number of alarms, so only the next few are armed at a time (`armed`), and
/// Rise arms more whenever it is in the foreground. The armed horizon is the real
/// limit, and it is shown wherever the chain is promised.
struct WakeSession: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable {
        /// The alarm itself: finish the missions.
        case mission
        /// The wake-up check after the missions: `occurrence` is when it rings, and
        /// the backups start two minutes later unless you confirm you're up.
        case check
    }

    var occurrence: Date
    var backupsStart: Date
    var count: Int?
    var interval: TimeInterval
    var completed: Bool = false
    var phase: Phase = .mission
    /// When the mission screen first opened this morning (for the history).
    var startedAt: Date?
    /// 0 for the first try this morning; +1 each time a missed wake-up check restarts mission one.
    var attempt: Int = 0
    /// Where this occurrence's chain stands, so every entry point resumes the same layer and target.
    var progress: MissionProgress?
    /// When a missed wake-up check closed and restarted the chain (this attempt's start).
    var checkMissedAt: Date?
    /// Backups actually handed to AlarmKit (index -> fire date). Only these can ring.
    var armed: [Int: Date] = [:]
    /// Backups whose ring Rise saw (alerting in the foreground, or acted on from the alarm):
    /// index -> when Rise saw it. The appointment itself is `backupDate(index)`; when it was
    /// actually delivered is not known to Rise and is never written here.
    var observed: [Int: Date] = [:]
    /// How each observed ring was seen (index -> evidence).
    var evidence: [Int: RingEvidence] = [:]
    /// A wake-up check's confirmation deadline (the deadline itself rings as the fresh attempt's
    /// first alarm); its backups (`backupsStart`…) are exactly the fresh attempt's.
    var deadline: Date?
    /// The first ring of the morning this session belongs to (attempt 0's occurrence), so every
    /// attempt, check and record of one morning finds the others.
    var origin: Date?
    /// The alarm as it was when this morning rang: its chain, targets, photo references, code and
    /// last night's contact. Edits made afterwards apply to the next morning, not this one.
    var held: AlarmConfig?
    /// A wake-up check's own alert, when Rise actually saw it (alerting in the foreground, or its
    /// own Stop or Mission button): when it was seen, and how. Its appointment is `occurrence`;
    /// when delivery began is not known and is never written here.
    var checkObservedAt: Date?
    var checkEvidence: RingEvidence?

    /// The check's alert as Rise saw it (nil: never seen).
    var checkObservation: (at: Date, evidence: RingEvidence)? {
        checkObservedAt.map { ($0, checkEvidence ?? .alerting) }
    }

    init(occurrence: Date, backupsStart: Date, count: Int?, interval: TimeInterval, completed: Bool = false, phase: Phase = .mission) {
        self.occurrence = occurrence
        self.backupsStart = backupsStart
        self.count = count
        self.interval = interval
        self.completed = completed
        self.phase = phase
    }

    private enum CodingKeys: String, CodingKey { case occurrence, backupsStart, count, interval, completed, phase, startedAt, attempt, progress, checkMissedAt, armed, observed, evidence, deadline, origin, held, checkObservedAt, checkEvidence }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        occurrence = try c.decode(Date.self, forKey: .occurrence)
        backupsStart = try c.decode(Date.self, forKey: .backupsStart)
        count = try c.decodeIfPresent(Int.self, forKey: .count)
        interval = try c.decode(TimeInterval.self, forKey: .interval)
        completed = try c.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        phase = try c.decodeIfPresent(Phase.self, forKey: .phase) ?? .mission
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt)
        attempt = (try? c.decodeIfPresent(Int.self, forKey: .attempt)) ?? 0
        progress = try? c.decodeIfPresent(MissionProgress.self, forKey: .progress)
        checkMissedAt = try? c.decodeIfPresent(Date.self, forKey: .checkMissedAt)
        armed = (try? c.decodeIfPresent([Int: Date].self, forKey: .armed)) ?? [:]
        observed = (try? c.decodeIfPresent([Int: Date].self, forKey: .observed)) ?? [:]
        evidence = (try? c.decodeIfPresent([Int: RingEvidence].self, forKey: .evidence)) ?? [:]
        deadline = try? c.decodeIfPresent(Date.self, forKey: .deadline)
        origin = try? c.decodeIfPresent(Date.self, forKey: .origin)
        held = try? c.decodeIfPresent(AlarmConfig.self, forKey: .held)
        checkObservedAt = try? c.decodeIfPresent(Date.self, forKey: .checkObservedAt)
        checkEvidence = try? c.decodeIfPresent(RingEvidence.self, forKey: .checkEvidence)
    }

    /// Which morning and attempt this is: every entry point, action and record binds to it.
    func key(_ configID: UUID) -> MorningKey {
        MorningKey(configID: configID, occurrence: occurrence, attempt: attempt)
    }

    /// The morning's first ring (attempt 0's occurrence).
    var morningAt: Date { origin ?? occurrence }

    /// The morning whose record this session writes to. A check saved by an older build kept no
    /// origin (its own occurrence is not the morning's): it names none, and the alarm's latest
    /// record is used.
    var recordMorning: Date? { origin ?? (phase == .check ? nil : occurrence) }

    /// When a wake-up check stops accepting "I'm up".
    var confirmBy: Date { deadline ?? backupsStart }

    /// The latest backup Rise saw ring, as (index, when seen).
    var lastObserved: (index: Int, at: Date)? {
        observed.max { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// The next appointment AlarmKit actually holds after `now` (never a merely planned one).
    func nextArmed(after now: Date) -> Date? { armed.values.filter { $0 > now }.min() }

    /// Planned appointments still to come after `now` (nil: until done, no last one).
    func plannedAhead(after now: Date) -> Int? {
        guard let count else { return nil }
        return (0..<max(count, 0)).filter { backupDate($0) > now }.count
    }

    var isOpenEnded: Bool { count == nil }

    func backupDate(_ index: Int) -> Date { backupsStart.addingTimeInterval(Double(index) * interval) }

    /// The backup index whose appointment is `date` (nil when it isn't one of this chain's).
    func index(of date: Date) -> Int? {
        let i = (date.timeIntervalSince(backupsStart) / max(interval, 1)).rounded()
        guard i >= 0, abs(backupDate(Int(i)).timeIntervalSince(date)) < 1 else { return nil }
        if let count, Int(i) >= count { return nil }
        return Int(i)
    }

    /// How many backups the chain has (open-ended: no limit of its own).
    private var totalBackups: Int { count.map { max($0, 0) } ?? Int(Int32.max) }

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

    /// Appointments whose time has come (rung, or due to have rung), as placed.
    func firedBackups(at now: Date) -> Int {
        guard now >= backupsStart else { return 0 }
        return min(Int(now.timeIntervalSince(backupsStart) / max(interval, 1)) + 1, totalBackups)
    }

    /// Armed appointments whose time has passed: the system rang them unless something
    /// stopped it (their delivery is only known where `observed` says so).
    func armedPassed(at now: Date) -> [Int: Date] { armed.filter { $0.value <= now } }

    /// Backups still to come; nil when the chain is open-ended.
    func remainingBackups(at now: Date) -> Int? {
        guard count != nil else { return nil }
        return totalBackups - firedBackups(at: now)
    }

    /// The last appointment AlarmKit actually holds for this chain.
    var armedThrough: Date? { armed.values.max() }

    /// When the last alarm of this session rings. Open-ended: the last armed backup (Rise
    /// arms more whenever it runs), or the planned window before anything is armed.
    var end: Date {
        let floor = max(occurrence, deadline ?? occurrence)
        if let count { return count > 0 ? max(backupDate(count - 1), floor) : floor }
        let window = backupDate(WakePlanner.openEndedWindow - 1)
        return max(armedThrough ?? window, floor)
    }

    /// The main alarm (or the check) has rung and isn't dealt with yet, and rings are still coming.
    func isActive(at now: Date) -> Bool {
        !completed && occurrence <= now && now <= end.addingTimeInterval(60)
    }

    /// The chain rang and was never finished, and its rings are spent: it stays open, silently,
    /// with its chain and target, until it is finished or stopped (or its alarm's next
    /// occurrence takes over).
    func isUnfinished(at now: Date) -> Bool {
        !completed && phase == .mission && occurrence <= now && !isActive(at: now)
    }

    /// The wake-up check rang and its confirmation window closed without "I'm up".
    func checkLapsed(at now: Date) -> Bool {
        phase == .check && !completed && now >= confirmBy
    }

    /// A wake-up check that hasn't rung yet.
    func isCheckPending(at now: Date) -> Bool {
        phase == .check && !completed && now < occurrence
    }

    /// A promised check whose appointments must stay with AlarmKit: before it rings and all through
    /// its answer window, until it is confirmed, stopped or its deadline passes.
    func holdsCheckAppointments(at now: Date) -> Bool {
        phase == .check && !completed && now < confirmBy
    }

    /// Ringing the check: you may confirm without a mission until the backups start.
    func acceptsConfirmation(at now: Date) -> Bool {
        phase == .check && !completed && occurrence <= now && now < confirmBy
    }
}

/// One morning and attempt of one alarm: what launch, Resume, a backup's button, progress,
/// completion and the emergency stop all bind to.
struct MorningKey: Codable, Hashable, Sendable {
    var configID: UUID
    var occurrence: Date
    var attempt: Int
}

extension MorningKey {
    /// The occurrence and attempt as text, carried by a system action (AlarmKit keeps one alarm ID
    /// for a check across every morning, so the ID alone never says which morning armed it).
    /// Exact: the occurrence round-trips to the same instant.
    var token: String { "\(occurrence.timeIntervalSinceReferenceDate)|\(attempt)" }

    init?(configID: UUID, token: String) {
        let parts = token.split(separator: "|")
        guard parts.count == 2, let t = Double(parts[0]), let a = Int(parts[1]) else { return nil }
        self.init(configID: configID, occurrence: Date(timeIntervalSinceReferenceDate: t), attempt: a)
    }
}

/// How Rise knows a backup rang.
enum RingEvidence: String, Codable, Sendable {
    /// Seen alerting while Rise was in the foreground.
    case alerting
    /// The alarm's own Stop button.
    case stopped
    /// The alarm's own Mission button.
    case opened
    /// Answered in Rise ("I'm up" during the check's window).
    case confirmed
    /// The emergency stop held through in Rise.
    case emergency
}

/// Pure scheduling logic, kept free of AlarmKit so it can be unit-tested.
enum WakePlanner {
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
        let deadline = check.addingTimeInterval(checkWindow)
        let interval = TimeInterval(max(config.backupIntervalMinutes, 1) * 60)
        // Armed before Rise leaves: the check, its deadline (which rings as the fresh attempt's
        // first alarm) and the fresh attempt's own configured backups, at exactly the times the
        // restart uses, so the restart adopts them instead of waiting for another foreground.
        var s = WakeSession(
            occurrence: check,
            backupsStart: deadline.addingTimeInterval(interval),
            count: backupCount(for: config),
            interval: interval,
            phase: .check
        )
        s.deadline = deadline
        return s
    }

    /// Decide which session should be armed right now.
    /// - Keeps a session whose main alarm already rang and whose mission is still open.
    /// - Otherwise plans the next occurrence from the current config (so edits apply immediately).
    static func plan(config: AlarmConfig, existing: WakeSession?, now: Date, calendar: Calendar = .current) -> WakeSession? {
        // A morning already ringing, or a promised check, is kept whatever the alarm's switch
        // says now (a one-off or Nap switches itself off once it has rung).
        if let existing, existing.isActive(at: now) || existing.isCheckPending(at: now) {
            return existing
        }
        guard config.enabled else { return nil }
        return freshSession(for: config, after: now, calendar: calendar)
    }

    /// A lapsed wake-up check: the confirmation closes and mission one returns — rung at the
    /// deadline, then the backups placed with the check (the same times, count and interval,
    /// already handed to AlarmKit before Rise left). The earlier attempt stays in the history;
    /// this is attempt + 1. An edit made meanwhile applies to the next morning, never to the
    /// appointments already placed for this one.
    static func restartAfterMissedCheck(_ session: WakeSession, config: AlarmConfig) -> WakeSession {
        let deadline = session.confirmBy
        var s: WakeSession
        if session.deadline != nil {
            s = WakeSession(occurrence: deadline, backupsStart: session.backupsStart, count: session.count, interval: session.interval)
            s.armed = session.armed
            s.observed = session.observed
            s.evidence = session.evidence
        } else {
            // Older state, with no check plan of its own: planned from the alarm as it rang.
            let held = session.held ?? config
            let interval = TimeInterval(max(held.backupIntervalMinutes, 1) * 60)
            s = WakeSession(occurrence: deadline, backupsStart: deadline.addingTimeInterval(interval),
                            count: backupCount(for: held), interval: interval)
        }
        s.attempt = session.attempt + 1
        s.checkMissedAt = deadline
        s.startedAt = deadline
        s.origin = session.origin
        s.held = session.held ?? config
        return s
    }

    /// The check's own alarm and its deadline, as AlarmKit must hold them for `s` at `now`: the
    /// check until it rings, the deadline (the fresh attempt's first ring) all through the answer
    /// window, until confirmation, an emergency stop or the deadline itself.
    static func checkAppointments(_ s: WakeSession, configID: UUID, now: Date) -> [UUID: Date] {
        guard s.holdsCheckAppointments(at: now) else { return [:] }
        var out: [UUID: Date] = [:]
        if s.occurrence > now { out[checkID(configID: configID)] = s.occurrence }
        if let deadline = s.deadline, deadline > now { out[deadlineID(configID: configID)] = deadline }
        return out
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
    /// The check's deadline alarm (the fresh attempt's first ring).
    static func deadlineID(configID: UUID) -> UUID { backupID(configID: configID, index: -2) }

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
    /// What the hand had entered on the current layer (digits, the Memory prefix, typed text).
    var entry: String?
    /// The current layer's target (an equation, a sequence, a layout), encoded by the mission.
    var target: String?
    /// Meaningful partial progress on the current layer (steps walked, cycles shaken, tiles entered).
    var partial: Double?

    init(solved: Int = 0, target: String? = nil, partial: Double? = nil, entry: String? = nil) {
        self.solved = solved
        self.entry = entry
        self.target = target
        self.partial = partial
    }
}
