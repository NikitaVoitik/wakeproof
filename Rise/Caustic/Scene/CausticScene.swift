import QuartzCore
import SwiftUI

/// The single unified scene graph (§7.8): one obsidian chamber, one camera
/// driven by critically damped springs between poses
/// (ZenithOverview ↔ BenchMacro ↔ MissionFocus ↔ WakeIris ↔ ArchiveWell).
/// No navigation stack, no sheets: every change of view is a camera move.
///
/// A display link runs only while something is actually moving (a spring, the
/// drum's flywheel, a live countdown) and is torn down the moment everything
/// settles, so an untouched chamber is a static frame.
@MainActor
@Observable
final class CausticScene {
    enum Mode: Equatable {
        case zenith
        case bench(UUID)
        case archive
    }

    /// Sub-states of the bench (all inside the same camera).
    enum Focus: Equatable {
        case none
        case closeUp(Int)     // a mission crystal brought close for difficulty
        case turret(Int)      // 9-crystal turret risen around a socket
        case obscura(Int)     // camera obscura (photo reference) live
        case slit(Int)        // laser slit (scan reference) live
        case etch(Int)        // laser-etching a custom typing phrase
        case inscribe         // laser-burning the label
    }

    let store: AlarmStore
    var mode: Mode = .zenith
    var focus: Focus = .none
    var size: CGSize = .zero

    // MARK: Camera springs (550 ms swoop ≈ ω 11)
    var benchT = CausticSpring(0, omega: 11)
    var archiveT = CausticSpring(0, omega: 7.5)
    var missionT = CausticSpring(0, omega: 9)
    var dipT = CausticSpring(0, omega: 10)
    var closeT = CausticSpring(0, omega: 11)
    var pan = CausticSpring(0, omega: 10)
    /// Bench target kept while rising back out, so the swoop is continuous.
    var benchID: UUID?

    // MARK: The drum (cylindrical 24 h floor)
    var scroll: Double
    var flywheel: Double = 0          // minutes per second
    var scrollSpring: CausticSpring?  // centring

    // MARK: Vernier loupe
    var loupe = CausticSpring(1, omega: 18)
    var loupeMinute: Double = 0

    // MARK: Per-prism animation
    var tip: [UUID: CausticSpring] = [:]
    var rise: [UUID: CausticSpring] = [:]
    /// Minutes being dialled, before release commits them.
    var draft: [UUID: Int] = [:]
    /// A prism being created (not yet in the store).
    var embryo: AlarmConfig?

    // MARK: Touch effects
    var heat = CausticSpring(0, omega: 7)
    var heatPoint: CGPoint = .zero
    var touchDown = false

    // MARK: Nap
    var napPull = CausticSpring(0, omega: 14)
    var napMinutes: Int?

    // MARK: Deletion
    var gutterStress: Double = 0
    var dragLift: [UUID: Double] = [:]          // extra screen-y pull of a grabbed prism
    var dust: (point: CGPoint, start: Date, color: Color)?
    var ember: (config: AlarmConfig, point: CGPoint, until: Date)?

    // MARK: Bench machinery
    var fuseEnd: Date?
    /// Debug captures only: hold the burning fuse at this many seconds left.
    var fuseFrozenLeft: Double?
    var flint = CausticSpring(0, omega: 16)
    var turretAngle = CausticSpring(0, omega: 12)
    var turretRise = CausticSpring(0, omega: 12)
    var turretSelection = 0
    var mirrorTip = CausticSpring(0, omega: 12)     // echo cavity count notch (animated)
    var mirrorGap = CausticSpring(0, omega: 12)     // echo cavity interval (animated)
    var irisRaise = CausticSpring(0, omega: 12)
    var irisSlide = CausticSpring(0, omega: 12)
    var socketGlide: [Int: CausticSpring] = [:]
    var crystalDrag: (from: Int, dx: Double)?
    var dissolving: (socket: Int, start: Date)?
    var difficultyLift = CausticSpring(0, omega: 14)
    var stringFlash: [Int: Date] = [:]
    var engraveFlash: Date?
    /// The wake-up phrase being laser-etched onto a Typing crystal's slate.
    var etchDraft = ""
    /// The live camera behind an open Camera Obscura / Diffraction Slit (in-scene
    /// optics). Runs only while one of them is open.
    private(set) var cameraRig: CausticCameraRig?
    /// The code the slit locked onto (etching), before the slit closes.
    private(set) var slitLocked: String?
    /// The obscura shutter's exposure flash.
    var exposeFlash: Date?
    @ObservationIgnored private var exposing = false
    var strumLast: Int?
    var strumValue: Bool?

