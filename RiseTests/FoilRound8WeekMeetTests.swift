import XCTest
@testable import Rise

/// Review round 7, items 1, 4 and 5: the week's folds, the first-touch pivot and the meeting.
@MainActor
final class FoilRound8WeekMeetTests: XCTestCase {
    private let layout = FoilLayout(size: CGSize(width: 402, height: 874))

    private func store() -> AlarmStore {
        AlarmStore(defaults: UserDefaults(suiteName: "FoilRound8WeekMeetTests-\(UUID().uuidString)")!)
    }

    // MARK: #1 the shader sees each alarm's whole recurrence, not the one day a dent draws

    func testEachOccurrenceCarriesItsAlarmsWholeRecurrenceToTheShader() {
        let st = store()
        var commute = AlarmConfig()
        commute.hour = 6; commute.minute = 43; commute.label = "First train"
        commute.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
        st.upsert(commute)
        var swim = AlarmConfig()
        swim.hour = 9; swim.minute = 10; swim.label = "Swimming"
        swim.weekdays = [.sunday]
        st.upsert(swim)
        let s = FoilSheet(store: st)
        s.stage.resize(layout.size)
        s.pressIdents()
        let dents = s.stage.dents(s.stage.pose)
        let ci = st.configs.firstIndex { $0.label == "First train" }!, si = st.configs.firstIndex { $0.label == "Swimming" }!
        let idents = { (i: Int) in Set((0...7).map { FoilSheet.occurrenceIdent(index: i, day: $0) }) }
        let commuteDents = dents.filter { idents(ci).contains($0.ident) }
        let swimDents = dents.filter { idents(si).contains($0.ident) }
        XCTAssertFalse(commuteDents.isEmpty)
        XCTAssertFalse(swimDents.isEmpty)
        for d in commuteDents {
            XCTAssertEqual(d.dayMask.nonzeroBitCount, 1, "each dent still draws one occurrence")
            XCTAssertEqual(d.recurrence.nonzeroBitCount, 5, "a weekday occurrence is one of five, not a lone fold")
        }
        for d in swimDents {
            XCTAssertEqual(d.recurrence.nonzeroBitCount, 1, "Sunday's alarm is the lone fold crossing the bundle")
        }
    }

    func testTheGPUDentLayoutMatchesTheShader() {
        // FoilShaders.metal `FoilDent`: 2×float2, 4 floats, 2 uints, 2 floats, 2 uints.
        XCTAssertEqual(MemoryLayout<FoilGPUDent>.stride, 56)
        XCTAssertEqual(MemoryLayout<FoilGPUDent>.offset(of: \.recurrence), 48)
    }

    /// Thursday's week: pleat 1 Fri, 2 Sat, 3 Sun, 4 Mon, 5 Tue, 6 Wed. A weekday alarm gathers 1, 4, 5, 6
    /// at 06:43; Sunday's own alarm is elsewhere (09:10).
    private func commuteAndSunday(lone: Bool) -> [FoilGPUDent] {
        func dent(_ y: Float, day: Int, recurrence: UInt32) -> FoilGPUDent {
            var d = FoilGPUDent()
            d.pos = SIMD2(150, y); d.radius = 17; d.depth = 12
            d.dayMask = 1 << UInt32(day); d.recurrence = recurrence; d.ident = 1
            return d
        }
        let weekdays: UInt32 = 0b111_0011   // pleats 0, 1, 4, 5, 6
        var out = [0, 1, 4, 5, 6].map { dent(410, day: $0, recurrence: weekdays) }
        out.append(dent(560, day: 3, recurrence: lone ? 0b1000 : 0b1001))
        return out
    }

    private func openedPose() -> FoilPose {
        var p = FoilPose()
        p.anchor = CGPoint(x: 110, y: 480); p.anchorZ = -9
        p.turn = 0.9; p.pitch = -0.4; p.scale = 0.6
        p.roll = 1; p.open = 1; p.rollCenter = CGPoint(x: 140, y: 400)
        return p
    }

    func testSundaysOwnFoldIsCarriedThroughTheCommuteBundleInOrderAndSaturdayStaysClear() {
        let pose = openedPose()
        let at = SIMD2<Double>(150, 410)
        let dents = commuteAndSunday(lone: true)
        let z = (0..<7).map { FoilDeform.orderedFaceDepth(at, day: Double($0), pose: pose, dents: dents) }
        // Fri in front of Sun, Sun in front of Mon: Sunday's lip crosses the bundle between them.
        XCTAssertGreaterThan(z[1], z[3])
        XCTAssertGreaterThan(z[3], z[4], "Sunday passes over Monday, not hidden behind it")
        XCTAssertGreaterThan(z[3], -3 * FoilLayout.gap * 0.5, "Sunday is carried forward with the bundle")
        // Saturday (no alarm) is not carried: it keeps the depth it has with no lone fold at all.
        let plain = commuteAndSunday(lone: false)
        let zSatPlain = FoilDeform.orderedFaceDepth(at, day: 2, pose: pose, dents: plain)
        XCTAssertEqual(z[2], zSatPlain, accuracy: 1e-9, "Saturday stays clear of the commute")
        // Without its own alarm (a two-day recurrence), Sunday is not carried.
        let zSunPlain = FoilDeform.orderedFaceDepth(at, day: 3, pose: pose, dents: plain)
        XCTAssertLessThan(zSunPlain, z[3])
    }

