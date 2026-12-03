import SwiftUI

/// Hold — The Thermal Capacitor (§5.9). A thick smoked-obsidian lens dead
/// centre in the blocked beam, ringed by engraved concentric brass heat
/// graduations. Your thumb seeds a real-time Metal heat-diffusion PDE that
/// blooms blackbody caustics outward from under the skin (cherry ember →
/// copper → incandescent gold) while the rings ignite and a continuous
/// turbine haptic climbs in pitch. Release drains the heat back to cold stone.
/// On Hard an orbiting amber focal point must be tracked. 100% turns the lens
/// critically transparent and blooms gold down the beam.
struct CausticThermalCapacitor: View {
    let spec: CausticSpec
    let onComplete: () -> Void

    @State private var inputs = ThermalInputs()
    @State private var charge = 0.0
    @State private var touching = false
    /// Resets on end *and* on a system cancel (onEnded never runs for a cancel).
    @GestureState private var pressing = false
    @State private var touch = CGPoint(x: 0.5, y: 0.5)
    @State private var orbit = 0.0
    @State private var onTarget = true
    @State private var critical = false
    @State private var loop: Task<Void, Never>?

    private let lens: CGFloat = 256
    private let housing: CGFloat = 30
    private let rings = 8

    private var focal: CGPoint {
        CGPoint(x: 0.5 + 0.26 * cos(orbit), y: 0.5 + 0.26 * sin(orbit))
    }

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                // Smoked obsidian stone.
                Circle().fill(RadialGradient(colors: [Color(hex: 0x141210), Color(hex: 0x050505)], center: .center, startRadius: 0, endRadius: lens / 2))
                CausticThermalView(inputs: inputs)
                    .clipShape(Circle())
                    .opacity(critical ? 0.25 : 1)
                // Critically transparent: calm golden bloom through the glass.
                if critical {
                    Circle().fill(RadialGradient(colors: [CausticPalette.gold.opacity(0.65), CausticPalette.candle.opacity(0.15), .clear], center: .center, startRadius: 0, endRadius: lens / 2))
                        .transition(.opacity)
                }
                // Concentric heat graduations engraved into the glass, igniting outward with the charge.
                ForEach(0..<rings, id: \.self) { i in
                    let lit = charge * Double(rings) > Double(i)
                    let d = lens * (0.32 + 0.62 * CGFloat(i) / CGFloat(rings - 1))
                    ZStack {
                        Circle().stroke(.black.opacity(0.85), lineWidth: 1.4).offset(x: -0.4, y: -0.6)
                        Circle().stroke(lit ? ringColor(i) : CausticSurfaceMaterial.brassSpec.opacity(0.16), lineWidth: lit ? 1.3 : 0.6)
                            .shadow(color: lit ? CausticPalette.candle.opacity(0.6) : .clear, radius: 3)
                    }
                    .frame(width: d, height: d)
                }
                // The thick lens's ground bevel and polished face (only its light adds).
                CausticPart(kind: .disc, bevel: 22, surface: .glass, base: CausticSurfaceMaterial.obsidian, tint: CausticSurfaceMaterial.glassSheen, seed: 121, specular: 1.5)
                    .blendMode(.plusLighter)
                // Hard: the slowly orbiting amber focal point.
                if spec.holdDrifts && !critical {
                    Circle()
                        .strokeBorder(onTarget ? CausticPalette.gold : CausticPalette.amber.opacity(0.7), lineWidth: 1.5)
                        .frame(width: 64, height: 64)
                        .shadow(color: CausticPalette.amber, radius: onTarget ? 8 : 3)
                        .position(x: focal.x * lens, y: focal.y * lens)
                }
            }
            .frame(width: lens, height: lens)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($pressing) { _, s, _ in s = true }
                .onChanged { v in
                    touch = CGPoint(x: v.location.x / lens, y: v.location.y / lens)
                    if !touching { begin() }
                }
                .onEnded { _ in end() })
            .onChange(of: pressing) { _, down in if !down, touching { end() } }
            .accessibilityElement()
            .accessibilityLabel("Thermal lens")
            .accessibilityValue("\(Int(charge * 100)) percent")
            .accessibilityHint("Press and hold for \(Int(spec.holdSeconds)) seconds")
            .padding(housing)
            .background { CausticLensHousing(lens: lens, housing: housing, charge: charge) }
            .frame(maxWidth: .infinity)
            .background { CausticBenchBeam().frame(height: 46) }

            Text(critical ? "CRITICAL · TRANSPARENT" : "\(Int(charge * 100))% · HOLD \(Int(spec.holdSeconds))s\(spec.holdDrifts ? " · TRACK THE FOCUS" : "")")
                .font(CausticType.readout(11, weight: .medium))
                .monospacedDigit()
                .projectedLight(charge > 0.66 ? CausticPalette.gold : charge > 0.2 ? CausticPalette.candle : CausticPalette.ivory.opacity(0.7), bloom: 3)
        }
        .onDisappear { loop?.cancel(); CausticHaptics.shared.stopContinuous("thermal") }
        #if DEBUG
        .task {
            // Simulator: a thumb held near the centre until the given charge (RiseFakeHold 0…1).
            let target = UserDefaults.standard.double(forKey: "RiseFakeHold")
            guard target > 0 else { return }
            try? await Task.sleep(for: .milliseconds(500))
            touch = spec.holdDrifts ? focal : CGPoint(x: 0.47, y: 0.55)
            begin()
            while charge < min(target, 0.999), !Task.isCancelled {
                if spec.holdDrifts { touch = focal }
                try? await Task.sleep(for: .milliseconds(30))
            }
            if target < 1 { loop?.cancel(); loop = nil; CausticHaptics.shared.stopContinuous("thermal"); inputs.awakeFrames = 1_000_000 }
        }
        #endif
    }

    private func ringColor(_ i: Int) -> Color {
        let f = Double(i) / Double(rings - 1)
        return f < 0.35 ? CausticPalette.ember : f < 0.7 ? CausticPalette.candle : CausticPalette.gold
    }

    private func begin() {
        guard !critical else { return }
        touching = true
        inputs.heating = true
        // Full-scale player; the intensity control (a multiplier) carries the climb.
        CausticHaptics.shared.startContinuous("thermal", intensity: 1.0, sharpness: 0.1)
        CausticHaptics.shared.modulate("thermal", intensity: Float(0.35 + 0.55 * charge), sharpness: Float(0.8 * charge))
        runLoop()
    }

    private func end() {
        touching = false
        inputs.heating = false
        CausticHaptics.shared.stopContinuous("thermal")
        runLoop()
    }

    /// Ticks only while heating or draining; the lens is static at rest.
    private func runLoop() {
        guard loop == nil else { return }
        loop = Task { @MainActor in
            var last = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                let now = Date()
                let dt = now.timeIntervalSince(last)
                last = now
                if spec.holdDrifts { orbit += dt * 0.55 }
                onTarget = !spec.holdDrifts || hypot(touch.x - focal.x, touch.y - focal.y) < 0.16
                if touching && onTarget {
                    charge = min(1, charge + dt / spec.holdSeconds)
                } else {
                    // Heat drains rapidly back into cold black stone.
                    charge = max(0, charge - dt * (touching ? 0.25 : 0.9))
                }
                inputs.touch = SIMD2(Float(touch.x), Float(touch.y))
                inputs.heating = touching && onTarget
                inputs.charge = Float(charge)
                inputs.awakeFrames = 60
                if touching {
                    // Turbine climbing in pitch with the charge.
                    CausticHaptics.shared.modulate("thermal", intensity: Float(0.35 + 0.55 * charge), sharpness: Float(0.8 * charge))
                }
                if charge >= 1 {
                    reachCritical()
                    break
                }
                if !touching && charge <= 0 { break }
            }
            loop = nil
        }
    }

    private func reachCritical() {
        touching = false
        inputs.heating = false
        inputs.critical = 1
        CausticHaptics.shared.stopContinuous("thermal")
        CausticHaptics.shared.crystalSwell()
        withAnimation(.easeOut(duration: 0.6)) { critical = true }
        Task {
            try? await Task.sleep(for: .milliseconds(800))
            onComplete()
        }
    }
}

