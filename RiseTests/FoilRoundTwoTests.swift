import XCTest
@testable import Rise

/// Review round 1, items 6–14: the pure pieces behind the new surfaces.
final class FoilRoundTwoTests: XCTestCase {
    // MARK: Shake (item 11)

    func testShakeNeedsAReversalOnOneAxis() {
        var d = FoilShakeDetector()
        XCTAssertFalse(d.feed(x: 1.6, y: 0, z: 0, at: 0))
        XCTAssertFalse(d.feed(x: 1.7, y: 0, z: 0, at: 0.1), "same direction twice is not a cycle")
        XCTAssertTrue(d.feed(x: -1.5, y: 0, z: 0, at: 0.25))
    }

    func testShakeIgnoresWeakAndSlowMotion() {
        var d = FoilShakeDetector()
        XCTAssertFalse(d.feed(x: 1.0, y: 0, z: 0, at: 0))
        XCTAssertFalse(d.feed(x: -1.0, y: 0, z: 0, at: 0.1), "below threshold")
        XCTAssertFalse(d.feed(x: 1.5, y: 0, z: 0, at: 1))
        XCTAssertFalse(d.feed(x: -1.5, y: 0, z: 0, at: 2), "reversal outside the window")
    }

    func testShakeReversalMustBeOnTheSameAxis() {
        var d = FoilShakeDetector()
        XCTAssertFalse(d.feed(x: 1.5, y: 0, z: 0, at: 0))
        XCTAssertFalse(d.feed(x: 0, y: -1.5, z: 0, at: 0.2))
    }

    // MARK: Math persistence (item 11)

    func testEquationRoundTrips() {
        let e = FoilEquation(text: "7 × 8 − 9", spoken: "7 times 8 minus 9", answer: 47)
        XCTAssertEqual(FoilEquation(encoded: e.encoded), e)
        XCTAssertNil(FoilEquation(encoded: "broken"))
        XCTAssertNil(FoilEquation(encoded: "a|b|x"))
    }

    // MARK: Retail codes (item 11)

    func testEAN13Modules() throws {
        let m = try XCTUnwrap(FoilSymbol.ean13("4006381333931"))
        XCTAssertEqual(m.count, 95)
        XCTAssertEqual(Array(m.prefix(3)), [true, false, true])
        XCTAssertEqual(Array(m[45..<50]), [false, true, false, true, false])
        XCTAssertEqual(Array(m.suffix(3)), [true, false, true])
        // First left digit 0 in odd (L) parity for leading 4 (LGLLGG): 0001101.
        XCTAssertEqual(Array(m[3..<10]), [false, false, false, true, true, false, true])
    }

    func testUPCAIsEAN13WithLeadingZero() {
        XCTAssertEqual(FoilSymbol.ean13("036000291452"), FoilSymbol.ean13("0036000291452"))
        XCTAssertNil(FoilSymbol.ean13("12345"))
    }

    // MARK: Dated edge (item 7)

    func testOneOffPastTimeResolvesToTomorrow() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 23, minute: 0))!
        var c = AlarmConfig()
        c.weekdays = []
        c.hour = 6; c.minute = 43
        let draft = FoilDraft(config: c, isNew: true, anchor: CGPointCodable(x: 0, y: 0), dayOffset: 0)
        XCTAssertEqual(draft.resolvedDayOffset(now: now, calendar: cal), 1)
        c.hour = 23; c.minute = 30
        let later = FoilDraft(config: c, isNew: true, anchor: CGPointCodable(x: 0, y: 0), dayOffset: 0)
        XCTAssertEqual(later.resolvedDayOffset(now: now, calendar: cal), 0)
    }

    // MARK: Nap (item 14)

    func testNapCarriesTheSealingPress() {
        let print = TouchPrint(samples: [.init(x: 0.8, y: 0.85, radius: 20, t: 0), .init(x: 0.8, y: 0.86, radius: 22, t: 0.1)])
        var nap = FoilDefaults.nap(minutes: 25, now: Date(timeIntervalSince1970: 1_800_000_000))
        nap.touchPrint = print
        let decoded = try? JSONDecoder().decode(AlarmConfig.self, from: JSONEncoder().encode(nap))
        XCTAssertEqual(decoded?.touchPrint, print)
        XCTAssertEqual(decoded?.label, "Nap")
    }
}
