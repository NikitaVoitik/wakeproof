import AlarmKit
import SwiftUI

/// Rise as The Caustic Chamber: the iPhone glass is an anti-reflective viewport
/// into a recessed obsidian optical chamber. One continuous scene; the camera
/// is the only navigation.
struct CausticChamberView: View {
    @Environment(AlarmStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var scene = CausticScene(store: AlarmStore.shared)
    @State private var motion = CausticMotion.shared
    @State private var authorization: CausticAuthorization = CausticChamberView.initialAuthorization()
    @State private var phraseDraft = ""
    @State private var didApplyDebug = false

    static func initialAuthorization() -> CausticAuthorization {
        if DebugScene.fakeAuthorized { return .authorized }
        if DebugScene.fakeUndetermined { return .undetermined }
        switch AlarmScheduler.authorization {
        case .authorized: return .authorized
        case .denied: return .denied
        default: return .undetermined
        }
    }

    var body: some View {
        let _ = scene.frame
        TimelineView(.everyMinute) { timeline in
            let now = Date()
            let layout = CausticLayout(scene: scene, tilt: motion.tilt, now: now)
            ZStack {
                Color.black
                    // Measured inside the full-bleed stack: the chamber spans the whole glass.
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        scene.size = size
                        scene.animate()
                    }
                if scene.archiveT.value > 0.001 { archiveWell(layout, now: now) }
                doors(layout, now: now)
                instruments(layout)
                if let pending = store.pendingMission {
                    CausticMissionView(pending: pending, scene: scene)
                        .transition(.identity)
                }
            }
            .onChange(of: timeline.date) { _, _ in scene.animate() }
        }
        .ignoresSafeArea()
        .background(Color.black)
        .preferredColorScheme(.dark)
        .statusBarHidden(store.pendingMission != nil)
        .persistentSystemOverlays(store.pendingMission != nil ? .hidden : .automatic)
        .onAppear(perform: appear)
        .onDisappear { motion.stop() }
        .onChange(of: store.pendingMission?.id) { _, id in
            // The camera plunges into (or rises out of) the live mission beam.
            scene.missionT.target = id == nil ? 0 : 1
            scene.animate()
        }
        .task {
            for await state in AlarmManager.shared.authorizationUpdates {
                if DebugScene.fakeAuthorized || DebugScene.fakeUndetermined { continue }
                authorization = state == .authorized ? .authorized : state == .denied ? .denied : .undetermined
                if state == .authorized { await AlarmScheduler.sync() }
            }
        }
    }

    // MARK: Layers

    /// The floor and everything standing on it. While the Archive Well opens the
    /// floor parts down its centreline like dual precision shutter doors.
    @ViewBuilder
    private func doors(_ layout: CausticLayout, now: Date) -> some View {
        let open = scene.shutterDoors.value
        if open < 0.001 {
            floorStack(layout, now: now)
                .contentShape(Rectangle())
                .gesture(chamberGesture(layout))
                .simultaneousGesture(MagnifyGesture().onEnded { v in scene.pinch(v.magnification) })
                .simultaneousGesture(RotateGesture().onEnded { v in scene.twist(v.rotation.degrees, layout: layout, at: CGPoint(x: layout.size.width / 2, y: layout.size.height / 2)) })
                .allowsHitTesting(store.pendingMission == nil && !instrumentOpen)
        } else {
            let W = layout.size.width
            ZStack {
                floorStack(layout, now: now)
                    .mask(alignment: .leading) { Rectangle().frame(width: W / 2) }
                    .offset(x: -open * W * 0.52)
                floorStack(layout, now: now)
                    .mask(alignment: .trailing) { Rectangle().frame(width: W / 2) }
                    .offset(x: open * W * 0.52)
            }
            .allowsHitTesting(false)
            // In the well, gestures go to the rack.
            Color.clear.contentShape(Rectangle()).gesture(chamberGesture(layout))
        }
    }

