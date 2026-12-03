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
            // The header switches cleanly (no crossfade of two strings over each other).
            Text(header)
                .font(CausticType.engraved(9))
                .tracking(1.2)
                .contentTransition(.identity)
                .projectedLight(mismatch ? CausticPalette.ember : clear ? CausticPalette.gold : CausticPalette.ivory.opacity(0.8), bloom: 3)
                .transaction { $0.animation = nil }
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

            // The diffraction crystal: one faceted dark-quartz bar per code, etched in order,
            // seated on a brushed brass rail.
            ZStack(alignment: .bottom) {
                CausticPart(shape: 2, bevel: 2, surface: .brushed, base: CausticSurfaceMaterial.brassDark, tint: CausticSurfaceMaterial.brassSpec, seed: 111, specular: 1.0)
                    .frame(height: 7)
                    .offset(y: 5)
                HStack(spacing: 10) {
                    ForEach(0..<total, id: \.self) { i in
                        CausticQuartzBar(current: i == index && !clear, clear: clear) {
                            if etched.indices.contains(i) {
                                CausticDiffractionBars(payload: etched[i])
                            } else if let silhouette = codes.indices.contains(i) ? codes[i] : nil {
                                // Micro-etched silhouette of the saved code.
                                CausticDiffractionBars(payload: silhouette, color: CausticPalette.brass.opacity(0.35))
                            } else {
                                Text("ANY CODE").font(CausticType.engraved(6)).engravedCut(CausticPalette.brassLit, lit: 0.3)
                            }
                        }
                        .frame(width: total == 1 ? 190 : 96, height: 46)
                    }
                }
            }
            .padding(.horizontal, 30)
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

/// A faceted bar of smoked dark quartz: chamfered ends, a table facet and
/// crown facets catching the key light, the code etched into its body.
struct CausticQuartzBar<Content: View>: View {
    var current: Bool
    var clear: Bool
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            CausticPart(kind: .chamfer, shape: 10, bevel: 9, surface: .glass, base: CausticSurfaceMaterial.quartz,
                        tint: clear ? CausticPalette.gold : current ? CausticPalette.candle : CausticSurfaceMaterial.glassSheen,
                        seed: 112, emission: clear ? 0.16 : 0, specular: current || clear ? 1.6 : 1.0)
            // Facet lines: table and crown edges.
            Canvas { ctx, size in
                let w = size.width, h = size.height, c = 10.0, t = 9.0
                var table = Path()
                table.addLines([CGPoint(x: c + t * 0.6, y: t), CGPoint(x: w - c - t * 0.6, y: t), CGPoint(x: w - t, y: c + t * 0.4),
                                CGPoint(x: w - t, y: h - c - t * 0.4), CGPoint(x: w - c - t * 0.6, y: h - t), CGPoint(x: c + t * 0.6, y: h - t),
                                CGPoint(x: t, y: h - c - t * 0.4), CGPoint(x: t, y: c + t * 0.4)])
                table.closeSubpath()
                ctx.stroke(table, with: .color(CausticSurfaceMaterial.brassSpec.opacity(0.22)), lineWidth: 0.6)
                for (a, b) in [(CGPoint(x: c, y: 0), CGPoint(x: c + t * 0.6, y: t)), (CGPoint(x: w - c, y: 0), CGPoint(x: w - c - t * 0.6, y: t)),
                               (CGPoint(x: c, y: h), CGPoint(x: c + t * 0.6, y: h - t)), (CGPoint(x: w - c, y: h), CGPoint(x: w - c - t * 0.6, y: h - t))] {
                    var e = Path(); e.move(to: a); e.addLine(to: b)
                    ctx.stroke(e, with: .color(CausticSurfaceMaterial.brassSpec.opacity(0.18)), lineWidth: 0.5)
                }
            }
            content.padding(.horizontal, 14).padding(.vertical, 11)
        }
        .shadow(color: .black.opacity(0.7), radius: 5, y: 4)
        .shadow(color: (clear ? CausticPalette.gold : CausticPalette.candle).opacity(clear ? 0.45 : current ? 0.25 : 0), radius: 8)
    }
}
