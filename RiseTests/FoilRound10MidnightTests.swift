import XCTest
@testable import Rise

/// Astra round 9, #5: the 23:25 impression's strokes carry across midnight from where they actually
/// arrive, along the direction they arrive with.
@MainActor
final class FoilRound10MidnightTests: XCTestCase {

    /// A dent drawn out up-right by its slip, held just above the fold (the late-night scene).
    private let band = FoilTomorrowBand(top: 745, pointsPerMinute: 0.67, dent: CGPoint(x: 170, y: 722),
                                        dentRadius: 20, dentSkid: CGVector(dx: 54, dy: -16))

    /// The direction the printed stroke through `p` runs (the field's level line), pointing down.
    private func fieldTangent(_ p: CGPoint) -> CGVector {
        let h = 0.05
        let gx = (band.phase(at: CGPoint(x: p.x + h, y: p.y)) - band.phase(at: CGPoint(x: p.x - h, y: p.y))) / (2 * h)
        let gy = (band.phase(at: CGPoint(x: p.x, y: p.y + h)) - band.phase(at: CGPoint(x: p.x, y: p.y - h))) / (2 * h)
        let g = hypot(gx, gy)
        var t = CGVector(dx: -gy / g, dy: gx / g)
        if t.dy < 0 { t = CGVector(dx: -t.dx, dy: -t.dy) }
        return t
    }

    func testEachCarriedStrokeStartsWhereAPrintedStrokeMeetsTheFold() {
        let strokes = band.strokes
        XCTAssertFalse(strokes.isEmpty, "the whorl's outer stroke reaches the fold")
        for s in strokes {
            for p in [s.left, s.right] {
                XCTAssertEqual(p.y, band.top, accuracy: 1e-9)
                let ph = band.phase(at: p)
                XCTAssertEqual(ph, Double(s.level), accuracy: 0.02, "on the printed stroke \(s.level), not beside it")
            }
        }
    }

    func testEachCarriedStrokeLeavesTheFoldAlongTheDirectionItArrivesWith() {
        for s in band.strokes {
            let (a, b, c, d) = s.curve(depth: s.reach)
            // The curve's own direction at each end...
            let outL = atan2(b.y - a.y, b.x - a.x), outR = atan2(c.y - d.y, c.x - d.x)
            // ...is the printed stroke's, measured on the field just above 24:00.
            let inL = fieldTangent(CGPoint(x: s.left.x, y: band.top - 0.3))
            let inR = fieldTangent(CGPoint(x: s.right.x, y: band.top - 0.3))
            XCTAssertEqual(outL, atan2(inL.dy, inL.dx), accuracy: 0.05, "left end of stroke \(s.level) turns at midnight")
            XCTAssertEqual(outR, atan2(inR.dy, inR.dx), accuracy: 0.05, "right end of stroke \(s.level) turns at midnight")
        }
    }

    func testTheCarriedStrokesRunBelowTheFoldAndFadeOut() {
        for s in band.strokes {
            XCTAssertGreaterThan(s.bottom, band.top, "stroke \(s.level) runs on into tomorrow")
            XCTAssertTrue(s.points().allSatisfy { $0.y >= band.top - 1e-6 }, "it stays below 24:00")
        }
    }
}
