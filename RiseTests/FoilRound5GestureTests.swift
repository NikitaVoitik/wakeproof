import XCTest
@testable import Rise

/// Review round 4, items 4 and 13, driven through the production touch state machine
/// (`FoilSheet.handle`), not by setting poses.
@MainActor
final class FoilRound5GestureTests: XCTestCase {
    private let layout = FoilLayout(size: CGSize(width: 402, height: 874))
    private final class Finger {}

    private func touch(_ f: Finger, _ phase: FoilTouch.Phase, _ p: CGPoint, _ t: TimeInterval) -> FoilTouch {
        FoilTouch(id: ObjectIdentifier(f), phase: phase, location: p, radius: 20, timestamp: t, coalesced: [])
    }

    private func sheet(withAlarm: Bool = true) -> (FoilSheet, AlarmConfig?) {
        let defaults = UserDefaults(suiteName: "FoilRound5GestureTests-\(UUID().uuidString)")!
        let store = AlarmStore(defaults: defaults)
        var saved: AlarmConfig?
        if withAlarm {
            var c = AlarmConfig()
            c.hour = 6; c.minute = 43; c.label = "First train"
            c.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
            store.upsert(c)
            saved = store.configs.first
        }
        let s = FoilSheet(store: store)
        s.stage.resize(layout.size)
        s.pressIdents()
        return (s, saved)
    }

    private var thumbAt: CGPoint { CGPoint(x: 170, y: 300) }
    private var edgeAt: CGPoint { CGPoint(x: layout.size.width - 18, y: 470) }

    // MARK: #4 every first finger lets the second claim the roll

