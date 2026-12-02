import SwiftUI
import simd

/// The Bench (28° low oblique macro view) along one alarm's left-to-right
/// light path (§4 Editing):
///
///   [ECHO CAVITY] ─▶ [PRIMARY PRISM] ─▶ [I] ─▶ [II] ─▶ [III] ─▶ [IV] ─▶ [WAKE-UP IRIS]
///
/// Every station unfolds continuously out of the overview miniature as the
/// camera swoops down (`u` = swoop progress), so there is never a cut.
@MainActor
struct CausticBenchRenderer {
    let layout: CausticLayout
    let scene: CausticScene
    let now: Date

    private var cam: CausticCamera { layout.camera }
    private var u: Double { layout.bench }

    /// World point of a bench station element, unfolding with the swoop.
    func at(_ dx: Double, _ dy: Double, _ lift: Double) -> V3 {
        layout.benchPoint(dx * u, dy * u, lift * max(u, 0.2))
    }

    func draw(_ ctx: inout GraphicsContext, light: inout GraphicsContext) { render(&ctx, &light, geometry: true, text: false) }
    func drawLight(_ light: inout GraphicsContext) { var g = light; render(&g, &light, geometry: false, text: true) }

    private func render(_ ctx: inout GraphicsContext, _ light: inout GraphicsContext, geometry: Bool, text: Bool) {
        guard u > 0.01, let id = layout.focusedID, let prism = layout.prism(id) else { return }
        let cfg = prism.config
        var c = ctx
        let o = min(1, u * 1.4) * (1 - layout.archive)
        c.opacity = geometry ? o : 0
        var l = light
        l.opacity = text ? o : 0

        drawBridge(&c)
        drawEchoCavity(cfg, &c, &l)
        drawMicrometer(cfg, &c, &l)
        drawBeam(cfg, &c)
        // The primary prism itself (shared geometry with the overview).
        var pc = c
        if geometry { CausticZenithRenderer(layout: layout, scene: scene, now: now).drawPrism(prism, &pc, scale: 0) }
        drawLightGates(prism, &c)
        drawFlint(&c, &l)
        drawSockets(cfg, &c, &l)
        drawIris(cfg, &c, &l)
        drawPlinth(cfg, &c, &l)
        drawTurret(&c, &l)
        drawStringLetters(cfg, &l)
    }

    // MARK: Day-String bridge

    private func drawBridge(_ c: inout GraphicsContext) {
        let p = CausticPainter(camera: cam, ctx: c)
        let pts = stride(from: -96.0, through: 96, by: 6).map { x -> V3 in
            at(x, CausticBenchStation.bridgeDY, 4 + 20 * cos(x / 96 * .pi / 2))
        }
        c.stroke(p.polyline(pts), with: .color(CausticPalette.brass), lineWidth: 3 * u)
        c.stroke(p.polyline(pts.map { $0 + V3(0, 0, 1.2) }), with: .color(CausticPalette.brassLit.opacity(0.6)), lineWidth: 0.7)
        for x in [-96.0, 96] {
            c.stroke(p.line(at(x, CausticBenchStation.bridgeDY, 0), at(x, CausticBenchStation.bridgeDY, 4)), with: .color(CausticPalette.brass), lineWidth: 3)
        }
    }

    /// Clamped strings catch amber fire where they cross the prism's light-gate.
    private func drawLightGates(_ prism: CausticLayout.Prism, _ c: inout GraphicsContext) {
        for k in 0..<7 {
            let day = Weekday.mondayFirst[k]
            guard prism.config.weekdays.contains(day) else { continue }
            let x = layout.stringX[k]
            let p = cam.point(V3(x, layout.benchOrigin.y + 2, -layout.depth + 14))
            let r = 4.5 * u
            let bead = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            if prism.armed {
                c.glow(bead, CausticPalette.amber, radius: 7, opacity: 0.9)
                c.fill(bead, with: .color(CausticPalette.gold))
            } else {
                c.fill(bead, with: .color(CausticPalette.slate))
            }
        }
    }

