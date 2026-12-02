import SwiftUI
import simd

/// Draws the chamber's structure and the Zenith Overview: titanium bevels,
/// engraved hours and day letters, the seven Day-Strings and their shadows, the
/// Now-Line, every prism, the nap teardrop and the empty-state crosshair.
@MainActor
struct CausticZenithRenderer {
    let layout: CausticLayout
    let scene: CausticScene
    let now: Date

    private var cam: CausticCamera { layout.camera }

    // MARK: Walls (titanium bevel)

    func drawWalls(_ ctx: inout GraphicsContext) {
        let W = layout.size.width, H = layout.size.height
        let p = CausticPainter(camera: cam, ctx: ctx)
        // Walls drop from the glass to where the drum meets them.
        let topZ = layout.floor(x: 0, linear: -CausticScene.drumRadius * asin(min(1, H / 2 / CausticScene.drumRadius))).z
        let botZ = topZ
        let tl0 = V3(0, 0, 0), tr0 = V3(W, 0, 0), bl0 = V3(0, H, 0), br0 = V3(W, H, 0)
        let tl1 = V3(0, 0, topZ), tr1 = V3(W, 0, topZ), bl1 = V3(0, H, botZ), br1 = V3(W, H, botZ)
        let walls: [([V3], Double)] = [
            ([tl0, tr0, tr1, tl1], 0.55),  // top (lit by the dawn source)
            ([bl0, bl1, br1, br0], 0.22),  // bottom / front lip
            ([tl0, tl1, bl1, bl0], 0.42),  // left
            ([tr0, br0, br1, tr1], 0.28),  // right
        ]
        // Specular sheen slides with tilt (true off-axis parallax highlight).
        let sheen = 0.5 + layout.tilt.x * 4
        for (quad, lit) in walls {
            let path = p.path(quad)
            let shade = lit + (quad == walls[2].0 ? max(0, -layout.tilt.x) * 3 : 0) + (quad == walls[3].0 ? max(0, layout.tilt.x) * 3 : 0)
            ctx.fill(path, with: .linearGradient(
                Gradient(stops: [
                    .init(color: Color(white: 0.10 * shade + 0.02), location: 0),
                    .init(color: Color(white: 0.16 * shade + 0.03), location: max(0.05, min(0.95, sheen))),
                    .init(color: Color(white: 0.05 * shade + 0.01), location: 1),
                ]),
                startPoint: cam.point(quad[0]), endPoint: cam.point(quad[2])))
            // Brushed anisotropic lines.
            ctx.stroke(path, with: .color(Color.white.opacity(0.05)), lineWidth: 0.5)
        }
        // Inner rim light where the bevel meets the floor.
        let rim = p.polyline([tl1, tr1, br1, bl1, tl1])
        ctx.stroke(rim, with: .color(CausticPalette.brass.opacity(0.18)), lineWidth: 0.6)
    }

    // MARK: Engravings on the bevels

