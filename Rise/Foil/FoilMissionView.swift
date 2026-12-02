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
    @State private var confirmTouch: CGPoint?
    @State private var confirmPrint: TouchPrint?

    private let steps: [MissionStep]

    init(pending: PendingMission) {
        self.pending = pending
        // A test alarm carries no config: it runs the chain chosen when it was set.
        let chain = pending.steps
        steps = chain.isEmpty ? [MissionStep(kind: .none, difficulty: .easy)] : chain
        _stepIndex = State(initialValue: min(pending.startAt, max(chain.count - 1, 0)))
    }

    /// The occurrence's alarm; a test uses the snapshot taken when it was set.
    private var config: AlarmConfig? {
        if let id = pending.configID { return store.config(id: id) }
        return pending.isCheck || pending.preview ? nil : FoilTestChain.snapshot(id: pending.testID)
    }
    private var session: WakeSession? {
        guard !pending.preview, let id = pending.configID else { return nil }
        return store.state.morning(for: id, at: Date()) ?? store.session(for: id)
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
                        // Every waking contact is pressed into the material (the crease toward last night's skid).
                        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { v in press(v.location) })
                        .simultaneousGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { v in
                            if v.translation == .zero { press(v.location) }
                        })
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
            live.solved = stepIndex
            Self.meetingPose(stage, print: config?.touchPrint)
            stage.content = { pose, time in Self.printFrame(pose: pose, time: time, total: total, live: live, print: config?.touchPrint, stage: stage) }
            stage.animate(for: (config?.touchPrint?.duration ?? 0.4) + 1.4)
            if DebugScene.is("finale") {
                // The capture's last waking touch, a little below and right of the recorded one.
                if let beat = DebugScene.double("RiseBeat") { live.heldBeat = beat }
                solved(escaped: false)
            }
        }
        .onChange(of: holdProgress) { _, v in live.hold = v; stage.redraw() }
        .onChange(of: released) { _, _ in live.solved = stepIndex + (finished == nil ? 0 : 1); stage.animate(for: 0.9) }
        .onChange(of: stepIndex) { _, v in live.solved = v; stage.animate(for: 0.9) }
        .onChange(of: size) { _, _ in Self.meetingPose(stage, print: config?.touchPrint) }
        .onChange(of: finished) { _, v in live.finished = v != nil; stage.animate(for: 2.6) }
    }

    // MARK: The two surfaces, meeting

    /// Last night's print sits on the evening face behind; this morning's waking face lies in front
    /// with an opening over it. Between them is the gap the layers fill: every solved layer (counted
    /// from the morning's own progress, so a resumed morning starts where it stopped) closes one
    /// share of it, the evening print rising and the waking lip pressing back. At the last release
    /// the lips touch for one beat; then the completed occurrence's deformation is removed entirely
    /// and the actual next enabled impression, whichever alarm it belongs to, stays held.
    @MainActor
    private static func printFrame(pose: FoilPose, time: CFTimeInterval, total: Int, live: FoilPrintState,
                                   print: TouchPrint?, stage: FoilStage) -> FoilFrame {
        var f = FoilFrame(pose: pose)
        f.night = 1
        f.underside = 0.6
        let w = max(stage.layout.size.width, 1), h = max(stage.layout.size.height, 1)
        let t = time - live.entry
        let rise = min(max((t - 0.15) / 0.7, 0), 1)                    // it rises behind the instruction
        let replay = max(t - 0.85, 0)                                  // then the little slip happens again
        let s = print?.sample(at: replay) ?? print?.samples.last
        let anchor = print?.anchor.map { CGPoint(x: $0.x * w, y: $0.y * h) } ?? CGPoint(x: w * 0.5, y: h * 0.55)
        // Fixed under the instruction plane, at the same place on the glass as last night.
        let old = s.map { CGPoint(x: $0.x * w, y: $0.y * h) } ?? anchor
        let oldRadius = Double(min(max((s?.radius ?? 22) * 1.15, 16), 40))
        let skidEnd = print.flatMap { p in p.samples.last.map { CGPoint(x: $0.x * w, y: $0.y * h) } } ?? old

        let gap = Double(FoilLayout.gap)
        let n = Double(max(total, 1))
        // Layers solved so far (this morning's own progress) and the hold under way.
        var closed = min((Double(live.solved) + live.hold) / n, 1)
        var meet = 0.0, flat = 0.0
        if let fin = live.finishAt {
            let ft = DebugScene.held ? live.heldBeat : time - fin
            meet = min(max(ft / 0.45, 0), 1)
            flat = min(max((ft - 1.25) / 0.9, 0), 1)
            closed = closed + (1 - closed) * meet
        }
        // The gap still open between the two faces at the print. It closes completely only on
        // the last release; until then a sliver always remains visible.
        let open = gap * 0.9 * (1 - closed)
        let travel = (gap - open) / 2
        let keep = 1 - flat
        let radius = oldRadius * 1.3

        // The evening face (pleat 1): its print rises toward the opening (an absolute target depth).
        var evening = FoilGPUDent()
        evening.pos = SIMD2(Float(old.x), Float(old.y))
        evening.radius = Float(oldRadius)
        evening.depth = Float(gap - travel * rise)
        evening.pull = Float(keep)
        evening.dayMask = 1 << 1
        evening.highlight = Float(0.6 - 0.3 * closed) * Float(keep)

        // The waking face (pleat 0): its lip around the opening pressed back toward the print.
        var waking = FoilGPUDent()
        waking.pos = SIMD2(Float(old.x), Float(old.y))
        waking.radius = Float(radius * 1.5)
        waking.depth = Float(travel * rise * keep)
        waking.pull = Float(keep)
        waking.dayMask = 1
        // Once today has fallen flat its deformation is gone entirely: no zero-depth dents left
        // in the wrinkle field.
        f.dents = keep > 0 ? [waking] : []
        f.aperture = SIMD4(Float(old.x), Float(old.y), Float(radius), Float(rise * keep))

        // Waking contacts: each press tensions a crease toward last night's skid, then relaxes.
        if live.finishAt == nil || meet < 1 {
            for (p, at) in live.contacts {
                let age = time - at
                guard age < 1.1 else { continue }
                let tension = sin(min(age / 1.1, 1) * .pi) * (age < 0.12 ? age / 0.12 : 1)
                var c = FoilGPUDent()
                c.pos = SIMD2(Float(p.x), Float(p.y))
                c.radius = 16
                c.depth = Float(5 * tension)
                c.dayMask = 1
                f.dents.append(c)
                let toward = CGPoint(x: skidEnd.x - p.x, y: skidEnd.y - p.y)
                var crease = FoilGPUDent()
                crease.pos = SIMD2(Float(p.x + toward.x * 0.18), Float(p.y + toward.y * 0.18))
                crease.skid = SIMD2(Float(toward.x * 0.9), Float(toward.y * 0.9))
                crease.radius = 3.5
                crease.depth = -Float(3.2 * tension)
                crease.dayMask = 1
                f.dents.append(crease)
            }
        }
        if flat > 0, let next = live.next {
            // The actual next enabled impression stays held while today falls flat.
            var held = FoilGPUDent()
            held.pos = SIMD2(Float(next.x * w), Float(next.y * h))
            held.radius = Float(oldRadius * 0.85)
            held.depth = Float(12 * flat)
            held.highlight = Float(0.7 * flat)
            held.pull = 1
            held.dayMask = 1
            f.dents.append(held)
        }
        // The evening print last, so its absolute depth wins on its own pleat.
        if keep > 0 { f.dents.append(evening) }
        return f
    }

    /// The oblique view of the contact: turned a little about the print so both faces and the gap
    /// between them read; it lays flat again with the morning.
    @MainActor
    static func meetingPose(_ stage: FoilStage, print: TouchPrint?) {
        let size = stage.layout.size
        let p = print?.samples.last.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            ?? print?.anchor.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            ?? CGPoint(x: size.width * 0.5, y: size.height * 0.55)
        stage.set { $0.anchor = p; $0.anchorZ = -Double(FoilLayout.gap) / 2; $0.turn = -0.42; $0.pitch = -0.3; $0.scale = 1.12 }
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
                Text("\(stepIndex + 1) of \(steps.count) · \(FoilMissionLayer.heading(step, config: config))")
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
            FoilCheckLayer(configID: pending.configID, onConfirm: { touch, print in
                confirmTouch = touch
                confirmPrint = print
                press(touch)
                solved(escaped: false)
            })
        } else {
            let index = stepIndex
            FoilMissionLayer(step: step, config: config, layerIndex: index, configID: pending.preview ? nil : pending.configID,
                             holdProgress: $holdProgress, onSolved: { stepSolved(index) })
        }
    }

    /// A waking contact: the renderer draws tension from it toward the recorded print.
    private func press(_ p: CGPoint) {
        live.contacts.append((p, CACurrentMediaTime()))
        if live.contacts.count > 8 { live.contacts.removeFirst() }
        live.lastContact = p
        stage.animate(for: 1.1)
    }

    private func stepSolved(_ layerIndex: Int) {
        // Bound to its layer: a release from a layer that already moved on does nothing.
        guard finished == nil, layerIndex == stepIndex else { return }
        FoilHaptics.release()
        released += 1
        holdProgress = 0
        if stepIndex + 1 < steps.count {
            withAnimation(.easeOut(duration: 0.35)) { stepIndex += 1 }
            if !pending.preview { AlarmScheduler.missionStepDone(configID: pending.configID, layer: stepIndex - 1) }
            AccessibilityNotification.Announcement("Released. \(stepIndex + 1) of \(steps.count): \(FoilMissionLayer.heading(step, config: config))").post()
        } else {
            solved(escaped: false)
        }
    }

    /// The actual next enabled impression on the sheet, whichever alarm it belongs to.
    static func nextHeld(store: AlarmStore, after now: Date) -> (AlarmConfig, Date)? {
        store.configs.filter(\.enabled)
            .compactMap { c in WakePlanner.nextOccurrence(of: c, after: now.addingTimeInterval(60)).map { (c, $0) } }
            .min { $0.1 < $1.1 }
    }

    private func solved(escaped: Bool) {
        guard finished == nil else { return }
        let now = Date()
        let check: Date? = {
            guard !escaped, !pending.isCheck, !pending.preview, let config, config.wakeCheckMinutes > 0,
                  session?.phase == .mission else { return nil }
            return now.addingTimeInterval(TimeInterval(config.wakeCheckMinutes * 60))
        }()
        live.finishAt = CACurrentMediaTime()
        live.escaped = escaped
        let nextHeld = Self.nextHeld(store: store, after: now)
        if let (c, next) = nextHeld {
            let minutes = Double(Calendar.current.component(.hour, from: next) * 60 + Calendar.current.component(.minute, from: next))
            let x = c.touchPrint?.anchor?.x ?? 0.5
            live.next = CGPoint(x: x, y: stage.layout.y(minute: minutes) / max(stage.layout.size.height, 1))
        }
        stage.animate(for: 2.6)
        withAnimation(.easeInOut(duration: 0.5)) {
            finished = FoilFinish(label: label, escaped: escaped, wasCheck: pending.isCheck, check: check,
                                  next: nextHeld?.1, nextLabel: nextHeld.map { $0.0.id == config?.id ? nil : $0.0.displayLabel } ?? nil,
                                  ringAt: session?.occurrence, test: pending.configID == nil, preview: pending.preview)
        }
        if !pending.preview {
            let touch = confirmTouch.map { CGPoint(x: $0.x / max(size.width, 1), y: $0.y / max(size.height, 1)) }
            Task { await AlarmScheduler.completeMission(configID: pending.configID, testID: pending.testID, clearPending: false, escaped: escaped, touch: touch, print: confirmPrint) }
        }
    }
}

