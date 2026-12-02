import SwiftUI

/// 06:43. The view is square to a single layer of the contact: the instruction
/// large, the surroundings almost black, last night's touch rising behind. Every
/// solved layer gives one dry release and brings the old fingertip one layer closer.
struct FoilMissionView: View {
    let pending: PendingMission
    @Environment(AlarmStore.self) private var store
    @State private var stage = FoilStage()
    @State private var stepIndex: Int
    @State private var finished: FoilFinish?
    @State private var holdProgress: Double = 0
    @State private var released = 0
    @State private var size: CGSize = .zero
    @State private var live = FoilPrintState()

    private let steps: [MissionStep]

    init(pending: PendingMission) {
        self.pending = pending
        // A test alarm carries no config: it runs the chain chosen when it was set.
        let chain = pending.configID == nil && !pending.isCheck ? FoilTestChain.load() : pending.steps
        steps = chain.isEmpty ? [MissionStep(kind: .none, difficulty: .easy)] : chain
        _stepIndex = State(initialValue: min(pending.startAt, max(chain.count - 1, 0)))
    }

    private var config: AlarmConfig? { pending.configID.flatMap(store.config(id:)) }
    private var session: WakeSession? {
        guard !pending.preview, let id = pending.configID, let s = store.session(for: id) else { return nil }
        return s
    }
    private var step: MissionStep { steps[min(stepIndex, steps.count - 1)] }
    private var label: String { config?.displayLabel ?? "Test" }

    var body: some View {
        ZStack {
            FoilInk.night.ignoresSafeArea()
            FoilCanvas(stage: stage)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            if let finished {
                FoilFinishView(finish: finished) { store.pendingMission = nil }
                    .transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    header
                    layer
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(stepIndex)
                        .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .top).combined(with: .opacity)))
                    if pending.configID != nil, !pending.preview {
                        FoilEmergencyStrip(configID: pending.configID) { solved(escaped: true) }
                            .padding(.bottom, 4)
                    }
                }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .onAppear {
            let live = live, config = config, stage = stage, total = steps.count
            live.entry = CACurrentMediaTime()
            stage.content = { pose, time in Self.printFrame(pose: pose, time: time, total: total, live: live, print: config?.touchPrint, stage: stage) }
            stage.animate(for: (config?.touchPrint?.duration ?? 0.4) + 1.4)
            if DebugScene.is("finale") { solved(escaped: false) }
        }
        .onChange(of: holdProgress) { _, v in live.hold = v; stage.redraw() }
        .onChange(of: released) { _, v in live.released = v; stage.animate(for: 0.9) }
        .onChange(of: finished) { _, v in live.finished = v != nil; stage.animate(for: 1.2) }
    }

    // MARK: The recorded touch, replayed from underneath

    @MainActor
    private static func printFrame(pose: FoilPose, time: CFTimeInterval, total: Int, live: FoilPrintState,
                                   print: TouchPrint?, stage: FoilStage) -> FoilFrame {
        var f = FoilFrame(pose: pose)
        f.night = 1
        f.underside = 1
        let w = max(stage.layout.size.width, 1), h = max(stage.layout.size.height, 1)
        let t = time - live.entry
        let rise = min(max((t - 0.15) / 0.7, 0), 1)                    // it rises behind the instruction
        let replay = max(t - 0.85, 0)                                  // then the little slip happens again
        let s = print?.sample(at: replay) ?? print?.samples.last
        let anchor = print?.anchor.map { CGPoint(x: $0.x * w, y: $0.y * h) } ?? CGPoint(x: w * 0.5, y: h * 0.55)
        // Fixed under the instruction plane, at the same place on the glass as last night.
        let pos = s.map { CGPoint(x: $0.x * w, y: $0.y * h) } ?? anchor
        var d = FoilGPUDent()
        d.pos = SIMD2(Float(pos.x), Float(pos.y))
        d.radius = Float(min(max((s?.radius ?? 22) * 1.15, 16), 40))
        let solved = live.finished ? Double(total) : Double(live.released)
        let closer = 7 + 15 * (solved / Double(max(total, 1))) + 8 * live.hold
        d.depth = -Float(closer * (1 - pow(1 - rise, 3)))             // a ringing touch pushes outward
        d.pull = 1
        d.dayMask = 1
        f.dents = [d]
        if live.finished, let a = print?.anchor {
            // Finishing: for an instant the two dents touch with nothing between them.
            var tonight = FoilGPUDent()
            tonight.pos = SIMD2(Float(a.x * w), Float(a.y * h))
            tonight.radius = d.radius
            tonight.depth = 6
            tonight.dayMask = 1
            f.dents.append(tonight)
        }
        return f
    }

    // MARK: Inscriptions

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                if pending.isCheck {
                    Text("\(label) · Wake-up check")
                } else if let session {
                    TimelineView(.explicit([Date()] + [session.nextBackup(after: .now)].compactMap { $0 })) { ctx in
                        Text(FoilText.morning(label: label, session: session, now: ctx.date))
                    }
                } else {
                    Text(pending.preview ? "\(label) · practice" : "\(label) · proof impression")
                }
                Spacer(minLength: 8)
                // Turn away to inspect the week; the crease brings you back.
                Button {
                    store.pendingMission = nil
                } label: {
                    Text("Week").font(.foil(12, .semibold)).tracking(0.8).padding(.horizontal, 10).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Turn away to the week")
                .accessibilityHint(session == nil ? "" : "Backups continue. A crease brings you back.")
            }
            .font(.foil(13, .medium))
            .engraved(FoilInk.boneDim)
            if !pending.isCheck {
                Text("\(stepIndex + 1) of \(steps.count) · \(FoilSpec.name(step.kind))")
                    .font(.foil(15, .semibold))
                    .engraved(FoilInk.bone)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    @ViewBuilder
    private var layer: some View {
        if pending.isCheck {
            FoilCheckLayer(configID: pending.configID, onConfirm: { solved(escaped: false) })
        } else {
            FoilMissionLayer(step: step, config: config, holdProgress: $holdProgress, onSolved: stepSolved)
        }
    }

    private func stepSolved() {
        guard finished == nil else { return }
        FoilHaptics.release()
        released += 1
        holdProgress = 0
        if stepIndex + 1 < steps.count {
            withAnimation(.easeOut(duration: 0.35)) { stepIndex += 1 }
            if !pending.preview { AlarmScheduler.missionStepDone(configID: pending.configID, completed: stepIndex) }
            AccessibilityNotification.Announcement("Released. \(stepIndex + 1) of \(steps.count): \(FoilSpec.name(step.kind))").post()
        } else {
            solved(escaped: false)
        }
    }

    private func solved(escaped: Bool) {
        guard finished == nil else { return }
        let now = Date()
        let check: Date? = {
            guard !escaped, !pending.isCheck, !pending.preview, let config, config.wakeCheckMinutes > 0,
                  session?.phase == .mission else { return nil }
            return now.addingTimeInterval(TimeInterval(config.wakeCheckMinutes * 60))
        }()
        withAnimation(.easeInOut(duration: 0.5)) {
            finished = FoilFinish(label: label, escaped: escaped, wasCheck: pending.isCheck, check: check,
                                  next: config.flatMap { WakePlanner.nextOccurrence(of: $0, after: now.addingTimeInterval(60)) },
                                  ringAt: session?.occurrence, test: pending.configID == nil, preview: pending.preview)
        }
        stage.animate(for: 1.2)
        if !pending.preview {
            Task { await AlarmScheduler.completeMission(configID: pending.configID, clearPending: false, escaped: escaped) }
        }
    }
}

