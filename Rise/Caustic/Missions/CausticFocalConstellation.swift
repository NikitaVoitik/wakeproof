import SwiftUI

/// Tap Numbers in Order — The Focal Constellation (§5.6). Numbered dark-glass
/// concave lenses scattered across the floor at varying parallax depths. Each
/// correct tap folds the live laser constellation one lens further from the
/// source prism; out-of-order taps pulse crimson with a dull thud. Tapping N
/// blazes the constellation solid gold before it collapses down the beam rail.
struct CausticFocalConstellation: View {
    let spec: CausticSpec
    let onComplete: () -> Void

    @State private var lenses: [(n: Int, p: CGPoint, depth: Double, r: Double)] = []
    @State private var next = 1
    @State private var wrong: Int?
    @State private var blaze = false
    @State private var collapse = false
    @State private var motion = CausticMotion.shared

    private var total: Int { spec.orderCount }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let tilt = motion.tilt
            let source = CGPoint(x: 34, y: size.height / 2)
            ZStack {
                // Depth shadows each lens casts onto the floor beneath it.
                ForEach(lenses, id: \.n) { l in
                    let p = position(l, size: size, tilt: tilt)
                    let lift = 5 + (1 - l.depth) * 10
                    Ellipse().fill(.black.opacity(0.75))
                        .frame(width: l.r * 2.1, height: l.r * 1.7)
                        .blur(radius: 4 + lift * 0.4)
                        .scaleEffect(1 - l.depth * 0.18)
                        .position(x: p.x + lift * 0.55, y: p.y + lift)
                    if l.n < next {
                        // The focused pool of light a lit lens throws on the stone.
                        CausticCausticPool(intensity: 1.5, scale: l.r * 0.5, seed: Double(l.n) * 2.1, color: blaze ? CausticPalette.gold : CausticPalette.candle)
                            .frame(width: l.r * 2.4, height: l.r * 2.4)
                            .mask(RadialGradient(colors: [.white, .clear], center: .center, startRadius: l.r * 0.3, endRadius: l.r * 1.2))
                            .blendMode(.plusLighter)
                            .position(x: p.x + lift * 0.55, y: p.y + lift)
                    }
                }
                .allowsHitTesting(false)

                // The laser path from the entry prism through every lit lens.
                let laser = Path { path in
                    path.move(to: source)
                    for n in 1..<next {
                        if let l = lenses.first(where: { $0.n == n }) { path.addLine(to: position(l, size: size, tilt: tilt)) }
                    }
                }
                laser.trim(from: collapse ? 1 : 0, to: 1)
                    .stroke(CausticPalette.candle.opacity(0.45), style: StrokeStyle(lineWidth: blaze ? 9 : 5, lineCap: .round, lineJoin: .round))
                    .blur(radius: 4)
                    .animation(.easeOut(duration: 0.25), value: next)
                laser.trim(from: collapse ? 1 : 0, to: 1)
                    .stroke(blaze ? CausticPalette.gold : CausticSurfaceMaterial.moltenGold, style: StrokeStyle(lineWidth: blaze ? 2.2 : 1.1, lineCap: .round, lineJoin: .round))
                    .animation(.easeOut(duration: 0.25), value: next)

                ForEach(lenses, id: \.n) { l in
                    CausticConcaveLens(n: l.n, r: l.r, lit: l.n < next, isNext: l.n == next, wrong: wrong == l.n, blaze: blaze)
                        .scaleEffect(1 - l.depth * 0.18)
                        .position(position(l, size: size, tilt: tilt))
                        .allowsHitTesting(false)
                        .accessibilityLabel("Lens \(l.n)")
                        .accessibilityAction { tap(l.n) }
                        .accessibilityAddTraits(.isButton)
                }

                // The entry prism mounted on the left rim: the laser's source.
                CausticEntryPrism(lit: true)
                    .frame(width: 34, height: 58)
                    .position(x: 14, y: size.height / 2)
            }
            // One field-wide tap picks the nearest lens: every lens answers across
            // at least 44 pt (the drawn glass alone was a numeral-sized target).
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { pt in
                if let n = lens(at: pt, size: size, tilt: tilt) { tap(n) }
            }
            .onAppear { if lenses.isEmpty { scatter(in: size) } }
        }
        .frame(height: 440)
        .padding(.horizontal, 12)
    }

    private func position(_ l: (n: Int, p: CGPoint, depth: Double, r: Double), size: CGSize, tilt: SIMD2<Double>) -> CGPoint {
        // Deeper lenses parallax more with the hand's tilt.
        CGPoint(x: l.p.x + tilt.x * 400 * l.depth, y: l.p.y + tilt.y * 400 * l.depth)
    }

    private func lens(at pt: CGPoint, size: CGSize, tilt: SIMD2<Double>) -> Int? {
        var best: (Int, Double)?
        for l in lenses {
            let c = position(l, size: size, tilt: tilt)
            let d = hypot(pt.x - c.x, pt.y - c.y)
            let reach = max(l.r * (1 - l.depth * 0.18) + 8, CausticFeel.minTargetRadius)
            if d < reach, best == nil || d < best!.1 { best = (l.n, d) }
        }
        return best?.0
    }

    private func scatter(in size: CGSize) {
        var rng = SystemRandomNumberGenerator()
        var placed: [(n: Int, p: CGPoint, depth: Double, r: Double)] = []
        let baseR = total > 12 ? 24.0 : 30
        for n in 1...total {
            var best = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = baseR * Double.random(in: 0.85...1.15, using: &rng)
            for _ in 0..<300 {
                let c = CGPoint(x: Double.random(in: r + 40...(size.width - r - 6), using: &rng), y: Double.random(in: r + 6...(size.height - r - 6), using: &rng))
                if placed.allSatisfy({ hypot($0.p.x - c.x, $0.p.y - c.y) > $0.r + r + 8 }) { best = c; break }
            }
            placed.append((n, best, Double.random(in: 0...1, using: &rng), r))
        }
        lenses = placed
    }

    private func tap(_ n: Int) {
        guard !blaze else { return }
        guard n == next else {
            CausticHaptics.shared.dullThud()
            wrong = n
            Task { try? await Task.sleep(for: .milliseconds(350)); if wrong == n { wrong = nil } }
            return
        }
        CausticHaptics.shared.marimba(n, of: total)
        next += 1
        if next > total {
            withAnimation(.easeOut(duration: 0.3)) { blaze = true }
            CausticHaptics.shared.crystalSwell()
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                withAnimation(.easeIn(duration: 0.4)) { collapse = true }
                try? await Task.sleep(for: .milliseconds(420))
                onComplete()
            }
        }
    }
}

