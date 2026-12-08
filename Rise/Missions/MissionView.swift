import SwiftUI

/// Full-screen mission, always in the black "darkroom" so a 6 a.m. screen never
/// flashbangs you. Missions of a chain run one after another; hiding the screen
/// keeps the backup alarms armed and remembers where you were.
struct MissionView: View {
    let pending: PendingMission
    @Environment(AlarmStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var outcome: MissionOutcome?
    @State private var stepIndex: Int
    @State private var emergency = false
    /// A mission of the chain was just solved: celebrate it before the next one.
    @State private var clearedStep: MissionKind?

    init(pending: PendingMission) {
        self.pending = pending
        _stepIndex = State(initialValue: min(pending.startAt, max(pending.steps.count - 1, 0)))
    }

    private var config: AlarmConfig? { pending.configID.flatMap(store.config(id:)) }
    private var session: WakeSession? {
        guard !pending.preview, let id = pending.configID, let s = store.session(for: id), s.isActive(at: .now) else { return nil }
        return s
    }
    /// The emergency stop is for a genuinely bad morning, not for the first groggy
    /// minutes: it only opens a while after the alarm first rang.
    static let emergencyDelay: TimeInterval = 15 * 60
    private var emergencyOpensAt: Date? {
        if DebugScene.is("emergency") { return nil }
        return session.map { $0.occurrence.addingTimeInterval(Self.emergencyDelay) }
    }
    private var step: MissionStep { pending.steps.indices.contains(stepIndex) ? pending.steps[stepIndex] : MissionStep(kind: .none) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let outcome {
                MissionFinale(outcome: outcome) { store.pendingMission = nil }
                    .transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    header
                    if emergency {
                        EmergencyStopView(onStop: { solved(escaped: true) }, onCancel: { emergency = false })
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.opacity)
                    } else if let clearedStep, pending.steps.indices.contains(stepIndex + 1) {
                        StepCleared(done: clearedStep, next: pending.steps[stepIndex + 1].kind,
                                    number: stepIndex + 1, total: pending.steps.count)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.scale(scale: 0.9).combined(with: .opacity))
                    } else {
                        ScrollSafe {
                            content
                        }
                        .id(stepIndex)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                        if !pending.preview {
                            TimelineView(.periodic(from: .now, by: 15)) { context in
                                if let opens = emergencyOpensAt, context.date < opens {
                                    Text("Emergency stop opens at \(opens.formatted(date: .omitted, time: .shortened))")
                                        .font(.footnote)
                                        .foregroundStyle(Palette.pencil.opacity(0.7))
                                        .frame(minHeight: 44)
                                        .padding(.bottom, 2)
                                } else {
                                    Button("Emergency stop") { emergency = true }
                                        .font(.footnote)
                                        .foregroundStyle(Palette.pencil)
                                        .frame(minHeight: 44)
                                        .padding(.bottom, 2)
                                        .accessibilityHint("Opens a \(Int(EmergencyStopView.holdSeconds))-second hold that stops every alarm for this morning.")
                                }
                            }
                        }
                    }
                }
                .animation(.easeOut(duration: 0.2), value: emergency)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: outcome != nil)
        .animation(.snappy(duration: 0.25), value: stepIndex)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .sensoryFeedback(.success, trigger: outcome != nil)
        .sensoryFeedback(.impact(weight: .heavy), trigger: stepIndex)
        .sensoryFeedback(.success, trigger: clearedStep != nil)
        .onAppear {
            if DebugScene.is("finale") { solved() }
            if DebugScene.is("emergency") { emergency = true }
        }
    }

    // MARK: Header

    private var title: String {
        if pending.isCheck { return "Wake-up check" }
        let name = config?.displayLabel ?? "Test alarm"
        let base = pending.preview ? "Practice · \(name)" : name
        return pending.steps.count > 1 ? "\(base) · \(stepIndex + 1) of \(pending.steps.count)" : base
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Stamp(title)
                Spacer(minLength: 8)
                Button { dismiss() } label: {
                    Label("Hide", systemImage: "chevron.down")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Palette.pencil)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide mission")
                .accessibilityHint(session == nil ? "Returns home." : "Returns home. Backups continue.")
            }
            if pending.steps.count > 1, !pending.isCheck {
                // The chain as lenses: cleared ones clear, the ones ahead still fluted.
                ChainLenses(steps: pending.steps, solved: stepIndex, current: stepIndex, height: 32)
            }
            if let session, let next = session.nextBackup(after: .now) {
                // Re-evaluated exactly when the next backup is due, not on a timer.
                TimelineView(.explicit([next])) { _ in
                    countdown(session: session)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    @ViewBuilder
    private func countdown(session: WakeSession) -> some View {
        let now = Date()
        if let next = session.nextBackup(after: now) {
            let window = pending.isCheck ? WakePlanner.checkWindow : WakePlanner.missionGrace
            let start = min(next.addingTimeInterval(-window), now)
            VStack(alignment: .leading, spacing: 8) {
                GraceBar(start: start, end: next, light: (config?.dawn ?? .at(minutes: 420)).dimmed(0.8),
                         rib: config?.reedRib ?? 9)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        nextRing(next: next, now: now)
                        Spacer(minLength: 8)
                        left(session.remainingBackups(at: now))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        nextRing(next: next, now: now)
                        left(session.remainingBackups(at: now))
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func nextRing(next: Date, now: Date) -> some View {
        Text("\(pending.isCheck ? "Backups in" : "Next ring in") \(Text(timerInterval: now...next, countsDown: true).foregroundStyle(Palette.signal))")
            .font(.headline.monospacedDigit())
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
    }

    private func left(_ remaining: Int?) -> some View {
        Text(pending.isCheck ? "Then the full mission"
             : remaining.map { "\($0) backup\($0 == 1 ? "" : "s") left" } ?? "Backups until you're done")
            .font(.subheadline)
            .foregroundStyle(Palette.pencil)
    }

    // MARK: Mission

    @ViewBuilder
    private var content: some View {
        if pending.isCheck {
            WakeCheckView(label: config?.displayLabel ?? "Alarm", time: store.session(for: pending.configID ?? UUID())?.occurrence ?? .now,
                          onComplete: solved)
        } else {
            switch step.kind {
            case .none:
                HoldMissionView(duration: step.holdSeconds, onComplete: stepSolved)
            case .math:
                MathMissionView(problemCount: step.mathCount, difficulty: step.difficulty, onComplete: stepSolved)
            case .shake:
                ShakeMissionView(target: step.shakeTarget, onComplete: stepSolved)
            case .memory:
                MemoryMissionView(step: step, onComplete: stepSolved)
            case .typing:
                TypingMissionView(step: step, onComplete: stepSolved)
            case .walk:
                WalkMissionView(step: step, onComplete: stepSolved)
            case .order:
                OrderMissionView(step: step, onComplete: stepSolved)
            case .photo:
                if let photo = config?.photoID, DarkroomCamera.isAvailable {
                    PhotoMissionView(step: step, photoID: photo, onComplete: stepSolved)
                } else {
                    VStack(spacing: 0) {
                        Label("No reference photo or camera — math instead", systemImage: "exclamationmark.triangle")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Palette.warn)
                            .padding(.top, 12)
                        MathMissionView(problemCount: step.mathCount, difficulty: step.difficulty, onComplete: stepSolved)
                    }
                }
            case .scan:
                if let payload = config?.scanPayload, CodeScannerView.isAvailable {
                    ScanMissionView(expectedPayload: payload, onComplete: stepSolved)
                } else {
                    VStack(spacing: 0) {
                        Label("No scannable code here — math instead", systemImage: "exclamationmark.triangle")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Palette.warn)
                            .padding(.top, 12)
                        MathMissionView(onComplete: stepSolved)
                    }
                }
            }
        }
    }

    private func stepSolved() {
        guard outcome == nil, clearedStep == nil else { return }
        if stepIndex + 1 < pending.steps.count {
            let done = step.kind, next = pending.steps[stepIndex + 1].kind
            // Save progress right away; the card below is only the celebration.
            if !pending.preview { AlarmScheduler.missionStepDone(configID: pending.configID, completed: stepIndex + 1) }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { clearedStep = done }
            AccessibilityNotification.Announcement("\(done.title) done. Next: \(next.title)").post()
            Task {
                try? await Task.sleep(for: .milliseconds(1600))
                stepIndex += 1
                withAnimation(.easeOut(duration: 0.25)) { clearedStep = nil }
            }
        } else {
            solved()
        }
    }

    private func solved() { solved(escaped: false) }

    private func solved(escaped: Bool) {
        guard outcome == nil else { return }
        let now = Date()
        let check: Date? = {
            guard !escaped, !pending.isCheck, !pending.preview, let config, config.wakeCheckMinutes > 0,
                  session?.phase == .mission else { return nil }
            return now.addingTimeInterval(TimeInterval(config.wakeCheckMinutes * 60))
        }()
        outcome = MissionOutcome(
            config: config,
            cancelled: session.map { $0.remainingBackups(at: now) ?? -1 } ?? 0,
            next: config.flatMap { WakePlanner.nextOccurrence(of: $0, after: now) },
            check: check,
            wasCheck: pending.isCheck,
            escaped: escaped,
            preview: pending.preview
        )
        if !pending.preview {
            // Silence and cancel now; the finale clears the screen when it's done.
            Task { await AlarmScheduler.completeMission(configID: pending.configID, clearPending: false, escaped: escaped) }
        }
    }
}

struct MissionOutcome: Equatable {
    let config: AlarmConfig?
    /// Backups cancelled; -1 for an open-ended chain.
    let cancelled: Int
    let next: Date?
    /// When the wake-up check will ring, if one was armed.
    var check: Date? = nil
    var wasCheck: Bool = false
    var escaped: Bool = false
    let preview: Bool
}

/// Keeps a mission body centred at normal sizes and lets it scroll, inside the
/// safe area, when the text is large enough to overflow.
struct ScrollSafe<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            GeometryReader { geo in
                ScrollView {
                    content.frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        } else {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The two minutes before the next backup, as a slim bar of fluted glass whose
/// light drains from right to left. Only runs while a mission screen is up.
struct GraceBar: View {
    let start: Date
    let end: Date
    var light: DawnLight
    var rib: CGFloat = 9

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let total = max(end.timeIntervalSince(start), 1)
            let left = min(max(end.timeIntervalSince(context.date) / total, 0), 1)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.06))
                    ReedBand(light: light, rib: rib, shift: 0)
                        .frame(width: max(geo.size.width * left, 12))
                        .clipShape(.capsule)
                        .animation(.linear(duration: 1), value: left)
                }
            }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}

