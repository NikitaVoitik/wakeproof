import SwiftUI
import simd

/// The Bench (34° low oblique macro view) along one alarm's left-to-right
/// light path (§4 Editing), built as real machined objects:
///
///   [ECHO CAVITY] ─▶ [PRIMARY PRISM] ─▶ [I] ─▶ [II] ─▶ [III] ─▶ [IV] ─▶ [WAKE-UP IRIS]
///
/// Vertical hierarchy around the prism, back to front: Day-Strings taut over
/// the curved brass bridge (letters above its crest) → the prism → its
/// readout projected in front of the ridge → the inner crystal minute ring and
/// the outer knurled brass hour ring → the inscribed basalt plinth. Every
/// station unfolds continuously out of the overview as the camera swoops
/// down (`u` = swoop progress).
@MainActor
struct CausticBenchRenderer {
    let layout: CausticLayout
    let scene: CausticScene
    let now: Date

    private var cam: CausticCamera { layout.camera }
    private var u: Double { layout.bench }

    static let innerRing = 64.0
    static let outerRing = 78.0
    static let outerRingW = 7.0
    static let hourNumeralR = 95.0
    static let readoutDY = 36.0
    static let socketR = 19.0
    static let irisRadius = 30.0
    /// Height of the single optical beam above the bench; the iris aperture is centred on it.
    static let beamZ = 31.5
    static let turretR = 58.0
    static let plinthHalf = 84.0

    /// World point of a bench station element, unfolding with the swoop.
    func at(_ dx: Double, _ dy: Double, _ lift: Double) -> V3 {
        layout.benchPoint(dx * u, dy * u, lift * max(u, 0.2))
    }

    /// Local frame standing on the bench at a station (x along the beam, y towards the viewer, z up).
    func frame(_ dx: Double, _ dy: Double, _ lift: Double = 0) -> simd_float4x4 {
        CausticMatrix.frame(at(dx, dy, lift), V3(1, 0, 0), V3(0, 1, 0), V3(0, 0, 1))
    }

    private var fade: Double { min(1, u * 1.4) * (1 - layout.archive) * max(0, 1 - scene.missionT.value * 1.35) }

    /// Which socket (if any) the camera is isolating; its neighbours recede.
    private var isolated: Int? {
        switch scene.focus {
        case .closeUp(let i), .turret(let i), .obscura(let i), .slit(let i), .etch(let i): i
        default: nil
        }
    }

    func build(_ d: inout CausticDrawList) {
        guard u > 0.01, fade > 0.01, let id = layout.focusedID, let prism = layout.prism(id) else { return }
        let cfg = prism.config
        let a = Float(fade)
        // Everything but the isolated socket recedes while the camera pushes in.
        var away: Float = 1
        if isolated != nil {
            let k: Double
            if case .turret = scene.focus { k = scene.turretRise.value } else { k = scene.closeT.value }
            away = Float(1 - k.clamped(0, 1))
        }
        d.edgeFade = 12
        defer { d.edgeFade = nil }
        bridge(cfg, &d, a * away)
        echoCavity(cfg, &d, a * away)
        micrometer(cfg, &d, a * away)
        beam(cfg, &d, a * away)
        flint(&d, a * away)
        sockets(cfg, &d, a, away: away)
        iris(cfg, &d, a * away)
        plinth(cfg, &d, a * away)
        turret(&d, a)
        optics(&d, a)
    }

    // MARK: Day-String bridge (curved brass) with the day letters above its crest

    func bridgeLift(_ x: Double) -> Double { 4 + 21 * cos(max(-1, min(1, x / 100)) * .pi / 2) }

    private func bridge(_ cfg: AlarmConfig, _ d: inout CausticDrawList, _ a: Float) {
        let y = CausticBenchStation.bridgeDY
        let arc = stride(from: -100.0, through: 100, by: 5).map { at($0, y, bridgeLift($0)).f }
        d.mesh(.identity, .brass(polish: 0.26, brushed: 0.8), alpha: a) { $0.tube(arc, radius: 2.6, sides: 10) }
        for x in [-100.0, 100] {
            d.add(.cylinder, frame(x, y) * CausticMatrix.scale(F3(3.4, 3.4, 6)), .brass(polish: 0.35, brushed: 0.3), alpha: a)
        }
        for (k, name) in CausticLayout.stringNames.enumerated() {
            let x = (layout.stringX[k] - layout.benchOrigin.x) / max(u, 0.01)
            let on = cfg.weekdays.contains(Weekday.mondayFirst[k])
            // Tuning pin where the string terminates in front of the bridge.
            d.add(.cylinder, frame(x, y + 9, 0) * CausticMatrix.scale(F3(1.6, 1.6, 5)), .brass(polish: 0.3), alpha: a)
            let crest = at(x, y, bridgeLift(x) + 3.4)
            if on {
                d.sphere(crest, 2.6, cfg.enabled ? .light(CausticLight.gold * 1.7) : .smoked(opacity: 0.8), alpha: a)
                if cfg.enabled { d.point(crest, size: 7, color: CausticLight.amber * 0.9, alpha: a) }
            }
            d.anamorphic(name, .engraved, at: at(x, y, bridgeLift(x) + 13), a: V3(1, 0, 0), b: V3(0, 0, -1),
                         points: 9.5, color: on ? CausticLight.gold * 1.3 : CausticLight.brassLit * 0.55, alpha: a, weight: on ? 0.5 : 0.1)
        }
        if cfg.weekdays.isEmpty {
            // Engraved on the stone inside the compass halo's front arc, clear of the day letters.
            d.anamorphic("ONCE · NEXT OCCURRENCE", .engraved, at: at(0, 124, 0), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 6.5,
                         color: CausticLight.brassLit * 0.9, alpha: a)
        }
    }

    // MARK: Fabry-Pérot Echo Cavity