/// What the replayed print needs each frame (read from the render loop).
@MainActor
final class FoilPrintState {
    var entry: CFTimeInterval = 0
    var released = 0
    var hold: Double = 0
    var finished = false
}

struct FoilFinish: Equatable {
    let label: String
    let escaped: Bool
    let wasCheck: Bool
    let check: Date?
    let next: Date?
    let ringAt: Date?
    let test: Bool
    let preview: Bool
}

/// Finishing: the last layer slips free; today falls flat, the next day stays held.
struct FoilFinishView: View {
    let finish: FoilFinish
    let onDone: () -> Void
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer()
            Text(headline)
                .font(.foil(34, .light))
                .engraved()
            if let flat = flatLine {
                Text(flat).font(.foil(17)).engraved(FoilInk.boneDim)
            }
            if let check = finish.check {
                // A fine line.
                HStack(spacing: 10) {
                    Rectangle().fill(FoilInk.bone.opacity(0.5)).frame(width: 40, height: 0.6)
                    Text("Check at \(FoilText.time(check))").font(.foilMono(14)).engraved(FoilInk.bone)
                }
            }
            if finish.escaped {
                Text("A straight cut is pressed into its history.").font(.foil(14)).engraved(FoilInk.boneDim)
            }
            Spacer()
            Text("Touch to put the sheet down").font(.foil(11)).engraved(FoilInk.boneFaint)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 24)
        }
        .padding(.horizontal, 28)
        .opacity(shown ? 1 : 0)
        .contentShape(.rect)
        .onTapGesture(perform: onDone)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .task {
            withAnimation(.easeOut(duration: 0.6).delay(0.25)) { shown = true }
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, !DebugScene.is("finale") else { return }
            onDone()
        }
    }

    private var headline: String {
        if finish.preview { return "The chain works." }
        if finish.test { return "Proof impression taken." }
        if finish.escaped { return "Stopped after \(finish.ringAt.map { WakeRecord.duration(Date().timeIntervalSince($0)) } ?? "—")." }
        if finish.wasCheck { return "Both impressions kept." }
        return "Nothing between them."
    }

    private var flatLine: String? {
        guard !finish.test, !finish.preview else { return finish.test ? "Tests stay out of your history." : nil }
        let today = Date().formatted(.dateTime.weekday(.wide))
        guard let next = finish.next else { return "\(today) falls flat." }
        let nextDay = Calendar.current.isDateInToday(next) ? "Later today" : next.formatted(.dateTime.weekday(.wide))
        return "\(today) falls flat. \(nextDay) stays held · \(FoilText.time(next))."
    }
}

// MARK: Wake-up check

