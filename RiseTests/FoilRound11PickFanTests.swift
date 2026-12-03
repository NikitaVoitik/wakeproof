import XCTest
@testable import Rise

/// Review round 10, items 3 and 6: the thumb's first answer (hit or miss) holds for the whole roll, and
/// nothing moves on an estimate while it is outstanding; a dense fan whose row has too little reachable
/// foil opens along its root's column, and each exposed tip selects the alarm its leader names.
@MainActor
final class FoilRound11PickFanTests: XCTestCase {
    private let layout = FoilLayout(size: CGSize(width: 402, height: 874))
    private final class Finger {}
    private var thumbAt: CGPoint { CGPoint(x: 170, y: 300) }
    private var edgeAt: CGPoint { CGPoint(x: layout.size.width - 18, y: 470) }

    private func touch(_ f: Finger, _ phase: FoilTouch.Phase, _ p: CGPoint, _ t: TimeInterval) -> FoilTouch {
        FoilTouch(id: ObjectIdentifier(f), phase: phase, location: p, radius: 20, timestamp: t, coalesced: [])
    }

    private func store() -> AlarmStore {
        AlarmStore(defaults: UserDefaults(suiteName: "FoilRound11PickFanTests-\(UUID().uuidString)")!)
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

    private func assertSamePose(_ a: FoilPose, _ b: FoilPose, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.turn, b.turn, accuracy: 1e-9, "turn: \(what)", file: file, line: line)
        XCTAssertEqual(a.roll, b.roll, accuracy: 1e-9, "roll: \(what)", file: file, line: line)
        XCTAssertEqual(a.open, b.open, accuracy: 1e-9, "open: \(what)", file: file, line: line)
        XCTAssertEqual(Double(a.pan.width), Double(b.pan.width), accuracy: 1e-9, "pan x: \(what)", file: file, line: line)
        XCTAssertEqual(Double(a.pan.height), Double(b.pan.height), accuracy: 1e-9, "pan y: \(what)", file: file, line: line)
        XCTAssertEqual(a.rollCenter, b.rollCenter, "roll centre: \(what)", file: file, line: line)
    }

    // MARK: #3 the thumb's answer holds for the roll

