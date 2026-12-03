import SwiftUI
import UIKit
import Vision
import XCTest
@testable import Rise

/// Review round 8, items 5 (the visible camera opening alone owns a capture) and 8 (the editor
/// crease passes the actual drawn glyphs).
@MainActor
final class FoilRound9CaptureCreaseTests: XCTestCase {

    // MARK: #5 a cover revokes capture at once, not on a later poll

    func testACoveredOpeningLosesCaptureTheInstantASheetIsPresented() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        let opening = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 150))
        root.view.addSubview(opening)
        let watch = FoilCaptureWatch()
        watch.attach(opening, hostVisible: true)
        XCTAssertTrue(watch.owns)

        // No run-loop turn, no timer: Easy Scan completes in 0.3 s, a 0.4 s poll is too late.
        root.present(UIViewController(), animated: false)
        XCTAssertFalse(watch.owns, "covered this instant: not the opening that owns capture")
        XCTAssertFalse(FoilScanRelease.allowed(scanner: true, owns: watch.owns), "a covered cut releases nothing")
        root.dismiss(animated: false)
        window.isHidden = true
    }

    func testTheHostsWordRevokesCaptureAtOnceAndADetachedOpeningOwnsNothing() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        let opening = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 150))
        root.view.addSubview(opening)
        let watch = FoilCaptureWatch()
        XCTAssertFalse(watch.owns, "never attached")
        watch.attach(opening, hostVisible: true)
        XCTAssertTrue(watch.owns)
        watch.setHost(false)
        XCTAssertFalse(watch.owns, "replaced or dismissed by its host")
        watch.setHost(true)
        XCTAssertTrue(watch.owns)
        watch.detach()
        XCTAssertFalse(watch.owns, "dismantled")
        window.isHidden = true
    }

    func testTheReleaseOfAScanLayerAsksForOwnershipNow() {
        XCTAssertFalse(FoilScanRelease.allowed(scanner: true, owns: false))
        XCTAssertTrue(FoilScanRelease.allowed(scanner: true, owns: true))
        XCTAssertTrue(FoilScanRelease.allowed(scanner: false, owns: false), "the simulator's stand-in has no camera to own")
    }

    // MARK: #5 a returning opening writes under its renewed claim

    func testTheScannerReportsThroughTheHostsLatestCallback() {
        var made = 0, renewed = 0
        let c = FoilScanner.Coordinator(onValue: { _ in made += 1 }, onLate: nil, watch: FoilCaptureWatch())
        // The host was covered and came back: its claim (and so its callback) is a new one.
        c.renew(onValue: { _ in renewed += 1 }, onLate: nil)
        c.onValue(FoilCode(payload: "A", symbology: .qr))
        XCTAssertEqual(made, 0, "the callback made with the old claim must not be called")
        XCTAssertEqual(renewed, 1)
    }

    // MARK: #5 the physical sighting, not the value

    func testTwoPhysicalCodesWithTheSameValueNeverShareBars() {
        let code = FoilCode(payload: "RISE-0643", symbology: .code128)
        let first = FoilSymbol.Modules.bars([true, false, true, true, false, true])
        var s = FoilSighting()
        let one = UUID(), two = UUID()
        s.see(code, track: one)
        let asked = s.beginReading()!
        XCTAssertTrue(s.store(first, asked: asked))
        XCTAssertEqual(s.bars, first)
        // A second label with the same value replaces the first in the very next report (no frame
        // with nothing in view between them).
        s.see(code, track: two)
        XCTAssertNil(s.bars, "the first label's bars must not emboss the second")
        XCTAssertFalse(s.current(asked), "a still of the first label is void for the second")
        XCTAssertNotNil(s.beginReading(), "the second label reads its own bars")
        // The same tracked label in a later report keeps its sighting.
        let again = s.generation
        s.see(code, track: two)
        XCTAssertEqual(s.generation, again)
    }

    // MARK: #5 setup keeps looking until a linear code's bars arrive

    func testSetupRegistersALinearCodeOnlyWithItsBars() {
        let bare = FoilCode(payload: "RISE-0643", symbology: .code128)
        XCTAssertEqual(FoilScanSetup.outcome(bare, owns: true), .keepLooking, "no bars yet: the opening stays open")
        var read = bare
        read.observed = .bars([true, false, true])
        XCTAssertEqual(FoilScanSetup.outcome(read, owns: true), .register)
        XCTAssertEqual(FoilScanSetup.outcome(FoilCode(payload: "Q", symbology: .qr), owns: true), .register,
                       "a 2-D code's modules come from its decoded descriptor, not a still")
        XCTAssertEqual(FoilScanSetup.outcome(read, owns: false), .ignore, "an opening that no longer owns the camera writes nothing")
        XCTAssertEqual(FoilScanSetup.outcome(nil, owns: true), .ignore)
    }

    // MARK: #5 a disappearing Photo opening rejects an outstanding result

    func testAPhotoOpeningThatDisappearsVoidsItsOutstandingCapture() {
        var gate = FoilForegroundGate()
        FoilPhoto.opening(appeared: true, gate: &gate)
        let token = gate.session
        XCTAssertTrue(gate.accepts(token))
        // The capture is in flight when the opening goes (the mission view replaced, the cover
        // dismissed): Rise is still in the foreground.
        FoilPhoto.opening(appeared: false, gate: &gate)
        XCTAssertFalse(gate.accepts(token), "its result must not be accepted, committed or released")
        FoilPhoto.opening(appeared: true, gate: &gate)
        XCTAssertFalse(gate.accepts(token), "nor once the opening is shown again")
        XCTAssertTrue(gate.accepts(gate.session), "the new opening starts its own session")
    }

    // MARK: #8 the crease passes the glyphs a sample draws

    /// The bounding box of every inked pixel a sample draws at rest frames `ts`.
    private func inked(_ step: MissionStep, size: CGSize, ts: [Double]) -> CGRect? {
        var box: CGRect?
        for t in ts {
            let r = ImageRenderer(content: Canvas { g, s in FoilSample.draw(step, t: t, in: &g, size: s) }
                .frame(width: size.width, height: size.height))
            r.scale = 1
            guard let cg = r.cgImage else { XCTFail("render"); return nil }
            let w = cg.width, h = cg.height
            var px = [UInt8](repeating: 0, count: w * h * 4)
            let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 40 {
                let p = CGRect(x: x, y: y, width: 1, height: 1)
                box = box.map { $0.union(p) } ?? p
            } }
        }
        return box
    }

    func testTheEquationsDrawnGlyphsAreAllInsideTheCreaseKeepOut() {
        for d in Difficulty.allCases {
            for size in [CGSize(width: 300, height: 48), CGSize(width: 220, height: 40)] {
                let step = MissionStep(kind: .math, difficulty: d)
                // The question alone, then with the answer typed in part and in full.
                guard let ink = inked(step, size: size, ts: [0, 0.5, 1.0]) else { return }
                let keep = FoilSample.inkRects(step, size: size).reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -3, dy: -3)
                XCTAssertTrue(keep.contains(ink.insetBy(dx: 0.5, dy: 0.5)), "\(d) \(size): ink \(ink) outside keep-out \(keep)")
            }
        }
    }

    func testACreaseThroughTheSevenBreaksOverTheEquation() {
        let size = CGSize(width: 300, height: 48)
        let step = MissionStep(kind: .math, difficulty: .normal)   // 18 + 7 = 25
        let keep = FoilSample.inkRects(step, size: size).map { $0.insetBy(dx: -3, dy: -3) }
        guard let ink = inked(step, size: size, ts: [1.0]) else { return }
        // A vertical crease through the middle of the equation, where the 7 sits.
        let runs = FoilChainLayout.creaseRuns(from: 0, to: size.height, outside: keep) { _ in size.width / 2 }
        for r in runs {
            XCTAssertFalse(r.overlaps(ink.minY...ink.maxY), "the crease runs through the glyphs over \(r)")
        }
    }

    func testTheWalkCountsDrawnNumeralIsInsideTheCreaseKeepOut() {
        let size = CGSize(width: 300, height: 40)
        let step = MissionStep(kind: .walk, difficulty: .normal)
        let numeral = FoilSample.inkRects(step, size: size)
        XCTAssertEqual(numeral.count, 1)
        XCTAssertTrue(numeral[0].maxX > size.width - 20 && numeral[0].maxY > size.height - 12, "the step count at the lower right")
    }
}
