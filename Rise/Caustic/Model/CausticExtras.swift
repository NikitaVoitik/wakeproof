import Foundation

/// Per-alarm settings that only the Caustic Chamber has (custom typing phrase,
/// a sequence of saved codes for Hard scan). Kept beside `AlarmStore`, keyed by
/// config ID, so the shared model and its persistence stay untouched.
struct CausticExtra: Codable, Equatable {
    /// Typing Crystal: your own phrase instead of the built-in wake-up phrases.
    var phrase: String?
    /// Scan Crystal (Hard): further saved codes after `AlarmConfig.scanPayload`, in order.
    var extraCodes: [String] = []
    /// No mission crystals: the morning is a single Dawn Gate slide. The shared
    /// `AlarmConfig` decoder turns an empty chain back into its default `[Math]`,
    /// so the chamber remembers the empty chain here and restores it on load.
    var dawnGate: Bool?
}

@MainActor
enum CausticExtras {
    private static let key = "rise.caustic.extras.v1"

    private static var cache: [UUID: CausticExtra] = load()

    private static func load() -> [UUID: CausticExtra] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([UUID: CausticExtra].self, from: data) else { return [:] }
        return decoded
    }

    static func get(_ id: UUID) -> CausticExtra { cache[id] ?? CausticExtra() }

    static func set(_ id: UUID, _ value: CausticExtra) {
        cache[id] = value == CausticExtra() ? nil : value
        if let data = try? JSONEncoder().encode(cache) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func update(_ id: UUID, _ body: (inout CausticExtra) -> Void) {
        var v = get(id)
        body(&v)
        set(id, v)
    }

    /// Record whether an alarm's chain is empty after the chamber writes it.
    static func note(_ config: AlarmConfig) {
        let empty = config.missions.isEmpty
        if (get(config.id).dawnGate ?? false) != empty { update(config.id) { $0.dawnGate = empty ? true : nil } }
    }

    /// Restore empty chains the shared decoder filled with its default.
    static func restoreDawnGates(in store: AlarmStore) {
        for c in store.configs where get(c.id).dawnGate == true {
            if c.missions == AlarmConfig().missions {
                var e = c
                e.missions = []
                store.upsert(e)
            } else if !c.missions.isEmpty {
                // Changed elsewhere (another UI): its chain wins.
                update(c.id) { $0.dawnGate = nil }
            }
        }
    }

    /// Codes to scan in order for a scan step of this alarm.
    static func codes(for config: AlarmConfig, spec: CausticSpec) -> [String] {
        guard !spec.scanAnyCode, let first = config.scanPayload else { return [] }
        if config.missions.first(where: { $0.kind == .scan })?.difficulty == .hard {
            return Array(([first] + get(config.id).extraCodes).prefix(3))
        }
        return [first]
    }
}

/// Built-in wake-up phrases for the Laser Engraving Bench (§5.4).
enum CausticPhrases {
    static let easy = ["open the window", "light comes in", "feet on the floor", "good morning sun", "time to rise"]
    static let medium = [
        "the kettle hums beside a bright window",
        "cold water wakes the sleeping mind",
        "morning light settles on the stone",
        "every early hour is a quiet gift",
    ]
    static let hard = [
        "Steady hands, open eyes: the day begins now.",
        "Amber light crosses the floor; I rise to meet it.",
        "Coffee first, then the river, then the long road.",
        "No snooze today. Feet down, shoulders back, go!",
    ]

    static func phrase(for spec: CausticSpec, custom: String?) -> String {
        if let custom, !custom.trimmingCharacters(in: .whitespaces).isEmpty { return custom }
        let list = spec.step.difficulty == .easy ? easy : spec.step.difficulty == .normal ? medium : hard
        return list.randomElement()!
    }

    /// Lax comparison for Easy/Medium: case-insensitive, punctuation ignored.
    static func matches(_ typed: Character, _ target: Character, strict: Bool) -> Bool {
        strict ? typed == target : typed.lowercased() == target.lowercased()
    }

    /// Characters the user must actually type (lax mode skips punctuation).
    static func mustType(_ c: Character, strict: Bool) -> Bool {
        strict || c.isLetter || c.isNumber || c == " "
    }
}
