import Foundation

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
