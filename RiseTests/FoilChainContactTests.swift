import XCTest
import Vision
@testable import Rise

/// Review round 3, items 6, 7, 8 and 13: the chain inside the contact, Photo registration, Scan's
/// observed modules and dwell, the Hold surface, the ruled field and the endpoints' clearances.
@MainActor
final class FoilChainContactTests: XCTestCase {
    // MARK: Item 6 · the chain's composition

    func testLipsOverlapByTwelvePointsAndTheTurnedLayerTakesTheRest() {
        let top: CGFloat = 159, bottom: CGFloat = 472
        for n in 1...4 {
            for a in 0..<n {
                let s = FoilChainLayout.slabs(count: n, active: a, top: top, bottom: bottom)
                XCTAssertEqual(s.count, n)
                for i in 0..<(n - 1) {
                    let overlap = s[i].bottom - s[i + 1].top
                    XCTAssertGreaterThanOrEqual(overlap, 8, "n \(n) a \(a) i \(i)")
                    XCTAssertLessThanOrEqual(overlap, 16, "n \(n) a \(a) i \(i)")
                }
                XCTAssertGreaterThanOrEqual(s[a].height, FoilChainLayout.minActive)
                XCTAssertLessThanOrEqual(s.last!.bottom, bottom + 0.5, "n \(n) a \(a)")
                for i in 0..<n where i != a { XCTAssertEqual(s[i].height, FoilChainLayout.lip) }
            }
        }
    }

    func testALayerLookingOutHasRoomForItsFeedAndControls() {
        let s = FoilChainLayout.slabs(count: 4, active: 1, top: 159, bottom: 472, looking: true)
        XCTAssertGreaterThanOrEqual(s[1].height, FoilChainLayout.minLooking)
    }

    func testInsertionOpensRoomOnceAtItsPoint() {
        let rest = FoilChainLayout.slabs(count: 3, active: 0, top: 159, bottom: 472)
        let i = FoilChainLayout.insertion(at: rest[0].bottom - 4, slabs: rest, top: 159)
        XCTAssertEqual(i, 1)
        let open = FoilChainLayout.slabs(count: 3, active: 0, top: 159, bottom: 472, insertion: 1)
        // Layers after the insertion point move down by exactly the room (the turned layer gave it up).
        XCTAssertEqual(open[2].top - open[1].bottom, rest[2].top - rest[1].bottom, accuracy: 0.01)
        XCTAssertEqual(open[1].top - open[0].bottom, rest[1].top - rest[0].bottom + FoilChainLayout.room, accuracy: 0.01)
        XCTAssertLessThanOrEqual(open.last!.bottom, 472 + 0.5)
    }

    func testTheCreaseRunsOffAxisThroughBothFaces() {
        let contact = CGPoint(x: 160, y: 430)
        // A recorded slide down-left: the crease leaves along it.
        let skid = CGVector(dx: -9, dy: 4)
        let atTop = FoilChainLayout.creaseX(at: 159, contact: contact, width: 402, skid: skid)
        let atBottom = FoilChainLayout.creaseX(at: 568, contact: contact, width: 402, skid: skid)
        XCTAssertEqual(FoilChainLayout.creaseX(at: 430, contact: contact, width: 402, skid: skid), 160)
        XCTAssertGreaterThan(abs(atTop - atBottom), 60)
        XCTAssert((30...372).contains(atTop) && (30...372).contains(atBottom))
    }

    func testTheCreaseBreaksWhereItWouldCrossTheFoldCaption() {
        let contact = CGPoint(x: 160, y: 430)
        let x: (CGFloat) -> CGFloat = { FoilChainLayout.creaseX(at: $0, contact: contact, width: 402) }
        let caption = CGRect(x: 100, y: 470, width: 240, height: 32)
        let runs = FoilChainLayout.creaseRuns(from: 141, to: 582, avoiding: caption, x: x)
        XCTAssertEqual(runs.count, 2)
        XCTAssertLessThanOrEqual(runs[0].upperBound, caption.minY)
        XCTAssertGreaterThanOrEqual(runs[1].lowerBound, caption.maxY)
        // A caption the crease doesn't reach leaves it whole.
        XCTAssertEqual(FoilChainLayout.creaseRuns(from: 141, to: 582, avoiding: CGRect(x: 300, y: 470, width: 60, height: 32), x: x), [141...582])
    }