    private func echoCavity(_ cfg: AlarmConfig, _ d: inout CausticDrawList, _ a: Float) {
        let notch = scene.mirrorTip.value
        let gap = scene.mirrorGap.value
        let front = CausticBenchStation.frontMirrorDX
        let rear = CausticBenchStation.rearMirrorDX(gap: gap)
        let farthest = CausticBenchStation.rearMirrorDX(gap: 5)
        let infinity = notch > 20.5
        let off = notch < 0.5
        // Cast-iron detent rail and the five interval stops.
        d.mesh(frame((front + farthest) / 2, 24), .castIron, alpha: a) { b in
            b.box(F3(0, 0, 0.7), F3(Float((front - farthest) / 2 + 8), 1.4, 0.7), chamfer: 0.4)
        }
        for i in 1...5 {
            let x = CausticBenchStation.rearMirrorDX(gap: Double(i))
            let sel = Int(gap.rounded()) == i
            d.line([at(x, 20, 1.5), at(x, 30, 0.4)], width: sel ? 1.3 : 0.7, color: CausticLight.brassLit * (sel ? 1.2 : 0.6), alpha: a, soft: 0.5)
            d.anamorphic("\(i)m", .readout, at: at(x, 40, 0), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 7.5,
                         color: CausticLight.brassLit * (sel ? 1.1 : 0.55), alpha: a)
        }
        // Mirrors yawed 32° towards the bench so both silvered faces read; kept parallel.
        let yaw = 32.0 * .pi / 180
        func mirror(_ x: Double, tilt: Double, lit: Float) {
            let base = frame(x, 0) * CausticMatrix.rotate(yaw, F3(0, 0, 1)) * CausticMatrix.rotate(-tilt * .pi / 2 * 0.92, F3(0, 1, 0))
            d.mesh(base, .mirror, alpha: a) { $0.box(F3(0, 0, 30), F3(1.4, 24, 26), chamfer: 0.6, part: 3) }
            d.mesh(base, .brass(polish: 0.3, brushed: 0.6), alpha: a) { b in
                b.box(F3(0, 0, 2), F3(3.2, 27, 2), chamfer: 0.8)
                b.box(F3(0, 0, 57.5), F3(2.4, 26, 1.6), chamfer: 0.6)
                b.box(F3(0, -25.5, 30), F3(2.4, 1.6, 27), chamfer: 0.6)
                b.box(F3(0, 25.5, 30), F3(2.4, 1.6, 27), chamfer: 0.6)
            }
            // Silver tilt edge catching the light.
            let e0 = base * F4(1.6, -23, 56, 1), e1 = base * F4(1.6, 23, 56, 1)
            d.line([V3(Double(e0.x), Double(e0.y), Double(e0.z)), V3(Double(e1.x), Double(e1.y), Double(e1.z))],
                   width: 0.8, color: CausticLight.nowSilver * lit, alpha: a * 0.7, soft: 0.6)
        }
        mirror(front, tilt: 0, lit: 0.6)
        mirror(rear, tilt: off ? 1 : 0, lit: Float(0.3 + min(notch, 20) / 40))
        // Light slits bouncing down the corridor.
        if !off {
            let count = infinity ? 40 : Int(notch.rounded())
            for i in 0..<count {
                let f = infinity ? 1 - pow(0.88, Double(i + 1)) : Double(i + 1) / Double(count + 1)
                let x = front - (front - rear) * f
                let fadeI = Float(infinity ? pow(0.93, Double(i)) : pow(0.9, Double(i)))
                let h = 48 * (infinity ? (1 - f * 0.85) : 1)
                d.line([at(x, 0, 8 + (52 - h) / 2), at(x, 0, 8 + (52 + h) / 2)], width: 1.0, color: CausticLight.amber * 1.3,
                       alpha: a * fadeI, soft: 1.6)
            }
        }
        if infinity {
            d.spark(at((front + rear) / 2, 0, 34), size: 2.5, fire: CausticLight.gold, intensity: 1, alpha: a)
        }
        // Centred under the rail and mirror corridor, well clear of the flint lever.
        let readoutX = min((front + rear) / 2, (front + farthest) / 2 + 16)
        d.anamorphic(CausticEcho.readout(for: cfg), .readout, at: at(readoutX, 58, 0), a: V3(1, 0, 0), b: V3(0, 1, 0),
                     points: 10, color: CausticEcho.notch(for: cfg) == 0 ? CausticLight.slate * 1.4 : CausticLight.gold * 1.5, alpha: a, weight: 0.6)
    }

    // MARK: Concentric Optical Micrometer

    private func micrometer(_ cfg: AlarmConfig, _ d: inout CausticDrawList, _ a: Float) {
        let minuteOfDay = scene.draft[cfg.id] ?? (cfg.hour * 60 + cfg.minute)
        let hour = minuteOfDay / 60, minute = minuteOfDay % 60
        let centre = frame(0, 0, 0)
        // Outer knurled brass hour ring.
        let ro = Float(Self.outerRing), rw = Float(Self.outerRingW)
        d.mesh(centre, .brass(polish: 0.3, brushed: 0.2, knurl: 120), alpha: a) {
            $0.lathe([(ro, 0), (ro + rw, 0), (ro + rw, 2.6), (ro + rw - 0.8, 3.4), (ro + 0.8, 3.4), (ro, 2.6), (ro, 0)], segments: 120)
        }
        // Hour index notches cut into its top face (current hour at the front).
        for h in 0..<24 {
            let ang = .pi / 2 + Double(h - hour) / 24 * 2 * .pi
            let r0 = Self.outerRing + 1.5, r1 = Self.outerRing + Self.outerRingW - 1.5
            let lit = h == hour
            d.line([at(cos(ang) * r0, sin(ang) * r0, 3.5), at(cos(ang) * r1, sin(ang) * r1, 3.5)], width: lit ? 1.2 : 0.6,
                   color: lit ? CausticLight.gold * 1.3 : F3(0.004, 0.004, 0.005), alpha: a, ink: !lit, soft: 0.3)
        }
        // Hour numerals on the front arc only, outside the ring (they never reach the plinth).
        for dh in -2...2 {
            let h = ((hour + dh) % 24 + 24) % 24
            let ang = .pi / 2 + Double(dh) / 24 * 2 * .pi
            let r = Self.hourNumeralR
            let current = dh == 0
            d.anamorphic(String(format: "%02d", h), .readout, at: at(cos(ang) * r, sin(ang) * r, 0), a: V3(1, 0, 0), b: V3(0, 1, 0),
                         points: current ? 9.5 : 7, color: current ? CausticLight.gold * 1.2 : CausticLight.brassLit * Float(0.75 - 0.15 * Double(abs(dh))),
                         alpha: a, weight: current ? 0.6 : 0)
        }
        // Inner crystal vernier ring with 60 single-minute detents.
        d.add(.torus(3), centre * CausticMatrix.translate(V3(0, 0, 1.8)) * CausticMatrix.scale(Float(Self.innerRing)),
              .crystal(fire: CausticLight.amber, glow: 0.3, opacity: 0.4), alpha: a)
        for m in 0..<60 {
            let ang = .pi / 2 + Double(m - minute) / 60 * 2 * .pi
            let r1 = Self.innerRing - (m % 5 == 0 ? 7 : 3.5)
            let lit = m == minute
            d.line([at(cos(ang) * (Self.innerRing - 2.5), sin(ang) * (Self.innerRing - 2.5), 0.3), at(cos(ang) * r1, sin(ang) * r1, 0.3)],
                   width: lit ? 1.5 : (m % 5 == 0 ? 0.7 : 0.45), color: lit ? CausticLight.gold * 1.4 : CausticLight.nowSilver * 0.3, alpha: a, soft: lit ? 1.2 : 0.3,
                   refracted: true)
        }
        // Razor caustic numerals projected in front of the ridge (the fuse countdown replaces them).
        if scene.fuseEnd == nil {
            d.anamorphic(String(format: "%02d:%02d", hour, minute), .readout, at: at(0, Self.readoutDY, 0), a: V3(1, 0, 0), b: V3(0, 1, 0),
                         points: 21, color: cfg.enabled ? CausticLight.gold * 1.25 : CausticLight.slate, alpha: a, weight: 0.5)
            if !cfg.enabled {
                d.anamorphic("DISARMED · FLICK UPRIGHT", .engraved, at: at(0, Self.readoutDY + 14, 0), a: V3(1, 0, 0), b: V3(0, 1, 0),
                             points: 6, color: CausticLight.slate, alpha: a)
            }
        }
    }

