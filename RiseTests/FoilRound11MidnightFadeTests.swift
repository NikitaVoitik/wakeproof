import SwiftUI
import XCTest
@testable import Rise

/// Astra round 10, #5: the 23:25 stroke carried across midnight keeps the arriving stroke's contrast at
/// 24:00 and loses it over the distance it travels; its U never brightens below the fold. Sampled on the
/// rendered foil (only APIs that existed before the fix, so reverting it fails an assertion).
@MainActor
final class FoilRound11MidnightFadeTests: XCTestCase {

    private let band = FoilTomorrowBand(top: 745, pointsPerMinute: 0.67, dent: CGPoint(x: 170, y: 722),
                                        dentRadius: 20, dentSkid: CGVector(dx: 54, dy: -16))
    private let scale: CGFloat = 2

    /// The rendered band's luminance (0…255), row-major at `scale`.
    private func render() throws -> (lum: [Double], w: Int, h: Int) {
        let size = CGSize(width: 402, height: 874)
        let r = ImageRenderer(content: FoilTomorrowFoil(band: band).frame(width: size.width, height: size.height))
        r.scale = scale
        let cg = try XCTUnwrap(r.cgImage)
        let w = cg.width, h = cg.height
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = try XCTUnwrap(ctx.data).bindMemory(to: UInt8.self, capacity: w * h * 4)
        var lum = [Double](repeating: 0, count: w * h)
        for i in 0..<(w * h) { lum[i] = 0.3 * Double(p[i * 4]) + 0.6 * Double(p[i * 4 + 1]) + 0.1 * Double(p[i * 4 + 2]) }
        return (lum, w, h)
    }

    /// How far the stroke stands above the foil at a point on it: brightest pixel within half a point
    /// (kept below the 24:00 crease), less the plain foil of the same row 12 pt aside.
    private func contrast(at p: CGPoint, in img: (lum: [Double], w: Int, h: Int)) -> Double {
        let cx = Int(p.x * scale), cy = Int(p.y * scale), k = 1
        let below = Int(((band.top + 1.5) * scale).rounded(.up))
        var peak = 0.0
        for y in max(cy - k, below)...max(min(cy + k, img.h - 1), below) {
            for x in max(cx - k, 0)...min(cx + k, img.w - 1) { peak = max(peak, img.lum[y * img.w + x]) }
        }
        let bx = min(cx + Int(12 * scale), img.w - 1)
        return peak - img.lum[cy * img.w + bx]
    }

    func testTheCarriedStrokeArrivesAtTheStrokesContrastAndFadesOverItsOwnTravel() throws {
        let img = try render()
        let s = try XCTUnwrap(band.strokes.last)
        let pts = s.points(64)
        // A point a little way below the fold on each half, then on toward the bottom of the U.
        let leftNear = pts[6], rightNear = pts[58], mid = pts[32]
        let quarter = pts[16]
        let cL = contrast(at: leftNear, in: img), cR = contrast(at: rightNear, in: img)
        let cQ = contrast(at: quarter, in: img), cM = contrast(at: mid, in: img)
        // At 24:00 it reads like the arriving stroke: about 12/255 over the foil, not a bright line.
        XCTAssertGreaterThan(cL, 4, "the stroke arrives visibly on the left")
        XCTAssertGreaterThan(cR, 4, "and on the right")
        XCTAssertLessThan(cL, 20, "no brighter than the arriving stroke (left)")
        XCTAssertLessThan(cR, 20, "no brighter than the arriving stroke (right)")
        // It loses contrast as it travels: the bottom of the U is nearly gone.
        XCTAssertLessThan(cQ, cL, "fading along its travel")
        XCTAssertLessThan(cM, max(cL, cR) * 0.35, "the U's bottom has faded into tomorrow's foil")
    }
}
