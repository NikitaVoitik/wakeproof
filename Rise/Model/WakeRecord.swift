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