/// A round lens of fluted glass held under the thumb: it melts clear from the
/// centre until it's done. Used for "I'm up", the wake-up check and the
/// emergency stop, each with its own light.
struct LensHold: View {
    var duration: Double
    var title: String
    var systemImage = "sun.max.fill"
    var light: DawnLight
    var tint: Color = Palette.okDeep
    var accent: Color = Palette.signal
    /// Show the seconds left while holding ("24 s").
    var countsDown = false
    /// A heavy detent every this many seconds while holding.
    var detentEvery: Double? = nil
    let onComplete: () -> Void

    @State private var progress: Double = 0
    @State private var pressing = false
    @State private var done = false
    @State private var pressStart = Date()
    @State private var detents = 0
    @ScaledMetric(relativeTo: .headline) private var size: CGFloat = 210
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let side = min(size, typeSize.isAccessibilitySize ? 190 : 260)
        ZStack {
            ReedLens(light: light, tint: tint, clear: reduceMotion ? 0 : progress, rib: 15,
                     amplitude: done ? 0 : 1)
            Circle().strokeBorder(accent.opacity(0.55), lineWidth: 1.5)
            if reduceMotion {
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(3)
            }
            VStack(spacing: 8) {
                Image(systemName: done ? "checkmark" : systemImage)
                    .font(.system(size: 34, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                TimelineView(.periodic(from: pressStart, by: 1.0 / 4)) { context in
                    Text(label(at: context.date))
                        .font(.headline.monospacedDigit())
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .foregroundStyle(Palette.bone)
            .shadow(color: .black.opacity(0.55), radius: 6)
            .padding(.horizontal, 24)
        }
        .frame(width: side, height: side)
        .contentShape(.circle)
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
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { progress = 0 }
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

    private func label(at date: Date) -> String {
        if done { return "Done" }
        guard pressing else { return title }
        if countsDown {
            let left = max(Int((duration - date.timeIntervalSince(pressStart)).rounded(.up)), 1)
            return "\(left) s"
        }
        return "Keep holding"
    }
}

/// The way out for a genuinely bad morning (sick, phone acting up): a long,
/// deliberate hold on a crimson lens, logged in the history.
struct EmergencyStopView: View {
    static let holdSeconds: Double = 60
    let onStop: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ScrollSafe {
            VStack(spacing: 0) {
                Spacer(minLength: 12)
                Text("Emergency stop")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Palette.bone)
                Text("Silences every backup for this morning and skips the wake-up check. Logged in your history.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.pencil)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 320)
                    .padding(.top, 8)
                Spacer(minLength: 24)
                LensHold(duration: Self.holdSeconds, title: "Hold \(Int(Self.holdSeconds)) s", systemImage: "hand.raised.fill",
                         light: .override, tint: Color(white: 0.04), accent: Palette.error,
                         countsDown: true, detentEvery: 5, onComplete: onStop)
                Text("A heavy tick every 5 seconds.")
                    .font(.footnote)
                    .foregroundStyle(Palette.pencil)
                    .padding(.top, 14)
                Spacer(minLength: 24)
                Button(action: onCancel) {
                    Text("Back to the mission")
                        .font(.headline)
                        .foregroundStyle(Palette.bone)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Color.white.opacity(0.1), in: .capsule)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.bottom, 8)
            }
            .padding(.horizontal, 20)
        }
    }
}

/// "Still up?": hold the lens until it clears to dawn sage.
struct WakeCheckView: View {
    var label: String = "Alarm"
    var time: Date = .now
    let onComplete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)
            Text("Still up?")
                .font(.largeTitle.weight(.semibold))
                .foregroundStyle(Palette.bone)
            Text("Hold **I'm up** before the bar runs out, or \(label)'s backups and missions start over.")
                .font(.subheadline)
                .foregroundStyle(Palette.pencil)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
                .padding(.top, 8)
            Spacer(minLength: 24)
            LensHold(duration: 1.5, title: "Hold I'm up", light: DawnLight.at(minutes: 420).dimmed(0.7),
                     tint: Palette.okDeep, onComplete: onComplete)
            Text("Hold for 1.5 seconds.")
                .font(.footnote)
                .foregroundStyle(Palette.pencil)
                .padding(.top, 14)
            Spacer(minLength: 12)
        }
        .padding(.horizontal, 20)
    }
}

