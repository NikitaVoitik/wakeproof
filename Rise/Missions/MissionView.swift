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

    init(pending: PendingMission) {
        self.pending = pending
        _stepIndex = State(initialValue: min(pending.startAt, max(pending.steps.count - 1, 0)))
    }

    private var config: AlarmConfig? { pending.configID.flatMap(store.config(id:)) }
    private var session: WakeSession? {
        guard !pending.preview, let id = pending.configID, let s = store.session(for: id), s.isActive(at: .now) else { return nil }
        return s
    }
    private var step: MissionStep { pending.steps.indices.contains(stepIndex) ? pending.steps[stepIndex] : MissionStep(kind: .none) }

    var body: some View {
        ZStack {
            StoneFill().ignoresSafeArea()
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
                    } else {
                        ScrollSafe {
                            content
                        }
                        .id(stepIndex)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                        if !pending.preview {
                            Button { emergency = true } label: {
                                Text("EMERGENCY STOP")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .tracking(1.6)
                                    .foregroundStyle(SlabPainter.engraving)
                                    .frame(minWidth: 160, minHeight: 44)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .padding(.bottom, 2)
                            .accessibilityLabel("Emergency stop")
                            .accessibilityHint("Opens a 30-second hold that stops every alarm for this morning.")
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

    private var sky: Color { (config?.sky(brightness: 0.85)) ?? Sky.color(420, brightness: 0.85) }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text(title.uppercased())
                    .font(.system(size: 12, weight: .heavy, design: .monospaced))
                    .tracking(2)
                    .foregroundStyle(SlabPainter.engravingLit)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button { dismiss() } label: {
                    Label("Hide", systemImage: "chevron.down")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .tracking(1)
                        .foregroundStyle(SlabPainter.engravingLit)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide mission")
                .accessibilityHint(session == nil ? "Returns home." : "Returns home. Backups continue.")
            }
            if let session, let next = session.nextBackup(after: .now) {
                // Re-evaluated exactly when the next backup is due, not on a timer.
                TimelineView(.explicit([next])) { _ in
                    countdown(session: session)
                }
            } else {
                // No backups to race: the slit stays open on the alarm's sky.
                RoundedRectangle(cornerRadius: 3).fill(sky).frame(height: 10)
                    .accessibilityHidden(true)
            }
            if pending.steps.count > 1, !pending.isCheck {
                CrossbarChain(steps: pending.steps, current: stepIndex, sky: sky)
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
                SkySlit(start: start, end: next, sky: sky)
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
            .foregroundStyle(SlabPainter.wire)
            .lineLimit(1)
    }

    private func left(_ remaining: Int?) -> some View {
        Text(pending.isCheck ? "Then the full mission"
             : remaining.map { "\($0) backup\($0 == 1 ? "" : "s") left" } ?? "Backups until you're done")
            .font(.subheadline)
            .foregroundStyle(SlabPainter.engravingLit)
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
                HoldMissionView(duration: step.holdSeconds, sky: sky, onComplete: stepSolved)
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
        guard outcome == nil else { return }
        if stepIndex + 1 < pending.steps.count {
            stepIndex += 1
            if !pending.preview { AlarmScheduler.missionStepDone(configID: pending.configID, completed: stepIndex) }
            AccessibilityNotification.Announcement("Done. Mission \(stepIndex + 1) of \(pending.steps.count): \(step.kind.title)").post()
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
            preview: pending.preview,
            upAfter: session.map { now.timeIntervalSince($0.occurrence) },
            rung: session?.totalRung(at: now) ?? 0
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
    /// How long after the alarm you finished, and how many backups it took.
    var upAfter: TimeInterval? = nil
    var rung: Int = 0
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


/// The way out for a genuinely bad morning (sick, phone acting up): hold for 30
/// seconds while two plates grind shut over the morning. Logged on the underside.
struct EmergencyStopView: View {
    let onStop: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ScrollSafe {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 12)
                Text("EMERGENCY STOP")
                    .font(.system(size: 13, weight: .heavy, design: .monospaced))
                    .tracking(2.4)
                    .foregroundStyle(Color(red: 0.92, green: 0.42, blue: 0.38))
                Text("Seal this morning shut. Every backup goes quiet, the wake-up check is skipped, and the stop is carved into the underside.")
                    .font(.subheadline)
                    .foregroundStyle(SlabPainter.engravingLit)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                Spacer(minLength: 24)
                PlatesHold(onComplete: onStop)
                    .frame(height: 260)
                Text("A HEAVY DETENT EVERY 5 S")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .tracking(1.4)
                    .foregroundStyle(SlabPainter.engraving)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
                Spacer(minLength: 24)
                EngravedButton(title: "Back to the mission", action: onCancel)
                    .padding(.bottom, 8)
            }
            .padding(.horizontal, 20)
        }
    }
}

/// "Still up?": hold the wire until the light runs through it.
struct WakeCheckView: View {
    var label: String = "Alarm"
    var time: Date = .now
    let onComplete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 12)
            Text("Still up?")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(SlabPainter.wire)
            Text("Hold the wire before the slit closes, or \(label)'s backups and missions start over.")
                .font(.subheadline)
                .foregroundStyle(SlabPainter.engravingLit)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            Spacer(minLength: 24)
            WireHold(duration: 1.5, title: "Hold I'm up", onComplete: onComplete)
                .padding(.horizontal, -20)
            Spacer(minLength: 12)
        }
        .padding(.horizontal, 20)
    }
}

