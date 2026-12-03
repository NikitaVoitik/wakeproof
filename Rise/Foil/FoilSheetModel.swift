import SwiftUI
import UIKit

/// The whole home: one sheet, read face-on, rolled edge-on around a held point,
/// opened at a contact to make or edit, and turned over for history. Every touch
/// on the foil comes through here, raw, so two fingers can do two jobs.
@MainActor
@Observable
final class FoilSheet {
    enum Mode: Equatable { case face, edge, making, chain, history }

    let stage = FoilStage()
    @ObservationIgnored let store: AlarmStore

    var mode: Mode = .face
    var now = Date()
    var safeTop: CGFloat = 59
    var safeBottom: CGFloat = 34

    // Face / edge
    var touchedID: UUID?
    var scrubDay: Int?
    /// Which of the scrubbed day's occurrences (enabled and off alike) the big time shows.
    var scrubIndex = 0
    var splayFinger: CGPoint?
    var turnProgress: Double = 0

    // Making
    var draft: FoilDraft? {
        didSet { if draft == nil, !plantedRoll { stage.pin = nil } }
    }
    /// Impressions on the glass that one render pass could not take (shown, never silently dropped).
    var culledDents = 0
    /// Debug captures of mid-gesture states: where the (simulated) fingers are.
    var shownTouches: [CGPoint] = []
    /// Debug demo films only (`foil-demo-*`): the scripted fingertips currently on the glass, by finger.
    var demoFingers: [Int: CGPoint] = [:]
    var minutesOpen = false
    var leavesOpen = false
    var datePrompt = false
    var holdingAnchor = false
    var setPressing = false

    // Edges
    var napDistance: Double?
    var napArmed = false
    var testEnds: Date?
    var testSimulated = false
    /// An honest reason the test couldn't be armed, inscribed on the lip.
    var testFailure: String?
    @ObservationIgnored private var testTask: Task<Void, Never>?

    /// What the sheet knows about permission to ring. Asked at the first action that needs it.
    enum Access: Equatable { case unasked, granted, denied, unavailable }
    var access: Access = FoilSheet.currentAccess
    var loose: AlarmConfig?

    /// Dent object IDs from the last frame -> alarm.
    @ObservationIgnored private var identMap: [UInt32: UUID] = [:]
    @ObservationIgnored private var identDay: [UInt32: Int] = [:]
    /// The touched occurrence's day (its tip, its face).
    var touchedDay: Int?
    /// The working page turned to in a week too dense for one pass.
    var densePage = 0
    @ObservationIgnored private var tracks: [ObjectIdentifier: Track] = [:]
    @ObservationIgnored private var lastDetentMinute: Int?
    @ObservationIgnored private var holdTimer: Task<Void, Never>?
    @ObservationIgnored private var looseTimer: Task<Void, Never>?

    private struct Track {
        enum Role: Equatable {
            case undecided, bare, anchor, mover, scrub, roll, turnOver, ridge(UUID), setPress, splay, nap, ignore
        }
        var role: Role
        let start: CGPoint
        var location: CGPoint
        let startTime: TimeInterval
        var time: TimeInterval
        var samples: [TouchPrint.Sample] = []
        // Mover bookkeeping
        var baseMinute = 0
        var openedAtY: CGFloat?
        var baseTurn: Double = 0
        var appliedHours = 0
        /// Nap: the latched pull when this grab began (a re-grab continues from it).
        var baseNap: Double = 0
        var napWasArmed = false
        /// Nap: the minutes shown when this grab began (a detent change is an adjustment, never a seal).
        var napStartMinutes = 0
        /// This grab crossed a minute detent (or lifted/retracted the lip) at any point, even if it
        /// came back: it was an adjustment, never a seal.
        var napCrossed = false
        /// A still first finger whose picked material point the roll pivots about: it keeps that
        /// point on its pixel until it lifts, whatever the other finger does.
        var planted = false
        /// The visible triangle's material point (its layer and sheet coordinates) under this touch in
        /// the frame it landed on: the first pick's own answer, kept for the hold, the roll and the settle.
        var material: FoilMaterialPoint?
        var firstPickPending = false
        /// The first pick answered and found no foil under this touch (a black gap): remembered for as
        /// long as the touch lasts, so a roll planted on it later is not picked again on moved foil.
        var missed = false
        /// The last ~100 ms of the path (glass points), for the release velocity (FoilTuning).
        var recent: [(CGPoint, TimeInterval)] = []
        /// Hour sweep: the fractional hours travelled so far, at the speed-dependent pitch.
        var hourTravel: Double = 0

        /// Down and not yet travelling: it can be the thumb a second finger rolls the week around
        /// (bare foil, a pick still pending, a saved ridge, or a hold that already opened).
        var stationaryThumb: Bool {
            guard hypot(location.x - start.x, location.y - start.y) < FoilTuning.slop(FoilTuning.plantSlop, .roll) else { return false }
            switch role {
            case .bare, .anchor, .undecided, .ridge: return true
            default: return planted
            }
        }
    }

    init(store: AlarmStore) {
        self.store = store
        stage.content = { [weak self] pose, time in
            self?.frame(pose: pose, time: time) ?? FoilFrame(pose: pose)
        }
        stage.dents = { [weak self] pose in self?.frame(pose: pose, time: 0).dents ?? [] }
    }

    var size: CGSize { stage.layout.size }
    var layout: FoilLayout { stage.layout }

    static var currentAccess: Access {
        if DebugScene.fakeAuthorized { return .granted }
        if DebugScene.fakeUndetermined { return .unasked }
        switch AlarmScheduler.authorization {
        case .authorized: return .granted
        case .denied: return isSimulator ? .unavailable : .denied
        default: return .unasked
        }
    }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    /// Simulated alarms only where a real one can't exist (the simulator) or in an explicit debug run.
    static var canSimulate: Bool { isSimulator || DebugScene.active }

    /// Ask for permission to ring (once, at the first action that needs it) and reflect the answer.
    @discardableResult
    func requestAccess() async -> Bool {
        if DebugScene.fakeAuthorized { access = .granted; return true }
        let ok = await AlarmScheduler.requestAuthorization()
        access = ok ? .granted : (Self.isSimulator ? .unavailable : .denied)
        return ok
    }

    /// Ask for access, then bring AlarmKit in line with the saved alarms.
    func armAndSync(then: (@MainActor () -> Void)? = nil) {
        Task {
            await requestAccess()
            await AlarmScheduler.sync()
            then?()
        }
    }

    /// What the system holds for the alarm just sealed, as Rise knows it once AlarmKit has answered:
    /// none, part, or every backup through a time. Engraved under the sheet for a few seconds.
    var sealCoverage: String?

    static func sealLine(_ c: AlarmConfig, mainArmed: Bool, session: WakeSession?, now: Date) -> String {
        guard c.enabled else { return "\(c.timeText) sealed Off · nothing armed" }
        guard mainArmed || DebugScene.demoArmed else { return "\(c.timeText) sealed · not armed · \(FoilText.armAgain)" }
        let backups = FoilText.coverage(session, now: now)
        return "\(c.timeText) armed" + (backups.map { " · \($0)" } ?? (DebugScene.demoArmed ? "" : " · no backups"))
    }

    // MARK: Facts on the sheet

    /// The next enabled occurrence: the large face-on time.
    var nextAlarm: (config: AlarmConfig, date: Date)? {
        store.configs.filter(\.enabled)
            .compactMap { c in WakePlanner.nextOccurrence(of: c, after: now).map { (c, $0) } }
            .min { $0.1 < $1.1 }
    }

    /// What the big time shows: the scrubbed occurrence, else the next alarm.
    var featured: (config: AlarmConfig, date: Date)? {
        if let scrubDay {
            let day = occurrences(onDay: scrubDay)
            if !day.isEmpty { return day[min(max(scrubIndex, 0), day.count - 1)] }
        }
        return nextAlarm
    }

    /// The open morning (ringing, or silent and unfinished): the same occurrence and attempt
    /// every entry point reaches.
    var activeMorning: (AlarmConfig, WakeSession)? { store.activeSessions(now: now).first }

    /// The outstanding occurrence of the whole morning (missions, spent backups, unfinished, the
    /// check): while it exists one reserved lower edge carries its emergency stop in every view.
    var outstandingMorning: (AlarmConfig, WakeSession)? { store.outstandingMornings(now: now).first }
    /// The height of that reserved lower edge above the safe area.
    var reservedBottom: CGFloat { outstandingMorning == nil ? 0 : 66 }

