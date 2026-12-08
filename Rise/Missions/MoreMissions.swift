import CoreMotion
import SwiftUI

// MARK: Memory

/// A pattern lights up, goes dark, and you tap it back. A wrong tap shows a new pattern.
struct MemoryMissionView: View {
    let step: MissionStep
    let onComplete: () -> Void

    @State private var lit: Set<Int> = []
    @State private var picked: Set<Int> = []
    @State private var showing = true
    @State private var round = 0
    @State private var kicks = 0
    @State private var generation = 0
    /// The round was just solved: its tiles glow green under the badge.
    @State private var badge: String?

    private var spec: (side: Int, tiles: Int, rounds: Int, show: Double) { step.memory }

    var body: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 8)
            VStack(spacing: 6) {
                Text(showing ? "Remember the lit tiles" : "Tap the tiles that were lit")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.center)
                if spec.rounds > 1 {
                    Text("Round \(min(round + 1, spec.rounds)) of \(spec.rounds)")
                        .font(.subheadline)
                        .foregroundStyle(Palette.pencil)
                }
            }
            .accessibilityElement(children: .combine)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)

            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<spec.side, id: \.self) { row in
                    GridRow {
                        ForEach(0..<spec.side, id: \.self) { col in
                            tile(row * spec.side + col, row: row, col: col)
                        }
                    }
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 360)
            .padding(.horizontal, 20)
            .modifier(Kick(animatableData: CGFloat(kicks)))
            .successBadge(badge)

            Text("\(picked.count) of \(spec.tiles)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(Palette.pencil)
                .opacity(showing ? 0 : 1)
            Spacer(minLength: 8)
        }
        .sensoryFeedback(.error, trigger: kicks)
        .sensoryFeedback(.impact(weight: .light), trigger: picked.count)
        .task(id: generation) { await reveal() }
    }

    private func tile(_ index: Int, row: Int, col: Int) -> some View {
        let on = showing ? lit.contains(index) : picked.contains(index)
        return Button { tap(index) } label: {
            RoundedRectangle(cornerRadius: 10)
                .fill(on ? (badge != nil ? Palette.ok : Palette.signal) : Palette.key)
                .animation(.easeOut(duration: 0.2), value: badge != nil)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08), lineWidth: 1))
                .aspectRatio(1, contentMode: .fit)
        }
        .buttonStyle(.plain)
        .disabled(showing)
        .accessibilityLabel("Row \(row + 1), column \(col + 1)")
        .accessibilityValue(on ? "lit" : "")
    }

    private func reveal() async {
        var all = Array(0..<(spec.side * spec.side))
        all.shuffle()
        lit = Set(all.prefix(spec.tiles))
        picked = []
        showing = true
        AccessibilityNotification.Announcement("Lit: " + lit.sorted().map { "row \($0 / spec.side + 1) column \($0 % spec.side + 1)" }.joined(separator: ", ")).post()
        try? await Task.sleep(for: .seconds(DebugScene.memoryShow ?? spec.show))
        guard !Task.isCancelled else { return }
        showing = false
    }

    private func tap(_ index: Int) {
        guard !showing, badge == nil, !picked.contains(index) else { return }
        guard lit.contains(index) else {
            withAnimation(.linear(duration: 0.3)) { kicks += 1 }
            generation += 1
            return
        }
        picked.insert(index)
        if picked == lit {
            round += 1
            let last = round >= spec.rounds
            badge = last ? (spec.rounds > 1 ? "Correct! All rounds done" : "Correct!") : "Correct! Round \(round + 1) next"
            Task {
                try? await Task.sleep(for: SuccessTiming.beat)
                badge = nil
                if last { onComplete() } else { generation += 1 }
            }
        }
    }
}

// MARK: Typing

/// Copy a sentence exactly (case and punctuation don't matter). Long enough that
/// your eyes have to focus.
struct TypingMissionView: View {
    let step: MissionStep
    let onComplete: () -> Void

