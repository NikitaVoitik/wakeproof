import CoreMotion
import SwiftUI

/// Shake — The Phosphor Ampoule (§5.2). A thick blown-glass vial of dark
/// liquid holding 100k dormant phosphor particles, advected on the GPU by live
/// 100 Hz accelerometer gravity + impulse vectors. Shaking sloshes the fluid
/// (directional liquid-impact haptics), igniting clouds of phosphor until the
/// liquid glows molten amber; at 100 % it flashes into clear optical crystal.
struct CausticPhosphorAmpoule: View {
    let spec: CausticSpec
    let onComplete: () -> Void

    @State private var inputs = PhosphorInputs()
    @State private var motion = CMMotionManager()
    @State private var count = DebugScene.shakeCount ?? 0
    @State private var last = Date.distantPast
    @State private var gravity = SIMD3<Double>(0, -1, 0)
    @State private var clear = false

    private var target: Int { spec.shakeTarget }
    private var charge: Double { min(1, Double(count) / Double(target)) }

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            // Calibrated amber fill-rings etched up the glass.
            VStack(spacing: 0) {
                ForEach(0..<6, id: \.self) { i in
                    let level = Double(6 - i) / 6
                    Text("\(Int((level * Double(target)).rounded()))")
                        .font(CausticType.readout(8))
                        .projectedLight(charge >= level ? CausticPalette.candle : CausticPalette.brass.opacity(0.6), bloom: 2)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 26, height: 330)
            ZStack {
                Capsule().fill(Color(hex: 0x050403))
                CausticPhosphorView(inputs: inputs)
                    .clipShape(Capsule())
                    .padding(6)
                // Molten glow building inside the liquid.
                Capsule().fill(CausticPalette.candle.opacity(charge * 0.22)).padding(6).blur(radius: 10)
                if clear {
                    Capsule().fill(LinearGradient(colors: [CausticPalette.ivory.opacity(0.5), CausticPalette.candle.opacity(0.2)], startPoint: .top, endPoint: .bottom)).padding(6)
                }
                // Etched rings on the glass.
                VStack(spacing: 0) {
                    ForEach(0..<6, id: \.self) { i in
                        Rectangle().fill(CausticPalette.candle.opacity(charge >= Double(6 - i) / 6 ? 0.8 : 0.18)).frame(height: 0.8)
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                }
                .padding(.vertical, 20)
                // Blown-glass walls with a highlight.
                Capsule().strokeBorder(LinearGradient(colors: [CausticPalette.ivory.opacity(0.35), CausticPalette.slate.opacity(0.15)], startPoint: .leading, endPoint: .trailing), lineWidth: 4)
                Capsule().fill(LinearGradient(colors: [.white.opacity(0.10), .clear], startPoint: .leading, endPoint: .center)).padding(10).allowsHitTesting(false)
            }
            .frame(width: 120, height: 340)
            VStack(spacing: 4) {
                Text("\(min(count, target))")
                    .font(.system(size: 34, weight: .semibold, design: .monospaced))
                    .projectedLight(CausticPalette.candle, bloom: 4)
                    .contentTransition(.numericText())
                Rectangle().fill(CausticPalette.brass).frame(width: 30, height: 0.8)
                Text("\(target)").font(CausticType.readout(16)).projectedLight(CausticPalette.ivory.opacity(0.7), bloom: 2)
            }
            .frame(width: 70)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Shakes")
            .accessibilityValue("\(min(count, target)) of \(target)")
        }
        .onAppear(perform: start)
        .onDisappear {
            motion.stopAccelerometerUpdates()
            CausticHaptics.shared.stopContinuous("slosh")
        }
        .onChange(of: count) { _, _ in inputs.charge = Float(charge) }
        .accessibilityAction(named: "Skip (accessibility)") { finish() }
    }

    private func start() {
        inputs.charge = Float(charge)
        guard motion.isAccelerometerAvailable else { return }
        CausticHaptics.shared.startContinuous("slosh", intensity: 0.0, sharpness: 0.1)
        motion.accelerometerUpdateInterval = 1.0 / 100
        motion.startAccelerometerUpdates(to: .main) { data, _ in
            guard let a = data?.acceleration else { return }
            let raw = SIMD3(a.x, a.y, a.z)
            gravity += (raw - gravity) * 0.08          // low-pass → gravity
            let impulse = raw - gravity                 // high-pass → jerk
            inputs.gravity = SIMD2(Float(gravity.x), Float(gravity.y))
            inputs.impulse += SIMD2(Float(impulse.x), Float(impulse.y)) * 0.8
            let jerk = Float((impulse * impulse).sum().squareRoot())
            CausticHaptics.shared.modulate("slosh", intensity: min(1, jerk * 0.35), sharpness: 0.1)
            if jerk > 0.25 { inputs.awakeFrames = 90 }
            let g = (raw * raw).sum().squareRoot()
            let now = Date()
            guard g > 2.2, now.timeIntervalSince(last) > 0.25, !clear else { return }
            last = now
            count += 1
            CausticHaptics.shared.sloshImpact(jerk)
            if count >= target { finish() }
        }
    }

    private func finish() {
        guard !clear else { return }
        motion.stopAccelerometerUpdates()
        CausticHaptics.shared.stopContinuous("slosh")
        count = max(count, target)
        inputs.charge = 1
        withAnimation(.easeOut(duration: 0.18)) { clear = true }
        inputs.clear = 1
        inputs.awakeFrames = 30
        Task { try? await Task.sleep(for: .milliseconds(700)); onComplete() }
    }
}
