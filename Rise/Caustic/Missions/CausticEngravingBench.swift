import SwiftUI

/// Typing — The Laser Engraving Bench (§5.4). A wide matte-slate slab with
/// mineral grain and bevelled edges laid across the beam; the phrase
/// ghost-etched in legible warm-ivory outlines above the dark keyboard rising
/// from the bottom rim. Every correct keystroke fires the pinpoint amber laser
/// from the overhead carriage straight down onto that exact glyph (its real
/// laid-out position, wrapped lines included), melting it into molten-gold
/// relief with micro-sparks; a mistyped letter sputters vermilion in place
/// without wiping progress. The last character flares the inscription and
/// lowers the slab flush into the floor.
struct CausticEngravingBench: View {
    let spec: CausticSpec
    let phrase: String
    let onComplete: () -> Void

    @State private var burned = 0
    @State private var sputter = false
    @State private var sputterCount = 0
    @State private var flare = false
    @State private var lowered = false
    /// When the last letter was hit: sparks fly for `CausticEngraver.sparkLife`.
    @State private var hitAt: Date?
    @State private var sparking = false
    /// DEBUG design evals only: a fixed spark phase.
    @State private var frozenSpark: Double?

    private var chars: [Character] { Array(phrase) }
    private var keyboardUp: Bool { CausticKeyboard.shared.overlap > 0 }

    var body: some View {
        VStack(spacing: 12) {
            slab
            Text(spec.typingStrict ? "CAPITALS AND PUNCTUATION COUNT" : "CASE AND PUNCTUATION IGNORED")
                .font(CausticType.engraved(6.5))
                .projectedLight(CausticPalette.brass.opacity(0.8), bloom: 2)
            CausticKeyboardField(active: !lowered, onCharacter: type, onBackspace: {}, onReturn: {})
                .frame(width: 1, height: 1)
                .opacity(0.01)
        }
        // Keep the slab clear of the keyboard and the shutter seal on its rim.
        .padding(.bottom, keyboardUp ? 120 : 0)
        .animation(.easeOut(duration: 0.25), value: keyboardUp)
        .onAppear {
            skipUntyped()
            #if DEBUG
            // Design eval: N letters already burned, the latest hit's sparks frozen mid-flight.
            let n = UserDefaults.standard.integer(forKey: "RiseTypedCount")
            if n > 0 {
                burned = min(n, chars.count - 1)
                skipUntyped()
                frozenSpark = 0.35
            }
            #endif
        }
    }

    private var slab: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !sparking)) { context in
            let phase = frozenSpark ?? hitAt.map { min(1, context.date.timeIntervalSince($0) / CausticEngraver.sparkLife) } ?? 1
            inscription
                .multilineTextAlignment(.center)
                .lineSpacing(8)
                .textRenderer(CausticEngraver(progress: Double(burned), burned: burned, sputter: sputter, flare: flare ? 1 : 0,
                                              spark: phase, railOffset: 30))
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 26)
        .padding(.top, 54)
        .padding(.bottom, 26)
        .background {
            ZStack(alignment: .top) {
                // Honed slate with mineral grain and a bevelled edge.
                CausticPart(kind: .box, shape: 6, bevel: 9, surface: .stone, base: CausticSurfaceMaterial.slate, grain: 0.9, seed: 17)
                // A shallow sunken field the inscription is cut into.
                CausticPart(kind: .box, shape: 3, bevel: 4, recessed: true, surface: .stone, base: Color(hex: 0x232425), grain: 0.8, seed: 18, shadow: 3)
                    .padding(.horizontal, 14).padding(.top, 40).padding(.bottom, 14)
                // The carriage rail across the top of the slab.
                CausticPart(kind: .box, shape: 2, bevel: 2, surface: .brushed, base: CausticSurfaceMaterial.brassBody, tint: CausticSurfaceMaterial.brassSpec, grain: 0.6, seed: 19)
                    .frame(height: 5)
                    .padding(.horizontal, 12)
                    .padding(.top, 22)
            }
            .shadow(color: .black.opacity(0.9), radius: 10, y: 6)
        }
        .padding(.horizontal, 16)
        .scaleEffect(lowered ? 0.94 : 1)
        .offset(y: lowered ? 36 : 0)
        .opacity(lowered ? 0.3 : 1)
        .animation(.easeIn(duration: 0.5), value: lowered)
        .accessibilityElement()
        .accessibilityLabel(phrase)
        .accessibilityValue("\(burned) of \(chars.count) letters")
    }

    /// The phrase as one Text whose every character carries its index, so the
    /// renderer knows exactly which laid-out glyph is which.
    private var inscription: Text {
        var text = Text(verbatim: "")
        for (i, ch) in chars.enumerated() {
            let glyph = Text(verbatim: String(ch)).customAttribute(CausticGlyphIndex(index: i))
            text = Text("\(text)\(glyph)")
        }
        return text
            .font(.system(size: 22, weight: .semibold, design: .serif))
            .foregroundStyle(Color.white)    // only ever drawn through a colour multiply
    }

    /// In lax mode punctuation burns in by itself.
    private func skipUntyped() {
        while burned < chars.count, !CausticPhrases.mustType(chars[burned], strict: spec.typingStrict) { burned += 1 }
    }

    private func type(_ ch: Character) -> Bool {
        guard burned < chars.count, !lowered else { return false }
        if CausticPhrases.matches(ch, chars[burned], strict: spec.typingStrict) {
            withAnimation(.spring(response: 0.16, dampingFraction: 1)) {
                burned += 1
                skipUntyped()
            }
            CausticHaptics.shared.chisel()
            hitAt = Date()
            sparking = true
            Task {
                try? await Task.sleep(for: .milliseconds(Int(CausticEngraver.sparkLife * 1000) + 40))
                if let hitAt, Date().timeIntervalSince(hitAt) >= CausticEngraver.sparkLife { sparking = false }
            }
            if burned >= chars.count {
                withAnimation(.easeOut(duration: 0.25)) { flare = true }
                CausticHaptics.shared.crystalSwell()
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    lowered = true
                    try? await Task.sleep(for: .milliseconds(450))
                    onComplete()
                }
            }
            return true
        }
        // Sputters dull vermilion in place; progress is kept.
        CausticHaptics.shared.dullThud()
        sputter = true
        sputterCount += 1
        let n = sputterCount
        Task {
            try? await Task.sleep(for: .milliseconds(320))
            if n == sputterCount { sputter = false }
        }
        return false
    }
}

