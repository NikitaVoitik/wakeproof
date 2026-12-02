import SwiftUI

/// Scan — The Diffraction Slit (§5.8). A horizontal crystal aperture between
/// matte black baffles, the live view bisected by the amber laser hair, the
/// saved code's micro-etched silhouette beneath. Vision corner brackets snap
/// onto the printed bars; over 0.4 s the bars pull out of the video into the
/// crystal as golden diffraction lines (optical-lock haptic). A wrong code
/// flashes dim crimson `DIFFERENT CODE`. Hard: 1 → 3 distinct saved codes.
struct CausticDiffractionScan: View {
    let spec: CausticSpec
    /// Expected payloads in order; empty means any code (Easy, or none saved).
    let codes: [String]
    let onComplete: () -> Void

    @State private var rig = CausticCameraRig()
    @State private var index = 0
    @State private var etched: [String] = []
    @State private var pulling: String?
    @State private var pull = 0.0
    @State private var mismatch = false
    @State private var clear = false

    private var expected: String? { codes.indices.contains(index) ? codes[index] : nil }
    private var total: Int { max(codes.count, 1) }

    var body: some View {
        VStack(spacing: 14) {
            Text(header)
                .font(CausticType.engraved(9))
                .tracking(1.2)
                .projectedLight(mismatch ? CausticPalette.ember : clear ? CausticPalette.gold : CausticPalette.ivory.opacity(0.8), bloom: 3)
                .animation(.easeOut(duration: 0.15), value: mismatch)
            ZStack {
                CausticSlitAperture(rig: rig, locked: pulling != nil || clear, mismatch: mismatch)
                // Bars pulled optically out of the video toward the crystal.
                if let pulling {
                    CausticDiffractionBars(payload: pulling)
                        .frame(height: 90 - 60 * pull)
                        .padding(.horizontal, 60 + 30 * pull)
                        .offset(y: 150 * pull)
                        .opacity(1 - pull * 0.3)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 150)
            .padding(.horizontal, 22)

            // The diffraction crystal: one glass bar per code, etched in order.
            HStack(spacing: 10) {
                ForEach(0..<total, id: \.self) { i in
                    ZStack {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(clear ? CausticPalette.gold.opacity(0.18) : Color(white: 0.05))
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(i == index && !clear ? CausticPalette.candle : CausticPalette.brass.opacity(0.5), lineWidth: 1))
                        if etched.indices.contains(i) {
                            CausticDiffractionBars(payload: etched[i]).padding(4)
                        } else if let silhouette = codes.indices.contains(i) ? codes[i] : nil {
                            // Micro-etched silhouette of the saved code.
                            CausticDiffractionBars(payload: silhouette, color: CausticPalette.brass.opacity(0.35)).padding(4).shadow(radius: 0)
                        } else {
                            Text("ANY CODE").font(CausticType.engraved(6)).projectedLight(CausticPalette.brass, bloom: 1)
                        }
                    }
                    .frame(width: total == 1 ? 180 : 92, height: 40)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Codes etched \(etched.count) of \(total)")
        }
        .task {
            rig.onCode = { payload in receive(payload) }
            await rig.start(scanCodes: true)
            #if DEBUG
            if let fake = UserDefaults.standard.string(forKey: "RiseFakeScan"), !fake.isEmpty {
                // Simulator: a wrong code first (when one is expected), then the right ones.
                try? await Task.sleep(for: .milliseconds(900))
                if !codes.isEmpty, !UserDefaults.standard.bool(forKey: "RiseHoldSolved") {
                    // Plain scene: a different code keeps arriving (the crimson state).
                    while !Task.isCancelled { rig.simulate(payload: "WRONG-" + fake); try? await Task.sleep(for: .milliseconds(950)) }
                }
                for c in (codes.isEmpty ? [fake] : codes) {
                    rig.simulate(payload: c)
                    try? await Task.sleep(for: .milliseconds(1500))
                }
            }
            #endif
        }
        .onDisappear { rig.stop() }
    }

    private var header: String {
        if clear { return "CRYSTAL CLEAR" }
        if mismatch { return "DIFFERENT CODE" }
        if codes.isEmpty { return "ANY CODE UNDER THE HAIR" }
        return codes.count > 1 ? "SAVED CODE \(index + 1) OF \(codes.count)" : "YOUR SAVED CODE"
    }

    private func receive(_ payload: String) {
        guard pulling == nil, !clear else { return }
        if let expected, payload != expected {
            guard !mismatch else { return }
            mismatch = true
            CausticHaptics.shared.dullThud()
            Task { try? await Task.sleep(for: .milliseconds(900)); mismatch = false }
            return
        }
        if codes.isEmpty == false, etched.contains(payload) { return }
        pulling = payload
        pull = 0
        CausticHaptics.shared.opticalLock()
        withAnimation(.easeIn(duration: 0.4)) { pull = 1 }
        Task {
            try? await Task.sleep(for: .milliseconds(420))
            etched.append(payload)
            pulling = nil
            index += 1
            if index >= total {
                withAnimation(.easeOut(duration: 0.35)) { clear = true }
                rig.stop()
                try? await Task.sleep(for: .milliseconds(650))
                #if DEBUG
                if UserDefaults.standard.bool(forKey: "RiseHoldSolved") { return }
                #endif
                onComplete()
            }
        }
    }
}
