import CoreMotion
import SwiftUI

/// Walk — The Horizon Corridor (§5.5). A deep 3D tunnel of recessed stone
/// arches receding behind the glass, framed by a concentric brass pedometer
/// reticle. Each genuine footstep (CMPedometer, verified by a 1.2–2.8 Hz gait
/// cadence from CMMotionManager) advances the camera one arch deeper, swinging
/// a dawn light-slit open across the floor ahead; the final step emerges into
/// an open golden light basin.
struct CausticHorizonCorridor: View {
    let spec: CausticSpec
    let onComplete: () -> Void

    @State private var pedometer = CMPedometer()
    @State private var motion = CMMotionManager()
    @State private var gait = CausticGait()
    @State private var steps = UserDefaults.standard.object(forKey: "RiseWalkSteps") == nil ? 0 : UserDefaults.standard.integer(forKey: "RiseWalkSteps")
    @State private var lastRaw = 0
    @State private var camera = 0.0
    /// 0 → 1 as the newest dawn slit swings open.
    @State private var swing = 1.0
    @State private var unavailable = false
    @State private var done = false

    private var target: Int { spec.walkSteps }

    var body: some View {
        if unavailable && !DebugScene.active {
            VStack(spacing: 8) {
                Text("NO STEP COUNTER · THE PRISM INSTEAD").font(CausticType.engraved(7)).projectedLight(CausticPalette.ember, bloom: 2)
                CausticMathPrism(spec: CausticSpec(MissionStep(kind: .math, difficulty: spec.step.difficulty)), onComplete: onComplete)
            }
        } else {
            corridor
                .onAppear(perform: start)
                .onDisappear { pedometer.stopUpdates(); motion.stopDeviceMotionUpdates() }
        }
    }

    private var corridor: some View {
        VStack(spacing: 14) {
            ZStack {
                CausticCorridorScene(camera: camera, swing: swing, steps: steps, target: target, done: done)
                    .frame(width: 272, height: 272)
                    .clipShape(Circle())
                CausticPedometerReticle(progress: Double(min(steps, target)) / Double(max(target, 1)))
                    .frame(width: 330, height: 330)
            }
            .frame(width: 330, height: 330)
            .accessibilityElement()
            .accessibilityLabel("Horizon corridor")
            .accessibilityValue("\(min(steps, target)) of \(target) steps")
            Text("\(min(steps, target)) / \(target) STEPS")
                .font(CausticType.readout(16, weight: .semibold))
                .monospacedDigit()
                .projectedLight(CausticPalette.candle, bloom: 4)
                .accessibilityHidden(true)
            Text(verified ? "GAIT VERIFIED" : "WALK — SHAKING DOESN'T COUNT")
                .font(CausticType.engraved(6.5))
                .projectedLight(verified ? CausticPalette.candle : CausticPalette.brass, bloom: 2)
        }
        .onAppear {
            camera = Double(steps)
            swing = 1
        }
    }

    private var verified: Bool { gait.recentlyWalking(at: ProcessInfo.processInfo.systemUptime) }

