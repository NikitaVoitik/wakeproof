import Foundation

// Non-UI logic of the "Meet Me Here" design: mission values per difficulty stop,
// the backup accordion, the draft being made in the open fold, and the
// inscriptions engraved on the foil. Kept free of SwiftUI so it can be tested.

// MARK: Difficulty stops

/// The three stops a mission impression is dragged through.
enum FoilStop {
    static func title(_ d: Difficulty) -> String {
        switch d { case .easy: "Easy"; case .normal: "Medium"; case .hard: "Hard" }
    }
    static func index(_ d: Difficulty) -> Int { Difficulty.allCases.firstIndex(of: d) ?? 1 }
    static func at(_ index: Int) -> Difficulty { Difficulty.allCases[min(max(index, 0), 2)] }
}

/// Exactly the values of the design's mission table.
enum FoilSpec {
    static func holdSeconds(_ d: Difficulty) -> Double { [3, 6, 10][FoilStop.index(d)] }
    static func shakeCycles(_ d: Difficulty) -> Int { [3, 6, 10][FoilStop.index(d)] }
    static func memoryTiles(_ d: Difficulty) -> Int { [3, 5, 7][FoilStop.index(d)] }
    static func walkPreset(_ d: Difficulty) -> Int { [10, 25, 50][FoilStop.index(d)] }
    static func orderCount(_ d: Difficulty) -> Int { [5, 8, 12][FoilStop.index(d)] }
    /// Seconds the same decoded value must stay in the cut.
    static func scanHold(_ d: Difficulty) -> Double { [0.3, 0.8, 1.5][FoilStop.index(d)] }
    /// Largest Vision feature-print distance that counts as the same viewpoint.
    static func photoTolerance(_ d: Difficulty) -> Float { [0.8, 0.65, 0.5][FoilStop.index(d)] }

    static let walkRange = 5...500
    static let defaultPhrase = "Good morning, I am awake."

    /// Steps for a Walk step: the exact N if one was stretched, else the preset.
    static func walkSteps(_ step: MissionStep) -> Int {
        step.steps.map { min(max($0, walkRange.lowerBound), walkRange.upperBound) } ?? walkPreset(step.difficulty)
    }

    static func phrase(_ step: MissionStep) -> String {
        let p = step.phrase?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return p.isEmpty ? defaultPhrase : p
    }

    /// What the sample shows while the impression is dragged: the actual consequence.
    static func consequence(_ step: MissionStep) -> String {
        let d = step.difficulty
        switch step.kind {
        case .math: return ["Single-digit sum", "Two-digit + or −", "Two operations"][FoilStop.index(d)]
        case .shake: return "\(shakeCycles(d)) shakes"
        case .memory: return "\(memoryTiles(d)) tiles"
        case .typing: return ["Match words", "+ punctuation", "+ capitals"][FoilStop.index(d)]
        case .walk: return "\(walkSteps(step)) steps"
        case .order: return "1–\(orderCount(d))"
        case .photo: return ["Wide view", "Medium view", "Tight view"][FoilStop.index(d)]
        case .scan: return "Hold \(scanHold(d).formatted()) s"
        case .none: return "\(Int(holdSeconds(d))) s hold"
        }
    }

    /// The working name engraved on the tooling plate.
    static func name(_ kind: MissionKind) -> String {
        switch kind {
        case .none: "Hold"
        case .math: "Math"
        case .shake: "Shake"
        case .memory: "Memory"
        case .typing: "Typing"
        case .walk: "Walk"
        case .order: "Tap in order"
        case .photo: "Photo"
        case .scan: "Scan code"
        }
    }

    /// The plate's order of the nine working impressions.
    static let plate: [MissionKind] = [.math, .shake, .memory, .typing, .walk, .order, .photo, .scan, .none]
}

// MARK: Math

struct FoilEquation: Equatable {
    let text: String
    let spoken: String
    let answer: Int