    // MARK: Beam

    private func beam(_ cfg: AlarmConfig, _ d: inout CausticDrawList, _ a: Float) {
        guard cfg.enabled else { return }
        let end = cfg.wakeCheckMinutes > 0 ? irisDX(cfg) : CausticBenchStation.socketDX[3] + 60
        // Leaves the prism's exit crown exactly where its trapped core ends.
        let from = CausticZenithRenderer.benchExitX(height: layout.prism(layout.focusedID ?? cfg.id)?.height ?? 38)
        // One crisp beam on the optical axis; when the iris is up it runs through
        // the aperture centre and a short tail exits behind it.
        let tail = cfg.wakeCheckMinutes > 0 && scene.irisRaise.value > 0.5 ? 22.0 : 0
        d.line([at(from, 0, Self.beamZ), at(end + tail, 0, Self.beamZ)], width: 1.4, color: CausticLight.gold * 1.3, alpha: a, soft: 2.2)
        // Its soft spill on the stone is light, not a second wire (it gives way
        // while an optical instrument is open and fills the glass).
        let spill = a * Float(1 - scene.closeT.value.clamped(0, 1) * (CausticScene.opticsSocket(scene.focus) == nil ? 0 : 1))
        for x in stride(from: from + 30, through: end, by: 70) where spill > 0.01 {
            d.lights.append(.init(position: at(x, 6, 10).f, radius: 46, color: CausticLight.amber * (0.05 * spill)))
        }
    }

    // MARK: Ignition Flint Lever + 10 s spark fuse

    private func flint(_ d: inout CausticDrawList, _ a: Float) {
        let dx = CausticBenchStation.flintDX, dy = CausticBenchStation.flintDY
        let pull = scene.flint.value
        let ang = (0.25 + pull * 0.9) * .pi / 2
        d.mesh(frame(dx, dy), .castIron, alpha: a) { $0.box(F3(0, 0, 2.5), F3(6, 4, 2.5), chamfer: 1) }
        let pivot = at(dx, dy, 4)
        let tip = pivot + V3(-sin(ang) * 26, 0, cos(ang) * 26) * max(u, 0.2)
        d.mesh(.identity, .brass(polish: 0.25, brushed: 0.7), alpha: a) { $0.tube([pivot.f, tip.f], radius: 1.4, sides: 10) }
        d.sphere(tip, 3.6, .brass(polish: 0.2, brushed: 0, knurl: 30), alpha: a)
        if pull > 0.85 { d.spark(tip, size: 2, fire: CausticLight.amber, intensity: 1, alpha: a) }
        d.anamorphic("TEST 10s", .engraved, at: at(dx, dy + 16, 0), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 7,
                     color: CausticLight.brassLit * 0.9, alpha: a)
        // The circular amber spark fuse between the two rings.
        if let end = scene.fuseEnd {
            let left = max(0, end.timeIntervalSince(now))
            let frac = min(1, left / 10)
            let r = (Self.innerRing + Self.outerRing) / 2
            let pts = (0...90).map { i -> V3 in
                let t = -.pi / 2 + 2 * .pi * frac * Double(i) / 90
                return at(cos(t) * r, sin(t) * r, 0.6)
            }
            d.line(pts, width: 1.6, color: CausticLight.gold * 1.4, alpha: a, soft: 2, refracted: true)
            let headA = -.pi / 2 + 2 * .pi * frac
            d.spark(at(cos(headA) * r, sin(headA) * r, 3), size: 2.4, fire: CausticLight.ivory, intensity: 1.2, alpha: a)
            d.anamorphic("\(Int(left.rounded(.up)))", .readout, at: at(0, Self.readoutDY, 0), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 22,
                         color: CausticLight.gold * 1.3, alpha: a, weight: 0.7)
            d.anamorphic("LOCK THE PHONE · TAP RING TO ABORT", .engraved, at: at(0, CausticBenchStation.plinthDY + 28, 0), a: V3(1, 0, 0), b: V3(0, 1, 0),
                         points: 6.5, color: CausticLight.brassLit, alpha: a)
        }
    }

    // MARK: Mission sockets + sculpted crystals

    func socketX(_ i: Int) -> Double {
        CausticBenchStation.socketDX[i] + (scene.socketGlide[i]?.value ?? 0)
    }

    func crystalHeight(_ step: MissionStep, closeLift: Double) -> Double {
        38 * CausticSpec(step).crystalHeight + closeLift * 8
    }

    private func sockets(_ cfg: AlarmConfig, _ d: inout CausticDrawList, _ a: Float, away: Float) {
        let numerals = ["I", "II", "III", "IV"]
        for i in 0..<4 {
            let x = CausticBenchStation.socketDX[i]
            var sa = a * (isolated == i ? 1 : away)
            if CausticScene.opticsSocket(scene.focus) == i { sa *= Float(1 - scene.closeT.value.clamped(0, 1)) }
            let r = Float(Self.socketR)
            d.mesh(frame(x, 0), .brass(polish: 0.3, brushed: 0.2, knurl: 60), alpha: sa) {
                $0.lathe([(r - 4, 2.4), (r - 4, 0.4), (r, 0), (r, 2.4), (r - 0.8, 3.2), (r - 3.2, 3.2), (r - 4, 2.4)], segments: 48)
            }
            d.add(.disc, frame(x, 0, 0.35) * CausticMatrix.scale(F3(r - 4, r - 4, 1)), .obsidian, alpha: sa)
            d.anamorphic(numerals[i], .engraved, at: at(x, -30, 0), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 8.5,
                         color: CausticLight.brassLit * 0.8, alpha: sa)
        }
        if cfg.missions.isEmpty {
            d.anamorphic("NO MISSIONS · DAWN GATE SLIDE", .engraved, at: at(CausticBenchStation.sockets.dx, 40, 0), a: V3(1, 0, 0), b: V3(0, 1, 0),
                         points: 7, color: CausticLight.brassLit * 0.8, alpha: a * away)
        }
        for (i, step) in cfg.missions.enumerated() where i < 4 {
            var x = socketX(i)
            var lift = 0.0
            var alpha = 1.0
            if let drag = scene.crystalDrag, drag.from == i { x = CausticBenchStation.socketDX[i] + drag.dx; lift = 10 }
            if let dis = scene.dissolving, dis.socket == i {
                let t = now.timeIntervalSince(dis.start) / 0.6
                lift = 60 * t; alpha = max(0, 1 - t)
            }
            var closeLift = 0.0
            if case .closeUp(let s) = scene.focus, s == i { closeLift = scene.difficultyLift.value }
            var sa = a * Float(alpha) * (isolated == i ? 1 : away)
            // The open obscura / slit *is* this crystal pushed into: it gives way to the instrument.
            if CausticScene.opticsSocket(scene.focus) == i { sa *= Float(1 - scene.closeT.value.clamped(0, 1)) }
            crystal(step, cfg: cfg, index: i, at: x, lift: lift, closeLift: closeLift, &d, sa)
        }
    }

