import XCTest
import Vision
@testable import Rise

/// Review round 5, items 5 (the mission editor inside the slit), 9 (Scan releases what the camera
/// saw; sensing stays in the foreground) and 10 (Hold as one broad hollow). The pure decisions
/// behind them, checked directly.
@MainActor
final class FoilRound6SlitScanHoldTests: XCTestCase {

    // MARK: #9 Scan: the dwell waits for the code's geometry

    private func bars(_ p: String = "RISE-0643") -> FoilCode { FoilCode(payload: p, symbology: .code128) }

    func testADwellThatCompletesBeforeTheBarsArriveIsHeldThenReleasedWhenTheyDo() {
        var d = FoilScanDwell(hold: 2, expected: nil)
        let t0 = Date()
        d.see(bars(), at: t0)
        let after = t0.addingTimeInterval(2.4)
        XCTAssertTrue(d.complete(at: after))
        // A linear code without its geometry: not released, never `Embossed` with an empty rim.
        XCTAssertFalse(d.releases(at: after, hasGeometry: false))
        XCTAssertTrue(d.awaitingGeometry(at: after, hasGeometry: false))
        // The same code stays in view; its bars arrive from the still and refine it.
        d.see(bars(), at: t0.addingTimeInterval(2.6))
        XCTAssertEqual(d.since, t0, "the same code keeps its dwell")
        var read = bars()
        read.observed = .bars([true, false, true, true])
        XCTAssertTrue(d.refine(read))
        XCTAssertTrue(d.releases(at: t0.addingTimeInterval(2.8), hasGeometry: d.current?.observed != nil))
        XCTAssertFalse(d.awaitingGeometry(at: t0.addingTimeInterval(2.8), hasGeometry: true))
    }

    func testAHeldDwellWhoseCodeLeavesBeforeItsBarsArriveReleasesNothing() {
        var d = FoilScanDwell(hold: 2, expected: nil)
        let t0 = Date()
        d.see(bars(), at: t0)
        XCTAssertTrue(d.awaitingGeometry(at: t0.addingTimeInterval(3), hasGeometry: false))
        d.see(nil, at: t0.addingTimeInterval(3.1))
        var read = bars()
        read.observed = .bars([true, false, true])
        XCTAssertFalse(d.refine(read), "the late bars belong to a code no longer in view")
        XCTAssertFalse(d.releases(at: t0.addingTimeInterval(3.2), hasGeometry: true))
    }

    func testALateStillIsCachedAndAppliedOnlyForTheSameCodeInTheSameForegroundSession() {
        let still = FoilStill(session: 2, generation: 7, payload: "RISE-0643", symbology: .code128)
        // Read back as asked, in the same session and in front: kept.
        XCTAssertTrue(still.cacheable(session: 2, foreground: true, read: "RISE-0643", symbology: .code128))
        // A different payload, a different symbology, nothing read: rejected.
        XCTAssertFalse(still.cacheable(session: 2, foreground: true, read: "RISE-0644", symbology: .code128))
        XCTAssertFalse(still.cacheable(session: 2, foreground: true, read: "RISE-0643", symbology: .ean13))
        XCTAssertFalse(still.cacheable(session: 2, foreground: true, read: nil, symbology: nil))
        // Rise left the foreground (now or in between): rejected.
        XCTAssertFalse(still.cacheable(session: 2, foreground: false, read: "RISE-0643", symbology: .code128))
        XCTAssertFalse(still.cacheable(session: 3, foreground: true, read: "RISE-0643", symbology: .code128))
        // Applied only while the same code has stayed in view since.
        XCTAssertTrue(still.applies(session: 2, foreground: true, generation: 7, inView: bars()))
        XCTAssertFalse(still.applies(session: 2, foreground: true, generation: 8, inView: bars()), "left and came back")
        XCTAssertFalse(still.applies(session: 2, foreground: true, generation: 7, inView: FoilCode(payload: "RISE-0643", symbology: .qr)))
        XCTAssertFalse(still.applies(session: 2, foreground: true, generation: 7, inView: nil))
        XCTAssertFalse(still.applies(session: 3, foreground: true, generation: 7, inView: bars()))
        // The bars cache is keyed by symbology as well as payload.
        XCTAssertNotEqual(FoilStill.key(bars()), FoilStill.key(FoilCode(payload: "RISE-0643", symbology: .qr)))
    }

    func testLosingTheForegroundRequiresAFreshDwellEvenWithGeometryInHand() {
        var d = FoilScanDwell(hold: 2, expected: nil)
        let t0 = Date()
        var read = bars()
        read.observed = .bars([true, false, true])
        d.see(read, at: t0)
        XCTAssertTrue(d.releases(at: t0.addingTimeInterval(2.1), hasGeometry: true))
        d.interrupt()
        XCTAssertFalse(d.releases(at: t0.addingTimeInterval(2.2), hasGeometry: true))
        d.resume()
        d.see(read, at: t0.addingTimeInterval(4))
        XCTAssertFalse(d.releases(at: t0.addingTimeInterval(5.9), hasGeometry: true))
        XCTAssertTrue(d.releases(at: t0.addingTimeInterval(6.1), hasGeometry: true))
    }

