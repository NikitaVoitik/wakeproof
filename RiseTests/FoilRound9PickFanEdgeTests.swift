import XCTest
@testable import Rise

/// Review round 8, items 3, 7 and 9: the roll's first moving frame turns about the triangle the thumb
/// touched; an opened fold's fan stays on drawn, reachable foil; the Home indicator's swipe is iOS's.
@MainActor
final class FoilRound9PickFanEdgeTests: XCTestCase {
    private let layout = FoilLayout(size: CGSize(width: 402, height: 874))
    private final class Finger {}

    private func touch(_ f: Finger, _ phase: FoilTouch.Phase, _ p: CGPoint, _ t: TimeInterval) -> FoilTouch {
        FoilTouch(id: ObjectIdentifier(f), phase: phase, location: p, radius: 20, timestamp: t, coalesced: [])
    }

    private func store() -> AlarmStore {
        AlarmStore(defaults: UserDefaults(suiteName: "FoilRound9PickFanEdgeTests-\(UUID().uuidString)")!)
    }

    private func sheet(_ st: AlarmStore) -> FoilSheet {
        let s = FoilSheet(store: st)
        s.stage.resize(layout.size)
        s.pressIdents()
        return s
    }

    private func commute(_ st: AlarmStore) {
        var c = AlarmConfig()
        c.hour = 6; c.minute = 43; c.label = "First train"
        c.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
        st.upsert(c)
    }

    // MARK: #3 hold the first visible movement until the touched material is known