    func drawEngravings(_ ctx: inout GraphicsContext) {
        let H = layout.size.height
        let fade = 1 - layout.bench
        guard fade > 0.02 else { return }
        var c = ctx
        c.opacity = fade * (1 - layout.archive)
        // Hours 00–23 on the left bevel, placed through the manifold.
        for h in 0..<24 {
            let linear = layout.manifold.offset(of: Double(h * 60), from: layout.scroll)
            let floorP = layout.floor(x: 0, linear: linear)
            guard abs(linear) < CausticScene.drumRadius * 1.2, floorP.y > 8, floorP.y < H - 8 else { continue }
            let wallP = V3(0, floorP.y, floorP.z * 0.5)
            let text = Text(String(format: "%02d", h))
                .font(CausticType.readout(9, weight: .semibold))
                .foregroundColor(CausticPalette.brass.opacity(0.85))
            c.drawProjected(text, at: wallP, camera: cam, a: V3(0, 0, -1.1), b: V3(0, 1, 0))
            // Fine brass hour tick on the floor margin.
            let a = cam.point(layout.floor(x: 2, linear: linear)), b = cam.point(layout.floor(x: 30, linear: linear))
            var tick = Path(); tick.move(to: a); tick.addLine(to: b)
            c.stroke(tick, with: .color(CausticPalette.brass.opacity(0.55)), lineWidth: 0.7)
            // Quarter-hour micro-grooves.
            for q in 1..<4 {
                let l2 = layout.manifold.offset(of: Double(h * 60 + q * 15), from: layout.scroll)
                let a2 = cam.point(layout.floor(x: 2, linear: l2)), b2 = cam.point(layout.floor(x: q == 2 ? 18 : 11, linear: l2))
                var t2 = Path(); t2.move(to: a2); t2.addLine(to: b2)
                c.stroke(t2, with: .color(CausticPalette.brass.opacity(0.28)), lineWidth: 0.5)
            }
        }
        // Day letters M T W T F S S micro-engraved into the top bevel.
        let today = (Calendar.current.component(.weekday, from: now) + 5) % 7
        let topZ = -CausticScene.depth * 0.55
        for (k, name) in CausticLayout.stringNames.enumerated() {
            let p = V3(layout.stringX[k], 0, topZ)
            let warm = k == today
            let text = Text(name).font(CausticType.engraved(10))
                .foregroundColor(warm ? CausticPalette.brassLit : CausticPalette.brass.opacity(0.8))
            c.drawProjected(text, at: p, camera: cam, a: V3(1, 0, 0), b: V3(0, 0, -1.1))
        }
    }

    // MARK: Day-Strings

    func drawStrings(_ ctx: inout GraphicsContext) {
        let today = (Calendar.current.component(.weekday, from: now) + 5) % 7
        let R = CausticScene.drumRadius
        let samples = stride(from: -R * 1.45, through: R * 1.45, by: 24).map { $0 }
        for k in 0..<7 {
            let x = layout.stringX[k]
            // Shadow cast 3 mm below onto the stone, offset away from the dawn light.
            let shadow = CausticPainter(camera: cam, ctx: ctx).polyline(samples.map { layout.floor(x: x + 3.5, linear: $0 + 4) })
            ctx.stroke(shadow, with: .color(Color.black.opacity(0.85)), lineWidth: 1.6)
            let wire = CausticPainter(camera: cam, ctx: ctx).polyline(samples.map { layout.floor(x: x, linear: $0, lift: 14) })
            let flash = scene.stringFlash[k].map { max(0, 1 - now.timeIntervalSince($0) / 0.6) } ?? 0
            let base = k == today ? CausticPalette.brassLit : CausticPalette.brass
            ctx.stroke(wire, with: .color(base.opacity(0.75)), lineWidth: 0.9)
            if k == today || flash > 0 {
                ctx.glowStroke(wire, CausticPalette.amber, width: 1, radius: 2.5, opacity: 0.35 + flash * 0.6)
            }
        }
    }

    // MARK: Now-Line

    func drawNowLine(_ ctx: inout GraphicsContext) {
        guard layout.bench < 0.98, layout.archive < 0.98 else { return }
        var c = ctx
        c.opacity = (1 - layout.bench) * (1 - layout.archive)
        let linear = layout.nowLinear
        guard abs(linear) < CausticScene.drumRadius * 1.4 else { return }
        let pts = stride(from: 34.0, through: layout.size.width - 6, by: 8).map { x -> V3 in
            // The line bends elastically like molten glass while a nap is pulled.
            let pull = scene.napPull.value
            let centre = layout.size.width * 0.6
            let bend = pull * exp(-pow((x - centre) / 60, 2))
            return layout.floor(x: x, linear: linear + bend, lift: 0.6)
        }
        let path = CausticPainter(camera: cam, ctx: c).polyline(pts)
        let color = scene.napPull.value > 4 ? CausticPalette.amber : CausticPalette.nowSilver
        c.glowStroke(path, color, width: 1.2, radius: 3, opacity: 0.55)
        c.stroke(path, with: .color(color), lineWidth: 0.6)
    }

    // MARK: Prisms