    func startOfDay(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: now)) ?? now
    }

    /// The displayed week: this week, or the next while a date in the second week is being set,
    /// so that date dents its actual day.
    var shownWeek: Int { mode == .making && (draft?.resolvedDayOffset(now: now) ?? draft?.dayOffset ?? 0) >= 7 ? 7 : 0 }

    /// Bit d set when `config` rings on day d of the displayed week (0 = today).
    func dayMask(_ c: AlarmConfig) -> UInt32 {
        let week = displayedWeek()
        var mask: UInt32 = 0
        if c.repeats {
            for d in 0..<7 where week.weekdays[d].map({ c.weekdays.contains($0) }) == true { mask |= 1 << d }
        } else if let date = c.oneShotDate {
            let start = Calendar.current.startOfDay(for: date)
            if let d = week.starts.firstIndex(of: start) { mask |= 1 << d }
        }
        return mask
    }

    /// The displayed week's seven dates and weekdays, worked out once per (today, week shown) rather
    /// than seven calendar walks for every alarm on every query: a dense page asks thousands of times.
    private struct DisplayedWeek { var today: Date; var shown: Int; var starts: [Date]; var weekdays: [Weekday?] }
    @ObservationIgnored private var weekCache: DisplayedWeek?
    private func displayedWeek() -> DisplayedWeek {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let shown = shownWeek
        if let w = weekCache, w.today == today, w.shown == shown { return w }
        let starts = (0..<7).map { cal.date(byAdding: .day, value: $0 + shown, to: today) ?? today }
        let w = DisplayedWeek(today: today, shown: shown, starts: starts,
                              weekdays: starts.map { Weekday(rawValue: cal.component(.weekday, from: $0)) })
        weekCache = w
        return w
    }

    func occurrences(onDay d: Int) -> [(config: AlarmConfig, date: Date)] {
        let day = startOfDay(d + shownWeek)
        return store.configs.filter { dayMask($0) & (1 << d) != 0 }.compactMap { c in
            Calendar.current.date(bySettingHour: c.hour, minute: c.minute, second: 0, of: day).map { (c, $0) }
        }.sorted { $0.1 < $1.1 }
    }

    /// Alarms at the same minute on a shared day: they grow from one root.
    func coincident(_ c: AlarmConfig) -> [AlarmConfig] {
        let mask = dayMask(c)
        return store.configs.filter {
            $0.hour == c.hour && $0.minute == c.minute && (mask == 0 || dayMask($0) == 0 || dayMask($0) & mask != 0)
        }
    }

    /// Where an alarm's dent sits across the sheet: coincident alarms share one root (the mean of
    /// where their fingers were); a lone alarm sits where the finger that set it was.
    func dentX(_ c: AlarmConfig) -> Double {
        let group = coincident(c)
        guard group.count > 1 else { return baseX(c) }
        return group.map(baseX).reduce(0, +) / Double(group.count)
    }

    /// One occurrence's tip, computed on its own date: it shares a root only with alarms that ring at
    /// the same minute on that same date; on any other date it sits where its own finger was.
    func occurrenceX(_ c: AlarmConfig, day: Int) -> Double {
        let bit: UInt32 = 1 << UInt32(day)
        let group = store.configs.filter { $0.hour == c.hour && $0.minute == c.minute && dayMask($0) & bit != 0 }
        guard group.count > 1, group.contains(where: { $0.id == c.id }) else { return baseX(c) }
        return group.map(baseX).reduce(0, +) / Double(group.count)
    }

    /// Pick IDs name occurrences, not alarms: (alarm index + 1) · 8 + day (7: a spent alarm's lone
    /// impression on the front face).
    static func occurrenceIdent(index: Int, day: Int) -> UInt32 { UInt32((index + 1) * 8 + day) }
    static let draftIdent: UInt32 = 0xFFF0

    /// The working pages of a dense week: runs of occurrences (two dents each, its tip and its share
    /// of a root) that fit in one pass. Whole days are kept together while they fit; a day too full
    /// for one pass is split across pages, so its 257th occurrence is still pressed and selectable.
    var pages: [[FoilPageSlice]] {
        var counts = Array(repeating: 0, count: 7)
        for c in store.configs { let m = dayMask(c); for d in 0..<7 where m & (1 << d) != 0 { counts[d] += 1 } }
        return Self.pages(occurrencesPerDay: counts, budget: (FoilRenderer.maxDents - 16) / 2)
    }

    /// Greedy passes of at most `budget` occurrences, in day order; a day splits only if it alone
    /// exceeds a whole pass.
    static func pages(occurrencesPerDay counts: [Int], budget: Int) -> [[FoilPageSlice]] {
        let all = counts.enumerated().map { FoilPageSlice(day: $0.offset, range: 0..<$0.element) }
        guard counts.reduce(0, +) > budget else { return [all] }
        var out: [[FoilPageSlice]] = [[]]
        var used = 0
        for d in 0..<counts.count {
            var start = 0
            let n = counts[d]
            // Starts a fresh page rather than splitting a day that fits on one.
            if used + n > budget, n <= budget, !out[out.count - 1].isEmpty { out.append([]); used = 0 }
            repeat {
                if used >= budget { out.append([]); used = 0 }
                let take = min(n - start, budget - used)
                out[out.count - 1].append(FoilPageSlice(day: d, range: start..<(start + take)))
                used += take
                start += take
            } while start < n
        }
        return out
    }

    /// The pages' days (for the page turner's inscription).
    static func days(_ page: [FoilPageSlice]) -> [Int] {
        var out: [Int] = []
        for s in page where !s.range.isEmpty && out.last != s.day { out.append(s.day) }
        return out
    }

    /// This occurrence's place among its date's occurrences (alarm order), for paging.
    func ordinal(_ c: AlarmConfig, day: Int) -> Int {
        let bit: UInt32 = 1 << UInt32(day)
        return store.configs.prefix { $0.id != c.id }.filter { dayMask($0) & bit != 0 }.count
    }

    /// Turn to the next working page (wrapping), bringing its folds into view.
    func turnPage() {
        let n = pages.count
        guard n > 1 else { return }
        densePage = (currentPage + 1) % n
        scrubDay = nil
        touchedDay = nil
        touchedID = nil
        FoilHaptics.detent()
        stage.redraw()
    }

    /// The page in view: the one holding the scrubbed or touched day, else the one turned to.
    var currentPage: Int {
        let ps = pages
        guard ps.count > 1 else { return 0 }
        if let id = touchedID, let d = touchedDay, let c = store.config(id: id) {
            let k = ordinal(c, day: d)
            if let i = ps.firstIndex(where: { $0.contains { $0.day == d && $0.range.contains(k) } }) { return i }
        }
        if let d = scrubDay, let f = featured, d < 7 {
            // The scrubbed occurrence itself: the page holding its ordinal on that date, so its own
            // dent (a 257th, say, on a second page) is the one brought onto the glass.
            let k = ordinal(f.config, day: d)
            if let i = ps.firstIndex(where: { $0.contains { $0.day == d && $0.range.contains(k) } }) { return i }
        }
        if let d = scrubDay ?? touchedDay, let i = ps.firstIndex(where: { $0.contains { $0.day == d && !$0.range.isEmpty } }) { return i }
        return min(densePage, ps.count - 1)
    }

    func baseX(_ c: AlarmConfig) -> Double {
        if let a = c.touchPrint?.anchor { return a.x * size.width }
        let h = abs(c.id.uuidString.hashValue % 1000)
        return size.width * (0.22 + 0.5 * Double(h) / 1000)
    }

    /// Where an alarm's name is inscribed in depth: face-on just inside its dent; rolled, partway
    /// down its own gathered diagonal (toward its deepest day), so a weekday bundle and a single
    /// day's diagonal separate before either name is read.
    func labelDepth(_ c: AlarmConfig) -> Double {
        let mask = dayMask(c)
        guard mode == .edge, mask & 0x7f != 0 else { return -14 }
        let deepest = (0..<7).last { mask & (1 << $0) != 0 } ?? 0
        return -14 - Double(deepest) * FoilLayout.gap * 0.45
    }

    /// The date an alarm's name leads to: the one picked for it, else the date in focus (picked,
    /// scrubbed or the page's front date) when the alarm rings then, else its nearest date.
    func lipDay(_ c: AlarmConfig) -> Int? {
        let mask = dayMask(c)
        if touchedID == c.id, let d = touchedDay, d < 7, mask & (1 << d) != 0 { return d }
        if let d = focusDay, d < 7, mask & (1 << d) != 0 { return d }
        return (0..<7).first { mask & (1 << $0) != 0 }
    }

    /// Opened, where an alarm's lip crosses the hinge: on the bend of the date its name leads to, at
    /// its minute.
    func lipScreen(_ c: AlarmConfig) -> CGPoint? {
        guard mode == .edge, stage.pose.open > 0.3 else { return nil }
        guard let day = lipDay(c) else { return nil }
        let y = dentPoint(c).y
        let x = stage.pose.rollCenter.x - FoilDeform.hingeRadius * 0.9
        let m = FoilMaterialPoint(sheet: CGPoint(x: x, y: y), layer: Double(day))
        return FoilDeform.screen(m, pose: stage.pose, dents: stage.dents(stage.pose), layout: layout)
    }

    func dentPoint(_ c: AlarmConfig) -> CGPoint {
        CGPoint(x: dentX(c), y: layout.y(minute: Double(c.hour * 60 + c.minute)))
    }

    /// The date a splay or readout refers to: the one picked, else the one scrubbed, else the front
    /// date of the page in view.
    var focusDay: Int? {
        touchedDay ?? scrubDay ?? Self.days(pages[currentPage]).first
    }

    /// An occurrence's tip on the sheet (unsplayed): its per-date root x, at its minute.
    func occurrencePoint(_ c: AlarmConfig, day: Int) -> CGPoint {
        CGPoint(x: day == 7 ? baseX(c) : occurrenceX(c, day: day), y: layout.y(minute: Double(c.hour * 60 + c.minute)))
    }

    /// Where an occurrence's tip is on the glass now: on its own date's layer, under the current
    /// deformation, with its splay (a fanned tip is read from the page's fan, measured once).
    func occurrenceScreen(_ c: AlarmConfig, day: Int) -> CGPoint {
        if let f = fan(), f.day == day, let tip = f.tips[c.id] { return tip }
        return deformedTip(c, day: day)
    }

    /// The date picked for an alarm: the touched lip, else its first date this week (7: none).
    func pickedDay(_ c: AlarmConfig) -> Int {
        (touchedID == c.id ? touchedDay : nil) ?? (0..<7).first { dayMask(c) & (1 << $0) != 0 } ?? 7
    }

    @ObservationIgnored private var measuringSplay = false

    /// The touched occurrence's tip (the readout leads to it).
    func touchedTip(_ c: AlarmConfig) -> CGPoint {
        occurrenceScreen(c, day: pickedDay(c))
    }

    /// An occurrence's visible tip on the glass as currently deformed, before any splay.
    func deformedTip(_ c: AlarmConfig, day: Int) -> CGPoint {
        let m = FoilMaterialPoint(sheet: occurrencePoint(c, day: day), layer: Double(min(day, 6)))
        return FoilDeform.screen(m, pose: stage.pose, dents: stage.dents(stage.pose), layout: layout)
    }

    /// Splay: dense or coincident folds of one date spread around an approaching finger, keeping their
    /// roots. Only that date's tips move (picking Tuesday spreads Tuesday; Monday stays put).
    func splayOffsets() -> [FoilOccurrence: Double] {
        fan()?.offsets ?? [:]
    }

    /// The fan of the page in view, worked out once for the current state: the occurrences of the
    /// date in focus that are drawn on this page and near the finger, each one's stationary root (its
    /// unsplayed tip as deformed now), its splay, and its fanned tip under the splayed deformation.
    /// Drawing, names, leaders and the readout all read this one measurement; picking reads the same
    /// splay from the dents it draws.
    func fan() -> FoilFan? {
        // Measuring the tips builds a frame, which asks for the splay again: while the roots are
        // measured there is none; while the fanned tips are measured, it is the splay just found.
        if measuringSplay { return fanCache?.partial }
        guard let finger = splayFinger, mode == .face || mode == .edge, let day = focusDay, day < 7 else { openFan = nil; return nil }
        let pageIndex = currentPage
        let key = FoilFanKey(finger: finger, day: day, page: pageIndex, mode: mode, pose: stage.pose,
                             configs: store.configs, size: size, today: startOfDay(0), week: shownWeek)
        if let cache = fanCache, cache.key == key { return cache.fan }
        measuringSplay = true
        defer { measuringSplay = false; fanCache?.partial = nil }
        fanCache = (key, nil, nil)
        let bit: UInt32 = 1 << UInt32(day)
        let page = pages[pageIndex]
        let pose = stage.pose
        // One unsplayed deformation for every candidate.
        let flat = stage.dents(pose)
        var drawn: [(AlarmConfig, CGPoint)] = []
        var k = 0
        for c in store.configs where dayMask(c) & bit != 0 {
            defer { k += 1 }
            // Only occurrences actually drawn on the page in view fan (a dense date's other pages stay put).
            guard page.contains(where: { $0.day == day && $0.range.contains(k) }) else { continue }
            // Proximity to the tip as drawn now (its own date's deformed layer), not the flat sheet.
            let p = FoilDeform.screen(FoilMaterialPoint(sheet: occurrencePoint(c, day: day), layer: Double(day)),
                                      pose: pose, dents: flat, layout: layout)
            drawn.append((c, p))
        }
        // A fan opens within 90 pt of its roots. Once fully open it stays open while the finger keeps
        // to its row, anywhere along the reach: the finger can then walk every group out, however far
        // from the stationary root that group's folds stand.
        var held = false
        var rowY = 0.0
        var frozenFirst: Int?
        var near = drawn.filter { hypot($0.1.x - finger.x, $0.1.y - finger.y) < 90 }
        if let open = openFan, open.day == day, open.page == pageIndex, open.mode == mode {
            let members = drawn.filter { open.ids.contains($0.0.id) }
            rowY = Double(members.map(\.1.y).reduce(0, +) / CGFloat(max(members.count, 1)))
            frozenFirst = open.first
            // Anywhere along its row on the glass: beyond the reach's ends the finger still holds the
            // first or last group out (the reach is narrow edge-on; the finger is not).
            if members.count > 1, abs(finger.y - rowY) < 90, finger.x >= 0, finger.x <= size.width {
                near = members
                held = true
            }
        }
        if !held { openFan = nil }
        guard near.count > 1 else { fanCache = (key, nil, nil); return nil }
        let sorted = near.sorted { ($0.1.x, $0.0.id.uuidString) < ($1.1.x, $1.0.id.uuidString) }
        var f = FoilFan(day: day)
        for item in sorted { f.roots[item.0.id] = item.1 }
        // The fan stays on foil that is drawn and reachable: this date's layer, at the row, where it
        // is not rolled away past the hinge's bend and lies inside the glass's thumb margins. Its
        // screen extent sets how many folds can stand apart at a pickable spacing; with more than
        // that (a dense page), the finger's position along the reach chooses which successive folds
        // stand out, while the rest keep to the stationary root.
        let row = layout.y(minute: Double(sorted[0].0.hour * 60 + sorted[0].0.minute))
        // No sampled stretch (a degenerate pose): the glass between the thumb margins, at the pose's scale.
        // The reach depends on the row and the unsplayed sheet, not on the finger: sampled once per pose.
        var reachKey = key
        reachKey.finger = CGPoint(x: row, y: 0)
        let sampled: [(sheet: Double, screen: Double)]?
        if let cached = reachCache, cached.key == reachKey { sampled = cached.reach } else {
            sampled = Self.fanReach(row: row, day: day, pose: pose, dents: flat, layout: layout)
            reachCache = (reachKey, sampled)
        }
        let reach = sampled
            ?? Self.glassReach(root: sorted[0].1.x, rootSheet: occurrencePoint(sorted[0].0, day: day).x,
                               scale: max(stage.pose.scale, 0.1), width: Double(size.width))
        let rootSheet = sorted.map { occurrencePoint($0.0, day: day).x }
        let columnSpan = reach.count > 1 ? reach.last!.screen - reach.first!.screen : 0
        if reach.count > 1, Self.opensAlongColumn(reachSpan: columnSpan) {
            // Edge-on the row's reachable foil can be narrower than one fingertip (a contact near the
            // sheet's edge leaves ~30 pt of it): the folds open along the root's column instead, where
            // the rows stand at full height. The finger's place along the row (between the glass's thumb
            // margins) chooses which group stands out; once it leaves the row toward a tip that group is
            // kept, so the tip it reaches is the one its leader names.
            let rootScreen = sorted[0].1
            let probe = FoilDeform.screen(FoilMaterialPoint(sheet: CGPoint(x: rootSheet[0], y: row + 10), layer: Double(day)),
                                          pose: pose, dents: flat, layout: layout)
            let measured = Double(probe.y - rootScreen.y) / 10                   // screen points per sheet point, down the column
            let perSheet = abs(measured) < 0.1 ? 0.1 : measured
            let top = Double(safeTop) + 90, bottom = Double(size.height) - 150
            // One fingertip below the root and one above: both inside the band the open fan is held in
            // (90 pt of the row), so the finger can go to either tip without the fan closing.
            var slots: [Double] = []   // screen offsets from the root: below, then above
            var k = 1
            while slots.count < sorted.count, k < 2 {
                for sign in [1.0, -1.0] {
                    let y = Double(rootScreen.y) + sign * Double(k) * Self.fanSpacing
                    if y > top, y < bottom, slots.count < sorted.count { slots.append(sign * Double(k) * Self.fanSpacing) }
                }
                k += 1
            }
            let shown = max(min(sorted.count, slots.count), 1)
            let margin = 28.0, w = Double(size.width)
            let along = min(max((Double(finger.x) - margin) / max(w - 2 * margin, 1), 0), 1)
            var first = sorted.count > shown ? Int((along * Double(sorted.count - shown)).rounded()) : 0
            let onRow = !held || abs(Double(finger.y) - rowY) < Self.fanRowBand
            if held, !onRow, let kept = frozenFirst { first = kept }
            var full = held
            for (i, item) in sorted.enumerated() {
                let occ = FoilOccurrence(id: item.0.id, day: day)
                f.offsets[occ] = 0
                guard i >= first, i < first + shown, i - first < slots.count else { f.lifts[occ] = 0; continue }
                let proximity = held ? 1 : max(0, 1 - hypot(item.1.x - finger.x, item.1.y - finger.y) / 90)
                if proximity * 1.6 >= 1 { full = true }
                f.lifts[occ] = slots[i - first] / perSheet * min(1, proximity * 1.6)
            }
            if full { openFan = (day, pageIndex, mode, Set(sorted.map { $0.0.id }), reach.first!.screen, reach.last!.screen, first) }
        } else if reach.count > 1 {
            let lo = reach.first!.screen, hi = reach.last!.screen
            let span = hi - lo
            let fit = max(Int(span / Self.fanMinSpacing) + 1, 1)
            let shown = min(sorted.count, fit)
            let spacing = shown > 1 ? min(Self.fanSpacing, span / Double(shown - 1)) : 0
            let along = min(max((finger.x - lo) / max(span, 1), 0), 1)
            let first = sorted.count > shown ? Int((along * Double(sorted.count - shown)).rounded()) : 0
            let window = first..<(first + shown)
            let mean = window.map { sorted[$0].1.x }.reduce(0, +) / Double(shown)
            let start = min(max(mean - Double(shown - 1) / 2 * spacing, lo), hi - Double(shown - 1) * spacing)
            var full = held
            for (i, item) in sorted.enumerated() {
                // Outside the window a fold keeps to the stationary root (still one of this date's fan).
                guard window.contains(i) else { f.offsets[FoilOccurrence(id: item.0.id, day: day)] = 0; continue }
                let target = start + Double(i - first) * spacing
                let proximity = held ? 1 : max(0, 1 - hypot(item.1.x - finger.x, item.1.y - finger.y) / 90)
                if proximity * 1.6 >= 1 { full = true }
                let sheetX = Self.sheetX(atScreen: target, in: reach)
                f.offsets[FoilOccurrence(id: item.0.id, day: day)] = (sheetX - rootSheet[i]) * min(1, proximity * 1.6)
            }
            // Fully open: from here the fan is held along its reach.
            if full { openFan = (day, pageIndex, mode, Set(sorted.map { $0.0.id }), lo, hi, nil) }
        }
        // The fanned tips, under the deformation actually drawn (the splay just found).
        fanCache = (key, nil, f)
        let splayed = stage.dents(pose)
        for (c, _) in sorted {
            var p = occurrencePoint(c, day: day)
            p.x += f.offsets[FoilOccurrence(id: c.id, day: day)] ?? 0
            p.y += f.lifts[FoilOccurrence(id: c.id, day: day)] ?? 0
            f.tips[c.id] = FoilDeform.screen(FoilMaterialPoint(sheet: p, layer: Double(day)), pose: pose, dents: splayed, layout: layout)
        }
        fanCache = (key, f, nil)
        return f
    }

    @ObservationIgnored private var fanCache: (key: FoilFanKey, fan: FoilFan?, partial: FoilFan?)?
    @ObservationIgnored private var reachCache: (key: FoilFanKey, reach: [(sheet: Double, screen: Double)]?)?
    /// A fan the finger has fully opened: its date, page, members and screen reach (held while the
    /// finger stays on its row within the reach).
    @ObservationIgnored private var openFan: (day: Int, page: Int, mode: Mode, ids: Set<UUID>, lo: Double, hi: Double, first: Int?)?

    /// Whether a fan opens along the root's column: the row's reachable foil is too short for two
    /// folds a fingertip apart.
    static func opensAlongColumn(reachSpan: Double) -> Bool { reachSpan < fanMinSpacing }
    /// How far (screen points) the finger may stray from the row and still choose along it.
    static let fanRowBand = 22.0

    /// Fanned folds stand this far apart on the glass, and never closer than a fingertip.
    static let fanSpacing = 58.0, fanMinSpacing = 44.0

    /// The reachable stretch of a date's layer along one row: sheet x and its screen x, in screen
    /// order, sampled where the layer is drawn (not rolled away past the bend, which drawing and
    /// picking both discard) and inside the glass's thumb margins. The longest such run.
    static func fanReach(row: Double, day: Int, pose: FoilPose, dents: [FoilGPUDent], layout: FoilLayout,
                         margin: Double = 28) -> [(sheet: Double, screen: Double)]? {
        let w = Double(layout.size.width)
        var best: [(sheet: Double, screen: Double)] = [], run: [(sheet: Double, screen: Double)] = []
        for i in 0...200 {
            let x = w * Double(i) / 200
            let m = FoilMaterialPoint(sheet: CGPoint(x: x, y: row), layer: Double(day))
            let pos = FoilDeform.position(m, pose: pose, dents: dents)
            let sx = Double(pose.project(pos.p, layout: layout).x)
            // Kept exactly where drawing and picking keep it: cut ≤ 0 (−1 face-on, 0 on a fully opened bend).
            if pos.cut <= 0, sx >= margin, sx <= w - margin, run.last.map({ sx > $0.screen }) ?? true {
                run.append((x, sx))
            } else {
                if run.count > best.count { best = run }
                run = []
            }
        }
        if run.count > best.count { best = run }
        return best.isEmpty ? nil : best
    }

    /// A straight reach across the glass's thumb margins about one root, for when none can be sampled.
    static func glassReach(root: Double, rootSheet: Double, scale: Double, width: Double, margin: Double = 28)
        -> [(sheet: Double, screen: Double)] {
        [(rootSheet + (margin - root) / scale, margin), (rootSheet + (width - margin - root) / scale, width - margin)]
    }

    /// The sheet x drawn at a screen x along a reach (linear between its samples).
    static func sheetX(atScreen x: Double, in reach: [(sheet: Double, screen: Double)]) -> Double {
        guard let a = reach.first, let b = reach.last else { return x }
        if x <= a.screen { return a.sheet }
        if x >= b.screen { return b.sheet }
        for k in 1..<reach.count where reach[k].screen >= x {
            let p = reach[k - 1], q = reach[k]
            let t = (x - p.screen) / max(q.screen - p.screen, 1e-6)
            return p.sheet + (q.sheet - p.sheet) * t
        }
        return b.sheet
    }

    /// A fanned occurrence of `c` in `fan`: its stationary root and its own tip.
    func fannedTip(_ c: AlarmConfig, in fan: FoilFan?) -> (root: CGPoint, tip: CGPoint)? {
        let occ = FoilOccurrence(id: c.id, day: fan?.day ?? 0)
        guard let fan, let off = fan.offsets[occ], abs(off) > 1 || abs(fan.lifts[occ] ?? 0) > 1,
              let root = fan.roots[c.id], let tip = fan.tips[c.id] else { return nil }
        return (root, tip)
    }

    /// Where a name's one leader ends: once its fold is fanned, its own pickable tip (never the lip
    /// it shared while collapsed); opened and collapsed, the lip of the date it leads to.
    func nameLeaderEnd(_ c: AlarmConfig, fan: FoilFan?) -> CGPoint? {
        if let fanned = fannedTip(c, in: fan) { return fanned.tip }
        return lipScreen(c)
    }

    /// The alarms with an impression on the page in view (a dense week's other pages lay out nothing).
    func drawnOnPage() -> Set<UUID> {
        let page = pages[currentPage]
        var seen = Array(repeating: 0, count: 7)
        var out: Set<UUID> = []
        for c in store.configs {
            let mask = dayMask(c)
            if mask == 0 { out.insert(c.id); continue }
            for d in 0..<7 where mask & (1 << d) != 0 {
                let k = seen[d]
                seen[d] += 1
                if page.contains(where: { $0.day == d && $0.range.contains(k) }) { out.insert(c.id) }
            }
        }
        return out
    }

    // MARK: Frame for the renderer

    private func frame(pose: FoilPose, time: CFTimeInterval) -> FoilFrame {
        var f = FoilFrame(pose: pose)
        identMap = [:]
        identDay = [:]
        let splay = splayOffsets()
        let lifts = fan()?.lifts ?? [:]
        var roots: [Int: (pos: SIMD2<Float>, radius: Float, count: Int)] = [:]
        var rootOf: [(index: Int, key: Int)] = []
        let page = pages[currentPage]
        // Ordinals per date, counted as the configs are walked (alarm order).
        var seen = Array(repeating: 0, count: 7)
        // The reverse stays clean: scheduled alarms leave no impression there, only recorded mornings do.
        // One tip per occurrence: each of an alarm's days gets its own dent, position and pick ID.
        for (i, c) in store.configs.enumerated() where mode != .history {
            if draft?.config.id == c.id { continue }
            // Restored on the press but still seating: the patch is what is drawn there until it lands.
            if seatingID == c.id { continue }
            let print = c.touchPrint
            let radius = Float(min(max((print?.meanRadius ?? 20) * 0.85, 13), 30))
            let skid = print.map { SIMD2(Float($0.skid.dx * size.width * 3), Float($0.skid.dy * size.height * 3)) } ?? .zero
            let y = Float(layout.y(minute: Double(c.hour * 60 + c.minute)))
            let mask = dayMask(c)
            // A spent alarm (no day this week) keeps only its impression on the front face.
            var days: [Int] = []
            if mask == 0 { days = [7] } else {
                for d in 0..<7 where mask & (1 << d) != 0 {
                    let k = seen[d]
                    seen[d] += 1
                    if page.contains(where: { $0.day == d && $0.range.contains(k) }) { days.append(d) }
                }
            }
            for day in days {
                let ident = Self.occurrenceIdent(index: i, day: day)
                identMap[ident] = c.id
                identDay[ident] = day
                var d = FoilGPUDent()
                let x = day == 7 ? baseX(c) : occurrenceX(c, day: day)
                d.pos = SIMD2(Float(x), y)
                d.radius = radius
                d.skid = skid
                d.depth = c.enabled ? 12 : 6
                d.pull = c.enabled ? 1 : 0.35
                d.shim = c.enabled ? 0 : 1
                d.dayMask = 1 << UInt32(day)
                d.recurrence = mask
                d.ident = ident
                let touched = touchedID == c.id && (touchedDay == nil || touchedDay == day)
                d.highlight = touched ? 1 : (scrubDay == day ? 0.6 : 0)
                d.splay = Float(splay[FoilOccurrence(id: c.id, day: day)] ?? 0)
                let rootPos = d.pos
                // A fold opened along its root's column carries its impression to its own row there.
                d.pos.y += Float(lifts[FoilOccurrence(id: c.id, day: day)] ?? 0)
                f.dents.append(d)
                guard day < 7 else { continue }
                // Roots are computed per date: alarms sharing a minute on this date grow from one root.
                let key = day * 1440 + c.hour * 60 + c.minute
                rootOf.append((f.dents.count - 1, key))
                var r = roots[key] ?? (pos: rootPos, radius: d.radius, count: 0)
                r.count += 1
                roots[key] = r
            }
        }
        for (index, key) in rootOf where (roots[key]?.count ?? 0) > 1 { f.dents[index].sharesRoot = 1 }
        for (key, r) in roots where r.count > 1 {
            // A shared root for coincident occurrences: it stays still while the tips fan out of it.
            var root = FoilGPUDent()
            root.pos = r.pos
            root.radius = r.radius * 1.25
            root.depth = 7
            root.pull = 0.6
            root.dayMask = 1 << UInt32(key / 1440)
            f.dents.append(root)
        }
        if let draft {
            // The draft is held at the anchor: a deep dent wedging the fold open.
            var d = FoilGPUDent()
            let sheetAnchor = CGPoint(x: draft.anchor.x, y: layout.y(minute: Double(draft.minuteOfDay)))
            d.pos = SIMD2(Float(sheetAnchor.x), Float(sheetAnchor.y))
            // Sized on the glass, not the sheet: it stays a fingertip at any magnification.
            let k = Float(max(pose.scale, 1))
            d.radius = 22 / k
            d.depth = (setPressing ? 22 : 16) / k
            d.pull = 1
            d.dayMask = draft.config.repeats ? dayMask(draft.config) | 1
                : 1 << UInt32(min(max((draft.resolvedDayOffset(now: now) ?? draft.dayOffset) - shownWeek, 0), 6))
            d.ident = Self.draftIdent
            d.highlight = 0.4
            d.shim = draft.config.enabled ? 0 : 1
            f.dents.append(d)
        }
        // The big face-on time, printed in registration across the pleats.
        if let featured, let atlas = stage.renderer?.atlas, mode != .history, mode != .chain {
            let text = FoilText.time(featured.date)
            let width = size.width * 0.84
            // The strokes live on the pleats of the days this alarm rings (from its next one on),
            // so the edge roll discovers the time folded into those days.
            let mask = dayMask(featured.config)
            var pleats = (0..<7).filter { mask & (1 << $0) != 0 }
            if pleats.count < 3 { pleats = Array(Set(pleats + [0, 2, 4])).sorted() }
            var glyphs = atlas.layout(text, origin: CGPoint(x: size.width * 0.08, y: bigTimeTop), width: width, pleats: pleats)
            // The strokes that cross the hinge's bend are printed on today's face: opened, the lit
            // bend carries its own registered piece of the numeral. Ownership is decided once, on
            // the resting material (the featured contact), so moving the pivot never reassigns ink.
            let hinge = Float(rollContact.x)
            let band = Float(FoilDeform.hingeRadius * Double.pi / 2) + 4
            for i in glyphs.indices {
                let r = glyphs[i].rect
                // Only the inked middle of the cell counts (its margins are blank).
                let inkL = r.x + r.z * 0.18, inkR = r.x + r.z * 0.82
                if inkR > hinge - band, inkL < hinge + 4, glyphs[i].uv.w > 0.5 { glyphs[i].style.x = 0 }
            }
            f.glyphs = glyphs
            f.inkAlpha = mode == .making ? 0 : 1   // no ghost of the home time over the working surface
        }
        if store.configs.isEmpty, draft == nil, mode == .face {
            // The empty sheet's slight hollow at thumb height.
            var h = FoilGPUDent()
            h.pos = SIMD2(Float(hollow.x), Float(hollow.y))
            h.radius = 26
            h.depth = 3.5
            h.dayMask = 1
            f.dents.append(h)
        }
        f.night = 0
        f.underside = mode == .history ? 1 : 0
        f.dents = cull(f.dents, pose: pose)
        return f
    }

    /// Dents beyond what the renderer takes in one pass: the ones whose impression is on the glass
    /// (or touched, or being made) are kept first; any still left over are counted, not dropped
    /// silently (`culledDents` is engraved on the edge).
    private func cull(_ dents: [FoilGPUDent], pose: FoilPose) -> [FoilGPUDent] {
        guard dents.count > FoilRenderer.maxDents else {
            if culledDents != 0 { Task { @MainActor in self.culledDents = 0 } }
            return dents
        }
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -60, dy: -60)
        func rank(_ d: FoilGPUDent) -> Int {
            if d.ident == Self.draftIdent || d.highlight > 0.5 { return 0 }
            let p = pose.project(SIMD3(Double(d.pos.x), Double(d.pos.y), 0), layout: layout)
            return bounds.contains(p) ? 1 : 2
        }
        let ranked = dents.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
        let kept = ranked.prefix(FoilRenderer.maxDents)
        let lost = ranked.dropFirst(FoilRenderer.maxDents).filter { rank($0.element) < 2 }.count
        if lost != culledDents { Task { @MainActor in self.culledDents = lost } }
        return kept.sorted { $0.offset < $1.offset }.map(\.element)
    }


    /// Whether the person already asked to be reminded before the signature ends (then the line goes).
    var remindersOn = SigningExpiry.remindersOn

    /// The lines engraved above the clock, each on its own row: the date, the ringing notice when
    /// there is one, the signing reminder when it is due. The clock is placed below all of them.
    var header: FoilHeaderLayout {
        FoilHeaderLayout(safeTop: safeTop,
                         access: access == .denied || access == .unavailable,
                         signing: SigningExpiry.expirationDate != nil && !remindersOn && !store.configs.isEmpty && mode == .face)
    }

    var bigTimeTop: CGFloat { header.clockTop }
    var bigTimeHeight: CGFloat {
        guard let featured, let atlas = stage.renderer?.atlas else { return 120 }
        return atlas.height(FoilText.time(featured.date), width: size.width * 0.84)
    }

    // MARK: Regions of the glass

    var datedEdge: CGRect { CGRect(x: size.width - 40, y: safeTop + 190, width: 40, height: size.height - safeTop - 190 - 150) }
    var nearEdge: CGRect { CGRect(x: 0, y: size.height - safeBottom - 74, width: size.width, height: safeBottom + 74) }
    /// The Home indicator's band: a swipe that starts here is the system's, first time, every time.
    /// The foil's near-edge controls are full size just inboard of it.
    var homeIndicatorBand: CGRect {
        let h = max(safeBottom, 20)
        return CGRect(x: 0, y: size.height - h, width: size.width, height: h)
    }
    /// The part of a near-edge region above the Home indicator's band.
    private func inboard(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: r.minY, width: r.width, height: max(min(r.maxY, homeIndicatorBand.minY) - r.minY, 0))
    }
    /// The lifted length of the near edge (matches what FoilSheetView draws), plus a margin to grab it.
    var napCorner: CGRect {
        let length = napArmed ? min(150 + (napDistance ?? 0), size.width - 16) : 56
        let w = max(length + 20, 110)
        return inboard(CGRect(x: size.width - w, y: nearEdge.minY - 60, width: w, height: nearEdge.height + 60))
    }
    var leaveCorner: CGRect { inboard(CGRect(x: 0, y: nearEdge.minY, width: 130, height: nearEdge.height)) }
    var testLip: CGRect { inboard(CGRect(x: 130, y: nearEdge.minY + 18, width: size.width - 260, height: nearEdge.height - 18)) }
    var turnLine: CGRect { CGRect(x: 0, y: safeTop - 10, width: size.width * 0.7, height: 34) }
    var hollow: CGPoint { CGPoint(x: size.width * 0.5, y: size.height * 0.64) }

    // MARK: Touches

    func handle(_ t: FoilTouch) {
        now = Date()
        switch t.phase {
        case .began: began(t)
        case .moved: moved(t)
        case .ended: ended(t, cancelled: false)
        case .cancelled: ended(t, cancelled: true)
        }
        let still = tracks.values.contains { $0.stationaryThumb }
        if still != thumbHeldStill { thumbHeldStill = still }
    }

    /// A thumb is down and still: a second finger on the dated edge is a roll, whatever is drawn there.
    private(set) var thumbHeldStill = false

    /// While an untouched new draft is held by a still thumb, the editor's date control yields the
    /// dated edge to the raw touch path, so the second finger reaches the same roll decision before
    /// and after the 420 ms hold.
    var datedEdgeYieldsToRoll: Bool {
        guard mode == .making, let draft, draft.minuteOfDay == draftStartMinute else { return false }
        return thumbHeldStill
    }

    private func sample(_ p: CGPoint, _ r: CGFloat, _ time: TimeInterval) -> TouchPrint.Sample {
        TouchPrint.Sample(x: p.x / max(size.width, 1), y: p.y / max(size.height, 1), radius: r, t: time)
    }

    private func began(_ t: FoilTouch) {
        var track = Track(role: .undecided, start: t.location, location: t.location, startTime: t.timestamp, time: t.timestamp)
        track.samples = [sample(t.location, t.radius, t.timestamp)]
        let p = t.location
        let others = tracks.values

        // A touch that lands in the Home indicator's band belongs to iOS: nothing on the foil claims it,
        // so a swipe up from there leaves the app on the first try (the system edge is not deferred).
        if homeIndicatorBand.contains(p) {
            track.role = .ignore
            tracks[t.id] = track
            return
        }

        switch mode {
        case .history:
            track.role = turnLine.insetBy(dx: 0, dy: -10).contains(p) ? .turnOver : .ignore
            if track.role == .turnOver { stage.set { $0.anchor = p } }
        case .chain:
            track.role = .ignore
        case .making:
            guard let draft else { track.role = .ignore; break }
            let a = stageAnchor(draft)
            if datedEdge.insetBy(dx: -14, dy: 0).contains(p), draft.minuteOfDay == draftStartMinute,
               let (thumbID, thumb) = tracks.first(where: { $0.value.role == .anchor || ($0.value.planted && $0.value.stationaryThumb) }).map({ ($0.key, $0.value) }),
               thumb.stationaryThumb {
                // The 420 ms hold opened a draft, but the second finger went to the dated edge:
                // this is a deliberate roll with the thumb planted. The untouched draft closes unsaved.
                plantedRoll = true          // keeps the pin through closing the untouched draft
                self.draft = nil
                original = nil
                minutesOpen = false
                mode = .face
                holdingAnchor = false
                tracks = tracks.mapValues { var v = $0; if v.role == .anchor { v.role = .ignore }; return v }
                tracks[thumbID]?.role = .ignore
                tracks[thumbID]?.planted = true
                stage.set { $0.slide = 0; $0.scale = 1; $0.pan = .zero }
                holdTimer?.cancel()
                holdTimer = nil
                track.role = .roll
                track.baseTurn = 0
                // A thumb whose first pick found no foil plants nothing: the roller rolls nothing.
                if !plantRoll(at: thumb.location, thumb: thumbID) { track.role = .ignore; plantedRoll = false; stage.pin = nil }
                break
            }
            if others.contains(where: { $0.role == .anchor }) {
                track.role = .mover
            } else if hypot(p.x - a.x, p.y - a.y) < 34 || setEngravingRect(draft).contains(p), !holdingAnchor {
                // The original dent, or the visible `Set` engraved beside it: both seal, keeping the press.
                track.role = .setPress
                setPressing = true
                stage.redraw()
            } else {
                track.role = .mover
            }
            if track.role == .mover {
                track.baseMinute = draft.minuteOfDay
                FoilHaptics.prepare()
            }
        case .face, .edge:
            if let (thumbID, anchor) = tracks.first(where: { $0.value.stationaryThumb }).map({ ($0.key, $0.value) }),
               datedEdge.insetBy(dx: -14, dy: 0).contains(p) || anchor.role == .bare || anchor.role == .anchor {
                // A second finger while the first holds still.
                if datedEdge.insetBy(dx: -14, dy: 0).contains(p) {
                    // The second finger claims the roll, whether the first finger is on bare foil, its
                    // pick still pending, or on a saved ridge: its hold must not open a draft or an edit,
                    // and a pick landing later must not change its role.
                    holdTimer?.cancel()
                    holdTimer = nil
                    tracks[thumbID]?.role = .ignore
                    tracks[thumbID]?.planted = true
                    track.role = .roll
                    track.baseTurn = rollProgress
                    // A thumb whose first pick found no foil plants nothing: the roller rolls nothing.
                    if !plantRoll(at: anchor.location, thumb: thumbID) { track.role = .ignore }
                } else {
                    startMaking(at: anchor.location, isNew: true)
                    tracks = tracks.mapValues { var v = $0; if v.role == .bare { v.role = .anchor }; return v }
                    holdingAnchor = true
                    track.role = .mover
                    track.baseMinute = self.draft?.minuteOfDay ?? 0
                }
            } else if mode == .face, turnLine.contains(p) {
                track.role = .turnOver
                stage.set { $0.anchor = p }
            } else if datedEdge.insetBy(dx: -8, dy: 0).contains(p) {
                track.role = .scrub
                track.baseTurn = stage.pose.turn
                scrub(at: p)
            } else if mode == .face, outstandingMorning == nil, napCorner.contains(p) || (napArmed && inboard(napCorner.insetBy(dx: -20, dy: -20)).contains(p)) {
                track.role = .nap
                track.baseNap = napArmed ? (napDistance ?? 0) : 0
                track.napWasArmed = napArmed
                track.napStartMinutes = napMinutes
            } else if mode == .face, outstandingMorning == nil, testLip.contains(p) {
                track.role = .ignore // the lip is a SwiftUI control
            } else if mode == .face, outstandingMorning == nil, leaveCorner.contains(p) {
                track.role = .bare
                scheduleHold(for: t.id, at: p)  // the actual touch, not a fixed point
                track.firstPickPending = true
                let id = t.id
                stage.pickMaterial(p) { [weak self] pick in self?.resolveFirstPick(pick, track: id) }
            } else {
                track.role = .undecided
                track.firstPickPending = true
                let id = t.id
                stage.pickMaterial(p) { [weak self] pick in self?.resolveFirstPick(pick, track: id) }
            }
        }
        tracks[t.id] = track
    }

    /// Presses the current frame's occurrences (and their pick identities) without drawing it.
    func pressIdents() { _ = frame(pose: stage.pose, time: CACurrentMediaTime()) }
    /// The pick identity of one of an alarm's pressed occurrences (as the GPU pick would return it).
    func pickIdent(of id: UUID) -> UInt32? { identMap.filter { $0.value == id }.keys.min() }

    /// The first-contact frame's pick: the touch keeps the visible triangle's material point (whatever
    /// the sheet has done since), and a roll planted on it takes that point as hinge and pin at once.
    func resolveFirstPick(_ pick: FoilPick, track id: ObjectIdentifier) {
        // No answer (no renderer yet) is not a miss: the thumb's first pick stays outstanding.
        if var track = tracks[id], track.firstPickPending, pick.answered {
            track.firstPickPending = false
            if let m = pick.material { track.material = m } else { track.missed = true }
            tracks[id] = track
            // A roll planted on this thumb has been holding its first visible movement for this answer:
            // the picked point becomes hinge and pin together; a pick that found no foil abandons the
            // roll. No answer at all (no renderer yet) leaves it pending until the thumb lifts.
            if track.planted, plantedRoll, plantAwaitingPick, pick.answered { commitPlant(pick.material) }
        }
        resolvePick(pick.ident, track: id)
    }

    func resolvePick(_ ident: UInt32, track id: ObjectIdentifier) {
        guard var track = tracks[id], track.role == .undecided else { return }
        if let config = identMap[ident] {
            track.role = .ridge(config)
            touchedID = config
            touchedDay = identDay[ident]
            splayFinger = track.location
            FoilHaptics.detent()
            scheduleHold(for: id, at: track.start, editing: config)
        } else if mode == .face {
            track.role = .bare
            scheduleHold(for: id, at: track.start)
        } else {
            track.role = .splay
            splayFinger = track.location
        }
        tracks[id] = track
        stage.redraw()
    }

    /// Holding still opens: a bare patch starts a draft, a saved ridge opens it for editing.
    private func scheduleHold(for id: ObjectIdentifier, at p: CGPoint, editing: UUID? = nil) {
        holdTimer?.cancel()
        holdTimer = Task { [weak self] in
            let hold = FoilTuning.hold(editing == nil ? FoilTuning.draftHold : FoilTuning.editHold, .hold)
            try? await Task.sleep(for: .milliseconds(Int(hold * 1000)))
            guard let self, !Task.isCancelled, let track = self.tracks[id],
                  hypot(track.location.x - track.start.x, track.location.y - track.start.y) < FoilTuning.slop(FoilTuning.holdSlop, .hold) else { return }
            if let editing, let config = self.store.config(id: editing) {
                self.edit(config, thumb: id)
                self.tracks[id]?.role = .ignore
                self.tracks[id]?.planted = true   // still the thumb a second finger can roll around
            } else if track.role == .bare {
                self.startMaking(at: p, isNew: true)
                self.tracks[id]?.role = .anchor
                self.holdingAnchor = true
            }
        }
    }

    private func moved(_ t: FoilTouch) {
        guard var track = tracks[t.id] else { return }
        let previous = (track.location, track.time)
        track.location = t.location
        track.time = t.timestamp
        track.recent.append((t.location, t.timestamp))
        track.recent.removeAll { t.timestamp - $0.1 > 0.1 }
        for c in t.coalesced { track.samples.append(sample(c.0, c.1, c.2)) }
        if track.samples.count > 240 { track.samples.removeFirst(track.samples.count - 240) }
        let dx = t.location.x - track.start.x, dy = t.location.y - track.start.y

        switch track.role {
        case .undecided, .bare:
            if hypot(dx, dy) > FoilTuning.slop(FoilTuning.holdSlop, .hold), track.role == .bare { track.role = .splay }
        case .ridge:
            // A thumb rolling on its pad while it holds a ridge is still holding (FoilTuning.ridgeSlop).
            if hypot(dx, dy) > FoilTuning.slop(FoilTuning.ridgeSlop, .hold) { track.role = .splay; holdTimer?.cancel() }
        case .splay:
            splayFinger = t.location
            let id = t.id
            stage.pick(t.location) { [weak self] ident in
                guard let self, self.tracks[id] != nil else { return }
                if let c = self.identMap[ident], c != self.touchedID || self.identDay[ident] != self.touchedDay {
                    self.touchedID = c
                    self.touchedDay = self.identDay[ident]
                    FoilHaptics.detent()
                }
            }
            stage.redraw()
        case .roll:
            let t = max(min(track.baseTurn + Double(-dx) / FoilTuning.travel(FoilTuning.rollSpan, .roll), 1.08), 0)
            // Until the thumb's material point is known the sheet does not visibly move: the first moving
            // frame already turns about the triangle the thumb touched (commitPlant applies this progress).
            if !plantAwaitingPick { applyRoll(t) }
            rollProgress = t
        case .scrub:
            if abs(dx) > FoilTuning.travel(FoilTuning.scrubToRoll, .sheet), abs(dx) > abs(dy) * 1.4 {
                // Rolling the dated edge inward turns the week edge-on around the sheet's middle.
                if tracks.values.allSatisfy({ $0.role != .anchor && $0.role != .bare }), rollProgress == 0 {
                    // Rolled from the dated edge alone: the week opens around the featured contact.
                    let c = rollContact
                    stage.set { $0.anchor = c; $0.anchorZ = 0; $0.rollCenter = c }
                }
                track.role = .roll
                track.baseTurn = rollProgress
            } else {
                scrub(at: t.location)
            }
        case .turnOver:
            let turn = min(max(Double(dx) / Double(size.width) * Double.pi * 1.1 * FoilTuning.sensitivity(.roll) + (mode == .history ? Double.pi : 0), 0), Double.pi)
            stage.set { $0.turn = turn }
            turnProgress = turn / Double.pi
        case .nap:
            // Measured from the latched pull: up or left draws the lip out, down or right pushes it back.
            let pull = abs(dy) >= abs(dx) * 0.8 ? Double(-dy) : Double(-dx) * 0.8
            var d = FoilDefaults.napLatch(base: track.baseNap, pull: pull)
            // Hysteresis: a thumb resting on a minute boundary keeps the minute it shows.
            if d >= 0, let shown = lastDetentMinute.map({ $0 - FoilDefaults.napRange.lowerBound }) {
                let k = FoilTuning.detent(d, step: 3, current: shown, band: FoilTuning.napHysteresis)
                if k == shown { d = min(max(d, Double(k) * 3), Double(k + 1) * 3 - 0.001) }
            }
            napDistance = max(d, 0)
            napArmed = d > -FoilDefaults.napRetract
            let m = FoilDefaults.napMinutes(forDistance: d)
            if m != lastDetentMinute { lastDetentMinute = m; FoilHaptics.detent() }
            if m != track.napStartMinutes || napArmed != track.napWasArmed { track.napCrossed = true }
        case .mover:
            moveTime(&track, previous: previous)
        case .setPress:
            if hypot(dx, dy) > 70 { track.role = .mover; setPressing = false; track.baseMinute = draft?.minuteOfDay ?? 0 }
        case .anchor, .ignore:
            break
        }
        tracks[t.id] = track
    }

    private func ended(_ t: FoilTouch, cancelled: Bool) {
        guard let track = tracks.removeValue(forKey: t.id) else { return }
        if track.planted, plantedRoll, !tracks.values.contains(where: { $0.planted }) { releasePlant() }
        let dx = t.location.x - track.start.x, dy = t.location.y - track.start.y
        let quick = t.timestamp - track.startTime < FoilTuning.tapTime && hypot(dx, dy) < FoilTuning.slop(FoilTuning.tapSlop, .sheet)
        // The release velocity along x (pt/s): a flick decides a roll or a turn by its direction.
        let vx = Double(FoilTuning.velocity(track.recent + [(t.location, t.timestamp)]).dx)
        holdTimer?.cancel()

        switch track.role {
        case .undecided, .bare:
            if mode == .face, quick, !cancelled {
                // A single tap latches the first contact for one-handed setting.
                startMaking(at: track.start, isNew: true)
            } else if mode == .edge, quick {
                settleFace()
            }
        case .ridge(let id):
            if quick { touchedID = id } // leave the readout up
        case .splay:
            if mode == .face {
                splayFinger = nil
                stage.redraw()
            }
        case .roll:
            // Rolling inward (leftward) opens the week edge-on.
            if FoilTuning.releaseOpens(progress: rollProgress, threshold: 0.4, velocity: -vx, family: .roll) {
                settleEdge()
            } else {
                settleFace()
            }
        case .scrub:
            if quick, mode == .edge { settleFace() }
        case .turnOver:
            // The turn followed the finger's hinge; the sheet comes to rest centred on its own middle.
            recentre()
            if FoilTuning.releaseOpens(progress: stage.pose.turn / Double.pi, threshold: 0.5, velocity: vx, family: .roll) {
                mode = .history
                stage.settle(response: 0.6) { $0.turn = .pi; $0.pan = .zero }
            } else {
                mode = .face
                stage.settle(response: 0.6) { $0.turn = 0; $0.pan = .zero }
            }
        case .nap:
            // A grab that crossed any minute detent (even coming back) adjusted it: it stays as shown.
            // Only a later stationary press on the latched lip seals; a cancelled touch never does.
            switch Self.napRelease(wasArmed: track.napWasArmed, armedNow: napArmed, crossed: track.napCrossed,
                                   stationary: quick, cancelled: cancelled) {
            case .seal:
                // A press on the latched lip seals it (+10 included); the press is kept like any commit's.
                var samples = track.samples
                samples.append(sample(t.location, t.radius >= 1 ? t.radius : CGFloat(samples.last?.radius ?? 22), t.timestamp))
                commitNap(print: TouchPrint(samples: samples))
            case .lift:
                // A tap on the folded corner lifts the lip to +10.
                napArmed = true
                napDistance = 0
                FoilHaptics.detent()
            case .retract:
                // Pushed back past its seat: the lip retracts.
                napDistance = nil
            case .keep:
                if track.napCrossed { FoilHaptics.detent() }
            }
            // Otherwise every whole minute from +10 to +90 stays latched for the separate seal.
        case .anchor:
            // Lifting the held thumb leaves the contact latched.
            holdingAnchor = false
        case .mover:
            if quick, let draft {
                let a = stageAnchor(draft)
                if let k = Self.tappedMark(tap: t.location, anchor: a, minutesOpen: minutesOpen) { nudge(k) }
            }
        case .setPress:
            setPressing = false
            if !cancelled, hypot(dx, dy) < 70, t.timestamp - track.startTime > 0.05 {
                var samples = track.samples
                // A lifting finger often reports no contact size; keep the last one it had.
                samples.append(sample(t.location, t.radius >= 1 ? t.radius : CGFloat(samples.last?.radius ?? 22), t.timestamp))
                commit(print: TouchPrint(samples: samples))
            }
            stage.redraw()
        case .ignore:
            break
        }
        if tracks.isEmpty, mode == .face { splayFinger = nil }
    }

    // MARK: Find

    /// Each day's band on the dated edge is divided among that day's occurrences (enabled and off),
    /// so scrubbing passes through every one of them, several on one day included.
    private func scrub(at p: CGPoint) {
        let f = min(max((p.y - datedEdge.minY) / max(datedEdge.height, 1), 0), 0.9999)
        let day = min(max(Int(f * 7), 0), 6)
        let within = f * 7 - Double(day)
        let count = occurrences(onDay: day).count
        let index = count > 1 ? min(Int(within * Double(count)), count - 1) : 0
        if day != scrubDay || index != scrubIndex {
            scrubDay = day
            scrubIndex = index
            // The scrubbed occurrence is now the subject of what follows (Test, edit).
            touchedID = nil
            touchedDay = nil
            FoilHaptics.detent()
            stage.redraw()
        }
    }

    /// Every occurrence in the displayed week, in order (for the adjustable dated edge).
    var weekOccurrences: [(day: Int, index: Int)] {
        (0..<7).flatMap { d in occurrences(onDay: d).indices.map { (d, $0) } }
    }

    /// Step the dated edge to the next or previous occurrence (VoiceOver's adjustable action).
    func scrubStep(_ delta: Int) {
        let all = weekOccurrences
        guard !all.isEmpty else { return }
        let current = all.firstIndex { $0.day == scrubDay && $0.index == scrubIndex } ?? (delta > 0 ? -1 : all.count)
        let next = all[min(max(current + delta, 0), all.count - 1)]
        scrubDay = next.day
        scrubIndex = next.index
        // As with ordinary scrubbing, the scrubbed occurrence is now the subject: a previous touched
        // selection must not keep its own page in view.
        touchedID = nil
        touchedDay = nil
        FoilHaptics.detent()
        stage.redraw()
    }

    func clearReadout() {
        touchedID = nil
        scrubDay = nil
        splayFinger = nil
        stage.redraw()
    }

    func settleFace() {
        // The roll is still waiting for the thumb's actual triangle: the settle waits with it.
        if plantAwaitingPick { pendingSettle = .face; return }
        mode = .face
        splayFinger = nil
        rollProgress = 0
        // While the planted thumb is still down its point stays on its pixel through the settle.
        let thumbDown = tracks.values.contains { $0.planted }
        if !thumbDown {
            plantedRoll = false
            stage.pin = nil
        }
        stage.settle(response: 0.55) { $0.turn = 0; $0.pitch = 0; $0.scale = 1; $0.slide = 0; $0.pan = .zero; $0.anchorZ = 0; $0.fan = 1; $0.roll = 0; $0.open = 0 }
    }

    /// The planted thumb lifted: its point is let go where it is, and a face-on sheet eases home.
    private func releasePlant() {
        // Lifted before its pick answered: the roll never moved, and it is abandoned.
        if plantAwaitingPick { abandonPlant(); return }
        plantedRoll = false
        // Only the pan constraint goes: the turn, pitch, scale and opening keep running to the endpoint
        // the gesture chose (a face-on settle a few frames in must not strand the week half open).
        stage.releasePin()
        if mode == .face { stage.settle(response: 0.55) { $0.pan = .zero } }
    }

    /// How far the dated edge has been rolled, 0 face-on … 1 edge-on.
    var rollProgress: Double = 0

    /// The roll as one composed path around the contact: the sheet turns about the planted thumb (or
    /// the featured contact) to 55° of yaw halfway and 68° at the edge, tips back 12° and steps back
    /// only to 0.82×. The week opens locally there: its pleats fan to a readable spacing around the
    /// contact (closed elsewhere), each contact creases across the opened layers, and the layers turn
    /// through a quarter bend at a hinge through the contact so their lips face the reader.
    struct RollPose: Equatable {
        var turn: Double, pitch: Double, scale: Double, roll: Double, open: Double
    }

    static let edgeTurn = 1.19, edgePitch = -0.21, edgeScale = 0.82

    static func rollPose(_ t: Double) -> RollPose {
        let t = min(max(t, 0), 1)
        let e = t * t * (3 - 2 * t)
        // 1 − (1 − t)^2.37 reaches 0.807 of the turn at t = ½: 55° halfway, 68° at the edge.
        let turn = edgeTurn * (1 - pow(1 - t, 2.37))
        func step(_ a: Double, _ b: Double) -> Double { let x = min(max((t - a) / (b - a), 0), 1); return x * x * (3 - 2 * x) }
        return RollPose(turn: turn, pitch: edgePitch * e, scale: 1 - (1 - edgeScale) * e, roll: step(0, 0.55), open: step(0.05, 0.5))
    }

    /// The contact the week opens around when no thumb is planted: the featured alarm's impression.
    var rollContact: CGPoint {
        if let featured { return dentPoint(featured.config) }
        return CGPoint(x: size.width * 0.45, y: size.height * 0.4)
    }

    private func applyRoll(_ t: Double, settle: Bool = false) {
        let p = Self.rollPose(t)
        let change: (inout FoilPose) -> Void = { $0.turn = p.turn; $0.pitch = p.pitch; $0.scale = p.scale; $0.pan = .zero; $0.fan = 1; $0.roll = p.roll; $0.open = p.open }
        if settle { stage.settle(response: 0.5, change) } else { stage.set(change) }
    }

    /// Holds a planted roll part-way (debug capture): the thumb's material point under its pixel.
    func freezePlantedRoll(thumb: CGPoint, _ t: Double) {
        plantRoll(at: thumb)
        commitPlant(materialPoint(at: thumb))
        shownTouches = [thumb, CGPoint(x: size.width - 20, y: thumb.y + 40)]
        freezeRoll(t)
    }

    /// Holds the sheet at a fraction of the edge roll (debug captures of the mid-gesture state).
    func freezeRoll(_ t: Double) {
        mode = .edge
        rollProgress = t
        if !plantedRoll {
            let c = rollContact
            stage.set { $0.anchor = c; $0.anchorZ = 0; $0.rollCenter = c }
        }
        applyRoll(t)
    }

    func settleEdge() {
        if plantAwaitingPick { pendingSettle = .edge; return }
        mode = .edge
        rollProgress = 1
        if !plantedRoll, stage.pose.roll == 0 {
            let c = rollContact
            stage.set { $0.anchor = c; $0.anchorZ = 0; $0.rollCenter = c }
        }
        applyRoll(1, settle: true)
    }

    // MARK: Make and edit

    func stageAnchor(_ draft: FoilDraft) -> CGPoint { CGPoint(x: draft.anchor.x, y: draft.anchor.y) }

    /// Where `Set` is engraved beside the held dent (FoilMakeOverlay draws it here).
    func setEngravingCenter(_ draft: FoilDraft) -> CGPoint {
        let a = stageAnchor(draft)
        let side: CGFloat = minutesOpen && a.x > size.width - 130 ? 1 : -1
        return CGPoint(x: min(max(a.x + side * 66, 44), size.width - 44), y: a.y)
    }

    /// The engraving's whole pressable area: the visible word plus a fingertip's margin.
    func setEngravingRect(_ draft: FoilDraft) -> CGRect {
        let c = setEngravingCenter(draft)
        return CGRect(x: c.x - 46, y: c.y - 20, width: 92, height: 40)
    }

    func startMaking(at p: CGPoint, isNew: Bool, config existing: AlarmConfig? = nil, held: FoilMaterialPoint? = nil) {
        var config = existing ?? AlarmConfig()
        if existing == nil {
            FoilDefaults.apply(to: &config)
            config.weekdays = []
            let m = Int((layout.minute(y: p.y) / 5).rounded()) * 5
            config.hour = ((m % 1440) + 1440) % 1440 / 60
            config.minute = ((m % 1440) + 1440) % 1440 % 60
        }
        // An existing occurrence opened near the top or bottom of the glass (from the dated edge, or
        // an early or late time) is brought into reach: the sheet slides it to a workable height.
        var p = p
        if existing != nil, held == nil {
            p.y = min(max(p.y, safeTop + 200), size.height - safeBottom - 230)
        }
        var draft = FoilDraft(config: config, isNew: isNew, anchor: CGPointCodable(x: p.x, y: p.y))
        draftStartMinute = draft.minuteOfDay
        // What Discard puts back: the alarm exactly as it was, with its working photos.
        original = existing
        newPhotos = []
        retiredPhotos = []
        if let date = config.oneShotDate, !config.repeats {
            draft.dayOffset = max(Calendar.current.dateComponents([.day], from: startOfDay(0), to: Calendar.current.startOfDay(for: date)).day ?? 0, 0)
        }
        self.draft = draft
        minutesOpen = false
        leavesOpen = false
        touchedID = nil
        scrubDay = nil
        splayFinger = nil
        mode = .making
        FoilHaptics.knock()
        // The pivot is the pressed surface itself, at its actual depth; the pin keeps that material
        // point under the touched pixel through every slide and zoom frame.
        heldMaterial = held
        let z = held.map { FoilDeform.position($0, pose: stage.pose, dents: stage.dents(stage.pose)).p.z }
            ?? surfaceDepth(at: CGPoint(x: p.x, y: layout.y(minute: Double(draft.minuteOfDay))))
        stage.set { $0.anchor = p; $0.anchorZ = z }
        followDraft(animated: true)
    }

    /// The thumb's first-touched material point while a held edit settles (cleared once the time moves).
    @ObservationIgnored private(set) var heldMaterial: FoilMaterialPoint?

    /// The saved alarm as it was when this edit opened (nil for a new one).
    @ObservationIgnored private(set) var original: AlarmConfig?
    /// Photos captured during this edit (deleted on Discard) and ones they replaced (deleted on Set).
    @ObservationIgnored var newPhotos: Set<String> = []
    @ObservationIgnored var retiredPhotos: Set<String> = []

    /// Swap a layer's reference photo inside the draft; nothing on disk is removed until Set.
    func replacePhoto(layer index: Int, with id: String) {
        newPhotos.insert(id)
        updateDraft { d in
            guard d.config.missions.indices.contains(index) else { return }
            if let old = d.config.missions[index].photoID { retiredPhotos.insert(old) }
            d.config.missions[index].photoID = id
            if d.config.photoID == nil { d.config.photoID = id }
        }
    }

    /// The minute a new draft opened at (an untouched draft can still give way to a roll).
    private var draftStartMinute = -1
    var draftOpenedMinute: Int { draftStartMinute }
    /// A roll whose pivot is a planted thumb: no pan, the contact stays under the skin.
    private(set) var plantedRoll = false

    /// Pivot the roll on the touched surface point, open the week around it, and hold that material
    /// point under the thumb's pixel. The point is the visible triangle's own, from the pick of the frame
    /// presented when the thumb landed; while that pick is outstanding the roll records its progress but
    /// does not move the sheet, so the first moving frame already turns about the touched material
    /// (hinge and pin are the same point from then through the settle). Every frame evaluates its
    /// current deformation (FoilStage.pinned).
    /// Returns false when nothing was planted: the thumb's own first pick already answered that there
    /// is no foil under it (a miss is kept for the thumb's lifetime and never picked again).
    @discardableResult
    func plantRoll(at screenPoint: CGPoint, thumb: ObjectIdentifier? = nil) -> Bool {
        let first = thumb.flatMap { tracks[$0] }
        if first?.missed == true { return false }
        plantedRoll = true
        plantPixel = screenPoint
        pendingSettle = nil
        progressBeforePlant = rollProgress
        if let known = first?.material {
            // A deeper lip stays that lip: the thumb's own first-contact answer.
            plantAwaitingPick = true
            commitPlant(known)
            return true
        }
        // Nothing moves and nothing settles until the pick answers (no timeout, no estimate): the
        // roller's movement and release are only recorded, and no estimated pin is installed (a pin
        // re-solves the pan at once, which would move an already bent sheet on a guess).
        plantAwaitingPick = true
        let pixel = screenPoint
        // The thumb's pick is already in flight (resolveFirstPick commits it); otherwise ask now.
        if first?.firstPickPending == true { return true }
        stage.pickMaterial(pixel) { [weak self] pick in
            guard let self, self.plantedRoll, self.plantAwaitingPick, self.plantPixel == pixel, pick.answered else { return }
            self.commitPlant(pick.material)
        }
        return true
    }

    /// The roll is holding its first movement for the pick.
    @ObservationIgnored private(set) var plantAwaitingPick = false
    @ObservationIgnored private var plantPixel: CGPoint?
    /// A settle the roller asked for (lifting early) while the pick was outstanding: it runs on the answer.
    private enum PendingSettle { case face, edge }
    @ObservationIgnored private var pendingSettle: PendingSettle?
    @ObservationIgnored private var progressBeforePlant = 0.0

    /// The thumb's material point is known: it becomes the hinge (roll centre and depth) and the pin at
    /// the thumb's pixel together, and any roll progress recorded meanwhile is shown (or the settle the
    /// roller already chose runs). `nil` is a genuine miss, the pick found no foil: the roll is abandoned.
    func commitPlant(_ material: FoilMaterialPoint?) {
        guard plantAwaitingPick, let pixel = plantPixel else { return }
        guard let m = material else { abandonPlant(); return }
        plantAwaitingPick = false
        let z = FoilDeform.position(m, pose: stage.pose, dents: stage.dents(stage.pose)).p.z
        stage.set { $0.anchor = pixel; $0.anchorZ = z; $0.rollCenter = m.sheet }
        stage.pin = FoilPin(material: m, pixel: pixel)
        if let settle = pendingSettle {
            pendingSettle = nil
            if settle == .edge { settleEdge() } else { settleFace() }
        } else if rollProgress > 0, tracks.values.contains(where: { $0.role == .roll }) {
            applyRoll(rollProgress)
        }
    }

    /// The planted roll ends without ever having moved: its roller rolls nothing more, the estimate's
    /// pin goes, and the sheet stays exactly as it was before the second finger came.
    private func abandonPlant() {
        plantAwaitingPick = false
        plantedRoll = false
        pendingSettle = nil
        plantPixel = nil
        rollProgress = progressBeforePlant
        stage.pin = nil
        tracks = tracks.mapValues { var v = $0; if v.role == .roll { v.role = .ignore }; return v }
    }

    /// The front face's material point under a pixel at the current pose: the eye ray meets the
    /// deformed face (a few fixed-point steps through its current depth).
    func materialPoint(at pixel: CGPoint) -> FoilMaterialPoint? {
        let pose = stage.pose
        let dents = stage.dents(pose)
        var z = 0.0
        var sheet = pose.unproject(pixel, z: z, layout: layout)
        for _ in 0..<5 {
            guard let s = sheet else { return nil }
            z = FoilDeform.position(FoilMaterialPoint(sheet: s), pose: pose, dents: dents).p.z
            sheet = pose.unproject(pixel, z: z, layout: layout)
        }
        guard let sheet else { return nil }
        return FoilMaterialPoint(sheet: sheet)
    }

    /// The front face's depth at a sheet point under the current pose (CPU mirror of the shader).
    func surfaceDepth(at p: CGPoint) -> Double {
        FoilDeform.position(FoilMaterialPoint(sheet: p), pose: stage.pose, dents: stage.dents(stage.pose)).p.z
    }

    /// Taking hold of a saved ridge opens the same physical section.
    func edit(_ config: AlarmConfig, thumb: ObjectIdentifier? = nil) {
        // Held by a thumb: the triangle it first touched (a deeper lip stays that lip) is the hinge,
        // held at the thumb's own pixel through the hold and the settle.
        if let thumb, let t = tracks[thumb], let m = t.material {
            startMaking(at: t.start, isNew: false, config: config, held: m)
            return
        }
        // The impression opens exactly where it is; the inscriptions arrange themselves around the hand.
        startMaking(at: stage.screen(dentPoint(config)), isNew: false, config: config)
    }

    /// The sheet slid so the draft's minute sits under the held point; magnified once the hour opens.
    func followDraft(animated: Bool) {
        guard let draft else { return }
        let slide = draft.anchor.y - layout.y(minute: Double(draft.minuteOfDay))
        let scale = minutesOpen ? 12 / layout.pointsPerMinute : 1
        // The contact (the draft's own dent, at its depth) stays under the finger's pixel through
        // the hour sweep, every 12-pt minute detent and the zoom.
        let contact = CGPoint(x: draft.anchor.x, y: layout.y(minute: Double(draft.minuteOfDay)))
        // The material point itself is pinned; its depth (the draft's dent, sized by the zoom) is
        // evaluated afresh every frame.
        if draft.minuteOfDay != draftStartMinute { heldMaterial = nil }
        stage.pin = FoilPin(material: heldMaterial ?? FoilMaterialPoint(sheet: contact), pixel: CGPoint(x: draft.anchor.x, y: draft.anchor.y))
        if animated {
            stage.settle(response: 0.42) { $0.slide = slide; $0.scale = scale; $0.turn = 0; $0.pitch = 0.0; $0.pan = .zero; $0.fan = 1; $0.roll = 0; $0.open = 0 }
        } else {
            stage.set { $0.slide = slide; $0.scale = scale; $0.turn = 0; $0.pan = .zero; $0.fan = 1; $0.roll = 0; $0.open = 0 }
        }
    }

    private func moveTime(_ track: inout Track, previous: (CGPoint, TimeInterval)) {
        guard var draft else { return }
        let dx = track.location.x - track.start.x
        let dy = track.location.y - track.start.y
        if !minutesOpen {
            if dy > 44, abs(dy) > abs(dx) * 0.8 {
                // Pull down: the selected hour opens into sixty minute ridges.
                minutesOpen = true
                track.openedAtY = track.location.y
                track.baseMinute = draft.minuteOfDay
                FoilHaptics.knock()
                self.draft = draft
                followDraft(animated: true)
                return
            }
            // Sweep horizontally through hours: 40 points per hour at a deliberate pace, fewer when
            // the sweep is fast (FoilTuning.hourPoints), so a whole day fits one thumb movement.
            let step = Double(track.location.x - previous.0.x)
            let dt = track.time - previous.1
            let speed = dt > 0.001 ? abs(step) / dt : 0
            track.hourTravel += step / FoilTuning.hourPoints(speed: speed)
            let hours = Int(track.hourTravel.rounded())
            _ = dx
            if hours != track.appliedHours {
                draft.slide(by: (hours - track.appliedHours) * 60)
                track.appliedHours = hours
                FoilHaptics.detent()
                self.draft = draft
                followDraft(animated: true)
            }
        } else {
            // One minute per 12 points, the sheet moving with the finger.
            let base = track.openedAtY ?? track.start.y
            let minutes = Int((-(track.location.y - base) / 12).rounded())
            let hourStart = track.baseMinute / 60 * 60
            let target = min(max(track.baseMinute + minutes, hourStart), hourStart + 59)
            if target != draft.minuteOfDay {
                draft.minuteOfDay = target
                FoilHaptics.detent()
                self.draft = draft
                followDraft(animated: false)
            }
        }
    }

    /// A tap on the working surface beside the held point: the minute mark it lands on. Open, the
    /// marks are 12 pt apart with later minutes above (FoilMakeOverlay.graduations), so tapping the
    /// visible `:59` just above 08:58 adds one and `:57` just below takes one away; the nearest marks
    /// count. Closed, a tap above or below is a one-minute step the same way round.
    enum NapRelease: Equatable { case keep, seal, lift, retract }

    /// What lifting a finger from the Nap lip does. Only a stationary press that began on an
    /// already latched lip and crossed no detent seals; a cancelled touch never seals or lifts.
    static func napRelease(wasArmed: Bool, armedNow: Bool, crossed: Bool, stationary: Bool, cancelled: Bool) -> NapRelease {
        if !armedNow { return wasArmed || crossed ? .retract : (stationary && !cancelled ? .lift : .retract) }
        if cancelled || crossed { return .keep }
        if stationary { return wasArmed ? .seal : .keep }
        return .keep
    }

    static func tappedMark(tap: CGPoint, anchor a: CGPoint, minutesOpen: Bool) -> Int? {
        let dy = a.y - tap.y
        if minutesOpen {
            guard abs(tap.x - a.x) < 150 else { return nil }
            let k = Int((dy / 12).rounded())
            return k != 0 && abs(k) <= 4 ? k : nil
        }
        guard abs(tap.x - a.x) < 120, abs(dy) < 160, abs(dy) > 30 else { return nil }
        return dy > 0 ? 1 : -1
    }

    func nudge(_ delta: Int) {
        guard var draft else { return }
        draft.slide(by: delta)
        self.draft = draft
        FoilHaptics.detent()
        followDraft(animated: true)
    }

    func updateDraft(_ change: (inout FoilDraft) -> Void) {
        guard var draft else { return }
        change(&draft)
        self.draft = draft
        stage.redraw()
    }

    /// Press the original dent ("Set 06:43"): seal it, keeping that final touch.
    func commit(print: TouchPrint?) {
        guard let draft else { return }
        // A Photo layer without a usable reference, or a Scan layer without a code, can't ask its
        // question tomorrow: setup opens that layer's own opening to resolve it first.
        if let missing = FoilSheet.unresolvedLayer(draft.config) {
            needsReference = missing
            openChain()
            FoilHaptics.slip()
            return
        }
        var config = draft.resolved(now: now)
        if let print { config.touchPrint = print }
        // A new draft keeps its Off shim if one was slid in; only a spent date being re-chosen re-arms it.
        if datePrompt { config.enabled = true }
        datePrompt = false
        store.upsert(config)
        // Only now do replaced reference photos go (unless something still uses them).
        // Nor while an open morning still holds them (its chain is kept as it rang).
        let inUse = store.state.photosInUse
        for p in retiredPhotos.subtracting(inUse) { PhotoStore.delete(p) }
        retiredPhotos = []
        newPhotos = []
        original = nil
        FoilHaptics.commit()
        let id = config.id
        armAndSync { [weak self] in
            guard let self, let c = self.store.configs.first(where: { $0.id == id }) else { return }
            let armed = self.store.state.scheduledMain[id] == c.mainSignature
            let line = Self.sealLine(c, mainArmed: armed, session: self.store.session(for: id), now: Date())
            self.sealCoverage = line
            AccessibilityNotification.Announcement(line).post()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(5))
                if self?.sealCoverage == line { self?.sealCoverage = nil }
            }
        }
        close(after: 0.45)
    }

    /// Pull the open edges apart at Discard.
    func discard() {
        // Put back the alarm as it was (including an Off toggled in this edit) and drop photos
        // captured for the abandoned draft; the replaced ones were never deleted.
        if let original {
            store.upsert(original)
            Task { await AlarmScheduler.sync() }
        }
        for p in newPhotos { PhotoStore.delete(p) }
        newPhotos = []
        retiredPhotos = []
        original = nil
        datePrompt = false
        FoilHaptics.slip()
        close(after: 0)
    }

    private func close(after delay: Double) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self else { return }
            self.draft = nil
            self.minutesOpen = false
            self.leavesOpen = false
            self.holdingAnchor = false
            self.settleFace()
        }
    }

    // MARK: Off, on, erase

    /// The Off shim: slipping it in disarms; withdrawing re-arms (a spent one-off opens on its date).
    func setShim(_ inserted: Bool) {
        guard var draft else { return }
        if inserted {
            draft.config.enabled = false
        } else {
            draft.config.enabled = true
            if !draft.config.repeats, (draft.config.oneShotDate ?? .distantPast) <= now {
                datePrompt = true
                draft.dayOffset = 0
            }
        }
        self.draft = draft
        FoilHaptics.knock()
        // The shim acts at once on the saved alarm, but only on whether it rings: the rest of
        // the draft waits for Set (or is thrown away by Discard).
        if !draft.isNew, !datePrompt, var stored = store.config(id: draft.config.id) {
            stored.enabled = draft.config.enabled
            store.upsert(stored)
            Task { await AlarmScheduler.sync() }
        }
        stage.redraw()
    }

    /// Where the erased ridge was (its void), in screen points with the sheet at rest: exactly its
    /// impression's place, so the patch's rules register with the sheet's when it is pressed back.
    var looseAt: CGPoint?
    /// The face's engraving block as it stood when the patch was cut, relative to the impression.
    var looseText: CGRect?
    /// The make face's engraving block, measured where it stands (overlay points).
    @ObservationIgnored var faceTextFrame: CGRect?
    /// The make face's three engraved strings for the open draft, from the one place the face itself
    /// reads them (so what is cut is what was shown).
    var faceStrings: FoilFaceStrings? { draft.map { FoilFaceStrings.of($0, now: now) } }

    /// The make face's engraved lines' ink where they stand (overlay points), for `strings`: the date
    /// and time, the label, then each wrapped line of the recurrence as laid out at its measured
    /// width. Each extent is laid out from its string at the measured place, so a string and its
    /// extent can never come from different moments (a same-width edit that left no new frame).
    func faceLineFrames(_ strings: FoilFaceStrings) -> [CGRect]? {
        guard let date = faceDateFrame, let rec = faceRecurrenceFrame else { return nil }
        let dw = ceil((strings.dateLine as NSString).size(withAttributes: [.font: FoilPatchGeometry.dateFont]).width)
        var out = [CGRect(x: date.minX, y: date.minY, width: dw, height: date.height)]
        let label = strings.label
        if let lf = faceLabelFrame, !label.isEmpty {
            let w = ceil((label as NSString).size(withAttributes: [.font: FoilPatchGeometry.labelFont]).width)
            let h = ceil(FoilPatchGeometry.labelFont.lineHeight)
            out.append(CGRect(x: lf.minX, y: lf.midY - h / 2, width: min(w, lf.width), height: h))
        }
        out += FoilPatchGeometry.wrappedLines(strings.recurrence, font: FoilPatchGeometry.recurrenceFont, in: rec)
        return out
    }
    /// The face's date line, label field and recurrence block where they stand (overlay points).
    @ObservationIgnored var faceDateFrame: CGRect?
    @ObservationIgnored var faceLabelFrame: CGRect?
    @ObservationIgnored var faceRecurrenceFrame: CGRect?
    /// The loose piece's cut, frozen at detachment.
    var loosePatch: FoilPatchGeometry?
    /// The alarm already restored by an accepted Undo while its patch is still seating.
    private(set) var seatingID: UUID?
    /// Capture scenes only: the height of the keyboard stood in for on a simulator that raises none.
    var standInKeyboard: CGFloat = 0

    /// Peel the labelled impression through the perforation.
    func erase(at point: CGPoint? = nil) {
        guard let draft, !draft.isNew else { discard(); return }
        // Erasing removes the alarm as it was saved; draft edits and photos taken for them go too.
        let config = original ?? store.config(id: draft.config.id) ?? draft.config
        for p in newPhotos { PhotoStore.delete(p) }
        newPhotos = []
        retiredPhotos = []
        original = nil
        // The face's lettering goes with the patch, at the place it stood relative to the impression.
        let held = point ?? CGPoint(x: draft.anchor.x, y: draft.anchor.y)
        looseText = faceTextFrame.map { $0.offsetBy(dx: -held.x, dy: -held.y) }
        // Frozen at detachment: the silhouette and the lettering exactly as the face showed them (the
        // draft's own label and lines, measured where they stood), not recomputed from the saved alarm
        // or the clock while it lies loose or seats.
        // The strings and their extents are taken together, here, from the draft as displayed.
        let strings = FoilFaceStrings.of(draft, now: now)
        let patch = FoilPatchGeometry.of(draft.config, layout: layout, now: now, text: looseText,
                                          lines: faceLineFrames(strings).map { $0.map { $0.offsetBy(dx: -held.x, dy: -held.y) } },
                                          strings: strings)
        // The sheet lays flat as the draft closes: the vacancy is the impression's resting place.
        looseAt = dentPoint(config)
        // A piece still seating from an accepted Undo goes home first; any other loose piece lapses.
        if undoAccepted { pressBack() } else { finalizeLoose() }
        loosePatch = patch
        // A morning this alarm is in stays open (with the chain it rang with) until finished or stopped.
        store.mutate { state in state.removeAlarm(config.id, now: Date()) }
        loose = config
        FoilHaptics.slip()
        Task { await AlarmScheduler.sync() }
        undoAccepted = false
        looseTimer?.cancel()
        let lifetime = looseLifetime
        looseTimer = Task { [weak self] in
            try? await Task.sleep(for: lifetime)
            guard !Task.isCancelled else { return }
            self?.finalizeLoose()
        }
        close(after: 0)
    }

    /// How long the loose piece lies there before the erase is final.
    @ObservationIgnored var looseLifetime: Duration = .seconds(9)
    /// Undo was pressed: the piece is seating and can no longer lapse.
    private(set) var undoAccepted = false

    /// Undo is pressed: accept it now, before the patch has travelled home, so the loose piece's
    /// lapse cannot overtake the seating. False when there is nothing loose (or it is already seating).
    @discardableResult
    func acceptUndo() -> Bool {
        guard let config = loose, !undoAccepted else { return false }
        looseTimer?.cancel()
        looseTimer = nil
        undoAccepted = true
        // Saved on the press: if Rise is killed while the patch seats, the alarm is already back
        // (and armed); the seating only finishes what is drawn.
        seatingID = config.id
        store.upsert(config)
        Task { await AlarmScheduler.sync() }
        return true
    }

    /// Press the loose impression back: Undo.
    func pressBack() {
        guard let config = loose else { return }
        looseTimer?.cancel()
        let saved = seatingID == config.id
        undoAccepted = false
        seatingID = nil
        loose = nil
        loosePatch = nil
        FoilHaptics.commit()
        if !saved {
            store.upsert(config)
            Task { await AlarmScheduler.sync() }
        }
        stage.redraw()
    }

    private func finalizeLoose() {
        guard let config = loose, !undoAccepted else { return }
        loose = nil
        loosePatch = nil
        var photos = Set(config.missions.compactMap(\.photoID))
        if let p = config.photoID { photos.insert(p) }
        for p in photos.subtracting(store.state.photosInUse) { PhotoStore.delete(p) }
    }

    // MARK: Nap and test

    var napMinutes: Int { FoilDefaults.napMinutes(forDistance: napDistance ?? 0) }

    func commitNap(print: TouchPrint?) {
        var config = FoilDefaults.nap(minutes: napMinutes, now: Date())
        if let print, !print.samples.isEmpty { config.touchPrint = print }
        store.upsert(config)
        napArmed = false
        napDistance = nil
        FoilHaptics.commit()
        armAndSync()
        stage.redraw()
    }

    func cancelNap() {
        napArmed = false
        napDistance = nil
    }

    /// The alarm a test proves: the occurrence the sheet visibly shows (scrubbed, touched or
    /// next), else the defaults.
    var testSource: AlarmConfig {
        // The visibly selected occurrence: the scrubbed one, else a touched ridge, else the next.
        if scrubDay != nil, let f = featured { return f.config }
        if let id = touchedID, let c = store.config(id: id) { return c }
        if let f = featured { return f.config }
        var c = AlarmConfig()
        FoilDefaults.apply(to: &c)
        c.label = "Default chain"
        return c
    }

    /// The test in flight, under its own identity.
    private(set) var testID: UUID?

    func startTest() {
        // A new request supersedes any earlier one, which is withdrawn under its own identity.
        if let old = testID { AlarmScheduler.cancelTestAlarm(id: old); FoilTestChain.discard(id: old) }
        let id = UUID()
        testID = id
        // Snapshot the whole visible occurrence with its photo (an independent copy) and code.
        FoilTestChain.saveSnapshot(testSource, id: id)
        let ends = Date().addingTimeInterval(10)
        testEnds = ends
        testSimulated = false
        testFailure = nil
        FoilHaptics.commit()
        testTask?.cancel()
        // Cancel is bound to this request: if it lands while permission or scheduling is
        // still pending, nothing gets armed afterwards.
        testTask = Task { [weak self] in
            guard let self else { return }
            let allowed = await self.requestAccess()
            guard !Task.isCancelled, self.testID == id else { return }
            do {
                guard allowed else { throw FoilTestError.notAllowed }
                try await AlarmScheduler.scheduleTestAlarm(id: id, in: max(ends.timeIntervalSinceNow, 1))
                if Task.isCancelled || self.testID != id { AlarmScheduler.cancelTestAlarm(id: id); return }
            } catch {
                guard !Task.isCancelled, self.testID == id else { return }
                if Self.canSimulate {
                    // No real alarm can exist here: prove the chain locally, and say so.
                    self.testSimulated = true
                } else {
                    self.testEnds = nil
                    self.testID = nil
                    FoilTestChain.discard(id: id)
                    self.testFailure = allowed ? "The phone refused the test alarm" : "Meet Me Here isn’t allowed to ring · Settings"
                    FoilHaptics.slip()
                    return
                }
            }
            // The countdown on the lip is the truth: end exactly when it reads 0.
            try? await Task.sleep(for: .seconds(max(ends.timeIntervalSinceNow, 0)))
            guard !Task.isCancelled, self.testID == id else { return }
            self.testEnds = nil
            if self.testSimulated { AlarmScheduler.beginTest(id: id) }
        }
    }

    func cancelTest() {
        guard let id = testID else { return }
        testEnds = nil
        testID = nil
        testTask?.cancel()
        testTask = nil
        AlarmScheduler.cancelTestAlarm(id: id)
        FoilTestChain.discard(id: id)
        FoilHaptics.slip()
    }

    // MARK: History

    /// Moves the hinge to the middle without moving the picture: the pan absorbs the difference
    /// (x' = a + pan + cos θ · (x − a)), and then springs back to zero.
    private func recentre() {
        let a = stage.pose.anchor, c = CGPoint(x: size.width / 2, y: size.height / 2)
        let k = 1 - cos(stage.pose.turn)
        stage.set { $0.anchor = c; $0.pan.width += (a.x - c.x) * k }
    }

    func turnOver() {
        stage.set { $0.anchor = CGPoint(x: size.width / 2, y: size.height / 2) }
        mode = .history
        stage.settle(response: 0.6) { $0.turn = .pi }
    }

    func turnBack() {
        stage.set { $0.anchor = CGPoint(x: size.width / 2, y: size.height / 2) }
        mode = .face
        stage.settle(response: 0.6) { $0.turn = 0 }
    }

    /// The layer whose reference is missing when Set was pressed (the chain opens on it).
    var needsReference: Int?

    /// The first Photo layer whose reference is absent or doesn't decode (picture and feature
    /// print). Scan needs nothing: by default any readable code wakes you.
    static func unresolvedLayer(_ c: AlarmConfig, exists: (String) -> Bool = PhotoStore.readable) -> Int? {
        c.missions.firstIndex { step in
            guard step.kind == .photo else { return false }
            return (step.photoID ?? c.photoID).map { !exists($0) } ?? true
        }
    }

    func openChain() {
        guard draft != nil else { return }
        mode = .chain
        FoilHaptics.knock()
        stage.settle(response: 0.6) { $0.scale = 64 / max(self.layout.pointsPerMinute, 0.1) / 6; $0.pitch = 0.05 }
    }

    func closeChain() {
        mode = .making
        followDraft(animated: true)
    }
}

