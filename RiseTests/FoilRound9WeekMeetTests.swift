import XCTest
import simd
@testable import Rise

/// Astra round 8: #1 (the unlabelled week's crossings) and #4 (this morning's thumb shapes the meeting).
@MainActor
final class FoilRound9WeekMeetTests: XCTestCase {

    // MARK: #4 midnight: the tilted rim runs on with its own tangent

    func testTheLateNightRimCrossesMidnightWithTheTangentItArrivesWith() {
        // A dent drawn out up-right by its slip, held just above the fold.
        let band = FoilTomorrowBand(top: 745, pointsPerMinute: 0.67, dent: CGPoint(x: 170, y: 722),
                                    dentRadius: 20, dentSkid: CGVector(dx: 54, dy: -16))
        let outer = band.rings.last!
        XCTAssertEqual(outer.angle, atan2(-16.0, 54.0), accuracy: 1e-9, "the rings keep the slip's tilt")
        // The same curve on both sides of 24:00: the slope just above and just below the fold agree.
        for left in [true, false] {
            let above = atan(outer.slope(at: band.top - 0.05, left: left)!)
            let below = atan(outer.slope(at: band.top + 0.05, left: left)!)
            XCTAssertEqual(above, below, accuracy: 0.02, "no cut at midnight (\(left ? "left" : "right") side)")
        }
        // A level ellipse (the round-8 replacement arcs) would cross the fold at a different slope.
        let level = FoilTomorrowBand.Ring(center: outer.center, along: outer.along, across: outer.across, angle: 0)
        let tilted = outer.slope(at: band.top + 0.5, left: true)!
        XCTAssertGreaterThan(abs(atan(level.slope(at: band.top + 0.5, left: true) ?? 0) - atan(tilted)), 0.05,
                             "the tilted rim is not a horizontal arc")
    }

    func testTheRingsAreTheShadersIsoLinesOfTheHeldDent() {
        // The shader's dentR2 = 1 contour: radius + 0.6·skid along the slip, radius across, centre 0.35·skid ahead.
        let band = FoilTomorrowBand(top: 0, pointsPerMinute: 1, dent: CGPoint(x: 100, y: 100), dentRadius: 18, dentSkid: CGVector(dx: 30, dy: 0))
        let r = band.rings.first!
        let m = FoilTomorrowBand.ringRadii.first!
        XCTAssertEqual(r.along, (18 + 30 * 0.6) * m, accuracy: 1e-9)
        XCTAssertEqual(r.across, 18 * m, accuracy: 1e-9)
        XCTAssertEqual(r.center.x, 100 + 30 * 0.35, accuracy: 1e-9)
    }

    // MARK: #4 the touch finish's closing lip is this morning's pad

    func testTheTouchFinishCarriesThisMorningsRadiusAndSkid() {
        let evening = SIMD2<Float>(1, 0)
        let wake = FoilWakingContact(radius: 14, skid: CGVector(dx: -3, dy: 11))
        let w = FoilMissionView.wakingLip(wake, evening: evening)
        XCTAssertEqual(w.z, Float(min(max(14 * 0.85, 10), 30)), accuracy: 1e-5, "the pad's own contact radius")
        let dir = simd_normalize(SIMD2<Float>(-3, 11))
        XCTAssertEqual(w.x, dir.x, accuracy: 1e-5, "drawn out along this morning's slip, not last night's")
        XCTAssertEqual(w.y, dir.y, accuracy: 1e-5)
        XCTAssertGreaterThan(w.w, 1, "elongated by its own slip")
        // A different thumb gives a different lip: last night's rim is not what closes the light.
        let other = FoilMissionView.wakingLip(FoilWakingContact(radius: 26, skid: CGVector(dx: 20, dy: 0)), evening: evening)
        XCTAssertNotEqual(w, other)
    }

    func testWithoutASlipThePadIsRoundAndFacesNoParticularWay() {
        let w = FoilMissionView.wakingLip(FoilWakingContact(radius: 20, skid: .zero), evening: SIMD2(0, 1))
        XCTAssertEqual(w.w, 1, accuracy: 1e-5)
    }

    // MARK: #1 the week's crossings are decided by what each day carries