    static func random(_ d: Difficulty, using rng: inout some RandomNumberGenerator) -> FoilEquation {
        switch d {
        case .easy:
            let a = Int.random(in: 1...9, using: &rng), b = Int.random(in: 1...9, using: &rng)
            return FoilEquation(text: "\(a) + \(b)", spoken: "\(a) plus \(b)", answer: a + b)
        case .normal:
            let a = Int.random(in: 10...99, using: &rng), b = Int.random(in: 2...49, using: &rng)
            if Bool.random(using: &rng), a > b {
                return FoilEquation(text: "\(a) − \(b)", spoken: "\(a) minus \(b)", answer: a - b)
            }
            return FoilEquation(text: "\(a) + \(b)", spoken: "\(a) plus \(b)", answer: a + b)
        case .hard:
            let a = Int.random(in: 3...12, using: &rng), b = Int.random(in: 3...9, using: &rng), c = Int.random(in: 5...60, using: &rng)
            if Bool.random(using: &rng), a * b > c {
                return FoilEquation(text: "\(a) × \(b) − \(c)", spoken: "\(a) times \(b) minus \(c)", answer: a * b - c)
            }
            return FoilEquation(text: "\(a) × \(b) + \(c)", spoken: "\(a) times \(b) plus \(c)", answer: a * b + c)
        }
    }

    static func random(_ d: Difficulty) -> FoilEquation {
        var g = SystemRandomNumberGenerator()
        return random(d, using: &g)
    }
}

// MARK: Typing

enum FoilTyping {
    /// How many leading characters of `target` the input already matches, under the
    /// difficulty's rule: Easy ignores case and punctuation, Medium also matches
    /// punctuation, Hard also matches capitals.
    static func matched(_ input: String, target: String, difficulty: Difficulty) -> Int {
        let keepPunctuation = difficulty != .easy
        let keepCase = difficulty == .hard
        func norm(_ c: Character) -> Character? {
            if !keepPunctuation, !(c.isLetter || c.isNumber || c == " ") { return nil }
            return keepCase ? c : (c.lowercased().first ?? c)
        }
        let t = Array(target)
        let typed = input.compactMap(norm)
        // Characters the rule ignores count as matched once they are reached.
        var i = 0, j = 0
        while i < t.count {
            if let want = norm(t[i]) {
                guard j < typed.count, typed[j] == want else { break }
                j += 1
            }
            i += 1
        }
        return i
    }

    static func isComplete(_ input: String, target: String, difficulty: Difficulty) -> Bool {
        matched(input, target: target, difficulty: difficulty) >= target.count
    }
}

// MARK: Backup accordion

/// The accordion of future rings pulled out of the main impression: the second
/// impression's distance sets the interval, the end's travel sets the count, and
/// past the last detent it reads "Until done".
enum FoilAccordion {
    static let intervals = 1...5
    static let counts = 1...20
    /// Points of travel per minute of interval (the second impression on the time scale).
    static let pointsPerIntervalMinute: Double = 26
    /// Points of travel per backup when drawing the accordion's end.
    static let pointsPerBackup: Double = 13
    /// Extra travel past the 20th backup that reaches the "Until done" detent.
    static let untilDoneDetent: Double = 30

    /// Interval for the second impression dragged `distance` points down the scale (nil: tucked back, no backups).
    static func interval(forDistance distance: Double) -> Int? {
        let minutes = Int((distance / pointsPerIntervalMinute).rounded())
        guard minutes >= 1 else { return nil }
        return min(minutes, intervals.upperBound)
    }

    static func distance(forInterval minutes: Int) -> Double { Double(minutes) * pointsPerIntervalMinute }

    enum Count: Equatable {
        case fixed(Int)
        case untilDone
    }

    /// Count for the accordion's end drawn `travel` points past the second impression.
    static func count(forTravel travel: Double) -> Count {
        let n = 1 + Int((max(travel, 0) / pointsPerBackup).rounded(.down))
        if n > counts.upperBound {
            return travel >= Double(counts.upperBound - 1) * pointsPerBackup + untilDoneDetent ? .untilDone : .fixed(counts.upperBound)
        }
        return .fixed(n)
    }

