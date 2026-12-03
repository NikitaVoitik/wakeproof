import Vision
import XCTest
@testable import Rise

/// Review round 6, items 4 (sensing stops with the foreground; a linear code's bars come from this
/// sighting) and 8 (the person's own crease; the underside measures to the resolved occurrence).
@MainActor
final class FoilRound7ScanEditorTests: XCTestCase {

    // MARK: #4 capture sessions follow the foreground and the visible opening

    func testACaptureSessionStopsWhenRiseLeavesTheForeground() {
        var life = FoilCaptureLifecycle()
        XCTAssertEqual(life.show(true), .start, "the opening appears: the camera starts")
        XCTAssertEqual(life.setForeground(false), .stop, "locking the phone stops it, view still mounted")
        XCTAssertFalse(life.running)
        XCTAssertEqual(life.setForeground(true), .start, "back in front with the opening shown: it restarts")
    }

    func testOnlyTheOpeningStillShownRestartsOnReturn() {
        var life = FoilCaptureLifecycle()
        _ = life.show(true)
        _ = life.setForeground(false)
        // While away, that opening closed (another layer turned, or the scanner went off screen).
        XCTAssertEqual(life.show(false), .none, "already stopped")
        XCTAssertEqual(life.setForeground(true), .none, "a hidden opening is not restarted")
        XCTAssertFalse(life.running)
        XCTAssertEqual(life.setForeground(true), .none)
        XCTAssertEqual(life.show(true), .start)
        XCTAssertEqual(life.show(true), .none)
    }

    func testACaptureFromAnEarlierForegroundSessionIsVoid() {
        var gate = FoilForegroundGate()
        let token = gate.session
        gate.leave()
        gate.enter()
        XCTAssertFalse(gate.accepts(token), "taken before the phone was locked: never decoded or saved")
        XCTAssertTrue(gate.accepts(gate.session))
    }

    func testALinearCodesBarsSavedAtSetupNeverStandInForThisSighting() {
        let saved = FoilSymbol.Modules.bars([true, false, true, true, false, true, false, false, true])
        let expected = FoilCode(payload: "RISE-0643", symbology: .code128, observed: saved)
        // Seen now, its bars not yet read from this sighting's still.
        let seen = FoilCode(payload: "RISE-0643", symbology: .code128, observed: nil)
        XCTAssertNil(FoilScan.liveModules(seen: seen, expected: expected), "wait for this sighting's bars")
        // When they arrive they are the ones raised.
        let live = FoilSymbol.Modules.bars([true, true, false, true, false, true])
        var observed = seen
        observed.observed = live
        XCTAssertEqual(FoilScan.liveModules(seen: observed, expected: expected), live)
    }

    func testA2DCodesRegisteredModulesAndARetailCodesDigitsStillStandIn() {
        let grid = FoilSymbol.Modules.grid([[true, false], [false, true]])
        let qr = FoilCode(payload: "RISE", symbology: .qr, observed: grid)
        XCTAssertEqual(FoilScan.liveModules(seen: FoilCode(payload: "RISE", symbology: .qr, observed: nil), expected: qr), grid)
        // EAN-13's bars are fixed by its digits.
        let ean = FoilCode(payload: "4006381333931", symbology: .ean13, observed: nil)
        XCTAssertNotNil(FoilScan.liveModules(seen: ean, expected: nil))
    }

    // MARK: #8 the underside measures to the draft's own occurrence

    func testASundayOnlyAlarmMeasuresTheNightToSundayNotTheNext0910() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        // Thursday 3 December 2026, 22:43.
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 22, minute: 43))!
        var swim = AlarmConfig()
        swim.hour = 9; swim.minute = 10; swim.weekdays = [.sunday]
        let m = FoilChainLayout.nightMinutes(to: swim, now: now, calendar: cal)
        // Thursday 22:43 → Sunday 09:10 (the 24-hour wrap said 10 h 27 min).
        XCTAssertEqual(m, 2 * 1440 + 10 * 60 + 27)
        XCTAssertEqual(FoilChainLayout.nightLabel(m), "2 d 10 h 27 min back to tonight")
        // A dated one-shot measures to its date.
        var once = AlarmConfig()
        once.hour = 7; once.minute = 0; once.weekdays = []
        once.oneShotDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 7, minute: 0))
        XCTAssertEqual(FoilChainLayout.nightMinutes(to: once, now: now, calendar: cal), 4 * 1440 + 8 * 60 + 17)
    }

    // MARK: #8 the crease is the person's own

    func testTheCreaseFollowsEachPersonsRecordedSkidNotOneFixedLean() {
        let contact = CGPoint(x: 200, y: 430)
        func x(_ y: CGFloat, _ skid: CGVector) -> CGFloat { FoilChainLayout.creaseX(at: y, contact: contact, width: 402, skid: skid) }
        let left = CGVector(dx: -12, dy: 3), right = CGVector(dx: 14, dy: -2)
        // It leaves the contact the way each finger slid.
        XCTAssertLessThan(x(600, left), contact.x - 20)
        XCTAssertGreaterThan(x(600, right), contact.x + 20)
        // Two people's creases differ along the whole stack.
        XCTAssertGreaterThan(abs(x(200, left) - x(200, right)), 40)
        // A slide with a downward component bends the fold (it is not a straight line).
        let bent = CGVector(dx: -6, dy: 12)
        let a = x(430, bent), b = x(530, bent), c = x(630, bent)
        XCTAssertGreaterThan(abs((a + c) / 2 - b), 2, "curved, not straight")
        // A still press: a plain vertical fold.
        XCTAssertEqual(x(150, .zero), contact.x, accuracy: 0.001)
        XCTAssertEqual(x(700, .zero), contact.x, accuracy: 0.001)
    }

    func testTheCreaseEndsInTheTurnedLayersOwnSocketWithoutCrossingAnotherTool() {
        // The plate as FoilChainView lays it out at 402 pt: 3 × 3 cells, 50-pt rows, 44-pt cells.
        let width: CGFloat = 402, plateTop: CGFloat = 600, w = (width - 40) / 3
        func cell(_ i: Int) -> CGRect {
            let c = CGPoint(x: 20 + w * (CGFloat(i % 3) + 0.5), y: plateTop + 34 + 50 * (CGFloat(i / 3) + 0.5))
            return CGRect(x: c.x - (w - 8) / 2, y: c.y - 22, width: w - 8, height: 44)
        }
        let gutters = [16, 20 + w, 20 + 2 * w, width - 16]
        for target in 0..<9 {
            for nickX: CGFloat in [40, 200, 360] {
                let nick = CGPoint(x: nickX, y: plateTop + 4)
                let socket = CGPoint(x: cell(target).midX, y: cell(target).minY - 2)
                let run = FoilChainLayout.socketRun(from: nick, to: socket, laneTop: plateTop + 34, gutters: gutters)
                XCTAssertEqual(run.first, nick)
                XCTAssertEqual(run.last, socket, "ends at the turned layer's own socket")
                for (p, q) in zip(run, run.dropFirst()) {
                    // Sample each leg; no sample may sit inside any tool's cell.
                    for k in 0...40 {
                        let t = CGFloat(k) / 40
                        let s = CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t)
                        for i in 0..<9 {
                            XCTAssertFalse(cell(i).insetBy(dx: 1, dy: 1).contains(s), "crosses tool \(i) on the way to \(target)")
                        }
                    }
                }
            }
        }
    }
}