    private func drawStringLetters(_ cfg: AlarmConfig, _ l: inout GraphicsContext) {
        for (k, name) in CausticLayout.stringNames.enumerated() {
            let on = cfg.weekdays.contains(Weekday.mondayFirst[k])
            let p = V3(layout.stringX[k], layout.benchOrigin.y + 36 * u, -layout.depth)
            l.drawProjected(Text(name).font(CausticType.engraved(9)).foregroundColor(on ? CausticPalette.gold : CausticPalette.brass.opacity(0.7)),
                            at: p, camera: cam)
        }
        if cfg.weekdays.isEmpty {
            l.drawProjected(Text("ONCE · NEXT OCCURRENCE").font(CausticType.engraved(6.5)).foregroundColor(CausticPalette.brassLit.opacity(0.8)),
                            at: at(0, 50, 0), camera: cam)
        }
    }

    // MARK: Fabry-Pérot Echo Cavity

    private func drawEchoCavity(_ cfg: AlarmConfig, _ c: inout GraphicsContext, _ l: inout GraphicsContext) {
        let p = CausticPainter(camera: cam, ctx: c)
        let notch = scene.mirrorTip.value
        let gap = scene.mirrorGap.value            // 1…5 minutes
        let front = CausticBenchStation.frontMirrorDX
        let rear = front - 44 - (gap - 1) * 30
        let infinity = notch > 20.5
        let off = notch < 0.5
        // Calibrated obsidian corridor + five brass floor detents.
        for i in 1...5 {
            let x = front - 44 - Double(i - 1) * 30
            c.stroke(p.line(at(x, 28, 0), at(x, 40, 0)), with: .color(CausticPalette.brass.opacity(Int(gap.rounded()) == i ? 1 : 0.5)), lineWidth: 1)
            l.drawProjected(Text("\(i)m").font(CausticType.readout(7.5)).foregroundColor(CausticPalette.brass.opacity(Int(gap.rounded()) == i ? 1 : 0.6)),
                            at: at(x, 50, 0), camera: cam)
        }
        // Light-slits bouncing down the corridor.
        if !off {
            let count = infinity ? 40 : Int(notch.rounded())
            for i in 0..<count {
                let f: Double
                if infinity { f = 1 - pow(0.88, Double(i + 1)) } else { f = Double(i + 1) / Double(count + 1) }
                let x = front - (front - rear) * f
                let fade = infinity ? pow(0.93, Double(i)) : pow(0.9, Double(i))
                let h = 52 * (infinity ? (1 - f * 0.85) : 1)
                let slit = p.line(at(x, 0, 8 + (52 - h) / 2), at(x, 0, 8 + (52 + h) / 2))
                c.glowStroke(slit, CausticPalette.amber, width: 1.6, radius: 3, opacity: 0.55 * fade)
                c.stroke(slit, with: .color(CausticPalette.gold.opacity(fade)), lineWidth: 0.8)
            }
        }
        // Mirrors: half-silvered dark glass in the y–z plane.
        func mirror(_ x: Double, tilt: Double, lit: Double) {
            let h = 62.0, d = 26.0
            let a = tilt * .pi / 2 * 0.92
            func q(_ y: Double, _ z: Double) -> V3 { at(x + z * sin(a) * -1, y, z * cos(a) + 4) }
            let quad = [q(-d, 0), q(d, 0), q(d, h), q(-d, h)]
            let path = p.path(quad)
            c.fill(path, with: .linearGradient(Gradient(colors: [Color(white: 0.18 * lit + 0.03), Color(white: 0.05)]),
                                                startPoint: cam.point(quad[3]), endPoint: cam.point(quad[0])))
            c.stroke(path, with: .color(CausticPalette.slate.opacity(0.6)), lineWidth: 0.8)
            // Silver tilt edge.
            c.stroke(p.line(quad[2], quad[3]), with: .color(CausticPalette.nowSilver.opacity(0.75)), lineWidth: 1.2)
        }
        mirror(front, tilt: 0, lit: 0.8)
        mirror(rear, tilt: off ? 1 : max(0, 0.6 - notch * 0.05) * (infinity ? 0 : 0.25), lit: 0.6 + min(notch, 20) / 40)
        if infinity {
            // Exact 0.00° parallelism: a true optical infinity tunnel.
            let v = cam.point(at((front + rear) / 2, 0, 34))
            let ring = Path(ellipseIn: CGRect(x: v.x - 4, y: v.y - 4, width: 8, height: 8))
            c.glow(ring, CausticPalette.gold, radius: 5, opacity: 0.8)
        }
        l.drawProjected(Text(CausticEcho.readout(for: cfg)).font(CausticType.readout(10, weight: .semibold)).foregroundColor(off ? CausticPalette.slate : CausticPalette.gold),
                        at: at((front + rear) / 2, 70, 0), camera: cam)
    }