/// What the replayed print needs each frame (read from the render loop).
@MainActor
final class FoilPrintState {
    var entry: CFTimeInterval = 0
    /// Layers of this morning solved so far (its own progress, kept across resume).
    var solved = 0
    /// The meeting capture's frozen instant after the last release.
    var heldBeat: Double = 0.7
    var hold: Double = 0
    var finished = false
    /// Waking contacts (screen points) and when they landed.
    var contacts: [(CGPoint, CFTimeInterval)] = []
    var lastContact: CGPoint?
    /// When the last layer slipped free.
    var finishAt: CFTimeInterval?
    var escaped = false
    /// The next scheduled impression, normalized to the glass.
    var next: CGPoint?
}

struct FoilFinish: Equatable {
    let label: String
    let escaped: Bool
    let wasCheck: Bool
    let check: Date?
    let next: Date?
    /// The next held impression's alarm when it is another one.
    var nextLabel: String? = nil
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
            // A real morning needs no headline: the meeting of the two surfaces already said it.
            if let headline {
                Text(headline)
                    .font(.foil(34, .light))
                    .engraved()
            }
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

    private var headline: String? {
        if finish.preview { return "The chain works." }
        if finish.test { return "Proof impression taken." }
        if finish.escaped { return "Stopped after \(finish.ringAt.map { WakeRecord.duration(Date().timeIntervalSince($0)) } ?? "—")." }
        if finish.wasCheck { return "Both impressions kept." }
        return nil
    }