    private func start() {
        guard CMPedometer.isStepCountingAvailable(), CMPedometer.authorizationStatus() != .denied, CMPedometer.authorizationStatus() != .restricted else {
            unavailable = true
            return
        }
        if motion.isDeviceMotionAvailable {
            motion.deviceMotionUpdateInterval = 1.0 / 50
            motion.startDeviceMotionUpdates(to: .main) { m, _ in
                guard let m else { return }
                // Acceleration along gravity = the vertical bounce of each step.
                let g = m.gravity, u = m.userAcceleration
                let vertical = g.x * u.x + g.y * u.y + g.z * u.z
                gait.add(time: m.timestamp, vertical: vertical)
            }
        }
        pedometer.startUpdates(from: Date()) { data, error in
            Task { @MainActor in
                if error != nil { unavailable = true; return }
                guard let raw = data?.numberOfSteps.intValue else { return }
                let delta = max(0, raw - lastRaw)
                lastRaw = raw
                // Only steps taken with a verified walking cadence advance the
                // corridor; the pedometer flushes in 2–3 s batches, so a batch
                // landing just after a pause still counts (CausticGait.grace).
                guard delta > 0, gait.recentlyWalking(at: ProcessInfo.processInfo.systemUptime) || !motion.isDeviceMotionAvailable else { return }
                steps += delta
                CausticHaptics.shared.footfall()
                swing = 0
                withAnimation(.easeInOut(duration: 0.6)) { camera = Double(steps) }
                withAnimation(.easeOut(duration: 0.7).delay(0.35)) { swing = 1 }
                if steps >= target, !done {
                    done = true
                    pedometer.stopUpdates()
                    motion.stopDeviceMotionUpdates()
                    CausticHaptics.shared.crystalSwell()
                    try? await Task.sleep(for: .milliseconds(700))
                    onComplete()
                }
            }
        }
    }
}

/// Which dawn slits are open in the Horizon Corridor (§5.5). Segment `k`
/// lies between stone arch `k` and arch `k + 1`, with its slit cut through the
/// vault over the floor. Exactly `steps` slits are open (segments
/// `0 ..< steps`); the camera stands far enough back that the newest one, the
/// slit that just swung open, is in view ahead (before the first step it
/// stands just outside the entrance arch).
/// Indices are absolute; the old view compared a camera-relative index
/// (`Int(camera) + k`) against `steps`, which was never smaller, so no slit
/// ever opened.
enum CausticCorridor {
    /// Arch spacing and how far in front of arch `steps` the camera stands (world units).
    static let spacing = 1.6
    static let standoff = 2.5
    /// Where a segment's slit sits along it (fraction of the spacing).
    static let slitAt = 0.55

    static func isSlitOpen(segment k: Int, steps: Int, target: Int) -> Bool {
        k >= 0 && k < min(steps, target)
    }

    /// The slit that the latest step swung open (nil before the first step or past the end).
    static func newestSlit(steps: Int, target: Int) -> Int? {
        steps > 0 && steps <= target ? steps - 1 : nil
    }

    static func cameraZ(_ camera: Double) -> Double { camera * spacing - standoff }
}

