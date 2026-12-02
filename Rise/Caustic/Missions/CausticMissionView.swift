import SwiftUI

/// The live mission state inside the chamber (§4 Live Ringing State, §5).
///
/// You land directly inside the ignited Mission Beam: the Ember Fuse burns
/// across the top titanium bevel towards the next backup, the 4-crystal
/// Mission Spine sits beneath it, the current Mission Artifact owns the centre
/// of the viewport, and the iron Shutter Seal waits quietly in the lower-right
/// bezel. Strictly dark-adapted: #000, candle-amber, parchment-ivory, ember.
struct CausticMissionView: View {
    let pending: PendingMission
    let scene: CausticScene
    @Environment(AlarmStore.self) private var store

    @State private var stepIndex: Int
    @State private var finale: CausticFinale.Outcome?
    @State private var shutter = 0.0         // 0…1 louvers closed
    @State private var shutterHeld = false
    @State private var stepFlash = 0
    @State private var aligned: Set<Int> = []

    init(pending: PendingMission, scene: CausticScene) {
        self.pending = pending
        self.scene = scene
        _stepIndex = State(initialValue: min(pending.startAt, max(pending.steps.count - 1, 0)))
    }

    private var config: AlarmConfig? { pending.configID.flatMap(store.config(id:)) }
    private var session: WakeSession? {
        guard !pending.preview, let id = pending.configID, let s = store.session(for: id), s.isActive(at: .now) else { return nil }
        return s
    }
    private var step: MissionStep { pending.steps.indices.contains(stepIndex) ? pending.steps[stepIndex] : MissionStep(kind: .none) }
    /// No missions configured: the beam runs to a single dawn-gate slide.
    private var dawnGateOnly: Bool { !pending.isCheck && (config?.missions.isEmpty ?? false) }

    var body: some View {
        ZStack {
            // Dark-adapted veil over the chamber: the beam owns the light.
            Color.black.opacity(0.62)
            if let finale {
                CausticFinale(outcome: finale) { close() }
                    .transition(.opacity)
            } else if pending.isCheck {
                CausticWakeIris(session: store.session(for: pending.configID ?? UUID()), onOpen: { solved(escaped: false) })
            } else {
                missionLayer
            }
            if finale == nil, !pending.preview, !pending.isCheck {
                CausticEmergencyShutter(progress: $shutter, held: $shutterHeld) { solved(escaped: true) }
            }
        }
        .animation(.easeInOut(duration: 0.5), value: finale != nil)
        .onAppear {
            if DebugScene.is("finale") || DebugScene.is("caustic-finale") { solved(escaped: false) }
            if DebugScene.is("caustic-finale-check") { solved(escaped: false) }
            if DebugScene.is("finale-escaped") { solved(escaped: true) }
        }
        .simultaneousGesture(MagnifyGesture().onEnded { v in
            // Pinch out of the beam: back to the chamber (backups keep coming;
            // the ringing prism waits in Ignition Override).
            if v.magnification < 0.7, finale == nil, !shutterHeld { store.pendingMission = nil }
        })
    }