    private var flatLine: String? {
        guard !finish.test, !finish.preview else { return finish.test ? "Tests stay out of your history." : nil }
        let today = Date().formatted(.dateTime.weekday(.wide))
        guard let next = finish.next else { return "\(today) falls flat." }
        let nextDay = Calendar.current.isDateInToday(next) ? "Later today" : next.formatted(.dateTime.weekday(.wide))
        let whose = finish.nextLabel.map { " · \($0)" } ?? ""
        return "\(today) falls flat. \(nextDay) stays held · \(FoilText.time(next))\(whose)."
    }
}

// MARK: Wake-up check

/// A broad returning dent: "I'm up · until 07:01". Touch it anywhere to confirm.
/// If the two minutes run out the join closes, mission one returns and the backups start over.
struct FoilCheckLayer: View {
    let configID: UUID?
    /// Receives where the confirming touch landed (global points) and its path, for the paired print.
    let onConfirm: (CGPoint, TouchPrint?) -> Void
    @Environment(AlarmStore.self) private var store
    @State private var pressed = false
    @State private var samples: [TouchPrint.Sample] = []
    @State private var touchStart: Date?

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
            // The confirming contact is kept as a path (position and time), so the history can
            // draw this morning's own impression beside last night's.
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { v in
                    let t0 = touchStart ?? v.time
                    if touchStart == nil { touchStart = v.time; samples = [] }
                    let b = UIScreen.main.bounds.size
                    samples.append(.init(x: v.location.x / max(b.width, 1), y: v.location.y / max(b.height, 1),
                                         radius: 20, t: v.time.timeIntervalSince(t0)))
                }
                .onEnded { v in
                    defer { touchStart = nil }
                    guard open, hypot(v.translation.width, v.translation.height) < 40 else { return }
                    FoilHaptics.commit()
                    onConfirm(v.location, samples.isEmpty ? nil : TouchPrint(samples: samples))
                })
            .accessibilityAction {
                guard open else { return }
                FoilHaptics.commit()
                onConfirm(CGPoint(x: UIScreen.main.bounds.midX, y: UIScreen.main.bounds.midY), nil)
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
    @State private var stopped = false
    @State private var width: CGFloat = 390
    @Environment(\.scenePhase) private var phase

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
                if start == nil {
                    Text("Emergency stop · hold 30 seconds")
                        .font(.foil(12, .semibold)).tracking(0.6)
                        .engraved(FoilInk.boneDim)
                        .fixedSize()
                        .position(x: 140, y: 6)
                }
            }
            .frame(height: 46)
            .padding(.horizontal, 20)
            .contentShape(.rect)
            // The countdown gets its own clear plate in the strip's reserved band, beside and just
            // above the thumb (on whichever side has room): never under the finger, never over
            // the morning's targets.
            .overlay(alignment: .topLeading) {
                if start != nil {
                    Text("\(max(Int((Self.duration - elapsed).rounded(.up)), 0)) s")
                        .font(.foilMono(22, .light))
                        .engraved(FoilInk.bone)
                        .fixedSize()
                        .padding(.horizontal, 16).padding(.vertical, 5)
                        .background(Capsule().fill(FoilInk.night))
                        .overlay(Capsule().strokeBorder(FoilInk.bone.opacity(0.18), lineWidth: 1))
                        .position(x: min(max(thumb.x < width / 2 ? thumb.x + 96 : thumb.x - 96, 56), width - 56), y: 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onChange(of: Int(elapsed)) { _, s in
                guard start != nil, s > 0 else { return }
                FoilHaptics.flatten()
                if elapsed >= Self.duration, !stopped { stop() }
            }
            .accessibilityValue(start == nil ? "Not held" : "\(max(Int((Self.duration - elapsed).rounded(.up)), 0)) seconds left")
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // VoiceOver's double-tap-and-hold passes the touch through, so the same 30 uninterrupted
        // seconds apply; lifting early, or leaving the app, resets it.
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                thumb = v.location
                if start == nil, !stopped { start = Date() }
            }
            .onEnded { _ in
                if !stopped { start = nil }
            })
        .onChange(of: phase) { _, p in if p != .active, !stopped { start = nil } }
        .onAppear {
            if DebugScene.is("foil-emergency"), !compact { start = Date().addingTimeInterval(-12); thumb = CGPoint(x: 200, y: 0) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Emergency stop")
        .accessibilityHint("Double-tap and keep holding for 30 seconds to silence this morning. Lifting early resets it.")
        .accessibilityAddTraits(.allowsDirectInteraction)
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