    private func crystal(_ step: MissionStep, cfg: AlarmConfig, index i: Int, at x: Double, lift: Double, closeLift: Double,
                         _ d: inout CausticDrawList, _ a: Float) {
        let spec = CausticSpec(step)
        let h = crystalHeight(step, closeLift: closeLift) * u
        let model = frame(x, 0, lift + 0.5) * CausticMatrix.scale(F3(Float(h * 0.8), Float(h * 0.8), Float(h)))
        let fire = cfg.enabled ? CausticLight.fire(step.difficulty) : CausticLight.slate * 0.5
        d.add(.crystalGlass(step.kind), model, cfg.enabled ? .crystal(fire: fire, glow: Float(0.6 + 0.25 * Double(spec.facets) / 3), opacity: 0.55) : .smoked(),
              alpha: a)
        d.add(.crystalParts(step.kind), model, .obsidian, alpha: a)
        if cfg.enabled { d.lights.append(.init(position: at(x, 0, h * 0.5).f, radius: 26, color: fire * (0.06 * a))) }
        let foot = at(x, 0, 0)
        let s = Float(layout.arc(of: foot))
        d.shadows.append(.init(a: F2(Float(foot.x) - 6, s + 4), b: F2(Float(foot.x) + 6, s + 4), width: Float(h * 0.3), darkness: 0.6 * a))
        // Kind-specific state, physically in the crystal.
        switch step.kind {
        case .photo where cfg.photoID != nil:
            d.sphere(at(x, h * 0.38, h * 0.55 + lift), h * 0.035, .light(CausticLight.ivory * 0.7), alpha: a)
        case .scan:
            if cfg.scanPayload != nil {
                for k in 0..<6 {
                    let z = h * (0.2 + Double(k) * 0.11) + lift
                    d.line([at(x - h * 0.17, h * 0.1, z), at(x + h * 0.17, h * 0.1, z)], width: Float(0.5 + Double(k % 3) * 0.3),
                           color: CausticLight.gold * 1.2, alpha: a, soft: 1)
                }
            }
            let pinUp = step.difficulty == .easy
            d.add(.cylinder, frame(x + h * 0.32, 0, lift) * CausticMatrix.scale(F3(1.4, 1.4, pinUp ? 13 : 4)),
                  pinUp ? .light(CausticLight.gold * 1.3) : .brass(polish: 0.3), alpha: a)
        case .typing:
            // A soft warm rake from above-front so the honed slate face reads as stone.
            d.lights.append(.init(position: at(x, h * 0.06 + 22, h * 0.52 + lift + 5).f, radius: 46,
                                  color: (CausticLight.candle * 0.4 + CausticLight.ivory * 0.6) * (1.15 * a), skipsFloor: true, skipsGlass: true))
            guard cfg.typingPhrase != nil else { break }
            d.ring(at(x, h * 0.07, h * 0.48 + lift), radius: h * 0.2, a: V3(1, 0, 0), b: V3(0, 0, 1), segments: 4, from: .pi / 4, to: .pi / 4 + 2 * .pi,
                   width: 0.6, color: CausticLight.gold * 1.2, alpha: a)
        default:
            break
        }
        // Floor-projected parameters beside the base (yielding to an open instrument on this crystal).
        switch scene.focus {
        case .obscura(let s), .slit(let s), .etch(let s):
            if s == i {
                if case .etch = scene.focus { etchSlate(at: x, height: h, lift: lift, &d, a) }
                return
            }
        default: break
        }
        d.anamorphic(CausticSpec.turretName(step.kind), .engraved, at: at(x, 32, 0), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 7.5,
                     color: CausticLight.ivory * 0.85, alpha: a)
        d.anamorphic(spec.readout, .readout, at: at(x, 45, 0), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 6.5, color: fire * 1.2, alpha: a,
                     maxWidth: 84)
        guard case .closeUp(let s) = scene.focus, s == i else { return }
        // Difficulty detents etched up a brass gauge beside the crystal.
        let gx = x + 30
        d.add(.cylinder, frame(gx, -2) * CausticMatrix.scale(F3(1.2, 1.2, 72)), .brass(polish: 0.3, brushed: 0.8), alpha: a)
        for (k, name) in ["EASY", "MEDIUM", "HARD"].enumerated() {
            let level = Difficulty.allCases[k]
            let on = level == step.difficulty
            let z = 14 + Double(k) * 24
            d.sphere(at(gx, -2, z), on ? 2.6 : 1.8, on ? .light(CausticLight.fire(level) * 1.5) : .brass(polish: 0.35), alpha: a)
            d.anamorphic(name, .engraved, at: at(gx + 6, -2, z), a: V3(1, 0, 0), b: V3(0, 0, -1), points: on ? 8 : 6.5,
                         color: on ? CausticLight.fire(level) * 1.4 : CausticLight.brassLit * 0.6, alpha: a, anchor: .leading, weight: on ? 0.5 : 0)
        }
        let hint: String
        switch step.kind {
        case .photo: hint = cfg.photoID == nil ? "TAP PINHOLE TO EXPOSE YOUR SPOT" : "TAP PINHOLE TO RE-EXPOSE"
        case .scan: hint = step.difficulty == .easy ? "PIN UP · ANY CODE · TAP PIN" : cfg.scanPayload == nil ? "TAP GRATING TO SCAN YOUR CODE" : "TAP GRATING TO RESCAN · TAP PIN FOR ANY"
        case .typing: hint = "TAP SLATE TO ETCH YOUR PHRASE"
        default: hint = "DRAG UP / DOWN · TWIST BASE RING"
        }
        d.anamorphic(hint, .engraved, at: at(x, 60, 0), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 6.5, color: CausticLight.brassLit, alpha: a)
    }

    /// The laser etching the wake-up phrase onto the Typing crystal's slate:
    /// SDF light burnt onto a standing plane right above the crystal, with the
    /// prompt engraved on the stone in front of it.
    private func etchSlate(at x: Double, height h: Double, lift: Double, _ d: inout CausticDrawList, _ a: Float) {
        let draft = scene.etchDraft
        let flash = scene.engraveFlash.map { Float(max(0, 1 - Date().timeIntervalSince($0) / 0.5)) } ?? 0
        let up = V3(0, 0, -1), along = V3(1, 0, 0)
        d.anamorphic("ETCH YOUR WAKE-UP PHRASE", .engraved, at: at(x, -4, h + lift + 34), a: along, b: up, points: 8,
                     color: CausticLight.brassLit * 0.9, alpha: a, weight: 0.3)
        let text = draft.isEmpty ? "BUILT-IN PHRASES" : draft + "▏"
        let maxW = cam.size.width - 48
        d.anamorphic(text, .readout, at: at(x, -4, h + lift + 18), a: along, b: up, points: draft.count > 26 ? 11 : 15,
                     color: (draft.isEmpty ? CausticLight.brass : CausticLight.gold) * (1.2 + 0.8 * flash), alpha: a, weight: 0.5,
                     maxWidth: maxW)
        // The burning laser spot at the end of the line.
        if !draft.isEmpty {
            d.point(at(x, -4, h + lift + 18), size: Float(3 + 4 * flash), color: CausticLight.ivory * (0.6 + 1.4 * flash), alpha: a * flash)
        }
        d.anamorphic("RETURN TO SEAL · EMPTY RESTORES BUILT-IN", .engraved, at: at(x, 36, 0), a: along, b: V3(0, 1, 0), points: 6.5,
                     color: CausticLight.brassLit * 0.75, alpha: a)
    }

