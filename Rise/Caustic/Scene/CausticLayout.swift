import SwiftUI
import simd

/// Where everything is this frame: the blended camera, the time manifold and
/// every prism's world placement. Computed once per render and shared by the
/// renderers and the hit-testing, so what you see is exactly what you touch.
@MainActor
struct CausticLayout {
    struct Prism {
        var config: AlarmConfig
        var minute: Double
        var linear: Double
        var spine: V3          // floor point under the spine centre
        var x0: Double
        var x1: Double
        var span: ClosedRange<Int>?
        var row: Int
        var armed: Bool
        var tip: Double
        var height: Double
        var rise: Double
        var ringing: Bool
        var focused: Bool
        var visible: Bool
        var facing: Double
    }

    let size: CGSize
    let camera: CausticCamera
    let manifold: CausticTimeManifold
    let scroll: Double
    let depth: Double
    let floorLeft: Double
    let floorRight: Double
    let stringX: [Double]
    let prisms: [Prism]
    let nowMinute: Double
    let bench: Double       // 0…1 swoop progress
    let archive: Double
    let focusedID: UUID?
    let benchOrigin: V3
    let pan: Double
    let ringingID: UUID?
    let tilt: SIMD2<Double>

    static let stringNames = ["M", "T", "W", "T", "F", "S", "S"]