    private var missionLayer: some View {
        VStack(spacing: 0) {
            CausticEmberFuse(session: session, isCheck: false, preview: pending.preview, label: config?.displayLabel ?? "TEST")
            CausticMissionSpine(count: dawnGateOnly ? 0 : pending.steps.count, current: stepIndex, aligned: aligned)
                .padding(.top, 10)
            Text(dawnGateOnly ? "SLIDE THE DAWN GATE OPEN" : CausticSpec(step).directive)
                .font(CausticType.engraved(9.5))
                .tracking(1.5)
                .projectedLight(CausticPalette.ivory.opacity(0.85), bloom: 3)
                .padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
            ZStack {
                CausticBeam(intensity: 0.45)
                artifact
                    .id(stepIndex)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.92)), removal: .opacity.combined(with: .offset(x: 120))))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Spacer(minLength: 64)
        }
        .padding(.top, 58)
        .animation(.easeInOut(duration: 0.45), value: stepIndex)
    }

    @ViewBuilder
    private var artifact: some View {
        let spec = CausticSpec(step)
        if dawnGateOnly {
            CausticDawnGate(onOpen: stepSolved)
        } else {
            switch step.kind {
            case .math: CausticMathPrism(spec: spec, onComplete: stepSolved)
            case .shake: CausticPhosphorAmpoule(spec: spec, onComplete: stepSolved)
            case .memory: CausticMirrorLattice(spec: spec, onComplete: stepSolved)
            case .typing: CausticEngravingBench(spec: spec, phrase: CausticPhrases.phrase(for: spec, custom: config.flatMap { CausticExtras.get($0.id).phrase }), onComplete: stepSolved)
            case .walk: CausticHorizonCorridor(spec: spec, onComplete: stepSolved)
            case .order: CausticFocalConstellation(spec: spec, onComplete: stepSolved)
            case .photo: CausticObscuraMatch(spec: spec, photoID: config?.photoID, onComplete: stepSolved)
            case .scan: CausticDiffractionScan(spec: spec, codes: config.map { CausticExtras.codes(for: $0, spec: spec) } ?? [], onComplete: stepSolved)
            case .none: CausticThermalCapacitor(spec: spec, onComplete: stepSolved)
            }
        }
    }

    // MARK: Flow (same contract as the shared MissionView)

    private func stepSolved() {
        guard finale == nil else { return }
        aligned.insert(stepIndex)
        CausticHaptics.shared.crystalSwell()
        if stepIndex + 1 < pending.steps.count, !dawnGateOnly {
            stepIndex += 1
            if !pending.preview { AlarmScheduler.missionStepDone(configID: pending.configID, completed: stepIndex) }
            AccessibilityNotification.Announcement("Aligned. Mission \(stepIndex + 1) of \(pending.steps.count)").post()
        } else {
            solved(escaped: false)
        }
    }

    private func solved(escaped: Bool) {
        guard finale == nil else { return }
        let now = Date()
        let s = session ?? store.session(for: pending.configID ?? UUID())
        let check: Date? = {
            guard !escaped, !pending.isCheck, !pending.preview, let config, config.wakeCheckMinutes > 0,
                  s?.phase == .mission || DebugScene.is("caustic-finale-check") else { return nil }
            return now.addingTimeInterval(TimeInterval(config.wakeCheckMinutes * 60))
        }()
        finale = CausticFinale.Outcome(
            steps: dawnGateOnly ? 0 : pending.steps.count,
            ringAt: s?.occurrence ?? now.addingTimeInterval(-131),
            doneAt: now,
            backups: s?.totalRung(at: now) ?? 0,
            check: check,
            wasCheck: pending.isCheck,
            escaped: escaped,
            preview: pending.preview,
            next: config.flatMap { WakePlanner.nextOccurrence(of: $0, after: now) })
        if !pending.preview {
            Task { await AlarmScheduler.completeMission(configID: pending.configID, clearPending: false, escaped: escaped) }
        }
    }

    private func close() {
        store.pendingMission = nil
    }
}

/// The razor-thin burning Ember Fuse across the top titanium bevel, counting
/// down visually and numerically to the next backup, with a soft warning swell
/// in the final 10 s, plus the breathing deep-amber echo wash from the mirror lip.
struct CausticEmberFuse: View {
    let session: WakeSession?
    let isCheck: Bool
    var preview = false
    var label: String