    /// The socket a focus isolates (and the camera centres on), if any.
    nonisolated static func focusSocket(_ f: Focus) -> Int? {
        switch f {
        case .closeUp(let i), .turret(let i), .obscura(let i), .slit(let i), .etch(let i):
            return CausticBenchStation.socketDX.indices.contains(i) ? i : nil
        default: return nil
        }
    }

    // MARK: Archive
    var archiveScroll: Double = 0
    var archiveVelocity: Double = 0
    var popped: UUID?
    var popT = CausticSpring(0, omega: 14)
    var shutterDoors = CausticSpring(0, omega: 7)

    // MARK: Mission takeover
    var ignitionFlash = CausticSpring(0, omega: 6)

    /// Bumped every tick so time-based effects (dust, fuse) redraw.
    var frame: Int = 0

    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTick: CFTimeInterval = 0
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored var gesture = CausticGestureState()
    @ObservationIgnored var heartbeatTask: Task<Void, Never>?
    /// Tap on the bottom rim engraving (alarm permission / settings).
    @ObservationIgnored var rimTapped: (() -> Void)?
    /// The empty-state crosshair breathes once into stillness.
    var breath = CausticSpring(0, omega: 3)

    static let depth = 120.0
    static let drumRadius = 900.0

    init(store: AlarmStore) {
        self.store = store
        let now = Date()
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let nowMinute = Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        // Rest centred on the next upcoming alarm (§4); empty chamber: on now.
        if let next = store.configs.filter(\.enabled).compactMap({ c in WakePlanner.nextOccurrence(of: c, after: now).map { (c, $0) } }).min(by: { $0.1 < $1.1 })?.0 {
            scroll = Double(next.hour * 60 + next.minute)
        } else {
            scroll = nowMinute
        }
        for c in store.configs { tip[c.id] = CausticSpring(c.enabled ? 0 : 1, omega: 13) }
    }

    // MARK: Clock (settles to rest)

    func kick() {
        guard link == nil else { return }
        let proxy = CausticLinkProxy(scene: self)
        let l = CADisplayLink(target: proxy, selector: #selector(CausticLinkProxy.tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
        lastTick = CACurrentMediaTime()
    }

    fileprivate func tick(_ l: CADisplayLink) {
        CausticFrameStats.shared.tick(timestamp: l.timestamp, duration: l.duration)
        let now = CACurrentMediaTime()
        let dt = min(1.0 / 30, max(1.0 / 240, now - lastTick))
        lastTick = now
        var moving = false
        // The owner's animation speed scales spring time (all springs are critically damped).
        let adt = dt * CausticFeel.animationSpeed
        func step(_ s: inout CausticSpring) { if !s.settled { s.step(adt); moving = true } else if s.value != s.target { s.snap() } }

        step(&benchT); step(&archiveT); step(&missionT); step(&dipT); step(&closeT); step(&pan)
        step(&loupe); step(&heat); step(&napPull); step(&flint); step(&turretAngle); step(&turretRise)
        step(&mirrorTip); step(&mirrorGap); step(&irisRaise); step(&irisSlide); step(&difficultyLift)
        step(&popT); step(&shutterDoors); step(&ignitionFlash); step(&breath)
        for k in Array(tip.keys) { if var s = tip[k] { step(&s); tip[k] = s } }
        for k in Array(rise.keys) { if var s = rise[k] { step(&s); rise[k] = s } }
        for k in Array(socketGlide.keys) { if var s = socketGlide[k] { step(&s); socketGlide[k] = s } }

        // Drum flywheel: heavy weighted inertia, then a gentle stop.
        if var s = scrollSpring {
            s.step(adt)
            scroll = CausticTimeManifold.wrap(s.value)
            if s.settled { scrollSpring = nil } else { scrollSpring = s }
            moving = true
        } else if abs(flywheel) > 0.4, !touchDown {
            scroll = CausticTimeManifold.wrap(scroll + flywheel * dt)
            flywheel *= pow(0.12, dt)   // heavy flywheel: ~1.2 s glide
            moving = true
        } else {
            flywheel = 0
        }

        if abs(archiveVelocity) > 0.5, !touchDown {
            archiveScroll += archiveVelocity * dt
            archiveVelocity *= pow(0.08, dt)
            clampArchive()
            moving = true
        }

        // Transients and live countdowns (the only continuous motion allowed).
        let date = Date()
        if let d = dust, date.timeIntervalSince(d.start) < 1.4 { moving = true } else if dust != nil { dust = nil }
        if let e = ember, date < e.until { moving = true } else if ember != nil { ember = nil; moving = true }
        if let k = fuseFrozenLeft, fuseEnd != nil { fuseEnd = date.addingTimeInterval(k) }
        if let f = fuseEnd {
            if date < f { moving = true } else { fuseEnd = nil }
        }
        if let d = dissolving, date.timeIntervalSince(d.start) < 0.6 { moving = true } else if dissolving != nil { dissolving = nil }
        if !stringFlash.isEmpty {
            stringFlash = stringFlash.filter { date.timeIntervalSince($0.value) < 0.6 }
            moving = true
        }
        if let e = engraveFlash { if date.timeIntervalSince(e) < 0.5 { moving = true } else { engraveFlash = nil } }
        // Live optics: new camera frames redraw through observation; only the
        // slit's sweeping laser hair needs the clock, and 30 fps is plenty.
        var sweepOnly = false
        if let e = exposeFlash { if date.timeIntervalSince(e) < 0.7 { moving = true } else { exposeFlash = nil } }
        if cameraRig != nil, case .slit = focus, slitLocked == nil {
            sweepOnly = !moving
            moving = true
        }
        let rate: Float = sweepOnly ? 30 : 120
        if l.preferredFrameRateRange.preferred != rate {
            l.preferredFrameRateRange = CAFrameRateRange(minimum: sweepOnly ? 15 : 30, maximum: rate, preferred: rate)
        }
        // A resting thumb keeps the clock alive (loupe watchdog) but is not a
        // reason to redraw an unchanged frame; observed state changes redraw
        // on their own, so only time-driven motion bumps the frame counter.
        let animating = moving
        if touchDown { moving = true; loupeWatchdog(now: date) }

        if animating { frame &+= 1 }
        if !moving {
            link?.invalidate()
            link = nil
            CausticFrameStats.shared.sleep()
        }
    }

    /// Re-arm the clock after any state change that should animate.
    func animate() { kick() }

    // MARK: Store plumbing

    func config(_ id: UUID) -> AlarmConfig? { store.config(id: id) }

    /// Every physical manipulation writes straight into the store; AlarmKit is
    /// synced shortly after the hand lets go.
    func edit(_ id: UUID, _ body: (inout AlarmConfig) -> Void) {
        guard var c = store.config(id: id) else { return }
        body(&c)
        store.upsert(c)
        scheduleSync()
    }

    func scheduleSync(requestAuthorization: Bool = false) {
        syncTask?.cancel()
        syncTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            if requestAuthorization { await AlarmScheduler.requestAuthorization() }
            await AlarmScheduler.sync()
        }
    }