/// Tags each character of the inscription with its index in the phrase.
struct CausticGlyphIndex: TextAttribute {
    var index: Int
}

/// Draws the inscription from its real text layout: ghost-etched ivory for
/// what's left, the current letter marked, molten-gold relief for what's
/// burned, and the overhead carriage + laser aligned to the exact glyph being
/// typed (interpolated between glyphs as the carriage travels).
struct CausticEngraver: TextRenderer {
    static let sparkLife = 0.45

    var progress: Double
    var burned: Int
    var sputter: Bool
    var flare: Double
    /// 0 → 1 over the life of the latest hit's sparks.
    var spark: Double
    /// Height of the carriage rail above the first line's top.
    var railOffset: CGFloat

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, flare) }
        set { progress = newValue.first; flare = newValue.second }
    }

    var displayPadding: EdgeInsets { EdgeInsets(top: railOffset + 12, leading: 0, bottom: 12, trailing: 0) }

    /// Every glyph's typographic rectangle by phrase index.
    static func glyphRects(_ layout: Text.Layout) -> [Int: CGRect] {
        var rects: [Int: CGRect] = [:]
        for line in layout {
            for run in line {
                guard let tag = run[CausticGlyphIndex.self] else { continue }
                rects[tag.index] = run.typographicBounds.rect
            }
        }
        return rects
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        let rects = Self.glyphRects(layout)
        let top = rects.values.map(\.minY).min() ?? 0
        let railY = top - railOffset

        for line in layout {
            for run in line {
                guard let i = run[CausticGlyphIndex.self]?.index else { ctx.draw(run); continue }
                if i < burned {
                    // Molten-gold relief: a cast shadow, a hot rim, the body, a glow.
                    var shadow = ctx
                    shadow.translateBy(x: 0.7, y: 1.1)
                    shadow.addFilter(.colorMultiply(Color(hex: 0x1A0E04)))
                    shadow.draw(run)
                    var glow = ctx
                    glow.addFilter(.blur(radius: 3 + 4 * flare))
                    glow.addFilter(.colorMultiply(CausticPalette.candle))
                    glow.opacity = 0.55 + 0.35 * flare
                    glow.draw(run)
                    var body = ctx
                    body.addFilter(.colorMultiply(flare > 0.5 ? CausticSurfaceMaterial.moltenGold : CausticPalette.gold))
                    body.draw(run)
                    var rim = ctx
                    rim.clip(to: Path(run.typographicBounds.rect.insetBy(dx: -2, dy: 0).divided(atDistance: run.typographicBounds.rect.height * 0.42, from: .minYEdge).slice))
                    rim.translateBy(x: -0.35, y: -0.45)
                    rim.addFilter(.colorMultiply(CausticSurfaceMaterial.moltenGold))
                    rim.opacity = 0.7
                    rim.draw(run)
                } else {
                    // Ghost-etched: a dark cut and a faint lit lip, filled ~52 % parchment.
                    var cut = ctx
                    cut.translateBy(x: -0.4, y: -0.7)
                    cut.addFilter(.colorMultiply(.black))
                    cut.opacity = 0.85
                    cut.draw(run)
                    var lip = ctx
                    lip.translateBy(x: 0.3, y: 0.6)
                    lip.addFilter(.colorMultiply(CausticSurfaceMaterial.brassSpec))
                    lip.opacity = 0.16
                    lip.draw(run)
                    var fill = ctx
                    let current = i == burned
                    fill.addFilter(.colorMultiply(current && sputter ? CausticPalette.ember : CausticPalette.ivory))
                    fill.opacity = current ? 0.9 : 0.52
                    fill.draw(run)
                }
            }
        }

        guard !rects.isEmpty else { return }
        // The carriage travels along the rail to above the exact glyph.
        let target = Self.position(of: progress, in: rects)
        let carriageX = target.x
        // Rail shoe + carriage body.
        let body = CGRect(x: carriageX - 9, y: railY - 7, width: 18, height: 10)
        ctx.fill(Path(roundedRect: body, cornerRadius: 2), with: .linearGradient(
            Gradient(colors: [CausticSurfaceMaterial.brassSpec, CausticSurfaceMaterial.brassBody, CausticSurfaceMaterial.brassDark]),
            startPoint: CGPoint(x: body.minX, y: body.minY), endPoint: CGPoint(x: body.minX, y: body.maxY)))
        ctx.stroke(Path(roundedRect: body, cornerRadius: 2), with: .color(.black.opacity(0.6)), lineWidth: 0.6)
        let nozzle = CGRect(x: carriageX - 2.5, y: body.maxY, width: 5, height: 5)
        ctx.fill(Path(nozzle), with: .color(CausticSurfaceMaterial.brassDark))

        guard burned < rects.count || spark < 1 else { return }
        // The pinpoint amber laser straight down onto the glyph.
        let beamColor = sputter ? CausticPalette.ember : CausticPalette.candle
        let hitY = target.y
        var beam = Path()
        beam.move(to: CGPoint(x: carriageX, y: nozzle.maxY))
        beam.addLine(to: CGPoint(x: carriageX, y: hitY))
        let firing = spark < 1
        var g = ctx
        g.addFilter(.blur(radius: 2.5))
        g.stroke(beam, with: .color(beamColor.opacity(firing ? 0.8 : 0.35)), lineWidth: 3)
        ctx.stroke(beam, with: .color(beamColor.opacity(firing ? 0.95 : 0.55)), lineWidth: firing ? 1.1 : 0.7)
        let dot = CGRect(x: carriageX - 2, y: hitY - 2, width: 4, height: 4)
        var dg = ctx
        dg.addFilter(.blur(radius: 3))
        dg.fill(Path(ellipseIn: dot.insetBy(dx: -3, dy: -3)), with: .color(beamColor.opacity(firing ? 0.9 : 0.4)))
        ctx.fill(Path(ellipseIn: dot), with: .color((firing ? CausticSurfaceMaterial.moltenGold : beamColor).opacity(0.9)))

        // Micro-sparks thrown off the freshly melted glyph.
        if firing, burned > 0, let hit = rects[burned - 1] {
            let origin = CGPoint(x: hit.midX, y: hit.minY + hit.height * 0.35)
            var rng = SplitMix(seed: UInt64(burned) &* 7919)
            for _ in 0..<12 {
                let a = -Double.pi / 2 + (rng.unit() - 0.5) * 2.6
                let v = 14 + rng.unit() * 20
                let t = spark
                let p = CGPoint(x: origin.x + cos(a) * v * t, y: origin.y + sin(a) * v * t + 26 * t * t)
                let r = 0.7 + rng.unit() * 0.8
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                         with: .color(CausticSurfaceMaterial.moltenGold.opacity((1 - t) * 0.95)))
            }
        }
    }

    /// The point the laser lands on for a fractional progress: between the
    /// centres of consecutive glyphs (wrapped lines included).
    static func position(of progress: Double, in rects: [Int: CGRect]) -> CGPoint {
        let last = (rects.keys.max() ?? 0)
        func anchor(_ i: Int) -> CGPoint {
            if let r = rects[min(max(i, 0), last)] { return CGPoint(x: r.midX, y: r.minY + r.height * 0.3) }
            return .zero
        }
        let p = max(0, min(Double(last), progress))
        let i0 = Int(p.rounded(.down)), i1 = min(i0 + 1, last)
        let f = p - Double(i0)
        let a = anchor(i0), b = anchor(i1)
        return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }
}