    func testAMissAnsweredBeforeTheRollerLandsIsKeptAndEndsTheGesture() {
        let s = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        // The touchdown frame had no foil under the thumb (a black gap while the week settles).
        s.resolveFirstPick(FoilPick(ident: 0, material: nil), track: ObjectIdentifier(thumb))
        let before = s.stage.pose
        s.handle(touch(roller, .began, edgeAt, 0.05))
        XCTAssertFalse(s.plantedRoll, "a thumb that touched no foil plants no roll")
        XCTAssertFalse(s.plantAwaitingPick, "and is not picked again on whatever foil has moved under it since")
        XCTAssertNil(s.stage.pin)
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 140, y: edgeAt.y), 0.1))
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 280, y: edgeAt.y), 0.15))
        XCTAssertFalse(s.plantedRoll)
        XCTAssertFalse(s.plantAwaitingPick)
        s.handle(touch(roller, .ended, CGPoint(x: edgeAt.x - 280, y: edgeAt.y), 0.18))
        assertSamePose(s.stage.pose, before, "the roller rolls nothing")
        assertSamePose(s.stage.targetPose, before, "and settles nothing")
        XCTAssertEqual(s.mode, .face)
        XCTAssertNil(s.stage.pin)
    }

    func testAMissAnsweredAfterTheRollerLandsEndsTheGestureWithoutMovingTheSheet() {
        let s = sheet()
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        let before = s.stage.pose
        s.handle(touch(roller, .began, edgeAt, 0.05))
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 160, y: edgeAt.y), 0.1))
        XCTAssertTrue(s.plantAwaitingPick)
        XCTAssertNil(s.stage.pin, "no estimated pin while the pick is outstanding")
        assertSamePose(s.stage.pose, before, "pending")
        s.resolveFirstPick(FoilPick(ident: 0, material: nil), track: ObjectIdentifier(thumb))
        XCTAssertFalse(s.plantedRoll)
        XCTAssertFalse(s.plantAwaitingPick)
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 300, y: edgeAt.y), 0.2))
        s.handle(touch(roller, .ended, CGPoint(x: edgeAt.x - 300, y: edgeAt.y), 0.22))
        assertSamePose(s.stage.pose, before, "after the miss")
        assertSamePose(s.stage.targetPose, before, "nothing settles after the miss")
        XCTAssertEqual(s.mode, .face)
        XCTAssertNil(s.stage.pin)
    }

    func testWhileThePickIsPendingThePoseIsNotMovedByAnEstimate() {
        let s = sheet()
        // A sheet off centre (left panned by an earlier gesture) as the thumb lands.
        s.stage.set { $0.pan = CGSize(width: 23, height: -17) }
        let before = s.stage.pose
        let thumb = Finger(), roller = Finger()
        s.handle(touch(thumb, .began, thumbAt, 0))
        s.handle(touch(roller, .began, edgeAt, 0.05))
        XCTAssertTrue(s.plantAwaitingPick)
        XCTAssertNil(s.stage.pin, "the front-face estimate is not installed as the pin")
        assertSamePose(s.stage.pose, before, "the roller landed")
        // Its movement and release are buffered, not shown.
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 120, y: edgeAt.y), 0.1))
        XCTAssertNil(s.stage.pin)
        assertSamePose(s.stage.pose, before, "the roller moved")
        s.handle(touch(roller, .ended, CGPoint(x: edgeAt.x - 120, y: edgeAt.y), 0.12))
        assertSamePose(s.stage.pose, before, "the roller lifted")
        assertSamePose(s.stage.targetPose, before, "nothing settles on the estimate")
        XCTAssertNil(s.stage.pin)
        // The hit from the touchdown frame supplies hinge and pin together.
        let lip = FoilMaterialPoint(sheet: CGPoint(x: 166, y: 297), layer: 2)
        s.resolveFirstPick(FoilPick(ident: 0, material: lip), track: ObjectIdentifier(thumb))
        XCTAssertFalse(s.plantAwaitingPick)
        XCTAssertEqual(s.stage.pin?.material, lip)
        XCTAssertEqual(s.stage.pose.rollCenter, lip.sheet)
    }

    // MARK: #6 a dense fan with too little foil along its row

    func testAShortReachOpensTheDenseFanAlongItsColumnAndEachEndsTipSelectsItsName() throws {
        let st = store()
        for i in 0..<20 {
            var c = AlarmConfig()
            c.hour = 6; c.minute = 43; c.label = "N\(i)"
            c.weekdays = [.tuesday]
            c.touchPrint = TouchPrint(samples: [.init(x: 0.8, y: 0.42, radius: 21, t: 0)])
            st.upsert(c)
        }
        let s = FoilSheet(store: st)
        // Thursday 3 December 2026.
        s.now = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 10)))
        s.stage.resize(layout.size)
        s.pressIdents()
        let tue = try XCTUnwrap((0..<7).first {
            Calendar.current.component(.weekday, from: s.startOfDay($0)) == Weekday.tuesday.rawValue
        })
        // Roll the dated edge fully around the featured contact, as the real gesture does.
        let roller = Finger()
        s.handle(touch(roller, .began, edgeAt, 0))
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 40, y: edgeAt.y), 0.05))
        s.handle(touch(roller, .moved, CGPoint(x: edgeAt.x - 300, y: edgeAt.y), 0.15))
        s.handle(touch(roller, .ended, CGPoint(x: edgeAt.x - 300, y: edgeAt.y), 0.2))
        s.stage.advance(3)
        XCTAssertEqual(s.mode, .edge)
        let c0 = st.configs[0]
        s.touchedID = c0.id
        s.touchedDay = tue
        let root = s.deformedTip(c0, day: tue)
        let pose = s.stage.pose
        let reach = try XCTUnwrap(FoilSheet.fanReach(row: layout.y(minute: 6 * 60 + 43), day: tue, pose: pose,
                                                     dents: s.stage.dents(pose), layout: layout))
        let span = reach.last!.screen - reach.first!.screen
        XCTAssertLessThan(span, FoilSheet.fanMinSpacing, "Astra's case: the row's reachable foil is narrower than a fingertip")

        // Open at the root, walk the finger along the row to each end, and from there go to the exposed tip.
        let rowY = Double(root.y)
        var x = Double(root.x)
        s.splayFinger = root
        let opened = try XCTUnwrap(s.fan(), "the fan opens at the root")
        XCTAssertGreaterThan(opened.roots.count, 1)
        var exposedAt: [Set<UUID>] = []
        for end in [28.0, Double(layout.size.width) - 28] {
            while abs(x - end) > 0.5 {
                x += max(min(end - x, 4), -4)
                s.splayFinger = CGPoint(x: x, y: rowY)
                let fan = try XCTUnwrap(s.fan(), "the fan stays open at finger x \(x)")
                for (_, r) in fan.roots {
                    XCTAssertEqual(Double(r.x), Double(root.x), accuracy: 0.01, "the root stays still")
                    XCTAssertEqual(Double(r.y), Double(root.y), accuracy: 0.01, "the root stays still")
                }
            }
            let fan = try XCTUnwrap(s.fan())
            let exposed = st.configs.filter { s.fannedTip($0, in: fan) != nil }
            XCTAssertFalse(exposed.isEmpty, "at the walk's end (x \(end)) a fold stands apart from the root")
            exposedAt.append(Set(exposed.map(\.id)))
            for e in exposed {
                let tip = try XCTUnwrap(s.fannedTip(e, in: fan)).tip
                XCTAssertGreaterThanOrEqual(Double(hypot(tip.x - root.x, tip.y - root.y)), FoilSheet.fanMinSpacing,
                                            "\(e.label)'s tip stands a fingertip from the stationary root")
                XCTAssertEqual(s.nameLeaderEnd(e, fan: fan), tip, "\(e.label)'s leader ends on its tip")
                // The finger leaves the row, then goes to the tip: the same fold stays out there.
                s.splayFinger = CGPoint(x: end, y: rowY + (tip.y > root.y ? 30 : -30))
                s.splayFinger = tip
                let there = try XCTUnwrap(s.fan(), "the fan stays open with the finger on the tip")
                let reached = try XCTUnwrap(s.fannedTip(e, in: there), "\(e.label)'s fold is still out under the finger")
                XCTAssertEqual(Double(reached.tip.x), Double(tip.x), accuracy: 0.5)
                XCTAssertEqual(Double(reached.tip.y), Double(tip.y), accuracy: 0.5)
                XCTAssertEqual(s.nameLeaderEnd(e, fan: there), reached.tip)
                // Touching it picks that alarm: the pick pass's dent choice at the tip's material point,
                // under the dents actually drawn now.
                let occ = FoilOccurrence(id: e.id, day: tue)
                var m = s.occurrencePoint(e, day: tue)
                m.x += there.offsets[occ] ?? 0
                m.y += there.lifts[occ] ?? 0
                let picked = FoilDeform.pickIdent(FoilMaterialPoint(sheet: m, layer: Double(tue)), pose: s.stage.pose,
                                                  dents: s.stage.dents(s.stage.pose))
                XCTAssertNotNil(picked)
                XCTAssertEqual(picked, s.pickIdent(of: e.id), "touching the tip selects \(e.label), the name its leader carries")
                s.splayFinger = CGPoint(x: end, y: rowY)
            }
        }
        XCTAssertEqual(exposedAt.count, 2)
        XCTAssertNotEqual(exposedAt.first, exposedAt.last, "the two ends bring different folds out")
    }
}
