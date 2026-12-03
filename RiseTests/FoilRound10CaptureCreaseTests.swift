import SwiftUI
import UIKit
import Vision
import XCTest
@testable import Rise

/// Review round 9, items 4 (the visible camera opening owns capture through save and release, and a
/// linear code's bars are taken from the tracked code's position) and 8 (the editor crease stays out
/// of the live lettering during the difficulty drag and while typing).
@MainActor
final class FoilRound10CaptureCreaseTests: XCTestCase {

    private func window() -> (UIWindow, UIViewController, UIView) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        let opening = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 150))
        root.view.addSubview(opening)
        return (window, root, opening)
    }

    // MARK: #4 setup Photo: closing or dismissing the opening voids its outstanding capture

    func testDismissingTheSetupOpeningVoidsTheCaptureStillInFlight() {
        // The chain is dismissed while the camera is still taking the picture: nothing else about
        // the opening changes (same session, same layer looking, same step), only its lease.
        let step = MissionStep(kind: .photo)
        let lease = FoilOpeningLease()
        let claim = FoilCaptureOwnership.Claim(session: 1, opening: lease.generation, layer: 0, step: step)
        XCTAssertTrue(FoilCaptureOwnership.holds(claim, session: 1, foreground: true, opening: lease.generation, looking: 0, steps: [step]))
        lease.revoke()  // onDisappear (or a cover, or the opening closed)
        XCTAssertFalse(FoilCaptureOwnership.holds(claim, session: 1, foreground: true, opening: lease.generation, looking: 0, steps: [step]),
                       "a capture finishing after its opening was dismissed must not replace the reference")
    }

    func testTheLeaseIsAReferenceSoADismissedChainStillAnswers() {
        // The capture's completion holds the lease itself, not a copy of a counter in view state.
        let lease = FoilOpeningLease()
        let held = lease
        let before = held.generation
        lease.revoke()
        XCTAssertNotEqual(held.generation, before)
    }

    // MARK: #4 release: asked again immediately before releasing

    func testACoveredOpeningWaitsAndADismissedOneReleasesNothing() {
        XCTAssertEqual(FoilReleaseGate.decide(dismissed: false, foreground: true, uncovered: true), .release)
        XCTAssertEqual(FoilReleaseGate.decide(dismissed: false, foreground: true, uncovered: false), .wait,
                       "covered during the pause: wait to be shown again")
        XCTAssertEqual(FoilReleaseGate.decide(dismissed: false, foreground: false, uncovered: true), .wait)
        XCTAssertEqual(FoilReleaseGate.decide(dismissed: true, foreground: true, uncovered: true), .abandon)
    }

    func testTheWatchSeesACoverAndADismissalThisInstant() {
        let (w, root, opening) = window()
        let watch = FoilCaptureWatch()
        watch.attach(opening, hostVisible: false)  // a finished Scan: its camera stopped, its cut still shown
        XCTAssertTrue(watch.uncovered, "a finished opening may still be released while it is shown")
        XCTAssertFalse(watch.dismissed)
        root.present(UIViewController(), animated: false)
        XCTAssertFalse(watch.uncovered, "covered this instant")
        root.dismiss(animated: false)
        // UIKit takes the presentation off on a later turn of the run loop.
        let until = Date().addingTimeInterval(2)
        while root.presentedViewController != nil, Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(watch.uncovered, "shown again once nothing is over it")
        watch.detach()
        XCTAssertTrue(watch.dismissed)
        XCTAssertFalse(watch.uncovered)
        w.isHidden = true
    }

    func testAReleaseDuringACoverWaitsUntilTheOpeningIsShownAgain() async {
        let (w, root, opening) = window()
        let watch = FoilCaptureWatch()
        watch.attach(opening, hostVisible: true)
        root.present(UIViewController(), animated: false)
        var released = false
        let t = Task { @MainActor in released = await watch.awaitRelease() }
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(released, "covered: the layer must not be released")
        watch.detach()  // dismissed while covered
        await t.value
        XCTAssertFalse(released, "dismissed while covered: released nothing")
        root.dismiss(animated: false)
        w.isHidden = true
    }

    // MARK: #4 linear Scan: the bars at the tracked code's position

    /// A label's footprint as fractions of the still, centred at (x, y).
    private func label(_ x: CGFloat, _ y: CGFloat, w: CGFloat = 0.2, h: CGFloat = 0.1) -> CGRect {
        CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
    }

    func testALinearStillTakesTheBarsAtTheTrackedPositionNotTheFirstMatch() {
        // Two shelf labels with the same value side by side; the tracked one is on the right.
        let left = FoilStillMatch.Candidate(payload: "4006381333931", symbology: .ean13, bounds: label(0.25, 0.5))
        let right = FoilStillMatch.Candidate(payload: "4006381333931", symbology: .ean13, bounds: label(0.75, 0.5))
        let i = FoilStillMatch.pick([left, right], payload: "4006381333931", symbology: .ean13, footprint: label(0.74, 0.51))
        XCTAssertEqual(i, 1, "the neighbour's bars must never be taken for the tracked code")
    }

    func testAnAmbiguousOrFarStillTakesNoBars() {
        let a = FoilStillMatch.Candidate(payload: "X", symbology: .code128, bounds: label(0.48, 0.5))
        let b = FoilStillMatch.Candidate(payload: "X", symbology: .code128, bounds: label(0.52, 0.5))
        XCTAssertNil(FoilStillMatch.pick([a, b], payload: "X", symbology: .code128, footprint: label(0.5, 0.5)), "both on it: ambiguous")
        XCTAssertNil(FoilStillMatch.pick([a], payload: "X", symbology: .code128, footprint: label(0.85, 0.1)), "nowhere near the tracked code")
        XCTAssertNil(FoilStillMatch.pick([a], payload: "Y", symbology: .code128, footprint: label(0.48, 0.5)), "another value")
    }

    func testTheOpeningMapsOntoTheStillItAspectFills() {
        // A wide opening showing the middle band of a tall still.
        let still = CGSize(width: 1000, height: 2000)
        let view = CGSize(width: 300, height: 150)
        let c = FoilStillMatch.stillPoint(CGPoint(x: 150, y: 75), view: view, still: still)!
        XCTAssertEqual(c.x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(c.y, 0.5, accuracy: 1e-6)
        let tr = FoilStillMatch.stillPoint(CGPoint(x: 300, y: 0), view: view, still: still)!
        XCTAssertEqual(tr.x, 1, accuracy: 1e-6)
        XCTAssertEqual(tr.y, 0.375, accuracy: 1e-6, "only 500 of 2000 rows show, centred")
    }

    // MARK: #8 the crease stays out of the live lettering

    func testASampleSwappedInMidDragKeepsItsGlyphsProtected() {
        // While the difficulty is dragged the opening shows a live sample made on the fly; it must
        // report its glyphs as keep-out like the resting one does.
        XCTAssertTrue(FoilSample(step: MissionStep(kind: .math)).guardsInk,
                      "a sample guards its lettering unless it is told it lies outside any crease")
    }

    func testTheLiveEquationAtEveryDifficultyIsInsideItsKeepOut() {
        let size = CGSize(width: 300, height: 60)
        for d in Difficulty.allCases {
            var s = MissionStep(kind: .math); s.difficulty = d
            let r = FoilSample.inkRects(s, size: size)
            XCTAssertEqual(r.count, 1)
            XCTAssertGreaterThan(r[0].width, 40, "the equation is protected at \(d)")
        }
    }

    func testThePhraseBeingTypedIsProtectedAsItGrows() {
        let size = CGSize(width: 280, height: 30)
        let short = FoilCreasePhrase.ink("Up", font: 12, inset: 6, size: size)
        let long = FoilCreasePhrase.ink("Good morning, I am awake", font: 12, inset: 6, size: size)
        XCTAssertEqual(short.minX, 6)
        XCTAssertGreaterThan(long.width, short.width * 3, "the keep-out follows the typed words")
        XCTAssertLessThanOrEqual(long.maxX, size.width - 6 + 0.001)
        XCTAssertTrue(long.minY >= 0 && long.maxY <= size.height)
        let empty = FoilCreasePhrase.ink("", font: 12, inset: 6, size: size)
        XCTAssertGreaterThan(empty.width, 20, "the placeholder is protected too")
    }
}
