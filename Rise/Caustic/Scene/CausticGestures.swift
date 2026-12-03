import SwiftUI
import simd

/// One finger's journey through the chamber. Every parameter is manipulated
/// physically on an optical object (§8): no buttons, no pickers.
struct CausticGestureState {
    enum Target: Equatable {
        case none
        case floor
        case prism(UUID, string: Int?)
        case nowLine
        case nap(UUID)
        case rim
        case ember
        case ignition(UUID)
        // Bench
        case benchPan
        case benchExit
        case benchPrism
        case strings
        case outerRing, innerRing
        case rearMirror
        case iris
        case socket(Int)
        case flint
        case fuse
        case plinth
        case turret
        case closeUp(Int)
        case closeFeature(Int, String)
        /// Inside an open obscura / slit: taps elsewhere do nothing (pinch closes).
        case optics
        // Archive
        case archiveScroll
        case archiveEdge
        case archiveClose
    }

    var target: Target = .none
    var start: CGPoint = .zero
    var last: CGPoint = .zero
    var startTime = Date()
    var lastTime = Date()
    var axis: Int = 0  // 0 undecided, 1 horizontal, 2 vertical
    var moved: Double = 0
    var longPressed = false
    var longPressTask: Task<Void, Never>?
    var velocity = CGVector.zero

    // Dial state
    var dialManifold: CausticTimeManifold?
    var dialStartMinute: Double = 0
    var dialAnchorY: Double = 0
    var slowSince: Date?
    var lastMinute: Int = -1
    var isNew = false
    /// The prism being dialled (for the stationary-hold loupe watchdog).
    var dialID: UUID?
    var scale: Double = 0.9

    // Generic start values
    var startValue: Double = 0
    var startValue2: Double = 0
    var lastTapTarget: Target = .none
    var lastTapTime = Date.distantPast
}

@MainActor
extension CausticScene {
    // MARK: Entry points

    func touchBegan(_ p: CGPoint, layout: CausticLayout) {
        touchDown = true
        CausticMotion.shared.touch(true)
        gesture.longPressTask?.cancel()
        var g = CausticGestureState()
        g.lastTapTarget = gesture.lastTapTarget
        g.lastTapTime = gesture.lastTapTime
        g.start = p; g.last = p; g.startTime = Date(); g.lastTime = g.startTime
        g.target = hitTest(p, layout: layout)
        g.scale = max(0.3, layout.camera.project(V3(layout.size.width / 2, layout.size.height / 2, -layout.depth)).scale)
        gesture = g
        beginTarget(p, layout: layout)
        animate()
    }

    func touchMoved(_ p: CGPoint, layout: CausticLayout) {
        let now = Date()
        let dt = max(1.0 / 240, now.timeIntervalSince(gesture.lastTime))
        let v = CGVector(dx: (p.x - gesture.last.x) / dt, dy: (p.y - gesture.last.y) / dt)
        gesture.velocity = CGVector(dx: gesture.velocity.dx * 0.6 + v.dx * 0.4, dy: gesture.velocity.dy * 0.6 + v.dy * 0.4)
        gesture.moved = max(gesture.moved, hypot(p.x - gesture.start.x, p.y - gesture.start.y))
        if gesture.axis == 0, gesture.moved > 8 {
            gesture.axis = abs(p.x - gesture.start.x) > abs(p.y - gesture.start.y) ? 1 : 2
            if !gesture.longPressed { gesture.longPressTask?.cancel() }
        }
        moveTarget(p, layout: layout, now: now)
        gesture.last = p
        gesture.lastTime = now
    }

    func touchEnded(_ p: CGPoint, layout: CausticLayout) {
        gesture.longPressTask?.cancel()
        touchDown = false
        CausticMotion.shared.touch(false)
        let isTap = gesture.moved < 10 && Date().timeIntervalSince(gesture.startTime) < 0.4 && !gesture.longPressed
        endTarget(p, layout: layout, tap: isTap)
        if isTap {
            gesture.lastTapTarget = gesture.target
            gesture.lastTapTime = Date()
        }
        heat.target = 0
        loupe.target = 1
        gutterStress = 0
        animate()
    }

    func pinch(_ scale: Double) {
        guard case .bench = mode else { return }
        if scale < 0.8 {
            if let i = Self.opticsSocket(focus) { setFocus(.closeUp(i)) }
            else if focus != .none { setFocus(.none) } else { riseToZenith() }
        }
    }

    func twist(_ degrees: Double, layout: CausticLayout, at point: CGPoint) {
        // A short twist over a prism tips it (overview), or rotates a crystal's
        // knurled base ring (close-up difficulty).
        if case .closeUp(let i) = focus, case .bench(let id) = mode {
            let steps = Int((degrees / 40).rounded(.towardZero))
            guard steps != 0, let cfg = config(id), cfg.missions.indices.contains(i) else { return }
            let all = Difficulty.allCases
            let cur = all.firstIndex(of: cfg.missions[i].difficulty) ?? 1
            let next = max(0, min(2, cur + (steps > 0 ? 1 : -1)))
            if next != cur {
                edit(id) { $0.missions[i].difficulty = all[next] }
                difficultyLift.target = Double(next)
                CausticHaptics.shared.escapement(minute: 15)
            }
            return
        }
        guard mode == .zenith, abs(degrees) > 25, let id = prismAt(point, layout: layout) else { return }
        toggleArmed(id)
    }

    // MARK: Hit testing

