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
                chamber(layout, now: now)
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

    /// The whole chamber — shell, floor, every instrument, typography and the
    /// Archive Well below the floor — is one real 3D scene rendered by Metal.
    @ViewBuilder
    private func chamber(_ layout: CausticLayout, now: Date) -> some View {
        let inWell = scene.shutterDoors.value > 0.001 || scene.mode == .archive
        ZStack {
            CausticMetalChamber(list: drawList(layout, now: now))
                .allowsHitTesting(false)
            Color.clear
                .contentShape(Rectangle())
                .gesture(chamberGesture(layout))
                .simultaneousGesture(MagnifyGesture().onEnded { v in scene.pinch(v.magnification) })
                .simultaneousGesture(RotateGesture().onEnded { v in scene.twist(v.rotation.degrees, layout: layout, at: CGPoint(x: layout.size.width / 2, y: layout.size.height / 2)) })
                .allowsHitTesting(store.pendingMission == nil && (inWell || !instrumentOpen))
        }
    }

    func drawList(_ layout: CausticLayout, now: Date) -> CausticDrawList {
        var d = CausticDrawList(camera: layout.camera)
        let W = layout.size.width, H = layout.size.height
        let R = CausticScene.drumRadius
        let inset = CausticChamberGeometry.wallInset
        // On the bench the stone runs on past the glass edge so every station
        // along the panned light path sits on obsidian (no chamber edge in view).
        let reach = layout.bench * (1 - scene.missionT.value)
        d.floorX = Float(inset - reach * 760)...Float(W - inset + reach * 1000)
        d.drumCentre = F2(Float(H / 2), Float(-layout.depth - R))
        d.drumRadius = Float(R)
        // On the bench the stone runs on past the walls and dissolves into black
        // with distance (no horizon line); the overview keeps the drum's arc.
        let reachArc = layout.bench * (1 - scene.missionT.value)
        let lim = Float(max(layout.arcLimit + 24, reachArc * 760))
        if reachArc > 0.01 {
            let c = layout.benchOrigin
            d.fog = F4(Float(c.x + layout.pan), Float(c.y - 20), Float(230 + (1 - reachArc) * 2400), 230)
        }
        d.floorArc = -lim...lim
        // Minute of day along the arc (the circadian wash follows the manifold).
        let base = layout.manifold.position(layout.scroll)
        d.minutes = (0..<64).map { i in
            let s = -Double(lim) + 2 * Double(lim) * Double(i) / 63
            return Float(CausticTimeManifold.wrap(layout.manifold.minute(at: base + s)))
        }
        d.missionBlack = Float(scene.missionT.value.clamped(0, 1))
        d.vermilion = layout.ringingID != nil ? 1 : 0
        d.floorDim = Float(1 - 0.3 * layout.archive)
        d.doors = F2(Float(scene.shutterDoors.value * W * 0.56), Float(W / 2))
        CausticZenithRenderer(layout: layout, scene: scene, now: now).build(&d)
        CausticBenchRenderer(layout: layout, scene: scene, now: now).build(&d)
        CausticLightRenderer(layout: layout, scene: scene, now: now, authorization: authorization).build(&d)
        if layout.archive > 0.001 {
            let records = Array(store.state.history.reversed())
            CausticArchiveRenderer(layout: layout, scene: scene, records: records, now: now).build(&d)
        }
        return d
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
                        guard scene.etchDraft.count < 80 else { return false }
                        scene.etchDraft.append(ch)
                        scene.engraveFlash = Date()
                        CausticHaptics.shared.chisel()
                        scene.animate()
                        return true
                    }, onBackspace: {
                        if !scene.etchDraft.isEmpty { scene.etchDraft.removeLast() }
                        scene.animate()
                    }, onReturn: {
                        let phrase = scene.etchDraft.trimmingCharacters(in: .whitespaces)
                        scene.edit(id) { $0.typingPhrase = phrase.isEmpty ? nil : phrase }
                        CausticHaptics.shared.crystalSwell(steps: 2)
                        scene.setFocus(.closeUp(i))
                    })
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                }
                .onAppear { scene.etchDraft = store.config(id: id)?.typingPhrase ?? "" }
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
                        scene.edit(id) { $0.addScanCode(payload) }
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
