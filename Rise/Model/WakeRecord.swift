import Foundation

/// One morning, as it happened. Kept on the device only.
struct WakeRecord: Codable, Identifiable, Equatable, Sendable {
    enum Outcome: String, Codable, Sendable {
        /// Missions solved.
        case done
        /// Emergency stop.
        case escaped
        /// The backups ran out (or gave up) before the missions were done.
        case unfinished
    }

    enum Check: String, Codable, Sendable { case passed, missed }

    var id = UUID()
    var configID: UUID
    var label: String
    var missions: [MissionStep]
    /// When the main alarm rang.
    var ringAt: Date
    /// When the mission screen first opened.
    var startedAt: Date?
    /// When the missions were solved (or the emergency stop was held).
    var doneAt: Date?
    var backupsRung: Int
    var outcome: Outcome
    /// Minutes until the wake-up check, 0 when it was off.
    var checkMinutes: Int = 0
    var check: Check?
    /// What happened when, for the history map: backups that rang, the wake-up
    /// check and any restarted attempt. nil for mornings logged by older builds.
    var marks: [WakeMark]? = nil

    /// Ring to done.
    var upAfter: TimeInterval? { doneAt.map { $0.timeIntervalSince(ringAt) } }
    /// Mission screen to done.
    var missionTime: TimeInterval? {
        guard let startedAt, let doneAt else { return nil }
        return doneAt.timeIntervalSince(startedAt)
    }
}

extension WakeRecord {
    static let limit = 120

    /// "6 min", "1 h 4 min", "45 s"
    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(Int(seconds.rounded()), 0)
        if s < 60 { return "\(s) s" }
        let m = s / 60
        if m < 60 { return s % 60 >= 30 && m < 10 ? "\(m) min \(s % 60) s" : "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}

/// One event of a morning, at its actual time.
struct WakeMark: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// A backup alarm rang.
        case backup
        /// The wake-up check rang.
        case checkRang
        /// "I'm up" in time.
        case checkPassed
        /// The check window closed; mission one came back and the backups restarted.
        case checkMissed
        /// The restarted chain was finished (the end of the new segment).
        case restartDone
        /// The emergency stop was held through (during the chain or the check).
        case emergency
    }

    var kind: Kind
    var at: Date
    /// Where on the screen the contact was, normalized 0…1 (the confirming touch of a check).
    var x: Double? = nil
    var y: Double? = nil
    /// Which attempt of the morning it belongs to (0 the first; +1 after each missed check).
    var attempt: Int? = nil
    /// The confirming touch itself (both impressions of "I'm up"), when it was recorded.
    var print: TouchPrint? = nil

    init(kind: Kind, at: Date, x: Double? = nil, y: Double? = nil, attempt: Int? = nil, print: TouchPrint? = nil) {
        self.kind = kind
        self.at = at
        self.x = x
        self.y = y
        self.attempt = attempt
        self.print = print
    }
}
