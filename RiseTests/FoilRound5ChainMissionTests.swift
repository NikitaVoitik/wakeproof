import XCTest
import Vision
@testable import Rise

/// Review round 4, items 6, 8 and 9: the mission editor inside the slit, what the camera verified,
/// and Hold's broad target. The pure decisions behind them, checked directly.
@MainActor
final class FoilRound5ChainMissionTests: XCTestCase {

    // MARK: #6 the turned layer, sized to its content

    func testTheTurnedLayerIsSizedToItsWorkingContentNotTheRoomLeft() {
        let walk = FoilChainLayout.turnedHeight(.walk, stop: 1)
        let math = FoilChainLayout.turnedHeight(.math, stop: 1)
        let photo = FoilChainLayout.turnedHeight(.photo, stop: 1)
        // Content decides: a camera opening needs more than an equation, which needs no form.
        XCTAssertLessThan(math, photo)
        XCTAssertLessThan(walk, FoilChainLayout.maxActive)
        // With plenty of room, three layers leave the rest as the distance between the faces.
        let slabs = FoilChainLayout.slabs(count: 3, active: 2, top: 150, bottom: 620, activeHeight: walk)
        XCTAssertEqual(slabs[2].height, walk, accuracy: 0.001)
        // Round 5: tonight's face rests at its limit; the room between is the ruled underside.
        let evening = FoilChainLayout.eveningEdge(limit: 680)
        XCTAssertEqual(evening, 680)
        XCTAssertFalse(FoilChainLayout.underside(from: slabs.last!.bottom, to: evening, minutes: 480).isEmpty)
        // With too little room it never takes more than there is.
        let tight = FoilChainLayout.slabs(count: 4, active: 0, top: 150, bottom: 300, activeHeight: photo)
        XCTAssertLessThanOrEqual(tight[0].height, 300 - 150 - 3 * (FoilChainLayout.lip - FoilChainLayout.overlap) + 0.001)
    }

    func testEachStopPushesTheTurnedEdgeDeeper() {
        let depths = (0..<3).map(FoilChainLayout.stopDepth)
        XCTAssertEqual(depths, [0, FoilChainLayout.stopStep, FoilChainLayout.stopStep * 2])
        let edges = (0..<3).map { stop -> CGFloat in
            FoilChainLayout.slabs(count: 2, active: 1, top: 150, bottom: 620,
                                  activeHeight: FoilChainLayout.turnedHeight(.math, stop: stop)).last!.bottom
        }
        XCTAssertLessThan(edges[0], edges[1])
        XCTAssertLessThan(edges[1], edges[2])
        XCTAssertEqual(edges[2] - edges[0], FoilChainLayout.stopStep * 2, accuracy: 0.001)
    }

    func testTheToolingPlateTakesTouchesOnlyOnItself() {
        let size = CGSize(width: 402, height: 874)
        XCTAssertTrue(FoilChainLayout.plateHit(CGPoint(x: 200, y: 700), plateTop: 640, size: size))
        XCTAssertFalse(FoilChainLayout.plateHit(CGPoint(x: 200, y: 600), plateTop: 640, size: size), "the gap above keeps its touches")
        let area = FoilPlateArea(plateTop: 640).path(in: CGRect(origin: .zero, size: size))
        XCTAssertFalse(area.contains(CGPoint(x: 200, y: 300)))
        XCTAssertTrue(area.contains(CGPoint(x: 200, y: 800)))
    }

    func testTheCreaseRunsThroughBothFacesButNeverThroughWords() {
        let words = [CGRect(x: 24, y: 80, width: 250, height: 40), CGRect(x: 128, y: 700, width: 250, height: 22)]
        // A vertical crease at x = 200 crosses both inscriptions' bands.
        let runs = FoilChainLayout.creaseRuns(from: 60, to: 760, avoidingAll: words) { _ in 200 }
        XCTAssertGreaterThan(runs.count, 1)
        for r in runs {
            for w in words { XCTAssertFalse(r.overlaps(w.minY + 1...w.maxY - 1), "\(r) crosses \(w)") }
        }
        XCTAssertEqual(runs.first?.lowerBound, 60)
        XCTAssertEqual(runs.last?.upperBound, 760)
    }

    // MARK: #8 Photo: only a measured registration

    func testAFailedMeasurementIsNeverRegistered() {
        XCTAssertEqual(FoilPhotoFrame.registration(nil), .unmeasured, "no measurement is not zero displacement")
        XCTAssertEqual(FoilPhotoFrame.registration(CGSize(width: 0.4, height: 0)), .unmeasured, "beyond what the opening can show")
        XCTAssertEqual(FoilPhotoFrame.registration(CGSize(width: CGFloat.nan, height: 0)), .unmeasured)
        XCTAssertEqual(FoilPhotoFrame.registration(.zero), .registered(.zero), "a measured zero is a registration")
        XCTAssertEqual(FoilPhotoFrame.registration(CGSize(width: 0.05, height: -0.03)), .registered(CGSize(width: 0.05, height: -0.03)))
    }

