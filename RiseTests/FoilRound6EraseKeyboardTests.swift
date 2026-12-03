import XCTest
import SwiftUI
@testable import Rise

/// Review round 5, items 11 and 12: the Erase patch cut around its own lettering with a shoulder
/// flared from the skid, rules softened only under the letters, Undo seating the patch itself over
/// its vacancy and accepted the moment it is pressed; and the label editor laid out above the
/// Emergency strip riding on the keys.
@MainActor
final class FoilRound6EraseKeyboardTests: XCTestCase {
    private let layout = FoilLayout(size: CGSize(width: 402, height: 874))
    /// The face's measured engraving block: above the held point, the face's full width.
    private let block = CGRect(x: -150, y: -160, width: 330, height: 108)

    private func firstTrain() -> AlarmConfig {
        var c = AlarmConfig()
        c.hour = 6; c.minute = 43
        c.label = "First train"
        c.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
        c.touchPrint = TouchPrint(samples: [.init(x: 0.46, y: 0.42, radius: 21, t: 0), .init(x: 0.43, y: 0.424, radius: 17, t: 0.42)])
        return c
    }

    private func inPatch(_ g: FoilPatchGeometry, _ p: CGPoint) -> CGPoint { CGPoint(x: p.x + g.contact.x, y: p.y + g.contact.y) }

    // MARK: #11 the cut follows the engraving

    func testTheCutFollowsEachEngravedLinesOwnLengthNotARectangle() {
        let g = FoilPatchGeometry.of(firstTrain(), layout: layout, text: block)
        let lines = g.lineFrames
        XCTAssertGreaterThanOrEqual(lines.count, 3, "date, label and recurrence")
        let outline = g.outline
        for r in lines {
            // Every line's ink, end to end, is inside the cut.
            XCTAssertTrue(outline.contains(CGPoint(x: r.minX + 1, y: r.midY)))
            XCTAssertTrue(outline.contains(CGPoint(x: r.midX, y: r.midY)))
            XCTAssertTrue(outline.contains(CGPoint(x: r.maxX - 1, y: r.midY)))
            // And the cut stops a margin past the line's end, not at the block's edge.
            let beyond = CGPoint(x: r.maxX + FoilPatchGeometry.margin.width + 6, y: r.midY)
            if beyond.x < g.textFrame.maxX, !lines.contains(where: { $0 != r && $0.insetBy(dx: -12, dy: -6).contains(beyond) }) {
                XCTAssertFalse(outline.contains(beyond), "the cut hugs line \(r)")
            }
        }
        // The label ("First train") is far shorter than the date line: beside it, where the old
        // rectangular label reached, is uncut sheet.
        let date = lines[0], label = lines[1]
        XCTAssertLessThan(label.width, date.width - 40)
        XCTAssertFalse(outline.contains(CGPoint(x: label.maxX + 40, y: label.midY)))
        // So is the block's far corner.
        XCTAssertFalse(outline.contains(CGPoint(x: g.textFrame.maxX - 3, y: g.textFrame.maxY - 3)))
        // The lines measure as the face sets them: the date line in its own 26 pt light figures.
        let expected = ("\(g.dateLine)" as NSString).size(withAttributes: [.font: FoilPatchGeometry.dateFont]).width
        XCTAssertEqual(date.width, ceil(expected), accuracy: 1)
    }

    func testTheShoulderLeavesAlongTheSkidAndFlaresIntoTheLettering() {
        let g = FoilPatchGeometry.of(firstTrain(), layout: layout, text: block)
        guard let start = g.shoulderSpine(0), let early = g.shoulderSpine(0.06), let end = g.shoulderSpine(1) else {
            return XCTFail("the lettering stands apart from the impression: a shoulder joins them")
        }
        // It starts at the impression's own whorl centre…
        XCTAssertEqual(start.x, g.whorlOffset.dx, accuracy: 0.001)
        XCTAssertEqual(start.y, g.whorlOffset.dy, accuracy: 0.001)
        // …leaves along the recorded skid (whichever way faces the lettering), not straight at it…
        let v = CGVector(dx: early.x - start.x, dy: early.y - start.y)
        let l = hypot(v.dx, v.dy)
        let along = abs((v.dx * g.direction.dx + v.dy * g.direction.dy) / l)
        XCTAssertGreaterThan(along, 0.85)
        let straight = CGVector(dx: end.x - start.x, dy: end.y - start.y)
        let sl = hypot(straight.dx, straight.dy)
        XCTAssertLessThan((v.dx * straight.dx + v.dy * straight.dy) / (l * sl), 0.9, "no straight stalk")
        // …and flares as it reaches the line (wider at the line than at the impression, never narrowing).
        var last = g.shoulderHalfWidth(0)
        for i in 1...20 {
            let w = g.shoulderHalfWidth(CGFloat(i) / 20)
            XCTAssertGreaterThanOrEqual(w, last - 0.0001)
            last = w
        }
        XCTAssertGreaterThan(g.shoulderHalfWidth(1), g.shoulderHalfWidth(0) + 8)
        XCTAssertEqual(g.shoulderHalfWidth(0), g.across * 0.95, accuracy: 0.001, "as wide as the impression itself")
        // One piece: the whole spine lies inside the cut, ending inside a line's own outline.
        let outline = g.outline
        for i in 0...10 {
            let p = g.shoulderSpine(CGFloat(i) / 10)!
            XCTAssertTrue(outline.contains(inPatch(g, p)), "spine at \(i)/10")
        }
        XCTAssertTrue(g.lineFrames.contains { $0.insetBy(dx: -FoilPatchGeometry.margin.width - 1, dy: -FoilPatchGeometry.margin.height - 7).contains(inPatch(g, end)) })
    }