    // MARK: Concentric Optical Micrometer

    private func drawMicrometer(_ cfg: AlarmConfig, _ c: inout GraphicsContext, _ l: inout GraphicsContext) {
        let p = CausticPainter(camera: cam, ctx: c)
        let centre = at(0, 0, 0.5)
        let minuteOfDay = scene.draft[cfg.id] ?? (cfg.hour * 60 + cfg.minute)
        let hour = minuteOfDay / 60, minute = minuteOfDay % 60
        // Outer knurled brass ring: 24 hour marks, current hour at the front.
        let outer = 86.0, inner = 72.0
        c.stroke(p.polyline(p.ring(center: centre, radius: outer + 6)), with: .color(CausticPalette.brass.opacity(0.9)), lineWidth: 1.2)
        c.stroke(p.polyline(p.ring(center: centre, radius: outer - 4)), with: .color(CausticPalette.brass.opacity(0.6)), lineWidth: 0.8)
        for i in 0..<96 {
            let a = Double(i) / 96 * 2 * .pi
            let r0 = outer + 1, r1 = outer + 5
            c.stroke(p.line(centre + V3(cos(a) * r0, sin(a) * r0, 0), centre + V3(cos(a) * r1, sin(a) * r1, 0)),
                     with: .color(CausticPalette.brass.opacity(0.4)), lineWidth: 0.5)
        }
        for h in 0..<24 {
            let a = .pi / 2 + Double(h - hour) / 24 * 2 * .pi
            let pos = centre + V3(cos(a) * (outer - 10), sin(a) * (outer - 10), 0)
            let isNow = h == hour
            l.drawProjected(Text(String(format: "%02d", h)).font(CausticType.readout(isNow ? 9 : 6.5, weight: isNow ? .bold : .regular))
                                .foregroundColor(isNow ? CausticPalette.gold : CausticPalette.brass.opacity(0.7)),
                            at: pos, camera: cam)
        }
        // Inner crystal vernier ring: 60 single-minute detents.
        c.stroke(p.polyline(p.ring(center: centre, radius: inner)), with: .color(CausticPalette.slate.opacity(0.7)), lineWidth: 0.8)
        for m in 0..<60 {
            let a = .pi / 2 + Double(m - minute) / 60 * 2 * .pi
            let r1 = inner - (m % 5 == 0 ? 7 : 4)
            let lit = m == minute
            c.stroke(p.line(centre + V3(cos(a) * inner, sin(a) * inner, 0), centre + V3(cos(a) * r1, sin(a) * r1, 0)),
                     with: .color(lit ? CausticPalette.gold : CausticPalette.nowSilver.opacity(0.35)), lineWidth: lit ? 1.4 : 0.5)
        }
        // Razor-sharp caustic numerals projected in front.
        let text = String(format: "%02d:%02d", hour, minute)
        l.drawProjected(Text(text).font(CausticType.readout(24, weight: .semibold)).foregroundColor(cfg.enabled ? CausticPalette.gold : CausticPalette.slate),
                        at: at(0, 48, 0), camera: cam)
        if !cfg.enabled {
            l.drawProjected(Text("DISARMED · FLICK UPRIGHT").font(CausticType.engraved(6.5)).foregroundColor(CausticPalette.slate),
                            at: at(0, 60, 0), camera: cam)
        }
    }

    // MARK: Beam

