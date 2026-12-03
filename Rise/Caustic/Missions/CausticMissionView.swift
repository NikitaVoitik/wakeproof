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

    /// The alarm as this morning rang (held until it is finished or stopped, whatever is edited
    /// meanwhile); a test uses the alarm frozen when it was set.
    private var config: AlarmConfig? {
        if pending.isTest { return FoilTestChain.snapshot(id: pending.testID) }
        guard let id = pending.configID else { return nil }
        return session?.held ?? store.config(id: id)
    }
    /// The occurrence and attempt this screen was opened for (ringing, or spent and silent).
    private var session: WakeSession? {
        guard !pending.isPractice, let id = pending.configID else { return nil }
        if let key = pending.morning { return store.state.morning(key, at: .now) }
        return store.state.morning(for: id, at: .now)
    }
    private var step: MissionStep { pending.steps.indices.contains(stepIndex) ? pending.steps[stepIndex] : MissionStep(kind: .none) }
    /// No missions configured: the beam runs to a single dawn-gate slide.
    private var dawnGateOnly: Bool { !pending.isCheck && (config?.missions.isEmpty ?? false) }

    var body: some View {
        ZStack {
            // No veil: the chamber itself has already gone to zero-nit obsidian
            // behind an active morning (missionT → 1 blacks the floor and fades
            // every prism, string, Now-Line and graduation to opacity 0; only the
            // bevel walls remain). This layer just keeps touches off the chamber.
            Color.clear.contentShape(Rectangle())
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
            CausticEmberFuse(session: session, isCheck: false, preview: pending.preview,
                             label: pending.isTest ? "TEST RUN · \(config?.displayLabel ?? "ALARM")" : config?.displayLabel ?? "TEST")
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
            case .typing: CausticEngravingBench(spec: spec, phrase: CausticPhrases.phrase(for: spec, custom: config?.customPhrase), onComplete: stepSolved)
            case .walk: CausticHorizonCorridor(spec: spec, onComplete: stepSolved)
            case .order: CausticFocalConstellation(spec: spec, onComplete: stepSolved)
            case .photo: CausticObscuraMatch(spec: spec, photoID: config?.photoID, onComplete: stepSolved)
            case .scan: CausticDiffractionScan(spec: spec, codes: spec.scanAnyCode ? [] : config?.scanSequence ?? [], onComplete: stepSolved)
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
            // Bound to this screen's morning and layer: a double release advances once.
            if !pending.isPractice { AlarmScheduler.missionStepDone(configID: pending.configID, layer: stepIndex - 1, morning: pending.morning) }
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
            guard !escaped, !pending.isCheck, !pending.isPractice, let config, config.wakeCheckMinutes > 0,
                  s?.phase == .mission || DebugScene.is("caustic-finale-check") else { return nil }
            return now.addingTimeInterval(TimeInterval(config.wakeCheckMinutes * 60))
        }()
        finale = CausticFinale.Outcome(
            steps: dawnGateOnly ? 0 : pending.steps.count,
            ringAt: s?.occurrence ?? now.addingTimeInterval(-131),
            doneAt: now,
            backups: s?.firedBackups(at: now) ?? 0,
            check: check,
            wasCheck: pending.isCheck,
            escaped: escaped,
            preview: pending.isPractice,
            next: config.flatMap { WakePlanner.nextOccurrence(of: $0, after: now) })
        if pending.isTest {
            AlarmScheduler.finishTest(id: pending.testID, clearPending: false)
        } else if !pending.preview {
            Task { await AlarmScheduler.completeMission(configID: pending.configID, morning: pending.morning,
                                                        clearPending: false, escaped: escaped) }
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
                let window = isCheck ? WakePlanner.checkWindow : session.interval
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

/// Zero missions: the Dawn Gate. A machined obsidian-and-brass optical beam
/// shutter rides a recessed brass track over the dawn slit cut through a
/// stone bed. Drag its faceted brass-and-crystal gate prism along the track:
/// the shutter retracts into its housing and uncovers the refracted amber
/// beam pouring out of the slit behind it.
struct CausticDawnGate: View {
    let onOpen: () -> Void
    @State private var offset: CGFloat = 0
    @State private var open = false
    @State private var lastTick = 0

    private let bedH: CGFloat = 168
    private let slotH: CGFloat = 34
    private let prismW: CGFloat = 30

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let slot = CGRect(x: 34, y: (bedH - slotH) / 2, width: w - 68 - 30, height: slotH)
            let travel = slot.width - prismW
            let f = Double(offset / max(travel, 1))
            let gateX = slot.minX + offset
            ZStack(alignment: .topLeading) {
                // Honed basalt bed across the beam.
                CausticPart(kind: .box, shape: 10, bevel: 8, surface: .stone, base: CausticSurfaceMaterial.basalt, grain: 0.7, seed: 41)
                    .frame(width: w, height: bedH)
                // Refracted dawn light fanning out of the uncovered slit onto the stone.
                Canvas { ctx, size in
                    guard f > 0.002 else { return }
                    var g = ctx
                    g.addFilter(.blur(radius: 10))
                    let open = CGRect(x: slot.minX, y: slot.minY, width: gateX - slot.minX, height: slot.height)
                    for i in 0..<9 {
                        let k = Double(i) / 8 - 0.5
                        var fan = Path()
                        let x0 = open.minX + open.width * (0.1 + 0.8 * Double(i) / 8)
                        fan.move(to: CGPoint(x: x0 - 6, y: open.midY))
                        fan.addLine(to: CGPoint(x: x0 + 6, y: open.midY))
                        fan.addLine(to: CGPoint(x: x0 + 30 + k * 60, y: k < 0 ? 0 : size.height))
                        fan.addLine(to: CGPoint(x: x0 - 30 + k * 60, y: k < 0 ? 0 : size.height))
                        fan.closeSubpath()
                        g.fill(fan, with: .color(CausticPalette.candle.opacity(0.10 * f)))
                    }
                    g.fill(Path(open.insetBy(dx: -6, dy: -14)), with: .color(CausticPalette.candle.opacity(0.35 * f)))
                }
                .frame(width: w, height: bedH)
                .allowsHitTesting(false)
                // The dawn slit cut through the stone (a dark recess with a faint leak).
                CausticPart(kind: .box, shape: 3, bevel: 5, recessed: true, surface: .stone, base: Color(hex: 0x0F0E0D), grain: 0.5, seed: 42, shadow: 6)
                    .frame(width: slot.width + 10, height: slot.height + 14)
                    .position(x: slot.midX, y: slot.midY)
                // The beam inside the uncovered part of the slit.
                ZStack(alignment: .leading) {
                    LinearGradient(colors: [CausticPalette.candle.opacity(0.55), CausticPalette.gold.opacity(0.9), CausticPalette.candle.opacity(0.55)],
                                   startPoint: .top, endPoint: .bottom)
                    Rectangle().fill(CausticSurfaceMaterial.moltenGold).frame(height: 3).blur(radius: 1)
                }
                .frame(width: max(0, gateX - slot.minX + 4), height: slot.height - 6)
                .opacity(0.25 + 0.75 * min(1, f * 3))
                .position(x: slot.minX + (gateX - slot.minX + 4) / 2, y: slot.midY)
                // Recessed brass track rails above and below the slit.
                ForEach([slot.minY - 9, slot.maxY + 9], id: \.self) { y in
                    CausticPart(kind: .box, shape: 2, bevel: 2.5, recessed: true, surface: .brushed, base: CausticSurfaceMaterial.brassDark,
                                tint: CausticSurfaceMaterial.brassSpec, grain: 0.6, seed: y, shadow: 2, specular: 0.8)
                        .frame(width: slot.width + 26, height: 8)
                        .position(x: slot.midX + 10, y: y)
                }
                // The obsidian shutter blade, retracting into its brass housing on the right.
                CausticPart(kind: .box, shape: 2, bevel: 4, surface: .glass, base: CausticSurfaceMaterial.obsidian, tint: CausticSurfaceMaterial.glassSheen, seed: 43, specular: 0.9)
                    .frame(width: max(0, slot.maxX - gateX), height: slot.height - 2)
                    .position(x: gateX + (slot.maxX - gateX) / 2, y: slot.midY)
                housing(slot: slot, w: w)
                gatePrism(lit: f)
                    .frame(width: prismW + 14, height: slotH + 40)
                    .position(x: gateX + prismW / 2, y: slot.midY)
                    .overlay(alignment: .topLeading) {
                        // Trapped dawn: before the gate moves, a thin concentrated hairline of
                        // candle-amber leaks along the seam at the closed prism's left edge.
                        dawnLeak(height: slot.height - 4)
                            .position(x: gateX - 5, y: slot.midY)
                            .opacity(1 - min(1, f * 4))
                            .allowsHitTesting(false)
                    }
                    // Global space: the prism moves under the finger, so local translation would feed back.
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { v in
                            guard !open else { return }
                            offset = max(0, min(travel, v.translation.width))
                            // A fine escapement detent every 8 % of the track.
                            let k = Int(offset / travel * 12)
                            if k != lastTick { lastTick = k; CausticHaptics.shared.microTick() }
                        }
                        .onEnded { _ in
                            if offset > travel * 0.9 {
                                open = true
                                withAnimation(.easeOut(duration: 0.2)) { offset = travel }
                                onOpen()
                            } else {
                                withAnimation(.spring(response: 0.3, dampingFraction: 1)) { offset = 0 }
                                lastTick = 0
                                CausticHaptics.shared.dullThud()
                            }
                        })
                Text("DAWN")
                    .font(CausticType.engraved(7.5)).tracking(2)
                    .causticEtched(CausticPalette.brass.opacity(0.8), depth: 0.6)
                    .position(x: slot.maxX - 30, y: slot.maxY + 30)
                    .allowsHitTesting(false)
            }
            .frame(width: w, height: bedH)
        }
        .frame(height: bedH)
        .padding(.horizontal, 20)
        .accessibilityElement()
        .accessibilityLabel("Dawn gate")
        .accessibilityHint("Slide the gate prism to the right to open the dawn beam")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen() }
    }

    /// The hairline of warm light escaping past the closed gate prism.
    private func dawnLeak(height: CGFloat) -> some View {
        ZStack {
            // Soft spill on the stone and brass either side of the seam.
            Capsule().fill(CausticPalette.candle.opacity(0.5))
                .frame(width: 8, height: height + 10)
                .blur(radius: 5)
            // Concentrated glow hugging the seam.
            Capsule().fill(CausticPalette.candle.opacity(0.9))
                .frame(width: 2.4, height: height)
                .blur(radius: 1.4)
            // The hot core: a single hairline, brightest at the slit's centre line.
            Capsule().fill(LinearGradient(colors: [CausticSurfaceMaterial.moltenGold.opacity(0.25), CausticSurfaceMaterial.moltenGold,
                                                   CausticSurfaceMaterial.moltenGold.opacity(0.25)],
                                          startPoint: .top, endPoint: .bottom))
                .frame(width: 0.9, height: height - 4)
        }
        .blendMode(.plusLighter)
        .accessibilityHidden(true)
    }

    /// The brass housing the shutter blade retracts into.
    private func housing(slot: CGRect, w: CGFloat) -> some View {
        CausticPart(kind: .box, shape: 5, bevel: 6, surface: .brushed, base: CausticSurfaceMaterial.brassBody, tint: CausticSurfaceMaterial.brassSpec,
                    grain: 0.6, knurl: 0, seed: 44, specular: 1.0)
            .frame(width: 34, height: slot.height + 34)
            .position(x: slot.maxX + 14, y: slot.midY)
            .shadow(color: .black.opacity(0.8), radius: 5, x: -2, y: 3)
    }

    /// The faceted gate prism: a brass carriage holding a cut crystal that
    /// catches more of the beam the further the gate is opened.
    private func gatePrism(lit: Double) -> some View {
        ZStack {
            CausticPart(kind: .box, shape: 4, bevel: 5, surface: .brushed, base: CausticSurfaceMaterial.brassBody, tint: CausticSurfaceMaterial.brassSpec,
                        grain: 0.7, knurl: 7, seed: 45, specular: 1.1)
                .frame(width: prismW + 10, height: slotH + 40)
            CausticFacetCrystal(lit: 0.25 + 0.75 * lit, gold: lit > 0.85)
                .frame(width: prismW - 6, height: slotH + 8)
        }
        .shadow(color: .black.opacity(0.85), radius: 6, x: 2, y: 4)
        .contentShape(Rectangle().inset(by: -14))
    }
}
