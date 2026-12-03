import XCTest
import SwiftUI
@testable import Rise

/// Review round 4, items 10 and 12: the erase patch cut from what the face shows, one perforation
/// crossing for drawing and deleting, the clock placed below every header line, and the keyboard
/// face never shorter than its lines.
@MainActor
final class FoilEraseKeyboardTests: XCTestCase {
    private let layout = FoilLayout(size: CGSize(width: 402, height: 874))

    private func firstTrain() -> AlarmConfig {
        var c = AlarmConfig()
        c.hour = 6; c.minute = 43
        c.label = "First train"
        c.weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
        c.touchPrint = TouchPrint(samples: [.init(x: 0.46, y: 0.42, radius: 21, t: 0), .init(x: 0.43, y: 0.424, radius: 17, t: 0.42)])
        return c
    }

    // MARK: #10

    func testThePatchCarriesTheFacesLinesAtTheirPlaceJoinedToTheImpression() {
        let c = firstTrain()
        // The face's engraving block as measured: above the held point, full face width.
        let text = CGRect(x: -150, y: -160, width: 330, height: 108)
        let g = FoilPatchGeometry.of(c, layout: layout, text: text)
        XCTAssertTrue(g.dateLine.hasSuffix("06:43"))
        XCTAssertEqual(g.label, "First train")
        XCTAssertEqual(g.recurrence, FoilText.schedule(c, now: Date()))
        // The block sits where it stood relative to the impression.
        XCTAssertEqual(g.textFrame.minX - g.contact.x, text.minX, accuracy: 0.001)
        XCTAssertEqual(g.textFrame.minY - g.contact.y, text.minY, accuracy: 0.001)
        // Wide enough for its longest line (round 5: the cut follows the lines, not the block).
        XCTAssertGreaterThanOrEqual(g.size.width, (g.lines.map(\.width).max() ?? 0) + FoilPatchGeometry.margin.width * 2)
        // One piece: the impression, the block and the foil between them are all inside the cut.
        let outline = g.outline
        XCTAssertTrue(outline.contains(g.contact))
        for r in g.lineFrames { XCTAssertTrue(outline.contains(CGPoint(x: r.midX, y: r.midY))) }
        // The shoulder joins them (round 5: flared from the skid, not a straight stalk).
        let mid = g.shoulderSpine(0.5)!
        XCTAssertTrue(outline.contains(CGPoint(x: mid.x + g.contact.x, y: mid.y + g.contact.y)), "the shoulder joins them")
    }

    func testSeatedThePatchsRulesAreExactlyTheSheetsTenMinuteRules() {
        let c = firstTrain()
        let g = FoilPatchGeometry.of(c, layout: layout, text: CGRect(x: -150, y: -160, width: 330, height: 108))
        // The vacancy is the impression's resting place, so pressed back its contact is there.
        let at = CGPoint(x: 180, y: layout.y(minute: 403))
        let center = g.center(contactAt: at)
        XCTAssertEqual(center.x - g.size.width / 2 + g.contact.x, at.x, accuracy: 0.001)
        XCTAssertEqual(center.y - g.size.height / 2 + g.contact.y, at.y, accuracy: 0.001)
        let ys = g.ruleYs(contactY: at.y)
        XCTAssertGreaterThan(ys.count, 5)
        for y in ys {
            // Every rule lands on a whole ten minutes of the sheet.
            let minute = (y - layout.y(minute: 0)) / layout.pointsPerMinute
            XCTAssertEqual(minute / 10, (minute / 10).rounded(), accuracy: 0.001, "rule at \(y) is minute \(minute)")
        }
        XCTAssertTrue(ys.contains { abs($0 - layout.y(minute: 410)) < 0.001 }, "06:50's rule")
        // Loose, they have slipped off by half a spacing.
        let loose = g.ruleYs(contactY: at.y, slip: 1)
        XCTAssertFalse(loose.contains { abs($0 - layout.y(minute: 410)) < 0.5 })
    }

    func testOnePerforationCrossingDecidesBothTheDetachmentAndTheDeletion() {
        let lineY: CGFloat = 790
        // The overlay draws "come away" and deletes on release from this one test of the impression's
        // position; just short of the line neither happens, just past it both do.
        XCTAssertFalse(FoilPerforation.crossed(contactY: 789.9, lineY: lineY))
        XCTAssertTrue(FoilPerforation.crossed(contactY: 790.1, lineY: lineY))
        // The old deletion threshold (85% of the travel) is no longer a separate, earlier cut.
        let anchorY: CGFloat = 400
        let earlier = anchorY + (lineY - anchorY) * 0.85
        XCTAssertFalse(FoilPerforation.crossed(contactY: earlier, lineY: lineY))
    }

    // MARK: #12

    func testTheClockIsPlacedBelowEveryHeaderLine() {
        for access in [false, true] {
            for signing in [false, true] {
                let h = FoilHeaderLayout(safeTop: 62, access: access, signing: signing)
                // The digits' ink starts below the lowest line, with a gap.
                XCTAssertGreaterThanOrEqual(h.inkTop, h.linesBottom + FoilHeaderLayout.gap - 0.001, "access \(access) signing \(signing)")
                // Each line has its own row.
                if let a = h.accessY { XCTAssertGreaterThanOrEqual(a - h.dateY, FoilHeaderLayout.pitch) }
                if let s = h.signingY { XCTAssertGreaterThanOrEqual(s - (h.accessY ?? h.dateY), FoilHeaderLayout.pitch) }
                // Never above where it always sat.
                XCTAssertGreaterThanOrEqual(h.clockTop, 62 + 14)
            }
        }
        // Ringing unavailable plus the signing reminder: three rows reserved above the digits.
        let both = FoilHeaderLayout(safeTop: 62, access: true, signing: true)
        XCTAssertGreaterThanOrEqual(both.inkTop - both.dateY,
                                    FoilHeaderLayout.pitch * 2 + FoilHeaderLayout.signingHeight / 2 + FoilHeaderLayout.gap)
    }

    func testTheKeyboardFaceIsNeverShorterThanItsLinesFromAHighOrALowHold() {
        let kb: CGFloat = 874 - 336
        // High: from the lip under the held point all the way down to the keys.
        let high = FoilKeyboardFaceLayout(anchorY: 260, keyboardTop: kb, safeTop: 62)
        XCTAssertEqual(high.top, 260 + 34)
        XCTAssertEqual(high.bottom, kb)
        // Low: the keyboard covers the held point; the face still rises as far as its lines need.
        for y in stride(from: CGFloat(300), through: 860, by: 40) {
            let f = FoilKeyboardFaceLayout(anchorY: y, keyboardTop: kb, safeTop: 62)
            XCTAssertGreaterThanOrEqual(f.height, FoilKeyboardFaceLayout.room, "hold at \(y)")
            XCTAssertEqual(f.bottom, kb)
            XCTAssertGreaterThanOrEqual(f.textTop, f.top, "the lines sit on the face")
            XCTAssertLessThanOrEqual(f.textBottom, kb, "and above the keys")
        }
    }
}