    func testAnOccurrenceOnAnotherAlarmsRootIsMarkedShared() {
        // First train (weekdays) and Bins out (Tuesday only) share 06:43 on Tuesday: Bins out's Tuesday tip
        // grows from that root, so it is not a lone fold crossing the week. Swimming's Sunday is.
        let st = AlarmStore(defaults: UserDefaults(suiteName: "FoilRound9WeekMeetTests-\(UUID().uuidString)")!)
        var train = AlarmConfig(); train.hour = 6; train.minute = 43; train.label = "First train"
        train.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
        st.upsert(train)
        var bins = AlarmConfig(); bins.hour = 6; bins.minute = 43; bins.label = "Bins out"; bins.weekdays = [.tuesday]
        st.upsert(bins)
        var swim = AlarmConfig(); swim.hour = 9; swim.minute = 10; swim.label = "Swimming"; swim.weekdays = [.sunday]
        st.upsert(swim)
        let s = FoilSheet(store: st)
        s.stage.resize(CGSize(width: 402, height: 874))
        s.pressIdents()
        let dents = s.stage.dents(s.stage.pose)
        let idents = { (label: String) -> Set<UInt32> in
            let i = st.configs.firstIndex { $0.label == label }!
            return Set((0...7).map { FoilSheet.occurrenceIdent(index: i, day: $0) })
        }
        let binsDents = dents.filter { idents("Bins out").contains($0.ident) }
        let swimDents = dents.filter { idents("Swimming").contains($0.ident) }
        XCTAssertFalse(binsDents.isEmpty)
        XCTAssertFalse(swimDents.isEmpty)
        XCTAssertTrue(binsDents.allSatisfy { $0.sharesRoot == 1 }, "Bins out's Tuesday grows from First train's root")
        XCTAssertTrue(swimDents.allSatisfy { $0.sharesRoot == 0 }, "Swimming's Sunday crosses the week on its own")
    }

    func testOpenedTheLoneDayPassesOverAndTheEmptyDayPassesUnder() {
        // The CPU mirror of the shader's weekRank, at Sunday's own 09:10 dent with the week opened.
        var swim = FoilGPUDent(); swim.pos = SIMD2(200, 400); swim.radius = 20; swim.dayMask = 1 << 3; swim.recurrence = 1 << 3
        var train = FoilGPUDent(); train.pos = SIMD2(200, 300); train.radius = 20; train.dayMask = 1 << 4; train.recurrence = 0b1111001
        var pose = FoilPose(); pose.roll = 1
        let dents = [swim, train]
        XCTAssertGreaterThan(FoilDeform.weekRank(SIMD2(200, 400), day: 3, pose: pose, dents: dents), 0.9, "Sunday passes over at its own dent")
        XCTAssertEqual(FoilDeform.weekRank(SIMD2(200, 300), day: 4, pose: pose, dents: dents), 0, "a gathered weekday keeps the stack's order")
        XCTAssertEqual(FoilDeform.weekRank(SIMD2(200, 400), day: 2, pose: pose, dents: dents), -3, "Saturday, with no alarm, passes under")
        var shared = swim; shared.sharesRoot = 1
        XCTAssertEqual(FoilDeform.weekRank(SIMD2(200, 400), day: 3, pose: pose, dents: [shared, train]), 0, accuracy: 1e-9,
                       "an occurrence on a shared root is part of that bundle")
    }

    func testTheReturnsAreMeshedFinelyEnoughToStayBehindTheirFaces() {
        // The night returns ride just behind their faces once the week opens; at the old 10 rows (96 pt per
        // row) their straight triangles cut through the curved faces in front of them.
        let (verts, _) = FoilRenderer.buildMesh(FoilLayout(size: CGSize(width: 402, height: 874)))
        let day0Return = verts.filter { $0.info.x == 0 && $0.rest.w == 0 && abs($0.rest.z - Float(-FoilLayout.gap / 2)) < 0.01 && $0.info.z == 0 }
        let ys = day0Return.map(\.rest.y).sorted()
        let step = zip(ys.dropFirst(), ys).map { $0 - $1 }.max() ?? .infinity
        XCTAssertLessThanOrEqual(step, 12, "a return row spans at most 12 pt")
    }

}
