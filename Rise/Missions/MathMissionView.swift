import SwiftUI

struct MathProblem: Equatable {
    let a: Int
    let b: Int
    /// nil: plain addition `a + b`.
    let c: Int?

    var text: String { c.map { "\(a) × \(b) + \($0)" } ?? "\(a) + \(b)" }
    var answer: Int { c.map { a * b + $0 } ?? a + b }
    var spoken: String { c.map { "\(a) times \(b) plus \($0)" } ?? "\(a) plus \(b)" }

    static func random(_ difficulty: Difficulty = .normal) -> MathProblem {
        switch difficulty {
        case .easy: MathProblem(a: .random(in: 12...59), b: .random(in: 11...39), c: nil)
        case .normal: MathProblem(a: .random(in: 6...14), b: .random(in: 6...14), c: .random(in: 11...89))
        case .hard: MathProblem(a: .random(in: 13...24), b: .random(in: 7...14), c: .random(in: 101...399))
        }
    }
}

/// Three sums on a big dark keypad (no bright system keyboard at 6 a.m.).
/// The answer checks itself as soon as it has enough digits.
struct MathMissionView: View {
    var problemCount = 3
    var difficulty: Difficulty = .normal
    let onComplete: () -> Void

    @State private var problem = MathProblem.random()
    @State private var solved = 0
    @State private var input = ""
    @State private var kicks = 0
    @State private var wrongFlash = false
    /// The sum just solved, shown in green for a moment before the next one.
    @State private var correct: MathProblem?
    @State private var cheers = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)

            HStack(spacing: 10) {
                Text("Sum \(min(solved + 1, problemCount)) of \(problemCount)")
                    .font(.headline)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .foregroundStyle(Palette.ink)
                    .contentTransition(.numericText())
                HStack(spacing: 5) {
                    ForEach(0..<problemCount, id: \.self) { i in
                        Capsule()
                            .fill(i < solved ? Palette.ok : i == solved ? Palette.signal : Palette.faint)
                            .frame(width: 18, height: 4)
                            .scaleEffect(correct != nil && i == solved - 1 ? 1.5 : 1)
                    }
                }
                .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 12)

            Group {
                if let correct {
                    Text("\(correct.text) = \(correct.answer)")
                        .foregroundStyle(Palette.ok)
                } else {
                    equation
                }
            }
                .font(.system(size: 52, weight: .bold).monospacedDigit())
                .minimumScaleFactor(0.66)
                .lineLimit(1)
                .foregroundStyle(Palette.ink)
                .contentTransition(.numericText())
                .layoutPriority(1)
                .accessibilityLabel(problem.spoken)

            answerSlot
                .padding(.top, 18)
                .modifier(Kick(animatableData: CGFloat(kicks)))
                .overlay { if correct != nil { SolvedBurst().allowsHitTesting(false) } }
            Group {
                if correct != nil {
                    Label(solved >= problemCount ? "Correct! That's all of them" : "Correct! \(praise)", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(Palette.ok)
                } else {
                    Text(wrongFlash ? "Not quite — try again" : "Answers check automatically")
                        .font(.footnote)
                        .foregroundStyle(wrongFlash ? Palette.error : Palette.pencil)
                }
            }
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .padding(.top, 8)
                .frame(minHeight: 28)

            Spacer(minLength: 16)

            Keypad(onDigit: type, onDelete: { if !input.isEmpty { input.removeLast() } }, onClear: { input = "" })
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
        }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: input)
        .sensoryFeedback(.error, trigger: kicks)
        .sensoryFeedback(.success, trigger: cheers)
        .onAppear { if difficulty != .normal { problem = .random(difficulty) } }
    }

    private var equation: Text {
        let op = { (s: String) in Text(s).foregroundStyle(Palette.signal) }
        if let c = problem.c {
            return Text("\(problem.a) \(op("×")) \(problem.b) \(op("+")) \(c)")
        }
        return Text("\(problem.a) \(op("+")) \(problem.b)")
    }

    private var praise: String {
        ["Nice.", "Sharp.", "Good.", "Keep going.", "Waking up."][(solved + problem.a) % 5]
    }

    private var answerSlot: some View {
        HStack(spacing: 8) {
            if let correct {
                Text(String(correct.answer))
                    .font(.system(size: 44, weight: .bold).monospacedDigit())
                    .foregroundStyle(Palette.ok)
                Image(systemName: "checkmark")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(Palette.ok)
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
            } else {
                HStack(spacing: 2) {
                    Text(input)
                        .font(.system(size: 44, weight: .bold).monospacedDigit())
                        .foregroundStyle(wrongFlash ? Palette.error : Palette.ink)
                    Rectangle()
                        .fill(Palette.signal)
                        .frame(width: 2, height: 34)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(minWidth: 160, minHeight: 68)
        .padding(.horizontal, 16)
        .background(correct != nil ? Palette.ok.opacity(0.18) : Palette.key, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(correct != nil ? Palette.ok : wrongFlash ? Palette.error : Palette.faint,
                                                           lineWidth: correct != nil ? 2 : 1))
        .scaleEffect(correct != nil ? 1.08 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Answer")
        .accessibilityValue(input.isEmpty ? "empty" : input)
    }

    private func type(_ digit: Int) {
        guard correct == nil, input.count < 4 else { return }
        input.append(String(digit))
        let expected = String(problem.answer)
        if input == expected {
            // Hold the solved sum on screen in green so you see you got it.
            withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) {
                correct = problem
                solved += 1
            }
            cheers += 1
            input = ""
            let last = solved >= problemCount
            AccessibilityNotification.Announcement(last ? "Correct. All sums done" : "Correct. Next sum").post()
            Task {
                try? await Task.sleep(for: .milliseconds(last ? 900 : 800))
                if last {
                    onComplete()
                } else {
                    withAnimation(.snappy) {
                        correct = nil
                        problem = .random(difficulty)
                    }
                }
            }
        } else if input.count >= expected.count {
            withAnimation(.linear(duration: 0.3)) { kicks += 1 }
            wrongFlash = true
            AccessibilityNotification.Announcement("Wrong, cleared").post()
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                input = ""
                wrongFlash = false
            }
        }
    }
}

/// 3×4 keypad of big dark keys.
struct Keypad: View {
    let onDigit: (Int) -> Void
    let onDelete: () -> Void
    let onClear: () -> Void

    @ScaledMetric(relativeTo: .title) private var digitSize: CGFloat = 30
    @ScaledMetric(relativeTo: .title) private var keyHeight: CGFloat = 62

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(1...3, id: \.self) { col in
                        let digit = row * 3 + col
                        key(Text("\(digit)")) { onDigit(digit) }
                            .accessibilityLabel("\(digit)")
                    }
                }
            }
            GridRow {
                key(Text("CLR").font(.system(size: min(digitSize, 40) * 0.6, weight: .semibold, design: .monospaced)), dim: true, action: onClear)
                    .accessibilityLabel("Clear")
                key(Text("0")) { onDigit(0) }
                    .accessibilityLabel("0")
                key(Text(Image(systemName: "delete.left")).font(.system(size: min(digitSize, 40) * 0.8, weight: .semibold)), dim: true, action: onDelete)
                    .accessibilityLabel("Delete")
            }
        }
    }

    private func key(_ label: Text, dim: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label
                .font(.system(size: min(digitSize, 40), weight: .semibold).monospacedDigit())
                .foregroundStyle(dim ? Palette.pencil : Palette.ink)
                .frame(maxWidth: .infinity, minHeight: min(keyHeight, 76))
        }
        .buttonStyle(KeyStyle())
        .accessibilityAddTraits(.isKeyboardKey)
    }
}

struct KeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Palette.keyPressed : Palette.key, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.07), lineWidth: 1))
            .contentShape(.rect(cornerRadius: 16))
    }
}

/// Horizontal kick for a wrong answer; at rest (integer values) the offset is zero.
struct Kick: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 10 * sin(animatableData * .pi * 4), y: 0))
    }
}

