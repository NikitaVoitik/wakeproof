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
    /// The software keyboard (Typing mission) and how much of the screen it covers.
    private var keyboard: CGFloat { CausticKeyboard.shared.overlap }

    private var remaining: Int { max(1, Int(ceil(Self.duration * (1 - progress)))) }

    /// Depth of the interlocking blast-rib teeth on each plate's leading edge.
    static let tooth: CGFloat = 16
    /// The plates unlatch and drop onto their track at once (so the etched
    /// countdown is readable from the first second), then grind closed.
    static let engage = 0.2

    /// Distance each plate's body has travelled in from its edge.
    static func travel(progress: Double, height h: CGFloat) -> CGFloat {
        guard progress > 0 else { return 0 }
        return (h / 2 - tooth / 2) * (engage + (1 - engage) * progress)
    }

    var body: some View {
        ZStack {
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                ZStack(alignment: .topLeading) {
                    if progress > 0 || sealed {
                        CausticBlastLouvers(progress: progress, sealed: sealed, remaining: remaining, width: w, height: h)
                    }
                    if ash > 0 { CausticAsh(amount: ash) }
                }
                .frame(width: w, height: h)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            // The seal lives flush in the lower-right titanium bezel, or on the
            // keyboard's rim when the keyboard has risen (Typing): this layer
            // keeps the keyboard safe area, so the Emergency Stop is always
            // reachable above it. Gone once the plates are sealed.
            if !sealed {
                GeometryReader { geo in
                    // The keyboard's top edge in this layer's own coordinates.
                    let top = UIScreen.main.bounds.height - keyboard - geo.frame(in: .global).minY
                    CausticShutterSeal(held: held, raised: keyboard > 0, width: geo.size.width, bottom: min(geo.size.height, top),
                                       onPress: { if !held { begin() } }, onRelease: release)
                }
                .ignoresSafeArea(.container)
            }
        }
        // The seal sits in the home-indicator corner: a thumb holding it must
        // not be read as a swipe home (a deliberate second swipe still is).
        .defersSystemGestures(on: .bottom)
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

    // MARK: Hold logic

    private func begin() {
        guard !sealed else { return }
        held = true
        startedAt = Date()
        lastSecond = 30
        // The plates unlatch and drop onto their track: one heavy ratchet.
        CausticHaptics.shared.ironRatchet()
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

/// The two cast-iron blast louvers (§4 Emergency Stop): dark anisotropic
/// cast iron, heavy bevelled blast ribs, interlocking teeth on the leading
/// edges, a crushed amber rim light pinching along the narrowing slit, and the
/// countdown etched into the upper plate in warm-ivory rangefinder numerals.
struct CausticBlastLouvers: View {
    let progress: Double
    let sealed: Bool
    let remaining: Int
    let width: CGFloat
    let height: CGFloat

    private static let toothW: CGFloat = 34
    private static let ribPitch: CGFloat = 38
    private static let ribH: CGFloat = 24

    var body: some View {
        let t = CausticEmergencyShutter.travel(progress: progress, height: height)
        ZStack(alignment: .topLeading) {
            Canvas { ctx, size in draw(&ctx, size: size, travel: t) }
                .frame(width: width, height: height)
            if !sealed {
                Text(String(format: "%02d", remaining))
                    .font(CausticType.readout(68, weight: .heavy))
                    .monospacedDigit()
                    .causticEtched(CausticPalette.ivory, depth: 1.6)
                    .contentTransition(.numericText(countsDown: true))
                    .position(x: width / 2, y: t - Self.ribH - 30)
                    .accessibilityLabel("\(remaining) seconds")
            }
        }
        .frame(width: width, height: height)
    }

    private func iron(_ rect: CGRect, bevel: CGFloat, corner: CGFloat, seed: CGFloat, spec: CGFloat = 1) -> GraphicsContext.Shading {
        .shader(CausticPart.shader(kind: .box, shape: corner, bevel: bevel, surface: .iron, base: CausticSurfaceMaterial.castIron,
                                   tint: CausticSurfaceMaterial.ironSpec, grain: 0.8, seed: seed, specular: spec, rect: rect))
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, travel t: CGFloat) {
        let w = size.width, h = size.height
        let tooth = CausticEmergencyShutter.tooth
        let gap = max(0, h - 2 * t)                        // light between the plate bodies
        let crush = sealed ? 0 : Double(1 - gap / h)        // 0 open … 1 crushed

        // The beam squeezed through the narrowing slit (dies when sealed).
        if !sealed, gap > 0 {
            let slit = CGRect(x: 0, y: t, width: w, height: gap)
            ctx.fill(Path(slit), with: .color(CausticPalette.candle.opacity(0.05 + 0.20 * crush)))
            var glow = ctx
            glow.addFilter(.blur(radius: 10 + 20 * (1 - crush)))
            let core = min(gap * 0.35, 3 + 5 * crush)
            glow.fill(Path(CGRect(x: 0, y: h / 2 - core * 2, width: w, height: core * 4)), with: .color(CausticPalette.candle.opacity(0.35 + 0.45 * crush)))
            ctx.fill(Path(CGRect(x: 0, y: h / 2 - core / 2, width: w, height: core)), with: .color(CausticPalette.candle.opacity(0.55 + 0.4 * crush)))
        }

        for top in [true, false] {
            // Plate body (cast iron, the casting's coarse grain).
            let body = top ? CGRect(x: 0, y: -40, width: w, height: t + 40) : CGRect(x: 0, y: h - t, width: w, height: t + 40)
            ctx.fill(Path(body), with: iron(body, bevel: 0.5, corner: 0, seed: top ? 21 : 22, spec: 0.6))
            // Heavy bevelled blast ribs, counted from the leading edge so they travel with the plate.
            var k = 0
            while true {
                let edge = top ? t - 18 - CGFloat(k) * Self.ribPitch : h - t + 18 + CGFloat(k) * Self.ribPitch
                let rib = CGRect(x: 10, y: edge - Self.ribH / 2, width: w - 20, height: Self.ribH)
                if top ? rib.maxY < -2 : rib.minY > h + 2 { break }
                // The groove between ribs: a dark cut the key light can't reach.
                let groove = CGRect(x: 0, y: top ? rib.minY - (Self.ribPitch - Self.ribH) : rib.maxY, width: w, height: Self.ribPitch - Self.ribH)
                ctx.fill(Path(groove), with: .color(.black.opacity(0.55)))
                ctx.fill(Path(rib), with: iron(rib, bevel: 7, corner: 3, seed: CGFloat(30 + k + (top ? 0 : 50))))
                k += 1
            }
            // Interlocking teeth on the leading edge (offset by one tooth between plates).
            var x: CGFloat = top ? 0 : Self.toothW
            while x < w {
                let r = top ? CGRect(x: x + 2, y: t - 2, width: Self.toothW - 4, height: tooth + 2)
                            : CGRect(x: x + 2, y: h - t - tooth, width: Self.toothW - 4, height: tooth + 2)
                ctx.fill(Path(r), with: iron(r, bevel: 5, corner: 2, seed: CGFloat(Int(x) % 97) + (top ? 3 : 7)))
                // Crushed amber rim light on the tooth's face toward the slit.
                if !sealed {
                    let lip = top ? CGRect(x: r.minX + 2, y: r.maxY - 1.2, width: r.width - 4, height: 1.2)
                                  : CGRect(x: r.minX + 2, y: r.minY, width: r.width - 4, height: 1.2)
                    ctx.fill(Path(lip), with: .color(CausticPalette.candle.opacity(0.35 + 0.6 * crush)))
                }
                x += Self.toothW * 2
            }
            // Rim light along the plate body's leading edge between the teeth.
            if !sealed {
                let y = top ? t : h - t
                var edge = Path(); edge.move(to: CGPoint(x: 0, y: y)); edge.addLine(to: CGPoint(x: w, y: y))
                var g = ctx
                g.addFilter(.blur(radius: 3 + 3 * crush))
                g.stroke(edge, with: .color(CausticPalette.candle.opacity(0.25 + 0.65 * crush)), lineWidth: 2 + 2 * crush)
                ctx.stroke(edge, with: .color(CausticPalette.candle.opacity(0.4 + 0.5 * crush)), lineWidth: 0.8)
            }
        }
        // Recessed iron guide channels the louvers ride in.
        for x in [CGFloat(0), w - 9] {
            let r = CGRect(x: x, y: 0, width: 9, height: h)
            ctx.fill(Path(r), with: .shader(CausticPart.shader(kind: .box, shape: 0, bevel: 3, recessed: true, surface: .iron,
                                                                base: Color(hex: 0x1A1A1C), tint: CausticSurfaceMaterial.ironSpec, seed: x, shadow: 3, rect: r)))
        }
    }
}

/// The matte dark-iron Shutter Seal set flush into the lower-right recessed
/// titanium bezel: an etched recess, a matte circular thumb indentation and
/// `SHUTTER · 30s` etched dimly so it never tempts a groggy tap. When the
/// keyboard rises (Typing) the seal is recessed flush into the right side of a
/// continuous full-width titanium bezel bar mating with the keyboard's top edge.
struct CausticShutterSeal: View {
    let held: Bool
    /// True while the keyboard is up: the seal sits on its rim.
    let raised: Bool
    let width: CGFloat
    /// Y of the lowest usable edge (screen bottom, or the keyboard's top).
    let bottom: CGFloat
    let onPress: () -> Void
    let onRelease: () -> Void
    /// Resets on end *and* on a system cancel (onEnded never runs for a cancel).
    @GestureState private var pressing = false

    /// The display's corner radius the bezel follows.
    private static let corner: CGFloat = 55
    private static let gusset = CGSize(width: 158, height: 118)
    private static let dimple: CGFloat = 50
    /// The keyboard bezel bar (Typing): full width, flat chamfer lip, no corners.
    static let barHeight: CGFloat = 52
    private static let barDimple: CGFloat = 38

    var body: some View {
        let g = Self.gusset
        ZStack(alignment: .topLeading) {
            if raised {
                rim
            } else {
                Canvas { ctx, size in drawGusset(&ctx, size: size) }
                    .frame(width: g.width, height: g.height)
                    .position(x: width - g.width / 2, y: bottom - g.height / 2)
                    .allowsHitTesting(false)
            }
            let c = dimpleCentre
            Text("SHUTTER · 30s")
                .font(CausticType.engraved(6.5))
                .tracking(1.2)
                .causticEtched(CausticPalette.brass.opacity(0.55), depth: 0.6)
                .opacity(raised ? 0.8 : 1)
                .position(x: c.x - 70, y: c.y + (raised ? 0 : 22))
                .allowsHitTesting(false)
            dimpleView.position(c)
        }
        .frame(width: width, height: bottom, alignment: .topLeading)
    }

    private var dimpleCentre: CGPoint {
        raised ? CGPoint(x: width - 38, y: bottom - Self.barHeight / 2 + 1) : CGPoint(x: width - 54, y: bottom - 52)
    }

    private var dimpleView: some View {
        ZStack {
            // Matte thumb indentation: a shallow spherical dish in the titanium.
            // Bead-blasted (stone-like matte) so it reads as a satin dish, not a glossy eye.
            CausticPart(kind: .disc, bevel: raised ? 10 : 13, recessed: true, surface: .stone, base: Color(hex: 0x45464A), tint: CausticSurfaceMaterial.ironSpec,
                        grain: 0.25, seed: 5, shadow: held ? 6 : 3)
            // Key light landing on the dish's far (lower-right) wall.
            Circle()
                .fill(RadialGradient(colors: [CausticSurfaceMaterial.ironSpec.opacity(0.16), .clear], center: UnitPoint(x: 0.72, y: 0.74), startRadius: 0, endRadius: 22))
                .blendMode(.plusLighter)
            // A fine etched ring around the indentation.
            Circle().strokeBorder(Color.black.opacity(0.85), lineWidth: 1).padding(-2)
            Circle().strokeBorder(CausticSurfaceMaterial.ironSpec.opacity(0.22), lineWidth: 0.6).padding(-3.2)
        }
        .frame(width: raised ? Self.barDimple : Self.dimple, height: raised ? Self.barDimple : Self.dimple)
        .scaleEffect(held ? 0.96 : 1)
        .brightness(held ? -0.06 : 0)
        .contentShape(Circle().inset(by: -10))
        .gesture(DragGesture(minimumDistance: 0)
            .updating($pressing) { _, s, _ in s = true }
            .onChanged { _ in onPress() }
            .onEnded { _ in onRelease() })
        .onChange(of: pressing) { _, down in if !down { onRelease() } }
        .accessibilityElement()
        .accessibilityLabel("Emergency shutter")
        .accessibilityHint("Press and hold for 30 seconds to stop the alarm without the mission. It's logged.")
        .accessibilityAddTraits(.isButton)
    }

    /// One continuous machined dark-titanium bar across the full width, its
    /// flat chamfer lip on top and its lower edge mating with the keyboard; the
    /// seal is recessed flush into its right side. No boss, no rounded corners.
    private var rim: some View {
        let h = Self.barHeight, top = bottom - h
        return ZStack(alignment: .topLeading) {
            // Soft contact shadow the bar casts up onto the chamber.
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: 14)
                .position(x: width / 2, y: top - 7)
            // Bar body: brushed dark titanium, square ends (shape 0), barely bevelled.
            CausticPart(kind: .box, shape: 0, bevel: 1, surface: .brushed, base: Color(hex: 0x2B2C2F), tint: CausticSurfaceMaterial.ironSpec,
                        grain: 0.55, seed: 14, specular: 0.35)
                .frame(width: width, height: h)
                .position(x: width / 2, y: top + h / 2)
            Canvas { ctx, size in drawBar(&ctx, size: size) }
                .frame(width: width, height: h)
                .position(x: width / 2, y: top + h / 2)
        }
        .allowsHitTesting(false)
    }

    private func drawBar(_ ctx: inout GraphicsContext, size: CGSize) {
        let w = size.width, h = size.height
        let chamfer: CGFloat = 5
        // Flat chamfer lip, full width: a lit arris, the angled face catching the
        // key light from above, then a crisp dark break into the flat top.
        ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: chamfer)),
                 with: .linearGradient(Gradient(colors: [CausticSurfaceMaterial.ironSpec.opacity(0.42), Color(hex: 0x3A3B3E).opacity(0.9)]),
                                       startPoint: .zero, endPoint: CGPoint(x: 0, y: chamfer)))
        ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: 0.8)), with: .color(CausticSurfaceMaterial.ironSpec.opacity(0.6)))
        ctx.fill(Path(CGRect(x: 0, y: chamfer, width: w, height: 0.8)), with: .color(.black.opacity(0.7)))
        // Seam where the bar meets the keyboard: a dark parting line with a faint lower lip.
        ctx.fill(Path(CGRect(x: 0, y: h - 1.2, width: w, height: 1.2)), with: .color(.black.opacity(0.85)))
        ctx.fill(Path(CGRect(x: 0, y: h - 2.2, width: w, height: 0.6)), with: .color(CausticSurfaceMaterial.ironSpec.opacity(0.12)))
        // Flush pocket on the right holding the seal: a fine etched outline sunk into the bar face.
        let pocket = CGRect(x: w - 148, y: chamfer + 4, width: 140, height: h - chamfer - 10)
        ctx.fill(Path(pocket), with: .color(.black.opacity(0.22)))
        ctx.stroke(Path(pocket), with: .color(.black.opacity(0.8)), lineWidth: 0.8)
        ctx.stroke(Path(pocket.offsetBy(dx: 0.6, dy: 0.7)), with: .color(CausticSurfaceMaterial.ironSpec.opacity(0.14)), lineWidth: 0.5)
    }

    private func drawGusset(_ ctx: inout GraphicsContext, size: CGSize) {
        let w = size.width, h = size.height, R = Self.corner
        // Outer edge = the screen's corner; inner edge = a quarter ellipse.
        var plate = Path()
        plate.move(to: CGPoint(x: 0, y: h))
        plate.addLine(to: CGPoint(x: w - R, y: h))
        plate.addArc(center: CGPoint(x: w - R, y: h - R), radius: R, startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
        plate.addLine(to: CGPoint(x: w, y: 0))
        for pt in Self.ellipsePoints(w: w, h: h, inset: 0).reversed() { plate.addLine(to: pt) }
        plate.closeSubpath()
        let inner = Self.ellipse(w: w, h: h, inset: 0)
        // The plate casts a soft shadow onto the chamber floor beside it.
        var shadow = ctx
        shadow.addFilter(.blur(radius: 8))
        shadow.stroke(inner, with: .color(.black.opacity(0.9)), lineWidth: 8)
        let rect = CGRect(origin: .zero, size: size)
        ctx.fill(plate, with: .shader(CausticPart.shader(kind: .box, shape: 0, bevel: 0.5, surface: .brushed, base: CausticSurfaceMaterial.titanium,
                                                          tint: CausticSurfaceMaterial.ironSpec, grain: 0.6, seed: 13, specular: 0.45, rect: rect)))
        // Chamfered inner edge: lit lip, then the dark fall-off.
        ctx.stroke(inner, with: .color(CausticSurfaceMaterial.ironSpec.opacity(0.35)), lineWidth: 1)
        ctx.stroke(inner.offsetBy(dx: 1.2, dy: 1.2), with: .color(.black.opacity(0.6)), lineWidth: 1)
        // The etched recess line following the plate's curve.
        let groove = Self.ellipse(w: w, h: h, inset: 12)
        ctx.stroke(groove, with: .color(.black.opacity(0.75)), lineWidth: 1.1)
        ctx.stroke(groove.offsetBy(dx: 0.6, dy: 0.8), with: .color(CausticSurfaceMaterial.ironSpec.opacity(0.18)), lineWidth: 0.6)
    }

    /// Quarter ellipse centred on the corner from (0, h) up to (w, 0), inset inward.
    private static func ellipse(w: CGFloat, h: CGFloat, inset: CGFloat) -> Path {
        var p = Path()
        p.addLines(ellipsePoints(w: w, h: h, inset: inset))
        return p
    }

    private static func ellipsePoints(w: CGFloat, h: CGFloat, inset: CGFloat) -> [CGPoint] {
        let a = w - inset, b = h - inset
        return (0...40).map { i in
            let th = Double(i) / 40 * .pi / 2          // 0 → (w−a, h) … π/2 → (w, h−b)
            return CGPoint(x: w - a * cos(th), y: h - b * sin(th))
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
