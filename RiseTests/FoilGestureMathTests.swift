import XCTest
import simd
@testable import Rise

/// Review round 2, item 4: the touched material point stays pinned to the thumb's pixel.
/// Pure math for picking (the eye ray through a pixel meets the surface), the projection solve
/// (the pan that lands a material point on a pixel) and the hold timer handing over to a roll.
@MainActor
final class FoilGestureMathTests: XCTestCase {
    private let layout = FoilLayout(size: CGSize(width: 402, height: 874))

    private func turned(_ turn: Double, pitch: Double = -0.4, scale: Double = 0.6, slide: Double = 37, fan: Double = 1) -> FoilPose {
        var p = FoilPose()
        p.anchor = CGPoint(x: 110, y: 480)
        p.anchorZ = -9
        p.turn = turn
        p.pitch = pitch
        p.scale = scale
        p.slide = slide
        p.pan = CGSize(width: 14, height: -22)
        p.fan = fan
        return p
    }

    // MARK: Picking: pixel -> material point

    func testUnprojectInvertsProjectionAtAnyTurnPitchScaleAndSlide() {
        for turn in [0.0, -0.3, -0.8, 0.5] {
            let pose = turned(turn)
            for m in [SIMD3(60.0, 300.0, 0.0), SIMD3(250.0, 610.0, -16.0), SIMD3(330.0, 120.0, -64.0)] {
                let pixel = pose.project(m, layout: layout)
                guard let back = pose.unproject(pixel, z: m.z, layout: layout) else { return XCTFail("no hit at turn \(turn)") }
                XCTAssertEqual(back.x, m.x, accuracy: 0.05, "turn \(turn)")
                XCTAssertEqual(back.y, m.y, accuracy: 0.05, "turn \(turn)")
            }
        }
    }

    func testPickedTexelDecodesToTheMaterialPointOrNothing() {
        let hit = FoilPick(ident: 0x10002, texel: SIMD4(120, 340, -64, 1))
        XCTAssertEqual(hit.material, FoilMaterialPoint(sheet: CGPoint(x: 120, y: 340), layer: 1, restZ: -64))
        XCTAssertEqual(hit.material?.day, 1)
        XCTAssertEqual(hit.material?.isFace, true)
        // A night return decodes as its own layer.
        XCTAssertEqual(FoilPick(ident: 0x10003, texel: SIMD4(5, 6, -96, 1.5)).material?.isFace, false)
        // The cleared target (nothing drawn under the pixel) carries no material point.
        XCTAssertNil(FoilPick(ident: 0x10002, texel: SIMD4(0, 0, 0, 1e30)).material)
        XCTAssertNil(FoilPick(ident: 0, texel: SIMD4(1, 2, 3, 0)).material)
    }

    // MARK: The same material point under the skin (review round 3, item 5)

    private func dent(_ x: Double, _ y: Double, mask: UInt32, depth: Float = 12) -> FoilGPUDent {
        var d = FoilGPUDent()
        d.pos = SIMD2(Float(x), Float(y))
        d.radius = 17
        d.depth = depth
        d.dayMask = mask
        d.ident = 1
        return d
    }

