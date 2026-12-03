import XCTest
@testable import Rise

/// Review round 9, items 3 and 6: a quick roll holds the thumb's actual triangle (no timeout, no settle
/// on the estimate, a genuine miss abandons the roll); a dense fan lets the finger reach every group.
@MainActor
final class FoilRound10PickFanTests: XCTestCase {
    private let layout = FoilLayout(size: CGSize(width: 402, height: 874))
    private final class Finger {}
    private var thumbAt: CGPoint { CGPoint(x: 170, y: 300) }
    private var edgeAt: CGPoint { CGPoint(x: layout.size.width - 18, y: 470) }

    private func touch(_ f: Finger, _ phase: FoilTouch.Phase, _ p: CGPoint, _ t: TimeInterval) -> FoilTouch {
        FoilTouch(id: ObjectIdentifier(f), phase: phase, location: p, radius: 20, timestamp: t, coalesced: [])
    }

    private func store() -> AlarmStore {
        AlarmStore(defaults: UserDefaults(suiteName: "FoilRound10PickFanTests-\(UUID().uuidString)")!)
    }

    private func sheet() -> FoilSheet {
        let st = store()
        var c = AlarmConfig()
        c.hour = 6; c.minute = 43; c.label = "First train"
        c.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
        st.upsert(c)
        let s = FoilSheet(store: st)
        s.stage.resize(layout.size)
        s.pressIdents()
        return s
    }

    // MARK: #3 the thumb's actual triangle

