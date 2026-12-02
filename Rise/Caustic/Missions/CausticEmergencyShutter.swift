import SwiftUI

/// Emergency Stop (§4): the matte dark-iron Shutter Seal in the lower-right
/// recessed titanium bezel (`SHUTTER · 30s`, etched dimly). Hold it 30 unbroken
/// seconds: two cast-iron blast louvers grind inward from top and bottom,
/// crushing the beam, `30 … 01` etched in stark ivory across the closing iron,
/// a labored ratchet each second over a continuous low rumble (0.35 / 0.12).
/// Release early: the louvers snap back with a recoil clank, reset to 30.
/// Hold all 30: the plates slam sealed, the light dies into cold ash.
struct CausticEmergencyShutter: View {
    @Binding var progress: Double
    @Binding var held: Bool
    let onSeal: () -> Void

    static let duration = 30.0

    @State private var startedAt: Date?
    @State private var lastSecond = 30
    @State private var sealed = false
    @State private var ash = 0.0
    @State private var loop: Task<Void, Never>?
    @State private var frozen = false

    private var remaining: Int { max(1, Int(ceil(Self.duration * (1 - progress)))) }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack {
                if progress > 0 || sealed {
                    louvers(height: h, width: geo.size.width)
                }
                if ash > 0 { CausticAsh(amount: ash).allowsHitTesting(false) }
            }
            .frame(width: geo.size.width, height: h)
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .overlay(alignment: .bottomTrailing) { seal.padding(.trailing, 18).padding(.bottom, 26) }
        .onDisappear { loop?.cancel(); CausticHaptics.shared.stopContinuous("shutter") }
        #if DEBUG
        .task {
            // Simulator: the seal held for N seconds, then frozen (RiseShutterHold).
            let s = UserDefaults.standard.double(forKey: "RiseShutterHold")
            guard s > 0 else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if s >= Self.duration {
                begin()
                return
            }
            frozen = true
            held = true
            progress = s / Self.duration
        }
        #endif
    }

    // MARK: Seal

    private var seal: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(LinearGradient(colors: [CausticPalette.titanium, Color(hex: 0x0E0F11)], startPoint: .top, endPoint: .bottom))
                .frame(width: 92, height: 48)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.black, lineWidth: 2))
            Circle()
                .fill(RadialGradient(colors: [CausticPalette.ironEdge, CausticPalette.iron], center: .topLeading, startRadius: 0, endRadius: 30))
                .frame(width: 34, height: 34)
                .overlay(Circle().strokeBorder(Color.white.opacity(held ? 0.12 : 0.05), lineWidth: 1))
                .scaleEffect(held ? 0.93 : 1)
                .offset(x: -22)
            Text("SHUTTER\n30s")
                .font(CausticType.engraved(6.5))
                .multilineTextAlignment(.leading)
                .engravedCut(CausticPalette.slateDim, lit: 0.2)
                .offset(x: 18)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !held { begin() } }
            .onEnded { _ in release() })
        .accessibilityElement()
        .accessibilityLabel("Emergency shutter")
        .accessibilityHint("Press and hold for 30 seconds to stop the alarm without the mission. It's logged.")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Louvers

    private func louvers(height h: CGFloat, width w: CGFloat) -> some View {
        let travel = h / 2 * progress
        return ZStack {
            plate(width: w, height: travel, top: true)
                .frame(maxHeight: .infinity, alignment: .top)
            plate(width: w, height: travel, top: false)
                .frame(maxHeight: .infinity, alignment: .bottom)
            if !sealed {
                Text(String(format: "%02d", remaining))
                    .font(.system(size: 64, weight: .heavy, design: .serif))
                    .monospacedDigit()
                    .foregroundStyle(CausticPalette.ivory)
                    .shadow(color: .black, radius: 1, y: 1)
                    .position(x: w / 2, y: max(40, travel - 52))
                    .contentTransition(.numericText(countsDown: true))
                    .accessibilityLabel("\(remaining) seconds")
            }
        }
    }

    private func plate(width w: CGFloat, height: CGFloat, top: Bool) -> some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .linearGradient(Gradient(colors: top ? [CausticPalette.iron, CausticPalette.ironEdge] : [CausticPalette.ironEdge, CausticPalette.iron]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            // Horizontal louver slats and rivets.
            var y = top ? size.height : 0.0
            let step = 34.0
            while top ? y > 0 : y < size.height {
                var line = Path(); line.move(to: CGPoint(x: 0, y: y)); line.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(line, with: .color(.black.opacity(0.8)), lineWidth: 2)
                ctx.stroke(line.offsetBy(dx: 0, dy: top ? -2 : 2), with: .color(Color.white.opacity(0.05)), lineWidth: 1)
                for x in stride(from: 18.0, to: size.width, by: 64) {
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y + (top ? -12 : 8), width: 4, height: 4)), with: .color(Color.white.opacity(0.08)))
                }
                y += top ? -step : step
            }
            // The leading edge crushing the beam: a hot amber line where light is pinched.
            let edgeY = top ? size.height - 1 : 1
            var edge = Path(); edge.move(to: CGPoint(x: 0, y: edgeY)); edge.addLine(to: CGPoint(x: size.width, y: edgeY))
            ctx.stroke(edge, with: .color(CausticPalette.candle.opacity(sealed ? 0 : 0.35 * (1 - progress))), lineWidth: 1.5)
            _ = rect
        }
        .frame(width: w, height: max(0, height))
        .shadow(color: .black, radius: 10, y: top ? 6 : -6)
    }

    // MARK: Hold logic

    private func begin() {
        guard !sealed else { return }
        held = true
        startedAt = Date()
        lastSecond = 30
        CausticHaptics.shared.startContinuous("shutter", intensity: 0.35, sharpness: 0.12)
        loop?.cancel()
        loop = Task { @MainActor in
            while !Task.isCancelled, held, let startedAt {
                let t = Date().timeIntervalSince(startedAt)
                withAnimation(.linear(duration: 0.05)) { progress = min(1, t / Self.duration) }
                let r = remaining
                if r != lastSecond {
                    lastSecond = r
                    CausticHaptics.shared.ironRatchet()
                }
                if t >= Self.duration {
                    slam()
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func release() {
        guard held, !sealed, !frozen else { return }
        held = false
        loop?.cancel()
        CausticHaptics.shared.stopContinuous("shutter")
        if progress > 0.002 { CausticHaptics.shared.ironRecoil() }
        // Snap violently back open, reset to 30.
        withAnimation(.spring(response: 0.22, dampingFraction: 0.55)) { progress = 0 }
        startedAt = nil
        lastSecond = 30
    }

    private func slam() {
        sealed = true
        held = false
        progress = 1
        CausticHaptics.shared.stopContinuous("shutter")
        CausticHaptics.shared.ironSeal()
        withAnimation(.easeOut(duration: 1.6)) { ash = 1 }
        Task {
            try? await Task.sleep(for: .milliseconds(1400))
            onSeal()
        }
    }
}

/// Cold ash smoke drifting off the sealed iron.
struct CausticAsh: View {
    let amount: Double

    var body: some View {
        Canvas { ctx, size in
            var rng = SplitMix(seed: 42)
            for _ in 0..<160 {
                let x = rng.unit() * size.width
                let y = size.height / 2 + (rng.unit() - 0.5) * 60 - amount * rng.unit() * 220
                let r = 1 + rng.unit() * 3
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)),
                         with: .color(Color(white: 0.45).opacity((1 - amount * 0.7) * 0.5 * rng.unit())))
            }
        }
    }
}