    // MARK: 9-crystal turret

    private func turret(_ d: inout CausticDrawList, _ a: Float) {
        guard case .turret(let socket) = scene.focus, scene.turretRise.value > 0.01 else { return }
        let rise = scene.turretRise.value
        let cx = CausticBenchStation.socketDX[socket]
        let R = Float(Self.turretR)
        d.mesh(frame(cx, 0, -14 + 14 * rise), .brass(polish: 0.28, brushed: 0.2, knurl: 140), alpha: a * Float(rise)) {
            $0.lathe([(R + 6, 0), (R + 12, 0), (R + 12, 4), (R + 6, 4), (R + 6, 0)], segments: 96)
            $0.lathe([(R - 14, 0), (R - 9, 0), (R - 9, 3), (R - 14, 3), (R - 14, 0)], segments: 72)
        }
        let kinds = CausticSpec.turretOrder
        let n = kinds.count
        let sel = ((Int(scene.turretAngle.value.rounded()) % n) + n) % n
        for (i, kind) in kinds.enumerated() {
            let ang = .pi / 2 + (Double(i) - scene.turretAngle.value) / Double(n) * 2 * .pi
            let px = cx + cos(ang) * Self.turretR, py = sin(ang) * Self.turretR
            let front = i == sel
            let h = (front ? 34.0 : 22) * rise
            let model = frame(px, py, -14 + 14 * rise) * CausticMatrix.scale(F3(Float(h * 0.8), Float(h * 0.8), Float(h)))
            let depthFade = Float(0.45 + 0.55 * (sin(ang) + 1) / 2)
            d.add(.crystalGlass(kind), model, .crystal(fire: front ? CausticLight.gold : CausticLight.deepAmber, glow: front ? 1.3 : 0.5, opacity: 0.55),
                  alpha: a * Float(rise) * depthFade)
            d.add(.crystalParts(kind), model, .obsidian, alpha: a * Float(rise) * depthFade)
            if front || sin(ang) > 0.2 {
                // Strictly outside the knurled outer ring (R+6…R+12), lifted clear of it.
                let lr = Self.turretR + 22
                d.anamorphic(CausticSpec.turretName(kind), .engraved, at: at(cx + cos(ang) * lr, sin(ang) * lr, 4.2), a: V3(1, 0, 0), b: V3(0, 1, 0),
                             points: front ? 8.5 : 6, color: front ? CausticLight.gold * 1.3 : CausticLight.brassLit * 0.6,
                             alpha: a * Float(rise) * depthFade, weight: front ? 0.5 : 0)
            }
        }
    }

    // MARK: 12-blade Wake-Up Iris on its rail

    func irisDX(_ cfg: AlarmConfig) -> Double { CausticBenchStation.irisDX(minutes: scene.irisSlide.value) }

    /// The iris disc frame (unit radius): upright across the beam on its post,
    /// yawed 42° so its face turns front-right toward the eye (normal ≈
    /// (0.74, 0.67, 0)) and the aperture reads; lies flat when off.
    func irisFrame(_ cfg: AlarmConfig) -> simd_float4x4 {
        let raise = scene.irisRaise.value
        let r = Self.irisRadius
        let height = Self.beamZ * raise + 1.5 * (1 - raise)
        return frame(irisDX(cfg), 0, height) * CausticMatrix.rotate(58 * .pi / 180, F3(0, 0, 1)) *
            CausticMatrix.rotate(raise * .pi / 2, F3(0, 1, 0)) * CausticMatrix.scale(Float(r))
    }

