import SwiftUI

// The mission screens, in the slab's material: you are inside the stone until
// you're up. A slit at the top shows the sky of the alarm's hour and closes as
// the next backup nears; the chain is a row of crossbars that snap as you
// solve them; holds bore through the stone, run light down a wire, or grind
// plates shut.

/// Plain basalt, grained like the slab.
struct StoneFill: View {
    var color: Color = SlabPainter.stone
    var strength: Float = 1

    var body: some View {
        Rectangle()
            .fill(color)
            .visualEffect { content, proxy in
                content.colorEffect(ShaderLibrary.stoneGrain(.float2(proxy.size), .float2(0, 0), .float(strength)))
            }
            .accessibilityHidden(true)
    }
}

extension AlarmConfig {
    /// The sky at this alarm's hour.
    func sky(brightness: Double = 1) -> Color { Sky.color(Double(hour * 60 + minute), brightness: brightness) }
}

// MARK: - Crossbars

/// The chain as crossbars bolted across the slit: solved ones snapped in two,
/// the current one lit by the sky behind it, the rest dull stone.
struct CrossbarChain: View {
    let steps: [MissionStep]
    let current: Int
    var sky: Color = Sky.color(420)

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                bar(step.kind, solved: index < current, now: index == current)
            }
        }
        .frame(height: 34)
        .animation(.spring(response: 0.42, dampingFraction: 0.62), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mission \(min(current + 1, steps.count)) of \(steps.count): \(steps.indices.contains(current) ? steps[current].kind.title : "done")")
    }

    @ViewBuilder
    private func bar(_ kind: MissionKind, solved: Bool, now: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        ZStack {
            if solved {
                // Snapped: two halves knocked apart, the sky showing through the break.
                HStack(spacing: 7) {
                    shape.fill(SlabPainter.crossbar).rotationEffect(.degrees(-5), anchor: .leading).offset(y: 3)
                    shape.fill(SlabPainter.crossbar).rotationEffect(.degrees(6), anchor: .trailing).offset(y: 4)
                }
                .background(sky.opacity(0.35).blur(radius: 6))
                .opacity(0.75)
                .transition(.scale(scale: 1.08).combined(with: .opacity))
            } else {
                shape.fill(SlabPainter.crossbar)
                    .overlay(shape.strokeBorder(now ? sky : SlabPainter.engraving.opacity(0.6), lineWidth: now ? 1.5 : 1))
                    .shadow(color: now ? sky.opacity(0.55) : .clear, radius: 8)
                Image(systemName: kind.systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(now ? SlabPainter.wire : SlabPainter.engraving)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - The backup edge

/// A slit through the stone showing the alarm's sky. It closes from the right
/// as the next backup nears, its closing edge burning ember.
struct SkySlit: View {
    let start: Date
    let end: Date
    var sky: Color
    @State private var width: CGFloat = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let total = max(end.timeIntervalSince(start), 1)
            let left = min(max(end.timeIntervalSince(context.date) / total, 0), 1)
            let open = max(width * left, 6)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.55))
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [sky.opacity(0.85), sky], startPoint: .leading, endPoint: .trailing))
                    .frame(width: open)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(SlabPainter.ember).frame(width: 2)
                            .shadow(color: SlabPainter.ember, radius: 5)
                    }
                    .animation(.linear(duration: 1), value: left)
            }
        }
        .frame(height: 10)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityHidden(true)
    }
}

// MARK: - Holds

struct HoldPhase {
    var progress: Double
    var pressing: Bool
    var done: Bool
    var pressStart: Date
    var detents: Int

    func label(_ title: String, duration: Double, countsDown: Bool) -> String {
        if done { return "Done" }
        guard pressing else { return title }
        if countsDown {
            return "\(max(Int((duration - Date().timeIntervalSince(pressStart)).rounded(.up)), 1)) s"
        }
        return "Keep holding"
    }
}

/// A press-and-hold surface: owns the timing, detents, haptics and accessibility,
/// and lets its content draw the hold however it likes.
struct HoldSurface<Content: View>: View {
    var duration: Double
    var detentEvery: Double? = nil
    var title: String
    let onComplete: () -> Void
    @ViewBuilder var content: (HoldPhase) -> Content

    @State private var progress: Double = 0
    @State private var pressing = false
    @State private var done = false
    @State private var pressStart = Date()
    @State private var detents = 0

    var body: some View {
        content(HoldPhase(progress: progress, pressing: pressing, done: done, pressStart: pressStart, detents: detents))
            .contentShape(.rect)
            .onLongPressGesture(minimumDuration: duration, maximumDistance: 60) {
                done = true
                onComplete()
            } onPressingChanged: { isPressing in
                guard !done else { return }
                pressing = isPressing
                if isPressing {
                    pressStart = .now
                    withAnimation(.linear(duration: duration)) { progress = 1 }
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { progress = 0 }
                }
            }
            .task(id: pressing) {
                guard pressing, let every = detentEvery else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(every))
                    guard !Task.isCancelled, pressing else { return }
                    detents += 1
                }
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: pressing) { _, now in now }
            .sensoryFeedback(.impact(weight: .heavy), trigger: detents)
            .sensoryFeedback(.success, trigger: done)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityHint("Touch and hold for \(duration.formatted()) seconds.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onComplete() }
    }
}

