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
    @State private var lastGravity = SIMD2<Float>(0, -1)

    private var target: Int { spec.shakeTarget }
    private var charge: Double { min(1, Double(count) / Double(target)) }

    // Geometry of the assembly (points).
    private let glassW: CGFloat = 118
    private let glassH: CGFloat = 318
    private let wall: CGFloat = 10
    private let capH: CGFloat = 36
    private let rings = 6

    /// Height of etched ring `i` (1…rings) above the bottom of the liquid's straight section.
    private func ringY(_ i: Int, innerH: CGFloat, innerW: CGFloat) -> CGFloat {
        let straight = innerH - innerW            // between the dome centres
        let bottom = innerH - innerW / 2
        return bottom - straight * CGFloat(i) / CGFloat(rings)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            fillScale
            ampoule
            readout
        }
        .onAppear(perform: start)
        .onDisappear {
            motion.stopAccelerometerUpdates()
            CausticHaptics.shared.stopContinuous("slosh")
        }
        .onChange(of: count) { _, _ in inputs.charge = Float(charge) }
        .accessibilityAction(named: "Skip (accessibility)") { finish() }
    }

    /// Calibrated numerals beside each etched ring.
    private var fillScale: some View {
        let innerW = glassW - wall * 2, innerH = glassH - wall * 2
        return ZStack(alignment: .topTrailing) {
            // The scale is engraved on a dark obsidian strip standing in front of
            // the chamber beam, so the beam passes behind the numerals, not through them.
            Rectangle()
                .fill(Color.black)
                .frame(width: 26, height: innerH)
                .blur(radius: 4)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                             .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .position(x: 15, y: capH + wall + innerH / 2)
            ForEach(1...rings, id: \.self) { i in
                let level = Double(i) / Double(rings)
                Text("\(Int((level * Double(target)).rounded()))")
                    .font(CausticType.readout(9, weight: .semibold))
                    .monospacedDigit()
                    .causticEtched(charge >= level ? CausticPalette.candle : CausticPalette.brass.opacity(0.75), depth: 0.6, glow: charge >= level ? 4 : 0)
                    .position(x: 16, y: capH + wall + ringY(i, innerH: innerH, innerW: innerW))
            }
        }
        .frame(width: 30, height: glassH + capH * 2)
        .accessibilityHidden(true)
    }

    private var ampoule: some View {
        let innerW = glassW - wall * 2, innerH = glassH - wall * 2
        return ZStack {
            // The beam crossing behind the vial; it bursts through once clear.
            // Faded out before the ampoule's edge so it never paints over the fill scale.
            CausticBeam(intensity: clear ? 2.2 : 0.35 + 0.5 * charge)
                .frame(width: 260)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0.2), .init(color: .black, location: 0.28),
                                             .init(color: .black, location: 0.72), .init(color: .clear, location: 0.8)],
                                     startPoint: .leading, endPoint: .trailing))
            // Liquid volume: dark phosphor liquid in the inner capsule.
            ZStack {
                Capsule().fill(Color(hex: 0x060403))
                CausticPhosphorView(inputs: inputs)
                // Molten glow building inside the liquid (soft-clipped by the palette).
                Capsule().fill(RadialGradient(colors: [CausticPalette.candle.opacity(charge * 0.30), CausticPalette.candle.opacity(charge * 0.08)],
                                              center: .center, startRadius: 0, endRadius: innerH * 0.6))
                    .blur(radius: 6)
                if clear {
                    // Flashed into clear optical crystal: the beam pours straight through.
                    Capsule().fill(LinearGradient(colors: [CausticPalette.ivory.opacity(0.30), CausticPalette.candle.opacity(0.22), CausticPalette.ivory.opacity(0.18)],
                                                  startPoint: .top, endPoint: .bottom))
                        .transition(.opacity)
                }
            }
            .frame(width: innerW, height: innerH)
            .clipShape(Capsule())
            // Etched fill rings curving around the cylinder (front arc bright, back arc faint).
            Canvas { ctx, size in
                let x0 = (size.width - innerW) / 2 - 1, x1 = x0 + innerW + 2
                for i in 1...rings {
                    let y = wall + ringY(i, innerH: innerH, innerW: innerW)
                    let reached = charge >= Double(i) / Double(rings)
                    let ell = CGRect(x: x0, y: y - 5, width: x1 - x0, height: 10)
                    var back = Path(); back.addArc(center: CGPoint(x: ell.midX, y: ell.midY), radius: 1, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                    let squash = CGAffineTransform(translationX: ell.midX, y: ell.midY).scaledBy(x: ell.width / 2, y: ell.height / 2).translatedBy(x: -ell.midX, y: -ell.midY)
                    ctx.stroke(back.applying(squash), with: .color((reached ? CausticPalette.candle : CausticPalette.ivory).opacity(reached ? 0.25 : 0.07)), lineWidth: 0.6)
                    var front = Path(); front.addArc(center: CGPoint(x: ell.midX, y: ell.midY), radius: 1, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
                    let f = front.applying(squash)
                    // Engraved: a dark cut with a lit lower lip.
                    ctx.stroke(f.offsetBy(dx: 0, dy: -0.6), with: .color(.black.opacity(0.7)), lineWidth: 1.1)
                    ctx.stroke(f, with: .color(reached ? CausticPalette.candle : CausticPalette.ivory.opacity(0.32)), lineWidth: reached ? 1.2 : 0.8)
                    if reached {
                        var glow = ctx; glow.addFilter(.blur(radius: 2.5))
                        glow.stroke(f, with: .color(CausticPalette.candle.opacity(0.8)), lineWidth: 2)
                    }
                    // Graduation tick where the ring turns the cylinder's edge.
                    var tick = Path(); tick.move(to: CGPoint(x: x0 - 3, y: y)); tick.addLine(to: CGPoint(x: x0 + 5, y: y))
                    ctx.stroke(tick, with: .color(reached ? CausticPalette.candle : CausticPalette.brass.opacity(0.8)), lineWidth: 1)
                }
            }
            .frame(width: glassW, height: glassH)
            .allowsHitTesting(false)
            // Thick blown-glass wall: fresnel-dark skin, two curved specular streaks.
            Capsule().fill(ShaderLibrary.cmGlassCylinder(.boundingRect, .float4(wall, 1.0, 1.0, 1), .color(CausticSurfaceMaterial.glassSheen)))
                .frame(width: glassW, height: glassH)
                .allowsHitTesting(false)
            // Machined brass end caps clamping the domes, mounted across the beam.
            // Cap = 57 pt tall; its ferrule swallows the top 22 pt of the dome.
            endCap(top: true).offset(y: -(glassH / 2 + 6.5))
            endCap(top: false).offset(y: glassH / 2 + 6.5)
        }
        .frame(width: glassW + 30, height: glassH + capH * 2)
        .accessibilityElement()
        .accessibilityLabel("Phosphor ampoule")
        .accessibilityValue("\(Int(charge * 100)) percent charged")
    }

    /// A turned brass end cap: a knurled grip band, a dark seating groove and
    /// a bevelled ferrule that seats the glass dome.
    private func endCap(top: Bool) -> some View {
        VStack(spacing: 0) {
            if !top { ferrule(top: false) }
            CausticPart(kind: .box, shape: 5, bevel: 5, surface: .brushed, base: CausticSurfaceMaterial.brassBody, tint: CausticSurfaceMaterial.brassSpec,
                        grain: 0.7, knurl: 46, seed: top ? 3 : 4, specular: 1.1)
                .frame(width: glassW + 22, height: 18)
            CausticPart(kind: .box, shape: 2, bevel: 2, recessed: true, surface: .brushed, base: CausticSurfaceMaterial.brassDark, tint: CausticSurfaceMaterial.brassSpec,
                        grain: 0.5, seed: 6, shadow: 2, specular: 0.6)
                .frame(width: glassW + 12, height: 5)
            CausticPart(kind: .box, shape: 3, bevel: 4, surface: .brushed, base: CausticSurfaceMaterial.brassBody, tint: CausticSurfaceMaterial.brassSpec,
                        grain: 0.6, seed: top ? 8 : 9, specular: 1.2)
                .frame(width: glassW + 22, height: 12)
            if top { ferrule(top: true) }
        }
        .shadow(color: .black.opacity(0.8), radius: 4, y: 3)
        .accessibilityHidden(true)
    }

    /// The seating cup the glass dome sits in: wide enough to swallow the dome tip.
    private func ferrule(top: Bool) -> some View {
        CausticPart(kind: .box, shape: 9, bevel: 9, surface: .brass, base: CausticSurfaceMaterial.brassBody, tint: CausticSurfaceMaterial.brassSpec,
                    grain: 0.6, seed: top ? 11 : 12, specular: 1.0)
            .frame(width: glassW * 0.86, height: 22)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: top ? 2 : 11, bottomLeadingRadius: top ? 11 : 2,
                                              bottomTrailingRadius: top ? 11 : 2, topTrailingRadius: top ? 2 : 11))
    }

    private var readout: some View {
        VStack(spacing: 4) {
            Text("\(min(count, target))")
                .font(CausticType.readout(34, weight: .heavy))
                .monospacedDigit()
                .projectedLight(CausticPalette.candle, bloom: 4)
                .contentTransition(.numericText())
            Rectangle().fill(CausticSurfaceMaterial.brassBody).frame(width: 34, height: 1)
            Text("\(target)")
                .font(CausticType.readout(16, weight: .semibold))
                .monospacedDigit()
                .projectedLight(CausticPalette.ivory.opacity(0.7), bloom: 2)
            Text("SHAKES").font(CausticType.engraved(6.5)).projectedLight(CausticPalette.brass, bloom: 1).padding(.top, 4)
        }
        .frame(width: 70)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Shakes")
        .accessibilityValue("\(min(count, target)) of \(target)")
    }

    private func start() {
        inputs.charge = Float(charge)
        guard motion.isAccelerometerAvailable else { return }
        // Base intensity 1: the live jerk drives the intensity control (a multiplier).
        CausticHaptics.shared.startContinuous("slosh", intensity: 1.0, sharpness: 0.1)
        CausticHaptics.shared.modulate("slosh", intensity: 0, sharpness: 0)
        motion.accelerometerUpdateInterval = 1.0 / 100
        motion.startAccelerometerUpdates(to: .main) { data, _ in
            guard let a = data?.acceleration else { return }
            let raw = SIMD3(a.x, a.y, a.z)
            gravity += (raw - gravity) * 0.08          // low-pass → gravity
            let impulse = raw - gravity                 // high-pass → jerk
            inputs.gravity = SIMD2(Float(gravity.x), Float(gravity.y))
            inputs.impulse += SIMD2(Float(impulse.x), Float(impulse.y)) * 0.8
            let jerk = Float((impulse * impulse).sum().squareRoot())
            CausticHaptics.shared.modulate("slosh", intensity: min(1, jerk * 0.35), sharpness: 0)
            // Any slosh or tilt wakes the sleeping GPU simulation immediately.
            let tilt = abs(Float(gravity.x) - lastGravity.x) + abs(Float(gravity.y) - lastGravity.y)
            if jerk > 0.25 || tilt > 0.015 {
                lastGravity = SIMD2(Float(gravity.x), Float(gravity.y))
                inputs.wake(frames: jerk > 0.25 ? 90 : 45)
            }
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
        inputs.wake(frames: 30)
        Task { try? await Task.sleep(for: .milliseconds(700)); onComplete() }
    }
}