    static func travel(for count: Count) -> Double {
        switch count {
        case .fixed(let n): Double(min(max(n, 1), counts.upperBound) - 1) * pointsPerBackup
        case .untilDone: Double(counts.upperBound - 1) * pointsPerBackup + untilDoneDetent
        }
    }

    /// Minutes-of-day of each visible impression after the main one (at most `limit`).
    static func impressions(hour: Int, minute: Int, interval: Int, count: Count, limit: Int = 20) -> [Int] {
        let n: Int
        switch count {
        case .fixed(let c): n = min(c, limit)
        case .untilDone: n = limit
        }
        let start = hour * 60 + minute
        return (1...max(n, 1)).prefix(n).map { (start + $0 * interval) % 1440 }
    }

    /// "3 backups · every 3 min", "Backups until done · every 1 min", "No backups".
    static func label(interval: Int?, count: Count) -> String {
        guard let interval else { return "No backups" }
        switch count {
        case .fixed(let n): return "\(n) backup\(n == 1 ? "" : "s") · every \(interval) min"
        case .untilDone: return "Until done · every \(interval) min"
        }
    }

    /// Reads the accordion back from a config.
    static func state(of config: AlarmConfig) -> (interval: Int?, count: Count) {
        if !config.backupsUntilDone && config.backupCount <= 0 { return (nil, .fixed(1)) }
        let interval = min(max(config.backupIntervalMinutes, intervals.lowerBound), intervals.upperBound)
        return (interval, config.backupsUntilDone ? .untilDone : .fixed(min(max(config.backupCount, 1), counts.upperBound)))
    }

    /// Writes the accordion into a config.
    static func apply(interval: Int?, count: Count, to config: inout AlarmConfig) {
        guard let interval else {
            config.backupsUntilDone = false
            config.backupCount = 0
            return
        }
        config.backupIntervalMinutes = interval
        switch count {
        case .fixed(let n):
            config.backupsUntilDone = false
            config.backupCount = n
        case .untilDone:
            config.backupsUntilDone = true
        }
    }
}

// MARK: Wake check

enum FoilWakeCheck {
    static let range = 3...30
    static let pointsPerMinute: Double = 7

    /// Minutes for the return fold pulled `distance` points out (0 = tucked flush = off).
    static func minutes(forDistance distance: Double) -> Int {
        let m = Int((distance / pointsPerMinute).rounded())
        if m < range.lowerBound { return m < 2 ? 0 : range.lowerBound }
        return min(m, range.upperBound)
    }

    static func distance(forMinutes m: Int) -> Double { m <= 0 ? 0 : Double(m) * pointsPerMinute }

    static func label(_ minutes: Int) -> String {
        minutes <= 0 ? "Check off · tuck flush" : "\(minutes) min after you finish · 2 min to answer"
    }
}

// MARK: Defaults, nap and test

enum FoilDefaults {
    /// A fresh alarm or nap: a three-second Hold, one backup three minutes later, check off.
    static func apply(to config: inout AlarmConfig) {
        config.missions = [MissionStep(kind: .none, difficulty: .easy)]
        config.backupsUntilDone = false
        config.backupCount = 1
        config.backupIntervalMinutes = 3
        config.wakeCheckMinutes = 0
    }

    static let napRange = 10...90

    /// A one-off named "Nap" `minutes` from `now`, on whole minutes.
    static func nap(minutes: Int, now: Date, calendar: Calendar = .current) -> AlarmConfig {
        let m = min(max(minutes, napRange.lowerBound), napRange.upperBound)
        let date = now.addingTimeInterval(TimeInterval(m * 60))
        let floored = calendar.dateInterval(of: .minute, for: date)?.start ?? date
        var config = AlarmConfig()
        apply(to: &config)
        let parts = calendar.dateComponents([.hour, .minute], from: floored)
        config.hour = parts.hour ?? 0
        config.minute = parts.minute ?? 0
        config.weekdays = []
        config.oneShotDate = floored
        config.label = "Nap"
        config.isQuick = true
        return config
    }

