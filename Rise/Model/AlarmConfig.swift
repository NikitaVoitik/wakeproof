import Foundation

/// What you have to do before the backup alarms stop.
enum MissionKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    /// "Hold": a deliberate long press. Raw value kept for stored configs.
    case none
    case math
    case shake
    case scan
    case memory
    case typing
    case walk
    case order
    case photo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "Hold"
        case .math: "Math"
        case .shake: "Shake"
        case .scan: "Scan code"
        case .memory: "Memory"
        case .typing: "Typing"
        case .walk: "Walk"
        case .order: "Tap in order"
        case .photo: "Photo"
        }
    }

    var systemImage: String {
        switch self {
        case .none: "hand.tap"
        case .math: "plus.forwardslash.minus"
        case .shake: "iphone.radiowaves.left.and.right"
        case .scan: "qrcode.viewfinder"
        case .memory: "square.grid.3x3.topleft.filled"
        case .typing: "keyboard"
        case .walk: "figure.walk"
        case .order: "circle.grid.cross"
        case .photo: "camera.viewfinder"
        }
    }

    /// Scan has nothing to make harder: you either find the code or you don't.
    var hasDifficulty: Bool { self != .scan }
}

enum Difficulty: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case easy, normal, hard
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// One mission in a wake-up chain.
struct MissionStep: Codable, Hashable, Sendable {
    var kind: MissionKind
    var difficulty: Difficulty = .normal

    init(kind: MissionKind, difficulty: Difficulty = .normal) {
        self.kind = kind
        self.difficulty = difficulty
    }

    private enum CodingKeys: String, CodingKey { case kind, difficulty }

    /// A missing or unknown difficulty falls back to Normal instead of losing the alarm.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(MissionKind.self, forKey: .kind)
        difficulty = (try? c.decodeIfPresent(Difficulty.self, forKey: .difficulty)) ?? .normal
    }
}

/// Calendar weekday numbering (1 = Sunday … 7 = Saturday).
enum Weekday: Int, Codable, CaseIterable, Identifiable, Comparable, Sendable {
    case sunday = 1, monday, tuesday, wednesday, thursday, friday, saturday

    var id: Int { rawValue }

    static func < (lhs: Weekday, rhs: Weekday) -> Bool { lhs.mondayFirstIndex < rhs.mondayFirstIndex }

    var mondayFirstIndex: Int { (rawValue + 5) % 7 }

    static var mondayFirst: [Weekday] { allCases.sorted() }

    var shortSymbol: String {
        Calendar.current.veryShortWeekdaySymbols[rawValue - 1]
    }

    var localeWeekday: Locale.Weekday {
        switch self {
        case .sunday: .sunday
        case .monday: .monday
        case .tuesday: .tuesday
        case .wednesday: .wednesday
        case .thursday: .thursday
        case .friday: .friday
        case .saturday: .saturday
        }
    }
}

struct AlarmConfig: Codable, Identifiable, Hashable, Sendable {
    static let maxMissions = 4
    static let wakeCheckChoices = [0, 3, 5, 10, 15, 20, 30]

    var id: UUID = UUID()
    var hour: Int = 7
    var minute: Int = 0
    /// Empty means "ring once" at `oneShotDate`.
    var weekdays: Set<Weekday> = Set(Weekday.allCases)
    var label: String = ""
    var enabled: Bool = true
    /// Done in order; all of them end the backups. Empty means no mission at
    /// all: the morning is a single Dawn Gate slide (Caustic) / a hold.
    var missions: [MissionStep] = AlarmConfig.defaultMissions
    /// Backups keep coming until the missions are done (a rolling chain, refilled
    /// whenever Rise runs). When false, exactly `backupCount` backups follow.
    var backupsUntilDone: Bool = true
    var backupCount: Int = 10
    var backupIntervalMinutes: Int = 1
    /// Minutes after the missions before a wake-up check rings (0 = off).
    var wakeCheckMinutes: Int = 0
    /// Payload of the QR/barcode that must be scanned for `.scan`.
    var scanPayload: String?
    /// For one-shot alarms: the exact date it should ring.
    var oneShotDate: Date?
    /// Reference photo for `.photo` (file name stem in PhotoStore).
    var photoID: String?
    /// A "ring in 20 min" alarm: removed once it has rung and been dealt with.
    var isQuick: Bool = false
    /// Typing mission: your own phrase instead of the built-in wake-up phrases.
    var typingPhrase: String?
    /// Scan mission (Hard): further saved codes to scan after `scanPayload`, in order.
    var scanExtraCodes: [String] = []

    /// The chain a new alarm (or one saved before chains existed) starts with.
    static let defaultMissions = [MissionStep(kind: .math)]
    /// Hard scan asks for at most this many codes in a row.
    static let maxScanCodes = 3

    init() {}

    /// The first mission: what the alarm's button and the home cards show.
    var mission: MissionKind { missions.first?.kind ?? .none }
    /// The chain to solve; never empty.
    var missionSteps: [MissionStep] { missions.isEmpty ? [MissionStep(kind: .none)] : missions }

    /// The custom typing phrase, if it has any text.
    var customPhrase: String? {
        guard let typingPhrase, !typingPhrase.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return typingPhrase
    }

