import SwiftUI

/// An equation projected onto the Refracting Prism. Operators escalate with
/// difficulty: + / − → × → multi-step.
struct CausticEquation: Equatable {
    let text: String
    let spoken: String
    let answer: Int

    static func random(_ d: Difficulty, using rng: inout some RandomNumberGenerator) -> CausticEquation {
        switch d {
        case .easy:
            let a = Int.random(in: 12...79, using: &rng), b = Int.random(in: 11...49, using: &rng)
            if Bool.random(using: &rng), a > b {
                return CausticEquation(text: "\(a) − \(b) = ?", spoken: "\(a) minus \(b)", answer: a - b)
            }
            return CausticEquation(text: "\(a) + \(b) = ?", spoken: "\(a) plus \(b)", answer: a + b)
        case .normal:
            let a = Int.random(in: 12...39, using: &rng), b = Int.random(in: 3...9, using: &rng)
            return CausticEquation(text: "\(a) × \(b) = ?", spoken: "\(a) times \(b)", answer: a * b)
        case .hard:
            let a = Int.random(in: 6...19, using: &rng), b = Int.random(in: 6...12, using: &rng)
            let c = Int.random(in: 21...89, using: &rng), d = Int.random(in: 3...19, using: &rng)
            return CausticEquation(text: "\(a) × \(b) + \(c) − \(d) = ?", spoken: "\(a) times \(b) plus \(c) minus \(d)", answer: a * b + c - d)
        }
    }

    static func random(_ d: Difficulty) -> CausticEquation {
        var g = SystemRandomNumberGenerator()
        return random(d, using: &g)
    }
}

/// Math — The Refracting Prism (§5.1). A sculpted smoked-quartz monolith
/// blocks the beam: its face is split into crystal facets, each skewed off the
/// optical axis, with the equation projected in ivory readout numerals onto
/// its matte face. The keypad's basalt keys sit recessed flush in a stone bed,
/// backlit amber. Each right answer rotates one facet into alignment so the
/// internal refracted beam runs further through the crystal; the last turns
/// the monolith into the axis and the dawn beam punches through.
struct CausticMathPrism: View {
    let spec: CausticSpec
    let onComplete: () -> Void

    @State private var equation = CausticEquation.random(.normal)
    @State private var input = ""
    @State private var solved = 0
    @State private var scatter = false
    @State private var through = false

    private var total: Int { spec.mathCount }

    var body: some View {
        VStack(spacing: 20) {
            slab
            keypad
        }
        .padding(.horizontal, 22)
        .onAppear {
            equation = .random(spec.step.difficulty)
            #if DEBUG
            if DebugScene.active { solved = min(UserDefaults.standard.integer(forKey: "RiseMathSolved"), max(total - 1, 0)) }
            #endif
        }
    }

    private var slab: some View {
        ZStack {
            CausticPrismMonolith(aligned: Double(solved), total: total, through: through ? 1 : 0)
            VStack(spacing: 8) {
                Text(equation.text)
                    .font(CausticType.readout(34, weight: .semibold))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .projectedLight(CausticPalette.ivory, bloom: 5)
                    .accessibilityLabel(equation.spoken)
                Text(input.isEmpty ? " " : input)
                    .font(CausticType.readout(36, weight: .heavy))
                    .projectedLight(scatter ? CausticPalette.ember.opacity(0.7) : CausticPalette.candle, bloom: 5)
                    .blur(radius: scatter ? 3 : 0)
                    .scaleEffect(scatter ? 1.2 : 1)
                    .accessibilityLabel("Answer \(input)")
                Text("FACET \(min(solved + 1, total)) OF \(total)")
                    .font(CausticType.engraved(7))
                    .engravedCut(CausticPalette.brass, lit: 0.4)
            }
            .padding(.horizontal, 26)
            .padding(.top, 6)
        }
        .frame(height: 200)
        .animation(.spring(response: 0.7, dampingFraction: 0.82), value: solved)
        .animation(.spring(response: 0.6, dampingFraction: 1), value: through)
    }