    /// Minutes for the nap corner pulled `distance` points (one minute per 3 points from +10).
    static func napMinutes(forDistance distance: Double) -> Int {
        min(max(napRange.lowerBound + Int(distance / 3), napRange.lowerBound), napRange.upperBound)
    }

    /// Pushing the lip this far back past +10 retracts it.
    static let napRetract = 18.0

    /// A grab continues from the latched pull; the result is kept to the +90 end (and may go
    /// negative only as far as the retract threshold).
    static func napLatch(base: Double, pull: Double) -> Double {
        let maxDistance = Double(napRange.upperBound - napRange.lowerBound) * 3 + 2
        return min(max(base + pull, -napRetract - 1), maxDistance)
    }
}

/// The chain a test alarm runs (AlarmKit's test alarm carries no config).
enum FoilTestError: Error { case notAllowed }

enum FoilTestChain {
    private static let key = "foil.testChain"
    private static let snapshotPrefix = "foil.test."

    /// The full alarm a test proves (its photo reference and code included), frozen at Test
    /// under that test's own identity. The photo is an independent copy.
    static func saveSnapshot(_ config: AlarmConfig, id: UUID, defaults: UserDefaults = .standard,
                             copy: (String) -> String? = PhotoStore.copy) {
        defaults.set(try? JSONEncoder().encode(isolated(config, copy: copy)), forKey: snapshotPrefix + id.uuidString)
    }

    /// The alarm with every reference photo (the alarm's and each layer's own) replaced by an
    /// independent copy, the same original mapping to the same copy. Editing the alarm's photos
    /// or withdrawing another test can't touch it.
    static func isolated(_ config: AlarmConfig, copy: (String) -> String?) -> AlarmConfig {
        var c = config
        var copies: [String: String?] = [:]
        func remap(_ id: String?) -> String? {
            guard let id else { return nil }
            if let done = copies[id] { return done }
            let new = copy(id)
            copies[id] = new
            return new
        }
        c.photoID = remap(c.photoID)
        for i in c.missions.indices { c.missions[i].photoID = remap(c.missions[i].photoID) }
        return c
    }

    /// Every reference photo a snapshot owns.
    static func photos(of c: AlarmConfig) -> Set<String> {
        Set([c.photoID].compactMap { $0 } + c.missions.compactMap(\.photoID))
    }

    static func snapshot(id: UUID?, defaults: UserDefaults = .standard) -> AlarmConfig? {
        guard let id else { return nil }
        return defaults.data(forKey: snapshotPrefix + id.uuidString).flatMap { try? JSONDecoder().decode(AlarmConfig.self, from: $0) }
    }

    /// Forgets a finished or withdrawn test (and its photo copies).
    static func discard(id: UUID, defaults: UserDefaults = .standard, delete: (String) -> Void = PhotoStore.delete) {
        if let c = snapshot(id: id, defaults: defaults) { photos(of: c).forEach(delete) }
        defaults.removeObject(forKey: snapshotPrefix + id.uuidString)
        var done = finishedIDs(defaults: defaults)
        if done.remove(id.uuidString) != nil { defaults.set(Array(done), forKey: finishedKey) }
    }

    // MARK: Finished tests

    /// Tests whose chain was finished but whose snapshot is still kept, because their finale
    /// (which reads it) was on screen.
    private static let finishedKey = "foil.testFinished"

    private static func finishedIDs(defaults: UserDefaults) -> Set<String> {
        Set(defaults.stringArray(forKey: finishedKey) ?? [])
    }

    static func isFinished(_ id: UUID, defaults: UserDefaults = .standard) -> Bool {
        finishedIDs(defaults: defaults).contains(id.uuidString)
    }