    func testTheRollHoldsStillUntilThePickThenHingeAndPinAreTheTouchedLip() throws {
        let st = store(); commute(st)
        let s = sheet(st)
        let thumb = Finger(), roller = Finger()
        let thumbAt = CGPoint(x: 170, y: 300), edgeAt = CGPoint(x: layout.size.width - 18, y: 470)
        s.handle(touch(thumb, .began, thumbAt, 0))            // its pick is in flight
        s.handle(touch(roller, .began, edgeAt, 0.05))
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 80, y: edgeAt.y), 0.1))
        XCTAssertGreaterThan(s.rollProgress, 0, "the roll is recorded")
        XCTAssertEqual(s.stage.pose.roll, 0, "but nothing moves on an estimated hinge")
        XCTAssertEqual(s.stage.pose.turn, 0)
        XCTAssertTrue(s.plantAwaitingPick)
        // The presented frame's pick answers: Sunday's lip, not the front face.
        let lip = FoilMaterialPoint(sheet: CGPoint(x: 166, y: 297), layer: 3)
        s.resolveFirstPick(FoilPick(ident: 0, material: lip), track: ObjectIdentifier(thumb))
        XCTAssertFalse(s.plantAwaitingPick)
        XCTAssertEqual(s.stage.pin?.material, lip, "the pin is the touched lip")
        XCTAssertEqual(s.stage.pose.rollCenter, lip.sheet, "and so is the hinge")
        XCTAssertEqual(s.stage.pose.anchor, thumbAt)
        XCTAssertGreaterThan(s.stage.pose.turn, 0, "the first moving frame turns about it")
        // Through the settle both stay that point.
        s.handle(touch(roller, .ended, CGPoint(x: edgeAt.x - 80, y: edgeAt.y), 0.2))
        s.stage.advance(0.1)
        XCTAssertEqual(s.stage.pose.rollCenter, lip.sheet)
        XCTAssertEqual(s.stage.pin?.material, lip)
    }

    func testAPickThatNeverAnswersDoesNotFreezeTheRoll() async throws {
        let st = store(); commute(st)
        let s = sheet(st)
        let thumb = Finger(), roller = Finger()
        let edgeAt = CGPoint(x: layout.size.width - 18, y: 470)
        s.handle(touch(thumb, .began, CGPoint(x: 170, y: 300), 0))
        s.handle(touch(roller, .began, edgeAt, 0.05))
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 80, y: edgeAt.y), 0.1))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(s.plantAwaitingPick)
        XCTAssertGreaterThan(s.stage.pose.turn, 0)
        XCTAssertNotNil(s.stage.pin)
    }

    // MARK: #7 the fan stays on drawn, reachable foil

    func testADensePagesFanStaysOnDrawnReachableFoilAndTheFingerBringsFoldsIntoReach() throws {
        let st = store()
        for i in 0..<20 {
            var c = AlarmConfig()
            c.hour = 6; c.minute = 43; c.label = "N\(i)"
            c.weekdays = [.tuesday]
            c.touchPrint = TouchPrint(samples: [.init(x: 0.46, y: 0.42, radius: 21, t: 0)])
            st.upsert(c)
        }
        let s = sheet(st)
        let tue = (0..<7).first { Weekday(rawValue: Calendar.current.component(.weekday, from: s.startOfDay($0))) == .tuesday }!
        s.mode = .edge
        s.stage.set { $0.roll = 1; $0.open = 1; $0.turn = FoilSheet.edgeTurn; $0.pitch = FoilSheet.edgePitch; $0.scale = FoilSheet.edgeScale; $0.rollCenter = CGPoint(x: 120, y: 300) }
        let c0 = st.configs[0]
        s.touchedID = c0.id
        s.touchedDay = tue
        let root = s.deformedTip(c0, day: tue)
        func fanned(_ finger: CGPoint) throws -> (FoilFan, [UUID]) {
            s.splayFinger = finger
            let fan = try XCTUnwrap(s.fan())
            let ids = st.configs.map(\.id).filter { s.fannedTip(st.config(id: $0)!, in: fan) != nil }
            return (fan, ids)
        }
        let (fan, ids) = try fanned(root)
        XCTAssertGreaterThan(ids.count, 1, "the date fans")
        let w = Double(layout.size.width)
        let flat = s.stage.dents(s.stage.pose)
        var xs: [Double] = []
        for id in ids {
            let c = st.config(id: id)!
            let tip = try XCTUnwrap(fan.tips[id])
            XCTAssertGreaterThanOrEqual(tip.x, 0); XCTAssertLessThanOrEqual(Double(tip.x), w, "tip on the glass")
            // Its material is drawn (not rolled away past the bend), so the pick can land on it.
            var p = s.occurrencePoint(c, day: tue)
            p.x += fan.offsets[FoilOccurrence(id: id, day: tue)] ?? 0
            let cut = FoilDeform.position(FoilMaterialPoint(sheet: p, layer: Double(tue)), pose: s.stage.pose, dents: flat).cut
            XCTAssertLessThanOrEqual(cut, 0, "the leader's tip is foil the renderer draws and picks")
            XCTAssertEqual(s.nameLeaderEnd(c, fan: fan), tip, "leader and pick share the tip")
            xs.append(Double(tip.x))
        }
        xs.sort()
        XCTAssertLessThanOrEqual(xs.last! - xs.first!, w, "the fan spans the glass at most")
        // The finger moved along the reach brings other folds out, and the root stays where it was.
        let row = layout.y(minute: 6 * 60 + 43)
        let reach = try XCTUnwrap(FoilSheet.fanReach(row: row, day: tue, pose: s.stage.pose, dents: flat, layout: layout))
        let far = reach.first!.screen < Double(root.x) - 20 ? reach.first!.screen : reach.last!.screen
        let other = Double(root.x) + max(min(far - Double(root.x), 60), -60)
        let (fan2, ids2) = try fanned(CGPoint(x: other, y: Double(root.y)))
        XCTAssertNotEqual(Set(ids), Set(ids2), "successive folds come into reach")
        for id in Set(fan.roots.keys).intersection(fan2.roots.keys) {
            XCTAssertEqual(fan.roots[id]!.x, fan2.roots[id]!.x, accuracy: 0.01, "the 06:43 root stays still")
            XCTAssertEqual(fan.roots[id]!.y, fan2.roots[id]!.y, accuracy: 0.01)
        }
    }

    // MARK: #9 the Home indicator's swipe belongs to iOS

    func testASwipeUpFromTheIndicatorUnderNapLeavesTheFoilAlone() {
        let st = store(); commute(st)
        let s = sheet(st)
        let f = Finger()
        let start = CGPoint(x: layout.size.width - 40, y: layout.size.height - 8)
        XCTAssertTrue(s.homeIndicatorBand.contains(start))
        s.handle(touch(f, .began, start, 0))
        s.handle(touch(f, .moved, CGPoint(x: start.x, y: start.y - 120), 0.1))
        XCTAssertFalse(s.napArmed, "a Home swipe starting on the Nap corner must not pull the lip out")
        XCTAssertNil(s.napDistance)
        s.handle(touch(f, .ended, CGPoint(x: start.x, y: start.y - 160), 0.15))
        XCTAssertFalse(s.napArmed)
        XCTAssertNil(s.draft)
    }

    func testTheNearEdgeControlsStayFullSizeJustInboardOfTheIndicator() {
        let st = store(); commute(st)
        let s = sheet(st)
        for r in [s.napCorner, s.leaveCorner, s.testLip] {
            XCTAssertLessThanOrEqual(r.maxY, s.homeIndicatorBand.minY + 0.5, "clear of the indicator")
            XCTAssertGreaterThanOrEqual(r.height, 44, "still a full-size target")
        }
        // And Nap still answers just above the band.
        let f = Finger()
        let start = CGPoint(x: layout.size.width - 40, y: s.homeIndicatorBand.minY - 20)
        s.handle(touch(f, .began, start, 0))
        s.handle(touch(f, .moved, CGPoint(x: start.x, y: start.y - 90), 0.1))
        XCTAssertTrue(s.napArmed)
    }
}