    func testAWalkStretchIsMeasuredFromTheCountAtTouchDown() {
        // Every 4 pt is one step, however many updates the drag delivers on the way.
        XCTAssertEqual(FoilChainWalk.steps(base: 25, dragged: 4), 26)
        XCTAssertEqual(FoilChainWalk.steps(base: 25, dragged: 40), 35)
        XCTAssertEqual(FoilChainWalk.steps(base: 25, dragged: -8), 23)
        var shown = 25
        for dx in stride(from: 0.0, through: 40.0, by: 1.0) { shown = FoilChainWalk.steps(base: 25, dragged: CGFloat(dx)) }
        XCTAssertEqual(shown, 35)
        XCTAssertEqual(FoilChainWalk.steps(base: 6, dragged: -400), FoilSpec.walkRange.lowerBound)
    }

    // MARK: Item 13 · endpoints

    func testTheReturnFoldsCaptionStaysClearOfItsStrokeAtEveryLength() {
        let caption = CGSize(width: 244, height: 32)
        for layers in 1...4 {
            let s = FoilChainLayout.slabs(count: layers, active: 0, top: 159, bottom: 568 - FoilReturnFold.reserve)
            let exit = s.last!.bottom
            for m in [0, 3, 8, 15, 30] {
                let g = FoilReturnFold.geometry(exitY: exit, rightEdge: 372, pulled: FoilWakeCheck.distance(forMinutes: m), caption: caption)
                XCTAssertFalse(g.caption.intersects(g.curl), "\(layers) layers, \(m) min")
                XCTAssertGreaterThanOrEqual(g.caption.minX, 0, "\(layers) layers, \(m) min")
                XCTAssertGreaterThan(g.caption.minY, exit, "\(layers) layers, \(m) min")
                XCTAssertLessThanOrEqual(g.caption.maxY, exit + FoilReturnFold.reserve, "\(layers) layers, \(m) min")
                // Attached once, at the final layer's rendered edge.
                XCTAssertEqual(g.start.y, exit)
            }
        }
    }

    func testTheBackupSummaryStaysInsideTheStrip() {
        // Strip from the held point (170) to the rail's margin (344); the last impression at 340.
        let c = FoilBackupStrip.summaryCenter(end: 356, width: 132, from: 170, to: 344)
        XCTAssertLessThanOrEqual(c + 66, 344)
        XCTAssertGreaterThanOrEqual(c - 66, 170)
        // Leftward strips too.
        let l = FoilBackupStrip.summaryCenter(end: 10, width: 120, from: 300, to: 18)
        XCTAssertGreaterThanOrEqual(l - 60, 18)
        // Where it already fits, it stays under the last impression.
        XCTAssertEqual(FoilBackupStrip.summaryCenter(end: 250, width: 100, from: 170, to: 344), 250)
    }

    // MARK: Item 7 · Photo registration in one coordinate system

    func testTheStandInFixtureRegistersBothShapes() async throws {
        let aspect: CGFloat = 362.0 / 380.0
        let ref = try XCTUnwrap(FoilPhotoFrame.crop(XCTUnwrap(FoilPhotoFrame.upright(FoilPhoto.standIn())), toAspect: aspect))
        let frame = try XCTUnwrap(FoilPhotoFrame.crop(XCTUnwrap(FoilPhotoFrame.upright(FoilPhoto.standIn(dx: 14, dy: -10))), toAspect: aspect))
        XCTAssertEqual(CGFloat(ref.width) / CGFloat(ref.height), aspect, accuracy: 0.01)
        let measured = await FoilPhotoFrame.offset(reference: ref, frame: frame)
        let shift = try XCTUnwrap(measured)
        // The stand-in moved its disk and square 14 pt right and 10 pt up, in a 300-wide crop.
        let unit = CGFloat(ref.width) / 300
        XCTAssertEqual(shift.width * CGFloat(ref.width), 14 * unit, accuracy: 2 * unit)
        XCTAssertEqual(shift.height * CGFloat(ref.height), -10 * unit, accuracy: 2 * unit)
    }