    func drawPrisms(_ ctx: inout GraphicsContext) {
        let sorted = layout.prisms.filter(\.visible).sorted { $0.spine.z < $1.spine.z }
        for prism in sorted {
            var c = ctx
            var dim = 1.0
            if layout.bench > 0.001, !prism.focused { dim *= 1 - 0.9 * layout.bench; c.addFilter(.blur(radius: 5 * layout.bench)) }
            if layout.ringingID != nil, !prism.ringing { dim *= 0.07 }
            dim *= 1 - layout.archive
            if layout.bench > 0.001, prism.focused { continue } // the bench renderer owns it
            c.opacity = dim * prism.rise.clamped(0, 1)
            drawPrism(prism, &c, scale: 1)
        }
    }

    func drawPrism(_ prism: CausticLayout.Prism, _ c: inout GraphicsContext, scale: Double) {
        let painter = CausticPainter(camera: cam, ctx: c)
        let lift = (scene.dragLift[prism.config.id] ?? 0)
        let spine = layout.floor(x: 0, linear: prism.linear + lift)
        let mesh = CausticPrismMesh(x0: prism.x0, x1: prism.x1, center: spine, height: prism.height,
                                    halfBase: 6 + prism.height * 0.12, tip: prism.tip)
        let armed = prism.armed
        let hard = prism.config.missions.contains { $0.difficulty == .hard } || prism.config.missions.count >= 4
        let fire: Color = prism.ringing ? CausticPalette.ember : hard ? CausticPalette.vermilionGold : CausticPalette.amber
        let glowAmount = (1 - prism.tip) * (armed ? 1 : 0)

        // Contact shadow / caustic pool beneath.
        let base = painter.path(mesh.faces[0])
        c.fill(base, with: .color(Color.black.opacity(0.6)))

        // One-off: brushed-brass compass halo around the base.
        if prism.span == nil {
            let mid = V3((prism.x0 + prism.x1) / 2, spine.y, spine.z)
            let halo = painter.polyline(painter.ring(center: mid, radius: 30 + prism.height * 0.4))
            c.stroke(halo, with: .color(CausticPalette.brass.opacity(0.8)), lineWidth: 1)
            for i in 0..<16 {
                let a = Double(i) / 16 * 2 * .pi
                let p0 = V3(mid.x + cos(a) * 30, mid.y + sin(a) * 30, mid.z), p1 = V3(mid.x + cos(a) * (i % 4 == 0 ? 36 : 33), mid.y + sin(a) * (i % 4 == 0 ? 36 : 33), mid.z)
                c.stroke(painter.line(p0, p1), with: .color(CausticPalette.brass.opacity(0.6)), lineWidth: 0.6)
            }
        }

        // Faces back to front.
        let faces = mesh.faces.dropFirst().sorted { a, b in
            let ca = a.reduce(V3.zero, +) / Double(a.count), cb = b.reduce(V3.zero, +) / Double(b.count)
            return simd_length(ca - cam.eye) > simd_length(cb - cam.eye)
        }
        for f in faces {
            let path = painter.path(f)
            let n = simd_cross(f[1] - f[0], f[2] - f[0])
            let l = painter.lambert(simd_dot(n, V3(0, 0, 1)) < 0 ? -n : n)
            let glass = armed
                // Up close on the bench the crystal thins so the micrometer reads through it.
                ? fire.opacity((0.18 + 0.5 * glowAmount * (0.5 + l * 0.5)) * (1 - 0.62 * layout.bench))
                : CausticPalette.slate.opacity(0.10 + 0.22 * l)
            c.fill(path, with: .color(glass))
            c.stroke(path, with: .color((armed ? CausticPalette.gold : CausticPalette.slate).opacity(0.35 + 0.4 * l)), lineWidth: 0.6)
        }
        // Trapped internal light.
        if glowAmount > 0.01 {
            let whole = painter.path(mesh.faces[1]) .union(painter.path(mesh.faces[2]))
            c.glow(whole, fire, radius: 6, opacity: 0.45 * glowAmount * (1 - 0.5 * layout.bench))
            let (r0, r1) = mesh.ridge
            c.stroke(painter.line(r0, r1), with: .color(CausticPalette.gold.opacity(0.9 * glowAmount)), lineWidth: 1)
        }

        // Clamped strings: amber fire at each intersection bead.
        if prism.span != nil, layout.bench < 0.99 {
            for k in 0..<7 {
                let day = Weekday.mondayFirst[k]
                let x = layout.stringX[k]
                guard x >= prism.x0, x <= prism.x1 else { continue }
                let p = cam.point(layout.floor(x: x, linear: prism.linear + lift, lift: 14))
                let on = prism.config.weekdays.contains(day)
                let r: CGFloat = on ? 3.2 : 1.6
                let bead = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                if on && armed {
                    c.glow(bead, CausticPalette.amber, radius: 4, opacity: 0.9)
                    c.fill(bead, with: .color(CausticPalette.gold))
                } else {
                    c.fill(bead, with: .color((on ? CausticPalette.slate : CausticPalette.brass).opacity(0.7)))
                }
            }
        }

        // Stress fractures while hanging over the abyss.
        if let pulled = scene.dragLift[prism.config.id], pulled > 0, scene.gutterStress > 0 {
            var rng = SplitMix(seed: UInt64(abs(prism.config.id.hashValue)))
            for _ in 0..<Int(4 + scene.gutterStress * 14) {
                let x = Double.random(in: prism.x0...prism.x1, using: &rng)
                var pts: [V3] = [V3(x, spine.y, spine.z + prism.height * Double.random(in: 0.2...0.9, using: &rng))]
                for _ in 0..<4 {
                    let last = pts.last!
                    pts.append(last + V3(Double.random(in: -14...14, using: &rng), Double.random(in: -4...4, using: &rng), Double.random(in: -6...6, using: &rng)))
                }
                c.stroke(painter.polyline(pts), with: .color(CausticPalette.gold.opacity(0.4 + 0.6 * scene.gutterStress)), lineWidth: 0.7)
            }
        }

        if scale > 0 { drawMiniBench(prism, &c, spineLinear: prism.linear + lift) }
    }