/// "I'm up": hold and a borehole widens through the stone until it's all sky.
struct BoreHold: View {
    var duration: Double
    var title: String
    var sky: Color
    let onComplete: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HoldSurface(duration: duration, title: title, onComplete: onComplete) { phase in
            let side: CGFloat = 236
            let bore = 30 + (side - 30) * phase.progress
            ZStack {
                Circle().fill(SlabPainter.crossbar)
                Circle().strokeBorder(SlabPainter.engraving.opacity(0.7), lineWidth: 1)
                Circle()
                    .fill(RadialGradient(colors: [sky, sky.opacity(0.7)], center: .center, startRadius: 0, endRadius: side / 2))
                    .frame(width: bore, height: bore)
                    .shadow(color: sky.opacity(0.6), radius: 14)
                Circle().stroke(SlabPainter.wire.opacity(0.7), lineWidth: 1).frame(width: bore, height: bore)
                if reduceMotion {
                    Circle().trim(from: 0, to: phase.progress)
                        .stroke(SlabPainter.wire, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90)).padding(3)
                }
                VStack(spacing: 8) {
                    Image(systemName: phase.done ? "checkmark" : "sun.max.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                    TimelineView(.periodic(from: phase.pressStart, by: 0.25)) { _ in
                        Text(phase.label(title, duration: duration, countsDown: false))
                            .font(.headline)
                            .multilineTextAlignment(.center)
                    }
                }
                .foregroundStyle(SlabPainter.wire)
                .shadow(color: .black.opacity(0.7), radius: 6)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .frame(width: side, height: side)
        }
    }
}

/// The wake-up check: a live wire across the stone. Hold it and light runs its
/// length; once it's through, the wire dissolves.
struct WireHold: View {
    var duration: Double
    var title: String
    let onComplete: () -> Void

    var body: some View {
        HoldSurface(duration: duration, title: title, onComplete: onComplete) { phase in
            VStack(spacing: 18) {
                ZStack {
                    Capsule().fill(SlabPainter.engraving.opacity(0.7)).frame(height: 2)
                    Capsule().fill(SlabPainter.ember).frame(height: 2)
                        .shadow(color: SlabPainter.ember, radius: 6)
                        .scaleEffect(x: phase.progress, anchor: .leading)
                    Circle().fill(SlabPainter.wire).frame(width: 14, height: 14)
                        .shadow(color: SlabPainter.wire.opacity(0.8), radius: phase.pressing ? 12 : 4)
                        .scaleEffect(phase.pressing ? 1.3 : 1)
                }
                .opacity(phase.done ? 0 : 1)
                .scaleEffect(x: phase.done ? 1.15 : 1, y: phase.done ? 0.2 : 1)
                .blur(radius: phase.done ? 6 : 0)
                .animation(.easeOut(duration: 0.5), value: phase.done)
                .animation(.spring(response: 0.3), value: phase.pressing)
                TimelineView(.periodic(from: phase.pressStart, by: 0.25)) { _ in
                    Text(phase.label(title, duration: duration, countsDown: false).uppercased())
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .tracking(2)
                        .foregroundStyle(phase.pressing ? SlabPainter.wire : SlabPainter.engravingLit)
                }
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, minHeight: 160)
        }
    }
}

/// The emergency stop: hold, and two stone plates grind in from the edges over
/// 30 seconds, jolting at every 5-second detent, until the morning is sealed.
struct PlatesHold: View {
    var duration: Double = 30
    var detentEvery: Double = 5
    let onComplete: () -> Void

    var body: some View {
        HoldSurface(duration: duration, detentEvery: detentEvery, title: "Hold 30 s", onComplete: onComplete) { phase in
            Plates(phase: phase, duration: duration)
        }
    }

    private struct Plates: View {
        let phase: HoldPhase
        let duration: Double
        @State private var width: CGFloat = 0
        @State private var jolt: CGFloat = 0
        private static let crimson = Color(red: 0.80, green: 0.22, blue: 0.20)

        var body: some View {
            let half = width / 2
            let closed = half * phase.progress
            ZStack {
                // The gap: a dim red morning.
                LinearGradient(colors: [Color(red: 0.22, green: 0.04, blue: 0.05), Color(red: 0.08, green: 0.02, blue: 0.03)],
                               startPoint: .top, endPoint: .bottom)
                HStack(spacing: 0) {
                    plate(edge: .trailing).frame(width: closed)
                    Spacer(minLength: 0)
                    plate(edge: .leading).frame(width: closed)
                }
                .offset(x: jolt)
                TimelineView(.periodic(from: phase.pressStart, by: 0.25)) { _ in
                    VStack(spacing: 6) {
                        Image(systemName: phase.done ? "checkmark" : "hand.raised.fill")
                            .font(.system(size: 26, weight: .semibold))
                        Text(phase.label("Hold 30 s", duration: duration, countsDown: true))
                            .font(.system(size: 22, weight: .semibold).monospacedDigit())
                    }
                    .foregroundStyle(SlabPainter.wire)
                    .shadow(color: .black.opacity(0.8), radius: 6)
                }
            }
            .clipShape(.rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(SlabPainter.engraving.opacity(0.5), lineWidth: 1))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onChange(of: phase.detents) { _, _ in
                withAnimation(.spring(response: 0.12, dampingFraction: 0.3)) { jolt = 3 }
                withAnimation(.spring(response: 0.25, dampingFraction: 0.5).delay(0.08)) { jolt = 0 }
            }
        }

        private func plate(edge: HorizontalEdge) -> some View {
            StoneFill(color: SlabPainter.crossbar)
                .overlay(alignment: edge == .trailing ? .trailing : .leading) {
                    Rectangle().fill(Self.crimson).frame(width: 2)
                        .shadow(color: Self.crimson, radius: 8)
                        .opacity(phase.progress > 0.01 ? 1 : 0)
                }
        }
    }
}

// MARK: - Engraved button

/// A label engraved into the stone, the slab's version of a secondary button.
struct EngravedButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .tracking(1.6)
                .foregroundStyle(SlabPainter.engravingLit)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(SlabPainter.crossbar, in: .rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(SlabPainter.engraving.opacity(0.6), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
