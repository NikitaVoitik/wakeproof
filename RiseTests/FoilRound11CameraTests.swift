import UIKit
import Vision
import XCTest
@testable import Rise

/// Astra round 10, #4: the camera opening keeps ownership through the save and the visible release,
/// each photo stays with the exposure that asked for it, and a linear code's bars come only from the
/// tracked label's own footprint.
@MainActor
final class FoilRound11CameraTests: XCTestCase {

    // MARK: Setup Photo

    func testASetupPictureIsNotKeptByAnOpeningCoveredAfterTheLastTick() {
        // Lease and claim still agree (the probe has not ticked since the cover), but the opening is
        // covered at the instant of saving: nothing is saved or made the reference.
        XCTAssertFalse(FoilSetupCapture.mayKeep(claimOpening: 3, lease: 3, owns: true, uncovered: false),
                       "covered at the save: not this opening's picture")
        XCTAssertTrue(FoilSetupCapture.mayKeep(claimOpening: 3, lease: 3, owns: true, uncovered: true))
        XCTAssertFalse(FoilSetupCapture.mayKeep(claimOpening: 2, lease: 3, owns: true, uncovered: true), "lease revoked")
    }

    func testCoveringTheSetupOpeningStopsTheCameraAndUncoveringRestartsIt() {
        var life = FoilCaptureLifecycle()
        XCTAssertEqual(life.show(true), .start)
        XCTAssertEqual(life.setCovered(true), .stop, "a covered opening does not keep the camera running")
        XCTAssertFalse(life.running)
        XCTAssertEqual(life.setCovered(false), .start, "shown again, it looks out again")
        XCTAssertEqual(life.show(false), .stop)
    }

    func testEachPhotoReachesOnlyTheExposureThatAskedForIt() {
        var ledger = FoilExposureLedger()
        var first: [UIImage?] = [], second: [UIImage?] = []
        ledger.request(1) { first.append($0) }
        // A second exposure starts before the first reports.
        ledger.request(2) { second.append($0) }
        let a = UIImage(), b = UIImage()
        ledger.deliver(1)?(a)
        XCTAssertEqual(first.count, 1, "the first photo reaches the first exposure")
        XCTAssertTrue(first.first! === a)
        XCTAssertTrue(second.isEmpty, "the first image never reaches the second exposure's callback")
        ledger.deliver(2)?(b)
        XCTAssertEqual(second.count, 1)
        XCTAssertTrue(second.first! === b)
        XCTAssertNil(ledger.deliver(1), "delivered once")
    }

    // MARK: Morning Photo: a committed match finishes once, on uncover

    func testACommittedMatchCoveredDuringAlignmentWaitsInsteadOfQuitting() {
        // The cover ended the capture's foreground session, so the token no longer passes.
        let d = FoilPhotoRun.decide(.align, committed: true, gateAccepts: false, dismissed: false, foreground: true, uncovered: false)
        XCTAssertEqual(d, .wait, "covered after the commit: pause, do not give up the release")
    }

    func testUncoveringACommittedMatchCarriesOnToItsRelease() {
        // Uncovered again: a new foreground session, so the old token still fails, but the match is recorded.
        for step in [FoilPhoto.AfterRegistration.align, .announce, .release] {
            XCTAssertEqual(FoilPhotoRun.decide(step, committed: true, gateAccepts: false, dismissed: false, foreground: true, uncovered: true),
                           .release, "\(step) goes ahead on uncover")
        }
        // Dismissed instead, nothing more happens; before the commit a lost session still voids the match.
        XCTAssertEqual(FoilPhotoRun.decide(.release, committed: true, gateAccepts: false, dismissed: true, foreground: true, uncovered: false), .abandon)
        XCTAssertEqual(FoilPhotoRun.decide(.commit, committed: false, gateAccepts: false, dismissed: false, foreground: true, uncovered: true), .abandon)
    }

    func testNoRegisteredHapticBehindACover() {
        XCTAssertEqual(FoilPhotoRun.decide(.announce, committed: true, gateAccepts: true, dismissed: false, foreground: true, uncovered: false),
                       .wait, "the announcement (and its haptic) waits until the opening is seen")
    }

    func testACommittedLayerIsNotAskedForItsPhotoAgain() {
        // Covered between the commit and "Registered": the frame stays, the camera does not restart,
        // and a touch does not sample again.
        XCTAssertFalse(FoilPhotoRun.clearsFrameOnCover(registered: false, committed: true))
        XCTAssertFalse(FoilPhotoRun.restartsCamera(frozen: false, registered: false, committed: true),
                       "uncovering a committed layer does not look for the photo again")
        XCTAssertFalse(FoilPhotoRun.maySample(registered: false, committed: true))
        // A layer still looking for its match behaves as before.
        XCTAssertTrue(FoilPhotoRun.restartsCamera(frozen: false, registered: false, committed: false))
        XCTAssertTrue(FoilPhotoRun.maySample(registered: false, committed: false))
    }

    // MARK: Linear Scan: the tracked label's footprint, uniquely

    /// A narrow linear label's footprint centred at x (fractions of the still), mid-height.
    private func narrow(_ x: CGFloat) -> CGRect { CGRect(x: x - 0.04, y: 0.45, width: 0.08, height: 0.1) }

    func testANeighbourBesideTheTrackedLabelIsNeverTakenForIt() {
        // Two narrow Code 128 labels with the same value: tracked at 50% of the width, its neighbour
        // at 62%, same height. The still decodes only the neighbour.
        let neighbour = FoilStillMatch.Candidate(payload: "SHELF-07", symbology: .code128, bounds: narrow(0.62))
        XCTAssertNil(FoilStillMatch.pick([neighbour], payload: "SHELF-07", symbology: .code128, footprint: narrow(0.50)),
                     "the tracked label is not identified in this still: keep looking")
        // When the still does decode the tracked label, its own bars are taken.
        let tracked = FoilStillMatch.Candidate(payload: "SHELF-07", symbology: .code128, bounds: narrow(0.505))
        XCTAssertEqual(FoilStillMatch.pick([neighbour, tracked], payload: "SHELF-07", symbology: .code128, footprint: narrow(0.50)), 1)
        // The footprint is the label's four corners mapped into the still the opening aspect-fills.
        let r = FoilStillMatch.stillRect([CGPoint(x: 100, y: 50), CGPoint(x: 200, y: 50), CGPoint(x: 200, y: 100), CGPoint(x: 100, y: 100)],
                                         view: CGSize(width: 300, height: 150), still: CGSize(width: 1000, height: 2000))!
        XCTAssertEqual(r.minX, 1.0 / 3, accuracy: 1e-6)
        XCTAssertEqual(r.maxX, 2.0 / 3, accuracy: 1e-6)
        XCTAssertEqual(r.minY, 0.375 + 0.25 / 3, accuracy: 1e-6)
    }
}