    func testAPinnedPointIsEvaluatedUnderTheCurrentDeformationEveryFrame() {
        // A thumb on pleat 2's face, inside a gathered cone; the roll fans, creases and bends the week,
        // and the gathering dent deepens (a zoom resizing a draft's dent) after the pin was taken.
        let thumb = CGPoint(x: 150, y: 420)
        let m = FoilMaterialPoint(sheet: CGPoint(x: 140, y: 400), layer: 2)
        for k in 0...20 {
            let t = Double(k) / 20
            let r = FoilSheet.rollPose(t)
            var pose = turned(r.turn, pitch: r.pitch, scale: r.scale, slide: 0, fan: 1)
            pose.roll = r.roll
            pose.open = r.open
            pose.rollCenter = CGPoint(x: 140, y: 400)
            let dents = [dent(150, 410, mask: 0b100, depth: Float(10 + 10 * t))]
            let now = FoilDeform.position(m, pose: pose, dents: dents).p
            pose.pan = pose.panPinning(now, to: thumb, layout: layout)
            let p = FoilDeform.screen(m, pose: pose, dents: dents, layout: layout)
            XCTAssertEqual(p.x, thumb.x, accuracy: 0.01, "t \(t)")
            XCTAssertEqual(p.y, thumb.y, accuracy: 0.01, "t \(t)")
            // Its depth is the one drawn now, not a linear extrapolation of the first reading.
            XCTAssertEqual(now.z, FoilDeform.orderedFaceDepth(SIMD2(140, 400), day: 2, pose: pose, dents: dents), accuracy: 1e-9)
            // Opened, the gathered face never passes today's face (a day with no alarm here, like
            // pleat 1, keeps its own depth and is crossed in projection instead).
            if pose.roll >= 0.25 {
                let today = FoilDeform.orderedFaceDepth(SIMD2(140, 400), day: 0, pose: pose, dents: dents)
                XCTAssertLessThan(now.z, today + 1e-9)
            }
        }
    }

    func testTheStagePinFollowsADentThatDeepensAfterItWasPicked() {
        let stage = FoilStage()
        stage.resize(layout.size)
        var depth: Float = 8
        stage.dents = { _ in [self.dent(200, 300, mask: 1, depth: depth)] }
        let m = FoilMaterialPoint(sheet: CGPoint(x: 205, y: 302))
        stage.pin = FoilPin(material: m, pixel: CGPoint(x: 120, y: 260))
        stage.set { $0.anchor = CGPoint(x: 120, y: 260); $0.scale = 3 }
        depth = 22  // the draft's dent resized by the zoom
        stage.set { $0.scale = 6 }
        let p = FoilDeform.screen(m, pose: stage.pose, dents: stage.dents(stage.pose), layout: layout)
        XCTAssertEqual(p.x, 120, accuracy: 0.01)
        XCTAssertEqual(p.y, 260, accuracy: 0.01)
    }

    // MARK: The opened week (review round 3, item 1)

    func testTheRollReaches55DegreesHalfway68AtTheEdgeWith12OfPitchAndNoSmallerThan08() {
        let half = FoilSheet.rollPose(0.5), edge = FoilSheet.rollPose(1)
        XCTAssertEqual(half.turn * 180 / .pi, 55, accuracy: 1.5)
        XCTAssertEqual(edge.turn * 180 / .pi, 68, accuracy: 1.5)
        XCTAssertEqual(abs(edge.pitch) * 180 / .pi, 12, accuracy: 0.6)
        for k in 0...10 { XCTAssertGreaterThanOrEqual(FoilSheet.rollPose(Double(k) / 10).scale, 0.8) }
        XCTAssertEqual(FoilSheet.rollPose(0), FoilSheet.RollPose(turn: 0, pitch: 0, scale: 1, roll: 0, open: 0))
    }

    /// The commute (Mon–Fri; today is Thursday: pleats 0, 1, 4, 5, 6) and Swimming (Sunday, pleat 3).
    private func week() -> (FoilPose, [FoilGPUDent], hinge: Double, y643: Double, y910: Double) {
        let y643 = FoilLayout(size: layout.size).y(minute: 403), y910 = layout.y(minute: 550)
        let commute = dent(177, y643, mask: 0b1110011)
        let swim = dent(280, y910, mask: 0b0001000)
        let r = FoilSheet.rollPose(1)
        var pose = FoilPose()
        pose.anchor = CGPoint(x: 177, y: y643)
        pose.turn = r.turn; pose.pitch = r.pitch; pose.scale = r.scale; pose.roll = r.roll; pose.open = r.open
        pose.rollCenter = CGPoint(x: 177, y: y643)
        return (pose, [commute, swim], 177, y643, y910)
    }