    func hitTest(_ p: CGPoint, layout: CausticLayout) -> CausticGestureState.Target {
        switch mode {
        case .archive:
            if CausticScene.archiveCloseZone(p, headerBottom: CausticArchiveRenderer(layout: layout, scene: self, records: Array(store.state.history.reversed()), now: Date()).headerBottom) {
                return .archiveClose
            }
            if p.x > layout.size.width - 96 { return .archiveEdge }
            return .archiveScroll
        case .bench(let id):
            return benchHit(p, layout: layout, id: id)
        case .zenith:
            break
        }
        if let ring = layout.ringingID { return .ignition(ring) }
        if let e = ember, hypot(p.x - e.point.x, p.y - e.point.y) < 26 { return .ember }
        let H = layout.size.height
        if p.y > H - 64 { return .rim }
        // Nap teardrops.
        for prism in layout.prisms where prism.config.isQuick {
            let c = layout.camera.point(layout.floor(x: layout.size.width * 0.6, linear: prism.linear, lift: 6))
            if hypot(p.x - c.x, p.y - c.y) < 26 { return .nap(prism.config.id) }
        }
        if let id = prismAt(p, layout: layout) {
            let prism = layout.prism(id)!
            var string: Int?
            if prism.span != nil {
                for k in 0..<7 {
                    let sp = layout.camera.point(layout.floor(x: layout.stringX[k], linear: prism.linear, lift: 14))
                    if abs(sp.x - p.x) < 7, layout.stringX[k] >= prism.x0, layout.stringX[k] <= prism.x1 { string = k }
                }
            }
            return .prism(id, string: string)
        }
        let nowY = layout.camera.point(layout.floor(x: layout.size.width / 2, linear: layout.nowLinear)).y
        if abs(p.y - nowY) < 16, p.x > 40 { return .nowLine }
        return .floor
    }

    func prismAt(_ p: CGPoint, layout: CausticLayout) -> UUID? {
        var best: (UUID, Double)?
        for prism in layout.prisms where prism.visible && !prism.config.isQuick {
            let a = layout.camera.point(layout.floor(x: prism.x0, linear: prism.linear))
            let b = layout.camera.point(layout.floor(x: prism.x1, linear: prism.linear))
            let top = layout.camera.point(layout.floor(x: prism.x0, linear: prism.linear, lift: prism.height))
            let y0 = min(a.y, top.y) - 12, y1 = max(a.y, top.y) + 14
            // Readout numerals on the left margin also grab the prism.
            guard p.x >= 30, p.x <= b.x + 10, p.y >= y0, p.y <= y1 else { continue }
            let d = abs(p.y - (a.y + top.y) / 2)
            if best == nil || d < best!.1 { best = (prism.config.id, d) }
        }
        return best?.0
    }

    private func benchHit(_ p: CGPoint, layout: CausticLayout, id: UUID) -> CausticGestureState.Target {
        let cam = layout.camera
        let r = CausticBenchRenderer(layout: layout, scene: self, now: Date())
        func near(_ w: V3, _ radius: Double) -> Bool {
            let s = cam.point(w); return hypot(p.x - s.x, p.y - s.y) < radius
        }
        guard let cfg = config(id) else { return .benchPan }

        switch focus {
        case .turret: return .turret
        case .closeUp(let i):
            let x = CausticBenchStation.socketDX[i]
            let spec = cfg.missions.indices.contains(i) ? CausticSpec(cfg.missions[i]) : nil
            let h = 38 * (spec?.crystalHeight ?? 1) + difficultyLift.value * 8
            if cfg.missions.indices.contains(i) {
                let kind = cfg.missions[i].kind
                if kind == .scan, near(r.at(x + 14, 0, 6), 18) { return .closeFeature(i, "pin") }
                if [.photo, .scan, .typing].contains(kind), near(r.at(x, 9, h * 0.55), 26) { return .closeFeature(i, kind == .photo ? "pinhole" : kind == .scan ? "grating" : "slate") }
            }
            if near(r.at(x, 0, h * 0.5), 90) { return .closeUp(i) }
            return .closeUp(-1)
        case .obscura(let i):
            let f = r.opticsFrame(i)
            if near(r.obscuraShutter(f), 46) { return .closeFeature(i, "shutter") }
            if near(r.obscuraTorch(f), 30) { return .closeFeature(i, "torch") }
            return .optics
        case .slit(let i):
            if near(r.slitTorch(r.opticsFrame(i)), 30) { return .closeFeature(i, "torch") }
            return .optics
        case .inscribe, .etch:
            return .closeUp(-1)
        case .none:
            break
        }
        if fuseEnd != nil, near(r.at(0, 100, 0), 44) || near(r.at(0, -100, 0), 44) || near(r.at(100, 0, 0), 44) || near(r.at(-100, 0, 0), 44) { return .fuse }
        // Restricted handle bands; everything else on the open stone pans the bench.
        let target = Self.benchTarget(p, layout: layout, cfg: cfg, renderer: r, mirrorGap: mirrorGap.value)
        if target != .benchPan { return target }
        // The dark horizon above the bridge swipes back up to the overview.
        let bridgeY = cam.point(r.at(0, CausticBenchStation.bridgeDY, 0)).y
        if p.y < min(layout.size.height * 0.2, bridgeY - 60) { return .benchExit }
        return .benchPan
    }

