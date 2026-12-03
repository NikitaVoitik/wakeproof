import XCTest
import Vision
@testable import Rise

/// Review round 2, items 6, 8 and 13: what the chain and the missions now guarantee.
@MainActor
final class FoilRound3Tests: XCTestCase {
    // MARK: Scan keeps the observed symbology (item 8)

    func testEAN8IsDrawnAsEAN8NotCode128() {
        guard case .bars(let b)? = FoilSymbol.modules(FoilCode(payload: "96385074", symbology: .ean8)) else { return XCTFail("no bars") }
        XCTAssertEqual(b.count, 67)
        // Start, centre and end guards.
        XCTAssertEqual(Array(b[0..<3]), [true, false, true])
        XCTAssertEqual(Array(b[31..<36]), [false, true, false, true, false])
        XCTAssertEqual(Array(b[64..<67]), [true, false, true])
        // First digit 9 in L-code: 0001011.
        XCTAssertEqual(Array(b[3..<10]), "0001011".map { $0 == "1" })
    }

    func testUPCEKeepsItsOwnGeometry() {
        guard case .bars(let b)? = FoilSymbol.modules(FoilCode(payload: "04252614", symbology: .upce)) else { return XCTFail("no bars") }
        XCTAssertEqual(b.count, 51)
        XCTAssertEqual(Array(b[45..<51]), [false, true, false, true, false, true])
    }

    func testAMalformedRetailCodeIsNotSilentlyRedrawnAsAnotherSymbology() {
        XCTAssertNil(FoilSymbol.modules(FoilCode(payload: "12AB", symbology: .ean8)))
    }

    // MARK: Setup resolves an absent reference (item 8)

    func testAPhotoLayerWithoutAReadableReferenceIsUnresolved() {
        var c = AlarmConfig()
        c.missions = [MissionStep(kind: .math), MissionStep(kind: .photo)]
        XCTAssertEqual(FoilSheet.unresolvedLayer(c, exists: { _ in true }), 1)
        c.photoID = "kitchen"
        XCTAssertNil(FoilSheet.unresolvedLayer(c, exists: { _ in true }))
        // Saved but unreadable (the file went missing): still unresolved.
        XCTAssertEqual(FoilSheet.unresolvedLayer(c, exists: { _ in false }), 1)
    }

    func testAScanLayerAcceptsAnyReadableCodeByDefault() {
        var c = AlarmConfig()
        c.missions = [MissionStep(kind: .scan)]
        // Nothing to register before sealing: any readable code wakes you.
        XCTAssertNil(FoilSheet.unresolvedLayer(c))
        XCTAssertNil(c.registeredCode)
        c.scanPayload = "96385074"
        XCTAssertNil(FoilSheet.unresolvedLayer(c))
    }

    // MARK: The chosen impression locks once it lifts (item 6)

    func testASweepIsNotALiftButARiseIs() {
        let from = CGPoint(x: 300, y: 760)
        // Sweeping sideways across the bottom row: not a lift.
        XCTAssertFalse(FoilChainLift.isLifting(from: from, to: CGPoint(x: 180, y: 754)))
        // Rising 13 pt straight up from Photo: a lift, decided before the finger reaches the row above.
        XCTAssertTrue(FoilChainLift.isLifting(from: from, to: CGPoint(x: 302, y: 747)))
    }

    // MARK: The return fold has room (item 13)

    func testFourLayersAndAThirtyMinuteFoldFitTheGap() {
        // The reserve under the last layer holds the fold's full 30-minute drop and its inscription.
        XCTAssertGreaterThanOrEqual(FoilChainView.foldReserve, 90)
    }
}