/// The payoff: the glass that held this morning's backups melts flat and clear.
private struct MissionFinale: View {
    let outcome: MissionOutcome
    let onDone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var amplitude: Double = 1
    @State private var cleared = false
    @State private var impact = 0
    @ScaledMetric(relativeTo: .largeTitle) private var timeSize: CGFloat = 64

    private var light: DawnLight {
        if outcome.escaped { return DawnLight.override.dimmed(0.9) }
        if outcome.check != nil { return (outcome.config?.dawn ?? .at(minutes: 420)).dimmed(0.45) }
        return .clarity
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                pane
                VStack(alignment: .leading, spacing: 8) {
                    Text(headline)
                        .font(.largeTitle.weight(.semibold))
                        .foregroundStyle(Palette.bone)
                    Text(resultText)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(outcome.preview ? Palette.pencil : outcome.check != nil ? Palette.emberGlow : outcome.escaped ? Palette.pencil : Palette.ok)
                        .fixedSize(horizontal: false, vertical: true)
                    if outcome.check != nil, let next = outcome.next {
                        Text(nextLine(next))
                            .font(.subheadline)
                            .foregroundStyle(Palette.pencil)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, 20)
            .padding(.top, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            Button(action: onDone) {
                Text("Done")
                    .font(.headline)
                    .foregroundStyle(Color(white: 0.04))
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Palette.bone, in: .capsule)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .background(Color.black)
        }
        .contentShape(.rect)
        .onTapGesture(perform: onDone)
        .sensoryFeedback(.impact(flexibility: .rigid), trigger: impact)
        .sensoryFeedback(.success, trigger: cleared)
        .task { await play() }
        .onAppear {
            AccessibilityNotification.Announcement("\(headline). \(resultText). \(nextText)").post()
        }
    }

    /// The glass pane, with what comes next set into its cleared corner.
    private var pane: some View {
        ReedBand(light: light, rib: outcome.config?.reedRib ?? 11, amplitude: amplitude, shift: 0)
            .frame(height: 240)
            .clipShape(.rect(cornerRadius: 28))
            .overlay(alignment: .trailing) {
                if outcome.check != nil {
                    // The echo of the pending check, etched at the edge.
                    LinearGradient(colors: [Palette.ok.opacity(0.2), Palette.emberGlow, Palette.signal.opacity(0.3)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(width: 3)
                        .padding(.vertical, 28)
                        .padding(.trailing, 26)
                }
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(paneStamp)
                        .font(.eyebrow)
                        .tracking(1.4)
                        .foregroundStyle(Palette.bone.opacity(0.8))
                    if let time = paneTime {
                        Text(time)
                            .font(.clock(min(timeSize, 80)))
                            .tracking(-1.5)
                            .foregroundStyle(Palette.bone)
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.black.opacity(0.45), in: .rect(cornerRadius: 18))
                .padding(14)
                .opacity(cleared || reduceMotion ? 1 : 0.0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(nextText)
    }

    private var paneStamp: String {
        if let _ = outcome.check { return "CHECK ARMED" }
        guard let next = outcome.next else { return "NO MORE ALARMS" }
        return "NEXT ALARM · \(dayStamp(next).uppercased())"
    }

    private var paneTime: String? {
        if let check = outcome.check { return check.formatted(date: .omitted, time: .shortened) }
        return outcome.next?.formatted(date: .omitted, time: .shortened)
    }

    private var headline: String {
        if outcome.preview { return "Mission works." }
        if outcome.escaped { return "Stopped." }
        if outcome.wasCheck { return "You're up." }
        return outcome.check == nil ? "You're up." : "Missions clear."
    }

    private var resultText: String {
        if outcome.preview { return "Practice run. Nothing was cancelled." }
        if outcome.escaped { return "Emergency stop · logged in your history" }
        if let check = outcome.check {
            return "Wake-up check at \(check.formatted(date: .omitted, time: .shortened)). When it rings, hold I'm up within 2 minutes."
        }
        if outcome.wasCheck { return "Check passed · all clear" }
        switch outcome.cancelled {
        case -1: return "All clear · backups silenced"
        case 0: return "All clear"
        case 1: return "All clear · 1 backup cancelled"
        default: return "All clear · \(outcome.cancelled) backups cancelled"
        }
    }

    private func nextLine(_ next: Date) -> String {
        "Then \(dayStamp(next).lowercased()) at \(next.formatted(date: .omitted, time: .shortened))."
    }

    private var nextText: String {
        if let check = outcome.check { return "Wake-up check at \(check.formatted(date: .omitted, time: .shortened))" }
        guard let next = outcome.next else { return "This alarm is now off." }
        let time = next.formatted(date: .omitted, time: .shortened)
        let day = dayStamp(next)
        return "Next alarm: \(["Today", "Tomorrow"].contains(day) ? day.lowercased() : day) at \(time)"
    }

    private func play() async {
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.35)) { amplitude = 0 }
            cleared = true
        } else {
            try? await Task.sleep(for: .milliseconds(250))
            impact += 1
            withAnimation(.spring(response: 0.85, dampingFraction: 0.88)) { amplitude = 0 }
            try? await Task.sleep(for: .milliseconds(140))
            cleared = true
        }
        try? await Task.sleep(for: .seconds(5))
        guard !Task.isCancelled, !DebugScene.is("finale") else { return }
        onDone()
    }
}

/// The "I'm up" mission: a deliberate hold on the dawn lens, so a sleepy tap can't end it.
struct HoldMissionView: View {
    var duration = 2.5
    var title = "Hold to end backups"
    let onComplete: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 12)
            LensHold(duration: duration, title: title, light: DawnLight.at(minutes: 420).dimmed(0.7),
                     tint: Palette.okDeep, onComplete: onComplete)
            Text("Keep your thumb down for \(duration.formatted()) seconds.")
                .font(.subheadline)
                .foregroundStyle(Palette.pencil)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
        }
        .padding(24)
    }
}


