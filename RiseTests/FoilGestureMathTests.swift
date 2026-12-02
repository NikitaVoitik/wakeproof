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
        let hit = FoilPick(ident: 0x10002, texel: SIMD4(120, 340, -70, -64), fan: 2)
        XCTAssertEqual(hit.material, FoilMaterialPoint(sheet: CGPoint(x: 120, y: 340), z: -70, baseZ: -64, fan: 2))
        // The cleared target (nothing drawn under the pixel) carries no material point.
        XCTAssertNil(FoilPick(ident: 0x10002, texel: SIMD4(0, 0, 0, 1e30), fan: 1).material)
        XCTAssertNil(FoilPick(ident: 0, texel: SIMD4(1, 2, 3, 0), fan: 1).material)
    }

    func testMaterialDepthFollowsTheFan() {
        // Pleat 1's face (rest −64) with a dent pressing 6 pt further in, read at fan 1.
        let m = FoilMaterialPoint(sheet: .zero, z: -70, baseZ: -64, fan: 1)
        XCTAssertEqual(m.z(atFan: 3), -70 - 128, accuracy: 1e-9)
        XCTAssertEqual(m.z(atFan: 1), -70, accuracy: 1e-9)
        // The front face does not move with the fan.
        XCTAssertEqual(FoilMaterialPoint(sheet: .zero, z: -6, baseZ: 0, fan: 1).z(atFan: 3), -6)
    }

    // MARK: The projection solve

    func testPanPinningLandsTheMaterialPointOnItsPixel() {
        let pixel = CGPoint(x: 96, y: 512)
        for turn in [0.0, -0.4, -0.8] {
            for scale in [1.0, 0.45, 20.0] {
                var pose = turned(turn, scale: scale)
                let m = SIMD3(140.0, 455.0, -12.0)
                pose.pan = pose.panPinning(m, to: pixel, layout: layout)
                let p = pose.project(m, layout: layout)
                XCTAssertEqual(p.x, pixel.x, accuracy: 0.01, "turn \(turn) scale \(scale)")
                XCTAssertEqual(p.y, pixel.y, accuracy: 0.01, "turn \(turn) scale \(scale)")
            }
        }
    }

    func testAnOffCentreThumbStaysOnItsCreaseThroughTheWholeRoll() {
        // A thumb planted on pleat 2's face, off-centre; the roll turns, tips, steps back and fans.
        let thumb = CGPoint(x: 92, y: 520)
        let m = FoilMaterialPoint(sheet: CGPoint(x: 80, y: 505), z: -131, baseZ: -128, fan: 1)
        for k in 0...20 {
            let t = Double(k) / 20
            let e = t * t * (3 - 2 * t)
            var pose = turned(-0.8 * t, pitch: -0.75 * e, scale: 1 - 0.55 * e, slide: 0, fan: 1 + 2 * e)
            pose.pan = pose.panPinning(m.position(atFan: pose.fan), to: thumb, layout: layout)
            let p = pose.project(m.position(atFan: pose.fan), layout: layout)
            XCTAssertEqual(p.x, thumb.x, accuracy: 0.01, "t \(t)")
            XCTAssertEqual(p.y, thumb.y, accuracy: 0.01, "t \(t)")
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