/// The payoff: the slab you were inside splits and its halves part, top and
/// bottom, onto the sky as it is right now.
private struct MissionFinale: View {
    let outcome: MissionOutcome
    let onDone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var parted = false
    @State private var impact = 0
    @State private var height: CGFloat = 900

    private var nowMinute: Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: .now)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    private var skyColors: [Color] {
        if outcome.escaped { return [Color(red: 0.24, green: 0.06, blue: 0.07), Color(red: 0.06, green: 0.02, blue: 0.03)] }
        let b = outcome.check != nil ? 0.38 : 0.55
        return [Sky.color(nowMinute, brightness: b), Sky.color(nowMinute + 45, brightness: b * 0.6)]
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: skyColors, startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Spacer(minLength: max(height * 0.22, 40))
                    if let config = outcome.config {
                        Text("\(config.timeText) · \(config.displayLabel)".uppercased())
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .tracking(1.6)
                            .foregroundStyle(SlabPainter.wire.opacity(0.7))
                    }
                    Text(headline)
                        .font(.system(size: 52, weight: .semibold))
                        .foregroundStyle(SlabPainter.wire)
                        .minimumScaleFactor(0.6)
                    Text(resultText)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(SlabPainter.wire.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                    if let check = outcome.check {
                        sentinel(check)
                    }
                    Text(nextStamp)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .tracking(1.4)
                        .foregroundStyle(SlabPainter.wire.opacity(0.6))
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            .scrollBounceBehavior(.basedOnSize)
            .opacity(parted ? 1 : 0)
            .safeAreaInset(edge: .bottom) {
                Button(action: onDone) {
                    Text("Done")
                        .font(.headline)
                        .foregroundStyle(Color(white: 0.06))
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(SlabPainter.wire, in: .capsule)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .opacity(parted ? 1 : 0)
            }

            // The two halves of the slab, parting.
            VStack(spacing: 0) {
                StoneFill()
                    .overlay(alignment: .bottom) { seam }
                    .offset(y: parted ? -height / 2 - 40 : 0)
                StoneFill()
                    .offset(y: parted ? height / 2 + 40 : 0)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = max($0, 1) }
        .contentShape(.rect)
        .onTapGesture(perform: onDone)
        .sensoryFeedback(.impact(flexibility: .rigid), trigger: impact)
        .task { await play() }
        .onAppear {
            AccessibilityNotification.Announcement("\(headline). \(resultText). \(nextText)").post()
        }
    }

    /// Where the halves meet: a hairline of the sky behind, before they part.
    private var seam: some View {
        Rectangle()
            .fill(skyColors[0])
            .frame(height: 2)
            .shadow(color: skyColors[0], radius: 8)
            .opacity(parted ? 0 : 1)
    }

    /// The pending wake-up check, strung across the sky as a wire.
    private func sentinel(_ check: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                Circle().fill(SlabPainter.ember).frame(width: 10, height: 10)
                    .shadow(color: SlabPainter.ember, radius: 6)
                Rectangle().fill(SlabPainter.ember.opacity(0.8)).frame(height: 1.5)
            }
            Text("CHECK AT \(check.formatted(date: .omitted, time: .shortened)) · HOLD THE WIRE WITHIN 2 MIN")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(SlabPainter.ember)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
    }

    private var headline: String {
        if outcome.preview { return "Mission works." }
        if outcome.escaped { return "Stopped." }
        if outcome.wasCheck { return "You're up." }
        return outcome.check == nil ? "You're up." : "Missions clear."
    }

    private var resultText: String {
        if outcome.preview { return "Practice run. Nothing was cancelled." }
        if outcome.escaped { return "Emergency stop · carved into the underside" }
        if outcome.wasCheck { return "Check passed · all clear" }
        var parts: [String] = []
        if let up = outcome.upAfter, up > 0 { parts.append(WakeRecord.duration(up)) }
        parts.append(outcome.rung == 0 ? "no backups" : "\(outcome.rung) backup\(outcome.rung == 1 ? "" : "s")")
        if outcome.check == nil {
            switch outcome.cancelled {
            case -1: parts.append("the rest silenced")
            case 0: break
            default: parts.append("\(outcome.cancelled) cancelled")
            }
        }
        return parts.joined(separator: " · ")
    }

    private var nextStamp: String {
        guard let next = outcome.next else { return "THIS CUT IS NOW SEALED" }
        return "NEXT · \(dayStamp(next).uppercased()) \(next.formatted(date: .omitted, time: .shortened))"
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
            withAnimation(.easeInOut(duration: 0.3)) { parted = true }
        } else {
            try? await Task.sleep(for: .milliseconds(350))
            impact += 1
            withAnimation(.spring(response: 1.1, dampingFraction: 0.9)) { parted = true }
        }
        try? await Task.sleep(for: .seconds(6))
        guard !Task.isCancelled, !DebugScene.is("finale") else { return }
        onDone()
    }
}

/// The "I'm up" mission: a deliberate hold that bores through to the sky, so a
/// sleepy tap can't end it.
struct HoldMissionView: View {
    var duration = 2.5
    var title = "Hold to end backups"
    var sky: Color = Sky.color(420, brightness: 0.85)
    let onComplete: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 12)
            BoreHold(duration: duration, title: title, sky: sky, onComplete: onComplete)
            Text("Keep your thumb down for \(duration.formatted()) seconds.")
                .font(.subheadline)
                .foregroundStyle(SlabPainter.engravingLit)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
        }
        .padding(24)
    }
}