    private func iris(_ cfg: AlarmConfig, _ d: inout CausticDrawList, _ a: Float) {
        let rail = CausticBenchStation.irisRail
        let mid = (rail.lowerBound + rail.upperBound) / 2
        // The beam spilling through the aperture rakes the blades and the stone in front.
        let ic = irisFrame(cfg) * F4(0, 0, 0, 1)
        d.lights.append(.init(position: F3(ic.x - 26, ic.y + 30, ic.z + 22), radius: 34, color: CausticLight.amber * (0.3 * a), skipsFloor: true))
        d.mesh(frame(mid, 16), .brass(polish: 0.3, brushed: 0.9), alpha: a) {
            $0.box(F3(0, 0, 1.2), F3(Float((rail.upperBound - rail.lowerBound) / 2 + 6), 2.4, 1.2), chamfer: 0.5)
        }
        for m in 3...30 {
            let x = CausticBenchStation.irisDX(minutes: Double(m))
            let major = m % 5 == 0 || m == 3
            d.line([at(x, 18.4, 2.5), at(x, major ? 26 : 22, 0.4)], width: major ? 0.8 : 0.5, color: CausticLight.brassLit * (major ? 0.9 : 0.5), alpha: a, soft: 0.3)
            if major {
                d.anamorphic("\(m)m", .readout, at: at(x, 34, 0), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 7, color: CausticLight.brassLit * 0.7, alpha: a)
            }
        }
        let raise = scene.irisRaise.value
        let f = irisFrame(cfg)
        let ix = irisDX(cfg)
        // Machined brass carriage riding the rail, with an arm reaching to the iris post.
        d.mesh(frame(ix, 16), .brass(polish: 0.3, brushed: 0.7), alpha: a) {
            $0.box(F3(0, 0, 2.6), F3(7, 4.2, 1.6), chamfer: 0.6)
            $0.box(F3(0, -2.2, 4.4), F3(2.4, 2.2, 0.6), chamfer: 0.3)
        }
        d.mesh(frame(ix, 0), .brass(polish: 0.3, brushed: 0.7), alpha: a) {
            $0.box(F3(0, 6.5, 1.4), F3(2.2, 7.5, 1.4), chamfer: 0.4)
        }
        // Mounting post from the arm up into the housing.
        d.add(.cylinder, frame(ix, 0) * CausticMatrix.scale(F3(2, 2, Float(max(2.8, Self.beamZ * raise - Self.irisRadius + 3)))),
              .brass(polish: 0.3, brushed: 0.6), alpha: a)
        // Knurled brass housing + 12 overlapping gunmetal-brass blades.
        d.add(.torus(9), f, .brass(polish: 0.25, brushed: 0.2, knurl: 90), alpha: a)
        let open = raise > 0.5 ? 0.5 : 0.18
        // True petals (as on the Wake Check): each blade's leading edge runs tangent
        // to the aperture circle out to the housing, its back follows the housing
        // arc, and it tucks under its neighbour. The leading edge stands slightly
        // proud so every blade shingles over the next with no sawtooth gaps.
        var seams: [(F3, F3)] = [], edges: [(F3, F3)] = []
        let R: Float = 0.97, r = Float(open)
        let reach = acos(min(1, r / R))
        d.mesh(f, CausticMaterial(kind: .metal, base: F3(0.24, 0.19, 0.13), roughness: 0.36, metallic: 0.72, brushed: 0.45), alpha: a) { b in
            for k in 0..<12 {
                let t = Float(k) / 12 * 2 * .pi
                func e(_ ang: Float, _ rad: Float, _ z: Float) -> F3 { F3(cos(ang) * rad, sin(ang) * rad, z) }
                let lead: Float = 0.12, back: Float = 0.0
                var poly: [F3] = [e(t, r, lead), e(t + reach, R, lead)]
                let arc = 6
                for s in 1...arc {
                    let k2 = Float(s) / Float(arc)
                    poly.append(e(t + reach - 0.95 * k2, R, lead + (back - lead) * k2))
                }
                poly.append(e(t - 0.55, r * 1.02, back))
                let c = poly.reduce(F3.zero, +) / Float(poly.count)
                for q in 0..<poly.count {
                    let p0 = poly[q], p1 = poly[(q + 1) % poly.count]
                    b.tri(c, p0, p1); b.tri(c, p1, p0)
                }
                // Dark overlap shadow where this blade tucks under the one above it,
                // and a fine lit brass rim along its own leading edge.
                seams.append((e(t - 0.55, r * 1.02, back + 0.012), e(t + reach - 0.95, R, back + 0.012)))
                edges.append((e(t, r, lead + 0.012), e(t + reach, R, lead + 0.012)))
            }
        }
        func w(_ p: F3) -> V3 { let q = f * F4(p, 1); return V3(Double(q.x), Double(q.y), Double(q.z)) }
        for (p, q) in seams {
            d.line([w(p), w(q)], width: 1.0, color: F3(0.003, 0.0025, 0.002), alpha: a * Float(raise) * 0.85, ink: true, soft: 0.5)
        }
        for (p, q) in edges {
            d.line([w(p), w(q)], width: 0.35, color: CausticLight.brassLit * 0.22, alpha: a * Float(raise), soft: 0.3)
        }
        // Warm grazing fill on the camera-facing face.
        let ic0 = f * F4(0, 0, 0, 1)
        let nrm = simd_normalize(F3(f.columns.2.x, f.columns.2.y, f.columns.2.z))
        // A warm candle fill placed near the blades' mirror direction (front-right,
        // just above iris height) so a brushed sheen sweeps across the petals and the
        // knurled housing instead of bouncing down into the floor.
        let eye = layout.camera.eye
        let toEye = simd_normalize(F3(Float(eye.x), Float(eye.y), Float(eye.z)) - F3(ic0.x, ic0.y, ic0.z))
        let n = simd_dot(nrm, toEye) < 0 ? -nrm : nrm
        var mirror = n * (2 * simd_dot(n, toEye)) - toEye
        mirror.z = 0
        mirror = simd_length(mirror) > 1e-3 ? simd_normalize(mirror) : n
        d.lights.append(.init(position: F3(ic0.x, ic0.y, ic0.z) + mirror * 55 + n * 20 + F3(0, 0, 5), radius: 170,
                              color: CausticLight.candle * (1.6 * a * Float(raise)), skipsFloor: true))
        if raise > 0.5, cfg.enabled {
            // The beam threads the aperture: a warm golden glint rings its rim.
            let ax = simd_normalize(F3(f.columns.0.x, f.columns.0.y, f.columns.0.z))
            let ay = simd_normalize(F3(f.columns.1.x, f.columns.1.y, f.columns.1.z))
            let c = w(F3(0, 0, 0.04))
            d.ring(c, radius: Self.irisRadius * open * 0.92, a: V3(Double(ax.x), Double(ax.y), Double(ax.z)), b: V3(Double(ay.x), Double(ay.y), Double(ay.z)),
                   width: 0.9, color: CausticLight.gold * 0.9, alpha: a, soft: 1.2)
            d.point(w(.zero), size: 4, color: CausticLight.amber, alpha: a)
        }
        d.anamorphic(CausticIrisRail.readout(minutes: raise > 0.5 ? Int(scene.irisSlide.value.rounded()) : 0), .readout,
                     at: at(mid, 50, 0), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 9,
                     color: raise > 0.5 ? CausticLight.gold * 1.2 : CausticLight.slate, alpha: a, weight: 0.4)
    }

    // MARK: Laser-inscribed basalt plinth

    /// The reading bevel the label is inscribed on: (centre, baseline, glyph-down).
    func plinthPlane() -> (V3, V3, V3) {
        // On the bevel ((14, 1) → (6, 7) in the slab profile: z = 4.75 at y = 9),
        // raised 1 pt along its normal (0, 0.6, 0.8) so the glyphs clear the stone.
        (at(0, CausticBenchStation.plinthDY + 9.6, 5.55), V3(1, 0, 0), simd_normalize(V3(0, 8, -6)))
    }

    private func plinth(_ cfg: AlarmConfig, _ d: inout CausticDrawList, _ a: Float) {
        let w = Float(Self.plinthHalf)
        // One block of dark honed basalt: a 37° reading bevel facing the camera and
        // a fine chamfered lip where the bevel meets the top (it catches a grazing edge).
        let basalt = CausticMaterial(kind: .stone, base: CausticLight.obsidianDeep * 6, roughness: 0.6, smoke: 0.7)
        d.mesh(frame(0, CausticBenchStation.plinthDY), basalt, alpha: a) {
            $0.extrudeConvexYZ([F2(-10, 0), F2(14, 0), F2(14, 1), F2(6.7, 6.48), F2(5.4, 7), F2(-10, 7)], x0: -w, x1: w)
        }
        // Warm bounce from the inscription and caustic, raking low across the bevel.
        // Far and high in front, so it rakes the bevel as a broad wash (no floor hotspot).
        d.lights.append(.init(position: at(0, CausticBenchStation.plinthDY + 140, 120).f, radius: 150,
                              color: (CausticLight.candle * 0.6 + CausticLight.ivory * 0.4) * (5 * a), skipsFloor: true))
        let (centre, along, down) = plinthPlane()
        let inscribing = scene.focus == .inscribe
        if cfg.label.isEmpty && !inscribing {
            d.anamorphic("INSCRIBE LABEL", .engraved, at: centre, a: along, b: down, points: 7.5, color: CausticLight.brassLit * 0.7,
                         alpha: a, style: .engraved)
        } else {
            let flash = scene.engraveFlash.map { max(0, 1 - now.timeIntervalSince($0) / 0.5) } ?? 0
            let text = cfg.label.uppercased() + (inscribing ? "▏" : "")
            let width = d.anamorphic(text, .engraved, at: centre, a: along, b: down, points: 10, color: CausticLight.gold * 1.2, alpha: a,
                                     weight: 0.4, maxWidth: 2 * Self.plinthHalf * 1.05)
            if flash > 0 {
                // The pinpoint laser at the last burned letter.
                let n = simd_normalize(simd_cross(along, down))
                let s = cam.point(centre)
                let tip = cam.onPlane(CGPoint(x: s.x + width / 2, y: s.y), normal: n, d: simd_dot(n, centre)) ?? centre
                d.spark(tip, size: 1.8, fire: CausticLight.ivory, intensity: Float(flash), alpha: a)
                d.line([tip + V3(0, -40, 120), tip], width: 0.8, color: CausticLight.amber * 1.3, alpha: a * Float(0.7 * flash), soft: 1.5)
            }
        }
    }