    func testRulesSoftenUnderTheLettersAndKeepFullRegisterAtTheCutEdge() {
        let g = FoilPatchGeometry.of(firstTrain(), layout: layout, text: block)
        for r in g.lineFrames {
            // At the cut edge (a margin off the ink) the rule is at full register.
            XCTAssertEqual(g.ruleWeight(at: CGPoint(x: r.minX - FoilPatchGeometry.margin.width + 0.5, y: r.midY)), 1)
            XCTAssertEqual(g.ruleWeight(at: CGPoint(x: r.maxX + FoilPatchGeometry.margin.width - 0.5, y: r.midY)), 1)
            // Across the letters it is softened.
            if r.width > FoilPatchGeometry.softRamp * 2 {
                XCTAssertEqual(g.ruleWeight(at: CGPoint(x: r.midX, y: r.midY)), FoilPatchGeometry.softRule, accuracy: 0.001)
            }
        }
        // Away from the lettering (in the impression) it is untouched.
        XCTAssertEqual(g.ruleWeight(at: g.contact), 1)
    }

    // MARK: #11 seating and acceptance

    func testSeatedThePatchItselfStandsOverItsVacancy() {
        let g = FoilPatchGeometry.of(firstTrain(), layout: layout, text: block)
        let at = CGPoint(x: 180, y: layout.y(minute: 403))
        let void = g.center(contactAt: at)
        let loose = CGPoint(x: void.x + 18, y: void.y + 64)
        // Fully seated, the patch's centre is the vacancy's: its contact lands on the impression.
        let seated = FoilPatchGeometry.piece(void: void, loose: loose, seat: 1)
        XCTAssertEqual(seated.x, void.x, accuracy: 0.0001)
        XCTAssertEqual(seated.y, void.y, accuracy: 0.0001)
        XCTAssertEqual(seated.x - g.size.width / 2 + g.contact.x, at.x, accuracy: 0.0001)
        XCTAssertEqual(seated.y - g.size.height / 2 + g.contact.y, at.y, accuracy: 0.0001)
        // Loose, it lies aside (and slightly lower); part way it travels straight home.
        let lying = FoilPatchGeometry.piece(void: void, loose: loose, seat: 0)
        XCTAssertEqual(lying.x, loose.x, accuracy: 0.0001)
        XCTAssertEqual(lying.y, loose.y + 8, accuracy: 0.0001)
        let half = FoilPatchGeometry.piece(void: void, loose: loose, seat: 0.5)
        XCTAssertEqual(half.x, (void.x + loose.x) / 2, accuracy: 0.0001)
    }

    func testTheSeatingPatchsFrameIsThePatchAloneWhateverItsCaption() {
        // The loose piece's view lays out at exactly the cut's size: the caption under it hangs in an
        // overlay and cannot move the centre `.position` places.
        let g = FoilPatchGeometry.of(firstTrain(), layout: layout, text: block)
        let host = UIHostingController(rootView: FoilPatch(geometry: g, slip: 0.4)
            .overlay(alignment: .bottom) { Text("loose · press it back").font(.foil(10)).fixedSize().offset(y: 16) })
        let fitted = host.sizeThatFits(in: CGSize(width: 2000, height: 2000))
        XCTAssertEqual(fitted.width, g.size.width, accuracy: 0.5)
        XCTAssertEqual(fitted.height, g.size.height, accuracy: 0.5)
    }

