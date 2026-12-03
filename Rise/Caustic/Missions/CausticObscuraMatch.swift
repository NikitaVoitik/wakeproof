import SwiftUI

/// Photo — The Camera Obscura Match (§5.7). A circular brass-rimmed viewport
/// showing live dark-adapted video under a translucent amber-etched ghost plate
/// (Sobel edge contours of your reference). Aligning reality with the ghost
/// rotates the brass focus collar from cold iron → amber → gold while a
/// rangefinder haptic ticks faster; crossing the threshold fires a golden
/// negative exposure flash and the plate locks transparent.
struct CausticObscuraMatch: View {
    let spec: CausticSpec
    let photoID: String?
    let onComplete: () -> Void

    @State private var rig = CausticCameraRig()
    @State private var closeness = 0.0
    @State private var flash = 0.0
    @State private var locked = false
    @State private var reference: UIImage?

    var body: some View {
        if photoID == nil || (!CausticCameraRig.hasCamera && !rig.fake) {
            VStack(spacing: 8) {
                Text("NO SAVED SPOT · THE PRISM INSTEAD").font(CausticType.engraved(7)).projectedLight(CausticPalette.ember, bloom: 2)
                CausticMathPrism(spec: CausticSpec(MissionStep(kind: .math, difficulty: spec.step.difficulty)), onComplete: onComplete)
            }
        } else {
            viewport
        }
    }

    private var viewport: some View {
        VStack(spacing: 16) {
            ZStack {
                CausticViewfinder(rig: rig, lift: 0.45)
                if let reference {
                    // The amber-etched ghost plate of the saved spot.
                    Image(uiImage: reference)
                        .resizable()
                        .scaledToFill()
                        .layerEffect(ShaderLibrary.causticGhostPlate(.float(locked ? 0 : 0.85)), maxSampleOffset: CGSize(width: 1, height: 1))
                        .allowsHitTesting(false)
                }
                Circle().fill(CausticPalette.gold.opacity(flash))
            }
            .frame(width: 264, height: 264)
            .clipShape(Circle())
            .overlay {
                // The inner glass edge: a thin vignette where the image meets the barrel.
                Circle().strokeBorder(RadialGradient(colors: [.clear, .black.opacity(0.7)], center: .center, startRadius: 118, endRadius: 132), lineWidth: 16)
                    .allowsHitTesting(false)
            }
            .padding(42)
            .background {
                CausticFocusBarrel(closeness: closeness, locked: locked)
                    .animation(.easeOut(duration: 0.4), value: closeness)
            }
            .overlay(alignment: .bottomTrailing) {
                CausticTorchToggle(on: rig.torch) { rig.setTorch(!rig.torch) }.offset(x: -4, y: -4)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Camera obscura")
            .accessibilityValue("Match \(Int(closeness * 100)) percent")
            Text(locked ? "SPOT LOCKED" : "MATCH \(Int(closeness * 100))% · NEED \(Int((1 - spec.photoThreshold / 1.2) * 100))%")
                .font(CausticType.readout(11, weight: .semibold))
                .monospacedDigit()
                .projectedLight(closeness > 0.75 ? CausticPalette.gold : CausticPalette.ivory.opacity(0.75), bloom: 3)
        }
        .task { await run() }
        .onDisappear { rig.stop() }
    }

    private func run() async {
        reference = photoID.flatMap(PhotoStore.thumbnail) ?? (rig.fake ? CausticCameraRig.fakeFrame().map { UIImage(cgImage: $0) } : nil)
        await rig.start(scanCodes: false)
        var lastTick = Date.distantPast
        // On-device feature-print comparison at 5 fps (battery and thermal calm).
        while !Task.isCancelled, !locked {
            try? await Task.sleep(for: .milliseconds(200))
            guard let photoID, let still = rig.still() else { continue }
            var distance = await PhotoStore.distance(from: photoID, to: still)
            #if DEBUG
            // Simulator: no stored feature print; pretend a match score (RisePhotoMatch 0…1).
            if distance == nil, rig.fake, let m = UserDefaults.standard.object(forKey: "RisePhotoMatch").flatMap({ Double("\($0)") }) {
                distance = Float((1 - m) * 1.2)
            }
            #endif
            if let d = distance {
                closeness = Double(max(0, min(1, 1 - d / 1.2)))
                if d <= spec.photoThreshold {
                    lock()
                    return
                }
            }
            // Rangefinder proximity: ticks faster as the score climbs.
            let interval = 1.0 - closeness * 0.85
            if Date().timeIntervalSince(lastTick) > interval {
                lastTick = Date()
                CausticHaptics.shared.rangefinderTick(Float(closeness))
            }
        }
    }

    private func lock() {
        locked = true
        CausticHaptics.shared.opticalLock()
        withAnimation(.easeOut(duration: 0.1)) { flash = 0.9 }
        withAnimation(.easeOut(duration: 0.7).delay(0.1)) { flash = 0 }
        rig.stop()
        Task { try? await Task.sleep(for: .milliseconds(800)); onComplete() }
    }
}

/// The knurled brass lens barrel around the obscura viewport. Its grip ring and
/// engraved focus-distance scale turn against a fixed index as reality comes
/// into register with the ghost plate; the metal warms from cold iron through
/// amber to gold.
struct CausticFocusBarrel: View, Animatable {
    var closeness: Double
    var locked: Bool