    init(scene: CausticScene, tilt: SIMD2<Double>, now: Date = Date()) {
        let size = scene.size.width > 0 ? scene.size : CGSize(width: 402, height: 874)
        self.size = size
        self.tilt = tilt
        depth = CausticScene.depth
        scroll = scene.scroll
        let store = scene.store
        var configs = store.configs
        if let e = scene.embryo, !configs.contains(where: { $0.id == e.id }) { configs.append(e) }

        func minuteOf(_ c: AlarmConfig) -> Double { Double(scene.draft[c.id] ?? (c.hour * 60 + c.minute)) }
        let anchors = configs.filter { scene.draft[$0.id] == nil }.map(minuteOf)
        let loupeOn = scene.loupe.value > 1.01
        manifold = CausticTimeManifold(anchors: anchors, loupe: loupeOn ? (scene.loupeMinute, scene.loupe.value) : nil)

        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: now)
        nowMinute = Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) + Double(parts.second ?? 0) / 60

        // Ringing (ignition override) prism.
        ringingID = store.pendingMission == nil ? store.activeSessions(now: now).first?.0.id : nil

        focusedID = scene.benchID
        bench = scene.benchT.value
        archive = scene.archiveT.value
        pan = scene.pan.value

        floorLeft = 64
        floorRight = size.width - 26
        let u = bench
        let centreX = size.width / 2
        let cy = size.height / 2
        benchOrigin = V3(centreX, cy, -depth)
        stringX = (0..<7).map { k in
            // Zenith: a reserved readout column (x < 116) on the left, then the seven strings.
            let over = Self.firstStringX + Double(k) * (size.width - Self.firstStringX - 36) / 6
            // Bench: taut over the brass bridge behind the prism.
            let benchX = centreX + Double(k - 3) * 26
            return over + (benchX - over) * u
        }

        // Pose: zenith → bench → archive → mission → dips.
        let zen = CausticPose.zenith(size: size, depth: depth)
        var pose = zen
        if bench > 0.0001 {
            let benchPose = CausticPose(pitch: 50, focus: benchOrigin + V3(pan, -24, 0), eyeDistance: 560,
                                        planeDistance: 30, zoom: Self.benchZoom)
            pose = CausticPose.mix(zen, benchPose, bench)
        }
        if scene.dipT.value > 0.0001 {
            // Dip onto the stone plinth in front of the prism (label / etching).
            var dip = pose
            dip.pitch = pose.pitch - 6
            // Centre a point 70 below the plinth so the stone, its letters and the
            // overhead laser sit in the open upper viewport above the keyboard.
            if case .inscribe = scene.focus {
                dip.focus = V3(pose.focus.x, benchOrigin.y + CausticBenchStation.plinthDY + 90, pose.focus.z)
                dip.zoom = pose.zoom * 1.55
            } else {
                dip.focus = pose.focus + V3(0, 70, 0)
                dip.zoom = pose.zoom * 1.25
            }
            pose = CausticPose.mix(pose, dip, scene.dipT.value)
        }
        if scene.closeT.value > 0.0001 {
            var close = pose
            // The obscura / slit fill the glass; a crystal close-up stays at 1.5×.
            close.zoom = pose.zoom * (CausticScene.opticsSocket(scene.focus) != nil ? 1.9 : 1.5)
            close.focus = pose.focus + V3(0, 10, CausticScene.opticsSocket(scene.focus) != nil ? CausticBenchRenderer.opticsLift : 18)
            pose = CausticPose.mix(pose, close, scene.closeT.value)
        }
        if archive > 0.0001 {
            // Drop straight down through the parted floor into the well.
            // The camera sinks through the parted floor until the plate rack sits
            // just behind the image plane (plates ≈ 1:1, spanning ~86 % of the glass).
            var well = zen
            well.focus = zen.focus + V3(0, 0, -260)
            well.planeDistance = 44
            well.eyeDistance = 900
            pose = CausticPose.mix(pose, well, archive)
        }
        if scene.missionT.value > 0.0001 {
            // Live mornings frame the chamber head-on: the shell reads as a recessed
            // perimeter bevel around a black interior — no pitched wall slab behind
            // the directive text or the mission instrument.
            pose = CausticPose.mix(pose, zen, scene.missionT.value)
        }
        camera = pose.camera(size: size, tilt: tilt)

        // Prisms.
        var byMinute: [Int: [Int]] = [:]
        for (i, c) in configs.enumerated() { byMinute[Int(minuteOf(c)), default: []].append(i) }
        var rows = [Int](repeating: 0, count: configs.count)
        for (_, idx) in byMinute where idx.count > 1 {
            let spans = idx.map { Self.span(configs[$0]) ?? 0...6 }
            for (j, r) in CausticNesting.rows(for: spans).enumerated() { rows[idx[j]] = r }
        }
        var placed: [Prism] = []
        let manifold = self.manifold
        let stringX = self.stringX
        for (i, c) in configs.enumerated() {
            let m = minuteOf(c)
            let linear = manifold.offset(of: m, from: scroll) + Double(rows[i]) * 9
            let b = CausticTimeManifold.barrel(linear, radius: CausticScene.drumRadius)
            let focused = c.id == focusedID
            let span = Self.span(c)
            var x0: Double, x1: Double
            if let span {
                x0 = stringX[span.lowerBound] - 13
                x1 = stringX[span.upperBound] + 13
            } else {
                let mid = (stringX[0] + stringX[6]) / 2
                x0 = mid - 34; x1 = mid + 34
            }
            if focused {
                x0 += (centreX - Self.benchPrismHalf - x0) * u
                x1 += (centreX + Self.benchPrismHalf - x1) * u
            }
            let rise = scene.rise[c.id]?.value ?? 1
            let missionsHeight = Double(c.missions.count) * 3.5
            let height = (16 + missionsHeight + (focused ? 46 * u : 0)) * rise
            placed.append(Prism(
                config: c, minute: m, linear: linear,
                spine: V3(0, cy + b.y, -depth + b.z),
                x0: x0, x1: x1, span: span, row: rows[i],
                armed: c.enabled, tip: scene.tip[c.id]?.value ?? (c.enabled ? 0 : 1),
                height: height, rise: rise, ringing: c.id == ringingID, focused: focused,
                visible: abs(linear) < CausticScene.drumRadius * 1.45, facing: b.facing))
        }
        prisms = placed
    }

    static func span(_ c: AlarmConfig) -> ClosedRange<Int>? {
        let idx = c.weekdays.map(\.mondayFirstIndex)
        guard let lo = idx.min(), let hi = idx.max() else { return nil }
        return lo...hi
    }

    /// A point on the curved floor at a minute, lifted `lift` above the stone.
    func floor(x: Double, minute: Double, lift: Double = 0, extra: Double = 0) -> V3 {
        let linear = manifold.offset(of: minute, from: scroll) + extra
        return floor(x: x, linear: linear, lift: lift)
    }

    func floor(x: Double, linear: Double, lift: Double = 0) -> V3 {
        // The drum's surface normal tilts away near the ends; lift follows it.
        let R = CausticScene.drumRadius
        let phi = max(-.pi / 2, min(.pi / 2, linear / R))
        return V3(x, size.height / 2 + (R + lift) * sin(phi), -depth - R + (R + lift) * cos(phi))
    }

    /// Screen point → floor linear coordinate: the eye ray is intersected with
    /// the drum (a cylinder about the x axis), then unrolled along its arc.
    func linear(atScreen p: CGPoint) -> Double? {
        let R = CausticScene.drumRadius
        guard let onPlane = camera.unproject(p, ontoZ: -depth) else { return nil }
        let o = camera.eye
        let d = onPlane - o
        let cy = size.height / 2, cz = -depth - R
        // |(o.yz + t d.yz) − c|² = R²
        let oy = o.y - cy, oz = o.z - cz
        let a = d.y * d.y + d.z * d.z
        let b = 2 * (oy * d.y + oz * d.z)
        let c = oy * oy + oz * oz - R * R
        let disc = b * b - 4 * a * c
        guard disc >= 0, a > 1e-9 else { return nil }
        let t = (-b - disc.squareRoot()) / (2 * a)
        let hit = o + d * t
        let phi = atan2(hit.y - cy, hit.z - cz)
        return R * phi
    }

    func minute(atScreen p: CGPoint) -> Double? {
        linear(atScreen: p).map { CausticTimeManifold.wrap(manifold.minute(at: manifold.position(scroll) + $0)) }
    }

    func screen(_ p: V3) -> CGPoint { camera.point(p) }

    var floorTopY: Double { Double(camera.point(V3(size.width / 2, size.height / 2 - CausticScene.drumRadius * 0.98, -depth - CausticScene.drumRadius * 0.8)).y) }

    /// Screen rectangle of the floor opening (inner edge of the titanium bevel), at the drum centre's depth.
    var floorScreenRect: CGRect {
        let a = camera.point(V3(0, 0, -depth)), b = camera.point(V3(size.width, size.height, -depth))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    var nowLinear: Double { manifold.offset(of: nowMinute, from: scroll) }

    func prism(_ id: UUID) -> Prism? { prisms.first { $0.config.id == id } }

    // MARK: Bench placement (relative to the meridian origin)

    /// Bench x for station offsets; positions unfold from compact (overview) to full bench.
    func benchX(_ dx: Double) -> Double { benchOrigin.x + dx * max(bench, 0.0001) }

    /// A point on the bench, seated on the curved drum (lift = height above the stone).
    func benchPoint(_ dx: Double, _ dy: Double, _ lift: Double) -> V3 {
        V3(benchOrigin.x + dx, benchOrigin.y + dy, drumZ(y: benchOrigin.y + dy) + lift)
    }

    static let firstStringX = 122.0
    static let benchZoom = 1.4
    static let benchPrismHalf = 54.0
    /// Zenith readout column (world x): time numerals start here.
    static let readoutX = 22.0
}

