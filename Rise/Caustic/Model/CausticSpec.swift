import Foundation

/// Mission parameters as the Caustic Chamber defines them (§4 Set Difficulty,
/// §5). One table, so the projected readout beside a crystal's base and the
/// mission itself can never disagree.
struct CausticSpec: Equatable {
    let step: MissionStep
    init(_ step: MissionStep) { self.step = step }

    private var d: Difficulty { step.difficulty }
    private func pick<T>(_ e: T, _ n: T, _ h: T) -> T { d == .easy ? e : d == .normal ? n : h }

    /// Math: crystal facet count = equations (1 → 5), operators escalate.
    var mathCount: Int { pick(2, 3, 4) }
    var shakeTarget: Int { pick(15, 35, 60) }
    /// Memory: grid side, lit tiles, rounds, reveal seconds (1.5–2.5 s).
    var memory: (side: Int, tiles: Int, rounds: Int, show: Double) { pick((3, 3, 1, 2.5), (4, 5, 2, 2.0), (5, 8, 3, 1.5)) }
    var typingWords: Int { pick(3, 5, 8) }
    /// Hard typing is strict about capitals and punctuation.
    var typingStrict: Bool { d == .hard }
    var walkSteps: Int { pick(10, 25, 50) }
    var orderCount: Int { pick(6, 12, 20) }
    var holdSeconds: Double { pick(5, 10, 20) }
    /// Hard hold: an orbiting focal point the thumb must track.
    var holdDrifts: Bool { d == .hard }
    /// Photo: largest feature-print distance that still counts as the spot.
    var photoThreshold: Float { pick(0.8, 0.62, 0.45) }
    /// Scan: Easy = any code, Normal = the saved code, Hard = a sequence of saved codes (up to 3).
    var scanAnyCode: Bool { d == .easy }

    var levelName: String { pick("EASY", "MEDIUM", "HARD") }

    /// The concrete parameter projected beside the crystal's base.
    var readout: String {
        switch step.kind {
        case .math: "\(levelName) · \(mathCount) EQUATION\(mathCount == 1 ? "" : "S")"
        case .shake: "\(levelName) · \(shakeTarget) SHAKES"
        case .memory: "\(levelName) · \(memory.side)×\(memory.side) · \(memory.tiles) TILES"
        case .typing: "\(levelName) · \(typingWords) WORDS\(typingStrict ? " · STRICT" : "")"
        case .walk: "\(walkSteps) STEPS"
        case .order: "\(levelName) · 1 → \(orderCount)"
        case .photo: "\(levelName) · \(pick("ROOM MATCH", "CLOSE MATCH", "STRICT LOCK"))"
        case .scan: pick("ANY CODE", "SAVED CODE", "CODE SEQUENCE")
        case .none: holdDrifts ? "\(Int(holdSeconds))s DRIFT HOLD" : "\(Int(holdSeconds))s HOLD"
        }
    }

    /// The single-line etched directive beneath the top bevel during a mission (§5).
    var directive: String {
        switch step.kind {
        case .math: "SOLVE THE EQUATION"
        case .shake: "SHAKE THE PHONE"
        case .memory: "REMEMBER THE LIT MIRRORS"
        case .typing: "TYPE THE INSCRIPTION"
        case .walk: "GET UP AND WALK"
        case .order: "TAP THE LENSES IN ORDER"
        case .photo: "FIND YOUR SAVED SPOT"
        case .scan: scanAnyCode ? "SCAN ANY CODE" : "SCAN YOUR SAVED CODE"
        case .none: holdDrifts ? "HOLD AND FOLLOW THE LIGHT" : "HOLD THE LENS"
        }
    }

    /// Floor-projected turret label (§4 Add / Swap a Mission).
    static func turretName(_ kind: MissionKind) -> String {
        switch kind {
        case .math: "MATH"
        case .shake: "SHAKE"
        case .memory: "MEMORY"
        case .typing: "TYPE"
        case .walk: "WALK"
        case .order: "ORDER"
        case .photo: "PHOTO"
        case .scan: "SCAN"
        case .none: "HOLD"
        }
    }

    /// Turret order, as listed in the design.
    static let turretOrder: [MissionKind] = [.math, .shake, .memory, .typing, .walk, .order, .photo, .scan, .none]

    /// Crystal height multiplier: grows with difficulty.
    var crystalHeight: Double { pick(1.0, 1.35, 1.75) }
    /// Internal facet count: sharpens with difficulty.
    var facets: Int { pick(3, 5, 8) }
}

/// The Fabry-Pérot Echo Cavity's two axes ↔ the backup settings (§4 Backups).
/// Count notches: 0 = OFF (mirror tipped flat), 1…20, 21 = ∞ UNTIL DONE.
enum CausticEcho {
    static let infinityNotch = 21

    static func notch(for config: AlarmConfig) -> Int {
        if config.backupsUntilDone { return infinityNotch }
        return max(0, min(20, config.backupCount))
    }

    static func apply(notch: Int, to config: inout AlarmConfig) {
        let n = max(0, min(infinityNotch, notch))
        if n == infinityNotch {
            config.backupsUntilDone = true
        } else {
            config.backupsUntilDone = false
            config.backupCount = n
        }
    }

    static func interval(for config: AlarmConfig) -> Int { max(1, min(5, config.backupIntervalMinutes)) }

