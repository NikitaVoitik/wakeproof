import XCTest
import SwiftUI
@testable import Rise

/// Review round 7, items 8 and 11: each fanned Tuesday name has one destination, its own tip, and
/// the page's tips are measured once for drawing, names and picking (a dense page included); the
/// peeled piece carries exactly the strings the face showed, with extents laid out from them.
@MainActor
final class FoilRound8FanPeelTests: XCTestCase {
    private let layout = FoilLayout(size: CGSize(width: 402, height: 874))

    private func freshStore() -> AlarmStore {
        AlarmStore(defaults: UserDefaults(suiteName: "FoilRound8FanPeelTests-\(UUID().uuidString)")!)
    }

    private func alarm(_ label: String, _ h: Int, _ m: Int, _ days: Set<Weekday>, x: Double = 0.46) -> AlarmConfig {
        var c = AlarmConfig()
        c.hour = h; c.minute = m
        c.label = label
        c.weekdays = days
        c.touchPrint = TouchPrint(samples: [.init(x: x, y: 0.42, radius: 21, t: 0), .init(x: x - 0.03, y: 0.424, radius: 17, t: 0.42)])
        return c
    }

    private func sheet(_ store: AlarmStore) -> FoilSheet {
        let s = FoilSheet(store: store)
        s.stage.resize(layout.size)
        return s
    }

    private func dayOf(_ sheet: FoilSheet, _ wd: Weekday) -> Int {
        (0..<7).first { Weekday(rawValue: Calendar.current.component(.weekday, from: sheet.startOfDay($0))) == wd }!
    }

    // MARK: #8 one destination per fanned name

    func testOnceFannedEachTuesdayNameLeadsToItsOwnTipNotTheSharedLip() {
        let store = freshStore()
        store.upsert(alarm("First train", 6, 43, [.monday, .tuesday, .wednesday, .thursday, .friday], x: 0.40))
        store.upsert(alarm("Bins out", 6, 43, [.tuesday], x: 0.52))
        let s = sheet(store)
        let tue = dayOf(s, .tuesday)
        let train = store.configs[0], bins = store.configs[1]
        s.mode = .edge
        s.stage.set { $0.roll = 1; $0.open = 1 }
        s.touchedID = train.id
        s.touchedDay = tue
        // Collapsed, the two names share the Tuesday lip (accepted).
        XCTAssertEqual(s.nameLeaderEnd(train, fan: nil), s.nameLeaderEnd(bins, fan: nil))
        // A finger approaches the shared root: the Tuesday folds fan.
        s.splayFinger = s.deformedTip(train, day: tue)
        let fan = try! XCTUnwrap(s.fan())
        XCTAssertEqual(fan.day, tue)
        let a = try! XCTUnwrap(s.fannedTip(train, in: fan)), b = try! XCTUnwrap(s.fannedTip(bins, in: fan))
        // One stationary root…
        XCTAssertEqual(a.root.x, b.root.x, accuracy: 0.5)
        XCTAssertEqual(a.root.y, b.root.y, accuracy: 0.5)
        // …two tips, and each name's only leader ends at its own.
        XCTAssertGreaterThan(hypot(a.tip.x - b.tip.x, a.tip.y - b.tip.y), 20)
        XCTAssertEqual(s.nameLeaderEnd(train, fan: fan), a.tip)
        XCTAssertEqual(s.nameLeaderEnd(bins, fan: fan), b.tip)
        // The readout and picking read the same tip the name leads to.
        XCTAssertEqual(s.occurrenceScreen(train, day: tue), a.tip)
        // Picking hits the dents drawn with that same splay.
        let drawnSplays = Set(s.stage.dents(s.stage.pose).map(\.splay).filter { $0 != 0 })
        XCTAssertTrue(drawnSplays.contains(Float(fan.offsets[FoilOccurrence(id: bins.id, day: tue)]!)))
        // Monday stays still.
        XCTAssertNil(fan.offsets[FoilOccurrence(id: train.id, day: dayOf(s, .monday))])
    }

    func testThePagesTipsAreMeasuredOncePerState() {
        let store = freshStore()
        store.upsert(alarm("First train", 6, 43, [.monday, .tuesday, .wednesday, .thursday, .friday], x: 0.40))
        store.upsert(alarm("Bins out", 6, 43, [.tuesday], x: 0.52))
        let s = sheet(store)
        let tue = dayOf(s, .tuesday)
        let train = store.configs[0]
        s.touchedID = train.id
        s.touchedDay = tue
        s.splayFinger = s.deformedTip(train, day: tue)
        let base = s.stage.dents
        var builds = 0
        s.stage.dents = { builds += 1; return base($0) }
        // Drawing, every name, its leader and the readout all ask, repeatedly, in one state.
        for _ in 0..<5 {
            _ = s.splayOffsets()
            for c in store.configs { _ = s.occurrenceScreen(c, day: tue); _ = s.nameLeaderEnd(c, fan: s.fan()) }
        }
        XCTAssertLessThanOrEqual(builds, 2, "one unsplayed and one splayed deformation, not one per tip per query")
    }