/// A broad returning dent: "I'm up · until 07:01". Touch it anywhere to confirm.
/// If the two minutes run out the join closes, mission one returns and the backups start over.
struct FoilCheckLayer: View {
    let configID: UUID?
    let onConfirm: () -> Void
    @Environment(AlarmStore.self) private var store
    @State private var pressed = false

    var body: some View {
        let session = configID.flatMap(store.session(for:))
        let deadline = session?.backupsStart ?? Date().addingTimeInterval(WakePlanner.checkWindow)
        TimelineView(.explicit([Date(), deadline])) { ctx in
            let open = ctx.date < deadline
            ZStack {
                Ellipse()
                    .fill(RadialGradient(colors: [FoilInk.violet.opacity(open ? 0.55 : 0.15), FoilInk.carbon.opacity(0.2), .clear],
                                         center: .center, startRadius: 10, endRadius: 190))
                    .overlay(Ellipse().strokeBorder(FoilInk.bone.opacity(0.12), lineWidth: 1))
                    .scaleEffect(pressed ? 0.97 : 1)
                VStack(spacing: 10) {
                    if open {
                        Text("I’m up").font(.foil(54, .light)).engraved()
                        Text("until \(FoilText.time(deadline))").font(.foilMono(18)).engraved(FoilInk.boneDim)
                        Text("Touch anywhere").font(.foil(12)).engraved(FoilInk.boneFaint).padding(.top, 8)
                    } else {
                        Text("The join closed").font(.foil(30, .light)).engraved()
                        Text("Mission one returns · the backups start over").font(.foil(14)).engraved(FoilInk.boneDim)
                        Button("Open mission one") { AlarmScheduler.beginMission(configID: configID) }
                            .font(.foil(15, .semibold)).foregroundStyle(FoilInk.amber).padding(.top, 10)
                    }
                }
            }
            .padding(24)
            .contentShape(.rect)
            .onTapGesture {
                guard open else { return }
                FoilHaptics.commit()
                onConfirm()
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(open ? .isButton : [])
            .onChange(of: open) { _, isOpen in
                if !isOpen { AlarmScheduler.beginMission(configID: configID) }
            }
        }
    }
}

// MARK: Emergency stop

/// A separate lower edge, exposed throughout the active morning: pin it for 30
/// uninterrupted seconds to silence the morning. An early lift resets it.
struct FoilEmergencyStrip: View {
    let configID: UUID?
    var compact = false
    var onStop: (() -> Void)? = nil

    static let duration: Double = 30
    @State private var start: Date?
    @State private var thumb: CGPoint = .zero
    @State private var seconds = 0
    @State private var stopped = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: start == nil)) { ctx in
            let elapsed = start.map { ctx.date.timeIntervalSince($0) } ?? 0
            let f = min(elapsed / Self.duration, 1)
            ZStack(alignment: .topLeading) {
                Canvas { g, size in
                    // A corrugated strip that flattens from the left as it is held.
                    let mid = size.height / 2
                    let flatX = size.width * f
                    var x: CGFloat = 0
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: mid))
                    while x <= size.width {
                        let amp: CGFloat = x < flatX ? 0 : 5
                        path.addLine(to: CGPoint(x: x, y: mid + sin(x / 4) * amp))
                        x += 1
                    }
                    g.stroke(path, with: .color(FoilInk.bone.opacity(0.35)), lineWidth: 1)
                    g.fill(Path(CGRect(x: 0, y: mid - 1, width: flatX, height: 2)), with: .color(FoilInk.cut.opacity(0.8)))
                }
                .frame(height: 22)
                .padding(.top, 18)
                Text(start == nil ? "Emergency stop · hold 30 seconds" : "\(max(Int((Self.duration - elapsed).rounded(.up)), 0)) s")
                    .font(start == nil ? .foil(12, .semibold) : .foilMono(22, .light))
                    .tracking(0.6)
                    .engraved(start == nil ? FoilInk.boneDim : FoilInk.bone)
                    .fixedSize()
                    .position(x: start == nil ? 140 : min(max(thumb.x, 40), 360), y: start == nil ? 6 : -34)
            }
            .frame(height: 46)
            .padding(.horizontal, 20)
            .contentShape(.rect)
            .onChange(of: Int(elapsed)) { _, s in
                guard start != nil, s > 0 else { return }
                FoilHaptics.flatten()
                if elapsed >= Self.duration, !stopped { stop() }
            }
        }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                thumb = v.location
                if start == nil { start = Date() }
            }
            .onEnded { _ in
                if !stopped { start = nil }
            })
        .onAppear {
            if DebugScene.is("foil-emergency"), !compact { start = Date().addingTimeInterval(-12); thumb = CGPoint(x: 200, y: 0) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Emergency stop")
        .accessibilityHint("Touch and hold for 30 seconds to silence this morning, cancel its backups and check.")
        .accessibilityAction(named: "Stop this morning") { stop() }
    }

    private func stop() {
        stopped = true
        start = nil
        if let onStop {
            onStop()
        } else {
            Task { await AlarmScheduler.completeMission(configID: configID, escaped: true) }
        }
    }
}