/// Between missions of a chain: a check that draws itself, what you just
/// cleared, and what's next.
private struct StepCleared: View {
    let done: MissionKind
    let next: MissionKind
    let number: Int
    let total: Int

    @State private var drawn: CGFloat = 0
    @State private var pop = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(Palette.ok.opacity(0.16))
                Circle()
                    .trim(from: 0, to: drawn)
                    .stroke(Palette.ok, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                CheckShape()
                    .trim(from: 0, to: drawn)
                    .stroke(Palette.ok, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                    .padding(44)
                SolvedBurst(round: true)
            }
            .frame(width: 150, height: 150)
            .scaleEffect(pop ? 1 : 0.6)

            VStack(spacing: 6) {
                Text("\(done.title) done")
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(Palette.bone)
                Text("\(number) of \(total) cleared")
                    .font(.headline)
                    .foregroundStyle(Palette.ok)
            }
            Label("Next: \(next.title)", systemImage: next.systemImage)
                .font(.headline)
                .foregroundStyle(Palette.bone)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(Color.white.opacity(0.1), in: .capsule)
                .padding(.top, 6)
        }
        .padding(24)
        .accessibilityElement(children: .combine)
        .onAppear {
            if reduceMotion { drawn = 1; pop = true; return }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { pop = true }
            withAnimation(.easeOut(duration: 0.5).delay(0.1)) { drawn = 1 }
        }
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.05))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY - rect.height * 0.1))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.12))
        return p
    }
}
