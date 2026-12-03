import XCTest
@testable import Rise

/// The feel pass: the tuning panel's defaults and reset, and the threshold rules it scales.
@MainActor
final class FoilTuningTests: XCTestCase {
    private var suite: UserDefaults!
    private var saved: UserDefaults!

    override func setUp() {
        super.setUp()
        saved = FoilTuning.store
        suite = UserDefaults(suiteName: "FoilTuningTests")
        suite.removePersistentDomain(forName: "FoilTuningTests")
        FoilTuning.store = suite
    }

    override func tearDown() {
        FoilTuning.store = saved
        suite.removePersistentDomain(forName: "FoilTuningTests")
        super.tearDown()
    }

    func testEverySliderStartsAtOneAndTheMeterOff() {
        for k in FoilTuning.Key.allCases where k != .meter { XCTAssertEqual(FoilTuning.value(k), 1, "\(k)") }
        XCTAssertFalse(FoilTuning.meterOn)
        for f in FoilTuning.Family.allCases { XCTAssertEqual(FoilTuning.sensitivity(f), 1, "\(f)") }
        XCTAssertEqual(FoilTuning.duration(0.55), 0.55)
        XCTAssertEqual(FoilTuning.intensity(0.38), 0.38, accuracy: 1e-6)
    }

    func testResetReturnsEverySliderToOne() {
        FoilTuning.set(.overall, 1.6)
        FoilTuning.set(.roll, 0.7)
        FoilTuning.set(.animation, 2)
        FoilTuning.set(.haptics, 0)
        FoilTuning.set(.meter, 1)
        XCTAssertTrue(FoilTuning.meterOn)
        XCTAssertEqual(FoilTuning.sensitivity(.roll), 1.6 * 0.7, accuracy: 1e-9)
        FoilTuning.reset()
        for k in FoilTuning.Key.allCases where k != .meter { XCTAssertEqual(FoilTuning.value(k), 1, "\(k)") }
        XCTAssertFalse(FoilTuning.meterOn)
    }

    func testSlidersAreClampedAndScaleTheirOwnFamilyOnly() {
        FoilTuning.set(.sheet, 9)
        XCTAssertEqual(FoilTuning.value(.sheet), 2)
        FoilTuning.set(.haptics, -1)
        XCTAssertEqual(FoilTuning.value(.haptics), 0)
        XCTAssertEqual(FoilTuning.intensity(0.9), 0)
        XCTAssertEqual(FoilTuning.sensitivity(.roll), 1)
        // Twice as sensitive: half the travel, half the slop, half the hold.
        XCTAssertEqual(FoilTuning.travel(FoilTuning.scrubToRoll, .sheet), FoilTuning.scrubToRoll / 2)
        XCTAssertEqual(FoilTuning.slop(FoilTuning.tapSlop, .sheet), FoilTuning.tapSlop / 2)
        FoilTuning.set(.animation, 2)
        XCTAssertEqual(FoilTuning.duration(0.6), 0.3, accuracy: 1e-9)
    }

    /// The whole roll fits a comfortable second-finger movement from the dated edge.
    func testTheFullRollFitsAThumbMovement() {
        XCTAssertLessThanOrEqual(FoilTuning.travel(FoilTuning.rollSpan, .roll), 200)
        XCTAssertGreaterThanOrEqual(FoilTuning.slop(FoilTuning.ridgeSlop, .hold), 14, "a thumb rolling on its pad still holds")
        XCTAssertGreaterThan(FoilTuning.slop(FoilTuning.plantSlop, .roll), FoilTuning.slop(FoilTuning.holdSlop, .hold))
    }

    func testAFlickDecidesARollByItsDirection() {
        // Barely started, flicked inward: opens. Nearly open, flicked back: closes.
        XCTAssertTrue(FoilTuning.releaseOpens(progress: 0.1, threshold: 0.4, velocity: 900, family: .roll))
        XCTAssertFalse(FoilTuning.releaseOpens(progress: 0.9, threshold: 0.4, velocity: -900, family: .roll))
        // Slow releases go by progress, as before.
        XCTAssertTrue(FoilTuning.releaseOpens(progress: 0.5, threshold: 0.4, velocity: 100, family: .roll))
        XCTAssertFalse(FoilTuning.releaseOpens(progress: 0.3, threshold: 0.4, velocity: -100, family: .roll))
    }

    func testANapDetentHoldsItsMinuteOnTheBoundary() {
        // Shown minute 3 (9…12 pt): resting at 12.5 pt (just past the boundary) keeps 3.
        XCTAssertEqual(FoilTuning.detent(12.5, step: 3, current: 3, band: FoilTuning.napHysteresis), 3)
        XCTAssertEqual(FoilTuning.detent(8.5, step: 3, current: 3, band: FoilTuning.napHysteresis), 3)
        // Clearly past it: the next minute.
        XCTAssertEqual(FoilTuning.detent(13.5, step: 3, current: 3, band: FoilTuning.napHysteresis), 4)
        XCTAssertEqual(FoilTuning.detent(7, step: 3, current: 3, band: FoilTuning.napHysteresis), 2)
        XCTAssertEqual(FoilTuning.detent(12.5, step: 3, current: nil, band: FoilTuning.napHysteresis), 4)
    }

    func testAFastHourSweepCoversADayInOneMovementASlowOneStaysFine() {
        XCTAssertEqual(FoilTuning.hourPoints(speed: 100), 40, "a deliberate pace keeps 40 pt an hour")
        XCTAssertEqual(FoilTuning.hourPoints(speed: 2000), 40 / 3, accuracy: 1e-9)
        XCTAssertLessThan(12 * FoilTuning.hourPoints(speed: 2000), 200, "half a day in one sweep")
    }

    func testReleaseVelocityFromTheLastSamples() {
        let v = FoilTuning.velocity([(CGPoint(x: 0, y: 0), 0), (CGPoint(x: 10, y: 0), 0.5), (CGPoint(x: 40, y: 5), 0.55)])
        XCTAssertEqual(v.dx, 600, accuracy: 1)
        XCTAssertEqual(v.dy, 100, accuracy: 1)
        XCTAssertEqual(FoilTuning.velocity([(CGPoint(x: 0, y: 0), 0)]), .zero)
    }

    /// Critically damped: a precision settle arrives without passing its target.
    func testTheSheetSettlesWithoutOvershoot() {
        let stage = FoilStage()
        stage.settle(response: 0.5) { $0.turn = 1 }
        var peak = 0.0
        for _ in 0..<120 { stage.advance(1.0 / 60); peak = max(peak, stage.pose.turn) }
        XCTAssertLessThanOrEqual(peak, 1.0 + 1e-6)
        XCTAssertEqual(stage.pose.turn, 1, accuracy: 0.002)
    }

    func testFrameStatsCountFramesOverBudget() {
        let s = FoilFrameMeter.stats([1.0 / 60, 1.0 / 60, 2.0 / 60, 1.0 / 60], budget: 1.5 / 60)
        XCTAssertEqual(s.count, 4)
        XCTAssertEqual(s.over, 1)
        XCTAssertEqual(s.mean, 1.25 / 60, accuracy: 1e-9)
        XCTAssertEqual(FoilFrameMeter.stats([], budget: 1).text, "—")
    }

    func testTheShakeThresholdFollowsTheMissionsSlider() {
        XCTAssertEqual(FoilShakeDetector().threshold, 1.3, accuracy: 1e-9)
        FoilTuning.set(.missions, 2)
        XCTAssertEqual(FoilShakeDetector().threshold, 0.65, accuracy: 1e-9)
    }
}