    /// "×6 EVERY 2m", "∞ UNTIL DONE · EVERY 1m", "OFF".
    static func readout(for config: AlarmConfig) -> String {
        let n = notch(for: config)
        if n == 0 { return "BACKUPS OFF" }
        if n == infinityNotch { return "∞ UNTIL DONE · EVERY \(interval(for: config))m" }
        return "×\(n) EVERY \(interval(for: config))m"
    }
}

/// The Wake-Up Iris rail (§4): off, or 3–30 minutes after finishing.
enum CausticIrisRail {
    static let range = 3...30

    static func readout(minutes: Int) -> String {
        minutes == 0 ? "CHECK OFF" : "CHECK +\(minutes)m · 2m WINDOW"
    }

    static func clamp(_ m: Int) -> Int { max(range.lowerBound, min(range.upperBound, m)) }
}

/// Quick Nap (§4): pulling the Now-Line down snaps onto +10 m, then minute by minute up to +90 m.
enum CausticNap {
    static let range = 10...90
    /// Floor points pulled per nap minute.
    static let pointsPerMinute = 4.0
    /// Pull distance before the teardrop exists at all.
    static let threshold = 18.0

    static func minutes(forPull pull: Double) -> Int? {
        guard pull >= threshold else { return nil }
        let m = 10 + Int(((pull - threshold) / pointsPerMinute).rounded(.down))
        return min(range.upperBound, max(range.lowerBound, m))
    }

    static func wakeTime(minutes: Int, from now: Date) -> Date { now.addingTimeInterval(TimeInterval(minutes * 60)) }
}

/// How one morning is physically encoded into its Spectrographic Plate (§4 Archive Well).
struct CausticPlate: Equatable {
    enum Seal: Equatable { case sunRing, eclipsed, none }

    /// Bar length 0…1 across the plate (longer = slower morning).
    var barLength: Double
    /// Focus 0…1: 1 = sharp golden needle, 0 = wide diffused copper trail.
    var focus: Double
    /// Vertical echo-notches (one per backup rung), capped for legibility.
    var notches: Int
    var seal: Seal
    /// Emergency stop: cracked straight through, zero warm beam.
    var fractured: Bool
    /// The missions never finished.
    var unfinished: Bool

    /// Up-time scale: 40 s → needle, 15 min → full-width trail.
    static func encode(_ record: WakeRecord) -> CausticPlate {
        let up = record.upAfter ?? 15 * 60
        let x = max(0, min(1, (log(max(up, 20)) - log(20)) / (log(15 * 60) - log(20))))
        let seal: Seal = switch record.check {
        case .passed: .sunRing
        case .missed: .eclipsed
        case nil: .none
        }
        return CausticPlate(barLength: 0.12 + 0.82 * x,
                            focus: 1 - x,
                            notches: min(record.backupsRung, 24),
                            seal: seal,
                            fractured: record.outcome == .escaped,
                            unfinished: record.outcome == .unfinished)
    }

    /// `TUE 01 DEC · 06:30 → 06:33 (3m 18s) · 1 BACKUP · CHECK PASSED`
    static func telemetry(_ r: WakeRecord, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE dd MMM"
        let t = DateFormatter()
        t.calendar = calendar
        t.timeZone = calendar.timeZone
        t.locale = Locale(identifier: "en_US_POSIX")
        t.dateFormat = "HH:mm"
        var parts = [f.string(from: r.ringAt).uppercased()]
        if let done = r.doneAt, let up = r.upAfter {
            parts.append("\(t.string(from: r.ringAt)) → \(t.string(from: done)) (\(duration(up)))")
        } else {
            parts.append("\(t.string(from: r.ringAt)) → NEVER UP")
        }
        parts.append("\(r.backupsRung) BACKUP\(r.backupsRung == 1 ? "" : "S")")
        if r.outcome == .escaped { parts.append("SHUTTER") }
        switch r.check {
        case .passed: parts.append("CHECK PASSED")
        case .missed: parts.append("CHECK FAILED")
        case nil: break
        }
        return parts.joined(separator: " · ")
    }

    /// "3m 18s", "52s", "1h 04m"
    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(String(format: "%02d", s % 60))s" }
        return "\(s / 3600)h \(String(format: "%02d", (s % 3600) / 60))m"
    }
}

/// Live backup telemetry for the ember fuse (§4 Live Ringing State).
enum CausticFuse {
    /// `NEXT BACKUP 01:38 · #2 OF 5` or `#2 · ∞`.
    static func readout(session: WakeSession, now: Date) -> String? {
        guard let next = session.nextBackup(after: now) else { return nil }
        let left = max(0, Int(next.timeIntervalSince(now).rounded(.up)))
        // Backups keep the appointments they were placed at: the next one's ordinal in the chain.
        let number = session.firedBackups(at: now) + 1
        let clock = String(format: "%02d:%02d", left / 60, left % 60)
        let total = session.count.map { "OF \($0)" } ?? "· ∞"
        return "NEXT BACKUP \(clock) · #\(number) \(total)"
    }

    /// 1 → 0 as the next backup approaches, measured over the interval.
    static func remaining(session: WakeSession, now: Date, window: TimeInterval) -> Double {
        guard let next = session.nextBackup(after: now) else { return 0 }
        return max(0, min(1, next.timeIntervalSince(now) / max(window, 1)))
    }
}