    private func drawBeam(_ cfg: AlarmConfig, _ c: inout GraphicsContext) {
        guard cfg.enabled else { return }
        let p = CausticPainter(camera: cam, ctx: c)
        let end = cfg.wakeCheckMinutes > 0 ? irisDX(cfg) - 30 : CausticBenchStation.socketDX[3] + 70
        let beam = p.line(at(62, 0, 18), at(end, 0, 18))
        c.glowStroke(beam, CausticPalette.amber, width: 5, radius: 6, opacity: 0.35)
        c.stroke(beam, with: .color(CausticPalette.gold.opacity(0.85)), lineWidth: 1.1)
        // Floor caustic of the beam.
        let pool = p.line(at(62, 4, 0.2), at(end, 4, 0.2))
        c.glowStroke(pool, CausticPalette.amber, width: 3, radius: 4, opacity: 0.25)
    }

    // MARK: Ignition Flint Lever + 10 s spark fuse

    private func drawFlint(_ c: inout GraphicsContext, _ l: inout GraphicsContext) {
        let p = CausticPainter(camera: cam, ctx: c)
        let pivot = at(CausticBenchStation.flintDX, 6, 2)
        let pull = scene.flint.value               // 0…1 pulled back
        let a = (0.25 + pull * 0.9) * .pi / 2
        let tipP = pivot + V3(-sin(a) * 26, 0, cos(a) * 26) * max(u, 0.2)
        c.stroke(p.line(pivot, tipP), with: .color(CausticPalette.brassLit), lineWidth: 2.4)
        let knob = cam.point(tipP)
        c.fill(Path(ellipseIn: CGRect(x: knob.x - 3.5, y: knob.y - 3.5, width: 7, height: 7)), with: .color(CausticPalette.brass))
        if pull > 0.85 { c.glow(Path(ellipseIn: CGRect(x: knob.x - 5, y: knob.y - 5, width: 10, height: 10)), CausticPalette.amber, radius: 4) }
        l.drawProjected(Text("TEST 10s").font(CausticType.engraved(6)).foregroundColor(CausticPalette.brass.opacity(0.9)),
                        at: at(CausticBenchStation.flintDX, 26, 0), camera: cam)
        // The circular amber spark fuse around the prism base.
        if let end = scene.fuseEnd {
            let left = max(0, end.timeIntervalSince(now))
            let frac = min(1, left / 10)
            let centre = at(0, 0, 0.6)
            let arc = p.polyline(p.ring(center: centre, radius: 66, segments: 72, from: -.pi / 2, to: -.pi / 2 + 2 * .pi * frac))
            c.glowStroke(arc, CausticPalette.amber, width: 3, radius: 5, opacity: 0.8)
            c.stroke(arc, with: .color(CausticPalette.gold), lineWidth: 1.4)
            let headA = -.pi / 2 + 2 * .pi * frac
            let head = cam.point(centre + V3(cos(headA) * 66, sin(headA) * 66, 0))
            c.glow(Path(ellipseIn: CGRect(x: head.x - 5, y: head.y - 5, width: 10, height: 10)), CausticPalette.ivory, radius: 4)
            l.drawProjected(Text("\(Int(left.rounded(.up)))").font(CausticType.readout(18, weight: .bold)).foregroundColor(CausticPalette.gold),
                            at: at(0, -92, 0), camera: cam)
            l.drawProjected(Text("LOCK THE PHONE · TAP RING TO ABORT").font(CausticType.engraved(6)).foregroundColor(CausticPalette.brassLit),
                            at: at(0, -110, 0), camera: cam)
        }
    }

    // MARK: Mission sockets + crystals

    func socketX(_ i: Int) -> Double {
        CausticBenchStation.socketDX[i] + (scene.socketGlide[i]?.value ?? 0)
    }

