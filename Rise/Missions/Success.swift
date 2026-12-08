import SwiftUI

/// A ring of light that bursts out from whatever was just solved.
struct SolvedBurst: View {
    var color: Color = Palette.ok
    /// Round for a round mark; otherwise it follows the answer box.
    var round = false
    @State private var go = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: round ? 999 : 22)
                .stroke(color, lineWidth: 3)
                .scaleEffect(go ? 1.35 : 0.95)
                .opacity(go ? 0 : 0.9)
            ForEach(0..<10, id: \.self) { i in
                let angle = Double(i) / 10 * 2 * .pi
                Circle()
                    .fill(i.isMultiple(of: 2) ? color : Palette.signal)
                    .frame(width: 7, height: 7)
                    .offset(x: go ? cos(angle) * (round ? 110 : 140) : 0, y: go ? sin(angle) * (round ? 110 : 70) : 0)
                    .opacity(go ? 0 : 1)
            }
        }
        .opacity(reduceMotion ? 0 : 1)
        .onAppear { withAnimation(.easeOut(duration: 0.7)) { go = true } }
    }
}

/// The "you got it" moment every mission shares: a green badge that pops in
/// over the mission with a burst and a success tap.
struct SuccessBadge: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.title3.weight(.semibold))
            .foregroundStyle(Palette.ok)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 22)
            .frame(minHeight: 56)
            .background(Color.black.opacity(0.85), in: .capsule)
            .background(Palette.ok.opacity(0.18), in: .capsule)
            .overlay(Capsule().stroke(Palette.ok, lineWidth: 2))
            .overlay { SolvedBurst().allowsHitTesting(false) }
            .shadow(color: Palette.ok.opacity(0.35), radius: 24)
            .padding(24)
    }
}

extension View {
    /// Shows `SuccessBadge` over this view while `text` is set.
    func successBadge(_ text: String?) -> some View {
        overlay {
            if let text {
                SuccessBadge(text: text)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: text)
        .sensoryFeedback(trigger: text) { _, new in new == nil ? nil : .success }
        .onChange(of: text) { _, new in
            if let new { AccessibilityNotification.Announcement(new).post() }
        }
    }
}

/// How long a mission's success moment stays up before moving on.
enum SuccessTiming {
    static let beat: Duration = .milliseconds(900)
}