    func testAnImageIsMadeUprightBeforeAnythingReadsIt() throws {
        let base = try XCTUnwrap(FoilPhoto.standIn().cgImage)
        let turned = UIImage(cgImage: base, scale: 1, orientation: .right)
        let up = try XCTUnwrap(FoilPhotoFrame.upright(turned, maxSide: 4000))
        XCTAssertEqual(up.width, base.height)
        XCTAssertEqual(up.height, base.width)
    }

    // MARK: Item 7 · Scan: observed modules, any code, dwell

    func testModulesRoundTripTheirEncoding() {
        let g = FoilSymbol.Modules.grid([[true, false, true], [false, true, false]])
        XCTAssertEqual(FoilSymbol.Modules(encoded: g.encoded), g)
        let b = FoilSymbol.Modules.bars([true, true, false, true])
        XCTAssertEqual(FoilSymbol.Modules(encoded: b.encoded), b)
        var c = AlarmConfig()
        c.register(FoilCode(payload: "X", symbology: .qr, observed: g))
        XCTAssertEqual(c.registeredCode?.observed, g)
        c.register(nil)
        XCTAssertNil(c.registeredCode)
        XCTAssertNil(c.scanModules)
    }

    func testBarsAreReadFromTheObservedProfileNotRegenerated() throws {
        // The EAN-8 symbol as a camera might see it: 3.4 px per module, soft, with light margins.
        let truth = try XCTUnwrap(FoilSymbol.ean8("96385074"))
        var lum: [UInt8] = Array(repeating: 230, count: 30)
        var x = 0.0
        var i = 0
        while i < truth.count {
            let next = x + 3.4
            let n = Int(next.rounded()) - Int(x.rounded())
            lum += Array(repeating: truth[i] ? 25 : 225, count: n)
            x = next
            i += 1
        }
        lum += Array(repeating: 230, count: 30)
        XCTAssertEqual(FoilSymbol.bars(fromLuminance: lum), truth)
    }

    func testACodeWithNoObservedGeometryIsNotRedrawnAsAnotherSymbology() {
        XCTAssertNil(FoilSymbol.modules(FoilCode(payload: "HELLO", symbology: .code39)))
        XCTAssertNil(FoilSymbol.modules(FoilCode(payload: "HELLO", symbology: .qr)))
    }

    func testTheStandInIsObservedNotReencoded() throws {
        let code = try XCTUnwrap(FoilCode.standIn())
        guard case .grid(let rows)? = code.observed else { return XCTFail("no observed grid") }
        // A QR symbol: square, at least version 1, its three finder patterns' corners dark.
        XCTAssertEqual(rows.count, rows.first?.count)
        XCTAssertGreaterThanOrEqual(rows.count, 21)
        let n = rows.count
        XCTAssertTrue(rows[0][0] && rows[0][n - 1] && rows[n - 1][0])
        XCTAssertTrue(rows[0][0..<7].allSatisfy { $0 })
    }