    /// A test's chain was finished. Its snapshot and photo copies go now if nothing shows it, or
    /// once its finale closes (`closed`). A test closed before it is finished is never marked, so
    /// its alarm can reopen the same chain.
    static func finished(_ id: UUID, onScreen: UUID?, defaults: UserDefaults = .standard,
                         delete: (String) -> Void = PhotoStore.delete) {
        guard onScreen == id else { discard(id: id, defaults: defaults, delete: delete); return }
        var done = finishedIDs(defaults: defaults)
        done.insert(id.uuidString)
        defaults.set(Array(done), forKey: finishedKey)
    }

    /// The screen showing test `id` closed: a finished test is forgotten; an unfinished one keeps
    /// its snapshot.
    static func closed(_ id: UUID, defaults: UserDefaults = .standard, delete: (String) -> Void = PhotoStore.delete) {
        if isFinished(id, defaults: defaults) { discard(id: id, defaults: defaults, delete: delete) }
    }

    /// At launch nothing is on screen: every finished test still kept (its finale killed or never
    /// closed) is forgotten.
    static func releaseFinished(defaults: UserDefaults = .standard, delete: (String) -> Void = PhotoStore.delete) {
        for s in finishedIDs(defaults: defaults) {
            if let id = UUID(uuidString: s) { discard(id: id, defaults: defaults, delete: delete) }
        }
        defaults.removeObject(forKey: finishedKey)
    }

    static func save(_ steps: [MissionStep], defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(steps), forKey: key)
    }

    static func load(defaults: UserDefaults = .standard) -> [MissionStep] {
        if let data = defaults.data(forKey: key),
           let steps = try? JSONDecoder().decode([MissionStep].self, from: data), !steps.isEmpty {
            return steps
        }
        var c = AlarmConfig()
        FoilDefaults.apply(to: &c)
        return c.missions
    }
}

// MARK: Inscriptions

enum FoilText {
    static func weekdayShort(_ d: Weekday) -> String { Calendar.current.shortWeekdaySymbols[d.rawValue - 1] }
    static func weekdayName(_ d: Weekday) -> String { Calendar.current.weekdaySymbols[d.rawValue - 1] }