    private func lip(_ layer: Int, y: Double) -> CGPoint {
        let w = week()
        let m = FoilMaterialPoint(sheet: CGPoint(x: w.hinge - FoilDeform.hingeRadius * 0.9, y: y), layer: Double(layer))
        return FoilDeform.screen(m, pose: w.0, dents: w.1, layout: layout)
    }

    func testFiveWeekdayLipsConvergeOn0643AndStand12To20PointsApartAwayFromTheTip() {
        let w = week()
        let weekdays = [0, 1, 4, 5, 6]
        let atTip = weekdays.map { lip($0, y: w.y643).x }
        XCTAssertLessThan(atTip.max()! - atTip.min()!, 8, "the five lips meet at 06:43")
        for y in [w.y643 - 230, w.y643 + 260] {
            let xs = weekdays.map { lip($0, y: y).x }
            for (a, b) in zip(xs, xs.dropFirst()) {
                // Adjacent weekday lips (with a weekend pleat between Fri and Mon, so that gap is wider).
                XCTAssertGreaterThanOrEqual(abs(a - b), 12, "y \(y)")
            }
            XCTAssertLessThanOrEqual(abs(xs[0] - xs[1]), 20, "y \(y)")
            XCTAssertLessThanOrEqual(abs(xs[3] - xs[4]), 20, "y \(y)")
        }
    }

    func testSundaysSingleDiagonalCrossesTheCommuteFanWithoutPassingThroughIt() {
        let w = week()
        // Sunday's own contact at 09:10 draws its leaf forward in one long diagonal toward the reader…
        let sunAt910 = lip(3, y: w.y910).x, sunBelow = lip(3, y: w.y910 + 300).x
        XCTAssertGreaterThan(sunAt910 - sunBelow, 20, "the diagonal comes toward the reader at 09:10")
        // …and it is continuous: no jump anywhere along it.
        var last = lip(3, y: w.y643 - 200).x
        for k in 1...60 {
            let x = lip(3, y: w.y643 - 200 + Double(k) * 10).x
            XCTAssertLessThan(abs(x - last), 12, "uninterrupted at \(k)")
            last = x
        }
        // Round 5: Sunday's diagonal is its own. It is traceable across the five weekday lips in
        // projection (it crosses them, they are not lifted into it) all the way to its root at 09:10.
        // And the weekend lips stay out of the commute's tip at 06:43.
        let tip = lip(0, y: w.y643).x
        for weekend in [2, 3] {
            XCTAssertGreaterThan(abs(lip(weekend, y: w.y643).x - tip), 12, "pleat \(weekend) does not join the 06:43 tip")
        }
    }

    func testTheContactStaysUnderTheThumbThroughHourSweepAndMinuteDetents() {
        // Making: the sheet slides so the draft's minute sits under the held pixel and magnifies
        // 20× once the hour opens; the pin's pan keeps the dent (at its depth) under the thumb.
        let thumb = CGPoint(x: 70, y: 300)
        for minute in [403, 463, 523, 524, 525, 526] {
            for scale in [1.0, 12 / layout.pointsPerMinute] {
                var pose = FoilPose()
                pose.anchor = thumb
                pose.anchorZ = -14
                pose.scale = scale
                pose.slide = thumb.y - layout.y(minute: Double(minute))
                let contact = SIMD3(thumb.x, layout.y(minute: Double(minute)), -14)
                pose.pan = pose.panPinning(contact, to: thumb, layout: layout)
                let p = pose.project(contact, layout: layout)
                XCTAssertEqual(p.x, thumb.x, accuracy: 0.01)
                XCTAssertEqual(p.y, thumb.y, accuracy: 0.01)
            }
        }
    }

    // MARK: Hold timer handing over to the roll

    private final class Finger {}