    func testAPendingPickThumbLetsTheSecondFingerClaimTheRoll() async throws {
        let (s, _) = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))           // its GPU pick is still in flight
        s.handle(touch(roller, .began, edgeAt, 0.05))
        XCTAssertTrue(s.plantedRoll, "the roll is claimed before the pick lands")
        XCTAssertEqual(s.stage.pin?.pixel, thumbAt)
        try await Task.sleep(for: .milliseconds(700))         // the pick lands, the hold time passes
        XCTAssertNotEqual(s.mode, .making)
        XCTAssertNil(s.draft)
        XCTAssertEqual(s.stage.pin?.pixel, thumbAt, "the late pick does not take the thumb back")
    }

    func testASavedRidgeThumbBeforeItsHoldLetsTheSecondFingerClaimTheRoll() async throws {
        let (s, c) = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        s.resolvePick(try XCTUnwrap(s.pickIdent(of: c!.id)), track: ObjectIdentifier(thumb))
        s.handle(touch(roller, .began, edgeAt, 0.2))
        XCTAssertTrue(s.plantedRoll)
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertNotEqual(s.mode, .making, "the ridge's hold must not open the edit under the roll")
        XCTAssertNil(s.draft)
    }

    func testASavedRidgeThumbAfterItsHoldStillLetsTheSecondFingerClaimTheRoll() async throws {
        let (s, c) = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        s.resolvePick(try XCTUnwrap(s.pickIdent(of: c!.id)), track: ObjectIdentifier(thumb))
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(s.mode, .making, "the 520 ms hold opened the ridge for editing")
        XCTAssertTrue(s.datedEdgeYieldsToRoll, "the untouched edit yields the dated edge")
        s.handle(touch(roller, .began, edgeAt, 0.8))
        XCTAssertTrue(s.plantedRoll)
        XCTAssertNil(s.draft, "the untouched edit closes unsaved")
        XCTAssertEqual(s.store.configs.first, c, "the saved alarm is unchanged")
        XCTAssertNotNil(s.stage.pin)
    }

    func testABareThumbAfterItsHoldStillLetsTheSecondFingerClaimTheRoll() async throws {
        let (s, _) = sheet(withAlarm: false)
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(s.mode, .making)
        s.handle(touch(roller, .began, edgeAt, 0.7))
        XCTAssertTrue(s.plantedRoll)
        XCTAssertNil(s.draft)
    }

    func testThePlantedPointStaysOnItsPixelThroughSettlingUntilTheThumbLifts() async throws {
        let (s, _) = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        s.handle(touch(roller, .began, edgeAt, 0.05))
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 60, y: edgeAt.y), 0.2))
        XCTAssertGreaterThan(s.rollProgress, 0)
        // The roller lifts early: the sheet settles face-on, the thumb's point still on its pixel.
        s.handle(touch(roller, .ended, CGPoint(x: edgeAt.x - 60, y: edgeAt.y), 0.3))
        XCTAssertEqual(s.mode, .face)
        XCTAssertEqual(s.stage.pin?.pixel, thumbAt)
        XCTAssertTrue(s.plantedRoll)
        // Only the thumb lifting lets it go.
        s.handle(touch(thumb, .ended, thumbAt, 0.6))
        XCTAssertNil(s.stage.pin)
        XCTAssertFalse(s.plantedRoll)
    }

    // MARK: #13 a Nap seals only on a fresh press

    func testTheNapReleaseTable() {
        typealias R = FoilSheet.NapRelease
        // A fresh stationary press on the latched lip seals.
        XCTAssertEqual(FoilSheet.napRelease(wasArmed: true, armedNow: true, crossed: false, stationary: true, cancelled: false), R.seal)
        // Crossing any detent during the grab, even coming back, keeps the value instead.
        XCTAssertEqual(FoilSheet.napRelease(wasArmed: true, armedNow: true, crossed: true, stationary: true, cancelled: false), R.keep)
        // A cancelled touch never seals.
        XCTAssertEqual(FoilSheet.napRelease(wasArmed: true, armedNow: true, crossed: false, stationary: true, cancelled: true), R.keep)
        // The folded corner lifts to +10 on a tap; a cancelled tap does nothing.
        XCTAssertEqual(FoilSheet.napRelease(wasArmed: false, armedNow: false, crossed: false, stationary: true, cancelled: false), R.lift)
        XCTAssertEqual(FoilSheet.napRelease(wasArmed: false, armedNow: false, crossed: false, stationary: true, cancelled: true), R.retract)
        // Pushed back past its seat: retracted.
        XCTAssertEqual(FoilSheet.napRelease(wasArmed: true, armedNow: false, crossed: true, stationary: false, cancelled: false), R.retract)
    }

    func testAQuickThreePointPushFromPlus11BackToPlus10KeepsPlus10WithoutSealing() {
        let (s, _) = sheet(withAlarm: false)
        let corner = CGPoint(x: layout.size.width - 30, y: s.nearEdge.minY - 10)
        let f = Finger(), g = Finger()
        // Latch +11 with one grab.
        s.handle(touch(f, .began, corner, 0))
        s.handle(touch(f, .moved, CGPoint(x: corner.x, y: corner.y - 4), 0.3))
        s.handle(touch(f, .ended, CGPoint(x: corner.x, y: corner.y - 4), 0.6))
        XCTAssertEqual(s.napMinutes, 11)
        let before = s.store.configs.count
        // A quick three-point push back down: +10, zero pull distance, but a detent was crossed.
        let lip = CGPoint(x: corner.x, y: corner.y - 4)
        s.handle(touch(g, .began, lip, 1.0))
        s.handle(touch(g, .moved, CGPoint(x: lip.x, y: lip.y + 3), 1.05))
        s.handle(touch(g, .ended, CGPoint(x: lip.x, y: lip.y + 3), 1.1))
        XCTAssertEqual(s.store.configs.count, before, "nothing sealed")
        XCTAssertTrue(s.napArmed)
        XCTAssertEqual(s.napMinutes, 10, "the displayed value is kept")
    }

    func testCrossingAMinuteAndBackInOneGrabDoesNotSeal() {
        let (s, _) = sheet(withAlarm: false)
        let corner = CGPoint(x: layout.size.width - 30, y: s.nearEdge.minY - 10)
        let f = Finger(), g = Finger()
        s.handle(touch(f, .began, corner, 0))
        s.handle(touch(f, .moved, CGPoint(x: corner.x, y: corner.y - 4), 0.3))
        s.handle(touch(f, .ended, CGPoint(x: corner.x, y: corner.y - 4), 0.6))
        let before = s.store.configs.count
        let lip = CGPoint(x: corner.x, y: corner.y - 4)
        s.handle(touch(g, .began, lip, 1.0))
        s.handle(touch(g, .moved, CGPoint(x: lip.x, y: lip.y - 4), 1.05))   // +12
        s.handle(touch(g, .moved, lip, 1.1))                                 // back to +11
        s.handle(touch(g, .ended, lip, 1.15))
        XCTAssertEqual(s.store.configs.count, before)
        XCTAssertEqual(s.napMinutes, 11)
        // A later stationary press seals it.
        let h = Finger()
        s.handle(touch(h, .began, lip, 2.0))
        s.handle(touch(h, .ended, lip, 2.1))
        XCTAssertEqual(s.store.configs.count, before + 1)
    }

    func testACancelledPressNeverSealsANap() {
        let (s, _) = sheet(withAlarm: false)
        let corner = CGPoint(x: layout.size.width - 30, y: s.nearEdge.minY - 10)
        let f = Finger(), g = Finger()
        s.handle(touch(f, .began, corner, 0))
        s.handle(touch(f, .moved, CGPoint(x: corner.x, y: corner.y - 4), 0.3))
        s.handle(touch(f, .ended, CGPoint(x: corner.x, y: corner.y - 4), 0.6))
        let before = s.store.configs.count
        let lip = CGPoint(x: corner.x, y: corner.y - 4)
        s.handle(touch(g, .began, lip, 1.0))
        s.handle(touch(g, .cancelled, lip, 1.1))
        XCTAssertEqual(s.store.configs.count, before)
        XCTAssertTrue(s.napArmed)
    }

    // MARK: #7 the picked date, all the way to its inscription

    func testADenseWeekKeepsWholeDaysTogetherAndSplitsOnlyAnOverfullDay() {
        // Everything fits: one pass of the whole week.
        let one = FoilSheet.pages(occurrencesPerDay: Array(repeating: 10, count: 7), budget: 120)
        XCTAssertEqual(one.count, 1)
        // Sixty a day: two whole days a pass, no day split.
        let dense = FoilSheet.pages(occurrencesPerDay: Array(repeating: 60, count: 7), budget: 120)
        XCTAssertEqual(dense.map(FoilSheet.days), [[0, 1], [2, 3], [4, 5], [6]])
        // 300 on one date: split across three passes, every ordinal pressed exactly once (the 257th included).
        let over = FoilSheet.pages(occurrencesPerDay: [300, 5, 0, 0, 0, 0, 0], budget: 120)
        let monday = over.flatMap { $0 }.filter { $0.day == 0 }.flatMap { Array($0.range) }
        XCTAssertEqual(monday, Array(0..<300))
        XCTAssertTrue(over.contains { $0.contains { $0.day == 0 && $0.range.contains(256) } })
        XCTAssertTrue(over.allSatisfy { $0.map(\.range.count).reduce(0, +) <= 120 })
    }

    func testPickingOneDateSpreadsThatDatesFoldsOnly() {
        let defaults = UserDefaults(suiteName: "FoilRound5GestureTests-\(UUID().uuidString)")!
        let store = AlarmStore(defaults: defaults)
        for (i, label) in ["A", "B", "C"].enumerated() {
            var c = AlarmConfig()
            c.hour = 6; c.minute = 43; c.label = label
            c.weekdays = Set(Weekday.allCases)
            c.touchPrint = TouchPrint(samples: [.init(x: 0.4 + Double(i) * 0.02, y: 0.4, radius: 20, t: 0)])
            store.upsert(c)
        }
        let s = FoilSheet(store: store)
        s.stage.resize(layout.size)
        s.pressIdents()
        let a = store.configs[0]
        s.touchedID = a.id
        s.touchedDay = 2
        s.splayFinger = s.stage.screen(s.occurrencePoint(a, day: 2))
        let spread = s.splayOffsets()
        XCTAssertFalse(spread.isEmpty)
        XCTAssertTrue(spread.keys.allSatisfy { $0.day == 2 }, "only the picked date's tips fan")
        XCTAssertGreaterThan(spread.values.map(abs).max() ?? 0, 5)
        // The inscription leads to the touched date's own tip (its splay included).
        let tip = s.touchedTip(a)
        XCTAssertEqual(tip, s.occurrenceScreen(a, day: 2))
        s.touchedDay = 3
        s.splayFinger = nil
        XCTAssertNotEqual(s.touchedTip(a), tip, "another date's tip is another place")
    }
}