    // MARK: #4 a ridge hold keeps the first-touched triangle under the thumb

    private final class Finger {}

    func testARidgeHoldKeepsTheDeepLipTheThumbFirstTouchedAtItsPixel() async throws {
        let st = store()
        var c = AlarmConfig()
        c.hour = 6; c.minute = 43; c.label = "First train"
        c.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
        st.upsert(c)
        let s = FoilSheet(store: st)
        s.stage.resize(layout.size)
        s.pressIdents()
        let saved = try XCTUnwrap(st.configs.first)
        let thumb = Finger()
        let at = CGPoint(x: 170, y: 300)
        s.handle(FoilTouch(id: ObjectIdentifier(thumb), phase: .began, location: at, radius: 20, timestamp: 0, coalesced: []))
        // The first-contact frame's pick: Sunday's lip (layer 3), not the front face.
        let lip = FoilMaterialPoint(sheet: CGPoint(x: 168, y: 296), layer: 3)
        s.resolveFirstPick(FoilPick(ident: try XCTUnwrap(s.pickIdent(of: saved.id)), material: lip), track: ObjectIdentifier(thumb))
        try await Task.sleep(for: .milliseconds(700))          // the hold opens the edit
        XCTAssertEqual(s.mode, .making)
        XCTAssertEqual(s.stage.pin?.material, lip, "the hinge is the lip first touched, not the front face")
        XCTAssertEqual(s.stage.pin?.pixel, at, "held at the thumb's own pixel")
    }

    // MARK: #5 the meeting keeps what finished, and its two edges stay distinct

    private func receipt(handsFree: Bool?) -> FinishReceipt {
        FinishReceipt(morning: MorningKey(configID: UUID(), occurrence: Date(timeIntervalSince1970: 1_800_000_000), attempt: 0),
                      label: "First train", at: Date(timeIntervalSince1970: 1_800_000_500), escaped: false, wasCheck: false,
                      checkAt: nil, ringAt: Date(timeIntervalSince1970: 1_800_000_000), x: 0.5, y: 0.5,
                      contact: FinishContact(radius: 19, dx: -9, dy: 4), print: nil, handsFree: handsFree)
    }

    func testARelaunchedFinaleShowsTheActionThatFinishedNotOneDerivedAgain() throws {
        // Saved hands-free (a Walk finished it): across a relaunch it stays hands-free, with no pad, even
        // though a touch contact was measured earlier that morning.
        let saved = try JSONDecoder().decode(FinishReceipt.self, from: JSONEncoder().encode(receipt(handsFree: true)))
        XCTAssertEqual(saved.handsFree, true, "the finishing action survives the store")
        let restored = FoilMissionView.restoredInput(saved)
        XCTAssertEqual(restored.handsFree, true)
        XCTAssertNil(restored.contact)
        // Finished by touch (a Math substitute included): the measured pad comes back.
        let touched = FoilMissionView.restoredInput(receipt(handsFree: false))
        XCTAssertEqual(touched.handsFree, false)
        XCTAssertEqual(touched.contact?.radius, 19)
        // A receipt from before the action was kept: derived again at the finish, as before.
        XCTAssertNil(FoilMissionView.restoredInput(receipt(handsFree: nil)).handsFree)
    }

    func testThePadAndTheStraightEdgeAreDifferentMeetingsAndOnlyThicknessCloses() {
        let dir = SIMD2<Float>(1, 0)
        let pad = FoilMissionView.meetingAxis(direction: dir, thickness: 3, handsFree: false)
        let edge = FoilMissionView.meetingAxis(direction: dir, thickness: 3, handsFree: true)
        XCTAssertEqual(pad.w, 1, "a measured pad meets the lip")
        XCTAssertEqual(edge.w, 2, "the withdrawing layer's straight edge meets the lip")
        XCTAssertEqual(pad.z, 3)
        XCTAssertEqual(FoilMissionView.meetingAxis(direction: dir, thickness: -1, handsFree: false).z, 0, "contact: no light left")
        XCTAssertEqual(SIMD2(pad.x, pad.y), dir, "the gap runs along last night's slip")
    }

    func testTheLateNightRimCarriesAcrossTheFoldAndTheRulesStopForIt() {
        let band = FoilTomorrowBand(top: 745, pointsPerMinute: 1, dent: CGPoint(x: 170, y: 722), dentRadius: 22)
        XCTAssertFalse(band.rings.isEmpty)
        let outer = band.rings.last!
        XCTAssertGreaterThan(722 + outer.height, 745, "the outer ring reaches past the fold")
        XCTAssertNotNil(band.ringGap(at: 750), "a rule just past the fold stops where the rim runs")
        XCTAssertNil(band.ringGap(at: 722 + outer.height + 5), "below the rim the rules run whole")
    }
}