    private func floorStack(_ layout: CausticLayout, now: Date) -> some View {
        ZStack {
            floor(layout)
            Canvas(rendersAsynchronously: false) { ctx, _ in
                var c = ctx
                let z = CausticZenithRenderer(layout: layout, scene: scene, now: now)
                var light = ctx
                z.drawEngravings(&c)
                z.drawStrings(&c)
                z.drawNowLine(&c)
                z.drawLoupe(&c)
                z.drawPrisms(&c)
                z.drawNap(&c)
                z.drawEmptyCrosshair(&c, breath: scene.breath.value)
                CausticBenchRenderer(layout: layout, scene: scene, now: now).draw(&c, light: &light)
                var w = ctx
                w.opacity = 1 - layout.bench
                z.drawWalls(&w)
                z.drawTransients(&c)
            }
            Canvas(rendersAsynchronously: false) { ctx, _ in
                var l = ctx
                CausticLightRenderer(layout: layout, scene: scene, now: now, authorization: authorization).draw(&l)
                CausticBenchRenderer(layout: layout, scene: scene, now: now).drawLight(&l)
            }
            .layerEffect(ShaderLibrary.causticProjection(.float(0.9), .float(0.5)), maxSampleOffset: CGSize(width: 3, height: 3))
            .allowsHitTesting(false)
        }
    }

    private func floor(_ layout: CausticLayout) -> some View {
        let W = layout.size.width, H = layout.size.height
        // Minute of day under 64 evenly spaced rows (the circadian wash follows the manifold).
        let minutes: [Float] = (0..<64).map { i in
            let y = H * Double(i) / 63
            return Float(layout.minute(atScreen: CGPoint(x: W / 2, y: y)) ?? layout.scroll)
        }
        var prisms: [Float] = []
        for p in layout.prisms where p.visible && p.armed && p.tip < 0.9 {
            if layout.bench > 0.5, !p.focused { continue }
            if layout.ringingID != nil, !p.ringing { continue }
            let a = layout.camera.point(layout.floor(x: p.x0, linear: p.linear))
            let b = layout.camera.point(layout.floor(x: p.x1, linear: p.linear))
            prisms += [Float(a.x), Float(b.x), Float((a.y + b.y) / 2), Float((1 - p.tip) * (p.ringing ? 2 : 1) * p.rise)]
            if prisms.count >= 96 { break }
        }
        if prisms.isEmpty { prisms = [0, 0, 0, 0] }
        let fr = layout.floorScreenRect
        let dim = (1 - layout.archive * 0.6) * (store.pendingMission != nil ? 0.55 : 1)
        return Rectangle()
            .fill(Color.black)
            .colorEffect(ShaderLibrary.causticFloor(
                .float2(layout.size),
                .floatArray(minutes),
                .floatArray(prisms),
                .float2(CGPoint(x: layout.tilt.x, y: layout.tilt.y)),
                .float3(scene.heatPoint.x, scene.heatPoint.y, scene.heat.value),
                .float(dim),
                .float(layout.ringingID != nil ? 1 : 0),
                .float4(fr.minX, fr.minY, fr.width, fr.height)))
    }

    private func archiveWell(_ layout: CausticLayout, now: Date) -> some View {
        let records = Array(store.state.history.reversed())
        return ZStack {
            Canvas { ctx, _ in
                var c = ctx
                var l = ctx
                CausticArchiveRenderer(layout: layout, scene: scene, records: records, now: now).draw(&c, light: &l, geometry: true, text: false)
            }
            Canvas { ctx, _ in
                var c = ctx
                var l = ctx
                CausticArchiveRenderer(layout: layout, scene: scene, records: records, now: now).draw(&c, light: &l, geometry: false, text: true)
            }
            .layerEffect(ShaderLibrary.causticProjection(.float(0.9), .float(0.5)), maxSampleOffset: CGSize(width: 3, height: 3))
        }
        .allowsHitTesting(false)
    }

    private var instrumentOpen: Bool {
        switch scene.focus {
        case .obscura, .slit: true
        default: false
        }
    }