    /// Saved codes to scan in order: the first one, plus the extra ones when the
    /// scan mission is Hard. Empty when no code has been saved.
    var scanSequence: [String] {
        guard let first = scanPayload else { return [] }
        guard missions.first(where: { $0.kind == .scan })?.difficulty == .hard else { return [first] }
        return Array(([first] + scanExtraCodes.filter { $0 != first }).prefix(Self.maxScanCodes))
    }

    /// Add a code to the Hard scan sequence (keeps the newest ones, no repeats).
    mutating func addScanCode(_ payload: String) {
        guard payload != scanPayload, !scanExtraCodes.contains(payload) else { return }
        scanExtraCodes = Array((scanExtraCodes + [payload]).suffix(Self.maxScanCodes - 1))
    }

    var usesScan: Bool { missions.contains { $0.kind == .scan } }
    var usesPhoto: Bool { missions.contains { $0.kind == .photo } }

    /// No backups at all (Stop ends it).
    var hasBackups: Bool { backupsUntilDone || backupCount > 0 }

    private enum CodingKeys: String, CodingKey {
        case id, hour, minute, weekdays, label, enabled, missions, mission, backupsUntilDone,
             backupCount, backupIntervalMinutes, wakeCheckMinutes, scanPayload, oneShotDate, photoID, isQuick,
             typingPhrase, scanExtraCodes
    }

    /// Tolerates configs saved by older builds (single `mission`, no new fields).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        hour = try c.decode(Int.self, forKey: .hour)
        minute = try c.decode(Int.self, forKey: .minute)
        weekdays = try c.decodeIfPresent(Set<Weekday>.self, forKey: .weekdays) ?? []
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        // A stored `missions` key wins, even when empty (no missions: Dawn Gate).
        // Only a config without the key (older builds) falls back to its single
        // `mission`, or to the default chain.
        if let steps = try c.decodeIfPresent([MissionStep].self, forKey: .missions) {
            missions = steps
        } else if let legacy = try c.decodeIfPresent(MissionKind.self, forKey: .mission) {
            missions = [MissionStep(kind: legacy)]
        } else {
            missions = Self.defaultMissions
        }
        backupsUntilDone = try c.decodeIfPresent(Bool.self, forKey: .backupsUntilDone) ?? true
        backupCount = try c.decodeIfPresent(Int.self, forKey: .backupCount) ?? 10
        backupIntervalMinutes = try c.decodeIfPresent(Int.self, forKey: .backupIntervalMinutes) ?? 1
        wakeCheckMinutes = try c.decodeIfPresent(Int.self, forKey: .wakeCheckMinutes) ?? 0
        scanPayload = try c.decodeIfPresent(String.self, forKey: .scanPayload)
        oneShotDate = try c.decodeIfPresent(Date.self, forKey: .oneShotDate)
        photoID = try c.decodeIfPresent(String.self, forKey: .photoID)
        isQuick = try c.decodeIfPresent(Bool.self, forKey: .isQuick) ?? false
        typingPhrase = try c.decodeIfPresent(String.self, forKey: .typingPhrase)
        scanExtraCodes = (try? c.decodeIfPresent([String].self, forKey: .scanExtraCodes)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(hour, forKey: .hour)
        try c.encode(minute, forKey: .minute)
        try c.encode(weekdays, forKey: .weekdays)
        try c.encode(label, forKey: .label)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(missions, forKey: .missions)
        try c.encode(backupsUntilDone, forKey: .backupsUntilDone)
        try c.encode(backupCount, forKey: .backupCount)
        try c.encode(backupIntervalMinutes, forKey: .backupIntervalMinutes)
        try c.encode(wakeCheckMinutes, forKey: .wakeCheckMinutes)
        try c.encodeIfPresent(scanPayload, forKey: .scanPayload)
        try c.encodeIfPresent(oneShotDate, forKey: .oneShotDate)
        try c.encodeIfPresent(photoID, forKey: .photoID)
        if isQuick { try c.encode(isQuick, forKey: .isQuick) }
        try c.encodeIfPresent(typingPhrase, forKey: .typingPhrase)
        if !scanExtraCodes.isEmpty { try c.encode(scanExtraCodes, forKey: .scanExtraCodes) }
    }

    var repeats: Bool { !weekdays.isEmpty }

    var timeText: String {
        String(format: "%02d:%02d", hour, minute)
    }

    var displayLabel: String { label.isEmpty ? "Alarm" : label }

    var repeatText: String {
        if weekdays.isEmpty { return "Once" }
        if weekdays.count == 7 { return "Every day" }
        let weekdaysOnly: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
        if weekdays == weekdaysOnly { return "Weekdays" }
        if weekdays == [.saturday, .sunday] { return "Weekends" }
        return weekdays.sorted().map { Calendar.current.shortWeekdaySymbols[$0.rawValue - 1] }.joined(separator: " ")
    }

    /// Everything that affects the main system alarm. When it changes the alarm is rescheduled.
    var mainSignature: String {
        let days = weekdays.map(\.rawValue).sorted().map(String.init).joined(separator: ",")
        return "\(hour):\(minute)|\(days)|\(oneShotDate?.timeIntervalSince1970 ?? 0)|\(label)|\(mission.rawValue)|v2"
    }
}
