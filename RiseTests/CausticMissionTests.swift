import XCTest
@testable import Rise

/// Logic behind the Caustic mission instruments: gait grace, the corridor's
/// slit indexing, the iris spring, the scan brackets' aspect-fill mapping,
/// the engraving laser's glyph tracking and the finale plate's encoding.
final class CausticMissionTests: XCTestCase {

    // MARK: Gait grace window

    /// Feeds `seconds` of 50 Hz vertical acceleration starting at `start`.
    private func feed(_ g: inout CausticGait, from start: Double, seconds: Double, hz: Double, amplitude: Double) -> Double {
        let n = Int(seconds * 50)
        for i in 0..<n {
            let t = start + Double(i) / 50
            g.add(time: t, vertical: amplitude * sin(2 * .pi * hz * t))
        }
        return start + Double(n) / 50
    }

    func testStepsLandingJustAfterAPauseStillCount() throws {
        var g = CausticGait()
        var t = feed(&g, from: 100, seconds: 4, hz: 2, amplitude: 0.25)
        XCTAssertTrue(g.isWalking)
        // Stand still at a doorway: the cadence drops out of the window …
        t = feed(&g, from: t, seconds: 4, hz: 2, amplitude: 0)
        XCTAssertFalse(g.isWalking)
        let last = try XCTUnwrap(g.lastWalking)
        XCTAssertGreaterThan(last, 104)            // cadence stayed verified into the pause
        // … but a pedometer batch flushed within the grace window still counts.
        XCTAssertTrue(g.recentlyWalking(at: last + 0.5))
        XCTAssertTrue(g.recentlyWalking(at: last + CausticGait.grace - 0.05))
        XCTAssertFalse(g.recentlyWalking(at: last + CausticGait.grace + 0.05))
        XCTAssertFalse(g.recentlyWalking(at: t + 5))
    }

    func testShakingNeverOpensTheGraceWindow() {
        var g = CausticGait()
        let t = feed(&g, from: 0, seconds: 6, hz: 6, amplitude: 1.2)
        XCTAssertNil(g.lastWalking)
        XCTAssertFalse(g.recentlyWalking(at: t))
        XCTAssertFalse(CausticGait().recentlyWalking(at: 10))
    }

    // MARK: Horizon corridor

    func testCorridorOpensOneSlitPerStep() {
        let target = 25
        XCTAssertFalse((0..<target).contains { CausticCorridor.isSlitOpen(segment: $0, steps: 0, target: target) })
        XCTAssertNil(CausticCorridor.newestSlit(steps: 0, target: target))
        for steps in 1...target {
            let open = (0..<(target + 3)).filter { CausticCorridor.isSlitOpen(segment: $0, steps: steps, target: target) }
            XCTAssertEqual(open, Array(0..<steps))
            XCTAssertEqual(CausticCorridor.newestSlit(steps: steps, target: target), steps - 1)
        }
        // Past the end nothing new opens and nothing beyond the last arch exists.
        XCTAssertFalse(CausticCorridor.isSlitOpen(segment: target, steps: target + 4, target: target))
        XCTAssertNil(CausticCorridor.newestSlit(steps: target + 4, target: target))
    }

    func testNewestSlitIsJustAheadOfTheCamera() {
        for steps in 1...10 {
            let camera = CausticCorridor.cameraZ(Double(steps))
            let k = CausticCorridor.newestSlit(steps: steps, target: 25)!
            let slitZ = Double(k) * CausticCorridor.spacing + CausticCorridor.spacing * CausticCorridor.slitAt
            // Far enough ahead to be in view under the vault, near enough to be the closest slit ahead.
            XCTAssertGreaterThan(slitZ - camera, CausticCorridor.spacing * 0.75)
            XCTAssertLessThan(slitZ - camera, CausticCorridor.spacing * 1.5)
        }
    }

    // MARK: Wake iris spring

    func testIrisResistanceGrowsWithTheTwist() {
        XCTAssertEqual(CausticIrisSpring.resist(delta: 10, twist: 0, target: 120), 10, accuracy: 1e-9)
        XCTAssertEqual(CausticIrisSpring.resist(delta: 10, twist: 60, target: 120), 9, accuracy: 1e-9)
        XCTAssertEqual(CausticIrisSpring.resist(delta: 10, twist: 120, target: 120), 8, accuracy: 1e-9)
        // Unwinding is never resisted.
        XCTAssertEqual(CausticIrisSpring.resist(delta: -10, twist: 100, target: 120), -10, accuracy: 1e-9)
        // A steady clockwise sweep still reaches the lock, it just takes more travel.
        var twist = 0.0, travel = 0.0
        while twist < 120, travel < 400 {
            twist += CausticIrisSpring.resist(delta: 1, twist: twist, target: 120)
            travel += 1
        }
        XCTAssertGreaterThanOrEqual(twist, 120)
        // One comfortable wrist turn (≤ 140°), not the old ~148°.
        XCTAssertGreaterThan(travel, 125)
        XCTAssertLessThan(travel, 140)
    }