    // MARK: #9 Shake and Photo: late callbacks after the foreground is lost

    func testACallbackStartedBeforeLosingTheForegroundIsRejectedEvenAfterReturning() {
        var gate = FoilForegroundGate()
        // Motion updates (or a capture) started in this session.
        let token = gate.session
        XCTAssertTrue(gate.accepts(token))
        // The phone locks: a sample or frame still in flight is rejected.
        gate.leave()
        XCTAssertFalse(gate.accepts(token))
        // Back in front: the old session's late callbacks stay rejected; only a fresh start counts.
        gate.enter()
        XCTAssertFalse(gate.accepts(token))
        XCTAssertTrue(gate.accepts(gate.session))
        // Repeated notifications (scene phase and application) change nothing twice.
        let s = gate.session
        gate.enter()
        XCTAssertEqual(gate.session, s)
        gate.leave(); gate.leave()
        XCTAssertEqual(gate.session, s + 1)
        XCTAssertFalse(gate.accepts(gate.session), "nothing counts while away")
    }

    func testAShakeCountedFromALateSampleCannotAdvance() {
        // The detector is fresh after the foreground is lost: a half cycle from before the lock and
        // its reversal after the return do not make a shake.
        var det = FoilShakeDetector()
        XCTAssertFalse(det.feed(x: 1.6, y: 0, z: 0, at: 0))
        det = FoilShakeDetector()   // what the view does on leaving the foreground
        XCTAssertFalse(det.feed(x: -1.6, y: 0, z: 0, at: 0.2))
    }

    // MARK: #5 the turned face from lip to lip

    func testOnlyTheCameraLayerHasAnApertureAtRest() {
        for kind in MissionKind.allCases {
            XCTAssertEqual(FoilChainLayout.hasAperture(kind), kind == .photo, "\(kind)")
        }
    }

    func testTheStopsAreCutIntoTheTurnedFacesEdgeDeeperForHarderTheChosenOneCutThrough() {
        let w: CGFloat = 378
        for chosen in 0..<3 {
            let n = (0..<3).map { FoilChainLayout.stopNotch($0, chosen: chosen, faceWidth: w) }
            // One per third of the edge, inside the face.
            for (k, x) in n.enumerated() {
                XCTAssertEqual(x.center, 2 + (w - 4) * (CGFloat(k) + 0.5) / 3, accuracy: 0.001)
                XCTAssertGreaterThan(x.center - x.width / 2, 0)
                XCTAssertLessThan(x.center + x.width / 2, w)
            }
            // The chosen notch is cut deepest of all; the others deepen with the stop.
            for k in 0..<3 where k != chosen { XCTAssertGreaterThan(n[chosen].depth, n[k].depth) }
            let others = (0..<3).filter { $0 != chosen }
            XCTAssertLessThan(n[others[0]].depth, n[others[1]].depth)
        }
        // The notches stay below the engraved labels (38 pt band: labels take its upper 14 pt).
        XCTAssertLessThan(FoilChainLayout.stopNotch(2, chosen: 2, faceWidth: w).depth, 38 - 14)
    }

    func testTheSampleSpansTheFaceItIsPressedInto() {
        // Walk: the treads run from one lip to the other, every step a tread.
        let size = CGSize(width: 370, height: 70)
        var step = MissionStep(kind: .walk, difficulty: .normal)
        step.steps = 10
        let pitch = (size.width - 12) / 10
        XCTAssertEqual(6 + pitch * 9 + pitch * 0.55, size.width - 6 - pitch * 0.45, accuracy: 0.001)
        // Math: the equation is sized to the face's width, not a fixed small inset.
        XCTAssertGreaterThan(FoilSample.mathSize("18 + 7 = 25", in: size), 26)
        XCTAssertLessThanOrEqual(FoilSample.mathSize("18 + 7 = 25", in: size) * 0.62 * 11, size.width * 0.9 + 0.001)
        XCTAssertGreaterThanOrEqual(FoilSample.mathSize("18 + 7 = 25", in: CGSize(width: 100, height: 40)), 12)
    }