    // MARK: Camera transitions

    func enterBench(_ id: UUID) {
        guard let c = store.config(id: id) ?? (embryo?.id == id ? embryo : nil) else { return }
        benchID = id
        mode = .bench(id)
        focus = .none
        // Bring the drum round so the prism sits on the meridian, then swoop.
        centre(on: Double(c.hour * 60 + c.minute))
        benchT.target = 1
        pan.target = 0
        let notch = CausticEcho.notch(for: c)
        mirrorTip.value = Double(notch); mirrorTip.target = Double(notch)
        mirrorGap.value = Double(CausticEcho.interval(for: c)); mirrorGap.target = mirrorGap.value
        irisRaise.value = c.wakeCheckMinutes > 0 ? 1 : 0; irisRaise.target = irisRaise.value
        irisSlide.value = Double(c.wakeCheckMinutes > 0 ? c.wakeCheckMinutes : 10); irisSlide.target = irisSlide.value
        CausticHaptics.shared.stoneThud(0.5)
        animate()
    }

    func riseToZenith() {
        guard case .bench = mode else { return }
        mode = .zenith
        focus = .none
        benchT.target = 0
        dipT.target = 0
        closeT.target = 0
        turretRise.target = 0
        pan.target = 0
        animate()
    }

    func openArchive() {
        guard mode == .zenith else { return }
        mode = .archive
        shutterDoors.target = 1
        archiveT.target = 1
        archiveScroll = 0
        popped = nil
        CausticHaptics.shared.stoneThud(0.9)
        animate()
    }

    func closeArchive() {
        guard mode == .archive else { return }
        mode = .zenith
        archiveT.target = 0
        shutterDoors.target = 0
        popT.target = 0
        popped = nil
        CausticHaptics.shared.stoneThud(0.7)
        animate()
    }

    func centre(on minute: Double) {
        let d = CausticTimeManifold.cyclic(scroll, minute)
        var s = CausticSpring(scroll, omega: 9)
        s.target = scroll + d
        scrollSpring = s
        flywheel = 0
        animate()
    }

