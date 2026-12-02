import SwiftUI

/// The Wake Check (§6.6): eye-to-eye with the giant 12-blade brass aperture
/// iris. Warm light pours through its narrowing centre as the blades close
/// across the 2-minute window (`01:49`). No tap dismisses it: place your
/// fingers inside the bright ring and twist the blades 120° clockwise against
/// weighted spring detents until the brass pin locks open with a golden click.
struct CausticWakeIris: View {
    let session: WakeSession?
    let onOpen: () -> Void

    @State private var deadline: Date = .now.addingTimeInterval(109)
    @State private var twist = 0.0            // degrees, clockwise positive
    @State private var lastAngle: Double?
    @State private var lastDetent = 0
    /// Last two-finger rotation seen; while set, the rotate gesture owns the twist.
    @State private var lastRotation: Double?
    @State private var dragging = false
    @State private var open = false
    @State private var flood = 0.0
    @State private var side: CGFloat = 340

    private let target = 120.0
    private let detent = 15.0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, deadline.timeIntervalSince(context.date))
            let closing = open ? 0 : 1 - left / WakePlanner.checkWindow
            VStack(spacing: 22) {
                Text(open ? "AWAKE" : "WAKE-UP CHECK")
                    .font(CausticType.engraved(10)).tracking(2)
                    .projectedLight(open ? CausticPalette.gold : CausticPalette.ivory.opacity(0.85), bloom: 3)
                ZStack {
                    iris(closing: closing, size: side)
                        .animation(.linear(duration: 1), value: closing)
                    Text(String(format: "%02d:%02d", Int(left) / 60, Int(left) % 60))
                        .font(CausticType.readout(30, weight: .semibold))
                        .monospacedDigit()
                        .projectedLight(open ? CausticPalette.gold : CausticPalette.ivory, bloom: 6)
                        .opacity(open ? 0 : 1)
                        .accessibilityLabel("\(Int(left)) seconds left")
                }
                .frame(width: side, height: side)
                .contentShape(Circle())
                .gesture(twistGesture, including: open ? .none : .all)
                .simultaneousGesture(RotateGesture(minimumAngleDelta: .degrees(1)).onChanged { v in
                    // Two fingers: the rotation's own deltas drive the blades.
                    let r = v.rotation.degrees
                    apply(twist + (r - (lastRotation ?? r)))
                    lastRotation = r
                }.onEnded { _ in
                    lastRotation = nil
                    if !dragging { release() }
                })
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Brass iris")
                .accessibilityHint("Twist clockwise to confirm you're awake")
                .accessibilityAction(named: "Twist open") { lock() }

                Text(open ? "DAWN" : "TWIST THE IRIS 120° CLOCKWISE")
                    .font(CausticType.engraved(8)).tracking(1.4)
                    .projectedLight(open ? CausticPalette.gold : CausticPalette.brassLit, bloom: 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // Dawn floods the whole chamber from the aperture outward.
            RadialGradient(colors: [CausticPalette.gold.opacity(0.55 * flood), CausticPalette.candle.opacity(0.25 * flood), .clear],
                           center: .center, startRadius: 0, endRadius: 520)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .onAppear {
            if let session, session.phase == .check { deadline = session.backupsStart }
            if DebugScene.active, let raw = UserDefaults.standard.object(forKey: "RiseIrisTwist") as? Double ?? Double(UserDefaults.standard.string(forKey: "RiseIrisTwist") ?? "") {
                twist = raw
            }
        }
    }

    // MARK: Drawing

    private func iris(closing: Double, size: CGFloat) -> some View {
        Canvas { ctx, sz in
            let c = CGPoint(x: sz.width / 2, y: sz.height / 2)
            let R = Double(min(sz.width, sz.height)) / 2
            // Aperture: narrows with time, opens with the twist.
            let opened = twist / target
            let r = R * max(0.08, min(0.86, 0.62 - 0.46 * closing + 0.3 * opened))
            // Warm light pouring through the centre.
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 1.05, y: c.y - r * 1.05, width: r * 2.1, height: r * 2.1)),
                     with: .radialGradient(Gradient(colors: [CausticPalette.gold.opacity(0.9), CausticPalette.candle.opacity(0.55), CausticPalette.deepAmber.opacity(0.15)]),
                                           center: c, startRadius: 0, endRadius: r * 1.05))
            let e = { (a: Double, rad: Double) in CGPoint(x: c.x + cos(a) * rad, y: c.y + sin(a) * rad) }
            let spin = twist * .pi / 180 * 0.25
            for i in 0..<12 {
                let a = Double(i) / 12 * 2 * .pi + spin - closing * 0.5
                let reach = acos(min(1, r / R))
                var blade = Path()
                blade.move(to: e(a, r))
                blade.addLine(to: e(a + reach, R))
                blade.addArc(center: c, radius: R, startAngle: .radians(a + reach), endAngle: .radians(a + reach - 0.95), clockwise: true)
                blade.addLine(to: e(a - 0.55, r * 1.02))
                blade.closeSubpath()
                let shade = 0.55 + 0.25 * (0.5 + 0.5 * cos(a * 2 - 1.1))
                ctx.fill(blade, with: .linearGradient(Gradient(colors: [Color(hex: 0x2A2419).opacity(0.98), CausticPalette.brass.opacity(shade)]),
                                                     startPoint: e(a, r), endPoint: e(a + reach, R)))
                // Lit leading edge of every blade.
                var edge = Path(); edge.move(to: e(a, r)); edge.addLine(to: e(a + reach, R))
                ctx.stroke(edge, with: .color(CausticPalette.brassLit.opacity(0.75)), lineWidth: 0.9)
            }
            // Bright ring the fingers go inside.
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                       with: .color(CausticPalette.gold.opacity(0.9)), lineWidth: 1.4)
            // Outer brass housing with 120° graduations and the twist pointer.
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - R + 4, y: c.y - R + 4, width: (R - 4) * 2, height: (R - 4) * 2)),
                       with: .color(CausticPalette.brassLit), lineWidth: 8)
            for k in 0...8 {
                let a = -Double.pi / 2 + Double(k) * detent * .pi / 180
                var t = Path(); t.move(to: e(a, R - 9)); t.addLine(to: e(a, R + 2))
                ctx.stroke(t, with: .color(Double(k) * detent <= twist ? CausticPalette.gold : Color.black.opacity(0.7)), lineWidth: k == 8 ? 2.4 : 1.2)
            }
            // The brass locking pin travelling around the housing.
            let pin = e(-Double.pi / 2 + twist * .pi / 180, R - 4)
            ctx.fill(Path(ellipseIn: CGRect(x: pin.x - 6, y: pin.y - 6, width: 12, height: 12)),
                     with: .color(open ? CausticPalette.gold : CausticPalette.ivory))
        }
        .shadow(color: CausticPalette.candle.opacity(0.45), radius: 18)
    }

    // MARK: Twist

    private var twistGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                dragging = true
                let c = CGPoint(x: side / 2, y: side / 2)
                let angle = atan2(v.location.y - c.y, v.location.x - c.x) * 180 / .pi
                if lastAngle == nil {
                    // Fingers must go inside the bright ring (not a stray tap on the rim).
                    let start = hypot(v.startLocation.x - c.x, v.startLocation.y - c.y)
                    guard start < side * 0.36 else { return }
                    lastAngle = angle
                    return
                }
                var d = angle - lastAngle!
                if d > 180 { d -= 360 }
                if d < -180 { d += 360 }
                lastAngle = angle
                // One finger turns the ring; a second finger hands it to the rotation.
                if lastRotation == nil { apply(twist + d) }
            }
            .onEnded { _ in
                dragging = false
                if lastRotation == nil { release() }
            }
    }

    private func apply(_ value: Double) {
        guard !open else { return }
        // Weighted: progress resists more the further you turn.
        twist = max(0, min(target, value))
        let k = Int(twist / detent)
        if k != lastDetent {
            if k > lastDetent { CausticHaptics.shared.springDetent() }
            lastDetent = k
        }
        if twist >= target { lock() }
    }

    private func release() {
        lastAngle = nil
        guard !open else { return }
        // The spring pulls the blades back unless the pin locked.
        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { twist = 0 }
        lastDetent = 0
    }

    private func lock() {
        guard !open else { return }
        open = true
        twist = target
        CausticHaptics.shared.goldenClick()
        withAnimation(.easeOut(duration: 0.9)) { flood = 1 }
        AccessibilityNotification.Announcement("Awake. Check passed.").post()
        Task {
            try? await Task.sleep(for: .milliseconds(1100))
            onOpen()
        }
    }
}