    /// Bench hit bands (pure: unit-tested). Strings answer only on the brass
    /// bridge band, the micrometer only inside its two radial ring bands.
    static func benchTarget(_ p: CGPoint, layout: CausticLayout, cfg: AlarmConfig, renderer r: CausticBenchRenderer,
                            mirrorGap: Double) -> CausticGestureState.Target {
        let cam = layout.camera
        func near(_ w: V3, _ radius: Double) -> Bool {
            let s = cam.point(w); return hypot(p.x - s.x, p.y - s.y) < radius
        }
        if near(r.at(CausticBenchStation.flintDX, CausticBenchStation.flintDY, 10), 30) { return .flint }
        if near(r.at(CausticBenchStation.rearMirrorDX(gap: mirrorGap), 0, 30), 40) { return .rearMirror }
        let irisC = r.irisFrame(cfg) * F4(0, 0, 0, 1)
        if near(V3(Double(irisC.x), Double(irisC.y), Double(irisC.z)), 48) { return .iris }
        for i in 0..<4 where near(r.at(CausticBenchStation.socketDX[i], 0, 22), 40) { return .socket(i) }
        let plinth = cam.point(r.at(0, CausticBenchStation.plinthDY, 6))
        let plinthL = cam.point(r.at(-CausticBenchRenderer.plinthHalf, CausticBenchStation.plinthDY, 6))
        if abs(p.y - plinth.y) < 20, abs(p.x - plinth.x) < abs(plinth.x - plinthL.x) { return .plinth }
        // The prism body.
        if near(r.at(0, 0, 34), 44) { return .benchPrism }
        // Strings: only on the bridge band behind the prism.
        let y = CausticBenchStation.bridgeDY
        let crest = cam.point(r.at(0, y, r.bridgeLift(0)))
        let first = cam.point(r.at(layout.stringX[0] - layout.benchOrigin.x, y, 12)).x
        let last = cam.point(r.at(layout.stringX[6] - layout.benchOrigin.x, y, 12)).x
        if abs(p.y - crest.y) < 20, p.x > first - 14, p.x < last + 14 { return .strings }
        // Micrometer rings: explicit radial bands on the stone around the base.
        let floorZ = layout.drumZ(y: layout.benchOrigin.y)
        if let w = cam.onPlane(p, normal: V3(0, 0, 1), d: floorZ) {
            let dx = w.x - layout.benchOrigin.x, dy = w.y - layout.benchOrigin.y
            let rad = hypot(dx, dy)
            let outer = CausticBenchRenderer.outerRing
            if rad > outer - 5, rad < outer + CausticBenchRenderer.outerRingW + 6 { return .outerRing }
            let inner = CausticBenchRenderer.innerRing
            if rad > inner - 7, rad < inner + 3 { return .innerRing }
        }
        return .benchPan
    }

    // MARK: Began