    func testTheContourShowsNoCropBorder() async throws {
        // A flat image has no edges of its own: its contour must be empty right up to the crop's edge.
        let flat = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 380)).image { ctx in
            UIColor(white: 0.12, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 380))
        }
        let up = try XCTUnwrap(FoilPhotoFrame.upright(flat))
        let crop = try XCTUnwrap(FoilPhotoFrame.crop(up, toAspect: 350 / 380))
        guard let contour = await FoilPhotoFrame.contour(crop), let cg = contour.cgImage else { return }
        XCTAssertLessThan(Self.maxAlpha(cg, band: 6), 0.05, "the crop's border drew an edge")
    }

    func testTheStandInsSquareAndDiskBothShowAnEdge() async throws {
        let up = try XCTUnwrap(FoilPhotoFrame.upright(FoilPhoto.standIn()))
        let crop = try XCTUnwrap(FoilPhotoFrame.crop(up, toAspect: 350 / 380))
        guard let contour = await FoilPhotoFrame.contour(crop), let cg = contour.cgImage else { return }
        // The square's left side (x ≈ 40 of 300 points, y 60…130) and the disk's left side (x ≈ 90, y ≈ 215).
        let k = CGFloat(up.width) / 300
        let cropTop = CGFloat(up.height - crop.height) / 2
        func alphaNear(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
            Self.maxAlpha(cg, in: CGRect(x: (x - 6) * k, y: (y - 6) * k - cropTop, width: 12 * k, height: 12 * k))
        }
        XCTAssertGreaterThan(alphaNear(40, 95), 0.2, "the square has a visible registered edge")
        XCTAssertGreaterThan(alphaNear(90, 215), 0.2, "the disk has a visible registered edge")
    }

    private static func alphas(_ cg: CGImage) -> [UInt8] {
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    private static func maxAlpha(_ cg: CGImage, band: Int) -> CGFloat {
        let w = cg.width, h = cg.height, a = alphas(cg)
        var m: UInt8 = 0
        for y in 0..<h { for x in 0..<w where x < band || y < band || x >= w - band || y >= h - band { m = max(m, a[(y * w + x) * 4 + 3]) } }
        return CGFloat(m) / 255
    }

    private static func maxAlpha(_ cg: CGImage, in r: CGRect) -> CGFloat {
        let w = cg.width, h = cg.height, a = alphas(cg)
        var m: UInt8 = 0
        for y in max(Int(r.minY), 0)..<min(Int(r.maxY), h) {
            for x in max(Int(r.minX), 0)..<min(Int(r.maxX), w) { m = max(m, a[(y * w + x) * 4 + 3]) }
        }
        return CGFloat(m) / 255
    }

    // MARK: #8 Scan: late callbacks, foreground, fresh dwell

    private func code(_ p: String = "A") -> FoilCode { FoilCode(payload: p, symbology: .qr) }

    func testALateReadingNeverStartsADwellAndIsDiscardedOnceTheCodeLeft() {
        var d = FoilScanDwell(hold: 2, expected: nil)
        let t0 = Date()
        // Nothing in view: a late still result is discarded.
        XCTAssertFalse(d.refine(code()))
        XCTAssertNil(d.since)
        // In view, then refined: the dwell keeps its start.
        d.see(code(), at: t0)
        var refined = code()
        refined.observed = .bars([true, false, true])
        XCTAssertTrue(d.refine(refined))
        XCTAssertEqual(d.since, t0)
        XCTAssertEqual(d.current?.observed, .bars([true, false, true]))
        // The code leaves: its late reading is discarded and starts nothing.
        d.see(nil, at: t0.addingTimeInterval(1))
        XCTAssertFalse(d.refine(refined))
        XCTAssertNil(d.since)
        // Another code is in view: the first one's late reading does not apply to it.
        d.see(code("B"), at: t0.addingTimeInterval(1.2))
        XCTAssertFalse(d.refine(refined))
        XCTAssertEqual(d.current?.payload, "B")
        // The scanner side: a still asked before the view changed is not delivered.
        XCTAssertTrue(FoilScanDwell.stillCurrent(asked: 3, now: 3, inView: "A", payload: "A"))
        XCTAssertFalse(FoilScanDwell.stillCurrent(asked: 3, now: 4, inView: "A", payload: "A"), "left and came back")
        XCTAssertFalse(FoilScanDwell.stillCurrent(asked: 3, now: 3, inView: nil, payload: "A"))
    }

    func testLeavingTheForegroundRequiresAFreshContinuousDwell() {
        var d = FoilScanDwell(hold: 2, expected: nil)
        let t0 = Date()
        d.see(code(), at: t0)
        XCTAssertTrue(d.complete(at: t0.addingTimeInterval(2.1)))
        // Rise leaves the foreground just before release.
        d.interrupt()
        XCTAssertFalse(d.complete(at: t0.addingTimeInterval(2.2)))
        // Callbacks while away count for nothing.
        d.see(code(), at: t0.addingTimeInterval(2.3))
        XCTAssertNil(d.since)
        XCTAssertFalse(d.refine(code()))
        XCTAssertEqual(d.progress(at: t0.addingTimeInterval(5)), 0)
        // Back in front: the dwell starts over from the next sighting, in full.
        d.resume()
        d.see(code(), at: t0.addingTimeInterval(10))
        XCTAssertFalse(d.complete(at: t0.addingTimeInterval(11.9)))
        XCTAssertTrue(d.complete(at: t0.addingTimeInterval(12.1)))
    }

    func testBothStandInsAreObservedCodesWithTheirOwnGeometry() throws {
        let qr = try XCTUnwrap(FoilCode.standIn(kind: "qr"))
        guard case .grid = try XCTUnwrap(qr.observed) else { return XCTFail("a QR shows squares") }
        let bars = try XCTUnwrap(FoilCode.standIn(kind: "bars"))
        guard case .bars(let b) = try XCTUnwrap(bars.observed) else { return XCTFail("a linear code shows bars") }
        XCTAssertGreaterThan(b.count, 40)
        XCTAssertNotEqual(bars.symbology, .qr)
    }

    // MARK: #9 Hold

    func testHoldIsOneSurfaceThatFollowsTheThumbWithNoSecondRipple() {
        let hollow = CGPoint(x: 201, y: 400)
        let thumb = CGPoint(x: 150, y: 450)
        let skid = [FoilHoldSurface.Point(at: CGPoint(x: 230, y: 360), radius: 20), FoilHoldSurface.Point(at: CGPoint(x: 220, y: 366), radius: 17)]
        let open = FoilHoldSurface.bumps(closing: 0, hollow: hollow, thumb: thumb, skid: skid)
        let held = FoilHoldSurface.bumps(closing: 0.7, hollow: hollow, thumb: thumb, skid: skid)
        // The same number of elements: pressing adds no ripple of its own.
        XCTAssertEqual(open.count, held.count)
        // One broad hollow, its floor drawn toward the thumb as the faces close.
        let broad = held.filter { $0.radius >= FoilHold.hollowRadius }
        XCTAssertEqual(broad.count, 1)
        XCTAssertEqual(open[0].center, hollow)
        XCTAssertLessThan(hypot(broad[0].center.x - thumb.x, broad[0].center.y - thumb.y), hypot(hollow.x - thumb.x, hollow.y - thumb.y))
        // Last night's skid carried toward the thumb.
        let pts = FoilHoldSurface.skidPoints(closing: 0.7, thumb: thumb, skid: skid)
        XCTAssertLessThan(hypot(pts.last!.at.x - thumb.x, pts.last!.at.y - thumb.y), hypot(skid.last!.at.x - thumb.x, skid.last!.at.y - thumb.y))
        // Released: it springs back to the same resting surface.
        XCTAssertEqual(FoilHoldSurface.bumps(closing: 0, hollow: hollow, thumb: thumb, skid: skid), open)
    }

    func testTheHollowsNearLipCatchesTheLightAcrossSeveralGraduations() {
        let r = FoilHold.hollowRadius
        let c = CGPoint(x: 200, y: 400)
        let bumps = FoilHoldSurface.bumps(closing: 0, hollow: c, thumb: c, skid: [])
        // The near lip (below the centre) is lit; the centre, the far lip and the room around stay dark.
        XCTAssertGreaterThan(FoilField.lipLight(c.x, c.y + r * 0.96, bumps: bumps), 0.5)
        XCTAssertLessThan(FoilField.lipLight(c.x, c.y, bumps: bumps), 0.01, "no bore at the centre")
        XCTAssertLessThan(FoilField.lipLight(c.x, c.y - r * 0.96, bumps: bumps), 0.01)
        XCTAssertLessThan(FoilField.lipLight(c.x, c.y + r * 1.6, bumps: bumps), 0.01, "the room stays dark")
        // Lit over a band several graduations deep, along a broad arc of the lip.
        let pitch = FoilField.sheetPitch
        let lit = stride(from: c.y + r * 0.6, through: c.y + r * 1.3, by: pitch).filter { FoilField.lipLight(c.x, $0, bumps: bumps) > 0.2 }
        XCTAssertGreaterThanOrEqual(lit.count, 3)
        XCTAssertGreaterThan(FoilField.lipLight(c.x + r * 0.6, c.y + r * 0.77, bumps: bumps), 0.3)
    }
}