    private var keypad: some View {
        Grid(horizontalSpacing: 9, verticalSpacing: 9) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(1...3, id: \.self) { col in
                        let d = row * 3 + col
                        CausticBasaltKey(label: "\(d)") { type(d) }
                    }
                }
            }
            GridRow {
                CausticBasaltKey(label: "CLR", dim: true) { input = "" }
                CausticBasaltKey(label: "0") { type(0) }
                CausticBasaltKey(label: "⌫", dim: true) { if !input.isEmpty { input.removeLast() } }
            }
        }
        // The honed stone bed the keys are sunk into.
        .padding(12)
        .background(CausticPart(shape: 14, bevel: 7, base: CausticSurfaceMaterial.basalt, grain: 0.75, seed: 71, specular: 0.6))
        .shadow(color: .black.opacity(0.7), radius: 10, y: 6)
    }

    private func type(_ d: Int) {
        guard !through else { return }
        // Typing straight on after a miss starts the next try (never swallowed).
        if scatter { input = ""; scatter = false }
        guard input.count < 5 else { return }
        input.append(String(d))
        let expected = String(equation.answer)
        if input == expected {
            solved += 1
            input = ""
            CausticHaptics.shared.crystalSwell(steps: 2)
            if solved >= total {
                through = true
                Task { try? await Task.sleep(for: .milliseconds(650)); onComplete() }
            } else {
                equation = .random(spec.step.difficulty)
            }
        } else if input.count >= expected.count {
            // Wrong answers scatter softly in dim vermilion and clear, no penalty.
            CausticHaptics.shared.dullThud()
            withAnimation(.easeOut(duration: 0.25)) { scatter = true }
            let missed = input
            Task {
                try? await Task.sleep(for: .milliseconds(280))
                if input == missed { input = ""; scatter = false }
            }
        }
    }
}

struct CausticSlabShape: Shape {
    var chamfer: CGFloat = 18
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = chamfer
        p.move(to: CGPoint(x: r.minX + c, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + c))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - c))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        p.closeSubpath()
        return p
    }
}