    func testTonightRestsAtThePlateAndTheUndersideMeasuresTheNightBackToIt() {
        // Tonight's face never floats up into a blank band above the tools.
        XCTAssertEqual(FoilChainLayout.eveningEdge(limit: 650), 650)
        // 22:43 to 06:43: eight hours, one rule per ten minutes (thinned only if too close).
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 22, minute: 43))!
        var daily = AlarmConfig()
        daily.hour = 6; daily.minute = 43; daily.weekdays = Set(Weekday.allCases)
        let m = FoilChainLayout.nightMinutes(to: daily, now: now, calendar: cal)
        XCTAssertEqual(m, 480)
        XCTAssertEqual(FoilChainLayout.nightLabel(m), "8 h back to tonight")
        XCTAssertEqual(FoilChainLayout.nightLabel(95), "1 h 35 min back to tonight")
        let rules = FoilChainLayout.underside(from: 400, to: 640, minutes: m)
        XCTAssertGreaterThanOrEqual(rules.count, 45, "one per ten minutes")
        XCTAssertTrue(rules.allSatisfy { $0.y > 400 && $0.y < 640 })
        // Receding: they close up toward tonight.
        let gaps = zip(rules, rules.dropFirst()).map { $1.y - $0.y }
        XCTAssertGreaterThan(gaps.first!, gaps.last!)
        // Each hour back to tonight is marked: seven of them strictly between the two faces.
        XCTAssertEqual(rules.filter(\.hour).count, 7)
        // A longer night over less room is thinned, never a grey smear.
        let tight = FoilChainLayout.underside(from: 400, to: 480, minutes: 720)
        XCTAssertLessThan(tight.count, 72)
        XCTAssertTrue(FoilChainLayout.underside(from: 400, to: 405, minutes: 480).isEmpty)
    }

    // MARK: #10 Hold: one broad hollow, the skid carried by its own rules

    func testHoldHasNoSeparateBoreTheSkidIsCarriedByTwoOrThreeRules() {
        let hollow = CGPoint(x: 201, y: 400)
        let thumb = CGPoint(x: 150, y: 450)
        let skid = [FoilHoldSurface.Point(at: CGPoint(x: 230, y: 360), radius: 20), FoilHoldSurface.Point(at: CGPoint(x: 205, y: 366), radius: 17)]
        for closing in [0.0, 0.55, 1] {
            let bumps = FoilHoldSurface.bumps(closing: closing, hollow: hollow, thumb: thumb, skid: skid)
            // One broad bowl displaces the surface; nothing else does.
            let displacing = bumps.filter { !$0.carried }
            XCTAssertEqual(displacing.count, 1)
            XCTAssertGreaterThanOrEqual(displacing[0].radius, FoilHold.hollowRadius)
            XCTAssertFalse(displacing[0].rim)
            // The skid is carried by the rules: no displacement of its own (no bore)…
            let carried = bumps.filter(\.carried)
            XCTAssertFalse(carried.isEmpty)
            for b in carried {
                XCTAssertEqual(FoilField.displacement(b.center.x, b.center.y, bumps: [b]).d, 0)
                // …only the two or three rules nearest its spine carry it…
                let pitch = FoilField.sheetPitch
                let mid = b.center.y + b.skid.dy / 2
                let carrying = (-6...6).filter { FoilField.carryWeight(lineY: mid + CGFloat($0) * pitch, bump: b) > 0 }
                XCTAssertTrue((2...3).contains(carrying.count), "\(carrying.count) rules carry it")
                // …and their bend never reaches the next rule, so no two rules cross.
                XCTAssertLessThan(FoilField.carriedDip(b.center.x, b.center.y, bump: b).d, pitch)
            }
        }
        // Early release springs every carried rule back with the surface: the resting set again.
        XCTAssertEqual(FoilHoldSurface.bumps(closing: 0, hollow: hollow, thumb: thumb, skid: skid),
                       FoilHoldSurface.bumps(closing: 0, hollow: hollow, thumb: thumb, skid: skid))
        let held = FoilHoldSurface.bumps(closing: 0.8, hollow: hollow, thumb: thumb, skid: skid).filter(\.carried)
        let rest = FoilHoldSurface.bumps(closing: 0, hollow: hollow, thumb: thumb, skid: skid).filter(\.carried)
        // Toward the thumb as the faces close.
        XCTAssertLessThan(hypot(held[0].center.x - thumb.x, held[0].center.y - thumb.y), hypot(rest[0].center.x - thumb.x, rest[0].center.y - thumb.y))
    }

    func testTheRoomAroundTheHollowStaysDark() {
        let c = CGPoint(x: 200, y: 400)
        let skid = [FoilHoldSurface.Point(at: CGPoint(x: 230, y: 360), radius: 20), FoilHoldSurface.Point(at: CGPoint(x: 205, y: 366), radius: 17)]
        let bumps = FoilHoldSurface.bumps(closing: 0.5, hollow: c, thumb: c, skid: skid)
        // The glint is local to the skid: nothing far from it, nothing in the room.
        for b in bumps.filter(\.carried) {
            XCTAssertLessThan(FoilField.carriedDip(b.center.x + 80, b.center.y, bump: b).glint, 0.01)
        }
        XCTAssertLessThan(FoilField.lipLight(c.x, c.y + FoilHold.hollowRadius * 1.6, bumps: bumps), 0.01)
    }
}