    private func drawSockets(_ cfg: AlarmConfig, _ c: inout GraphicsContext, _ l: inout GraphicsContext) {
        let p = CausticPainter(camera: cam, ctx: c)
        let numerals = ["I", "II", "III", "IV"]
        for i in 0..<4 {
            let x = CausticBenchStation.socketDX[i]
            let centre = at(x, 0, 0.4)
            c.fill(p.path(p.ring(center: centre, radius: 20)), with: .color(Color.black.opacity(0.85)))
            c.stroke(p.polyline(p.ring(center: centre, radius: 20)), with: .color(CausticPalette.brass), lineWidth: 1.4)
            c.stroke(p.polyline(p.ring(center: centre, radius: 15)), with: .color(CausticPalette.brass.opacity(0.4)), lineWidth: 0.6)
            l.drawProjected(Text(numerals[i]).font(CausticType.engraved(8)).foregroundColor(CausticPalette.brass),
                            at: at(x, 30, 0), camera: cam)
        }
        if cfg.missions.isEmpty {
            l.drawProjected(Text("NO MISSIONS · DAWN GATE SLIDE").font(CausticType.engraved(6.5)).foregroundColor(CausticPalette.brassLit.opacity(0.8)),
                            at: at(300, 58, 0), camera: cam)
        }
        for (i, step) in cfg.missions.enumerated() where i < 4 {
            var x = socketX(i)
            var lift = 0.0
            var alpha = 1.0
            if let d = scene.crystalDrag, d.from == i { x = CausticBenchStation.socketDX[i] + d.dx; lift = 10 }
            if let d = scene.dissolving, d.socket == i {
                let t = now.timeIntervalSince(d.start) / 0.6
                lift = 60 * t; alpha = 1 - t
            }
            var closeLift = 0.0
            if case .closeUp(let s) = scene.focus, s == i { closeLift = scene.difficultyLift.value }
            drawCrystal(step, cfg: cfg, at: x, lift: lift, closeLift: closeLift, alpha: alpha, &c, &l)
        }
    }