/// The sculpted crystal monolith. Its face is cut into vertical facets; each
/// unaligned facet is turned off the optical axis (foreshortened, shaded by
/// the key light, split from its neighbours by a dark fissure). `aligned`
/// animates facet by facet into the axis, and the internal beam entering
/// through the left rim's prism facet runs bright through every aligned facet
/// and scatters at the first one still skewed.
struct CausticPrismMonolith: View, Animatable {
    var aligned: Double
    let total: Int
    var through: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(aligned, through) }
        set { aligned = newValue.first; through = newValue.second }
    }

    /// Facet bands across the face (at least three so a single equation still splits the crystal).
    private var bands: Int { max(total, 3) }
    /// How far band `j` is into alignment (0 skewed … 1 aligned).
    private func alignment(_ j: Int) -> Double {
        let per = Double(bands) / Double(max(total, 1))
        return min(max(aligned * per - Double(j), 0), 1)
    }
    private func skew(_ j: Int) -> Double {
        let angles = [0.78, -0.62, 0.7, -0.8, 0.58, -0.72, 0.66]
        return angles[j % angles.count] * (1 - alignment(j))
    }

    var body: some View {
        ZStack {
            // The crystal body: smoked quartz with ground, beveled edges.
            CausticPart(kind: .chamfer, shape: 20, bevel: 12, surface: .glass, base: CausticSurfaceMaterial.quartz,
                        tint: CausticSurfaceMaterial.glassSheen, seed: 81, emission: 0.05 * through, specular: 1.2)
            Canvas { ctx, size in draw(&ctx, size) }
                .clipShape(CausticSlabShape(chamfer: 10))
                .padding(12)
            // Through: the dawn beam punches the whole monolith.
            if through > 0.01 {
                CausticBeam(intensity: 2 * through)
            }
        }
        .shadow(color: .black.opacity(0.75), radius: 14, y: 10)
        .shadow(color: CausticPalette.candle.opacity(0.35 * through), radius: 18)
        .accessibilityHidden(true)
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height
        let bw = w / Double(bands)
        let beamY = h * 0.5
        var beamEnd = w
        var scatterAt: CGPoint?
        // Facets.
        for j in 0..<bands {
            let a = skew(j)
            let cx = bw * (Double(j) + 0.5)
            let half = bw / 2 * cos(a)
            let z = bw / 2 * sin(a)                 // depth of the right edge (+ = away)
            let k = 0.006
            let yl = h / 2 * (1 + z * k), yr = h / 2 * (1 - z * k)
            let pts = [CGPoint(x: cx - half, y: h / 2 - yl), CGPoint(x: cx + half, y: h / 2 - yr),
                       CGPoint(x: cx + half, y: h / 2 + yr), CGPoint(x: cx - half, y: h / 2 + yl)]
            var facet = Path(); facet.addLines(pts); facet.closeSubpath()
            let tiltY = (j % 2 == 0 ? -0.12 : 0.1) * (1 - alignment(j))
            let n = SIMD3(sin(a), tiltY, cos(a))
            ctx.fill(facet, with: .shader(CausticPart.face(normal: n, grain: 0.35, seed: Double(j) * 2.3 + 1, fog: 0, specular: 0.9,
                                                          base: Color(hex: 0x2B2620), tint: CausticSurfaceMaterial.brassSpec)))
            // A polished sheen sweeping across the facet, steered by its angle.
            let sx = cx + half * (a > 0 ? -0.4 : 0.4)
            ctx.fill(facet, with: .linearGradient(Gradient(stops: [.init(color: .clear, location: 0.3),
                                                                  .init(color: CausticSurfaceMaterial.brassSpec.opacity(0.07 + 0.08 * abs(sin(a))), location: 0.5),
                                                                  .init(color: .clear, location: 0.7)]),
                                                 startPoint: CGPoint(x: sx - 40, y: 0), endPoint: CGPoint(x: sx + 40, y: h)))
            // Aligned facets glow from inside.
            let al = alignment(j)
            if al > 0 {
                ctx.fill(facet, with: .linearGradient(Gradient(colors: [CausticPalette.candle.opacity(0.06 * al), CausticPalette.candle.opacity(0.22 * al), CausticPalette.candle.opacity(0.06 * al)]),
                                                     startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h)))
            }
            // Ground edges: a rim catching the key light on the near edge.
            var near = Path()
            let nearX = a > 0 ? pts[0] : pts[1], nearB = a > 0 ? pts[3] : pts[2]
            near.move(to: nearX); near.addLine(to: nearB)
            ctx.stroke(near, with: .color(CausticSurfaceMaterial.brassSpec.opacity(0.18 + 0.25 * abs(sin(a)))), lineWidth: 0.8)
            var crown = Path(); crown.move(to: pts[0]); crown.addLine(to: pts[1])
            ctx.stroke(crown, with: .color(CausticPalette.ivory.opacity(0.10 + 0.12 * al)), lineWidth: 0.7)
            // A fissure into the dark where a skewed facet splits from its neighbour.
            if al < 1 && j > 0 {
                var gap = Path()
                gap.addRect(CGRect(x: bw * Double(j) - 1.5 * (1 - al), y: 0, width: 3 * (1 - al), height: h))
                ctx.fill(gap, with: .color(.black.opacity(0.85 * (1 - al))))
            }
            if al < 0.999, scatterAt == nil {
                beamEnd = cx - half + (1 - al) * 0
                scatterAt = CGPoint(x: cx - half, y: beamY)
            }
        }
        // The internal refracted beam, entering through the left rim's prism facet.
        let reach = scatterAt?.x ?? w
        var core = Path(); core.move(to: CGPoint(x: 0, y: beamY)); core.addLine(to: CGPoint(x: reach, y: beamY))
        var glow = ctx
        glow.addFilter(.blur(radius: 6))
        glow.stroke(core, with: .color(CausticPalette.candle.opacity(0.35)), lineWidth: 10)
        ctx.stroke(core, with: .linearGradient(Gradient(colors: [CausticSurfaceMaterial.moltenGold.opacity(0.85), CausticPalette.candle.opacity(0.6)]),
                                               startPoint: .zero, endPoint: CGPoint(x: reach, y: 0)), lineWidth: 1.3)
        // Entry facet on the left rim.
        var entry = Path()
        entry.addLines([CGPoint(x: 0, y: beamY - 14), CGPoint(x: 7, y: beamY), CGPoint(x: 0, y: beamY + 14)])
        ctx.fill(entry, with: .color(CausticSurfaceMaterial.moltenGold.opacity(0.45)))
        // Where it hits a skewed facet, it splits into a dim refracted fan.
        if let s = scatterAt, s.x < w - 1 {
            for (i, ang) in [-0.42, -0.2, 0.16, 0.38].enumerated() {
                let len = 26.0 + Double(i % 2) * 14
                var ray = Path(); ray.move(to: s)
                ray.addLine(to: CGPoint(x: s.x + cos(ang) * len, y: s.y + sin(ang) * len))
                ctx.stroke(ray, with: .linearGradient(Gradient(colors: [CausticPalette.candle.opacity(0.5), .clear]),
                                                      startPoint: s, endPoint: CGPoint(x: s.x + cos(ang) * len, y: s.y + sin(ang) * len)), lineWidth: 0.9)
            }
            var hit = ctx
            hit.addFilter(.blur(radius: 3))
            hit.fill(Path(ellipseIn: CGRect(x: s.x - 4, y: s.y - 4, width: 8, height: 8)), with: .color(CausticPalette.candle.opacity(0.8)))
        }
        _ = beamEnd
    }
}