    @State private var phrase = ""
    @State private var input = ""
    @State private var badge: String?
    @FocusState private var focused: Bool

    private static let words = [
        "morning", "coffee", "window", "sunlight", "river", "mountain", "orange", "ticket", "garden", "breakfast",
        "quiet", "bright", "silver", "careful", "gentle", "steady", "early", "fresh", "simple", "honest",
        "walks", "opens", "builds", "carries", "watches", "follows", "finds", "brings", "holds", "keeps",
        "across", "under", "before", "after", "beside", "through", "toward", "around", "beyond", "within",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Type this")
                .font(.headline)
                .foregroundStyle(Palette.pencil)
            Text(highlighted)
                .font(.title2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(phrase)
            TextField("", text: $input, prompt: Text("Start typing").foregroundStyle(Palette.pencil), axis: .vertical)
                .font(.title3)
                .foregroundStyle(Palette.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .focused($focused)
                .padding(14)
                .background(Palette.key, in: .rect(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.faint, lineWidth: 1))
                .accessibilityLabel("Your text")
            Spacer()
        }
        .padding(20)
        .successBadge(badge)
        .onAppear {
            phrase = (0..<step.typingWords).map { _ in Self.words.randomElement()! }.joined(separator: " ")
            focused = true
        }
        .onChange(of: input) { _, new in
            guard badge == nil, Self.normalize(new) == Self.normalize(phrase) else { return }
            badge = "Typed it exactly"
            Task {
                try? await Task.sleep(for: SuccessTiming.beat)
                onComplete()
            }
        }
    }

    /// The phrase with what you've typed correctly so far in orange.
    private var highlighted: AttributedString {
        let matched = min(Self.normalize(input).commonPrefix(with: phrase).count, phrase.count)
        var result = AttributedString(phrase)
        result.foregroundColor = Palette.ink
        if badge != nil {
            result.foregroundColor = Palette.ok
        } else if matched > 0 {
            let end = result.characters.index(result.startIndex, offsetBy: matched)
            result[result.startIndex..<end].foregroundColor = Palette.signal
        }
        return result
    }

    static func normalize(_ s: String) -> String {
        s.lowercased()
            .filter { $0.isLetter || $0.isNumber || $0 == " " }
            .split(separator: " ").joined(separator: " ")
    }
}

// MARK: Walk

/// Get out of bed and walk. Steps come from the motion coprocessor, which only
/// reports while this screen is up.
struct WalkMissionView: View {
    let step: MissionStep
    let onComplete: () -> Void

    @State private var pedometer = CMPedometer()
    @State private var steps = 0
    @State private var unavailable = false
    @State private var badge: String?
    @State private var halfwayShown = false
    @State private var finished = false