    private func drawCrystal(_ step: MissionStep, cfg: AlarmConfig, at x: Double, lift: Double, closeLift: Double, alpha: Double,
                             _ c: inout GraphicsContext, _ l: inout GraphicsContext) {
        let p = CausticPainter(camera: cam, ctx: c)
        let spec = CausticSpec(step)
        let h = (38 * spec.crystalHeight + closeLift * 8) * u
        let r = 11.0 * max(u, 0.3)
        let base = at(x, 0, lift)
        let fire = cfg.enabled ? CausticPalette.fire(step.difficulty) : CausticPalette.slate
        var cc = c
        cc.opacity = alpha
        // Hexagonal column with a pointed crown.
        let sides = 6
        let ring0 = (0..<sides).map { k -> V3 in let a = Double(k) / Double(sides) * 2 * .pi; return base + V3(cos(a) * r, sin(a) * r * 0.8, 0) }
        let ring1 = ring0.map { $0 + V3(0, 0, h) }
        let apex = base + V3(0, 0, h + r * 1.4)
        var faces: [[V3]] = []
        for k in 0..<sides {
            faces.append([ring0[k], ring0[(k + 1) % sides], ring1[(k + 1) % sides], ring1[k]])
            faces.append([ring1[k], ring1[(k + 1) % sides], apex])
        }
        for f in faces where p.facesViewer(f) {
            let n = simd_cross(f[1] - f[0], f[2] - f[0])
            let lv = p.lambert(n)
            let path = p.path(f)
            cc.fill(path, with: .color(fire.opacity(0.22 + 0.45 * lv)))
            cc.stroke(path, with: .color(CausticPalette.gold.opacity(0.25 + 0.4 * lv)), lineWidth: 0.5)
        }
        // Internal facets sharpen with difficulty.
        for k in 0..<spec.facets {
            let t = Double(k + 1) / Double(spec.facets + 1)
            let a = base + V3(-r * 0.6, 0, h * t), b = base + V3(r * 0.6, 0, h * t + r * 0.5)
            cc.stroke(p.line(a, b), with: .color(CausticPalette.ivory.opacity(0.18)), lineWidth: 0.5)
        }
        let body = p.path([ring0[3], ring0[0], ring1[0], apex, ring1[3]])
        cc.glow(body, fire, radius: 5, opacity: cfg.enabled ? 0.5 : 0.1)
        // Kind-specific optics.
        let face = cam.point(base + V3(0, r * 0.85, h * 0.55))
        let s = cam.project(base).scale
        switch step.kind {
        case .photo:
            // Dark pinhole aperture; the exposed glass plate sits inside.
            let rr = 5.5 * s
            let hole = Path(ellipseIn: CGRect(x: face.x - rr, y: face.y - rr, width: rr * 2, height: rr * 2))
            cc.fill(hole, with: .color(.black))
            cc.stroke(hole, with: .color(CausticPalette.brassLit), lineWidth: 0.8)
            if cfg.photoID != nil { cc.fill(Path(ellipseIn: CGRect(x: face.x - rr * 0.5, y: face.y - rr * 0.5, width: rr, height: rr)), with: .color(CausticPalette.ivory.opacity(0.4))) }
        case .scan:
            // Slotted grating; once a code is saved its diffraction bars are etched in.
            for k in 0..<5 {
                let y = face.y - 6 * s + Double(k) * 3 * s
                var bar = Path(); bar.move(to: CGPoint(x: face.x - 5 * s, y: y)); bar.addLine(to: CGPoint(x: face.x + 5 * s, y: y))
                cc.stroke(bar, with: .color(cfg.scanPayload != nil ? CausticPalette.gold : Color.black.opacity(0.8)), lineWidth: cfg.scanPayload != nil ? 0.6 + Double(k % 3) * 0.4 : 1)
            }
            // Base pin: up = ANY CODE.
            let pinUp = step.difficulty == .easy
            let pin = p.line(base + V3(r + 3, 0, 0), base + V3(r + 3, 0, pinUp ? 12 : 4))
            cc.stroke(pin, with: .color(pinUp ? CausticPalette.gold : CausticPalette.brass), lineWidth: 1.6)
        case .typing:
            // Slate plate.
            let plate = Path(CGRect(x: face.x - 7 * s, y: face.y - 3.5 * s, width: 14 * s, height: 7 * s))
            cc.fill(plate, with: .color(CausticPalette.slateDim))
            if CausticExtras.get(cfg.id).phrase != nil { cc.stroke(plate, with: .color(CausticPalette.gold), lineWidth: 0.6) }
        default:
            break
        }
        // Brass collar + knurled base ring.
        cc.stroke(p.polyline(p.ring(center: base + V3(0, 0, 2), radius: r + 2, segments: 24)), with: .color(CausticPalette.brassLit), lineWidth: 1.2)

        // Floor-projected parameters beside the base.
        var ll = l
        ll.opacity = alpha * l.opacity
        ll.drawProjected(Text(CausticSpec.turretName(step.kind)).font(CausticType.engraved(7.5)).foregroundColor(CausticPalette.ivory),
                         at: at(x, 44, 0), camera: cam)
        ll.drawProjected(Text(spec.readout).font(CausticType.readout(6.5)).foregroundColor(fire),
                         at: at(x, 54, 0), camera: cam)
        if case .closeUp(let sIndex) = scene.focus, CausticBenchStation.socketDX.indices.contains(sIndex),
           abs(CausticBenchStation.socketDX[sIndex] - x) < 1 {
            // Difficulty detents etched up the side.
            for (k, name) in ["EASY", "MEDIUM", "HARD"].enumerated() {
                let on = Difficulty.allCases[k] == step.difficulty
                ll.drawProjected(Text(name).font(CausticType.engraved(on ? 7 : 5.5)).foregroundColor(on ? CausticPalette.fire(Difficulty.allCases[k]) : CausticPalette.brass.opacity(0.6)),
                                 at: base + V3(r + 26, 0, 14 + Double(k) * 22), camera: cam, anchor: .leading,
                                 a: V3(1, 0, 0), b: V3(0, 0, -1))
            }
            var hint: String?
            switch step.kind {
            case .photo: hint = cfg.photoID == nil ? "TAP PINHOLE TO EXPOSE YOUR SPOT" : "TAP PINHOLE TO RE-EXPOSE"
            case .scan: hint = step.difficulty == .easy ? "PIN UP · ANY CODE · TAP PIN" : cfg.scanPayload == nil ? "TAP GRATING TO SCAN YOUR CODE" : "TAP GRATING TO RESCAN · TAP PIN FOR ANY"
            case .typing: hint = "TAP SLATE TO ETCH YOUR PHRASE"
            default: hint = "DRAG UP / DOWN · TWIST BASE RING"
            }
            if let hint {
                ll.drawProjected(Text(hint).font(CausticType.engraved(6)).foregroundColor(CausticPalette.brassLit), at: at(x, 66, 0), camera: cam)
            }
        }
    }

    // MARK: 9-crystal turret

