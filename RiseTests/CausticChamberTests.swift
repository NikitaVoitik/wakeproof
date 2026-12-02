import XCTest
import simd
@testable import Rise

/// Review r1 logic: the Metal projection, the Vernier loupe gain, bench detents,
/// socket centring and the Archive Well close gestures.
@MainActor
final class CausticChamberTests: XCTestCase {
    private let size = CGSize(width: 402, height: 874)

    /// The GPU clip matrix must land every world point on the same screen pixel as the Kooima camera.
    func testViewProjectionMatchesKooimaCamera() {
        let poses = [
            CausticPose.zenith(size: size, depth: CausticScene.depth),
            CausticPose(pitch: 50, focus: V3(201, 413, -120), eyeDistance: 560, planeDistance: 30, zoom: 1.4),
        ]
        for pose in poses {
            for tilt in [SIMD2<Double>(0, 0), SIMD2<Double>(0.06, -0.04)] {
                let cam = pose.camera(size: size, tilt: tilt)
                let vp = cam.viewProjection()
                for p in [V3(40, 80, -120), V3(201, 437, -150), V3(380, 820, -60), V3(120, 300, -20)] {
                    let c = vp * SIMD4<Float>(Float(p.x), Float(p.y), Float(p.z), 1)
                    XCTAssertGreaterThan(c.w, 0)
                    let ndc = SIMD2<Double>(Double(c.x / c.w), Double(c.y / c.w))
                    let px = CGPoint(x: (ndc.x * 0.5 + 0.5) * size.width, y: (0.5 - ndc.y * 0.5) * size.height)
                    let expected = cam.point(p)
                    XCTAssertEqual(px.x, expected.x, accuracy: 0.05)
                    XCTAssertEqual(px.y, expected.y, accuracy: 0.05)
                    let z = Double(c.z / c.w)
                    XCTAssertTrue((0...1).contains(z), "depth \(z) outside the clip range")
                }
            }
        }
    }

    func testLoupeKeepsFourteenPointsPerMinute() {
        // Dense stretch: the 12× floor is already enough.
        XCTAssertEqual(CausticTimeManifold.loupeGain(density: 3, scale: 1), 12)
        // Empty stretch: gain rises until minutes are ≥ 14 pt apart.
        for density in [0.05, 0.2, 0.6, 1.0] {
            for scale in [0.5, 1.0] {
                let g = CausticTimeManifold.loupeGain(density: density, scale: scale)
                XCTAssertGreaterThanOrEqual(g, 12)
                let w0 = 1 / (1 + exp((3 - 5) / 0.9))
                XCTAssertGreaterThanOrEqual(density * (1 + (g - 1) * w0) * scale, 14 - 1e-9)
            }
        }
        // Through the real manifold: an empty evening hour under the loupe.
        let m = CausticTimeManifold(anchors: [420])
        let d = m.density(1200)
        let g = CausticTimeManifold.loupeGain(density: d, scale: 1)
        let lens = CausticTimeManifold(anchors: [420], loupe: (1200, g))
        for k in -3..<3 {
            let a = 1200 + Double(k)
            XCTAssertGreaterThanOrEqual(lens.position(a + 1) - lens.position(a), 14 - 0.01, "minute \(a)")
        }
    }

    func testBenchPanDetentsSnapToStationsInsideTheRange() {
        XCTAssertEqual(CausticBenchStation.detent(near: 12, mirrorGap: 3), 0)
        let echo = CausticBenchStation.echo.dx(gap: 3)
        XCTAssertEqual(CausticBenchStation.detent(near: echo + 9, mirrorGap: 3), echo)
        XCTAssertEqual(CausticBenchStation.detent(near: 10_000, mirrorGap: 3), CausticBenchStation.detent(near: 10_000, mirrorGap: 3))
        XCTAssertLessThanOrEqual(CausticBenchStation.detent(near: 10_000, mirrorGap: 3), CausticBenchStation.panRange.upperBound)
        XCTAssertGreaterThanOrEqual(CausticBenchStation.detent(near: -10_000, mirrorGap: 5), CausticBenchStation.panRange.lowerBound)
    }

    func testFocusCentresTheIsolatedSocket() {
        XCTAssertEqual(CausticScene.focusSocket(.closeUp(1)), 1)
        XCTAssertEqual(CausticScene.focusSocket(.turret(3)), 3)
        XCTAssertEqual(CausticScene.focusSocket(.obscura(0)), 0)
        XCTAssertEqual(CausticScene.focusSocket(.slit(2)), 2)
        XCTAssertEqual(CausticScene.focusSocket(.etch(2)), 2)
        XCTAssertNil(CausticScene.focusSocket(.closeUp(-1)))
        XCTAssertNil(CausticScene.focusSocket(.inscribe))
        XCTAssertNil(CausticScene.focusSocket(.none))
    }

    func testArchiveCloseGestures() {
        // The whole header lip closes, wherever the first plate projects.
        XCTAssertTrue(CausticScene.archiveCloseZone(CGPoint(x: 200, y: 229), headerBottom: 180))
        XCTAssertTrue(CausticScene.archiveCloseZone(CGPoint(x: 200, y: 250), headerBottom: 260))
        XCTAssertFalse(CausticScene.archiveCloseZone(CGPoint(x: 200, y: 300), headerBottom: 260))
        // Overscroll pull-down: only from the top of the rack, only past 65 pt.
        XCTAssertTrue(CausticScene.archiveOverscrollCloses(startScroll: 0, dy: 66))
        XCTAssertFalse(CausticScene.archiveOverscrollCloses(startScroll: 0, dy: 60))
        XCTAssertFalse(CausticScene.archiveOverscrollCloses(startScroll: 120, dy: 200))
    }

    func testOpticsSocketOnlyForObscuraAndSlit() {
        XCTAssertEqual(CausticScene.opticsSocket(.obscura(1)), 1)
        XCTAssertEqual(CausticScene.opticsSocket(.slit(3)), 3)
        XCTAssertNil(CausticScene.opticsSocket(.closeUp(1)))
        XCTAssertNil(CausticScene.opticsSocket(.etch(0)))
        XCTAssertNil(CausticScene.opticsSocket(.none))
    }

    /// Review r2 #3.6: a tap / strum on the bridge resolves to the string drawn
    /// under the finger — the hit-test x equals the drawn wire's crest x.
    func testBridgeHitTestMatchesDrawnStringCrests() throws {
        let suite = "rise.tests.bridge.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AlarmStore(defaults: defaults)
        var c = AlarmConfig()
        c.hour = 7; c.minute = 0
        store.upsert(c)
        let scene = CausticScene(store: store)
        scene.size = size
        scene.enterBench(c.id)
        scene.benchT.value = 1; scene.benchT.target = 1
        scene.pan.value = 0; scene.pan.target = 0
        let layout = CausticLayout(scene: scene, tilt: .zero)
        let hits = scene.bridgeStringXs(layout: layout)
        let z = CausticZenithRenderer(layout: layout, scene: scene, now: Date())
        for k in 0..<7 {
            let path = z.stringPath(k, samples: 51)          // t = 0.82 is the bridge crest
            let crest = layout.camera.point(path[41])
            XCTAssertEqual(hits[k], Double(crest.x), accuracy: 1.0, "string \(k)")
        }
        // Strictly left → right, at least a fingertip-resolvable step apart.
        for k in 1..<7 { XCTAssertGreaterThan(hits[k] - hits[k - 1], 20) }
    }
}