    func testARollerLiftingBeforeThePickSettlesOnlyOnceTheTouchedLipIsKnown() {
        let s = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))            // its pick is in flight
        s.handle(touch(roller, .began, edgeAt, 0.05))
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 260, y: edgeAt.y), 0.1))
        // A quick flick: the roller lifts while the thumb's pick is still outstanding.
        s.handle(touch(roller, .ended, CGPoint(x: edgeAt.x - 260, y: edgeAt.y), 0.12))
        XCTAssertTrue(s.plantAwaitingPick, "the settle waits for the real hit")
        XCTAssertEqual(s.stage.targetPose.turn, 0, "nothing settles about the estimated front face")
        XCTAssertEqual(s.stage.pose.turn, 0)
        XCTAssertEqual(s.mode, .face)
        // The hit arrives: Sunday's lip. Hinge and pin are that lip, and the chosen settle runs about it.
        let lip = FoilMaterialPoint(sheet: CGPoint(x: 166, y: 297), layer: 3)
        s.resolveFirstPick(FoilPick(ident: 0, material: lip), track: ObjectIdentifier(thumb))
        XCTAssertFalse(s.plantAwaitingPick)
        XCTAssertEqual(s.stage.pin?.material, lip)
        XCTAssertEqual(s.stage.pose.rollCenter, lip.sheet)
        XCTAssertEqual(s.mode, .edge, "the flick's edge settle, now about the touched lip")
        XCTAssertEqual(s.stage.targetPose.turn, FoilSheet.rollPose(1).turn, accuracy: 1e-9)
        s.stage.advance(0.2)
        XCTAssertEqual(s.stage.pin?.material, lip, "kept through the settle")
        XCTAssertEqual(s.stage.pose.rollCenter, lip.sheet)
    }

    func testNoTimeoutCommitsTheEstimateWhileThePickIsOutstanding() async throws {
        let s = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        s.handle(touch(roller, .began, edgeAt, 0.05))
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 80, y: edgeAt.y), 0.1))
        // Far longer than any fallback (no renderer here: the pick cannot answer at all).
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(s.plantAwaitingPick, "still waiting for the actual hit")
        XCTAssertEqual(s.stage.pose.turn, 0, "the estimated front face never turns the sheet")
        XCTAssertEqual(s.stage.pose.roll, 0)
        // When the hit does arrive, the first moving frame turns about it.
        let lip = FoilMaterialPoint(sheet: CGPoint(x: 166, y: 297), layer: 2)
        s.resolveFirstPick(FoilPick(ident: 0, material: lip), track: ObjectIdentifier(thumb))
        XCTAssertEqual(s.stage.pin?.material, lip)
        XCTAssertEqual(s.stage.pose.rollCenter, lip.sheet)
        XCTAssertGreaterThan(s.stage.pose.turn, 0)
    }

    func testAGenuineMissAbandonsThePlantedRoll() {
        let s = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        s.handle(touch(roller, .began, edgeAt, 0.05))
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 120, y: edgeAt.y), 0.1))
        // The presented frame had no foil under the thumb.
        s.resolveFirstPick(FoilPick(ident: 0, material: nil), track: ObjectIdentifier(thumb))
        XCTAssertFalse(s.plantAwaitingPick)
        XCTAssertFalse(s.plantedRoll, "the planted roll is abandoned")
        XCTAssertNil(s.stage.pin, "no estimated point is held")
        XCTAssertEqual(s.stage.pose.turn, 0)
        XCTAssertEqual(s.rollProgress, 0)
        // The roller rolls nothing more, and lifting it settles nothing.
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 260, y: edgeAt.y), 0.2))
        s.handle(touch(roller, .ended, CGPoint(x: edgeAt.x - 260, y: edgeAt.y), 0.25))
        XCTAssertEqual(s.stage.pose.turn, 0)
        XCTAssertEqual(s.stage.targetPose.turn, 0)
        XCTAssertEqual(s.mode, .face)
    }

    // MARK: #6 every group of a dense fan comes into reach

    func testTheFingerBringsEveryGroupOfADenseFanIntoReachWithoutItCollapsing() throws {
        let st = store()
        for i in 0..<20 {
            var c = AlarmConfig()
            c.hour = 6; c.minute = 43; c.label = "N\(i)"
            c.weekdays = [.tuesday]
            c.touchPrint = TouchPrint(samples: [.init(x: 0.46, y: 0.42, radius: 21, t: 0)])
            st.upsert(c)
        }
        let s = FoilSheet(store: st)
        s.stage.resize(layout.size)
        s.pressIdents()
        let tue = (0..<7).first { Weekday(rawValue: Calendar.current.component(.weekday, from: s.startOfDay($0))) == .tuesday }!
        s.mode = .edge
        s.stage.set { $0.roll = 1; $0.open = 1; $0.turn = FoilSheet.edgeTurn; $0.pitch = FoilSheet.edgePitch; $0.scale = FoilSheet.edgeScale; $0.rollCenter = CGPoint(x: 120, y: 300) }
        let c0 = st.configs[0]
        s.touchedID = c0.id
        s.touchedDay = tue
        let root = s.deformedTip(c0, day: tue)
        let flat = s.stage.dents(s.stage.pose)
        let reach = try XCTUnwrap(FoilSheet.fanReach(row: layout.y(minute: 6 * 60 + 43), day: tue, pose: s.stage.pose, dents: flat, layout: layout))
        XCTAssertFalse(reach.isEmpty)
        // The finger walks past the 90 pt opening radius on both sides (where the round-9 fan collapsed),
        // within the glass's thumb margins.
        let lo = max(Double(root.x) - 160, 28), hi = min(Double(root.x) + 160, Double(layout.size.width) - 28)
        XCTAssertGreaterThan(max(Double(root.x) - lo, hi - Double(root.x)), 90, "the walk goes past the opening radius")

        // Open at the root, then walk the finger to one end of the reach and across to the other.
        var path: [Double] = [Double(root.x)]
        var x = Double(root.x)
        while x > lo { x -= 4; path.append(max(x, lo)) }
        while x < hi { x += 4; path.append(min(x, hi)) }
        var reached: Set<UUID> = []
        var rootAt: [UUID: CGPoint] = [:]
        for fx in path {
            s.splayFinger = CGPoint(x: fx, y: Double(root.y))
            let fan = try XCTUnwrap(s.fan(), "the fan stays open at finger x \(fx), \(abs(fx - Double(root.x))) pt from the root")
            var tips: [Double] = []
            for c in st.configs {
                if let r = fan.roots[c.id] {
                    if let first = rootAt[c.id] {
                        XCTAssertEqual(r.x, first.x, accuracy: 0.01, "the 06:43 root stays still")
                        XCTAssertEqual(r.y, first.y, accuracy: 0.01)
                    } else { rootAt[c.id] = r }
                }
                guard let fanned = s.fannedTip(c, in: fan) else { continue }
                XCTAssertEqual(s.nameLeaderEnd(c, fan: fan), fanned.tip, "the leader ends on its selectable tip")
                XCTAssertGreaterThanOrEqual(Double(fanned.tip.x), 0)
                XCTAssertLessThanOrEqual(Double(fanned.tip.x), Double(layout.size.width))
                tips.append(Double(fanned.tip.x))
                reached.insert(c.id)
            }
            XCTAssertGreaterThan(tips.count, 1, "folds stand apart at finger x \(fx)")
            tips.sort()
            for k in 1..<max(tips.count, 1) {
                XCTAssertGreaterThanOrEqual(tips[k] - tips[k - 1], 36, "fingertip spacing at finger x \(fx)")
            }
        }
        XCTAssertEqual(reached.count, 20, "every one of the twenty folds came into reach")
    }
}
