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

/// Math — The Refracting Prism (§5.1). A broad dark crystal slab blocks the
/// beam with the equation projected huge in ivory onto its matte face, above a
/// 3×4 grid of recessed basalt keys backlit amber. Each right answer splits a
/// facet into alignment; the last rotates the monolith into the optical axis
/// and the dawn beam punches through.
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
        VStack(spacing: 18) {
            slab
            keypad
        }
        .padding(.horizontal, 22)
        .onAppear { equation = .random(spec.step.difficulty) }
    }

    private var slab: some View {
        ZStack {
            // The crystal slab with its facets: aligned ones stand vertical and glow.
            CausticSlabShape()
                .fill(LinearGradient(colors: [Color(hex: 0x16130F), Color(hex: 0x070605)], startPoint: .top, endPoint: .bottom))
                .overlay(CausticSlabShape().stroke(CausticPalette.candle.opacity(through ? 0.9 : 0.35), lineWidth: 1))
            Canvas { ctx, size in
                for i in 0..<total {
                    let x = size.width * (Double(i) + 1) / Double(total + 1)
                    let aligned = i < solved
                    let skew = aligned ? 0 : 18.0
                    var p = Path()
                    p.move(to: CGPoint(x: x - skew, y: 8)); p.addLine(to: CGPoint(x: x + skew, y: size.height - 8))
                    ctx.stroke(p, with: .color((aligned ? CausticPalette.candle : CausticPalette.ivory).opacity(aligned ? 0.8 : 0.12)), lineWidth: aligned ? 1.4 : 0.8)
                }
            }
            VStack(spacing: 6) {
                Text(equation.text)
                    .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .projectedLight(CausticPalette.ivory, bloom: 5)
                    .accessibilityLabel(equation.spoken)
                Text(input.isEmpty ? " " : input)
                    .font(.system(size: 34, weight: .bold, design: .monospaced))
                    .projectedLight(scatter ? CausticPalette.ember.opacity(0.7) : CausticPalette.candle, bloom: 4)
                    .blur(radius: scatter ? 3 : 0)
                    .scaleEffect(scatter ? 1.2 : 1)
                    .accessibilityLabel("Answer \(input)")
                Text("FACET \(min(solved + 1, total)) OF \(total)").font(CausticType.engraved(7)).projectedLight(CausticPalette.brass, bloom: 2)
            }
            .padding(.horizontal, 16)
            if through {
                CausticBeam(intensity: 2)
            }
        }
        .frame(height: 190)
        .rotation3DEffect(.degrees(through ? 0 : 8), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        .animation(.spring(response: 0.6, dampingFraction: 1), value: through)
        .animation(.easeOut(duration: 0.25), value: solved)
    }

    private var keypad: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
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
    }

    private func type(_ d: Int) {
        guard !through, input.count < 5 else { return }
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
            Task {
                try? await Task.sleep(for: .milliseconds(280))
                input = ""
                scatter = false
            }
        }
    }
}

struct CausticSlabShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c: CGFloat = 18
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

/// A recessed basalt optical key, backlit amber like a night cockpit
/// instrument; depresses 2 mm with a mechanical switch tick.
struct CausticBasaltKey: View {
    let label: String
    var dim = false
    let action: () -> Void
    @GestureState private var pressed = false

    var body: some View {
        ZStack {
            CausticSlabShape()
                .fill(LinearGradient(colors: [Color(hex: 0x141210), Color(hex: 0x0A0908)], startPoint: .top, endPoint: .bottom))
                .overlay(CausticSlabShape().stroke(Color.black, lineWidth: 2).offset(y: pressed ? 0 : -1))
                .overlay(CausticSlabShape().stroke(CausticPalette.candle.opacity(pressed ? 0.6 : 0.18), lineWidth: 1))
            Text(label)
                .font(.system(size: dim ? 15 : 26, weight: .semibold, design: .rounded).monospacedDigit())
                .projectedLight(dim ? CausticPalette.brass : CausticPalette.candle, bloom: pressed ? 8 : 4)
        }
        .frame(maxWidth: .infinity, minHeight: 58, maxHeight: 58)
        .offset(y: pressed ? 2 : 0)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($pressed) { _, s, _ in if !s { s = true } }
            .onEnded { _ in CausticHaptics.shared.keySwitch(); action() })
        .accessibilityLabel(label == "⌫" ? "Delete" : label == "CLR" ? "Clear" : label)
        .accessibilityAddTraits([.isButton, .isKeyboardKey])
        .accessibilityAction { action() }
    }
}