/// A basalt optical key sunk flush into the stone bed, backlit amber like a
/// night cockpit instrument; the cap depresses into its well with a
/// mechanical switch tick.
struct CausticBasaltKey: View {
    let label: String
    var dim = false
    let action: () -> Void
    @GestureState private var pressed = false

    var body: some View {
        ZStack {
            // The well cut into the bed.
            CausticPart(shape: 7, bevel: 4, recessed: true, base: Color(hex: 0x0D0C0B), seed: Double(label.count) + 90, shadow: 5)
            // The key cap, its top flush with the bed.
            CausticPart(shape: 5, bevel: 3.5, base: Color(hex: 0x201E1B), tint: CausticPalette.candle, grain: 0.7,
                        seed: Double(label.unicodeScalars.first?.value ?? 1), emission: pressed ? 0.07 : 0.02, specular: 0.5)
                .padding(4)
                .scaleEffect(pressed ? 0.97 : 1)
                .offset(y: pressed ? 1.5 : 0)
                .brightness(pressed ? -0.04 : 0)
            Text(label)
                .font(CausticType.readout(label == "⌫" ? 20 : dim ? 13 : 24, weight: .semibold))
                .projectedLight(dim ? CausticPalette.brassLit : CausticPalette.candle, bloom: pressed ? 8 : 4)
                .offset(y: pressed ? 1.5 : 0)
        }
        .frame(maxWidth: .infinity, minHeight: 56, maxHeight: 56)
        .contentShape(Rectangle())
        // The switch clicks under the thumb on press; the key fires on release
        // unless the thumb slid well off it.
        .gesture(DragGesture(minimumDistance: 0)
            .updating($pressed) { _, s, _ in if !s { s = true } }
            .onEnded { v in
                if hypot(v.translation.width, v.translation.height) < CausticFeel.keySlideCancel { action() }
            })
        .onChange(of: pressed) { _, down in if down { CausticHaptics.shared.keySwitch() } }
        .accessibilityLabel(label == "⌫" ? "Delete" : label == "CLR" ? "Clear" : label)
        .accessibilityAddTraits([.isButton, .isKeyboardKey])
        .accessibilityAction { action() }
    }
}