    /// Overview miniatures of the alarm's bench: echo-slits left (backups),
    /// mission crystals on the beam, a tethered iris ring right (wake check).
    private func drawMiniBench(_ prism: CausticLayout.Prism, _ c: inout GraphicsContext, spineLinear: Double) {
        let cfg = prism.config
        let on = prism.armed
        // Echo slits: count and spacing from the cavity settings.
        let notch = CausticEcho.notch(for: cfg)
        if notch > 0 {
            let n = notch == CausticEcho.infinityNotch ? 9 : min(notch, 8)
            let gap = 2.0 + Double(CausticEcho.interval(for: cfg)) * 1.1
            for i in 0..<n {
                let x = prism.x0 - 6 - Double(i) * gap * (notch == CausticEcho.infinityNotch ? pow(0.86, Double(i)) : 1)
                guard x > 36 else { break }
                let a = cam.point(layout.floor(x: x, linear: spineLinear - 4)), b = cam.point(layout.floor(x: x, linear: spineLinear + 4))
                var p = Path(); p.move(to: a); p.addLine(to: b)
                let o = on ? 0.75 * pow(0.82, Double(i)) : 0.25
                c.stroke(p, with: .color((on ? CausticPalette.amber : CausticPalette.slate).opacity(o)), lineWidth: 0.9)
            }
        }
        // Mission crystals riding just in front of the bar.
        let count = cfg.missions.count
        for (i, step) in cfg.missions.enumerated() {
            let f = (Double(i) + 1) / Double(count + 1)
            let x = prism.x0 + (prism.x1 - prism.x0) * f
            let spec = CausticSpec(step)
            let h = 7 * spec.crystalHeight
            let base = layout.floor(x: x, linear: spineLinear + 10)
            let top = layout.floor(x: x, linear: spineLinear + 10, lift: h)
            let pb = cam.point(base), pt = cam.point(top)
            var d = Path()
            d.move(to: pt); d.addLine(to: CGPoint(x: pb.x - 2.4, y: (pb.y + pt.y) / 2)); d.addLine(to: pb); d.addLine(to: CGPoint(x: pb.x + 2.4, y: (pb.y + pt.y) / 2)); d.closeSubpath()
            let col = on ? CausticPalette.fire(step.difficulty) : CausticPalette.slate
            c.fill(d, with: .color(col.opacity(on ? 0.75 : 0.35)))
            if on { c.glow(d, col, radius: 2.5, opacity: 0.5) }
        }
        // Wake-up iris ring, tethered to the bar's exit.
        if cfg.wakeCheckMinutes > 0 {
            let x = min(layout.size.width - 12, prism.x1 + 12 + Double(cfg.wakeCheckMinutes) * 0.25)
            let centre = layout.floor(x: x, linear: spineLinear)
            let ring = CausticPainter(camera: cam, ctx: c).polyline(CausticPainter(camera: cam, ctx: c).uprightRing(center: centre + V3(0, 0, 6), radius: 5, segments: 20))
            c.stroke(ring, with: .color(CausticPalette.brassLit.opacity(on ? 0.9 : 0.4)), lineWidth: 1)
            var tether = Path()
            tether.move(to: cam.point(layout.floor(x: prism.x1, linear: spineLinear, lift: 4)))
            tether.addLine(to: cam.point(centre + V3(-5, 0, 6)))
            c.stroke(tether, with: .color(CausticPalette.amber.opacity(on ? 0.5 : 0.15)), lineWidth: 0.5)
        }
    }