/// A numbered dark-glass concave lens in a machined brass bezel. The dish is
/// a recessed glass well (the key light lands on its far wall); a lit lens
/// glows amber inside, the next one breathes a faint rim light.
struct CausticConcaveLens: View {
    let n: Int
    let r: Double
    let lit: Bool
    let isNext: Bool
    let wrong: Bool
    let blaze: Bool

    var body: some View {
        ZStack {
            // Brass bezel ring.
            CausticPart(kind: .ring, shape: 0.80, bevel: 3.5, surface: .brass, base: CausticSurfaceMaterial.brassBody, tint: CausticSurfaceMaterial.brassSpec,
                        grain: 0.6, knurl: 0, seed: Double(n) + 20, specular: 1.1)
            // The concave glass dish.
            CausticPart(kind: .disc, bevel: r * 0.6, recessed: true, surface: .glass, base: CausticSurfaceMaterial.obsidian,
                        tint: lit ? (blaze ? CausticPalette.gold : CausticPalette.candle) : CausticSurfaceMaterial.glassSheen,
                        // No tight point specular: it landed on the far wall right behind the
                        // numeral. The key light reads as a broad glint on the upper-left rim instead.
                        seed: Double(n), emission: lit ? 0.16 : 0, specular: 0)
                .padding(r * 0.2)
            Circle()
                .trim(from: 0.53, to: 0.72)
                .stroke((lit ? CausticPalette.candle : CausticSurfaceMaterial.glassSheen).opacity(lit ? 0.7 : 0.45),
                        style: StrokeStyle(lineWidth: max(1.5, r * 0.07), lineCap: .round))
                .blur(radius: r * 0.035)
                .padding(r * 0.27)
                .blendMode(.plusLighter)
            // A thin inner seat where the glass meets the bezel.
            Circle().stroke(.black.opacity(0.8), lineWidth: 1).padding(r * 0.2)
            Text("\(n)")
                .font(CausticType.readout(r * 0.62, weight: .semibold))
                .monospacedDigit()
                .projectedLight(lit ? (blaze ? CausticPalette.gold : CausticSurfaceMaterial.moltenGold) : CausticPalette.ivory.opacity(0.85), bloom: lit ? 5 : 2)
            if wrong {
                Circle().fill(CausticPalette.ember.opacity(0.45)).padding(r * 0.2).blendMode(.plusLighter)
            }
        }
        .frame(width: r * 2, height: r * 2)
        .shadow(color: CausticPalette.candle.opacity(isNext ? 0.45 : lit ? 0.3 : 0), radius: 8)
    }
}

/// The entry prism clamped to the left rim, where the laser enters the constellation.
struct CausticEntryPrism: View {
    var lit: Bool

    var body: some View {
        ZStack {
            // Brass clamp.
            CausticPart(shape: 3, bevel: 3, surface: .brushed, base: CausticSurfaceMaterial.brassDark, tint: CausticSurfaceMaterial.brassSpec, seed: 12, specular: 1.2)
                .frame(width: 12, height: 58)
                .offset(x: -11)
            // The prism, apex pointing into the field.
            CausticFacetCrystal(lit: lit ? 0.85 : 0.2)
                .frame(width: 30, height: 46)
                .rotationEffect(.degrees(90))
                .offset(x: 4)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