    var body: some View {
        if let session, let next = session.nextBackup(after: .now) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let now = context.date
                let window = isCheck ? WakePlanner.checkWindow : max(session.interval, WakePlanner.missionGrace)
                let left = CausticFuse.remaining(session: session, now: now, window: window)
                let secs = next.timeIntervalSince(now)
                ZStack(alignment: .top) {
                    // Echo wash breathing down from the top mirror lip, synced to the interval.
                    let phase = (now.timeIntervalSince(session.backupsStart).truncatingRemainder(dividingBy: max(session.interval, 1))) / max(session.interval, 1)
                    LinearGradient(colors: [CausticPalette.candle.opacity(0.10 + 0.10 * (0.5 + 0.5 * cos(phase * 2 * .pi))), .clear],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 220)
                        .animation(.linear(duration: 1), value: phase)
                    VStack(spacing: 6) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(CausticPalette.ironEdge).frame(height: 1)
                                Capsule().fill(CausticPalette.candle)
                                    .frame(width: max(2, geo.size.width * left), height: 1.6)
                                    .shadow(color: CausticPalette.ember, radius: 3)
                                    .animation(.linear(duration: 1), value: left)
                                // The burning head.
                                Circle().fill(CausticPalette.ivory).frame(width: 4, height: 4)
                                    .shadow(color: CausticPalette.candle, radius: 5)
                                    .offset(x: max(0, geo.size.width * left - 2))
                                    .animation(.linear(duration: 1), value: left)
                            }
                        }
                        .frame(height: 6)
                        Text(CausticFuse.readout(session: session, now: now) ?? "")
                            .font(CausticType.readout(10.5, weight: .medium))
                            .projectedLight(secs < 10 ? CausticPalette.ember : CausticPalette.candle, bloom: 3)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 28)
                }
                .onChange(of: Int(secs)) { _, s in
                    if s <= 10, s > 0 { CausticHaptics.shared.warningSwell() }
                }
            }
            .frame(height: 30, alignment: .top)
            .accessibilityElement(children: .combine)
        } else {
            Text(preview ? "PRACTICE · NOTHING WILL BE CANCELLED" : label.uppercased())
                .font(CausticType.engraved(8))
                .projectedLight(CausticPalette.brass, bloom: 2)
                .frame(height: 30)
        }
    }
}

/// ◆ ◇ ◇ ◇ — exact chain progress as four small crystals.
struct CausticMissionSpine: View {
    let count: Int
    let current: Int
    let aligned: Set<Int>

    var body: some View {
        HStack(spacing: 18) {
            ForEach(0..<max(count, 0), id: \.self) { i in
                let done = i < current || aligned.contains(i)
                CausticDiamond()
                    .fill(done ? CausticPalette.candle : i == current ? CausticPalette.candle.opacity(0.25) : .clear)
                    .overlay(CausticDiamond().stroke(i == current || done ? CausticPalette.candle : CausticPalette.brass.opacity(0.6), lineWidth: 1))
                    .frame(width: 11, height: 15)
                    .shadow(color: done ? CausticPalette.candle : .clear, radius: 4)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(count == 0 ? "No missions" : "Mission \(min(current + 1, count)) of \(count)")
    }
}

struct CausticDiamond: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.midY)); p.closeSubpath()
        return p
    }
}

/// The amber beam running left-to-right through the mission artifact.
struct CausticBeam: View {
    var intensity: Double
    var body: some View {
        ZStack {
            Rectangle().fill(CausticPalette.candle.opacity(0.10 * intensity)).frame(height: 30).blur(radius: 14)
            Rectangle().fill(CausticPalette.candle.opacity(0.75 * intensity)).frame(height: 1.2)
                .shadow(color: CausticPalette.candle, radius: 4)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Zero missions: one heavy dawn-gate slide across the beam.
struct CausticDawnGate: View {
    let onOpen: () -> Void
    @State private var offset: CGFloat = 0
    @State private var open = false

    var body: some View {
        GeometryReader { geo in
            let travel = geo.size.width - 120
            ZStack(alignment: .leading) {
                Capsule().fill(CausticPalette.iron).frame(height: 84)
                    .overlay(Capsule().strokeBorder(CausticPalette.ironEdge, lineWidth: 2))
                CausticBeam(intensity: Double(offset / max(travel, 1)) * 2).padding(.leading, offset + 60)
                RoundedRectangle(cornerRadius: 6)
                    .fill(LinearGradient(colors: [CausticPalette.brassLit, CausticPalette.brass], startPoint: .top, endPoint: .bottom))
                    .frame(width: 70, height: 76)
                    .overlay(Text("DAWN").font(CausticType.engraved(8)).foregroundStyle(Color.black.opacity(0.7)))
                    .offset(x: offset + 4)
                    .gesture(DragGesture().onChanged { v in
                        guard !open else { return }
                        offset = max(0, min(travel, v.translation.width))
                    }.onEnded { _ in
                        if offset > travel * 0.9 { open = true; withAnimation(.easeOut(duration: 0.2)) { offset = travel }; onOpen() }
                        else { withAnimation(.spring(response: 0.3, dampingFraction: 1)) { offset = 0 }; CausticHaptics.shared.dullThud() }
                    })
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 24)
        .frame(height: 120)
        .accessibilityElement()
        .accessibilityLabel("Dawn gate")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen() }
    }
}
