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

    private var collarColor: Color {
        closeness < 0.4 ? CausticPalette.ironEdge : closeness < 0.75 ? CausticPalette.candle : CausticPalette.gold
    }

    private var viewport: some View {
        VStack(spacing: 18) {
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
            .frame(width: 290, height: 290)
            .clipShape(Circle())
            .overlay {
                // Brass focus collar: graduations rotate with the match score.
                ZStack {
                    Circle().strokeBorder(collarColor, lineWidth: 12)
                        .shadow(color: closeness > 0.75 ? CausticPalette.candle : .clear, radius: 8)
                    ForEach(0..<36, id: \.self) { i in
                        Rectangle().fill(Color.black.opacity(0.6)).frame(width: 1, height: 10)
                            .offset(y: -139).rotationEffect(.degrees(Double(i) * 10 + closeness * 160))
                    }
                }
                .animation(.easeOut(duration: 0.4), value: closeness)
            }
            .overlay(alignment: .bottomTrailing) {
                CausticTorchToggle(on: rig.torch) { rig.setTorch(!rig.torch) }.offset(x: 6, y: 6)
            }
            Text(locked ? "SPOT LOCKED" : "MATCH \(Int(closeness * 100))% · NEED \(Int((1 - spec.photoThreshold / 1.2) * 100))%")
                .font(CausticType.readout(10, weight: .medium))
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