    func testTheDwellStartsOverWhenTheCodeLeavesOrRiseLosesTheForeground() {
        var d = FoilScanDwell(hold: 0.8, expected: nil)
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        let code = FoilCode(payload: "ANY", symbology: .qr)
        d.see(code, at: t0)
        XCTAssertEqual(d.progress(at: t0.addingTimeInterval(0.4)), 0.5, accuracy: 1e-9)
        // More of its geometry read: the same code, the dwell continues.
        d.see(FoilCode(payload: "ANY", symbology: .qr, observed: .bars([true])), at: t0.addingTimeInterval(0.5))
        XCTAssertEqual(d.progress(at: t0.addingTimeInterval(0.6)), 0.75, accuracy: 1e-9)
        // Out of view: back to nothing, and it starts over when it returns.
        d.see(nil, at: t0.addingTimeInterval(0.7))
        XCTAssertEqual(d.progress(at: t0.addingTimeInterval(0.75)), 0)
        d.see(code, at: t0.addingTimeInterval(1.0))
        XCTAssertEqual(d.progress(at: t0.addingTimeInterval(1.4)), 0.5, accuracy: 1e-9)
        // Rise leaves the foreground: the same.
        d.interrupt()
        XCTAssertEqual(d.progress(at: t0.addingTimeInterval(1.6)), 0)
        // Any readable code by default; a required one rejects others.
        var r = FoilScanDwell(hold: 0.8, expected: "KITCHEN")
        r.see(code, at: t0)
        XCTAssertTrue(r.wrong)
        XCTAssertEqual(r.progress(at: t0.addingTimeInterval(1)), 0)
        r.see(FoilCode(payload: "KITCHEN", symbology: .ean8), at: t0)
        XCTAssertFalse(r.wrong)
        XCTAssertEqual(r.progress(at: t0.addingTimeInterval(1)), 1)
    }

    // MARK: Item 8 · one continuous surface

    func testTheSkidIsDrawnTowardTheThumbAndSpringsBackWithTheSameSurface() {
        let skid = [FoilHoldSurface.Point(at: CGPoint(x: 230, y: 300), radius: 20), FoilHoldSurface.Point(at: CGPoint(x: 220, y: 306), radius: 17)]
        let thumb = CGPoint(x: 150, y: 380)   // off-centre, anywhere inside the hollow
        XCTAssertEqual(FoilHoldSurface.skidPoints(closing: 0, thumb: thumb, skid: skid), skid)
        let closed = FoilHoldSurface.skidPoints(closing: 1, thumb: thumb, skid: skid)
        XCTAssertEqual(closed.last!.at, thumb)
        // Its shape travels whole: the first sample keeps its offset from the end.
        XCTAssertEqual(closed[0].at.x - closed[1].at.x, 10, accuracy: 1e-9)
        // No separate symbol: every element is a deformation of the one field, none with an outline.
        let bumps = FoilHoldSurface.bumps(closing: 0.55, hollow: CGPoint(x: 201, y: 340), thumb: thumb, skid: skid)
        XCTAssertTrue(bumps.allSatisfy { !$0.rim && $0.height < 0 })
    }

    func testTheFieldsGraduationsAreTheSheetsOwnLinesAtTheStagesAngle() {
        var pose = FoilPose()
        pose.anchor = CGPoint(x: 200, y: 450)
        pose.anchorZ = -32
        pose.turn = -0.42
        pose.pitch = -0.3
        pose.scale = 1.12
        let ruling = FoilRuling(pose: pose, layout: FoilLayout(size: CGSize(width: 402, height: 874)))
        let origin = CGPoint(x: 40, y: 300)
        let lines = FoilField.graduations(size: CGSize(width: 320, height: 300), ruling: ruling, origin: origin)
        XCTAssertGreaterThan(lines.count, 20)
        var oblique = 0
        for line in lines {
            // Every point of a polyline lies on one sheet graduation.
            let ys = line.compactMap { p in ruling.sheet(CGPoint(x: p.x + origin.x, y: p.y + origin.y))?.y }
            XCTAssertEqual(ys.count, line.count)
            XCTAssertLessThan((ys.max() ?? 0) - (ys.min() ?? 0), 0.05)
            let k = ((ys[0] + 44) / FoilField.sheetPitch)
            XCTAssertEqual(k, k.rounded(), accuracy: 0.001)
            if abs(line.last!.y - line.first!.y) > 4 { oblique += 1 }
        }
        // At this pose the lines on the glass are not horizontal: they follow the sheet behind.
        XCTAssertGreaterThan(oblique, lines.count / 2)
        // Flat: horizontal, in phase with the sheet (00:00 at −44).
        let flat = FoilField.graduations(size: CGSize(width: 100, height: 60), ruling: FoilRuling(), origin: CGPoint(x: 0, y: 100))
        for line in flat { XCTAssertEqual(line.first!.y, line.last!.y, accuracy: 1e-6) }
    }
}