    func setFocus(_ f: Focus) {
        let wasOptics = Self.opticsSocket(focus) != nil
        focus = f
        switch f {
        case .obscura: openOptics(scanCodes: false)
        case .slit: openOptics(scanCodes: true)
        default: if wasOptics { closeOptics() }
        }
        if let i = Self.focusSocket(f) {
            // Auto-centre the camera on the socket being configured.
            pan.target = CausticBenchStation.socketDX[i]
        }
        switch f {
        case .none:
            dipT.target = 0; closeT.target = 0; turretRise.target = 0
        case .inscribe, .etch:
            dipT.target = 1
            if case .etch = f { closeT.target = 1 } else { closeT.target = 0 }
        case .closeUp, .obscura, .slit:
            closeT.target = 1; dipT.target = 0
        case .turret:
            turretRise.target = 1; closeT.target = 0.35
        }
        animate()
    }

    // MARK: Archive

    func clampArchive() {
        let count = Double(store.state.history.count)
        let maxScroll = max(0, count * CausticArchiveRenderer.pitch + CausticArchiveRenderer.parting - (size.height - CausticArchiveRenderer.firstY - 40))
        if archiveScroll < 0 { archiveScroll = 0; archiveVelocity = 0 }
        if archiveScroll > maxScroll { archiveScroll = maxScroll; archiveVelocity = 0 }
    }
}

/// CADisplayLink retains its target; the proxy breaks the cycle.
private final class CausticLinkProxy: NSObject {
    weak var scene: CausticScene?
    init(scene: CausticScene) { self.scene = scene }
    @MainActor @objc func tick(_ l: CADisplayLink) {
        guard let scene else { l.invalidate(); return }
        scene.tick(l)
    }
}

// MARK: In-scene optics (Camera Obscura · Diffraction Slit)

extension CausticScene {
    /// Socket of the open obscura / slit, if any.
    static func opticsSocket(_ f: Focus) -> Int? {
        switch f {
        case .obscura(let i), .slit(let i): i
        default: nil
        }
    }

    fileprivate func openOptics(scanCodes: Bool) {
        cameraRig?.stop()
        let rig = CausticCameraRig()
        cameraRig = rig
        slitLocked = nil
        exposing = false
        rig.onCode = { [weak self] payload in self?.received(code: payload) }
        Task { @MainActor in
            await rig.start(scanCodes: scanCodes)
            #if DEBUG
            if scanCodes, let fake = UserDefaults.standard.string(forKey: "RiseFakeScan"), !fake.isEmpty {
                try? await Task.sleep(for: .milliseconds(500))
                if self.cameraRig === rig { rig.simulate(payload: fake) }
            }
            #endif
        }
        animate()
    }

    fileprivate func closeOptics() {
        cameraRig?.stop()
        cameraRig = nil
        slitLocked = nil
        exposeFlash = nil
    }

    func toggleTorch() {
        guard let rig = cameraRig else { return }
        CausticHaptics.shared.snick()
        rig.setTorch(!rig.torch)
        animate()
    }

    /// The brass shutter ring: expose the live view onto the crystal's glass plate.
    func exposeObscura() {
        guard case .obscura(let i) = focus, case .bench(let id) = mode, let rig = cameraRig, !exposing else { return }
        exposing = true
        CausticHaptics.shared.snick()
        exposeFlash = Date()
        animate()
        let image = rig.still() ?? CausticCameraRig.fakeFrame().map { UIImage(cgImage: $0) }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if let image, let photo = await PhotoStore.save(image) {
                if let old = self.store.config(id: id)?.photoID { PhotoStore.delete(old) }
                self.edit(id) { $0.photoID = photo }
            }
            CausticHaptics.shared.crystalSwell(steps: 2)
            self.exposing = false
            if case .obscura(i) = self.focus { self.setFocus(.closeUp(i)) }
        }
    }

    /// A code under the slit's laser: lock, etch the diffraction bars, then seal it.
    private func received(code payload: String) {
        guard case .slit(let i) = focus, case .bench(let id) = mode, slitLocked == nil else { return }
        CausticHaptics.shared.opticalLock()
        slitLocked = payload
        animate()
        #if DEBUG
        if DebugScene.active { return }   // design captures hold the etched state
        #endif
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard case .slit(i) = self.focus, let c = self.store.config(id: id) else { return }
            if c.missions.indices.contains(i), c.missions[i].difficulty == .hard, let first = c.scanPayload, first != payload {
                // Hard: further codes join the sequence (up to 3).
                self.edit(id) { $0.addScanCode(payload) }
            } else {
                self.edit(id) { $0.scanPayload = payload; if $0.missions[i].difficulty == .easy { $0.missions[i].difficulty = .normal } }
            }
            self.setFocus(.closeUp(i))
        }
    }
}