/// Bench stations along the left-to-right light path (§4 Editing).
enum CausticBenchStation: CaseIterable {
    case echo, prism, sockets, iris

    /// Pan detent (world dx) that frames each station; the echo detent follows
    /// the rear mirror so the whole corridor stays inside the margins.
    func dx(gap: Double = 3) -> Double {
        switch self {
        // Centred between the mirror pair and the 1–5m rail (the yawed mirrors
        // read right of their feet, so the frame leans toward the front mirror).
        case .echo: ((Self.frontMirrorDX + Self.rearMirrorDX(gap: gap)) / 2 + (Self.frontMirrorDX + Self.rearMirrorDX(gap: 5)) / 2) / 2 + 20
        case .prism: 0
        case .sockets: (Self.socketDX[0] + Self.socketDX[3]) / 2
        case .iris: (Self.irisRail.lowerBound + Self.irisRail.upperBound) / 2
        }
    }

    var dx: Double { dx() }

    static let socketDX: [Double] = [138, 228, 318, 408]
    static let irisRail: ClosedRange<Double> = 500...660
    static let frontMirrorDX = -134.0
    static func rearMirrorDX(gap: Double) -> Double { frontMirrorDX - 40 - (gap - 1) * 28 }
    static let flintDX = -102.0
    static let flintDY = 82.0
    static let plinthDY = 150.0
    static let bridgeDY = -100.0
    static let panRange: ClosedRange<Double> = -260...620

    /// The magnetic pan detent (station centre) nearest a projected pan.
    static func detent(near projected: Double, mirrorGap: Double) -> Double {
        let stations = allCases.map { $0.dx(gap: mirrorGap) }
        let best = stations.min { abs($0 - projected) < abs($1 - projected) } ?? 0
        return best.clamped(panRange.lowerBound, panRange.upperBound)
    }

    /// Iris rail position (world dx) for a wake-check interval in minutes.
    static func irisDX(minutes m: Double) -> Double {
        irisRail.lowerBound + (m - 3) / 27 * (irisRail.upperBound - irisRail.lowerBound)
    }
}