    private func drawTurret(_ c: inout GraphicsContext, _ l: inout GraphicsContext) {
        guard case .turret(let socket) = scene.focus, scene.turretRise.value > 0.01 else { return }
        let p = CausticPainter(camera: cam, ctx: c)
        let rise = scene.turretRise.value
        let centre = at(CausticBenchStation.socketDX[socket], 0, -18 + 18 * rise)
        let R = 58.0
        c.stroke(p.polyline(p.ring(center: centre, radius: R + 10)), with: .color(CausticPalette.brass.opacity(rise)), lineWidth: 2)
        c.stroke(p.polyline(p.ring(center: centre, radius: R - 10)), with: .color(CausticPalette.brass.opacity(0.5 * rise)), lineWidth: 1)
        let kinds = CausticSpec.turretOrder
        let items = kinds.enumerated().map { (i, k) -> (Int, MissionKind, Double) in
            let a = .pi / 2 + (Double(i) - scene.turretAngle.value) / Double(kinds.count) * 2 * .pi
            return (i, k, a)
        }.sorted { sin($0.2) < sin($1.2) }
        for (i, kind, a) in items {
            let pos = centre + V3(cos(a) * R, sin(a) * R, 0)
            let front = Int((scene.turretAngle.value).rounded()) % kinds.count == i || (Int(scene.turretAngle.value.rounded()) % kinds.count + kinds.count) % kinds.count == i
            let h = (front ? 30.0 : 20) * rise
            let base = cam.point(pos), top = cam.point(pos + V3(0, 0, h))
            var d = Path()
            d.move(to: top); d.addLine(to: CGPoint(x: base.x - 6, y: (base.y + top.y) / 2)); d.addLine(to: base); d.addLine(to: CGPoint(x: base.x + 6, y: (base.y + top.y) / 2)); d.closeSubpath()
            c.fill(d, with: .color((front ? CausticPalette.gold : CausticPalette.deepAmber).opacity((0.35 + 0.5 * (sin(a) + 1) / 2) * rise)))
            if front { c.glow(d, CausticPalette.amber, radius: 5, opacity: rise) }
            l.drawProjected(Text(CausticSpec.turretName(kind)).font(CausticType.engraved(front ? 8 : 5.5))
                                .foregroundColor(front ? CausticPalette.gold : CausticPalette.brass.opacity(0.75)),
                            at: pos + V3(0, 14, 0), camera: cam)
        }
    }

    // MARK: 12-blade Wake-Up Iris on its rail

    func irisDX(_ cfg: AlarmConfig) -> Double {
        let m = scene.irisSlide.value
        return 540 + (m - 3) / 27 * 170
    }

    private func drawIris(_ cfg: AlarmConfig, _ c: inout GraphicsContext, _ l: inout GraphicsContext) {
        let p = CausticPainter(camera: cam, ctx: c)
        // Graduated brass rail.
        c.stroke(p.line(at(540, 14, 0.3), at(710, 14, 0.3)), with: .color(CausticPalette.brass), lineWidth: 1.6)
        for m in stride(from: 3, through: 30, by: 1) {
            let x = 540 + Double(m - 3) / 27 * 170
            let major = m % 5 == 0 || m == 3
            c.stroke(p.line(at(x, 14, 0.3), at(x, major ? 24 : 19, 0.3)), with: .color(CausticPalette.brass.opacity(major ? 0.9 : 0.5)), lineWidth: 0.6)
            if major {
                l.drawProjected(Text("\(m)m").font(CausticType.readout(6)).foregroundColor(CausticPalette.brass.opacity(0.8)), at: at(x, 32, 0), camera: cam)
            }
        }
        let raise = scene.irisRaise.value
        let x = irisDX(cfg)
        let centre = at(x, 0, 2)
        let radius = 34.0
        // The iris pivots up from flat on the floor to upright in the beam.
        let a = raise * .pi / 2
        func pt(_ px: Double, _ pz: Double) -> V3 { centre + V3(px, -pz * cos(a) + 0, pz * sin(a) + radius * sin(a)) }
        var ring: [V3] = []
        for i in 0...48 {
            let t = Double(i) / 48 * 2 * .pi
            ring.append(pt(cos(t) * radius, sin(t) * radius))
        }
        c.fill(p.path(ring), with: .color(Color(white: 0.06)))
        // 12 flat recessed steel/brass petals.
        let open = raise > 0.5 ? 0.55 : 0.2
        for b in 0..<12 {
            let t0 = Double(b) / 12 * 2 * .pi
            let t1 = t0 + 2 * .pi / 12 * 1.6
            let inner = radius * open
            let blade = [pt(cos(t0) * radius, sin(t0) * radius), pt(cos(t1) * radius, sin(t1) * radius),
                         pt(cos(t1 - 0.6) * inner, sin(t1 - 0.6) * inner)]
            let path = p.path(blade)
            c.fill(path, with: .color(Color(white: 0.12 + 0.05 * Double(b % 3))))
            c.stroke(path, with: .color(CausticPalette.brass.opacity(0.5)), lineWidth: 0.5)
        }
        c.stroke(p.polyline(ring), with: .color(CausticPalette.brassLit), lineWidth: 2)
        if raise > 0.5, cfg.enabled {
            // Fine luminous tether from the end of the mission chain.
            let from = at(CausticBenchStation.socketDX[max(0, min(3, cfg.missions.count - 1))] + 20, 0, 18)
            c.glowStroke(p.line(from, pt(0, 0)), CausticPalette.amber, width: 1, radius: 3, opacity: 0.6)
        }
        l.drawProjected(Text(CausticIrisRail.readout(minutes: raise > 0.5 ? Int(scene.irisSlide.value.rounded()) : 0))
                            .font(CausticType.readout(8.5, weight: .semibold)).foregroundColor(raise > 0.5 ? CausticPalette.gold : CausticPalette.slate),
                        at: at(625, 48, 0), camera: cam)
    }

