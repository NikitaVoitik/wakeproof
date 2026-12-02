import Foundation

/// How hard each mission is at each difficulty. One place, so the editor's
/// summaries and the mission screens can't disagree.
extension MissionStep {
    var holdSeconds: Double {
        switch difficulty { case .easy: 2.5; case .normal: 5; case .hard: 10 }
    }

    var mathCount: Int {
        switch difficulty { case .easy: 2; case .normal: 3; case .hard: 4 }
    }

    var shakeTarget: Int {
        switch difficulty { case .easy: 20; case .normal: 40; case .hard: 80 }
    }

    /// Grid side, lit tiles, rounds, and how long the pattern shows.
    var memory: (side: Int, tiles: Int, rounds: Int, show: Double) {
        switch difficulty {
        case .easy: (3, 3, 1, 2.5)
        case .normal: (4, 5, 2, 2.0)
        case .hard: (5, 7, 3, 1.6)
        }
    }

    var typingWords: Int {
        switch difficulty { case .easy: 3; case .normal: 6; case .hard: 10 }
    }

    var walkSteps: Int {
        switch difficulty { case .easy: 20; case .normal: 50; case .hard: 100 }
    }

    /// How many numbers to tap, and how many columns they sit in.
    var order: (count: Int, columns: Int) {
        switch difficulty {
        case .easy: (6, 3)
        case .normal: (9, 3)
        case .hard: (16, 4)
        }
    }

    /// "3 sums", "40 shakes": what this step asks for.
    var detail: String {
        switch kind {
        case .none: "Hold \(holdSeconds.formatted()) s"
        case .math: "\(mathCount) \(difficulty == .easy ? "additions" : "sums")"
        case .shake: "\(shakeTarget) shakes"
        case .scan: "Your code"
        case .memory: "\(memory.side)×\(memory.side), \(memory.rounds) round\(memory.rounds == 1 ? "" : "s")"
        case .typing: "\(typingWords) words"
        case .walk: "\(walkSteps) steps"
        case .order: "1 to \(order.count)"
        case .photo: ["Loose match", "Close match", "Exact spot"][Difficulty.allCases.firstIndex(of: difficulty) ?? 1]
        }
    }
}
