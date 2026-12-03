import SwiftUI
import simd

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
    /// This morning's finish, persisted at the instant its last target was met.
    @State private var receipt: FinishReceipt?

    private let steps: [MissionStep]

    init(pending: PendingMission) {
        self.pending = pending
        // A test alarm carries no config: it runs the chain chosen when it was set.
        let chain = pending.steps
        steps = chain.isEmpty ? [MissionStep(kind: .none, difficulty: .easy)] : chain
        _stepIndex = State(initialValue: min(pending.startAt, max(chain.count - 1, 0)))
    }

    /// The occurrence's alarm; a test uses the snapshot taken when it was set.
    /// The alarm as this morning rang (its chain, photos, code and last night's contact are held
    /// until it is finished or stopped, whatever is edited meanwhile).
    private var config: AlarmConfig? {
        if let id = pending.configID { return session?.held ?? store.config(id: id) }
        return pending.isCheck || pending.preview ? nil : FoilTestChain.snapshot(id: pending.testID)
    }
    /// The occurrence and attempt this screen was opened for.
    private var session: WakeSession? {
        guard !pending.preview, let id = pending.configID else { return nil }
        if let key = pending.morning { return store.state.morning(key, at: Date()) ?? store.session(for: id) }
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
            // The measured waking contact (radius and slip) for the meeting's opposing lip.
            FoilTouchObserver { [live] samples in
                if live.finishAt == nil, !live.inputFrozen, let m = FoilWakingContact.measured(samples) { live.wakingPrint = m }
            }
            .allowsHitTesting(false)
            if let finished {
                let shown = Self.finaleReceipt(receipt: receipt, stored: store.state.finish, debugArmed: Self.debugCheckArmed,
                                               debugProblem: Self.debugCheckProblem)
                FoilFinishView(finish: finished, checkLine: shown?.checkLine, checkAction: shown?.checkAction,
                               heldBeat: DebugScene.held ? live.heldBeat : nil,
                               nextRadius: live.next?.radius,
                               nextY: live.next.map { Self.framedPoint($0, layout: stage.layout).y },
                               tomorrow: live.next.map { Self.tomorrowBand($0, layout: stage.layout) } ?? nil) {
                    store.finaleSeen()
                    store.pendingMission = nil
                }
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
                        // The missions' ruled field runs along the sheet's own graduations as posed behind.
                        .environment(\.foilRuling, FoilRuling(pose: stage.pose, layout: stage.layout))
                        .environment(\.foilCommitLayer, FoilLayerCommit { [stepIndex] in commitLayer(stepIndex) })
                        .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .top).combined(with: .opacity)))
                    if pending.configID != nil, !pending.preview {
                        FoilEmergencyStrip(configID: pending.configID, morning: pending.morning) { solved(escaped: true) }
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
            live.holdLayer = !pending.isCheck && step.kind == .none
            Self.meetingPose(stage, print: config?.touchPrint)
            stage.content = { pose, time in Self.printFrame(pose: pose, time: time, total: total, live: live, print: config?.touchPrint, stage: stage) }
            stage.animate(for: (config?.touchPrint?.duration ?? 0.4) + 1.4)
            if let f = pending.finish {
                // Killed during the release: the finish was persisted at its last target, so the
                // finale reopens with its own time, contact and the check it actually armed.
                receipt = f
                let restored = Self.restoredInput(f)
                live.wakingPrint = restored.contact
                if let handsFree = restored.handsFree {
                    // The action that finished, as saved: not re-derived from what is available now.
                    live.handsFree = handsFree
                    live.inputFrozen = true
                }
                solved(escaped: f.escaped)
            } else if pending.allSolved {
                // Older state: every layer committed but the morning never finished. It finishes now.
                solved(escaped: false)
            } else if DebugScene.is("finale") {
                // The capture's last waking touch, a little below and right of the recorded one.
                if let beat = DebugScene.double("RiseBeat") { live.heldBeat = beat }
                // The capture's measured waking contact (a 19 pt pad slipping 9 pt down-left),
                // unless it finished hands-free.
                if DebugScene.double("RiseHandsFree") == nil {
                    live.wakingPrint = FoilWakingContact(radius: 19, skid: CGVector(dx: -9, dy: 4))
                }
                if DebugScene.double("RiseHandsFree") != nil { live.handsFree = true }
                solved(escaped: false)
            }
        }
        .onChange(of: holdProgress) { _, v in live.hold = v; stage.redraw() }
        .onChange(of: released) { _, _ in live.solved = stepIndex + (finished == nil ? 0 : 1); stage.animate(for: 0.9) }
        .onChange(of: stepIndex) { _, v in
            live.solved = v
            live.holdLayer = !pending.isCheck && steps[min(v, steps.count - 1)].kind == .none
            stage.animate(for: 0.9)
        }
        .onChange(of: size) { _, _ in
            Self.meetingPose(stage, print: config?.touchPrint)
            // A held finale frozen past the contact beat keeps its framing on the real layout.
            if finished != nil, DebugScene.held { frameNext(after: 0) }
        }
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
        let closedBefore = closed
        var meet = 0.0, flat = 0.0
        if let fin = live.finishAt {
            let ft = DebugScene.held ? live.heldBeat : time - fin
            // The last layer withdrawing brings the faces together (0.45 s), they hold in contact for
            // 0.7 s with nothing over the centre, then today falls flat.
            meet = min(max(ft / 0.45, 0), 1)
            flat = min(max((ft - FoilPrintState.contactEnds) / 0.9, 0), 1)
            closed = closed + (1 - closed) * meet
        }
        // The daylight between the faces: one visible share closes with each released layer (the
        // opening narrows and the faces approach); the last release (or, hands-free, the last layer
        // withdrawing) closes it completely: both lips meet at one depth, half the gap.
        let travel = gap / 2 * closed
        let keep = 1 - flat
        let radius = oldRadius * 1.3
        // The last of the daylight: as the final layer withdraws the opening narrows to a hairline,
        // which closes only as the lips come fully together.
        func ease(_ x: Double) -> Double { let x = min(max(x, 0), 1); return x * x * (3 - 2 * x) }
        // At the finish the opening becomes the gap between the two lips themselves (see `meetingGap`
        // in the shader): it runs along them and only its thickness closes, the last of it a hairline.
        let opening = live.finishAt == nil
            ? radius * (1 - closed)
            : radius * 0.5 * (1 - closedBefore) * (1 - ease(meet / 0.6)) + FoilPrintState.hairline * (1 - ease((meet - 0.55) / 0.45))
        let contact = gap / 2
        // The two lips are lit at a grazing angle while they touch, so each reads in the dark room.
        f.night = 1 - 0.55 * meet * keep
        // Below 0.99: the evening panel behind is never discarded, so both faces stay in profile.
        f.underside = 0.6 + 0.32 * meet * keep
        // And the view draws in to the touching lips for the beat (about the print, so it stays put).
        if meet * keep > 0 {
            // Drawn in about the touching lips themselves: the print keeps its place on the glass.
            let lips = SIMD3(Double(old.x), Double(old.y), contact)
            let before = f.pose.project(lips, layout: stage.layout)
            f.pose.scale *= 1 + 0.7 * meet * keep
            let after = f.pose.project(lips, layout: stage.layout)
            // Pan moves the image in screen points (near enough at this depth); two passes converge.
            for _ in 0..<2 {
                let now = f.pose.project(lips, layout: stage.layout)
                f.pose.pan.width += before.x - now.x
                f.pose.pan.height += before.y - now.y
            }
            _ = after
        }

        // The evening face (pleat 1): last night's contact in profile, its recorded skid stretching
        // the impression along the slip, rising toward the opening (an absolute target depth).
        let eveningSkid = print.map { SIMD2(Float($0.skid.dx * w * 3), Float($0.skid.dy * h * 3)) } ?? .zero
        var evening = FoilGPUDent()
        evening.pos = SIMD2(Float(old.x), Float(old.y))
        evening.radius = Float(oldRadius)
        evening.skid = eveningSkid
        evening.depth = Float(gap - travel * rise)
        evening.pull = Float(keep)
        evening.dayMask = 1 << 1
        evening.highlight = Float(0.6 + 0.35 * meet) * Float(keep)

        // The waking face (pleat 0): its lip around the opening pressed back toward the print.
        var waking = FoilGPUDent()
        waking.pos = SIMD2(Float(old.x), Float(old.y))
        waking.radius = Float(radius * 1.5)
        waking.depth = Float(travel * rise * keep)
        waking.pull = Float(keep)
        waking.dayMask = 1
        f.dents = keep > 0 ? [waking] : []
        if keep > 0 {
            // The lip on one side carries last night's slip as it meets: the evening impression's
            // own radius and skid, at the contact depth, grazing-lit.
            let along = hypot(Double(eveningSkid.x), Double(eveningSkid.y))
            let skidDir = along > 0.5 ? CGPoint(x: Double(eveningSkid.x) / along, y: Double(eveningSkid.y) / along) : CGPoint(x: 1, y: 0)
            // Across the gap: last night's lip on one side, what meets it on the other.
            let across = CGPoint(x: -skidDir.y, y: skidDir.x)
            let side = oldRadius * 0.55
            if meet > 0 {
                var slip = FoilGPUDent()
                slip.pos = SIMD2(Float(old.x + across.x * side - skidDir.x * oldRadius * 0.3), Float(old.y + across.y * side - skidDir.y * oldRadius * 0.3))
                slip.radius = Float(oldRadius * 0.8)
                slip.skid = eveningSkid
                slip.depth = Float(contact * meet * rise)
                slip.pull = 1
                slip.dayMask = 1
                slip.highlight = Float(0.95 * meet)
                f.dents.append(slip)
            }
            // The opposing lip: this morning's measured contact (its radius and its own slip), on the
            // side opposite last night's skid, pressing to the same depth.
            if live.handsFree, meet > 0 {
                // Hands-free (Walk, Shake, a dwelled Scan): no finger touched this layer, so the
                // withdrawing layer's own edge makes the contact: a straight lip across the print (a
                // narrow trough drawn sideways, not a round pad), on the side it withdrew toward.
                var edge = FoilGPUDent()
                let r = oldRadius * 0.38
                let reach = oldRadius * 3.0
                // A straight edge the length of the gap, laid along it on the far side.
                edge.pos = SIMD2(Float(old.x - across.x * side - skidDir.x * reach / 2), Float(old.y - across.y * side - skidDir.y * reach / 2))
                edge.radius = Float(r)
                edge.skid = SIMD2(Float(skidDir.x * reach), Float(skidDir.y * reach))
                edge.depth = Float(contact * meet * rise * 0.9)
                edge.pull = 1
                edge.dayMask = 1
                edge.highlight = Float(0.3 + 0.6 * meet)
                f.dents.append(edge)
            } else if let wake = live.wakingPrint {
                // The same lip the shader closes the daylight with: this morning's radius and slip, its
                // leading edge standing the daylight's thickness short of last night's lip.
                var pressure = FoilGPUDent()
                let lip = Self.wakingLip(wake, evening: SIMD2(Float(skidDir.x), Float(skidDir.y)))
                let r = Double(lip.z)
                let at = Self.wakingCenter(old: old, evening: SIMD2(Float(skidDir.x), Float(skidDir.y)),
                                           apertureRadius: oldRadius * 1.1, thickness: opening, lip: lip)
                pressure.pos = SIMD2(Float(at.x), Float(at.y))
                pressure.radius = Float(r)
                pressure.skid = SIMD2(Float(wake.skid.dx), Float(wake.skid.dy))
                pressure.depth = Float((6 + (contact - 6) * meet) * rise)
                pressure.pull = 1
                pressure.dayMask = 1
                pressure.highlight = Float(0.3 + 0.65 * meet)
                f.dents.append(pressure)
            }
        }
        // Under a Hold layer the bowl is the only hollow: no second, shrinking opening shows through
        // it (the faces still close behind it, and the opening returns for the meeting itself).
        let apertureShown = live.holdLayer && live.finishAt == nil ? 0.0 : 1.0
        if live.finishAt == nil {
            f.aperture = SIMD4(Float(old.x), Float(old.y), Float(opening), Float(rise * keep * apertureShown))
        } else {
            // Last night's lip (its radius, drawn out along its slip) meets either the measured pad or the
            // withdrawing layer's straight edge; `opening` is the daylight's thickness between them.
            let eveningSkidLen = hypot(Double(eveningSkid.x), Double(eveningSkid.y))
            let dir = eveningSkidLen > 0.5 ? SIMD2(Float(Double(eveningSkid.x) / eveningSkidLen), Float(Double(eveningSkid.y) / eveningSkidLen)) : SIMD2<Float>(1, 0)
            f.aperture = SIMD4(Float(old.x), Float(old.y), Float(oldRadius * 1.1), Float(rise * keep))
            f.apertureAxis = Self.meetingAxis(direction: dir, thickness: opening, handsFree: live.handsFree)
            if let wake = live.wakingPrint { f.waking = Self.wakingLip(wake, evening: dir) }
        }

        // Waking contacts: each press tensions a crease toward last night's skid, then relaxes.
        if (live.finishAt == nil || meet < 1) && !live.handsFree {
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
        if DebugScene.held, flat >= 1 {
            // A frozen finale past the beat draws the framing the live sheet settles to, on the layout it has now.
            Self.framed(&f.pose, next: live.next, layout: stage.layout)
        }
        if flat > 0, let next = live.next {
            // The actual next impression, with its own contact radius and skid, held and framed.
            var held = FoilGPUDent()
            let at = next.pos(stage.layout), skid = next.skidPoints(stage.layout)
            held.pos = SIMD2(Float(at.x), Float(at.y))
            held.radius = Float(next.radius)
            held.skid = SIMD2(Float(skid.dx), Float(skid.dy))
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

    /// The touch finish's closing lip from this morning's measured contact: its slip direction (last
    /// night's when it barely slipped), its contact radius, and how far its slip draws it out (the
    /// shader's dentR2: radius + 0.6·slip along it).
    static func wakingLip(_ wake: FoilWakingContact, evening: SIMD2<Float>) -> SIMD4<Float> {
        let r = Float(min(max(wake.radius * 0.85, 10), 30))
        let sk = Float(hypot(wake.skid.dx, wake.skid.dy))
        let dir = sk > 0.5 ? SIMD2(Float(wake.skid.dx) / sk, Float(wake.skid.dy) / sk) : evening
        return SIMD4(dir.x, dir.y, r, 1 + min(0.6 * sk / r, 1.4))
    }

    /// Where this morning's lip is centred: pressed in from the far side of the opening until its
    /// leading edge stands `thickness` short of last night's lip (the shader's meetingGap).
    static func wakingCenter(old: CGPoint, evening a: SIMD2<Float>, apertureRadius R: Double, thickness th: Double, lip: SIMD4<Float>) -> CGPoint {
        let n = SIMD2(Double(-a.y), Double(a.x))
        let aw = SIMD2(Double(lip.x), Double(lip.y))
        let reach = Double(lip.z) * simd_length(SIMD2(Double(max(lip.w, 1)) * simd_dot(n, aw), simd_dot(n, SIMD2(-aw.y, aw.x))))
        let d = R - max(th, 0) - reach
        return CGPoint(x: old.x + n.x * d, y: old.y + n.y * d)
    }

    /// The meeting gap's shader parameters: last night's slip direction, the daylight's thickness, and
    /// what meets the lip (1: the measured waking pad, 2: the withdrawing layer's straight edge).
    static func meetingAxis(direction: SIMD2<Float>, thickness: Double, handsFree: Bool) -> SIMD4<Float> {
        SIMD4(direction.x, direction.y, Float(max(thickness, 0)), handsFree ? 2 : 1)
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
                    TimelineView(.explicit([Date()] + [session.nextArmed(after: .now)].compactMap { $0 })) { ctx in
                        Text(FoilText.morning(label: label, session: session, now: ctx.date, withLimit: false))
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
            if let session, let limit = FoilText.armedLimit(session, now: Date()) {
                // What the system holds, on its own line, whole: never squeezed into the header.
                let line = Text(limit.prefix(1).uppercased() + limit.dropFirst())
                    .font(.foil(12, .semibold))
                    .engraved(FoilInk.amber)
                    .lineLimit(2)
                    .minimumScaleFactor(1)
                    .fixedSize(horizontal: false, vertical: true)
                if FoilText.asksToArm(limit) {
                    // It says "touch to arm again", so touching it does: the outstanding appointments
                    // are asked for again at their original times; the layer in hand is untouched.
                    Button {
                        let morning = pending.morning
                        Task { await AlarmScheduler.armAgain(morning) }
                    } label: { line.foilHitSlop(14) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(limit)
                    .accessibilityHint("Asks the phone again for the backups at their original times.")
                } else {
                    line.accessibilityLabel(limit)
                }
            }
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
            FoilCheckLayer(configID: pending.configID, morning: pending.preview ? nil : pending.morning, onConfirm: { touch, print in
                confirmTouch = touch
                confirmPrint = print
                if let print, size.width > 0 {
                    // The confirming press itself, as measured.
                    live.wakingPrint = FoilWakingContact(radius: print.meanRadius,
                                                         skid: CGVector(dx: print.skid.dx * size.width, dy: print.skid.dy * size.height))
                }
                press(touch)
                solved(escaped: false)
            })
        } else {
            let index = stepIndex
            FoilMissionLayer(step: step, config: config, layerIndex: index, configID: pending.preview ? nil : pending.configID,
                             morning: pending.preview ? nil : pending.morning, holdProgress: $holdProgress, onSolved: { stepSolved(index) })
        }
    }

    /// A waking contact: the renderer draws tension from it toward the recorded print.
    private func press(_ p: CGPoint) {
        // The waking contact as it lands on the material (the meeting pose is turned, so the glass
        // point is unprojected onto the waking face).
        let onSheet = stage.pose.unproject(p, z: stage.pose.anchorZ, layout: stage.layout) ?? p
        live.contacts.append((onSheet, CACurrentMediaTime()))
        if live.contacts.count > 8 { live.contacts.removeFirst() }
        live.lastContact = p
        stage.animate(for: 1.1)
    }

    /// The moment a layer's target is met: its release is persisted on this morning and attempt
    /// before the visual release plays (idempotent with the release itself).
    private func commitLayer(_ layerIndex: Int) {
        guard !pending.preview, finished == nil, layerIndex == stepIndex else { return }
        if layerIndex == steps.count - 1, pending.configID != nil, !pending.isCheck {
            // The last target is met: the morning is finished now (its time, its contact and its
            // check deadline persisted together, its backups withdrawn), before the release plays.
            finishNow(escaped: false)
        } else {
            AlarmScheduler.missionStepDone(configID: pending.configID, layer: layerIndex, morning: pending.morning)
        }
    }

    /// Persists this morning's finish once, at the instant it happens, and syncs AlarmKit behind it.
    @discardableResult
    private func finishNow(escaped: Bool) -> FinishReceipt? {
        if let receipt { return receipt }
        // The solving input is fixed first, so the receipt keeps the action actually performed.
        freezeInput(escaped: escaped)
        guard !pending.preview else { return nil }
        let touch = confirmTouch.map { CGPoint(x: $0.x / max(size.width, 1), y: $0.y / max(size.height, 1)) }
        let contact = live.wakingPrint.map { FinishContact(radius: $0.radius, dx: Double($0.skid.dx), dy: Double($0.skid.dy)) }
        receipt = AlarmScheduler.finish(configID: pending.configID, testID: pending.testID, morning: pending.morning,
                                        escaped: escaped, touch: touch, print: confirmPrint, contact: contact)
        if let r = receipt {
            let handsFree = live.handsFree
            receipt?.handsFree = handsFree
            store.mutate { state in
                if state.finish?.morning == r.morning, state.finish?.at == r.at { state.finish?.handsFree = handsFree }
            }
        }
        if pending.configID != nil { Task { await AlarmScheduler.sync() } }
        return receipt
    }

    private func stepSolved(_ layerIndex: Int) {
        // Bound to its layer: a release from a layer that already moved on does nothing.
        guard finished == nil, layerIndex == stepIndex else { return }
        FoilHaptics.release()
        released += 1
        holdProgress = 0
        if stepIndex + 1 < steps.count {
            withAnimation(.easeOut(duration: 0.35)) { stepIndex += 1 }
            if !pending.preview { AlarmScheduler.missionStepDone(configID: pending.configID, layer: stepIndex - 1, morning: pending.morning) }
            AccessibilityNotification.Announcement("Released. \(stepIndex + 1) of \(steps.count): \(FoilMissionLayer.heading(step, config: config))").post()
        } else {
            solved(escaped: false)
        }
    }

    /// What a relaunched finale restores of the solving input: the saved action (nil on a receipt
    /// from before it was kept: derived again) and the measured contact, none after a hands-free finish.
    static func restoredInput(_ f: FinishReceipt) -> (handsFree: Bool?, contact: FoilWakingContact?) {
        let contact = f.handsFree == true ? nil : f.contact.map { FoilWakingContact(radius: $0.radius, skid: CGVector(dx: $0.dx, dy: $0.dy)) }
        return (f.handsFree, contact)
    }

    /// The finale's check line, from AlarmKit's answer as stored: the receipt this screen finished
    /// with, updated by whatever the syncs since have learned for that same finish. A debug scene
    /// (no AlarmKit) states its arming outright (`RiseCheckArmed`: 0 refused, otherwise held).
    static func finaleCheckLine(receipt: FinishReceipt?, stored: FinishReceipt?, debugArmed: Bool?) -> String? {
        finaleReceipt(receipt: receipt, stored: stored, debugArmed: debugArmed)?.checkLine
    }

    /// The receipt the finale reads: this screen's finish, updated by what the syncs since have
    /// learned for that same finish (a debug scene states its arming outright).
    static func finaleReceipt(receipt: FinishReceipt?, stored: FinishReceipt?, debugArmed: Bool?,
                              debugProblem: FinishReceipt.ArmingProblem? = nil) -> FinishReceipt? {
        guard var r = receipt, r.checkAt != nil else { return nil }
        if let stored, stored.morning == r.morning, stored.at == r.at { r = stored }
        if let debugArmed {
            r.checkArmed = debugArmed
            r.deadlineArmed = r.deadlineAt == nil ? nil : debugArmed
        }
        if let debugProblem { r.armingProblem = debugProblem }
        if DebugScene.demoArmed { r.armingProblem = nil }
        return r
    }

    /// A debug scene's arming problem (`RiseCheckProblem`: 1 denied, 2 unverified).
    private static var debugCheckProblem: FinishReceipt.ArmingProblem? {
        guard DebugScene.active, let v = DebugScene.double("RiseCheckProblem") else { return nil }
        return v == 1 ? .denied : v == 2 ? .unverified : nil
    }

    private static var debugCheckArmed: Bool? {
        guard DebugScene.active else { return nil }
        return DebugScene.double("RiseCheckArmed").map { $0 != 0 } ?? true
    }

    /// What actually ran on the last layer finished without a finger on the glass: Walk, Shake or
    /// Scan as such. A substitute (Math standing in for a Walk, say) was solved by touch.
    static func finishesHandsFree(_ resolved: FoilMissionLayer.Resolved?, escaped: Bool) -> Bool {
        guard !escaped, let resolved else { return false }
        switch resolved {
        case .walk, .shake, .scan: return true
        default: return false
        }
    }

    /// The contact a finish keeps: the measured solving touch, or none when nothing touched.
    static func frozenContact(_ resolved: FoilMissionLayer.Resolved?, escaped: Bool, measured: FoilWakingContact?) -> FoilWakingContact? {
        finishesHandsFree(resolved, escaped: escaped) ? nil : measured
    }

    /// Fixes the solving input at the finish: later touches no longer count, and a hands-free finish
    /// drops any earlier touch before anything is saved.
    private func freezeInput(escaped: Bool) {
        guard !live.inputFrozen else { return }
        live.inputFrozen = true
        let resolved = pending.isCheck ? nil : FoilMissionLayer.resolve(step, config: config)
        live.wakingPrint = Self.frozenContact(resolved, escaped: escaped, measured: live.wakingPrint)
        if Self.finishesHandsFree(resolved, escaped: escaped) {
            live.handsFree = true
            live.contacts = []
        }
    }

    /// The actual next enabled impression on the sheet, whichever alarm it belongs to.
    static func nextHeld(store: AlarmStore, after now: Date) -> (AlarmConfig, Date)? {
        store.configs.filter(\.enabled)
            // Anything still to come counts, an alarm due within the next minute included.
            .compactMap { c in WakePlanner.nextOccurrence(of: c, after: now).map { (c, $0) } }
            .min { $0.1 < $1.1 }
    }

    /// After the contact beat: the sheet lies face-on and slides so the held next impression sits in
    /// the middle of the glass, with room below it for the check line.
    private func frameNext(after delay: Double) {
        let stage = stage, live = live
        let pose: (inout FoilPose) -> Void = { p in Self.framed(&p, next: live.next, layout: stage.layout) }
        let apply = { stage.settle(response: 0.8, pose) }
        if DebugScene.held {
            if live.heldBeat >= FoilPrintState.contactEnds { stage.set(pose) }
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            apply()
        }
    }

    /// Face-on, the next impression slid to the middle of the glass at `framedAt`.
    static func framed(_ p: inout FoilPose, next: FoilHeldImpression?, layout: FoilLayout) {
        p.turn = 0; p.pitch = 0; p.scale = 1; p.anchorZ = 0
        guard let next else { return }
        let at = next.pos(layout)
        p.anchor = at
        p.pan = framedPan(next, layout: layout)
    }

    /// The slide that brings the next impression toward the middle, limited to the material: the
    /// sheet's own top and bottom edges (00:00 and 24:00 overhang the glass by 44 pt) never come
    /// inside the glass, and it never slides sideways off its width.
    static func framedPan(_ next: FoilHeldImpression, layout: FoilLayout) -> CGSize {
        let at = next.pos(layout)
        let want = layout.size.height * FoilPrintState.framedAt - at.y
        let lower = layout.size.height - layout.y(minute: 1440)      // bottom edge stays at or below the glass
        let upper = -layout.yTop                                     // top edge stays at or above it
        // A late-night impression keeps room below it for the check line: the sheet's lower edge may
        // rise into the glass (the dark room beyond 24:00) by just that much.
        let room = layout.size.height - checkRoom(radius: next.radius) - at.y
        return CGSize(width: 0, height: min(min(max(want, lower), upper), room))
    }

    /// Where the framed sheet's 24:00 fold lands on the glass when it lands above the glass's foot,
    /// and its points per minute: the finale continues the foil there (tomorrow's first hours,
    /// ruled at the same spacing) so a late-night check line still sits on ruled foil.
    static func tomorrowBand(_ next: FoilHeldImpression, layout: FoilLayout) -> FoilTomorrowBand? {
        let at = next.pos(layout), pan = framedPan(next, layout: layout)
        let fold = layout.y(minute: 1440) + pan.height
        guard fold < layout.size.height - 0.5 else { return nil }
        let held = framedPoint(next, layout: layout)
        return FoilTomorrowBand(top: fold, pointsPerMinute: layout.dayHeight / 1440,
                                dent: held, dentRadius: next.radius, dentSkid: next.skidPoints(layout))
    }

    /// The glass kept below a framed impression: its lower lip, the gap, `Check at …` (up to two
    /// lines, when it has to say what is missing) and the sign-off line under it, which sits 24 pt
    /// above the home indicator's 34 pt: 44 for the check, 98 for the sign-off and the air above it.
    static func checkRoom(radius: Double) -> Double { radius * 1.6 + 30 + 44 + 98 }

    /// Where the framed next impression comes to rest on the glass.
    static func framedPoint(_ next: FoilHeldImpression, layout: FoilLayout) -> CGPoint {
        let at = next.pos(layout), pan = framedPan(next, layout: layout)
        return CGPoint(x: at.x + pan.width, y: at.y + pan.height)
    }

    private func solved(escaped: Bool) {
        guard finished == nil else { return }
        let now = Date()
        // The ringing morning, read before the finish replaces it with its check.
        let ringAt = session?.morningAt
        // Finished at its last target (or now, for a stop, an answer or a Hold): the check line is
        // the check that finish actually armed, never one recomputed from the clock.
        let receipt = finishNow(escaped: escaped)
        let check = receipt?.checkAt
        // What was persisted wins (a stop landing during the last release finds the morning finished).
        let escaped = receipt?.escaped ?? escaped
        freezeInput(escaped: escaped)
        live.finishAt = CACurrentMediaTime()
        live.escaped = escaped
        var nextHeld = Self.nextHeld(store: store, after: now)
        if let m = DebugScene.double("RiseNextMinute"), let held = nextHeld,
           let at = Calendar.current.date(bySettingHour: Int(m) / 60, minute: Int(m) % 60, second: 0, of: now) {
            nextHeld = (held.0, at)
        }
        if let (c, next) = nextHeld {
            let minutes = Double(Calendar.current.component(.hour, from: next) * 60 + Calendar.current.component(.minute, from: next))
            live.next = FoilHeldImpression(x: c.touchPrint?.anchor?.x ?? 0.5, minute: minutes,
                                           radius: min(max((c.touchPrint?.meanRadius ?? 20) * 0.85, 13), 30),
                                           skid: c.touchPrint.map { CGVector(dx: $0.skid.dx, dy: $0.skid.dy) } ?? .zero)
        }
        stage.animate(for: 3.2)
        frameNext(after: DebugScene.held ? 0 : FoilPrintState.contactEnds)
        withAnimation(.easeInOut(duration: 0.5)) {
            finished = FoilFinish(label: label, escaped: escaped, wasCheck: pending.isCheck, check: check,
                                  next: nextHeld?.1, nextLabel: nextHeld.map { $0.0.id == config?.id ? nil : $0.0.displayLabel } ?? nil,
                                  ringAt: receipt?.ringAt ?? ringAt, test: pending.configID == nil, preview: pending.preview,
                                  at: receipt?.at)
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
    /// The next impression on the sheet (its own position, radius and skid).
    var next: FoilHeldImpression?
    /// The morning's last measured waking contact: its contact radius and its slip on the material
    /// (points), as the touch itself reported them.
    var wakingPrint: FoilWakingContact?
    /// The last layer finished without a finger (Walk, Shake, a dwelled Scan): earlier touches are
    /// cleared and the withdrawing layer itself makes the contact.
    var handsFree = false
    /// The solving input is fixed (the finish was reached): later touches are not this morning's.
    var inputFrozen = false
    /// The layer on top is a Hold: its broad bowl replaces the morning's opening behind it.
    var holdLayer = false
    /// The width of the last daylight between the lips as the final layer starts to withdraw (pt).
    static let hairline = 3.0
    /// When the faces part again after touching (seconds after the last release).
    static let contactEnds = 1.15
    /// Where the framed next impression comes to rest (a fraction of the glass height).
    static let framedAt = 0.4
}

/// The next impression, kept in layout-free terms (the glass may not have its size yet when the
/// morning finishes) and placed on the current layout when drawn or framed.
struct FoilWakingContact: Equatable {
    var radius: Double
    var skid: CGVector

    /// From one touch's samples (glass points and radii): its mean radius and its start-to-end slip.
    static func measured(_ samples: [(CGPoint, CGFloat)]) -> FoilWakingContact? {
        guard let first = samples.first, let last = samples.last else { return nil }
        let radii = samples.map(\.1).filter { $0 >= 1 }
        let radius = radii.isEmpty ? 20 : Double(radii.reduce(0, +)) / Double(radii.count)
        return FoilWakingContact(radius: radius, skid: CGVector(dx: last.0.x - first.0.x, dy: last.0.y - first.0.y))
    }
}

struct FoilHeldImpression {
    /// Normalized x of its recorded contact, and its minute of the day.
    var x: Double
    var minute: Double
    var radius: Double
    /// The recorded skid, normalized to the glass.
    var skid: CGVector

    func pos(_ layout: FoilLayout) -> CGPoint { CGPoint(x: x * layout.size.width, y: layout.y(minute: minute)) }
    func skidPoints(_ layout: FoilLayout) -> CGVector { CGVector(dx: skid.dx * layout.size.width * 3, dy: skid.dy * layout.size.height * 3) }
}

/// The foil past 24:00 in the finale's framing: where it starts on the glass and its ruling.
struct FoilTomorrowBand: Equatable {
    var top: Double
    var pointsPerMinute: Double
    /// The held impression just above the fold (glass points), its contact radius and its recorded slip
    /// (points): its outer rings carry on across the fold, at the tilt its slip gives them, and fade out
    /// in tomorrow's foil.
    var dent: CGPoint? = nil
    var dentRadius: Double = 0
    var dentSkid: CGVector = .zero

    /// The graduation phase the sheet shader prints at a glass point on today's face (its rules sit
    /// at whole phases): the ten-minute rules, buckled into the held impression's whorl near it. The
    /// same blend as `foilSheetFragment` (whorl weight exp(−r²/4.5), radius √r²·R per ten minutes).
    func phase(at p: CGPoint) -> Double {
        let minute = (p.y - top) / pointsPerMinute + 1440
        let coarse = minute / 10
        guard let c = dent, dentRadius > 0 else { return coarse }
        let r2 = Self.dentR2(p, center: c, radius: dentRadius, skid: dentSkid)
        let w = exp(-r2 / 4.5)
        let whorl = r2.squareRoot() * dentRadius / (pointsPerMinute * 10)
        let t = min(max((w - 0.05) / 0.55, 0), 1)
        let blend = t * t * (3 - 2 * t)
        return coarse + (whorl - coarse) * blend
    }

    /// The shader's `dentR2` (glass points, face-on): drawn out along the slip, centre 0.35 of it ahead.
    static func dentR2(_ p: CGPoint, center c: CGPoint, radius: Double, skid: CGVector) -> Double {
        let vx = p.x - c.x, vy = p.y - c.y
        let sk = hypot(skid.dx, skid.dy)
        let dx = sk > 0.5 ? skid.dx / sk : 1, dy = sk > 0.5 ? skid.dy / sk : 0
        let along = vx * dx + vy * dy - sk * 0.35
        let perp = -vx * dy + vy * dx
        let sa = radius + sk * 0.6, sp = radius
        return along * along / (sa * sa) + perp * perp / (sp * sp)
    }

    /// One printed stroke of the impression arriving at the fold from above, on both its sides:
    /// where it meets 24:00 and its direction there (pointing on down, into tomorrow).
    struct Stroke: Equatable {
        var level: Int
        var left: CGPoint, right: CGPoint
        var leftTangent: CGVector, rightTangent: CGVector
        /// The printed stroke's weight where it arrives (points across it): the shader's ridge is
        /// lit over a tenth of a phase either side of its line, so a tenth of the local spacing.
        var leftWidth: Double = 1, rightWidth: Double = 1

        /// Its run below the fold: a cubic leaving each end along that end's own tangent.
        func curve(depth k: Double) -> (CGPoint, CGPoint, CGPoint, CGPoint) {
            (left, CGPoint(x: left.x + leftTangent.dx * k, y: left.y + leftTangent.dy * k),
             CGPoint(x: right.x + rightTangent.dx * k, y: right.y + rightTangent.dy * k), right)
        }
        var reach: Double { (right.x - left.x) * 0.36 }
        func points(_ n: Int = 48) -> [CGPoint] {
            let (a, b, c, d) = curve(depth: reach)
            return (0...n).map { i in
                let t = Double(i) / Double(n), u = 1 - t
                let w0 = u * u * u, w1 = 3 * u * u * t, w2 = 3 * u * t * t, w3 = t * t * t
                return CGPoint(x: w0 * a.x + w1 * b.x + w2 * c.x + w3 * d.x, y: w0 * a.y + w1 * b.y + w2 * c.y + w3 * d.y)
            }
        }
        var bottom: Double { Double(points().map(\.y).max() ?? left.y) }
    }

    /// The shader's ridge (`ridge(phase, 0.16)`) is lit to half strength a twentieth of a phase either
    /// side of its line: its visible weight is a tenth of the local spacing.
    static let ridgeWidth = 0.1

    /// How much brighter than its own foil a printed whorl stroke reads where it reaches 24:00 (sRGB
    /// luminance, 0…1; measured on the 23:25 capture: ≈ 12/255 over the evening foil). The carried
    /// stroke keeps that contrast over tomorrow's darker foil.
    static let arrivingContrast = 12.0 / 255

    /// Tomorrow's foil below the fold.
    static let nightFoil = (r: 0.052, g: 0.042, b: 0.084)

    /// The carried stroke's opacity at arc length `s` along a run of total length `total`: the arriving
    /// contrast at each end (24:00), losing it over the distance the stroke travels, gone where its
    /// two halves meet.
    static func carryOpacity(at s: Double, of total: Double, base: Double) -> Double {
        guard total > 0 else { return 0 }
        let fromEnd = min(s, total - s) / (total / 2)        // 0 at either end, 1 at the bottom
        let t = min(max(fromEnd, 0), 1)
        return base * (1 - t) * (1 - t)
    }

    /// Strokes closer than this (points) at the fold print as a fine grain, not as strokes to follow.
    static let strokeSpacing = 2.5

    /// The impression's strokes that reach the fold, found on the printed field itself: every whole
    /// phase crossed along 24:00 inside the whorl, paired with the same phase on its other side.
    var strokes: [Stroke] {
        guard let c = dent, dentRadius > 0 else { return [] }
        let y = top
        let span = dentRadius * 8 + hypot(dentSkid.dx, dentSkid.dy) * 2
        let step = 0.25
        var crossings: [Int: [(x: Double, t: CGVector, w: Double)]] = [:]
        var x = c.x - span
        var prev = phase(at: CGPoint(x: x, y: y))
        while x < c.x + span {
            let nx = x + step
            let ph = phase(at: CGPoint(x: nx, y: y))
            let lo = min(prev, ph), hi = max(prev, ph)
            var k = Int(ceil(lo))
            while Double(k) <= hi, hi > lo {
                let f = (Double(k) - prev) / (ph - prev)
                let cx = x + f * step
                let h = 0.05
                let gx = (phase(at: CGPoint(x: cx + h, y: y)) - phase(at: CGPoint(x: cx - h, y: y))) / (2 * h)
                let gy = (phase(at: CGPoint(x: cx, y: y + h)) - phase(at: CGPoint(x: cx, y: y - h))) / (2 * h)
                let g = hypot(gx, gy)
                // Only strokes printed apart (and inside the whorl, not the 24:00 rule itself).
                if g > 0, 1 / g >= Self.strokeSpacing, k != 144 {
                    var t = CGVector(dx: -gy / g, dy: gx / g)
                    if t.dy < 0 { t = CGVector(dx: -t.dx, dy: -t.dy) }
                    crossings[k, default: []].append((cx, t, Self.ridgeWidth / g))
                }
                k += 1
            }
            prev = ph; x = nx
        }
        return crossings.compactMap { k, list -> Stroke? in
            guard list.count >= 2, let l = list.min(by: { $0.x < $1.x }), let r = list.max(by: { $0.x < $1.x }),
                  r.x - l.x > 1 else { return nil }
            return Stroke(level: k, left: CGPoint(x: l.x, y: y), right: CGPoint(x: r.x, y: y), leftTangent: l.t, rightTangent: r.t,
                          leftWidth: l.w, rightWidth: r.w)
        }.sorted { ($0.right.x - $0.left.x) < ($1.right.x - $1.left.x) }
    }

    /// The x-range a rule at `y` keeps clear for the strokes carried below the fold (nil: whole).
    func ringGap(at y: Double) -> ClosedRange<Double>? {
        guard let outer = strokes.last else { return nil }
        let pts = outer.points()
        var xs: [Double] = []
        for (a, b) in zip(pts, pts.dropFirst()) where (a.y - y) * (b.y - y) <= 0 && a.y != b.y {
            xs.append(a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x))
        }
        guard let lo = xs.min(), let hi = xs.max() else { return nil }
        return lo...hi
    }
}

/// Tomorrow's first hours, face-on and flat like the framed sheet: the same dark foil, a rule every
/// ten minutes, a stronger one each hour, and the midnight crease where it joins today.
struct FoilTomorrowFoil: View {
    let band: FoilTomorrowBand
    var body: some View {
        Canvas { ctx, size in
            let top = band.top
            guard top < size.height else { return }
            ctx.fill(Path(CGRect(x: 0, y: top, width: size.width, height: size.height - top)),
                     with: .color(Color(.sRGB, red: 0.052, green: 0.042, blue: 0.084)))   // the framed sheet's own night foil
            // The crease: a lit lip over a shadow, as the fold catches the low light.
            ctx.fill(Path(CGRect(x: 0, y: top - 0.5, width: size.width, height: 0.8)), with: .color(Color(red: 0.35, green: 0.32, blue: 0.42).opacity(0.35)))
            let rule = Color(red: 0.55, green: 0.52, blue: 0.47)
            var m = 10.0
            while top + m * band.pointsPerMinute < size.height {
                let y = top + m * band.pointsPerMinute
                let hour = m.truncatingRemainder(dividingBy: 60) == 0
                let h = hour ? 0.9 : 0.6, o = hour ? 0.22 : 0.12
                // A rule stops where the held impression's rings run on past the fold.
                if let gap = band.ringGap(at: y) {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: max(gap.lowerBound, 0), height: h)), with: .color(rule.opacity(o)))
                    ctx.fill(Path(CGRect(x: gap.upperBound, y: y, width: max(size.width - gap.upperBound, 0), height: h)), with: .color(rule.opacity(o)))
                } else {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: h)), with: .color(rule.opacity(o)))
                }
                m += 10
            }
            // The impression's own strokes carried across the fold: each leaves 24:00 where it arrives,
            // along the direction it arrives with, at its weight and contrast there, and loses that
            // contrast over the distance it travels into tomorrow's sparse rules.
            let strokes = band.strokes
            if !strokes.isEmpty {
                ctx.drawLayer { layer in
                    layer.clip(to: Path(CGRect(x: 0, y: top, width: size.width, height: size.height - top)))
                    let warm = (r: 0.86, g: 0.78, b: 0.62)
                    let lum = { (c: (r: Double, g: Double, b: Double)) in 0.3 * c.r + 0.6 * c.g + 0.1 * c.b }
                    // The opacity that lifts the night foil by the arriving contrast.
                    let base = min(FoilTomorrowBand.arrivingContrast / max(lum(warm) - lum(FoilTomorrowBand.nightFoil), 0.01), 1)
                    for s in strokes {
                        let pts = s.points(64)
                        var lengths: [Double] = [0]
                        for (a, b) in zip(pts, pts.dropFirst()) { lengths.append(lengths.last! + Double(hypot(b.x - a.x, b.y - a.y))) }
                        let total = lengths.last!
                        for i in 1..<pts.count {
                            let mid = (lengths[i - 1] + lengths[i]) / 2
                            let o = FoilTomorrowBand.carryOpacity(at: mid, of: total, base: base)
                            guard o > 0.002 else { continue }
                            let f = mid / max(total, 1e-6)
                            let w = s.leftWidth + (s.rightWidth - s.leftWidth) * f
                            var seg = Path()
                            seg.move(to: pts[i - 1]); seg.addLine(to: pts[i])
                            layer.stroke(seg, with: .color(Color(red: warm.r, green: warm.g, blue: warm.b).opacity(o)),
                                         style: StrokeStyle(lineWidth: w, lineCap: .butt))
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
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
    /// When the morning was finished (as persisted at its last target).
    var at: Date? = nil
}

/// Finishing: the last layer slips free; today falls flat, the next day stays held.
struct FoilFinishView: View {
    let finish: FoilFinish
    /// What the phone holds of the check (nil: no check intended): its time only once accepted.
    var checkLine: String? = nil
    /// What touching the check line does when it reports a problem (nil: it is only read).
    var checkAction: FinishReceipt.CheckAction? = nil
    /// The frozen beat in a held debug scene (nil when live).
    var heldBeat: Double?
    /// The framed next impression's radius, so the check line sits below its geometry.
    var nextRadius: Double?
    /// Where the framed next impression settled on the glass (nil: nothing held).
    var nextY: Double?
    /// Past a late-night impression, where the 24:00 fold lands on the glass.
    var tomorrow: FoilTomorrowBand?
    let onDone: () -> Void
    @State private var shown = false

    var body: some View {
        ZStack {
            if let tomorrow { FoilTomorrowFoil(band: tomorrow).ignoresSafeArea() }
            inscriptions
        }
        .opacity(shown ? 1 : 0)
        .contentShape(.rect)
        .onTapGesture(perform: onDone)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .task {
            // Nothing over the centre while the faces are in contact: the words come after the beat.
            if let beat = heldBeat {
                if beat >= FoilPrintState.contactEnds { shown = true }
            } else {
                withAnimation(.easeOut(duration: 0.6).delay(FoilPrintState.contactEnds + 0.5)) { shown = true }
            }
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled, !DebugScene.is("finale"), heldBeat == nil else { return }
            onDone()
        }
    }

    private var inscriptions: some View {
        GeometryReader { geo in
            let h = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            // Below the settled geometry: the framed next impression's lower lip, then a clear gap.
            // Below the dent wherever it settled (clear of its lower lip), never under the headline.
            let dentY = nextY ?? h * FoilPrintState.framedAt
            let checkY = max(dentY + (nextRadius ?? 20) * 1.6 + 30, 150) - geo.safeAreaInsets.top
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 12) {
                    // A real morning needs no headline: the meeting of the two surfaces already said it.
                    if let headline {
                        Text(headline)
                            .font(.foil(34, .light))
                            .engraved()
                    }
                    if let flat = flatLine {
                        Text(flat).font(.foil(17)).engraved(FoilInk.boneDim)
                    }
                    if finish.escaped {
                        Text("A straight cut is pressed into its history.").font(.foil(14)).engraved(FoilInk.boneDim)
                    }
                }
                // Clear of the held dent: under it when the dent settled high on the glass.
                .padding(.top, dentY < h * 0.32 ? checkY + 44 + geo.safeAreaInsets.top : 24)
                if finish.check != nil, let checkLine {
                    // A fine line, under the impression it refers to. When it reports a problem,
                    // touching it is the action it names (arm again, or Settings), not the dismissal.
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Rectangle().fill(FoilInk.bone.opacity(0.5)).frame(width: 40, height: 0.6)
                        Text(checkLine).font(.foilMono(14)).engraved(checkAction == nil ? FoilInk.bone : FoilInk.amber)
                            .lineLimit(2).minimumScaleFactor(0.75).lineSpacing(4)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .highPriorityGesture(TapGesture().onEnded { Self.perform(checkAction) }, including: checkAction == nil ? .none : .all)
                    .accessibilityAddTraits(checkAction == nil ? [] : .isButton)
                    .offset(y: checkY)
                }
                Text("Touch to put the sheet down").font(.foil(11)).engraved(FoilInk.boneFaint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 24)
            }
            .padding(.horizontal, 28)
        }
    }

    private static func perform(_ action: FinishReceipt.CheckAction?) {
        switch action {
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        case .armAgain:
            Task { await AlarmScheduler.sync() }
        case nil: break
        }
    }

    private var headline: String? {
        if finish.preview { return "The chain works." }
        if finish.test { return "Proof impression taken." }
        if finish.escaped { return "Stopped after \(finish.ringAt.map { WakeRecord.duration((finish.at ?? Date()).timeIntervalSince($0)) } ?? "—")." }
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
    /// The check's own occurrence and attempt (nil: a preview or debug check).
    var morning: MorningKey? = nil
    /// Receives where the confirming touch landed (global points) and its path, for the paired print.
    let onConfirm: (CGPoint, TouchPrint?) -> Void
    @Environment(AlarmStore.self) private var store
    @State private var pressed = false
    @State private var samples: [TouchPrint.Sample] = []
    @State private var touchStart: Date?

    /// The deadline of the check on screen, read from its own occurrence and attempt, never from
    /// whatever the alarm's current session has become (a restarted attempt after the check lapsed).
    /// A check no longer stored is closed.
    static func deadline(morning: MorningKey?, configID: UUID?, state: PersistedState, now: Date) -> Date {
        if let morning {
            guard let s = state.session(morning), s.phase == .check, !s.completed else { return .distantPast }
            return s.confirmBy
        }
        return configID.flatMap { state.sessions[$0] }?.confirmBy ?? now.addingTimeInterval(WakePlanner.checkWindow)
    }

    var body: some View {
        let deadline = Self.deadline(morning: morning, configID: configID, state: store.state, now: Date())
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
                        Button { AlarmScheduler.leaveLapsedCheck(morning) } label: {
                            Text("Open mission one").font(.foil(15, .semibold)).foregroundStyle(FoilInk.amber).foilHitSlop(12)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 10)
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
                if !isOpen, !DebugScene.active { AlarmScheduler.leaveLapsedCheck(morning) }
            }
            .onAppear {
                // Shown after its deadline (or its morning already replaced): to mission one of its
                // own restarted attempt, or the cover goes if that morning has ended. Once.
                if !open, !DebugScene.active { AlarmScheduler.leaveLapsedCheck(morning) }
            }
        }
    }
}