    var animatableData: Double {
        get { closeness }
        set { closeness = newValue }
    }

    private static let marks: [(String, Double)] = [("∞", 0), ("10", 26), ("5", 50), ("3", 72), ("2", 94), ("1.5", 114), ("1", 134), ("0.7", 156)]

    /// Scale rotation (degrees): the barrel turns as the match climbs.
    private var turn: Double { -closeness * 150 }

    private var metal: (base: Color, tint: Color) {
        if closeness < 0.4 { return (Color(hex: 0x3A3733), CausticSurfaceMaterial.ironSpec) }
        if closeness < 0.75 { return (CausticSurfaceMaterial.brassBody, CausticSurfaceMaterial.brassSpec) }
        return (Color(hex: 0xA8874A), CausticSurfaceMaterial.moltenGold)
    }

    var body: some View {
        ZStack {
            // Knurled grip ring.
            CausticPart(kind: .ring, shape: 0.86, bevel: 5, surface: .brass, base: metal.base, tint: metal.tint,
                        grain: 0.6, knurl: 96, knurlPhase: closeness * 2.6, seed: 91, specular: 1.0)
            // A machined step down to the distance scale.
            Circle().stroke(.black.opacity(0.85), lineWidth: 2).padding(24)
            // The distance-scale ring, brushed and engraved.
            CausticPart(kind: .ring, shape: 0.80, bevel: 3, surface: .brass, base: metal.base.opacity(0.95), tint: metal.tint,
                        grain: 0.5, seed: 92, specular: 0.8)
                .padding(25)
            ZStack {
                ForEach(0..<64, id: \.self) { i in
                    let major = i % 4 == 0
                    Rectangle().fill(.black.opacity(0.85))
                        .frame(width: major ? 1.4 : 0.8, height: major ? 8 : 4)
                        .overlay(alignment: .trailing) { Rectangle().fill(metal.tint.opacity(0.35)).frame(width: 0.5) }
                        .offset(y: -151 + (major ? 4 : 2))
                        .rotationEffect(.degrees(Double(i) * 360 / 64))
                }
                ForEach(Self.marks, id: \.0) { mark in
                    Text(mark.0)
                        .font(CausticType.readout(10, weight: .bold))
                        .causticEtched(Color(hex: 0x1A1612), depth: 0.7)
                        .offset(y: -136)
                        .rotationEffect(.degrees(mark.1))
                }
            }
            .rotationEffect(.degrees(turn))
            // Fixed index: an engraved, amber-filled pointer on the stationary inner seat.
            CausticPart(kind: .ring, shape: 0.94, bevel: 2, surface: .iron, base: CausticSurfaceMaterial.castIron, tint: CausticSurfaceMaterial.ironSpec, seed: 93)
                .padding(40)
            Triangle()
                .fill(closeness > 0.75 ? CausticPalette.gold : CausticPalette.candle)
                .frame(width: 9, height: 7)
                .shadow(color: CausticPalette.candle, radius: 3)
                .offset(y: -168)
        }
        .frame(width: 348, height: 348)
        .shadow(color: .black.opacity(0.8), radius: 14, y: 10)
        .shadow(color: closeness > 0.75 || locked ? CausticPalette.candle.opacity(0.4) : .clear, radius: 10)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Triangle: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            p.closeSubpath(); return p
        }
    }
}
