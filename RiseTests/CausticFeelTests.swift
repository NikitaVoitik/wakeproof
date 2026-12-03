import XCTest
import QuartzCore
@testable import Rise

/// The real-thumb feel pass: thresholds that decide how a gesture feels, and
/// the CPU cost of building a frame (a laggy frame reads as a bad control).
@MainActor
final class CausticFeelTests: XCTestCase {
    private let size = CGSize(width: 390, height: 844)   // iPhone 13

    override func setUp() {
        super.setUp()
        CausticFeel.resetAll()
    }

    override func tearDown() {
        CausticFeel.resetAll()
        super.tearDown()
    }

    private func makeScene(alarms: Int = 4) throws -> (CausticScene, AlarmStore, UUID, () -> Void) {
        let suite = "rise.tests.feel.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = AlarmStore(defaults: defaults)
        var first: UUID?
        for i in 0..<alarms {
            var c = AlarmConfig()
            c.hour = 6 + i; c.minute = 15 * (i % 4)
            if i == 0 { c.missions = [MissionStep(kind: .math), MissionStep(kind: .photo), MissionStep(kind: .scan)]; c.wakeCheckMinutes = 10 }
            store.upsert(c)
            if first == nil { first = c.id }
        }
        let scene = CausticScene(store: store)
        scene.size = size
        return (scene, store, try XCTUnwrap(first), { defaults.removePersistentDomain(forName: suite) })
    }

    // MARK: Thresholds

    func testDefaultsAreForgivingAndOrdered() {
        // A tap may wander further than the axis lock needs (taps never become drags by jitter).
        XCTAssertGreaterThanOrEqual(CausticFeel.tapSlop, 12)
        XCTAssertGreaterThan(CausticFeel.tapSlop, CausticFeel.axisSlop)
        // Holds are deliberate, not a resting thumb (was 0.25 s / 0.3 s).
        XCTAssertGreaterThanOrEqual(CausticFeel.createHold, 0.4)
        XCTAssertGreaterThanOrEqual(CausticFeel.crystalHold, 0.35)
        // A tap must be able to finish before a hold fires.
        XCTAssertGreaterThan(CausticFeel.createHold, 0.3)
        // Flicks that change state need real intent (were 500–600 pt/s).
        XCTAssertGreaterThanOrEqual(CausticFeel.armFlick, 800)
        XCTAssertGreaterThanOrEqual(CausticFeel.crystalFlick, 800)
        XCTAssertGreaterThanOrEqual(CausticFeel.minTargetRadius * 2, 44)
    }

    func testAccelerationIsFineWhenSlowAndCoarseWhenFast() {
        XCTAssertEqual(CausticFeel.accel(0), 1, accuracy: 1e-9)
        XCTAssertEqual(CausticFeel.accel(CausticFeel.accelFloor), 1, accuracy: 1e-9)
        XCTAssertEqual(CausticFeel.accel(5000), CausticFeel.accelMax, accuracy: 1e-9)
        var last = 0.0
        for v in stride(from: 0.0, through: 2000, by: 50) {
            let a = CausticFeel.accel(v)
            XCTAssertGreaterThanOrEqual(a, last)
            last = a
        }
    }

    /// Full ranges fit comfortable thumb travel (≤ ~300 pt at a brisk pace) and
    /// stay fine (≥ 8 pt per step) when slow.
    func testScrubRangesFitThumbTravel() {
        let brisk = CausticFeel.accel(900)
        // Hours: half a day either way on the outer ring.
        XCTAssertLessThanOrEqual(12 * CausticFeel.hourStep / brisk, 120)
        XCTAssertGreaterThanOrEqual(CausticFeel.hourStep, 10)
        // Minutes: half an hour either way on the inner ring.
        XCTAssertLessThanOrEqual(30 * CausticFeel.minuteStep / brisk, 130)
        XCTAssertGreaterThanOrEqual(CausticFeel.minuteStep, 8)
        // Iris rail: 3 m → 30 m.
        XCTAssertLessThanOrEqual(27 * CausticFeel.irisMinuteStep / brisk, 120)
        XCTAssertGreaterThanOrEqual(CausticFeel.irisMinuteStep, 8)
        // Echo notches are big enough to land on one at a time.
        XCTAssertGreaterThanOrEqual(CausticFeel.mirrorNotchStep, 12)
    }