/// The solid corridor: recessed stone pillars and arches, a shadowed floor
/// and a vaulted ceiling receding into depth, flat-shaded stone faces under
/// the chamber's key light with depth fog; an overhead dawn slit and its warm
/// bar of light on the floor for every step taken.
struct CausticCorridorScene: View, Animatable {
    var camera: Double
    var swing: Double
    let steps: Int
    let target: Int
    let done: Bool

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(camera, swing) }
        set { camera = newValue.first; swing = newValue.second }
    }

    // Cross-section (world units, y up): walls at ±wall, vault radius `wall`
    // springing from `spring`; arch openings are narrower (±opening).
    private let wall = 1.18
    private let opening = 0.92
    private let spring = 1.25
    private let pillar = 0.28
    private let eye = 1.0
    private let focal = 132.0

    var body: some View {
        Canvas { ctx, size in draw(&ctx, size: size) }
            .background(Color.black)
            .accessibilityHidden(true)
    }

    private struct V { var x, y, z: Double }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize) {
        let c = CGPoint(x: size.width / 2, y: size.height * 0.5)
        let zc = CausticCorridor.cameraZ(camera)
        let near = 0.18
        func project(_ v: V) -> CGPoint {
            let d = max(v.z - zc, near)
            return CGPoint(x: c.x + v.x / d * focal, y: c.y - (v.y - eye) / d * focal)
        }
        func poly(_ vs: [V]) -> Path {
            var p = Path(); p.addLines(vs.map(project)); p.closeSubpath(); return p
        }
        func fog(_ z: Double) -> Double { 1 - exp(-max(z - zc, 0) * 0.16) }
        func stone(_ n: SIMD3<Double>, z: Double, seed: Double, base: Color = CausticSurfaceMaterial.basalt, spec: Double = 0.15) -> GraphicsContext.Shading {
            .shader(CausticPart.face(normal: n, grain: 0.7, seed: seed, fog: fog(z), specular: spec, base: base))
        }
        func vault(_ r: Double, from a0: Double, to a1: Double) -> [(Double, Double)] {
            (0...10).map { i in
                let a = a0 + (a1 - a0) * Double(i) / 10
                return (cos(a) * r, spring + sin(a) * r)
            }
        }

        // The far end: the terminal arch opens into a golden light basin.
        let endZ = Double(target) * CausticCorridor.spacing + pillar
        let endP = project(V(x: 0, y: eye, z: endZ))
        let basinR = done ? size.width * 0.9 : max(10, focal * 1.4 / max(endZ - zc, 0.5))
        ctx.fill(Path(ellipseIn: CGRect(x: endP.x - basinR, y: endP.y - basinR, width: basinR * 2, height: basinR * 2)),
                 with: .radialGradient(Gradient(colors: [CausticPalette.gold.opacity(done ? 0.9 : 0.55), CausticPalette.candle.opacity(done ? 0.45 : 0.18), .clear]),
                                       center: endP, startRadius: 0, endRadius: basinR))

        let first = max(0, Int(floor((zc - pillar) / CausticCorridor.spacing)))
        let last = min(target, first + 12)
        for k in stride(from: last, through: first, by: -1) {
            let z0 = Double(k) * CausticCorridor.spacing
            let zs = z0 + pillar                      // segment starts behind the arch
            let z1 = Double(k + 1) * CausticCorridor.spacing
            let seed = Double(k) * 1.7

            if k < target, z1 > zc + near {
                let a = max(zs, zc + near)
                // Floor.
                ctx.fill(poly([V(x: -wall, y: 0, z: a), V(x: wall, y: 0, z: a), V(x: wall, y: 0, z: z1), V(x: -wall, y: 0, z: z1)]),
                         with: stone(SIMD3(0, -1, 0.35), z: (a + z1) / 2, seed: seed, base: Color(hex: 0x1C1A18), spec: 0.05))
                // Walls.
                ctx.fill(poly([V(x: -wall, y: 0, z: a), V(x: -wall, y: spring, z: a), V(x: -wall, y: spring, z: z1), V(x: -wall, y: 0, z: z1)]),
                         with: stone(SIMD3(1, 0, 0.25), z: (a + z1) / 2, seed: seed + 0.3))
                ctx.fill(poly([V(x: wall, y: 0, z: a), V(x: wall, y: spring, z: a), V(x: wall, y: spring, z: z1), V(x: wall, y: 0, z: z1)]),
                         with: stone(SIMD3(-1, 0, 0.25), z: (a + z1) / 2, seed: seed + 0.6))
                // Vaulted ceiling, facet by facet.
                let arc = vault(wall, from: .pi, to: 0)
                for i in 0..<(arc.count - 1) {
                    let (x0, y0) = arc[i], (x1, y1) = arc[i + 1]
                    let mid = (Double(i) + 0.5) / Double(arc.count - 1) * .pi
                    let n = SIMD3(cos(.pi - mid) * 1.0, sin(.pi - mid) * 1.0, 0.25)   // inward, y down on screen
                    ctx.fill(poly([V(x: x0, y: y0, z: a), V(x: x1, y: y1, z: a), V(x: x1, y: y1, z: z1), V(x: x0, y: y0, z: z1)]),
                             with: stone(n, z: (a + z1) / 2, seed: seed + Double(i) * 0.11, base: Color(hex: 0x1E1C1A)))
                }
                // The overhead dawn slit and its warm bar across the floor ahead.
                if CausticCorridor.isSlitOpen(segment: k, steps: steps, target: target) {
                    let fresh = k == CausticCorridor.newestSlit(steps: steps, target: target)
                    let open = fresh ? swing : 1
                    let sz = z0 + CausticCorridor.spacing * CausticCorridor.slitAt
                    let half = 0.06 + 0.10 * open
                    let za = max(sz - half, a), zb = sz + half
                    if zb > za {
                        let light = (1 - fog(sz)) * open
                        // Slit cut through the vault crown.
                        let crown = vault(wall + 0.01, from: .pi * 0.62, to: .pi * 0.38)
                        var slit = Path()
                        slit.addLines(crown.map { project(V(x: $0.0, y: $0.1, z: za)) } + crown.reversed().map { project(V(x: $0.0, y: $0.1, z: zb)) })
                        slit.closeSubpath()
                        var glow = ctx
                        glow.addFilter(.blur(radius: 4))
                        glow.fill(slit, with: .color(CausticPalette.candle.opacity(0.9 * light)))
                        ctx.fill(slit, with: .color(CausticSurfaceMaterial.moltenGold.opacity(0.85 * light)))
                        // Light shaft falling to the floor.
                        var shaft = Path()
                        shaft.addLines([project(V(x: -0.45, y: spring + wall * 0.85, z: sz)), project(V(x: 0.45, y: spring + wall * 0.85, z: sz)),
                                        project(V(x: wall * 0.9, y: 0, z: sz + 0.25)), project(V(x: -wall * 0.9, y: 0, z: sz + 0.25))])
                        shaft.closeSubpath()
                        var haze = ctx
                        haze.addFilter(.blur(radius: 8))
                        haze.fill(shaft, with: .color(CausticPalette.candle.opacity(0.10 * light)))
                        // The warm bar it casts across the stone floor.
                        let bar = poly([V(x: -wall, y: 0, z: sz - half + 0.15), V(x: wall, y: 0, z: sz - half + 0.15),
                                        V(x: wall, y: 0, z: sz + half + 0.45), V(x: -wall, y: 0, z: sz + half + 0.45)])
                        var warm = ctx
                        warm.addFilter(.blur(radius: 3))
                        warm.fill(bar, with: .color(CausticPalette.candle.opacity(0.55 * light)))
                        ctx.fill(bar, with: .color(CausticPalette.gold.opacity(0.22 * light)))
                    }
                }
            }

            // Arch k: soffits (the opening's inner thickness), then the front face.
            guard z0 > zc + near else { continue }
            let za = z0, zb = z0 + pillar
            ctx.fill(poly([V(x: -opening, y: 0, z: za), V(x: -opening, y: spring, z: za), V(x: -opening, y: spring, z: zb), V(x: -opening, y: 0, z: zb)]),
                     with: stone(SIMD3(1, 0, 0.2), z: za, seed: seed + 2))
            ctx.fill(poly([V(x: opening, y: 0, z: za), V(x: opening, y: spring, z: za), V(x: opening, y: spring, z: zb), V(x: opening, y: 0, z: zb)]),
                     with: stone(SIMD3(-1, 0, 0.2), z: za, seed: seed + 2.5))
            let inner = vault(opening, from: .pi, to: 0)
            for i in 0..<(inner.count - 1) {
                let (x0, y0) = inner[i], (x1, y1) = inner[i + 1]
                let mid = (Double(i) + 0.5) / Double(inner.count - 1) * .pi
                ctx.fill(poly([V(x: x0, y: y0, z: za), V(x: x1, y: y1, z: za), V(x: x1, y: y1, z: zb), V(x: x0, y: y0, z: zb)]),
                         with: stone(SIMD3(cos(.pi - mid), sin(.pi - mid), 0.2), z: za, seed: seed + 3 + Double(i) * 0.1))
            }
            // Front face: everything between the tunnel's outline and the opening.
            var face = Path()
            let outer: [V] = [V(x: -wall - 2, y: -2, z: za), V(x: wall + 2, y: -2, z: za), V(x: wall + 2, y: spring + wall + 2, z: za), V(x: -wall - 2, y: spring + wall + 2, z: za)]
            face.addLines(outer.map(project)); face.closeSubpath()
            var hole: [CGPoint] = [project(V(x: -opening, y: 0, z: za))]
            hole += inner.map { project(V(x: $0.0, y: $0.1, z: za)) }
            hole.append(project(V(x: opening, y: 0, z: za)))
            face.addLines(hole); face.closeSubpath()
            ctx.fill(face, with: stone(SIMD3(0, 0, 1), z: za, seed: seed + 4, base: Color(hex: 0x2A2724), spec: 0.1), style: FillStyle(eoFill: true))
            // Grazing rim light on the arch's inner edge.
            var rim = Path(); rim.addLines(Array(hole.dropFirst().dropLast()))
            ctx.stroke(rim, with: .color(CausticSurfaceMaterial.brassSpec.opacity(0.22 * (1 - fog(za)))), lineWidth: 0.8)
            // Voussoir joints across the arch ring.
            for i in stride(from: 1, to: inner.count - 1, by: 2) {
                let a = Double(i) / Double(inner.count - 1) * .pi
                let p0 = project(V(x: cos(.pi - a) * -opening, y: spring + sin(a) * opening, z: za))
                let p1 = project(V(x: cos(.pi - a) * -(wall + 0.25), y: spring + sin(a) * (wall + 0.25), z: za))
                var j = Path(); j.move(to: p0); j.addLine(to: p1)
                ctx.stroke(j, with: .color(.black.opacity(0.55 * (1 - fog(za)))), lineWidth: 0.7)
            }
        }
        // Vignette: the tube's depth falls into darkness at the rim of the view.
        ctx.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .radialGradient(
            Gradient(colors: [.clear, .clear, .black.opacity(0.75)]), center: c, startRadius: 0, endRadius: size.width / 2))
    }
}