    // MARK: In-scene optics: Camera Obscura and Diffraction Slit

    /// A frame facing the eye in front of the isolated crystal: x right, y screen-down, z towards the eye.
    struct OpticsFrame {
        var centre: V3, right: V3, down: V3, normal: V3
        func p(_ x: Double, _ y: Double, _ z: Double = 0) -> V3 { centre + right * x + down * y + normal * z }
        var matrix: simd_float4x4 { CausticMatrix.frame(centre, right, down, normal) }
        func matrix(at x: Double, _ y: Double, _ z: Double = 0) -> simd_float4x4 { CausticMatrix.frame(p(x, y, z), right, down, normal) }
    }

    static let obscuraR = 46.0
    static let slitHalf = (w: 54.0, h: 18.0)
    /// The instrument stands this high over the crystal so its lower bezel,
    /// shutter ring and engravings clear the stone (the camera follows it up).
    static let opticsLift = 120.0

    func opticsFrame(_ i: Int) -> OpticsFrame {
        let c0 = at(CausticBenchStation.socketDX[i], -14, Self.opticsLift)
        let n = simd_normalize(cam.eye - c0)
        let right = simd_normalize(V3(1, 0, 0) - n * simd_dot(V3(1, 0, 0), n))
        let down = simd_cross(n, right)
        return OpticsFrame(centre: c0 - down * 24, right: right, down: down, normal: n)
    }

    /// Obscura shutter ring and torch stud centres (hit-testing shares these).
    func obscuraShutter(_ f: OpticsFrame) -> V3 { f.p(0, Self.obscuraR + 40, 2) }
    func obscuraTorch(_ f: OpticsFrame) -> V3 { f.p((Self.obscuraR + 20) * 0.74, (Self.obscuraR + 20) * 0.74 - 6, 1) }
    func slitTorch(_ f: OpticsFrame) -> V3 { f.p(Self.slitHalf.w - 2, Self.slitHalf.h + 34, 1) }

    private func optics(_ d: inout CausticDrawList, _ a: Float) {
        guard let i = CausticScene.opticsSocket(scene.focus), let rig = scene.cameraRig else { return }
        let k = Float(scene.closeT.value.clamped(0, 1))
        let oa = a * k
        guard oa > 0.01 else { return }
        let f = opticsFrame(i)
        d.cameraImage = rig.frame
        // A low candle rake from the upper left catches the brass and iron edges.
        d.lights.append(.init(position: f.p(-90, -80, 70).f, radius: 220, color: CausticLight.candle * (0.6 * oa), skipsFloor: true))
        let denied = rig.access == .denied
        if case .obscura = scene.focus { obscura(f, rig, denied: denied, &d, oa) } else { slit(f, rig, denied: denied, &d, oa) }
    }

    private func torchStud(_ c: V3, _ f: OpticsFrame, on: Bool, _ d: inout CausticDrawList, _ a: Float) {
        let m = CausticMatrix.frame(c, f.right, f.down, f.normal)
        d.mesh(m, .brass(polish: 0.26, brushed: 0.2, knurl: 40), alpha: a) {
            $0.lathe([(5.5, -3), (9, -3), (9, 1.6), (8.2, 2.4), (6.2, 2.4), (5.5, 1.6), (5.5, -3)], segments: 40)
        }
        // Recessed obsidian lens; when lit, a warm filament glows inside it.
        d.add(.disc, m * CausticMatrix.translate(V3(0, 0, 0.6)) * CausticMatrix.scale(F3(5.5, 5.5, 1)), .obsidian, alpha: a)
        if on {
            d.add(.disc, m * CausticMatrix.translate(V3(0, 0, 0.8)) * CausticMatrix.scale(F3(3.6, 3.6, 1)), .light(CausticLight.candle * 0.78), alpha: a)
        }
        if on { d.lights.append(.init(position: (c + f.normal * 8).f, radius: 40, color: CausticLight.candle * (0.25 * a))) }
    }

    private func obscura(_ f: OpticsFrame, _ rig: CausticCameraRig, denied: Bool, _ d: inout CausticDrawList, _ a: Float) {
        let R = Float(Self.obscuraR)
        let flash = scene.exposeFlash.map { Float(max(0, 0.7 - Date().timeIntervalSince($0) / 0.6 * 0.7)) } ?? 0
        // Lathe-turned knurled brass barrel receding into the chamber, with a chamfered lip.
        d.mesh(f.matrix, .brass(polish: 0.28, brushed: 0.15, knurl: 160), alpha: a) {
            $0.lathe([(R + 4, -26), (R + 12, -26), (R + 12, -3), (R + 11, 0), (R + 5, 1.2), (R + 4, 0.4), (R + 4, -26)], segments: 128)
        }
        // Brushed inner bezel stepping down to the plate, engraved graduations on its face.
        d.mesh(f.matrix, .brass(polish: 0.3, brushed: 0.9), alpha: a) {
            $0.lathe([(R, -3.2), (R + 4, -3.2), (R + 4, 0.4), (R, -1.8), (R, -3.2)], segments: 128)
        }
        for t in 0..<48 {
            let ang = Double(t) / 48 * 2 * .pi
            let major = t % 4 == 0
            let r0 = Double(R) + 0.6, r1 = Double(R) + (major ? 3.4 : 2.2)
            d.line([f.p(cos(ang) * r0, sin(ang) * r0, -1.0), f.p(cos(ang) * r1, sin(ang) * r1, 0.1)], width: major ? 0.6 : 0.35,
                   color: F3(0.004, 0.004, 0.005), alpha: a, ink: true, soft: 0.3)
        }
        // The recessed glass plate: the live image lands on it in candle amber.
        d.viewports.append(.init(centre: f.p(0, 0, -3.0), u: f.right * Double(R), v: f.down * Double(R), circle: true,
                                 lift: 0.5, flash: flash, alpha: a * (denied ? 0 : 1)))
        d.add(.disc, f.matrix(at: 0, 0, -3.3) * CausticMatrix.scale(F3(R, R, 1)), .obsidian, alpha: a)
        d.add(.disc, f.matrix(at: 0, 0, -2.6) * CausticMatrix.scale(F3(R, R, 1)), .crystal(fire: CausticLight.amber, glow: 0.05, opacity: 0.12), alpha: a)
        // Glass sheen arc across the plate.
        let sheen = stride(from: 200.0, through: 250, by: 5).map { deg -> V3 in
            let t = deg * .pi / 180; return f.p(cos(t) * Double(R) * 0.82, sin(t) * Double(R) * 0.82, -2.4)
        }
        d.line(sheen, width: 1.0, color: CausticLight.ivory * 0.22, alpha: a, soft: 2)
        if denied {
            d.anamorphic("CAMERA ACCESS IS OFF · SETTINGS › RISE › CAMERA", .engraved, at: f.p(0, 0, -2.4), a: f.right, b: f.down, points: 6.5,
                         color: CausticLight.ember, alpha: a, maxWidth: Double(R) * 1.8)
        }
        // The machined brass shutter ring below the barrel.
        let s = obscuraShutter(f)
        let sm = CausticMatrix.frame(s, f.right, f.down, f.normal)
        let pressed = flash > 0.05
        d.mesh(sm * CausticMatrix.translate(V3(0, 0, pressed ? -1.2 : 0)), .brass(polish: 0.25, brushed: 0.2, knurl: 72), alpha: a) {
            $0.lathe([(11, -4), (17, -4), (17, 1.8), (16.2, 2.8), (11.8, 2.8), (11, 1.8), (11, -4)], segments: 72)
        }
        d.add(.disc, sm * CausticMatrix.translate(V3(0, 0, -1)) * CausticMatrix.scale(F3(11, 11, 1)), .obsidian, alpha: a)
        d.line((0...48).map { t -> V3 in let ang = Double(t) / 48 * 2 * .pi; return s + f.right * cos(ang) * 14 + f.down * sin(ang) * 14 + f.normal * 3 },
               width: 0.6, color: CausticLight.brassLit * (pressed ? 1.4 : 0.6), alpha: a, soft: 0.8)
        torchStud(obscuraTorch(f), f, on: rig.torch, &d, a)
        d.anamorphic("EXPOSE YOUR SPOT", .engraved, at: f.p(0, -(Double(R) + 22), 0), a: f.right, b: f.down, points: 9,
                     color: CausticLight.brassLit, alpha: a, weight: 0.4)
        d.anamorphic("PRESS THE SHUTTER RING · PINCH TO CLOSE", .engraved, at: f.p(0, Double(R) + 72, 0), a: f.right, b: f.down, points: 6.5,
                     color: CausticLight.brass * 1.3, alpha: a)
    }

