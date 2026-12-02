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

    private let steps: [MissionStep]

    init(pending: PendingMission) {
        self.pending = pending
        // A test alarm carries no config: it runs the chain chosen when it was set.
        let chain = pending.configID == nil && !pending.isCheck ? FoilTestChain.load() : pending.steps
        steps = chain.isEmpty ? [MissionStep(kind: .none, difficulty: .easy)] : chain
        _stepIndex = State(initialValue: min(pending.startAt, max(chain.count - 1, 0)))
    }

    /// The occurrence's alarm; a test uses the snapshot taken when it was set.
    private var config: AlarmConfig? {
        if let id = pending.configID { return store.config(id: id) }
        return pending.isCheck || pending.preview ? nil : FoilTestChain.snapshot()
    }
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
            stage.content = { pose, time in Self.printFrame(pose: pose, time: time, total: total, live: live, print: config?.touchPrint, stage: stage) }
            stage.animate(for: (config?.touchPrint?.duration ?? 0.4) + 1.4)
            if DebugScene.is("finale") {
                // The capture's last waking touch, a little below and right of the recorded one.
                if DebugScene.held { live.lastContact = CGPoint(x: UIScreen.main.bounds.width * 0.62, y: UIScreen.main.bounds.height * 0.6) }
                solved(escaped: false)
            }
        }
        .onChange(of: holdProgress) { _, v in live.hold = v; stage.redraw() }
        .onChange(of: released) { _, v in live.released = v; stage.animate(for: 0.9) }
        .onChange(of: finished) { _, v in live.finished = v != nil; stage.animate(for: 2.6) }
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
        var old = s.map { CGPoint(x: $0.x * w, y: $0.y * h) } ?? anchor
        let oldRadius = Float(min(max((s?.radius ?? 22) * 1.15, 16), 40))
        let skidEnd = print.flatMap { p in p.samples.last.map { CGPoint(x: $0.x * w, y: $0.y * h) } } ?? old

        // Each release closes one layer of distance: the old fingertip comes visibly nearer.
        let solved = live.finishAt != nil ? Double(total) : Double(live.released)
        let layersLeft = max(Double(total) - solved, 0)
        var closer = 6 + 18 * (solved / Double(max(total, 1))) + 6 * live.hold
        var ringOpacity: Float = 1

        // Finishing: the two surfaces meet for one beat, then the morning falls flat.
        var meet = 0.0, flat = 0.0
        if let fin = live.finishAt {
            let ft = DebugScene.held ? 0.7 : time - fin   // the meeting capture holds the beat
            meet = min(max(ft / 0.45, 0), 1)
            flat = min(max((ft - 1.25) / 0.9, 0), 1)
            if let c = live.lastContact, !live.escaped {
                let k = meet * meet * (3 - 2 * meet)
                old = CGPoint(x: old.x + (c.x - old.x) * k, y: old.y + (c.y - old.y) * k)
            }
            closer = (closer + 10 * meet) * (1 - flat)
            ringOpacity = Float(1 - flat)
        }

        var d = FoilGPUDent()
        d.pos = SIMD2(Float(old.x), Float(old.y))
        d.radius = oldRadius
        d.depth = -Float(closer * (1 - pow(1 - rise, 3)))             // a ringing touch pushes outward
        d.pull = 1
        d.dayMask = 1
        d.highlight = Float(0.15 * layersLeft / Double(max(total, 1))) * ringOpacity
        f.dents = [d]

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
                // The crease: a long, narrow ridge stretched from the contact toward the recorded skid.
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
        if live.finishAt != nil, let c = live.lastContact, !live.escaped {
            // Tonight's contact, rising to meet the old one; nothing between them for one beat.
            var tonight = FoilGPUDent()
            tonight.pos = SIMD2(Float(c.x), Float(c.y))
            tonight.radius = oldRadius
            tonight.depth = Float(8 * meet * (1 - flat))
            tonight.dayMask = 1
            f.dents.append(tonight)
        }
        if flat > 0, let n = live.next {
            // The next scheduled impression stays held while today falls flat.
            var next = FoilGPUDent()
            next.pos = SIMD2(Float(n.x * w), Float(n.y * h))
            next.radius = oldRadius * 0.85
            next.depth = Float(12 * flat)
            next.pull = 1
            next.dayMask = 1
            f.dents.append(next)
            f.underside = 1 - 0.7 * flat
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
            FoilCheckLayer(configID: pending.configID, onConfirm: { touch in
                confirmTouch = touch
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
        if let config, let next = WakePlanner.nextOccurrence(of: config, after: now.addingTimeInterval(60)) {
            let minutes = Double(Calendar.current.component(.hour, from: next) * 60 + Calendar.current.component(.minute, from: next))
            let x = config.touchPrint?.anchor?.x ?? 0.5
            live.next = CGPoint(x: x, y: stage.layout.y(minute: minutes) / max(stage.layout.size.height, 1))
        }
        stage.animate(for: 2.6)
        withAnimation(.easeInOut(duration: 0.5)) {
            finished = FoilFinish(label: label, escaped: escaped, wasCheck: pending.isCheck, check: check,
                                  next: config.flatMap { WakePlanner.nextOccurrence(of: $0, after: now.addingTimeInterval(60)) },
                                  ringAt: session?.occurrence, test: pending.configID == nil, preview: pending.preview)
        }
        if !pending.preview {
            let touch = confirmTouch.map { CGPoint(x: $0.x / max(size.width, 1), y: $0.y / max(size.height, 1)) }
            Task { await AlarmScheduler.completeMission(configID: pending.configID, clearPending: false, escaped: escaped, touch: touch) }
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
        return "\(today) falls flat. \(nextDay) stays held · \(FoilText.time(next))."
    }
}

// MARK: Wake-up check

/// A broad returning dent: "I'm up · until 07:01". Touch it anywhere to confirm.
/// If the two minutes run out the join closes, mission one returns and the backups start over.
struct FoilCheckLayer: View {
    let configID: UUID?
    /// Receives where the confirming touch landed (global points), for the paired print.
    let onConfirm: (CGPoint) -> Void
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
            .gesture(SpatialTapGesture(coordinateSpace: .global).onEnded { v in
                guard open else { return }
                FoilHaptics.commit()
                onConfirm(v.location)
            })
            .accessibilityAction {
                guard open else { return }
                FoilHaptics.commit()
                onConfirm(CGPoint(x: UIScreen.main.bounds.midX, y: UIScreen.main.bounds.midY))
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
