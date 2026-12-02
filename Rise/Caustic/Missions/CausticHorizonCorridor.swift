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
        ZStack {
            Canvas { ctx, size in
                let cx = size.width / 2, cy = size.height * 0.48
                let f = 260.0
                let arches = 14
                // Floor light basin when the corridor is done.
                if done {
                    ctx.fill(Path(ellipseIn: CGRect(x: cx - 160, y: cy - 60, width: 320, height: 160)), with: .radialGradient(
                        Gradient(colors: [CausticPalette.candle.opacity(0.7), .clear]), center: CGPoint(x: cx, y: cy + 20), startRadius: 0, endRadius: 170))
                }
                for k in stride(from: arches, through: 0, by: -1) {
                    let depth = Double(k) - camera.truncatingRemainder(dividingBy: 1) + 0.6
                    guard depth > 0.15 else { continue }
                    let s = f / (depth * 110 + 40)
                    let w = 230 * s, h = 300 * s
                    let rect = CGRect(x: cx - w / 2, y: cy - h * 0.55, width: w, height: h)
                    let index = Int(camera) + k
                    let reached = index < steps
                    let fade = max(0, 1 - depth / Double(arches))
                    // Recessed stone arch.
                    var arch = Path()
                    arch.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                    arch.addLine(to: CGPoint(x: rect.minX, y: rect.minY + w / 2))
                    arch.addArc(center: CGPoint(x: rect.midX, y: rect.minY + w / 2), radius: w / 2, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                    arch.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                    ctx.stroke(arch, with: .color(Color(white: 0.16 * fade + 0.02)), lineWidth: max(1, 10 * s))
                    ctx.stroke(arch, with: .color(CausticPalette.brass.opacity(0.25 * fade)), lineWidth: 0.6)
                    // Overhead dawn light-slit across the floor ahead, opened per step.
                    if reached || index == steps {
                        let slitY = rect.maxY
                        var slit = Path()
                        slit.move(to: CGPoint(x: rect.minX + 6 * s, y: slitY)); slit.addLine(to: CGPoint(x: rect.maxX - 6 * s, y: slitY))
                        ctx.stroke(slit, with: .color(CausticPalette.candle.opacity((reached ? 0.85 : 0.35) * fade)), lineWidth: max(0.6, 3 * s))
                    }
                }
                // Terminal dark arch / exit.
                ctx.fill(Path(ellipseIn: CGRect(x: cx - 3, y: cy - 3, width: 6, height: 6)), with: .color(done ? CausticPalette.ivory : CausticPalette.candle.opacity(0.3)))
            }
            // Concentric brass pedometer reticle.
            ZStack {
                Circle().stroke(CausticPalette.brass.opacity(0.7), lineWidth: 1.2).frame(width: 300, height: 300)
                Circle().stroke(CausticPalette.brass.opacity(0.35), lineWidth: 0.8).frame(width: 270, height: 270)
                Circle().trim(from: 0, to: Double(min(steps, target)) / Double(target))
                    .stroke(CausticPalette.candle, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 300, height: 300)
                    .shadow(color: CausticPalette.candle, radius: 4)
                ForEach(0..<60, id: \.self) { i in
                    Rectangle().fill(CausticPalette.brass.opacity(i % 5 == 0 ? 0.8 : 0.35)).frame(width: 0.8, height: i % 5 == 0 ? 8 : 4)
                        .offset(y: -146).rotationEffect(.degrees(Double(i) * 6))
                }
            }
            .allowsHitTesting(false)
            VStack {
                Spacer()
                Text("\(min(steps, target)) / \(target) STEPS")
                    .font(CausticType.readout(15, weight: .semibold))
                    .projectedLight(CausticPalette.candle, bloom: 4)
                    .padding(.bottom, 4)
                    .accessibilityLabel("\(min(steps, target)) of \(target) steps")
                Text(gait.isWalking ? "GAIT VERIFIED" : "WALK — SHAKING DOESN'T COUNT")
                    .font(CausticType.engraved(6.5))
                    .projectedLight(gait.isWalking ? CausticPalette.candle : CausticPalette.brass, bloom: 2)
            }
        }
        .frame(height: 420)
        .onAppear { camera = Double(steps) }
    }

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
                // Only steps taken with a verified walking cadence advance the corridor.
                guard delta > 0, gait.isWalking || !motion.isDeviceMotionAvailable else { return }
                steps += delta
                CausticHaptics.shared.footfall()
                withAnimation(.easeInOut(duration: 0.6)) { camera = Double(steps) }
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