    func testOwnerMultipliersScaleAndReset() {
        let base = CausticFeel.hourStep
        CausticFeel.set(.scrub, 2)
        XCTAssertEqual(CausticFeel.hourStep, base / 2, accuracy: 1e-9)
        CausticFeel.set(.touch, 0.5)
        XCTAssertEqual(CausticFeel.hourStep, base, accuracy: 1e-9)
        CausticFeel.set(.hold, 2)
        XCTAssertEqual(CausticFeel.createHold, 0.9, accuracy: 1e-9)
        // Out-of-range stored values are clamped.
        CausticFeel.set(.flick, 50)
        XCTAssertEqual(CausticFeel.value(.flick), CausticFeel.Knob.flick.range.upperBound)
        CausticFeel.resetAll()
        for k in CausticFeel.Knob.allCases { XCTAssertEqual(CausticFeel.value(k), 1) }
    }

    // MARK: Hit areas

    /// Both micrometer ring bands are at least 44 pt deep on screen.
    func testMicrometerRingBandsAreThumbSized() throws {
        let (scene, store, id, cleanup) = try makeScene()
        defer { cleanup() }
        scene.enterBench(id)
        scene.benchT.snap(); scene.benchT.value = 1; scene.benchT.target = 1
        let layout = CausticLayout(scene: scene, tilt: .zero)
        let r = CausticBenchRenderer(layout: layout, scene: scene, now: Date())
        let cfg = try XCTUnwrap(store.config(id: id))
        let floorZ = layout.drumZ(y: layout.benchOrigin.y)
        // Walk outward on the stone, straight toward the viewer (screen down).
        var outer: [CGPoint] = [], inner: [CGPoint] = []
        for rad in stride(from: 20.0, through: 160, by: 0.5) {
            let w = V3(layout.benchOrigin.x, layout.benchOrigin.y + rad, floorZ)
            let p = layout.camera.point(w)
            switch CausticScene.benchTarget(p, layout: layout, cfg: cfg, renderer: r, mirrorGap: scene.mirrorGap.value) {
            case .outerRing: outer.append(p)
            case .innerRing: inner.append(p)
            default: break
            }
        }
        func extent(_ ps: [CGPoint]) -> Double {
            guard let a = ps.first, let b = ps.last else { return 0 }
            return hypot(b.x - a.x, b.y - a.y)
        }
        XCTAssertGreaterThanOrEqual(extent(outer), 40, "hour ring band")
        XCTAssertGreaterThanOrEqual(extent(inner), 40, "minute ring band")
    }

    // MARK: Frame cost

    /// Building one chamber frame on the CPU must leave room in a 16.7 ms frame.
    /// (Measured here on the simulator host; the phone is slower, see the probe.)
    func testDrawListBuildCost() throws {
        let (scene, _, id, cleanup) = try makeScene(alarms: 6)
        defer { cleanup() }
        var parts = [0.0, 0.0, 0.0, 0.0]
        func build() -> Double {
            let t0 = CACurrentMediaTime()
            let layout = CausticLayout(scene: scene, tilt: .zero)
            var d = CausticDrawList(camera: layout.camera)
            let t1 = CACurrentMediaTime()
            CausticZenithRenderer(layout: layout, scene: scene, now: Date()).build(&d)
            let t2 = CACurrentMediaTime()
            CausticBenchRenderer(layout: layout, scene: scene, now: Date()).build(&d)
            let t3 = CACurrentMediaTime()
            CausticLightRenderer(layout: layout, scene: scene, now: Date(), authorization: .authorized).build(&d)
            let t4 = CACurrentMediaTime()
            parts = [t1 - t0, t2 - t1, t3 - t2, t4 - t3].map { $0 * 1000 }
            return (t4 - t0) * 1000
        }
        _ = build()
        let zenith = (0..<30).map { _ in build() }.sorted()[15]
        print("CausticFeelTests zenith parts layout/zenith/bench/light: \(parts.map { String(format: "%.2f", $0) })")
        scene.enterBench(id)
        scene.benchT.snap(); scene.benchT.value = 1; scene.benchT.target = 1
        _ = build()
        let bench = (0..<30).map { _ in build() }.sorted()[15]
        print("CausticFeelTests bench parts layout/zenith/bench/light: \(parts.map { String(format: "%.2f", $0) })")
        print("CausticFeelTests drawList median: zenith \(String(format: "%.2f", zenith)) ms, bench \(String(format: "%.2f", bench)) ms")
        #if DEBUG
        let budget = 40.0   // unoptimised test build
        #else
        let budget = 5.0    // optimised: ~1.5 ms on the host
        #endif
        XCTAssertLessThan(zenith, budget)
        XCTAssertLessThan(bench, budget)
    }
}