    static func time(_ hour: Int, _ minute: Int) -> String { String(format: "%02d:%02d", hour, minute) }
    static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let p = calendar.dateComponents([.hour, .minute], from: date)
        return time(p.hour ?? 0, p.minute ?? 0)
    }
    /// "06:46:50": an observation's own time, to the second.
    static func timeSeconds(_ date: Date, calendar: Calendar = .current) -> String {
        let p = calendar.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", p.hour ?? 0, p.minute ?? 0, p.second ?? 0)
    }

    /// "Mon Wed Fri · next Wed 06:43", "Once · Tue 8 Dec 06:43".
    static func schedule(_ config: AlarmConfig, now: Date, calendar: Calendar = .current) -> String {
        let next = WakePlanner.nextOccurrence(of: config, after: now, calendar: calendar)
        let t = time(config.hour, config.minute)
        if config.repeats {
            let days = config.weekdays.sorted().map(weekdayShort).joined(separator: " ")
            let label = config.weekdays.count == 7 ? "Every day" : days
            guard let next else { return label }
            return "\(label) · next \(weekdayShort(Weekday(rawValue: calendar.component(.weekday, from: next)) ?? .monday)) \(t)"
        }
        let date = config.oneShotDate ?? next
        guard let date else { return "Once · \(t)" }
        return "Once · \(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) \(t)"
    }

    /// "Tuesday · First train"
    static func dayAndLabel(_ date: Date, label: String, now: Date, calendar: Calendar = .current) -> String {
        let day: String
        if calendar.isDate(date, inSameDayAs: now) { day = "Today" }
        else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { day = "Tomorrow" }
        else { day = date.formatted(.dateTime.weekday(.wide)) }
        return label.isEmpty ? day : "\(day) · \(label)"
    }

    /// The morning inscription: "First train · Backup 2 of 3 rang · next 06:52". Says only what
    /// Rise knows: "rang" names the latest backup Rise actually saw ring (by its ordinal in the
    /// chain as placed), "next" is the next appointment the system actually holds, and a chain
    /// the system holds none or only part of says so.
    static func morning(label: String, session: WakeSession?, now: Date, withLimit: Bool = true) -> String {
        guard let session else { return label }
        var parts = [label]
        if session.phase == .check {
            parts.append("Wake-up check")
        } else if let seen = session.lastObserved {
            if let count = session.count {
                parts.append("Backup \(seen.index + 1) of \(count) rang")
            } else {
                parts.append("Backup \(seen.index + 1) rang")
            }
        }
        if let next = session.nextArmed(after: now) { parts.append("next \(time(next))") }
        if withLimit, let warning = armedLimit(session, now: now) { parts.append(warning) }
        return parts.joined(separator: " · ")
    }

    /// Said inside the app, where the person can act on it: touching the line asks the phone again.
    static let armAgain = "touch to arm again"

    /// When the phone couldn't be read: touching the line asks it again.
    static let checkAgain = "touch to check again"

    /// Whether an engraved line asks to be touched to arm (or check) again.
    static func asksToArm(_ line: String) -> Bool { line.contains(armAgain) || line.contains(checkAgain) }

    /// Whether an alarm wants its main ring held by the phone now.
    static func wantsMain(_ c: AlarmConfig, now: Date) -> Bool {
        c.enabled && (c.repeats || (c.oneShotDate ?? .distantPast) > now)
    }

    /// The ridge's line for a main ring the phone doesn't hold after a sync that asked for it:
    /// refused ("not armed · touch to arm again") or unconfirmed ("not confirmed by the phone ·
    /// touch to check again"). nil when it is held, not wanted, or never asked for.
    static func mainLine(_ c: AlarmConfig, state: PersistedState, now: Date) -> String? {
        if DebugScene.demoArmed { return nil }
        guard wantsMain(c, now: now), state.scheduledMain[c.id] != c.mainSignature,
              let outcome = state.mainArming[c.id] else { return nil }
        switch outcome {
        case .refused: return "\(c.timeText) not armed · \(armAgain)"
        case .unverified: return "\(c.timeText) not confirmed by the phone · \(checkAgain)"
        }
    }

    /// The real scheduling limit, when the system holds fewer rings than the chain promises
    /// (none at all included).
    static func armedLimit(_ session: WakeSession, now: Date) -> String? {
        if DebugScene.demoArmed { return nil }
        switch ChainCoverage(session, now: now) {
        case .noBackups, .full: return nil
        case .none(let planned):
            if planned == 0 { return nil }
            return "no backups armed · \(armAgain)"
        case .partial(let armed, let of):
            return "\(armed) of \(of) backups still armed · \(armAgain)"
        case .rolling(let through):
            return "armed through \(time(through)) · more are armed while open"
        }
    }

    /// What the system holds for an alarm's next (or current) morning, said at Set and whenever
    /// the alarm is revisited: "3 backups armed · through 06:52", "2 of 3 backups armed · touch to
    /// arm again", "No backups armed · touch to arm again", "Armed through 07:40 · more are
    /// armed while open". nil when the alarm has no backups or no planned morning.
    static func coverage(_ session: WakeSession?, now: Date) -> String? {
        guard let session else { return nil }
        if DebugScene.demoArmed, case .none = ChainCoverage(session, now: now) { return nil }
        if DebugScene.demoArmed, case .partial = ChainCoverage(session, now: now) { return nil }
        switch ChainCoverage(session, now: now) {
        case .noBackups: return nil
        case .none(let planned):
            return planned == 0 ? nil : "No backups armed · \(armAgain)"
        case .partial(let armed, let of):
            return "\(armed) of \(of) backups armed · \(armAgain)"
        case .full(let count, let through):
            return "\(count) backup\(count == 1 ? "" : "s") armed · through \(time(through))"
        case .rolling(let through):
            return "Armed through \(time(through)) · more are armed while open"
        }
    }

    /// "8 min to finish · 2 backups · check passed 07:00 · no emergency stop"
    static func history(_ r: WakeRecord) -> String {
        var parts: [String] = []
        // Only rings Rise saw count as rung; armed ones whose delivery is unknown are said so.
        let backups = r.marks.map { m in m.filter { $0.kind == .backup }.count } ?? r.backupsRung
        let unknown = r.marks.map { m in m.filter { $0.kind == .armed }.count } ?? (r.backupsUnknown ?? 0)
        switch r.outcome {
        case .escaped:
            parts.append("Stopped after \(r.upAfter.map(WakeRecord.duration) ?? "—")")
        case .unfinished:
            parts.append("Never finished")
        case .done:
            parts.append("\(r.upAfter.map(WakeRecord.duration) ?? "—") to finish")
        }
        parts.append(backups == 0 ? "no backups seen ringing" : "\(backups) backup\(backups == 1 ? "" : "s") seen ringing")
        if unknown > 0 { parts.append("\(unknown) more armed, delivery unknown") }
        if let check = r.check {
            let at = r.marks?.first(where: { $0.kind == (check == .passed ? .checkPassed : .checkMissed) })?.at
            parts.append("check \(check == .passed ? "passed" : "missed")\(at.map { " " + time($0) } ?? "")")
        } else if r.checkMinutes > 0 {
            parts.append("check pending")
        }
        parts.append(r.outcome == .escaped ? "emergency stop" : "no emergency stop")
        return parts.joined(separator: " · ")
    }
}