/// The make face's three engraved strings for a draft: the date and time of its resolved next
/// morning, its label, and its complete recurrence (of the resolved one-off date).
struct FoilFaceStrings: Equatable {
    var dateLine: String
    var label: String
    var recurrence: String

    static func of(_ draft: FoilDraft, now: Date) -> FoilFaceStrings {
        let resolved = draft.resolved(now: now)
        let next = draft.next(now: now) ?? now
        let dateText = next.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return FoilFaceStrings(dateLine: "\(dateText) · \(FoilText.time(draft.config.hour, draft.config.minute))",
                               label: draft.config.label, recurrence: FoilText.schedule(resolved, now: now))
    }
}

/// The page's fan: per fanned alarm, its stationary root and its own tip on the glass, and its splay.
struct FoilFan {
    var day: Int
    var roots: [UUID: CGPoint] = [:]
    var tips: [UUID: CGPoint] = [:]
    var offsets: [FoilOccurrence: Double] = [:]
    /// Folds opened along the root's column (a reach too short for the row): sheet y offsets.
    var lifts: [FoilOccurrence: Double] = [:]
}

/// Everything the fan depends on.
struct FoilFanKey: Equatable {
    var finger: CGPoint
    var day: Int
    var page: Int
    var mode: FoilSheet.Mode
    var pose: FoilPose
    var configs: [AlarmConfig]
    var size: CGSize
    var today: Date
    var week: Int
}