    private func beginTarget(_ p: CGPoint, layout: CausticLayout) {
        switch gesture.target {
        case .floor:
            heatPoint = p
            // Press and hold bare obsidian for 0.25 s: the stone heats into a
            // glowing amber meniscus and a fresh prism rises.
            gesture.longPressTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled, self.touchDown, self.gesture.moved < 10 else { return }
                self.createPrism(at: p, layout: layout)
            }
            gesture.startValue = scroll
            gesture.dialManifold = layout.manifold
        case .prism(let id, _):
            startDial(id, layout: layout)
        case .nap:
            gesture.startValue = 0
        case .outerRing, .innerRing:
            if case .bench(let id) = mode, let c = config(id) { gesture.startValue = Double(c.hour * 60 + c.minute) }
        case .rearMirror:
            gesture.startValue = mirrorTip.value
            gesture.startValue2 = mirrorGap.value
        case .iris:
            gesture.startValue = irisSlide.value
        case .benchPan:
            gesture.startValue = pan.value
        case .turret:
            gesture.startValue = turretAngle.value
        case .closeUp:
            gesture.startValue = difficultyLift.value
        case .socket(let i):
            gesture.longPressTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, !Task.isCancelled, self.touchDown, self.gesture.moved < 10,
                      case .bench(let id) = self.mode, let c = self.config(id), c.missions.indices.contains(i) else { return }
                self.gesture.longPressed = true
                self.crystalDrag = (i, 0)
                CausticHaptics.shared.glassLatch()
                self.animate()
            }
        case .archiveScroll, .archiveEdge:
            archiveVelocity = 0
            gesture.startValue = archiveScroll
            if gesture.target == .archiveEdge { popPlate(at: p, layout: layout) }
        case .benchPrism:
            if case .bench(let id) = mode { gesture.startValue = Double(config(id).map { $0.hour * 60 + $0.minute } ?? 0) }
        case .rim:
            // Press and hold the STRATA engraving on the bottom bevel: the chamber hands Rise
            // over to the other design (Meet Me Here), live. A tap still answers the rim's line.
            gesture.longPressTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.designSwitchHold))
                guard let self, !Task.isCancelled, self.touchDown, self.gesture.moved < 10 else { return }
                self.gesture.longPressed = true
                CausticHaptics.shared.magneticClack()
                RiseDesignSetting.shared.set(.foil)
            }
        default:
            break
        }
    }

    /// How long the STRATA engraving must be held to switch design (deliberate, never a brush).
    nonisolated static let designSwitchHold = 1.2

    // MARK: Moved

    private func moveTarget(_ p: CGPoint, layout: CausticLayout, now: Date) {
        let dx = Double(p.x - gesture.start.x), dy = Double(p.y - gesture.start.y)
        switch gesture.target {
        case .floor:
            guard !gesture.longPressed else {
                if let e = embryo { dial(e.id, p, layout: layout, now: now) }
                return
            }
            if gesture.axis == 2, let m = gesture.dialManifold {
                // Spin the drum: heavy weighted flywheel.
                let pos = m.position(gesture.startValue) - dy / gesture.scale
                scroll = CausticTimeManifold.wrap(m.minute(at: pos))
                scrollSpring = nil
            }
        case .prism(let id, _):
            if gesture.axis == 2 {
                dial(id, p, layout: layout, now: now)
            } else if gesture.axis == 1, abs(gesture.velocity.dx) < 600 {
                strumOverview(id, p, layout: layout)
            }
        case .nowLine:
            let pull = max(0, dy / gesture.scale)
            napPull.value = pull; napPull.target = pull
            let m = CausticNap.minutes(forPull: pull)
            if m != napMinutes {
                if napMinutes == nil, m != nil { CausticHaptics.shared.meniscusRise() } else if let m { CausticHaptics.shared.escapement(minute: m) }
                napMinutes = m
            }
        case .nap(let id):
            gesture.startValue = dy
            _ = id
        case .rim:
            if dy < -50 { openArchive(); gesture.target = .none }
        case .benchExit:
            if dy > 60 { riseToZenith(); gesture.target = .none } else if gesture.axis == 1 { gesture.target = .benchPan; gesture.startValue = pan.value }
        case .benchPan:
            let world = dx / 0.95
            pan.value = (gesture.startValue - world).clamped(CausticBenchStation.panRange.lowerBound, CausticBenchStation.panRange.upperBound)
            pan.target = pan.value
        case .strings:
            strumBench(p, layout: layout)
        case .outerRing, .innerRing:
            guard case .bench(let id) = mode else { return }
            let perStep = gesture.target == .outerRing ? 16.0 : 7.0
            let steps = Int((dx / perStep).rounded(.towardZero))
            var m = Int(gesture.startValue)
            if gesture.target == .outerRing { m = ((m / 60 + steps) % 24 + 24) % 24 * 60 + m % 60 }
            else { m = (m / 60) * 60 + ((m % 60 + steps) % 60 + 60) % 60 }
            if draft[id] != m {
                draft[id] = m
                CausticHaptics.shared.escapement(minute: m % 60)
            }
        case .rearMirror:
            if gesture.axis == 1 {
                // Slide the rear mirror across the five interval detents.
                let g = (gesture.startValue2 - dx / 30).clamped(1, 5)
                let old = Int(mirrorGap.value.rounded())
                mirrorGap.value = g; mirrorGap.target = g
                if Int(g.rounded()) != old { CausticHaptics.shared.coarseDetent() }
            } else if gesture.axis == 2 {
                // Slide along the silver tilt edge: reflectivity notch by notch.
                let n = (gesture.startValue - dy / 9).clamped(0, Double(CausticEcho.infinityNotch))
                let old = Int(mirrorTip.value.rounded())
                mirrorTip.value = n; mirrorTip.target = n
                let new = Int(n.rounded())
                if new != old {
                    if new == CausticEcho.infinityNotch { CausticHaptics.shared.lockIn() } else { CausticHaptics.shared.lightBounce(new) }
                }
            }
        case .iris:
            guard gesture.axis == 1, irisRaise.target > 0.5 else { return }
            let m = (gesture.startValue + dx / (170.0 / 27)).clamped(3, 30)
            let old = Int(irisSlide.value.rounded())
            irisSlide.value = m; irisSlide.target = m
            if Int(m.rounded()) != old { CausticHaptics.shared.escapement(minute: Int(m.rounded())) }
        case .flint:
            let pull = max(0, -dx / 60).clamped(0, 1)
            if pull >= 0.85, flint.value < 0.85 { CausticHaptics.shared.uprightClick() }
            flint.value = pull; flint.target = pull
        case .socket(let i):
            if let d = crystalDrag, d.from == i {
                crystalDrag = (i, dx / 0.95)
                glideNeighbours(dragging: i, dx: dx / 0.95)
            }
        case .turret:
            let a = gesture.startValue - dx / 34
            let old = Int(turretAngle.value.rounded())
            turretAngle.value = a; turretAngle.target = a
            if Int(a.rounded()) != old { CausticHaptics.shared.coarseDetent() }
        case .closeUp(let i):
            guard i >= 0, gesture.axis == 2, case .bench(let id) = mode, let cfg = config(id), cfg.missions.indices.contains(i) else { return }
            let lift = (gesture.startValue - dy / 40).clamped(0, 2)
            difficultyLift.value = lift; difficultyLift.target = lift
            let level = Difficulty.allCases[Int(lift.rounded())]
            if level != cfg.missions[i].difficulty {
                edit(id) { $0.missions[i].difficulty = level }
                CausticHaptics.shared.escapement(minute: 15)
            }
        case .benchPrism:
            guard case .bench(let id) = mode else { return }
            if gesture.axis == 2, dy > 0 {
                // Dragging the prism straight down off the front titanium lip.
                let lipY = layout.size.height - 90
                let stress = ((Double(p.y) - lipY) / 60).clamped(0, 1)
                if stress > 0, Int(stress * 6) != Int(gutterStress * 6) { CausticHaptics.shared.crystalStress(Float(stress)) }
                gutterStress = stress
                dragLift[id] = dy / gesture.scale
            }
        case .archiveScroll:
            // Pulling down past the top of the rack (65 pt overscroll) closes the well.
            if CausticScene.archiveOverscrollCloses(startScroll: gesture.startValue, dy: dy) {
                closeArchive(); gesture.target = .none
                break
            }
            archiveScroll = gesture.startValue - dy
            clampArchive()
        case .archiveEdge:
            popPlate(at: p, layout: layout)
        case .archiveClose:
            if dy > 50 { closeArchive(); gesture.target = .none }
        case .ignition:
            break
        default:
            break
        }
        animate()
    }

    // MARK: Ended

    private func endTarget(_ p: CGPoint, layout: CausticLayout, tap: Bool) {
        let v = gesture.velocity
        switch gesture.target {
        case .ignition(let id):
            CausticHaptics.shared.crystalSwell()
            ignitionFlash.value = 1; ignitionFlash.target = 0
            AlarmScheduler.beginMission(configID: id)
        case .ember:
            if let e = ember { store.upsert(e.config); tip[e.config.id] = CausticSpring(e.config.enabled ? 0 : 1, omega: 13); ember = nil; CausticHaptics.shared.recondense(); scheduleSync() }
        case .floor:
            if gesture.longPressed, let e = embryo {
                commitEmbryo(e)
            } else if gesture.axis == 2, let m = gesture.dialManifold {
                // Release the drum with its momentum.
                flywheel = -Double(v.dy) / gesture.scale / max(m.density(scroll), 0.1)
            }
        case .prism(let id, let string):
            if tap {
                if let string { pluck(id, string) } else { enterBench(id) }
            } else if gesture.axis == 1, abs(v.dx) > 600 {
                toggleArmed(id)
            } else if gesture.axis == 2 {
                endDial(id, layout: layout)
            }
            strumLast = nil; strumValue = nil
        case .nowLine:
            if let m = napMinutes {
                CausticHaptics.shared.surfaceTensionPop()
                Task { await AlarmScheduler.addQuickAlarm(minutes: m); self.animate() }
            }
            napMinutes = nil
            napPull.target = 0
        case .nap(let id):
            if tap { enterBench(id) } else if gesture.startValue < -14 {
                // Dragged back up into the Now-Line: reabsorbed.
                store.delete(id: id)
                CausticHaptics.shared.surfaceTensionPop()
                scheduleSync()
            }
        case .rim:
            if tap { rimTapped?() }
        case .benchPan:
            // Magnetic centre detents softly frame each station.
            let projected = pan.value - Double(v.dx) * 0.25
            pan.target = CausticBenchStation.detent(near: projected, mirrorGap: mirrorGap.value)
        case .benchExit:
            if tap { /* the dark upper horizon: nothing */ }
        case .strings:
            if tap { pluckBench(p, layout: layout) }
            strumLast = nil; strumValue = nil
        case .outerRing, .innerRing:
            if case .bench(let id) = mode, let m = draft[id] {
                draft[id] = nil
                edit(id) { $0.hour = m / 60; $0.minute = m % 60 }
            }
        case .rearMirror:
            guard case .bench(let id) = mode else { break }
            if tap {
                // A tap tips the rear mirror flat (OFF) or back to its last count.
                let n = mirrorTip.value < 0.5 ? 5.0 : 0
                mirrorTip.target = n
                CausticHaptics.shared.magneticClack()
            } else {
                mirrorTip.target = mirrorTip.value.rounded()
                mirrorGap.target = mirrorGap.value.rounded()
            }
            let notch = Int(mirrorTip.target), gap = Int(mirrorGap.target)
            edit(id) { CausticEcho.apply(notch: notch, to: &$0); $0.backupIntervalMinutes = gap }
            // Working the cavity centres the mirror corridor (readouts inside the margins).
            pan.target = CausticBenchStation.echo.dx(gap: mirrorGap.target)
        case .iris:
            guard case .bench(let id) = mode else { break }
            // Working the iris centres its whole 3m–30m rail.
            pan.target = CausticBenchStation.iris.dx
            if tap {
                let raise = irisRaise.target < 0.5
                irisRaise.target = raise ? 1 : 0
                CausticHaptics.shared.snick()
                let m = Int(irisSlide.value.rounded())
                edit(id) { $0.wakeCheckMinutes = raise ? CausticIrisRail.clamp(m) : 0 }
            } else if irisRaise.target > 0.5 {
                irisSlide.target = irisSlide.value.rounded()
                let m = Int(irisSlide.target)
                edit(id) { $0.wakeCheckMinutes = CausticIrisRail.clamp(m) }
            }
        case .flint:
            if flint.value >= 0.85 { fireTest() }
            flint.target = 0
        case .fuse:
            if tap { abortTest() }
        case .plinth:
            if tap { setFocus(.inscribe); CausticHaptics.shared.stoneThud(0.4) }
        case .socket(let i):
            socketEnded(i, tap: tap, velocity: v)
        case .turret:
            if tap, let pick = turretPick(at: p, layout: layout) {
                turretAngle.target = Double(pick)
                lockTurret(pick)
            } else if tap {
                setFocus(.none)
            } else {
                let pick = Int(turretAngle.value.rounded())
                turretAngle.target = Double(pick)
                lockTurret(pick)
            }
        case .closeUp(let i):
            if tap, i < 0 { setFocus(.none) }
            difficultyLift.target = difficultyLift.value.rounded()
        case .closeFeature(let i, let feature):
            guard tap, case .bench(let id) = mode else { break }
            switch feature {
            case "pinhole": setFocus(.obscura(i))
            case "grating": setFocus(.slit(i))
            case "slate": setFocus(.etch(i))
            case "shutter": exposeObscura()
            case "torch": toggleTorch()
            case "pin":
                // Base pin: toggles "Any Code" (Easy) against the saved code.
                edit(id) { c in c.missions[i].difficulty = c.missions[i].difficulty == .easy ? .normal : .easy }
                CausticHaptics.shared.uprightClick()
            default: break
            }
        case .benchPrism:
            guard case .bench(let id) = mode else { break }
            if gutterStress > 0.6 {
                deletePrism(id, at: p)
            } else if gesture.axis == 1, abs(v.dx) > 500 {
                toggleArmed(id)
            }
            dragLift[id] = nil
        case .archiveScroll:
            archiveVelocity = -Double(v.dy)
        case .archiveEdge:
            break
        default:
            break
        }
        gesture.target = .none
    }

    // MARK: Dial (Optical Vernier Loupe)

    private func startDial(_ id: UUID, layout: CausticLayout) {
        guard let prism = layout.prism(id) else { return }
        let others = layout.prisms.filter { $0.config.id != id }.map(\.minute)
        gesture.dialManifold = CausticTimeManifold(anchors: others)
        gesture.dialStartMinute = prism.minute
        gesture.dialAnchorY = Double(gesture.start.y)
        gesture.lastMinute = Int(prism.minute)
        gesture.dialID = id
    }

    private func dial(_ id: UUID, _ p: CGPoint, layout: CausticLayout, now: Date) {
        guard let m = gesture.dialManifold else { return }
        let y = Double(p.y)
        let lipY = layout.size.height - 90
        if y > lipY, !gesture.isNew {
            // Over the front lip: the prism hangs above the Abyss Gutter.
            let stress = ((y - lipY) / 60).clamped(0, 1)
            if Int(stress * 6) != Int(gutterStress * 6) { CausticHaptics.shared.crystalStress(Float(stress)) }
            gutterStress = stress
            dragLift[id] = (y - lipY) / gesture.scale
            return
        }
        gutterStress = 0
        dragLift[id] = nil
        let speed = abs(Double(gesture.velocity.dy))
        // Slow (< 25 pt/s for 120 ms) → the cylindrical loupe sweeps over the meridian.
        if speed < 25 {
            if gesture.slowSince == nil { gesture.slowSince = now }
        } else if speed > 60 {
            gesture.slowSince = nil
        }
        let slow = gesture.slowSince.map { now.timeIntervalSince($0) >= 0.12 } ?? false
        if slow, loupe.target < 2 {
            engageLoupe(id, y: y)
        } else if !slow, speed > 60, loupe.target > 2 {
            loupe.target = 1
            gesture.dialStartMinute = Double(draft[id] ?? Int(gesture.dialStartMinute))
            gesture.dialAnchorY = y
        }
        var minute: Int
        if loupe.target > 2 {
            // 12× over a 10-minute slice: individual minutes fan open.
            let ppm = m.density(loupeMinute) * loupe.target * gesture.scale
            let raw = gesture.dialStartMinute + (y - gesture.dialAnchorY) / max(ppm, 1)
            minute = Int(CausticTimeManifold.wrap(raw.rounded()))
            if abs(CausticTimeManifold.cyclic(loupeMinute, Double(minute))) > 4.5 { loupeMinute = Double(minute) ; gesture.dialStartMinute = Double(minute); gesture.dialAnchorY = y }
            if minute != gesture.lastMinute { CausticHaptics.shared.escapement(minute: minute % 60) }
        } else {
            // Fast drags scrub 5-minute detents across hours.
            let pos = m.position(gesture.dialStartMinute) + (y - gesture.dialAnchorY) / gesture.scale
            let raw = m.minute(at: pos)
            minute = Int((raw / 5).rounded()) * 5 % 1440
            if minute != gesture.lastMinute { CausticHaptics.shared.coarseDetent() }
        }
        gesture.lastMinute = minute
        draft[id] = minute
    }

    /// Opens the Vernier loupe over the dialled minute (gain keeps ≥ 14 pt/min).
    private func engageLoupe(_ id: UUID, y: Double) {
        guard let m = gesture.dialManifold else { return }
        loupeMinute = Double(draft[id] ?? Int(gesture.dialStartMinute))
        loupe.target = CausticTimeManifold.loupeGain(density: m.density(loupeMinute), scale: gesture.scale)
        gesture.dialStartMinute = loupeMinute
        gesture.dialAnchorY = y
        gesture.slowSince = nil
        CausticHaptics.shared.escapement(minute: Int(loupeMinute) % 60)
    }

    /// Runs every frame from `tick`: a thumb held still on a dialled prism for
    /// 120 ms opens the loupe even though no drag events arrive.
    func loupeWatchdog(now: Date) {
        guard touchDown, let id = gesture.dialID, gesture.dialManifold != nil, loupe.target < 2, gutterStress == 0,
              now.timeIntervalSince(gesture.lastTime) >= 0.12 else { return }
        switch gesture.target {
        case .prism where gesture.axis == 2: break           // dialling an existing prism
        case .floor where gesture.longPressed && embryo?.id == id: break   // dialling a new one
        default: return
        }
        engageLoupe(id, y: Double(gesture.last.y))
    }

    private func endDial(_ id: UUID, layout: CausticLayout) {
        if gutterStress > 0.6, !gesture.isNew {
            deletePrism(id, at: gesture.last)
            return
        }
        dragLift[id] = nil
        if let m = draft[id] {
            draft[id] = nil
            if embryo?.id == id { embryo?.hour = m / 60; embryo?.minute = m % 60 } else {
                edit(id) { $0.hour = m / 60; $0.minute = m % 60 }
            }
            CausticHaptics.shared.uprightClick()
        }
    }

    // MARK: Creating

    private func createPrism(at p: CGPoint, layout: CausticLayout) {
        guard let minute = layout.minute(atScreen: p) else { return }
        gesture.longPressed = true
        gesture.isNew = true
        var c = AlarmConfig()
        let m = Int((minute / 5).rounded()) * 5 % 1440
        c.hour = m / 60
        c.minute = m % 60
        c.weekdays = []
        c.missions = []
        c.enabled = true
        embryo = c
        rise[c.id] = { var s = CausticSpring(0, omega: 9); s.target = 1; return s }()
        tip[c.id] = CausticSpring(0, omega: 13)
        heat.value = 0.2; heat.target = 1
        heatPoint = p
        CausticHaptics.shared.meniscusRise()
        let others = layout.prisms.map(\.minute)
        gesture.dialManifold = CausticTimeManifold(anchors: others)
        gesture.dialStartMinute = Double(m)
        gesture.dialAnchorY = Double(p.y)
        gesture.lastMinute = m
        gesture.dialID = c.id
        animate()
    }

    private func commitEmbryo(_ e: AlarmConfig) {
        var c = e
        if let m = draft[c.id] { c.hour = m / 60; c.minute = m % 60; draft[c.id] = nil }
        embryo = nil
        store.upsert(c)
        CausticHaptics.shared.uprightClick()
        heat.target = 0
        scheduleSync(requestAuthorization: true)
    }

    // MARK: Arming, days, deletion

    func toggleArmed(_ id: UUID) {
        guard let c = config(id) else { return }
        let armed = !c.enabled
        var s = tip[id] ?? CausticSpring(c.enabled ? 0 : 1, omega: 13)
        s.target = armed ? 0 : 1
        tip[id] = s
        CausticHaptics.shared.magneticClack()
        edit(id) { $0.enabled = armed }
        if armed { scheduleSync(requestAuthorization: true) }
        animate()
    }

    func pluck(_ id: UUID, _ k: Int) {
        let day = Weekday.mondayFirst[k]
        edit(id) { c in
            if c.weekdays.contains(day) { c.weekdays.remove(day) } else { c.weekdays.insert(day) }
        }
        stringFlash[k] = Date()
        CausticHaptics.shared.harpPluck(dayIndex: k)
        animate()
    }

    private func setDay(_ id: UUID, _ k: Int, _ on: Bool) {
        let day = Weekday.mondayFirst[k]
        guard let c = config(id), c.weekdays.contains(day) != on else { return }
        edit(id) { c in if on { c.weekdays.insert(day) } else { c.weekdays.remove(day) } }
        stringFlash[k] = Date()
        CausticHaptics.shared.harpPluck(dayIndex: k)
    }

    /// Strumming across strings in one sweep clamps (or releases) each one crossed.
    private func strum(_ id: UUID, stringIndexAt x: (Int) -> Double, p: CGPoint) {
        guard let c = config(id) else { return }
        let k = (0..<7).min { abs(x($0) - Double(p.x)) < abs(x($1) - Double(p.x)) }!
        guard abs(x(k) - Double(p.x)) < 12 else { return }
        if strumValue == nil { strumValue = !c.weekdays.contains(Weekday.mondayFirst[k]) }
        guard strumLast != k else { return }
        let from = strumLast ?? k
        for j in min(from, k)...max(from, k) { setDay(id, j, strumValue!) }
        strumLast = k
    }

    private func strumOverview(_ id: UUID, _ p: CGPoint, layout: CausticLayout) {
        guard let prism = layout.prism(id) else { return }
        strum(id, stringIndexAt: { k in Double(layout.camera.point(layout.floor(x: layout.stringX[k], linear: prism.linear, lift: 14)).x) }, p: p)
    }

    /// Screen x of each Day-String where it crosses the brass bridge crest —
    /// exactly the point drawn under the finger.
    func bridgeStringXs(layout: CausticLayout) -> [Double] {
        let r = CausticBenchRenderer(layout: layout, scene: self, now: Date())
        return (0..<7).map { k in
            let dx = (layout.stringX[k] - layout.benchOrigin.x) / max(layout.bench, 0.01)
            return Double(layout.camera.point(r.at(dx, CausticBenchStation.bridgeDY, r.bridgeLift(dx))).x)
        }
    }

    private func strumBench(_ p: CGPoint, layout: CausticLayout) {
        guard case .bench(let id) = mode else { return }
        let xs = bridgeStringXs(layout: layout)
        strum(id, stringIndexAt: { xs[$0] }, p: p)
    }

    private func pluckBench(_ p: CGPoint, layout: CausticLayout) {
        guard case .bench(let id) = mode else { return }
        let xs = bridgeStringXs(layout: layout)
        let k = (0..<7).min { abs(xs[$0] - Double(p.x)) < abs(xs[$1] - Double(p.x)) }!
        pluck(id, k)
    }

    func deletePrism(_ id: UUID, at point: CGPoint) {
        guard let c = config(id) else { return }
        CausticHaptics.shared.fracture()
        dust = (point, Date(), c.enabled ? CausticPalette.amber : CausticPalette.slate)
        ember = (c, CGPoint(x: point.x, y: size.height - 70), Date().addingTimeInterval(3))
        if case .bench = mode { riseToZenith() }
        dragLift[id] = nil
        store.delete(id: id)
        scheduleSync()
        animate()
    }

    // MARK: Sockets & turret

    private func socketEnded(_ i: Int, tap: Bool, velocity v: CGVector) {
        guard case .bench(let id) = mode, let cfg = config(id) else { return }
        if let d = crystalDrag, d.from == i {
            // Drop into the nearest occupied-range socket.
            let x = CausticBenchStation.socketDX[i] + d.dx
            let to = (0..<max(cfg.missions.count, 1)).min { abs(CausticBenchStation.socketDX[$0] - x) < abs(CausticBenchStation.socketDX[$1] - x) } ?? i
            crystalDrag = nil
            socketGlide = [:]
            if to != i {
                edit(id) { c in let m = c.missions.remove(at: i); c.missions.insert(m, at: to) }
                CausticHaptics.shared.glassLatch()
            }
            return
        }
        let occupied = cfg.missions.indices.contains(i)
        if occupied, abs(v.dy) > 500, v.dy < 0 || gesture.axis == 2 {
            // Flicked off the beam rail: lifts out and dissolves.
            dissolving = (i, Date())
            CausticHaptics.shared.crystalSwell(steps: 1)
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(560))
                self?.edit(id) { c in if c.missions.indices.contains(i) { c.missions.remove(at: i) } }
                self?.animate()
            }
            animate()
            return
        }
        guard tap else { return }
        let doubleTap = gesture.lastTapTarget == .socket(i) && Date().timeIntervalSince(gesture.lastTapTime) < 0.35
        if !occupied || doubleTap {
            turretSelection = occupied ? (CausticSpec.turretOrder.firstIndex(of: cfg.missions[i].kind) ?? 0) : 0
            turretAngle.value = Double(turretSelection); turretAngle.target = turretAngle.value
            turretRise.value = 0
            setFocus(.turret(min(i, cfg.missions.count)))
            CausticHaptics.shared.stoneThud(0.6)
        } else {
            difficultyLift.value = Double(Difficulty.allCases.firstIndex(of: cfg.missions[i].difficulty) ?? 1)
            difficultyLift.target = difficultyLift.value
            setFocus(.closeUp(i))
            CausticHaptics.shared.glassLatch()
        }
    }

    private func glideNeighbours(dragging i: Int, dx: Double) {
        let x = CausticBenchStation.socketDX[i] + dx
        for j in 0..<4 where j != i {
            let base = CausticBenchStation.socketDX[j]
            var target = 0.0
            if j > i, x > base - 50 { target = -100 }
            if j < i, x < base + 50 { target = 100 }
            var s = socketGlide[j] ?? CausticSpring(0, omega: 14)
            s.target = target
            socketGlide[j] = s
        }
    }

    private func turretPick(at p: CGPoint, layout: CausticLayout) -> Int? {
        guard case .turret(let socket) = focus else { return nil }
        let r = CausticBenchRenderer(layout: layout, scene: self, now: Date())
        let centre = r.at(CausticBenchStation.socketDX[socket], 0, 0)
        let n = CausticSpec.turretOrder.count
        var best: (Int, Double)?
        for i in 0..<n {
            let a = .pi / 2 + (Double(i) - turretAngle.value) / Double(n) * 2 * .pi
            let s = layout.camera.point(centre + V3(cos(a) * 58, sin(a) * 58, 10))
            let d = hypot(p.x - s.x, p.y - s.y)
            if d < 34, best == nil || d < best!.1 { best = (i, d) }
        }
        return best?.0
    }

    private func lockTurret(_ pick: Int) {
        guard case .turret(let socket) = focus, case .bench(let id) = mode else { return }
        let n = CausticSpec.turretOrder.count
        let kind = CausticSpec.turretOrder[((pick % n) + n) % n]
        edit(id) { c in
            if c.missions.indices.contains(socket) {
                c.missions[socket] = MissionStep(kind: kind, difficulty: c.missions[socket].difficulty)
            } else if c.missions.count < AlarmConfig.maxMissions {
                c.missions.append(MissionStep(kind: kind))
            }
        }
        CausticHaptics.shared.crystalSwell(steps: 2)
        turretRise.target = 0
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            if case .turret = self?.focus { self?.setFocus(.none) }
        }
    }

    // MARK: Test alarm

    private func fireTest() {
        CausticHaptics.shared.magneticClack()
        let ends = Date().addingTimeInterval(10)
        fuseEnd = ends
        // Test the alarm on the bench: its own label and chain, frozen under this test's own
        // identity. A new test supersedes an earlier one, withdrawn under its identity.
        var tested: AlarmConfig?
        if case .bench(let id) = mode { tested = config(id) }
        if let old = testID { AlarmScheduler.withdrawTest(id: old) }
        let id = UUID()
        testID = id
        Task { [weak self, tested] in
            await AlarmScheduler.requestAuthorization()
            do {
                try await AlarmScheduler.scheduleTestAlarm(for: tested, id: id, in: max(ends.timeIntervalSinceNow, 1))
            } catch {
                guard let self, self.testID == id else { return }
                guard Self.canSimulateTest else { FoilTestChain.discard(id: id); return }
                // No real alarm can ring here (the simulator): open the test's chain when the
                // fuse burns out, exactly as its Mission button would.
                try? await Task.sleep(for: .seconds(max(ends.timeIntervalSinceNow, 0)))
                guard self.testID == id, self.fuseEnd == nil || self.fuseEnd == ends else { return }
                AlarmScheduler.beginTest(id: id)
            }
        }
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            for _ in 0..<10 {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, self.fuseEnd != nil else { return }
                CausticHaptics.shared.heartbeat()
            }
        }
        animate()
    }

    /// Where no real alarm can ring (the simulator), a test opens its chain in place.
    nonisolated static var canSimulateTest: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    private func abortTest() {
        fuseEnd = nil
        heartbeatTask?.cancel()
        if let id = testID { AlarmScheduler.withdrawTest(id: id) }
        testID = nil
        CausticHaptics.shared.dullThud()
        animate()
    }

    // MARK: Archive

    /// The close lip of the well: the whole header (≤ 230 pt) or anything above the first plate.
    nonisolated static func archiveCloseZone(_ p: CGPoint, headerBottom: Double) -> Bool {
        Double(p.y) < max(230, headerBottom)
    }

    /// A downward pull that starts with the rack at its top and overshoots 65 pt closes the well.
    nonisolated static func archiveOverscrollCloses(startScroll: Double, dy: Double) -> Bool {
        startScroll - dy < -65 && startScroll <= 0.5
    }


    private func popPlate(at p: CGPoint, layout: CausticLayout) {
        let records = Array(store.state.history.reversed())
        let r = CausticArchiveRenderer(layout: layout, scene: self, records: records, now: Date())
        guard let i = r.plateIndex(at: p) else { return }
        let id = records[i].id
        if popped != id {
            popped = id
            popT.value = 0; popT.target = 1
            CausticHaptics.shared.glassLatch()
        }
    }
}