/// The machined concentric brass pedometer reticle framing the corridor: a
/// knurled outer bezel, an engraved minute-track, and step progress glowing
/// as amber light inside an engraved channel.
struct CausticPedometerReticle: View {
    let progress: Double

    var body: some View {
        ZStack {
            CausticPart(kind: .ring, shape: 0.88, bevel: 6, surface: .brass, base: CausticSurfaceMaterial.brassBody, tint: CausticSurfaceMaterial.brassSpec,
                        grain: 0.6, knurl: 120, seed: 51, specular: 1.0)
            CausticPart(kind: .ring, shape: 0.90, bevel: 4, surface: .brass, base: CausticSurfaceMaterial.brassDark, tint: CausticSurfaceMaterial.brassSpec,
                        grain: 0.5, seed: 52, specular: 0.8)
                .padding(19)
            // Engraved channel the progress light runs in.
            Circle().stroke(Color.black.opacity(0.85), lineWidth: 4).padding(27)
            Circle().trim(from: 0, to: progress)
                .stroke(CausticPalette.candle, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(27)
                .shadow(color: CausticPalette.candle, radius: 4)
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r0 = size.width / 2 - 22, r1 = size.width / 2 - 14
                for i in 0..<60 {
                    let a = Double(i) / 60 * 2 * .pi - .pi / 2
                    let major = i % 5 == 0
                    let p0 = CGPoint(x: c.x + cos(a) * (major ? r0 - 2 : r0 + 2), y: c.y + sin(a) * (major ? r0 - 2 : r0 + 2))
                    let p1 = CGPoint(x: c.x + cos(a) * r1, y: c.y + sin(a) * r1)
                    var t = Path(); t.move(to: p0); t.addLine(to: p1)
                    let lit = Double(i) / 60 < progress
                    ctx.stroke(t, with: .color(.black.opacity(0.9)), lineWidth: major ? 1.4 : 0.8)
                    ctx.stroke(t.offsetBy(dx: 0.4, dy: 0.6), with: .color((lit ? CausticPalette.candle : CausticSurfaceMaterial.brassSpec).opacity(lit ? 0.8 : 0.25)), lineWidth: 0.5)
                }
            }
            .padding(10)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