    private func touch(_ f: Finger, _ phase: FoilTouch.Phase, _ p: CGPoint, _ t: TimeInterval) -> FoilTouch {
        FoilTouch(id: ObjectIdentifier(f), phase: phase, location: p, radius: 20, timestamp: t, coalesced: [])
    }

    private func sheet() -> FoilSheet {
        let defaults = UserDefaults(suiteName: "FoilGestureMathTests-\(UUID().uuidString)")!
        let s = FoilSheet(store: AlarmStore(defaults: defaults))
        s.stage.resize(layout.size)
        return s
    }

    func testAHeldThumbStillOpensADraftOnItsOwn() async throws {
        let s = sheet()
        let thumb = Finger()
        s.handle(touch(thumb, .began, CGPoint(x: 150, y: 400), 0))
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(s.mode, .making)
    }

    func testTheSecondFingerClaimingTheRollCancelsTheHoldTimer() async throws {
        let s = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, CGPoint(x: 150, y: 400), 0))
        try await Task.sleep(for: .milliseconds(150))
        s.handle(touch(roller, .began, CGPoint(x: layout.size.width - 18, y: 450), 0.15))
        XCTAssertTrue(s.plantedRoll)
        // The thumb's first-contact pick answers (round 11 #3: no pin before it does).
        let m = s.materialPoint(at: CGPoint(x: 150, y: 400)) ?? FoilMaterialPoint(sheet: CGPoint(x: 150, y: 400))
        s.resolveFirstPick(FoilPick(ident: 0, material: m), track: ObjectIdentifier(thumb))
        try await Task.sleep(for: .milliseconds(600))
        // 420 ms have long passed with the thumb still: no draft opened under the roll.
        XCTAssertNotEqual(s.mode, .making)
        XCTAssertNil(s.draft)
        // The thumb's material point is held under its pixel.
        XCTAssertEqual(s.stage.pin?.pixel, CGPoint(x: 150, y: 400))
    }

    // MARK: Nap latch (item 14)

    func testEveryWholeMinuteFromTenToNinetyLatches() {
        for m in 10...90 {
            let d = FoilDefaults.napLatch(base: 0, pull: Double(m - 10) * 3 + 1)
            XCTAssertEqual(FoilDefaults.napMinutes(forDistance: d), m)
        }
        // A re-grab continues from the latched pull instead of starting over.
        XCTAssertEqual(FoilDefaults.napMinutes(forDistance: FoilDefaults.napLatch(base: 31, pull: 3)), 21)
        XCTAssertEqual(FoilDefaults.napMinutes(forDistance: FoilDefaults.napLatch(base: 400, pull: 50)), 90)
    }

    func testAShortPullStaysLatchedAfterRelease() async throws {
        let s = sheet()
        let corner = CGPoint(x: layout.size.width - 30, y: s.nearEdge.minY - 10)
        let f = Finger()
        s.handle(touch(f, .began, corner, 0))
        s.handle(touch(f, .moved, CGPoint(x: corner.x, y: corner.y - 4), 0.3))
        s.handle(touch(f, .ended, CGPoint(x: corner.x, y: corner.y - 4), 0.6))
        XCTAssertTrue(s.napArmed)
        XCTAssertEqual(s.napMinutes, 11)
        // A tap on the folded corner (nothing latched yet) lifts it to +10.
        let t = sheet()
        let g = Finger()
        t.handle(touch(g, .began, corner, 0))
        t.handle(touch(g, .ended, corner, 0.1))
        XCTAssertTrue(t.napArmed)
        XCTAssertEqual(t.napMinutes, 10)
        // Pushing it back past its seat retracts it.
        let h = Finger()
        t.handle(touch(h, .began, corner, 1))
        t.handle(touch(h, .moved, CGPoint(x: corner.x, y: corner.y + 30), 1.3))
        t.handle(touch(h, .ended, CGPoint(x: corner.x, y: corner.y + 30), 1.5))
        XCTAssertFalse(t.napArmed)
    }
}
