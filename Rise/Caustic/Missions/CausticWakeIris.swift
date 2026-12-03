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
    @State private var lastDetent = 0
    @State private var regrip: Task<Void, Never>?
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
                .overlay {
                    // One finger circling, or two fingers twisting, anywhere inside the
                    // housing; UIKit recognisers run side by side so neither cancels the other.
                    CausticTwistSurface(enabled: !open,
                                        onTwist: { d in
                                            regrip?.cancel(); regrip = nil
                                            apply(twist + CausticIrisSpring.resist(delta: d * CausticFeel.scrubGain, twist: twist, target: target))
                                        },
                                        onRelease: release)
                }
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
        ZStack {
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
                    // Blued-dark brass blades, each lit by the key light across its face.
                    let n = SIMD3(cos(a + 0.6) * 0.35, sin(a + 0.6) * 0.35, 1.0)
                    ctx.fill(blade, with: .shader(CausticPart.face(normal: n, grain: 0.3, seed: Double(i) * 1.3, fog: 0, specular: 0.6,
                                                                  base: Color(hex: 0x4A3D2B), tint: CausticSurfaceMaterial.brassSpec)))
                    // A shadow cast by the blade above onto this one.
                    var shade = Path(); shade.move(to: e(a - 0.55, r * 1.02)); shade.addLine(to: e(a + reach - 0.95, R))
                    ctx.stroke(shade, with: .color(.black.opacity(0.55)), lineWidth: 3)
                    // Lit leading edge of every blade.
                    var edge = Path(); edge.move(to: e(a, r)); edge.addLine(to: e(a + reach, R))
                    ctx.stroke(edge, with: .color(CausticPalette.brassLit.opacity(0.75)), lineWidth: 0.9)
                }
                // Bright ring the fingers go inside.
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                           with: .color(CausticPalette.gold.opacity(0.9)), lineWidth: 1.4)
            }
            .frame(width: size * Self.bladeFraction, height: size * Self.bladeFraction)
            .clipShape(Circle())
            .shadow(color: CausticPalette.candle.opacity(0.45), radius: 18)
            CausticIrisHousing(twist: twist, target: target, detent: detent, open: open)
                .frame(width: size, height: size)
        }
    }

    /// Blades fill this fraction of the housing's diameter.
    static let bladeFraction: CGFloat = 0.78

    private func apply(_ value: Double) {
        guard !open else { return }
        twist = max(0, min(target, value))
        let k = Int(twist / detent)
        if k != lastDetent {
            if k > lastDetent { CausticHaptics.shared.springDetent() }
            lastDetent = k
        }
        if twist >= target { lock() }
    }

    private func release() {
        guard !open else { return }
        // The spring pulls the blades back unless the pin locked, but only after
        // a short regrip grace: lifting to re-plant the fingers keeps the twist.
        regrip?.cancel()
        regrip = Task { @MainActor in
            try? await Task.sleep(for: .seconds(CausticFeel.irisRegrip))
            guard !Task.isCancelled, !open else { return }
            withAnimation(.spring(response: 0.45, dampingFraction: 1)) { twist = 0 }
            lastDetent = 0
        }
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

/// Progressive spring resistance (§6.6): every clockwise degree of finger
/// travel turns the blades a little less the further they are already turned
/// (20 % stiffer at the lock, so 120° of blade is ~134° of thumb, one wrist
/// turn); unwinding is never resisted.
enum CausticIrisSpring {
    static let stiffness = 0.2
    static func resist(delta: Double, twist: Double, target: Double) -> Double {
        guard delta > 0, target > 0 else { return delta }
        return delta * (1 - stiffness * min(max(twist / target, 0), 1))
    }
}

/// The iris's machined housing: a knurled brass grip ring, a smooth bezel with
/// the engraved 120° detent channel (a notch every 15°), and the brass locking
/// pin riding in it.
struct CausticIrisHousing: View {
    let twist: Double
    let target: Double
    let detent: Double
    let open: Bool

    var body: some View {
        ZStack {
            CausticPart(kind: .ring, shape: 0.90, bevel: 4, surface: .brass, base: CausticSurfaceMaterial.brassBody, tint: CausticSurfaceMaterial.brassSpec,
                        grain: 0.6, knurl: 140, seed: 171, specular: 1.0)
            CausticPart(kind: .ring, shape: 0.86, bevel: 4, surface: .brass, base: Color(hex: 0x6E5B3F), tint: CausticSurfaceMaterial.brassSpec,
                        grain: 0.5, seed: 172, specular: 0.9)
                .scaleEffect(0.905)
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let R = size.width / 2
                let rc = R * 0.835                          // channel radius
                let e = { (a: Double, rad: Double) in CGPoint(x: c.x + cos(a) * rad, y: c.y + sin(a) * rad) }
                let a0 = -Double.pi / 2, a1 = a0 + target * .pi / 180
                // The engraved channel: a dark groove with a lit lower lip.
                var groove = Path()
                groove.addArc(center: c, radius: rc, startAngle: .radians(a0 - 0.05), endAngle: .radians(a1 + 0.05), clockwise: false)
                ctx.stroke(groove, with: .color(.black.opacity(0.9)), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                ctx.stroke(groove.offsetBy(dx: 0.6, dy: 1.0), with: .color(CausticSurfaceMaterial.brassSpec.opacity(0.18)), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
                // Travelled part of the channel glows with the light the pin lets through.
                var travelled = Path()
                travelled.addArc(center: c, radius: rc, startAngle: .radians(a0), endAngle: .radians(a0 + twist * .pi / 180), clockwise: false)
                ctx.stroke(travelled, with: .color(CausticPalette.candle.opacity(0.55)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                // Detent notches every 15°, the last one the lock.
                let count = Int(target / detent)
                for k in 0...count {
                    let a = a0 + Double(k) * detent * .pi / 180
                    let passed = Double(k) * detent <= twist + 0.01
                    var t = Path(); t.move(to: e(a, rc - 9)); t.addLine(to: e(a, rc + 9))
                    ctx.stroke(t, with: .color(.black.opacity(0.9)), lineWidth: k == count ? 2.6 : 1.6)
                    ctx.stroke(t.offsetBy(dx: 0.5, dy: 0.7), with: .color((passed ? CausticPalette.gold : CausticSurfaceMaterial.brassSpec).opacity(passed ? 0.8 : 0.22)),
                               lineWidth: 0.6)
                }
            }
            // The brass locking pin riding in the channel.
            CausticPart(kind: .disc, bevel: 4, surface: .brass, base: open ? Color(hex: 0xA8874A) : CausticSurfaceMaterial.brassBody,
                        tint: open ? CausticSurfaceMaterial.moltenGold : CausticSurfaceMaterial.brassSpec, seed: 173, emission: open ? 0.25 : 0, specular: 1.4)
                .frame(width: 15, height: 15)
                .shadow(color: .black.opacity(0.8), radius: 2, y: 2)
                .shadow(color: open ? CausticPalette.gold : .clear, radius: 6)
                .offset(y: -(0.835 * 170))
                .rotationEffect(.degrees(twist))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// UIKit twist input for the iris: a one-finger pan reports the angle it
/// sweeps around the centre, a two-finger rotation reports its own rotation;
/// both run simultaneously and the rotation owns the twist while it is live.
/// Touches anywhere inside the housing (bright rim included) are accepted.
/// `onRelease` fires only once every finger has lifted.
struct CausticTwistSurface: UIViewRepresentable {
    var enabled: Bool
    var onTwist: (Double) -> Void
    var onRelease: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        let rotate = UIRotationGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.rotate(_:)))
        for g in [pan, rotate] as [UIGestureRecognizer] {
            g.delegate = context.coordinator
            g.cancelsTouchesInView = false
            view.addGestureRecognizer(g)
        }
        context.coordinator.pan = pan
        context.coordinator.rotation = rotate
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
        view.isUserInteractionEnabled = enabled
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: CausticTwistSurface?
        weak var pan: UIPanGestureRecognizer?
        weak var rotation: UIRotationGestureRecognizer?
        private var lastAngle: Double?
        private var lastRotation: CGFloat = 0
        private var rotating = false

        private func active(_ g: UIGestureRecognizer?) -> Bool {
            guard let g else { return false }
            return g.state == .began || g.state == .changed
        }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let view = g.view else { return }
            let p = g.location(in: view)
            let c = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            let angle = atan2(p.y - c.y, p.x - c.x) * 180 / .pi
            switch g.state {
            case .began:
                lastAngle = angle
            case .changed:
                // The rotation owns the twist while two fingers are down.
                if rotating { lastAngle = angle; return }
                // Too close to the centre the angle is meaningless: track, don't turn.
                if hypot(p.x - c.x, p.y - c.y) < 14 { lastAngle = angle; return }
                if let last = lastAngle {
                    var d = angle - last
                    if d > 180 { d -= 360 }
                    if d < -180 { d += 360 }
                    parent?.onTwist(d)
                }
                lastAngle = angle
            default:
                lastAngle = nil
                finishIfIdle(except: g)
            }
        }

        @objc func rotate(_ g: UIRotationGestureRecognizer) {
            switch g.state {
            case .began:
                rotating = true
                lastRotation = g.rotation
            case .changed:
                // Per-event change, folded into ±180° so a wrapped reading never flings the blades.
                let raw = Double(g.rotation - lastRotation)
                let d = atan2(sin(raw), cos(raw)) * 180 / .pi
                lastRotation = g.rotation
                parent?.onTwist(d)
            default:
                rotating = false
                // A finger left down picks up from where it is now, without a jump.
                if let pan, active(pan), let view = pan.view {
                    let p = pan.location(in: view)
                    lastAngle = atan2(p.y - view.bounds.midY, p.x - view.bounds.midX) * 180 / .pi
                }
                finishIfIdle(except: g)
            }
        }

        private func finishIfIdle(except g: UIGestureRecognizer) {
            let others = [pan, rotation].compactMap { $0 }.filter { $0 !== g }
            if !others.contains(where: active) { parent?.onRelease() }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let view = g.view else { return false }
            let p = touch.location(in: view)
            let r = hypot(p.x - view.bounds.midX, p.y - view.bounds.midY)
            return r <= min(view.bounds.width, view.bounds.height) / 2 * 0.95
        }
    }
}
