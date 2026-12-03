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
    /// The renderer's answer for the thumb's first-contact frame: the front face under it (round 11 #3:
    /// no pin is installed until this answer comes).
    private func answerThumb(_ s: FoilSheet, _ thumb: AnyObject, at p: CGPoint? = nil) {
        let m = s.materialPoint(at: p ?? thumbAt) ?? FoilMaterialPoint(sheet: p ?? thumbAt)
        s.resolveFirstPick(FoilPick(ident: 0, material: m), track: ObjectIdentifier(thumb))
    }
    private var edgeAt: CGPoint { CGPoint(x: layout.size.width - 18, y: 470) }

    // MARK: #4 every first finger lets the second claim the roll

    func testAPendingPickThumbLetsTheSecondFingerClaimTheRoll() async throws {
        let (s, _) = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))           // its GPU pick is still in flight
        s.handle(touch(roller, .began, edgeAt, 0.05))
        XCTAssertTrue(s.plantedRoll, "the roll is claimed before the pick lands")
        XCTAssertNil(s.stage.pin, "no estimated pin while the pick is outstanding")
        answerThumb(s, thumb)                                  // the pick lands
        XCTAssertEqual(s.stage.pin?.pixel, thumbAt)
        try await Task.sleep(for: .milliseconds(700))         // the hold time passes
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
        answerThumb(s, thumb)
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

    // MARK: Round 5 #6 the planted roll finishes after the thumb lifts

    /// Roll with a planted thumb, lift the roller (a settle begins), then lift the thumb `frames` in.
    private func rollThenLift(to dx: CGFloat, thumbAfter frames: Int) -> FoilSheet {
        let (s, _) = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        s.handle(touch(roller, .began, edgeAt, 0.05))
        // The first-contact frame's pick answers (the front face itself): the roll moves from here.
        s.resolveFirstPick(FoilPick(ident: 0, material: s.materialPoint(at: thumbAt)), track: ObjectIdentifier(thumb))
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - dx, y: edgeAt.y), 0.2))
        s.handle(touch(roller, .ended, CGPoint(x: edgeAt.x - dx, y: edgeAt.y), 0.3))
        s.stage.advance(Double(frames) / 60)
        s.handle(touch(thumb, .ended, thumbAt, 0.3 + Double(frames) / 60))
        return s
    }

    func testThumbUpAFewFramesIntoAFaceOnSettleStillReachesFaceOn() {
        let s = rollThenLift(to: 60, thumbAfter: 4)
        XCTAssertEqual(s.mode, .face)
        XCTAssertNil(s.stage.pin)
        // Mid-settle the pose is still part rolled…
        XCTAssertGreaterThan(s.stage.pose.roll + s.stage.pose.open + abs(s.stage.pose.turn), 0.01)
        // …but every target is still face-on: the thumb only let the pan go.
        let t = s.stage.targetPose
        XCTAssertEqual(t.turn, 0); XCTAssertEqual(t.pitch, 0); XCTAssertEqual(t.scale, 1)
        XCTAssertEqual(t.roll, 0); XCTAssertEqual(t.open, 0); XCTAssertEqual(t.pan, .zero)
        s.stage.advance(4)
        XCTAssertEqual(s.stage.pose.roll, 0, accuracy: 0.002)
        XCTAssertEqual(s.stage.pose.open, 0, accuracy: 0.002)
        XCTAssertEqual(s.stage.pose.turn, 0, accuracy: 0.002)
        XCTAssertEqual(s.stage.pose.scale, 1, accuracy: 0.002)
    }

    func testThumbUpAFewFramesIntoAnEdgeSettleStillReachesTheEdge() {
        let s = rollThenLift(to: 260, thumbAfter: 3)
        XCTAssertEqual(s.mode, .edge)
        XCTAssertNil(s.stage.pin)
        let edge = FoilSheet.rollPose(1)
        let t = s.stage.targetPose
        XCTAssertEqual(t.turn, edge.turn, accuracy: 1e-9)
        XCTAssertEqual(t.pitch, edge.pitch, accuracy: 1e-9)
        XCTAssertEqual(t.scale, edge.scale, accuracy: 1e-9)
        XCTAssertEqual(t.open, edge.open, accuracy: 1e-9)
        s.stage.advance(4)
        XCTAssertEqual(s.stage.pose.open, edge.open, accuracy: 0.002, "the week is not stranded half open")
        XCTAssertEqual(s.stage.pose.turn, edge.turn, accuracy: 0.002)
        // The pan the pin left stays put rather than snapping back.
        XCTAssertEqual(s.stage.targetPose.pan, s.stage.pose.pan)
    }

    func testTheThumbKeepsTheMaterialPointItFirstTouchedOnceTheRollHasMoved() async throws {
        let (s, _) = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        s.handle(touch(roller, .began, edgeAt, 0.05))
        // The roll's movement is recorded, not shown, until the thumb's pick answers.
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 120, y: edgeAt.y), 0.06))
        XCTAssertNil(s.stage.pin)
        answerThumb(s, thumb)
        let first = try XCTUnwrap(s.stage.pin)
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 160, y: edgeAt.y), 0.1))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(s.stage.pin?.material, first.material, "the moved sheet does not swap the held point")
    }

    // MARK: Round 5 #4 the meeting

    func testALateNightNextImpressionKeepsRoomBelowItForTheCheckLine() {
        for minute in stride(from: 0.0, through: 1439, by: 30) {
            let next = FoilHeldImpression(x: 0.5, minute: minute, radius: 24, skid: .zero)
            let y = FoilMissionView.framedPoint(next, layout: layout).y
            XCTAssertLessThanOrEqual(y + FoilMissionView.checkRoom(radius: 24), layout.size.height + 0.5, "minute \(minute)")
        }
        // Daytime framing is unchanged: the impression comes to the framing line.
        let mid = FoilHeldImpression(x: 0.5, minute: 9 * 60, radius: 20, skid: .zero)
        XCTAssertEqual(FoilMissionView.framedPoint(mid, layout: layout).y, layout.size.height * FoilPrintState.framedAt, accuracy: 0.5)
    }

    func testWalkShakeAndScanFinishHandsFreeAndClearEarlierTouches() {
        XCTAssertTrue(FoilMissionView.finishesHandsFree(.walk, escaped: false))
        XCTAssertTrue(FoilMissionView.finishesHandsFree(.shake, escaped: false))
        XCTAssertTrue(FoilMissionView.finishesHandsFree(.scan, escaped: false))
        XCTAssertFalse(FoilMissionView.finishesHandsFree(FoilMissionLayer.Resolved.none, escaped: false), "Hold is solved by a finger")
        XCTAssertFalse(FoilMissionView.finishesHandsFree(.math, escaped: false))
        XCTAssertFalse(FoilMissionView.finishesHandsFree(nil, escaped: false), "the check is a touch")
        XCTAssertFalse(FoilMissionView.finishesHandsFree(.walk, escaped: true))
    }

    // Round 6 #3: the action actually performed, frozen before the receipt.
    func testAWalkReplacedByMathKeepsTheSolvingTouch() {
        let touch = FoilWakingContact(radius: 18, skid: CGVector(dx: 3, dy: -2))
        // Step counting off: the Walk layer ran Math, which a finger solved.
        let ran = FoilMissionLayer.Resolved.substitute(.math, "step counting is off")
        XCTAssertFalse(FoilMissionView.finishesHandsFree(ran, escaped: false))
        XCTAssertEqual(FoilMissionView.frozenContact(ran, escaped: false, measured: touch), touch)
        // A real Walk keeps no earlier touch.
        XCTAssertNil(FoilMissionView.frozenContact(.walk, escaped: false, measured: touch))
    }

    func testTheSolvingFingerIsMeasuredWhileItIsStillDown() {
        // A Hold finishing under a finger that has not lifted: the samples so far already measure it.
        let down: [(CGPoint, CGFloat)] = [(CGPoint(x: 200, y: 400), 18), (CGPoint(x: 196, y: 404), 20)]
        let m = FoilWakingContact.measured(down)
        XCTAssertEqual(m?.radius ?? 0, 19, accuracy: 0.001)
        XCTAssertEqual(m?.skid, CGVector(dx: -4, dy: 4))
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

    // MARK: Round 5 #7 the inscription and the page follow the occurrence picked

    func testScrubbingToThe257thOccurrenceTurnsToThePageHoldingItsOwnDent() {
        let defaults = UserDefaults(suiteName: "FoilRound5GestureTests-\(UUID().uuidString)")!
        let store = AlarmStore(defaults: defaults)
        for i in 0..<260 {
            var c = AlarmConfig()
            c.hour = i / 60; c.minute = i % 60; c.label = "N\(i)"
            c.weekdays = Set(Weekday.allCases)
            store.upsert(c)
        }
        let s = FoilSheet(store: store)
        s.stage.resize(layout.size)
        XCTAssertGreaterThan(s.pages.count, 1)
        s.scrubDay = 0
        s.scrubIndex = 256
        let picked = try! XCTUnwrap(s.featured?.config)
        let k = s.ordinal(picked, day: 0)
        XCTAssertEqual(k, 256)
        let page = s.pages[s.currentPage]
        XCTAssertTrue(page.contains { $0.day == 0 && $0.range.contains(256) }, "the page in view presses the 257th")
        let firstWithDay = s.pages.firstIndex { $0.contains { $0.day == 0 && !$0.range.isEmpty } }
        XCTAssertNotEqual(s.currentPage, firstWithDay, "not merely the first page holding its date")
    }

    func testOpenedSplayMeasuresProximityToTheDeformedTipsAndNamesThePickedDate() {
        let defaults = UserDefaults(suiteName: "FoilRound5GestureTests-\(UUID().uuidString)")!
        let store = AlarmStore(defaults: defaults)
        for (i, label) in ["First train", "Bins out"].enumerated() {
            var c = AlarmConfig()
            c.hour = 6; c.minute = 43; c.label = label
            c.weekdays = Set(Weekday.allCases)
            c.touchPrint = TouchPrint(samples: [.init(x: 0.42 + Double(i) * 0.03, y: 0.4, radius: 20, t: 0)])
            store.upsert(c)
        }
        let s = FoilSheet(store: store)
        s.stage.resize(layout.size)
        s.pressIdents()
        s.freezeRoll(1)
        let a = store.configs[0]
        s.touchedID = a.id
        s.touchedDay = 4
        let deformed = s.deformedTip(a, day: 4)
        let flat = s.stage.screen(s.occurrencePoint(a, day: 4))
        let gap = hypot(deformed.x - flat.x, deformed.y - flat.y)
        XCTAssertGreaterThan(gap, 5, "opened, the drawn tip is not where the flat sheet's point is")
        // A finger 86 pt beyond the drawn tip, on the side away from the flat point: near the tips as
        // drawn (they fan), though more than 90 pt from where the undeformed sheet would put them.
        let away = CGVector(dx: (deformed.x - flat.x) / gap, dy: (deformed.y - flat.y) / gap)
        s.splayFinger = CGPoint(x: deformed.x + away.dx * 86, y: deformed.y + away.dy * 86)
        XCTAssertGreaterThan(hypot(s.splayFinger!.x - flat.x, s.splayFinger!.y - flat.y), 90)
        XCTAssertFalse(s.splayOffsets().isEmpty, "a finger near the drawn tips fans them")
        XCTAssertTrue(s.splayOffsets().keys.allSatisfy { $0.day == 4 }, "only the picked date's tips fan")
        XCTAssertEqual(s.pickedDay(a), 4, "the readout names the date picked")
    }

    // MARK: Round 6 #6 the material point from the first finger-down

    func testARollPivotsOnTheDeeperLipTheFirstPickSawNotAFrontFaceEstimate() {
        let (s, _) = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        // The first-contact frame's pick: an exposed lip of pleat 3, not the front face.
        let lip = FoilMaterialPoint(sheet: CGPoint(x: 166, y: 296), layer: 3)
        s.resolveFirstPick(FoilPick(ident: 0, material: lip), track: ObjectIdentifier(thumb))
        s.handle(touch(roller, .began, edgeAt, 0.05))
        XCTAssertEqual(s.stage.pin?.material, lip, "the roll pivots on the point first touched")
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 80, y: edgeAt.y), 0.2))
        s.handle(touch(roller, .ended, CGPoint(x: edgeAt.x - 80, y: edgeAt.y), 0.3))
        s.stage.advance(0.1)
        XCTAssertEqual(s.stage.pin?.material, lip, "kept through the settle")
    }

    func testAFirstPickAnsweringAfterTheRollMovedStillPlacesThePin() {
        let (s, _) = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        s.handle(touch(roller, .began, edgeAt, 0.05))
        XCTAssertNil(s.stage.pin, "until the pick answers, no estimate (round 11 #3)")
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 120, y: edgeAt.y), 0.1))
        // The reply describes the first-contact frame, so it wins even though the sheet has moved.
        let lip = FoilMaterialPoint(sheet: CGPoint(x: 166, y: 296), layer: 4)
        s.resolveFirstPick(FoilPick(ident: 0, material: lip), track: ObjectIdentifier(thumb))
        XCTAssertEqual(s.stage.pin?.material, lip)
        XCTAssertEqual(s.stage.pin?.pixel, thumbAt)
    }

    func testARidgeHoldKeepsItsFirstPickedPointIntoTheRoll() async throws {
        let (s, c) = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        let lip = FoilMaterialPoint(sheet: CGPoint(x: 168, y: 298), layer: 2)
        s.resolveFirstPick(FoilPick(ident: try XCTUnwrap(s.pickIdent(of: c!.id)), material: lip), track: ObjectIdentifier(thumb))
        try await Task.sleep(for: .milliseconds(700))      // the ridge's hold opens it
        s.handle(touch(roller, .began, edgeAt, 0.8))
        XCTAssertEqual(s.stage.pin?.material, lip)
    }
}