/// One alarm on one date.
struct FoilOccurrence: Hashable {
    var id: UUID
    var day: Int
}

/// A run of one date's occurrences (by ordinal) pressed in one pass.
struct FoilPageSlice: Equatable {
    var day: Int
    var range: Range<Int>
}

/// The rows above the face-on clock. Each line has its own measured row (its text's height plus a
/// gap); the clock's cell is placed so the digits' ink begins below the last row, never under it.
struct FoilHeaderLayout: Equatable {
    var safeTop: CGFloat
    var access: Bool
    var signing: Bool

    /// Row pitch and the text heights (cap to descender) of the three lines.
    static let pitch: CGFloat = 22
    static let dateHeight: CGFloat = 16
    static let accessHeight: CGFloat = 16
    static let signingHeight: CGFloat = 14
    /// Blank space at the top of a numeral cell before the digits' ink starts.
    static let inkInset: CGFloat = 24
    static let gap: CGFloat = 6

    var dateY: CGFloat { safeTop + 6 }
    var accessY: CGFloat? { access ? dateY + Self.pitch : nil }
    var signingY: CGFloat? { signing ? (accessY ?? dateY) + Self.pitch : nil }

    /// The lowest engraved line's bottom edge.
    var linesBottom: CGFloat {
        if let y = signingY { return y + Self.signingHeight / 2 }
        if let y = accessY { return y + Self.accessHeight / 2 }
        return dateY + Self.dateHeight / 2
    }

    /// The top of the clock's cell: never higher than it always sat (safeTop + 14).
    var clockTop: CGFloat { max(safeTop + 14, linesBottom + Self.gap - Self.inkInset) }
    /// Where the digits' ink begins.
    var inkTop: CGFloat { clockTop + Self.inkInset }
}