    // MARK: Laser-inscribed plinth

    private func drawPlinth(_ cfg: AlarmConfig, _ c: inout GraphicsContext, _ l: inout GraphicsContext) {
        let p = CausticPainter(camera: cam, ctx: c)
        let y = CausticBenchStation.plinthDY
        let w = 82.0, d = 13.0, h = 5.0
        let top = [at(-w, y - d, h), at(w, y - d, h), at(w, y + d, h), at(-w, y + d, h)]
        let front = [at(-w, y + d, 0), at(w, y + d, 0), at(w, y + d, h), at(-w, y + d, h)]
        c.fill(p.path(front), with: .color(Color(white: 0.03)))
        c.fill(p.path(top), with: .color(CausticPalette.obsidian))
        c.stroke(p.path(top), with: .color(CausticPalette.brass.opacity(0.35)), lineWidth: 0.6)
        let inscribing = scene.focus == .inscribe
        if cfg.label.isEmpty && !inscribing {
            // Faint dashed chisel guides.
            var dash = Path()
            let a = cam.point(at(-w + 10, y + 7, h)), b = cam.point(at(w - 10, y + 7, h))
            dash.move(to: a); dash.addLine(to: b)
            c.stroke(dash, with: .color(CausticPalette.brass.opacity(0.4)), style: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
            l.drawProjected(Text("INSCRIBE LABEL").font(CausticType.engraved(7)).foregroundColor(CausticPalette.brass.opacity(0.55)),
                            at: at(0, y, h), camera: cam)
        } else {
            let flash = scene.engraveFlash.map { max(0, 1 - now.timeIntervalSince($0) / 0.5) } ?? 0
            let text = cfg.label.uppercased() + (inscribing ? "▏" : "")
            l.drawProjected(Text(text).font(CausticType.engraved(9)).foregroundColor(CausticPalette.gold),
                            at: at(0, y, h), camera: cam)
            if flash > 0 {
                // The pinpoint laser at the last burned letter.
                let tipP = cam.point(at(Double(cfg.label.count) * 3.6, y, h))
                c.glow(Path(ellipseIn: CGRect(x: tipP.x - 4, y: tipP.y - 4, width: 8, height: 8)), CausticPalette.ivory, radius: 4, opacity: flash)
                var beam = Path(); beam.move(to: CGPoint(x: tipP.x, y: tipP.y - 120)); beam.addLine(to: tipP)
                c.stroke(beam, with: .color(CausticPalette.amber.opacity(0.6 * flash)), lineWidth: 0.8)
            }
        }
    }
}