    var body: some View {
        if unavailable {
            VStack(spacing: 0) {
                Label("Step counting is off — math instead", systemImage: "exclamationmark.triangle")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Palette.warn)
                    .padding(.top, 12)
                MathMissionView(problemCount: step.mathCount, difficulty: step.difficulty, onComplete: onComplete)
            }
        } else {
            VStack(spacing: 20) {
                Spacer()
                Label("Get up and walk", systemImage: "figure.walk")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                Text("\(max(step.walkSteps - steps, 0))")
                    .font(.system(size: 112, weight: .heavy).monospacedDigit())
                    .foregroundStyle(finished ? Palette.ok : Palette.ink)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy(duration: 0.15), value: steps)
                Stamp("Steps to go")
                    .padding(.top, -12)
                ProgressView(value: Double(min(steps, step.walkSteps)), total: Double(step.walkSteps))
                    .tint(finished ? Palette.ok : Palette.signal)
                    .padding(.horizontal, 40)
                Text("Steps update every few seconds.")
                    .font(.footnote)
                    .foregroundStyle(Palette.pencil)
                Spacer()
            }
            .padding(24)
            .accessibilityElement(children: .combine)
            .successBadge(badge)
            .onAppear(perform: start)
            .onDisappear { pedometer.stopUpdates() }
        }
    }

    /// A one-off query triggers the Motion & Fitness prompt if it hasn't been shown.
    static func requestAccess() {
        guard CMPedometer.isStepCountingAvailable(), CMPedometer.authorizationStatus() == .notDetermined else { return }
        CMPedometer().queryPedometerData(from: Date().addingTimeInterval(-60), to: Date()) { _, _ in }
    }

    private func start() {
        guard CMPedometer.isStepCountingAvailable(),
              CMPedometer.authorizationStatus() != .denied,
              CMPedometer.authorizationStatus() != .restricted else {
            unavailable = true
            return
        }
        pedometer.startUpdates(from: Date()) { data, error in
            Task { @MainActor in
                if error != nil {
                    unavailable = true
                    return
                }
                guard let n = data?.numberOfSteps.intValue, !finished else { return }
                steps = n
                if n >= step.walkSteps {
                    pedometer.stopUpdates()
                    finished = true
                    badge = "\(step.walkSteps) steps. You're up!"
                    try? await Task.sleep(for: SuccessTiming.beat)
                    onComplete()
                } else if !halfwayShown, n * 2 >= step.walkSteps {
                    halfwayShown = true
                    badge = "Halfway there"
                    try? await Task.sleep(for: .seconds(1.5))
                    if !finished { badge = nil }
                }
            }
        }
    }
}

// MARK: Order

/// Numbers scattered over a grid: tap them from 1 up. A wrong tap reshuffles
/// (on Easy it only shakes).
struct OrderMissionView: View {
    let step: MissionStep
    let onComplete: () -> Void

    @State private var layout: [Int] = []
    @State private var next = 1
    @State private var kicks = 0
    @State private var badge: String?
    @ScaledMetric(relativeTo: .title) private var keyHeight: CGFloat = 64

    var body: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 8)
            Text("Tap 1 to \(step.order.count) in order")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Palette.ink)
            Text("Next: \(next)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(Palette.signal)
                .contentTransition(.numericText())
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<rows, id: \.self) { row in
                    GridRow {
                        ForEach(0..<step.order.columns, id: \.self) { col in
                            let i = row * step.order.columns + col
                            if i < layout.count { key(layout[i]) } else { Color.clear }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .modifier(Kick(animatableData: CGFloat(kicks)))
            .successBadge(badge)
            Spacer(minLength: 8)
        }
        .sensoryFeedback(.error, trigger: kicks)
        .sensoryFeedback(.impact(weight: .light), trigger: next)
        .onAppear { if layout.isEmpty { shuffle() } }
    }

    private var rows: Int { (step.order.count + step.order.columns - 1) / step.order.columns }

    private func key(_ n: Int) -> some View {
        let done = n < next
        return Button { tap(n) } label: {
            Text("\(n)")
                .font(.system(size: min(keyHeight * 0.45, 34), weight: .bold).monospacedDigit())
                .foregroundStyle(done ? Palette.ok.opacity(0.75) : Palette.ink)
                .animation(.easeOut(duration: 0.15), value: done)
                .frame(maxWidth: .infinity, minHeight: min(keyHeight, 84))
        }
        .buttonStyle(KeyStyle())
        .disabled(done)
        .accessibilityLabel("\(n)")
    }

    private func shuffle() {
        layout = Array(1...step.order.count).shuffled()
        next = 1
    }

    private func tap(_ n: Int) {
        guard badge == nil else { return }
        guard n == next else {
            withAnimation(.linear(duration: 0.3)) { kicks += 1 }
            if step.difficulty != .easy { shuffle() }
            return
        }
        next += 1
        if next > step.order.count {
            badge = "Correct! All in order"
            Task {
                try? await Task.sleep(for: SuccessTiming.beat)
                onComplete()
            }
        }
    }
}