// MARK: The draft in the open fold

/// What is being made or edited while the fold stays wedged open.
struct FoilDraft: Equatable {
    var config: AlarmConfig
    var isNew: Bool
    /// The held point, in screen points.
    var anchor: CGPointCodable
    /// For a one-off: days from today of the selected date.
    var dayOffset: Int = 0

    var minuteOfDay: Int {
        get { config.hour * 60 + config.minute }
        set {
            let m = ((newValue % 1440) + 1440) % 1440
            config.hour = m / 60
            config.minute = m % 60
        }
    }

    /// Slides the time by `delta` minutes; crossing midnight moves a one-off's date.
    mutating func slide(by delta: Int) {
        let total = minuteOfDay + delta
        let days = Int((Double(total) / 1440).rounded(.down))
        if !config.repeats { dayOffset = max(dayOffset + days, 0) }
        minuteOfDay = total
    }

    /// The one-off's date (start of day + time), when it isn't recurring.
    func oneShotDate(now: Date, calendar: Calendar = .current) -> Date? {
        guard !config.repeats else { return nil }
        let start = calendar.startOfDay(for: now)
        guard let day = calendar.date(byAdding: .day, value: dayOffset, to: start) else { return nil }
        let date = calendar.date(bySettingHour: config.hour, minute: config.minute, second: 0, of: day) ?? day
        // A time already past today means tomorrow.
        if date <= now, let next = calendar.date(byAdding: .day, value: 1, to: date) { return next }
        return date
    }

    /// Days from today of the date this draft will actually ring on (one source for the dated
    /// edge's highlight, the dented day and the saved occurrence).
    func resolvedDayOffset(now: Date, calendar: Calendar = .current) -> Int? {
        guard let date = config.repeats ? next(now: now, calendar: calendar) : oneShotDate(now: now, calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day
    }

    /// The config to save, with the one-off date resolved.
    func resolved(now: Date, calendar: Calendar = .current) -> AlarmConfig {
        var c = config
        c.oneShotDate = oneShotDate(now: now, calendar: calendar)
        return c
    }

    /// The next time this draft would ring.
    func next(now: Date, calendar: Calendar = .current) -> Date? {
        WakePlanner.nextOccurrence(of: resolved(now: now, calendar: calendar), after: now, calendar: calendar)
    }
}

/// CGPoint without importing CoreGraphics semantics into Equatable synthesis issues.
struct CGPointCodable: Equatable, Hashable {
    var x: Double
    var y: Double
}