    @ViewBuilder
    private func instruments(_ layout: CausticLayout) -> some View {
        if case .bench(let id) = scene.mode {
            switch scene.focus {
            case .inscribe:
                CausticKeyboardField(active: true, onCharacter: { ch in
                    guard let c = store.config(id: id), c.label.count < 24 else { return false }
                    scene.edit(id) { $0.label.append(ch) }
                    scene.engraveFlash = Date()
                    CausticHaptics.shared.chisel()
                    scene.animate()
                    return true
                }, onBackspace: {
                    scene.edit(id) { if !$0.label.isEmpty { $0.label.removeLast() } }
                    CausticHaptics.shared.dullThud()
                }, onReturn: {
                    scene.setFocus(.none)
                })
                .frame(width: 1, height: 1)
                .opacity(0.01)
            case .etch(let i):
                ZStack {
                    CausticKeyboardField(active: true, onCharacter: { ch in
                        guard phraseDraft.count < 80 else { return false }
                        phraseDraft.append(ch)
                        CausticHaptics.shared.chisel()
                        return true
                    }, onBackspace: {
                        if !phraseDraft.isEmpty { phraseDraft.removeLast() }
                    }, onReturn: {
                        let phrase = phraseDraft.trimmingCharacters(in: .whitespaces)
                        CausticExtras.update(id) { $0.phrase = phrase.isEmpty ? nil : phrase }
                        CausticHaptics.shared.crystalSwell(steps: 2)
                        scene.setFocus(.closeUp(i))
                    })
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    VStack(spacing: 10) {
                        Text("ETCH YOUR WAKE-UP PHRASE").font(CausticType.engraved(8)).projectedLight(CausticPalette.brassLit, bloom: 3)
                        Text(phraseDraft.isEmpty ? "BUILT-IN PHRASES" : phraseDraft + "▏")
                            .font(CausticType.readout(15, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .projectedLight(phraseDraft.isEmpty ? CausticPalette.brass : CausticPalette.gold, bloom: 5)
                            .padding(.horizontal, 30)
                        Text("RETURN TO SEAL · EMPTY RESTORES BUILT-IN").font(CausticType.engraved(6)).projectedLight(CausticPalette.brass, bloom: 2)
                    }
                    .padding(.top, 150)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
                }
                .onAppear { phraseDraft = CausticExtras.get(id).phrase ?? "" }
            case .obscura(let i):
                CausticObscura(onPlate: { image in
                    Task {
                        if let photo = await PhotoStore.save(image) {
                            if let old = store.config(id: id)?.photoID { PhotoStore.delete(old) }
                            scene.edit(id) { $0.photoID = photo }
                        }
                        CausticHaptics.shared.crystalSwell(steps: 2)
                        scene.setFocus(.closeUp(i))
                    }
                }, onClose: { scene.setFocus(.closeUp(i)) })
                .transition(.opacity)
            case .slit(let i):
                CausticSlit(onCode: { payload in
                    guard let c = store.config(id: id) else { return }
                    if c.missions.indices.contains(i), c.missions[i].difficulty == .hard, let first = c.scanPayload, first != payload {
                        // Hard: further codes join the sequence (up to 3).
                        CausticExtras.update(id) { e in
                            if !e.extraCodes.contains(payload) { e.extraCodes = Array((e.extraCodes + [payload]).suffix(2)) }
                        }
                    } else {
                        scene.edit(id) { $0.scanPayload = payload; if $0.missions[i].difficulty == .easy { $0.missions[i].difficulty = .normal } }
                    }
                    scene.setFocus(.closeUp(i))
                }, onClose: { scene.setFocus(.closeUp(i)) })
                .transition(.opacity)
            default:
                EmptyView()
            }
        }
    }

    // MARK: Gesture

    private func chamberGesture(_ layout: CausticLayout) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                if !scene.touchDown { scene.touchBegan(v.startLocation, layout: layout) }
                scene.touchMoved(v.location, layout: CausticLayout(scene: scene, tilt: motion.tilt))
            }
            .onEnded { v in
                scene.touchEnded(v.location, layout: CausticLayout(scene: scene, tilt: motion.tilt))
            }
    }

    // MARK: Lifecycle

    private func appear() {
        motion.start()
        scene.rimTapped = {
            switch authorization {
            case .denied:
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            case .undetermined:
                Task {
                    let ok = await AlarmScheduler.requestAuthorization()
                    authorization = ok ? .authorized : (AlarmScheduler.authorization == .denied ? .denied : .undetermined)
                    await AlarmScheduler.sync()
                }
            case .authorized:
                break
            }
        }
        // Launched by the alarm's Mission button: frame 0 is already inside the beam.
        if store.pendingMission != nil { scene.missionT.snap(); scene.missionT.value = 1; scene.missionT.target = 1 }
        if store.configs.isEmpty { scene.breath.value = 0; scene.breath.target = 1
            Task { try? await Task.sleep(for: .milliseconds(900)); scene.breath.target = 0.45; scene.animate() }
        }
        if !didApplyDebug { didApplyDebug = true; CausticDebugScenes.apply(scene: scene, store: store) }
        scene.animate()
    }
}