// MARK: Emergency stop

/// A separate lower edge, exposed throughout the active morning: pin it for 30
/// uninterrupted seconds to silence the morning. An early lift resets it.
struct FoilEmergencyStrip: View {
    let configID: UUID?
    /// The occurrence and attempt it stops (nil: the alarm's open morning).
    var morning: MorningKey? = nil
    var compact = false
    var onStop: (() -> Void)? = nil

    static let duration: Double = 30
    /// The hold, bound to the morning it began on: a change of target resets it.
    @State private var hold = FoilStopHold()
    private var start: Date? { hold.start }
    private var stopped: Bool { hold.stopped }
    @State private var thumb: CGPoint = .zero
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
                hold.press(at: Date())
            }
            .onEnded { _ in hold.lift() })
        .onChange(of: phase) { _, p in if p != .active { hold.lift() } }
        // Another morning took the strip: whatever was held belonged to the old one.
        .onChange(of: morning, initial: true) { _, key in hold.retarget(key) }
        .onAppear {
            if DebugScene.is("foil-emergency"), !compact { hold.retarget(morning); hold.press(at: Date().addingTimeInterval(-12)); thumb = CGPoint(x: 200, y: 0) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Emergency stop")
        .accessibilityHint("Double-tap and keep holding for 30 seconds to silence this morning. Lifting early resets it.")
        .accessibilityAddTraits(.allowsDirectInteraction)
    }

    private func stop() {
        // The morning this hold began on, never one that took the strip meanwhile.
        guard let target = hold.fire() else { return }
        if let onStop {
            onStop()
        } else {
            Task { await AlarmScheduler.completeMission(configID: target?.configID ?? configID, morning: target, escaped: true) }
        }
    }
}

/// The emergency strip's 30-second hold, bound to one morning (occurrence and attempt). Each new
/// hold binds to the strip's current target; a change of target resets it (a hold in progress is
/// dropped, a spent one is re-armed), so the next morning's stop is never inert and never
/// inherits part of another's hold.
struct FoilStopHold: Equatable {
    /// The strip's current target.
    private(set) var target: MorningKey?
    /// The morning the hold in progress began on.
    private(set) var heldFor: MorningKey?
    private(set) var start: Date?
    private(set) var stopped = false

    mutating func retarget(_ key: MorningKey?) {
        guard key != target else { return }
        target = key
        heldFor = nil
        start = nil
        stopped = false
    }

    mutating func press(at now: Date) {
        guard start == nil, !stopped else { return }
        start = now
        heldFor = target
    }

    mutating func lift() {
        guard !stopped else { return }
        start = nil
        heldFor = nil
    }

    func elapsed(at now: Date) -> TimeInterval { start.map { now.timeIntervalSince($0) } ?? 0 }

    /// Held through: spent, returning the morning it stops (nil if there was no hold).
    mutating func fire() -> MorningKey?? {
        guard start != nil, !stopped else { return nil }
        stopped = true
        start = nil
        return .some(heldFor)
    }
}
