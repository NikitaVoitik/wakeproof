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
            ZStack {
                // The laser path from the source prism through every lit lens.
                Path { path in
                    let source = CGPoint(x: -10, y: size.height / 2)
                    path.move(to: source)
                    for n in 1..<next {
                        if let l = lenses.first(where: { $0.n == n }) { path.addLine(to: position(l, size: size, tilt: tilt)) }
                    }
                }
                .trim(from: collapse ? 1 : 0, to: 1)
                .stroke(blaze ? CausticPalette.gold : CausticPalette.candle, style: StrokeStyle(lineWidth: blaze ? 2.4 : 1.2, lineCap: .round, lineJoin: .round))
                .shadow(color: CausticPalette.candle, radius: blaze ? 10 : 4)
                .animation(.easeOut(duration: 0.25), value: next)

                ForEach(lenses, id: \.n) { l in
                    let lit = l.n < next
                    let isNext = l.n == next
                    let p = position(l, size: size, tilt: tilt)
                    ZStack {
                        Circle().fill(RadialGradient(colors: [Color(hex: 0x16140F), Color(hex: 0x050404)], center: .center, startRadius: 0, endRadius: l.r))
                        Circle().strokeBorder(lit ? CausticPalette.candle : CausticPalette.brass.opacity(0.6), lineWidth: lit ? 2 : 1)
                        Text("\(l.n)")
                            .font(.system(size: l.r * 0.75, weight: .semibold, design: .rounded))
                            .projectedLight(lit ? CausticPalette.gold : CausticPalette.ivory, bloom: lit ? 5 : 2)
                        if wrong == l.n { Circle().fill(CausticPalette.ember.opacity(0.4)) }
                    }
                    .frame(width: l.r * 2, height: l.r * 2)
                    .shadow(color: isNext ? CausticPalette.candle.opacity(0.5) : .clear, radius: 8)
                    .scaleEffect(1 - l.depth * 0.18)
                    .position(p)
                    .onTapGesture { tap(l.n) }
                    .accessibilityLabel("Lens \(l.n)")
                    .accessibilityAddTraits(.isButton)
                }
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

    private func scatter(in size: CGSize) {
        var rng = SystemRandomNumberGenerator()
        var placed: [(n: Int, p: CGPoint, depth: Double, r: Double)] = []
        let baseR = total > 12 ? 24.0 : 30
        for n in 1...total {
            var best = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = baseR * Double.random(in: 0.85...1.15, using: &rng)
            for _ in 0..<300 {
                let c = CGPoint(x: Double.random(in: r + 6...(size.width - r - 6), using: &rng), y: Double.random(in: r + 6...(size.height - r - 6), using: &rng))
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