    func testUndoIsAcceptedWhenPressedAndTheLapseCannotOvertakeTheSeating() async throws {
        let defaults = UserDefaults(suiteName: "FoilRound6EraseKeyboardTests-\(UUID().uuidString)")!
        let store = AlarmStore(defaults: defaults)
        store.upsert(firstTrain())
        var bins = firstTrain()
        bins.id = UUID(); bins.label = "Bins out"; bins.weekdays = [.tuesday]
        store.upsert(bins)
        let sheet = FoilSheet(store: store)
        sheet.stage.resize(layout.size)
        let c = store.configs.first { $0.label == "First train" }!
        sheet.looseLifetime = .milliseconds(150)

        sheet.edit(c)
        sheet.erase()
        XCTAssertEqual(sheet.loose?.id, c.id)
        XCTAssertNil(store.config(id: c.id), "erased, lying loose")
        // The coincident alarm was never cut: it is still there to select.
        XCTAssertNotNil(store.config(id: bins.id))

        // Pressed: accepted at once (a second press during seating does nothing more).
        XCTAssertTrue(sheet.acceptUndo())
        XCTAssertFalse(sheet.acceptUndo())
        // The seating takes longer than the loose piece's remaining life: it must not lapse.
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(sheet.loose?.id, c.id, "still seating, not finalized")
        sheet.pressBack()
        XCTAssertNil(sheet.loose)
        XCTAssertEqual(store.config(id: c.id)?.label, "First train", "restored")
        XCTAssertFalse(sheet.undoAccepted)
    }

    func testUnpressedTheLoosePieceLapses() async throws {
        let defaults = UserDefaults(suiteName: "FoilRound6EraseKeyboardTests-\(UUID().uuidString)")!
        let store = AlarmStore(defaults: defaults)
        store.upsert(firstTrain())
        let sheet = FoilSheet(store: store)
        sheet.stage.resize(layout.size)
        let c = store.configs[0]
        sheet.looseLifetime = .milliseconds(100)
        sheet.edit(c)
        sheet.erase()
        XCTAssertNotNil(sheet.loose)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(sheet.loose, "lapsed")
        // Too late to undo.
        XCTAssertFalse(sheet.acceptUndo())
        sheet.pressBack()
        XCTAssertNil(store.config(id: c.id))
    }

    // MARK: #12 the editor above the Emergency strip

    func testWithAMorningOutstandingTheLinesStandAboveTheStripsActualTop() {
        let kb: CGFloat = 874 - FoilKeyboardFaceLayout.debugKeyboardHeight
        for anchor in stride(from: CGFloat(200), through: 860, by: 30) {
            let plain = FoilKeyboardFaceLayout(anchorY: anchor, keyboardTop: kb, safeTop: 62)
            let morning = FoilKeyboardFaceLayout(anchorY: anchor, keyboardTop: kb, safeTop: 62, emergency: true)
            // The strip's top, exactly as the sheet lays it on the keys.
            let stripTop = kb - (FoilKeyboardFaceLayout.stripKeyGap + FoilKeyboardFaceLayout.stripHeight + FoilKeyboardFaceLayout.stripTopPad)
            XCTAssertEqual(morning.stripTop, stripTop, accuracy: 0.001)
            // The last line ends above it, with a gap; without a morning it still rides just above the keys.
            XCTAssertLessThanOrEqual(morning.textBottom, stripTop - 8 + 0.001, "hold at \(anchor)")
            XCTAssertEqual(plain.textBottom, kb - 8, accuracy: 0.001)
            // Every line still fits on the face, below the header, at either hold height.
            XCTAssertGreaterThanOrEqual(morning.textTop, morning.top - 0.001)
            XCTAssertGreaterThanOrEqual(morning.top, 62 + 8)
            XCTAssertGreaterThanOrEqual(morning.textBottom - morning.textTop, FoilKeyboardFaceLayout.room)
            // The face still reaches the keys behind the strip.
            XCTAssertEqual(morning.bottom, kb)
        }
        // A high hold keeps its lip under the held point.
        let high = FoilKeyboardFaceLayout(anchorY: 200, keyboardTop: kb, safeTop: 62, emergency: true)
        XCTAssertEqual(high.top, 234)
        // A smaller phone's keyboard: the lines still clear the strip and the header.
        let small = FoilKeyboardFaceLayout(anchorY: 600, keyboardTop: 667 - 291, safeTop: 20, emergency: true)
        XCTAssertLessThanOrEqual(small.textBottom, small.stripTop - 8 + 0.001)
        XCTAssertGreaterThanOrEqual(small.top, 28)
    }
}