    private func slit(_ f: OpticsFrame, _ rig: CausticCameraRig, denied: Bool, _ d: inout CausticDrawList, _ a: Float) {
        let W = Self.slitHalf.w, H = Self.slitHalf.h
        let locked = scene.slitLocked
        // Stepped matte-black iron baffles: each ledge recedes towards the pane.
        for step in 0..<3 {
            let grow = Double(2 - step) * 6, depth = -Double(step) * 3.5
            let iw = W + grow, ih = H + grow, bw = 6.0
            d.mesh(f.matrix, .castIron, alpha: a) { b in
                let z = Float(depth - 2), hz: Float = 2
                b.box(F3(0, Float(-(ih + bw / 2)), z), F3(Float(iw + bw), Float(bw / 2), hz), chamfer: 0.8)
                b.box(F3(0, Float(ih + bw / 2), z), F3(Float(iw + bw), Float(bw / 2), hz), chamfer: 0.8)
                b.box(F3(Float(-(iw + bw / 2)), 0, z), F3(Float(bw / 2), Float(ih), hz), chamfer: 0.8)
                b.box(F3(Float(iw + bw / 2), 0, z), F3(Float(bw / 2), Float(ih), hz), chamfer: 0.8)
            }
        }
        // Back wall and live view behind the beveled crystal pane.
        let back = -11.0
        d.mesh(f.matrix, .obsidian, alpha: a) { $0.box(F3(0, 0, Float(back - 1)), F3(Float(W + 2), Float(H + 2), 1), chamfer: 0.2) }
        d.viewports.append(.init(centre: f.p(0, 0, back + 0.2), u: f.right * W, v: f.down * H, circle: false, lift: 0.4,
                                 flash: locked == nil ? 0 : 0.04, alpha: a * (denied ? 0 : 1)))
        d.mesh(f.matrix, .crystal(fire: CausticLight.amber, glow: 0.08, opacity: 0.16), alpha: a) {
            $0.box(F3(0, 0, Float(back + 3)), F3(Float(W), Float(H), 1.6), chamfer: 1.4)
        }
        if denied {
            d.anamorphic("CAMERA ACCESS IS OFF · SETTINGS › RISE › CAMERA", .engraved, at: f.p(0, 0, back + 5), a: f.right, b: f.down, points: 6.5,
                         color: CausticLight.ember, alpha: a)
        }
        // The amber laser hair sweeping the slit (parked on the code once locked).
        let t = Date().timeIntervalSinceReferenceDate
        let y = locked == nil ? sin(t * 2 * .pi / 3.2) * H * 0.64 : 0
        d.line([f.p(-W, y, back + 5.2), f.p(W, y, back + 5.2)], width: 1.2, color: CausticLight.amber * 1.6, alpha: a, soft: 2.4)
        d.point(f.p(-W - 2, y, back + 5.2), size: 4, color: CausticLight.amber, alpha: a)
        // Vision's corner brackets, mapped through the same aspect-fill crop as the pane.
        if let code = rig.code, let img = rig.frame {
            let view = CGSize(width: 2 * W, height: 2 * H)
            let pts = code.corners.map { CausticAspectFill.map($0, image: CGSize(width: img.width, height: img.height), in: view) }
                .map { f.p(Double($0.x) - W, Double($0.y) - H, back + 5.4) }
            for (j, c) in pts.enumerated() {
                let n = pts[(j + 1) % 4], pr = pts[(j + 3) % 4]
                d.line([c + (n - c) * 0.22, c, c + (pr - c) * 0.22], width: 1.6, color: CausticLight.gold * 1.5, alpha: a, soft: 1.4)
            }
        }
        torchStud(slitTorch(f), f, on: rig.torch, &d, a)
        d.anamorphic(locked == nil ? "BRING YOUR CODE UNDER THE LASER" : "ETCHED", .engraved, at: f.p(0, -(H + 34), 0), a: f.right, b: f.down,
                     points: 9, color: locked == nil ? CausticLight.brassLit : CausticLight.gold * 1.4, alpha: a, weight: 0.4)
        if let locked {
            // The code's diffraction signature etched as golden bars beneath the slit.
            let bytes = Array(locked.utf8)
            let n = 48
            for j in 0..<n where !bytes.isEmpty {
                let b = bytes[j % bytes.count] ^ UInt8(truncatingIfNeeded: j * 37)
                let x = -W * 0.8 + 2 * W * 0.8 * (Double(j) + 0.5) / Double(n)
                d.line([f.p(x, H + 22, 0.5), f.p(x, H + 40, 0.5)], width: Float(0.4 + Double(b % 4) * 0.35),
                       color: CausticLight.gold * Float(0.6 + Double(b % 5) * 0.18), alpha: a, soft: 1.2)
            }
        }
        d.anamorphic("PINCH TO CLOSE", .engraved, at: f.p(0, H + (locked == nil ? 34 : 56), 0), a: f.right, b: f.down, points: 6.5,
                     color: CausticLight.brass * 1.3, alpha: a)
    }
}
