import UIKit
import Vision
import XCTest
@testable import Rise

/// Review round 7, items 6 (the visible camera opening alone owns capture) and 9 (the editor's
/// underside measures to the same resolved date as `Set`).
@MainActor
final class FoilRound8CaptureCreaseTests: XCTestCase {

    // MARK: #6 a covered opening does not own capture

    func testAScannerCoveredByAPresentedSheetIsNotOnScreenThoughStillInAWindow() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        let opening = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 150))
        root.view.addSubview(opening)
        XCTAssertTrue(FoilScanner.onTop(opening), "uncovered, it owns capture")

        root.present(UIViewController(), animated: false)
        XCTAssertNotNil(opening.window, "still in a window (the old test counted that as visible)")
        XCTAssertFalse(FoilScanner.onTop(opening), "covered by a presented sheet: it must not capture")
        XCTAssertFalse(FoilCaptureOwnership.owns(hostVisible: true, onTop: FoilScanner.onTop(opening)))

        // Uncovered again once the sheet has actually gone (a dismissal completes on a later turn).
        let gone = expectation(description: "dismissed")
        root.dismiss(animated: false) { gone.fulfill() }
        wait(for: [gone], timeout: 5)
        XCTAssertTrue(FoilScanner.onTop(opening))
        opening.isHidden = true
        XCTAssertFalse(FoilScanner.onTop(opening), "hidden by its host")
        XCTAssertFalse(FoilCaptureOwnership.owns(hostVisible: false, onTop: true), "replaced or dismissed by its host")
        window.isHidden = true
    }

    // MARK: #6 bars come from one uninterrupted sighting

    func testBarsReadForOneSightingAreNotReusedWhenTheSameValueIsSeenAgain() {
        let first = FoilSymbol.Modules.bars([true, false, true, true, false, true])
        var s = FoilSighting()
        let code = FoilCode(payload: "RISE-0643", symbology: .code128)
        s.see(code)
        let asked = s.beginReading()
        XCTAssertNotNil(asked)
        XCTAssertTrue(s.store(first, asked: asked!))
        XCTAssertEqual(s.bars, first)
        // The first code leaves view; a second physical code with the same value is held up.
        s.see(nil)
        s.see(code)
        XCTAssertNil(s.bars, "the first code's bars must not stand in for the second code's")
        XCTAssertNotNil(s.beginReading(), "this sighting reads its own bars")
    }

    func testAStillFromASightingThatEndedIsNeitherDecodedNorKept() {
        var s = FoilSighting()
        let code = FoilCode(payload: "RISE-0643", symbology: .code128)
        s.see(code)
        let asked = s.beginReading()!
        // Covered (or backgrounded) while the still was being taken, then shown the same code again.
        s.revoke()
        s.see(code)
        XCTAssertFalse(s.current(asked), "checked before decoding")
        XCTAssertFalse(s.store(.bars([true, false, true]), asked: asked), "and before keeping")
        XCTAssertNil(s.bars)
    }

    func testOneStillAtATimeAndNoneOnceThisSightingsBarsAreKnown() {
        var s = FoilSighting()
        s.see(FoilCode(payload: "A", symbology: .code128))
        let a = s.beginReading()!
        XCTAssertNil(s.beginReading(), "one in flight")
        s.store(.bars([true]), asked: a)
        s.endReading(a)
        XCTAssertNil(s.beginReading(), "already known for this sighting")
    }

    // MARK: #6 setup Photo: the claim is checked before decoding and before saving

    func testASetupPhotoTakenForALayerThatHasSinceChangedIsNotSaved() {
        var photo = MissionStep(kind: .photo); photo.photoID = "ref-1"
        let steps = [MissionStep(kind: .math), photo]
        let claim = FoilCaptureOwnership.Claim(session: 3, opening: 5, layer: 1, step: photo)
        XCTAssertTrue(FoilCaptureOwnership.holds(claim, session: 3, foreground: true, opening: 5, looking: 1, steps: steps))
        // The layer was replaced by another mission while the shutter was out.
        XCTAssertFalse(FoilCaptureOwnership.holds(claim, session: 3, foreground: true, opening: 5, looking: 1,
                                                  steps: [MissionStep(kind: .math), MissionStep(kind: .walk)]))
        // The layers were reordered: index 1 now holds a different photo layer.
        var other = MissionStep(kind: .photo); other.photoID = "ref-2"
        XCTAssertFalse(FoilCaptureOwnership.holds(claim, session: 3, foreground: true, opening: 5, looking: 1, steps: [photo, other]))
        // The opening was closed or another layer turned (the opening count moved on).
        XCTAssertFalse(FoilCaptureOwnership.holds(claim, session: 3, foreground: true, opening: 6, looking: 1, steps: steps))
        XCTAssertFalse(FoilCaptureOwnership.holds(claim, session: 3, foreground: true, opening: 5, looking: nil, steps: steps))
        // Backgrounded.
        XCTAssertFalse(FoilCaptureOwnership.holds(claim, session: 3, foreground: false, opening: 5, looking: 1, steps: steps))
        XCTAssertFalse(FoilCaptureOwnership.holds(claim, session: 4, foreground: true, opening: 5, looking: 1, steps: steps))
    }

    // MARK: #6 a registered code lives on its own Scan layer

    func testRegisteringASecondScanLayerKeepsTheFirstLayersCode() {
        var c = AlarmConfig()
        c.missions = [MissionStep(kind: .scan), MissionStep(kind: .math), MissionStep(kind: .scan)]
        let kitchen = FoilCode(payload: "KITCHEN", symbology: .qr, observed: .grid([[true, false], [false, true]]))
        let bath = FoilCode(payload: "BATH", symbology: .ean8)
        c.register(kitchen, at: 0)
        c.register(bath, at: 2)
        XCTAssertEqual(c.registeredCode(at: 0)?.payload, "KITCHEN", "editing the second Scan must not replace the first")
        XCTAssertEqual(c.registeredCode(at: 0)?.observed, kitchen.observed)
        XCTAssertEqual(c.registeredCode(at: 2)?.payload, "BATH")
        // "Any code" on one layer leaves the other alone.
        c.register(nil, at: 0)
        XCTAssertNil(c.registeredCode(at: 0))
        XCTAssertEqual(c.registeredCode(at: 2)?.payload, "BATH")
        // Survives saving.
        let back = try! JSONDecoder().decode(AlarmConfig.self, from: JSONEncoder().encode(c))
        XCTAssertNil(back.registeredCode(at: 0))
        XCTAssertEqual(back.registeredCode(at: 2)?.payload, "BATH")
    }

    func testAnOlderAlarmWideCodeIsKeptByTheScanLayerNotBeingEdited() {
        var c = AlarmConfig()
        c.missions = [MissionStep(kind: .scan), MissionStep(kind: .scan)]
        c.register(FoilCode(payload: "OLD", symbology: .qr))
        XCTAssertEqual(c.registeredCode(at: 0)?.payload, "OLD")
        XCTAssertEqual(c.registeredCode(at: 1)?.payload, "OLD")
        c.register(FoilCode(payload: "NEW", symbology: .qr), at: 1)
        XCTAssertEqual(c.registeredCode(at: 0)?.payload, "OLD")
        XCTAssertEqual(c.registeredCode(at: 1)?.payload, "NEW")
    }

    // MARK: #9 the underside uses the same resolved date as Set

    func testMovingAOneOffFromFridayToSundayMeasuresThroughSundayWhileTheDraftIsOpen() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        // Thursday 3 December 2026, 22:43; a one-off set for Friday 06:43.
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 22, minute: 43))!
        var c = AlarmConfig()
        c.hour = 6; c.minute = 43; c.weekdays = []
        c.oneShotDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 6, minute: 43))
        var draft = FoilDraft(config: c, isNew: false, anchor: CGPointCodable(x: 200, y: 400), dayOffset: 1)
        XCTAssertEqual(FoilChainLayout.nightMinutes(to: draft, now: now, calendar: cal), 8 * 60)
        // Moved to Sunday in the open draft: the saved config still says Friday.
        draft.dayOffset = 3
        let sunday = 2 * 1440 + 8 * 60
        XCTAssertEqual(FoilChainLayout.nightMinutes(to: draft, now: now, calendar: cal), sunday)
        XCTAssertEqual(draft.next(now: now, calendar: cal), cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 6, minute: 43)),
                       "the date Set will save")
        // The old measurement read the draft's stale config date (Friday).
        XCTAssertNotEqual(FoilChainLayout.nightMinutes(to: draft.config, now: now, calendar: cal), sunday)
    }
}