    // MARK: Nap teardrop

    func drawNap(_ ctx: inout GraphicsContext) {
        guard layout.bench < 0.98 else { return }
        var c = ctx
        c.opacity = 1 - layout.bench
        // A dragged-out (not yet released) teardrop.
        if let minutes = scene.napMinutes, scene.napPull.value > 2 {
            let target = layout.nowMinute + Double(minutes)
            drawTeardrop(&c, minute: target, neckFrom: layout.nowLinear, molten: true)
        }
        // Anchored naps: quick alarms in the store.
        for prism in layout.prisms where prism.config.isQuick && prism.visible {
            drawTeardrop(&c, minute: prism.minute, neckFrom: layout.nowLinear, molten: false)
        }
    }

    private func drawTeardrop(_ c: inout GraphicsContext, minute: Double, neckFrom: Double, molten: Bool) {
        let x = layout.size.width * 0.6
        let lin = layout.manifold.offset(of: minute, from: layout.scroll)
        let centre = layout.floor(x: x, linear: lin, lift: 6)
        let p = cam.point(centre)
        let s = cam.project(centre).scale
        let r = 9 * s
        var drop = Path()
        drop.move(to: CGPoint(x: p.x, y: p.y - r * 2.1))
        drop.addCurve(to: CGPoint(x: p.x + r, y: p.y + r * 0.2), control1: CGPoint(x: p.x + r * 0.25, y: p.y - r * 1.3), control2: CGPoint(x: p.x + r, y: p.y - r * 0.6))
        drop.addArc(center: CGPoint(x: p.x, y: p.y + r * 0.2), radius: r, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        drop.addCurve(to: CGPoint(x: p.x, y: p.y - r * 2.1), control1: CGPoint(x: p.x - r, y: p.y - r * 0.6), control2: CGPoint(x: p.x - r * 0.25, y: p.y - r * 1.3))
        c.glow(drop, CausticPalette.amber, radius: 6, opacity: 0.6)
        c.fill(drop, with: .linearGradient(Gradient(colors: [CausticPalette.amber.opacity(0.35), CausticPalette.gold.opacity(0.85)]),
                                            startPoint: CGPoint(x: p.x, y: p.y - r * 2), endPoint: CGPoint(x: p.x, y: p.y + r)))
        c.stroke(drop, with: .color(CausticPalette.gold), lineWidth: 0.6)
        // Umbilical filament / molten neck back to the Now-Line.
        var neck = Path()
        neck.move(to: cam.point(layout.floor(x: x, linear: neckFrom, lift: 0.6)))
        neck.addLine(to: CGPoint(x: p.x, y: p.y - r * 2.1))
        c.stroke(neck, with: .color(CausticPalette.amber.opacity(molten ? 0.9 : 0.45)), lineWidth: molten ? 2.2 : 0.5)
    }

    // MARK: Empty state

    func drawEmptyCrosshair(_ ctx: inout GraphicsContext, breath: Double) {
        guard layout.prisms.isEmpty, scene.embryo == nil, layout.bench < 0.5 else { return }
        let centre = layout.floor(x: (layout.stringX[0] + layout.stringX[6]) / 2, linear: 0)
        let p = cam.point(centre)
        var cross = Path()
        cross.move(to: CGPoint(x: p.x - 26, y: p.y)); cross.addLine(to: CGPoint(x: p.x + 26, y: p.y))
        cross.move(to: CGPoint(x: p.x, y: p.y - 26)); cross.addLine(to: CGPoint(x: p.x, y: p.y + 26))
        ctx.glowStroke(cross, CausticPalette.amber, width: 1, radius: 3, opacity: 0.25 + 0.35 * breath)
        ctx.stroke(cross, with: .color(CausticPalette.amber.opacity(0.35 + 0.3 * breath)), lineWidth: 0.4)
        let ring = Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
        ctx.stroke(ring, with: .color(CausticPalette.amber.opacity(0.3 + 0.3 * breath)), lineWidth: 0.4)
    }

    // MARK: Ember, dust

    func drawTransients(_ ctx: inout GraphicsContext) {
        if let d = scene.dust {
            let t = now.timeIntervalSince(d.start)
            var rng = SplitMix(seed: 7)
            for _ in 0..<90 {
                let dx = Double.random(in: -60...60, using: &rng)
                let vy = Double.random(in: 40...160, using: &rng)
                let p = CGPoint(x: d.point.x + dx * (1 + t), y: d.point.y + vy * t + 160 * t * t)
                let a = max(0, 1 - t / 1.4)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x, y: p.y, width: 1.4, height: 1.4)), with: .color(d.color.opacity(a * 0.8)))
            }
        }
        if let e = scene.ember {
            let left = max(0, min(1, e.until.timeIntervalSince(now) / 3))
            let r = 4.0 + 2 * left
            let path = Path(ellipseIn: CGRect(x: e.point.x - r, y: e.point.y - r, width: r * 2, height: r * 2))
            ctx.glow(path, CausticPalette.ember, radius: 6, opacity: 0.8 * left)
            ctx.fill(path, with: .color(CausticPalette.amber.opacity(0.9 * left)))
        }
    }

    // MARK: Loupe

    func drawLoupe(_ ctx: inout GraphicsContext) {
        let gain = scene.loupe.value
        guard gain > 1.05 else { return }
        let k = (gain - 1) / 11
        let m = scene.loupeMinute
        let lin = layout.manifold.offset(of: m, from: layout.scroll)
        let half = layout.manifold.offset(of: m + 5.5, from: layout.scroll) - lin
        let x0 = 30.0, x1 = layout.size.width - 8
        // The cylindrical glass lens sweeping over the meridian.
        let top = cam.point(layout.floor(x: x0, linear: lin - half, lift: 20))
        let bottom = cam.point(layout.floor(x: x1, linear: lin + half, lift: 20))
        let rect = CGRect(x: top.x, y: top.y, width: bottom.x - top.x, height: bottom.y - top.y)
        var c = ctx
        c.opacity = k
        c.fill(Path(roundedRect: rect, cornerRadius: 6), with: .linearGradient(
            Gradient(stops: [.init(color: .white.opacity(0.10), location: 0), .init(color: .white.opacity(0.02), location: 0.25),
                             .init(color: .clear, location: 0.6), .init(color: .white.opacity(0.08), location: 1)]),
            startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
        c.stroke(Path(roundedRect: rect, cornerRadius: 6), with: .color(Color.white.opacity(0.18)), lineWidth: 0.6)
        // Single-minute engraved brass lines fanning open (Leica focus scale).
        for d in -6...6 {
            let minute = (m + Double(d)).rounded()
            let l = layout.manifold.offset(of: minute, from: layout.scroll)
            let a = cam.point(layout.floor(x: 34, linear: l)), b = cam.point(layout.floor(x: Int(minute) % 5 == 0 ? 70 : 54, linear: l))
            var p = Path(); p.move(to: a); p.addLine(to: b)
            c.stroke(p, with: .color(CausticPalette.brassLit.opacity(0.9)), lineWidth: Int(minute) % 5 == 0 ? 1.1 : 0.7)
        }
    }
}

extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.max(lo, Swift.min(hi, self)) }
}

/// Deterministic RNG so decorative scatter (fractures, dust) never "sparkles".
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

extension SplitMix {
    /// Uniform in 0..<1.
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