    func testThe257thOccurrenceFollowsAnApproachingFingerAsReadilyAsTheFirst() {
        let store = freshStore()
        // 260 alarms on Mondays at one minute: Monday splits across passes.
        for i in 0..<260 { store.upsert(alarm("N\(i)", 6, 43, [.monday], x: 0.2 + 0.6 * Double(i % 13) / 13)) }
        let s = sheet(store)
        let mon = dayOf(s, .monday)
        XCTAssertGreaterThan(s.pages.count, 2)
        for k in [0, 256] {
            let c = store.configs[k]
            s.touchedID = c.id
            s.touchedDay = mon
            let page = s.pages[s.currentPage]
            XCTAssertTrue(page.contains { $0.day == mon && $0.range.contains(k) }, "occurrence \(k + 1)'s page is in view")
            s.splayFinger = s.deformedTip(c, day: mon)
            let started = Date()
            let fan = s.fan()
            let elapsed = Date().timeIntervalSince(started)
            XCTAssertNotNil(fan?.tips[c.id], "occurrence \(k + 1) fans under the finger")
            XCTAssertNotNil(fan?.offsets[FoilOccurrence(id: c.id, day: mon)])
            XCTAssertLessThan(elapsed, 1.0, "occurrence \(k + 1) fans in \(elapsed) s")
            // Names lay out only for what this page draws.
            let drawn = s.drawnOnPage()
            XCTAssertTrue(drawn.contains(c.id))
            XCTAssertLessThan(drawn.count, 260)
        }
    }

    // MARK: #11 the peeled strings and their extents, together

    func testASameWidthTimeEditIsCutAroundTheTimeShownAndItsOwnExtent() {
        let store = freshStore()
        store.upsert(alarm("First train", 6, 43, [.monday, .tuesday, .wednesday, .thursday, .friday]))
        let s = sheet(store)
        s.edit(store.configs[0])
        // The face measured its lines at 06:43…
        s.faceTextFrame = CGRect(x: 120, y: 200, width: 260, height: 100)
        s.faceDateFrame = CGRect(x: 130, y: 206, width: 9, height: 31)
        s.faceLabelFrame = CGRect(x: 130, y: 240, width: 240, height: 25)
        s.faceRecurrenceFrame = CGRect(x: 130, y: 270, width: 240, height: 18)
        // …then 06:44, same width: no new frame arrives.
        s.updateDraft { $0.config.minute = 44 }
        let shown = try! XCTUnwrap(s.faceStrings)
        XCTAssertTrue(shown.dateLine.hasSuffix("06:44"))
        s.erase()
        let piece = try! XCTUnwrap(s.loosePatch)
        XCTAssertEqual(piece.dateLine, shown.dateLine, "the time shown, not the one last measured")
        let ink = ceil((shown.dateLine as NSString).size(withAttributes: [.font: FoilPatchGeometry.dateFont]).width)
        XCTAssertEqual(try XCTUnwrap(piece.measured?.first).width, ink, accuracy: 0.5, "the date's extent is laid out from that same string")
    }

    func testAOneOffMovedToSundayIsLetteredAndCutFromTheSameResolvedDate() {
        let store = freshStore()
        let cal = Calendar.current
        let s0 = FoilSheet(store: store)
        let fri = dayOf(s0, .friday) == 0 ? 7 : dayOf(s0, .friday)
        let sun = dayOf(s0, .sunday) == 0 ? 7 : dayOf(s0, .sunday)
        var once = alarm("Dentist", 9, 10, [])
        once.oneShotDate = cal.date(bySettingHour: 9, minute: 10, second: 0, of: s0.startOfDay(fri))
        store.upsert(once)
        let s = sheet(store)
        s.edit(store.configs[0])
        s.faceTextFrame = CGRect(x: 120, y: 200, width: 260, height: 100)
        s.faceDateFrame = CGRect(x: 130, y: 206, width: 200, height: 31)
        s.faceRecurrenceFrame = CGRect(x: 130, y: 270, width: 240, height: 18)
        // Moved to Sunday on the dated edge while the draft is open.
        s.updateDraft { $0.dayOffset = sun }
        let shown = try! XCTUnwrap(s.faceStrings)
        let resolved = s.draft!.resolved(now: s.now)
        XCTAssertEqual(shown.recurrence, FoilText.schedule(resolved, now: s.now))
        s.erase()
        let piece = try! XCTUnwrap(s.loosePatch)
        XCTAssertEqual(piece.recurrence, shown.recurrence, "lettered with Sunday, as the face showed it")
        XCTAssertNotEqual(piece.recurrence, FoilText.schedule(once, now: s.now), "not the old Friday")
        // The recurrence's cut is laid out from that same string.
        let laid = FoilPatchGeometry.wrappedLines(shown.recurrence, font: FoilPatchGeometry.recurrenceFont, in: s.faceRecurrenceFrame!)
        XCTAssertEqual(piece.measured?.last?.width, laid.last?.width)
    }

    func testTheExactPieceIsCarriedThroughSeating() {
        let store = freshStore()
        store.upsert(alarm("First train", 6, 43, [.monday, .tuesday, .wednesday, .thursday, .friday]))
        let s = sheet(store)
        s.edit(store.configs[0])
        s.updateDraft { $0.config.label = "Edited train" }
        s.erase()
        let frozen = s.loosePatch
        XCTAssertTrue(s.acceptUndo())
        // While it seats, the saved alarm (not the edit) is back in the store; the piece is unchanged.
        s.now = s.now.addingTimeInterval(3600)
        XCTAssertEqual(s.loosePatch, frozen)
        XCTAssertEqual(s.loosePatch?.label, "Edited train")
    }
}