/// The machined brass housing the thermal lens is seated in: a beveled outer
/// ring, a stepped inner seat and two mounting lugs bolted to the bench beam.
struct CausticLensHousing: View {
    let lens: CGFloat
    let housing: CGFloat
    let charge: Double

    var body: some View {
        let d = lens + housing * 2
        ZStack {
            // Mounting lugs, bolted to the bench beam.
            ForEach([-1.0, 1.0], id: \.self) { side in
                ZStack {
                    CausticPart(shape: 4, bevel: 4, surface: .brushed, base: CausticSurfaceMaterial.brassBody, tint: CausticSurfaceMaterial.brassSpec, seed: 130 + side, specular: 1.1)
                    ForEach([-1.0, 1.0], id: \.self) { v in
                        CausticPart(kind: .disc, bevel: 3, surface: .brass, base: CausticSurfaceMaterial.brassDark, seed: 132 + v, specular: 1.3)
                            .frame(width: 9, height: 9)
                            .overlay(Rectangle().fill(.black.opacity(0.75)).frame(width: 7, height: 1.2).rotationEffect(.degrees(30 * v * side)))
                            .offset(y: v * 11)
                    }
                    .offset(x: side * -3)
                }
                .frame(width: 34, height: 40)
                .offset(x: side * (d / 2 + 10))
            }
            // Outer machined ring with a beveled lip.
            CausticPart(kind: .ring, shape: lens / d + 0.06, bevel: 6, surface: .brass, base: CausticSurfaceMaterial.brassBody, tint: CausticSurfaceMaterial.brassSpec,
                        grain: 0.6, seed: 135, specular: 1.1)
                .frame(width: d, height: d)
            // Stepped seat ring, warmed by the lens's heat.
            CausticPart(kind: .ring, shape: 0.9, bevel: 3, recessed: true, surface: .brass, base: CausticSurfaceMaterial.brassDark,
                        tint: charge > 0.6 ? CausticPalette.candle : CausticSurfaceMaterial.brassSpec, seed: 136, shadow: 3, emission: 0.05 * charge, specular: 0.9)
                .frame(width: lens + 14, height: lens + 14)
            Circle().stroke(.black.opacity(0.9), lineWidth: 1.5).frame(width: lens + 1, height: lens + 1)
        }
        .shadow(color: .black.opacity(0.75), radius: 12, y: 8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The dark cast-iron optical bench beam the instrument is mounted on.
struct CausticBenchBeam: View {
    var body: some View {
        ZStack {
            CausticPart(shape: 3, bevel: 5, surface: .iron, base: Color(hex: 0x1E1E20), tint: CausticSurfaceMaterial.ironSpec, grain: 0.5, seed: 140, specular: 0.9)
            // A machined T-slot running the length of the beam.
            CausticPart(shape: 1, bevel: 2, recessed: true, surface: .iron, base: Color(hex: 0x0B0B0C), seed: 141, shadow: 2)
                .frame(height: 8)
        }
        .shadow(color: .black.opacity(0.7), radius: 8, y: 6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