    // MARK: Scan brackets

    func testAspectFillMapsVisionCornersIntoTheSlit() {
        let image = CGSize(width: 480, height: 640)
        let slit = CGSize(width: 314, height: 106)
        // Wide slit over a portrait frame: width fills, the frame is cropped top and bottom.
        let scale = 314.0 / 480
        let centre = CausticAspectFill.map(CGPoint(x: 0.5, y: 0.5), image: image, in: slit)
        XCTAssertEqual(centre.x, 157, accuracy: 1e-6)
        XCTAssertEqual(centre.y, 53, accuracy: 1e-6)
        let tl = CausticAspectFill.map(CGPoint(x: 0, y: 0), image: image, in: slit)
        XCTAssertEqual(tl.x, 0, accuracy: 1e-6)
        XCTAssertEqual(tl.y, (106 - 640 * scale) / 2, accuracy: 1e-6)
        let p = CausticAspectFill.map(CGPoint(x: 0.25, y: 0.6), image: image, in: slit)
        XCTAssertEqual(p.x, 0.25 * 314, accuracy: 1e-6)
        XCTAssertEqual(p.y, tl.y + 0.6 * 640 * scale, accuracy: 1e-6)
        // Tall view over a landscape frame: height fills, cropped left and right.
        let q = CausticAspectFill.map(CGPoint(x: 0.5, y: 1), image: CGSize(width: 640, height: 480), in: CGSize(width: 200, height: 300))
        XCTAssertEqual(q.x, 100, accuracy: 1e-6)
        XCTAssertEqual(q.y, 300, accuracy: 1e-6)
        // No frame yet: plain normalised mapping.
        XCTAssertEqual(CausticAspectFill.map(CGPoint(x: 0.5, y: 0.5), image: .zero, in: slit), CGPoint(x: 157, y: 53))
    }

    // MARK: Engraving laser

    func testLaserTracksGlyphsAcrossWrappedLines() {
        // Two lines: glyphs 0–3 on the first, 4–6 wrapped onto the second.
        var rects: [Int: CGRect] = [:]
        for i in 0..<4 { rects[i] = CGRect(x: 20 + Double(i) * 12, y: 0, width: 10, height: 20) }
        for i in 4..<7 { rects[i] = CGRect(x: 30 + Double(i - 4) * 12, y: 28, width: 10, height: 20) }
        let p2 = CausticEngraver.position(of: 2, in: rects)
        XCTAssertEqual(p2.x, rects[2]!.midX, accuracy: 1e-9)
        XCTAssertEqual(p2.y, 6, accuracy: 1e-9)
        let p5 = CausticEngraver.position(of: 5, in: rects)
        XCTAssertEqual(p5.x, rects[5]!.midX, accuracy: 1e-9)
        XCTAssertEqual(p5.y, 28 + 6, accuracy: 1e-9)       // on the wrapped line, not the first
        let mid = CausticEngraver.position(of: 1.5, in: rects)
        XCTAssertEqual(mid.x, (rects[1]!.midX + rects[2]!.midX) / 2, accuracy: 1e-9)
        // Clamped at the ends.
        XCTAssertEqual(CausticEngraver.position(of: 40, in: rects), CausticEngraver.position(of: 6, in: rects))
    }

    // MARK: Finale plate

    func testFinalePlateEncodesLikeTheArchive() {
        let ring = Date(timeIntervalSince1970: 1_800_000_000)
        let done = ring.addingTimeInterval(304)
        let record = WakeRecord(configID: UUID(), label: "", missions: [], ringAt: ring, startedAt: nil, doneAt: done,
                                backupsRung: 3, outcome: .done, checkMinutes: 0, check: .passed)
        let plate = CausticPlate.encode(record)
        XCTAssertEqual(plate.notches, 3)
        XCTAssertEqual(plate.seal, .sunRing)
        XCTAssertFalse(plate.fractured)
        let escaped = WakeRecord(configID: UUID(), label: "", missions: [], ringAt: ring, startedAt: nil, doneAt: done,
                                 backupsRung: 40, outcome: .escaped, checkMinutes: 0, check: nil)
        XCTAssertTrue(CausticPlate.encode(escaped).fractured)
        XCTAssertEqual(CausticPlate.encode(escaped).notches, 24)
    }
}
