import SwiftUI

/// Typing — The Laser Engraving Bench (§5.4). A wide matte-slate slab across
/// the beam; the phrase ghost-etched in warm-ivory outlines above the dark
/// keyboard rising from the bottom rim. Every correct keystroke fires the
/// overhead amber laser onto that letter, melting it into molten gold; a
/// mistyped letter sputters vermilion in place without wiping progress. The
/// last character flares the inscription and lowers the slab into the floor.
struct CausticEngravingBench: View {
    let spec: CausticSpec
    let phrase: String
    let onComplete: () -> Void

    @State private var burned = 0
    @State private var sputter = false
    @State private var sputterCount = 0
    @State private var flare = false
    @State private var lowered = false

    private var chars: [Character] { Array(phrase) }

    var body: some View {
        VStack(spacing: 14) {
            // Overhead laser carriage on its rail.
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(CausticPalette.brass.opacity(0.6)).frame(height: 1)
                    let f = chars.isEmpty ? 0 : Double(burned) / Double(chars.count)
                    VStack(spacing: 0) {
                        RoundedRectangle(cornerRadius: 1).fill(CausticPalette.brassLit).frame(width: 14, height: 6)
                        Rectangle().fill((sputter ? CausticPalette.ember : CausticPalette.candle).opacity(0.85)).frame(width: 1, height: 22)
                            .shadow(color: CausticPalette.candle, radius: 3)
                    }
                    .offset(x: geo.size.width * f - 7, y: 11)
                    .animation(.spring(response: 0.18, dampingFraction: 1), value: burned)
                }
            }
            .frame(height: 28)
            .padding(.horizontal, 26)

            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [Color(hex: 0x1B1D20), Color(hex: 0x0E0F11)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
                Text(inscription)
                    .font(.system(size: 22, weight: .semibold, design: .serif))
                    .multilineTextAlignment(.center)
                    .lineSpacing(6)
                    .padding(18)
                    .shadow(color: CausticPalette.candle.opacity(flare ? 0.9 : 0.35), radius: flare ? 10 : 3)
                    .accessibilityLabel(phrase)
                    .accessibilityValue("\(burned) of \(chars.count) letters")
            }
            .frame(minHeight: 150, maxHeight: 190)
            .padding(.horizontal, 18)
            .scaleEffect(lowered ? 0.9 : 1)
            .offset(y: lowered ? 40 : 0)
            .opacity(lowered ? 0.25 : 1)
            .animation(.easeIn(duration: 0.5), value: lowered)
            Text(spec.typingStrict ? "CAPITALS AND PUNCTUATION COUNT" : "CASE AND PUNCTUATION IGNORED")
                .font(CausticType.engraved(6.5))
                .projectedLight(CausticPalette.brass.opacity(0.8), bloom: 2)
            CausticKeyboardField(active: !lowered, onCharacter: type, onBackspace: {}, onReturn: {})
                .frame(width: 1, height: 1)
                .opacity(0.01)
        }
        .onAppear(perform: skipUntyped)
    }

    private var inscription: AttributedString {
        var s = AttributedString()
        for (i, ch) in chars.enumerated() {
            var a = AttributedString(String(ch))
            if i < burned {
                a.foregroundColor = flare ? CausticPalette.ivory : CausticPalette.gold
            } else if i == burned {
                a.foregroundColor = sputter ? CausticPalette.ember : CausticPalette.ivory.opacity(0.75)
                a.underlineStyle = .single
            } else {
                a.foregroundColor = CausticPalette.ivory.opacity(0.28)
            }
            s.append(a)
        }
        return s
    }

    /// In lax mode punctuation burns in by itself.
    private func skipUntyped() {
        while burned < chars.count, !CausticPhrases.mustType(chars[burned], strict: spec.typingStrict) { burned += 1 }
    }

    private func type(_ ch: Character) -> Bool {
        guard burned < chars.count, !lowered else { return false }
        if CausticPhrases.matches(ch, chars[burned], strict: spec.typingStrict) {
            burned += 1
            CausticHaptics.shared.chisel()
            skipUntyped()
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
