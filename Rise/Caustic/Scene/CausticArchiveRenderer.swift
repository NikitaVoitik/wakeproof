import SwiftUI
import simd

/// The Archive Well beneath the floor (§4 Wake-Up History, §6.7): a deep rack
/// of translucent smoked-quartz Spectrographic Plates, newest on top, each
/// morning's metrics physically encoded in its glass.
@MainActor
struct CausticArchiveRenderer {
    let layout: CausticLayout
    let scene: CausticScene
    let records: [WakeRecord]   // newest first
    let now: Date

    private var cam: CausticCamera { layout.camera }
    static let pitch = 34.0
    static let wellZ = -CausticScene.depth - 230

    var plateLeft: Double { 40 }
    var plateRight: Double { layout.size.width - 40 }

    func plateY(_ i: Int) -> Double { 150 + Double(i) * Self.pitch - scene.archiveScroll }

    func draw(_ ctx: inout GraphicsContext, light: inout GraphicsContext, geometry: Bool = true, text: Bool = true) {
        guard layout.archive > 0.01 else { return }
        var c = ctx
        let o = min(1, layout.archive * 1.6)
        c.opacity = geometry ? o : 0
        var l = light
        l.opacity = text ? o : 0
        let W = layout.size.width, H = layout.size.height
        let p = CausticPainter(camera: cam, ctx: c)
        // Well walls: titanium dropping into the dark.
        let top = -CausticScene.depth - 20, bottom = Self.wellZ - 160
        let walls: [[V3]] = [
            [V3(16, -200, top), V3(16, H + 200, top), V3(16, H + 200, bottom), V3(16, -200, bottom)],
            [V3(W - 16, -200, top), V3(W - 16, -200, bottom), V3(W - 16, H + 200, bottom), V3(W - 16, H + 200, top)],
        ]
        for (i, w) in walls.enumerated() {
            c.fill(p.path(w), with: .linearGradient(Gradient(colors: [Color(white: i == 0 ? 0.10 : 0.06), Color(white: 0.01)]),
                                                     startPoint: cam.point(w[0]), endPoint: cam.point(w[2])))
        }
        // Rack rails.
        for x in [plateLeft - 6, plateRight + 6] {
            c.stroke(p.line(V3(x, -100, Self.wellZ - 4), V3(x, H + 300, Self.wellZ - 4 - (H + 400) * 0.04)), with: .color(CausticPalette.brass.opacity(0.5)), lineWidth: 1.2)
        }

        if records.isEmpty {
            l.drawProjected(Text("NO MORNINGS YET").font(CausticType.engraved(9)).foregroundColor(CausticPalette.brass.opacity(0.7)),
                            at: V3(W / 2, H / 2, Self.wellZ), camera: cam)
        }

        // Plates back to front (deeper ones first), popped plate last.
        let indices = records.indices.filter { i in let y = plateY(i); return y > -60 && y < H + 60 }
        for i in indices.reversed() where records[i].id != scene.popped {
            drawPlate(i, &c, &l, pop: 0)
        }
        if let id = scene.popped, let i = records.firstIndex(where: { $0.id == id }) {
            drawPlate(i, &c, &l, pop: scene.popT.value)
        }
        l.drawProjected(Text("SWIPE DOWN TO CLOSE").font(CausticType.engraved(6.5)).foregroundColor(CausticPalette.brass.opacity(0.6)),
                        at: V3(W / 2, 92, Self.wellZ + 40), camera: cam)
    }

    private func drawPlate(_ i: Int, _ c: inout GraphicsContext, _ l: inout GraphicsContext, pop: Double) {
        let r = records[i]
        let plate = CausticPlate.encode(r)
        let p = CausticPainter(camera: cam, ctx: c)
        let y = plateY(i)
        let z = Self.wellZ - Double(i) * 1.2 + pop * 70   // slides ~12 mm forward
        let h = 13.0
        let x0 = plateLeft, x1 = plateRight
        let quad = [V3(x0, y - h, z), V3(x1, y - h, z), V3(x1, y + h, z), V3(x0, y + h, z)]
        let path = p.path(quad)
        // Smoked quartz slide.
        c.fill(path, with: .color(Color(hex: 0x1A1816, opacity: 0.55 + 0.2 * pop)))
        c.stroke(path, with: .color(CausticPalette.slate.opacity(0.25 + 0.6 * pop)), lineWidth: 0.6 + pop)
        if pop > 0.01 {
            // Grazing rim light on the popped slide.
            c.glowStroke(p.line(quad[0], quad[1]), CausticPalette.ivory, width: 1, radius: 3, opacity: pop * 0.7)
        }
        let barX0 = x0 + 46
        let barMax = (x1 - 30) - barX0
        let midY = y
        if plate.fractured {
            // Cracked straight through by a dark jagged iron fracture; no warm beam.
            var rng = SplitMix(seed: UInt64(i + 17))
            var pts: [V3] = [V3(x0 + 4, midY - 6, z + 0.2)]
            var x = x0 + 4
            while x < x1 - 4 {
                x += Double.random(in: 8...18, using: &rng)
                pts.append(V3(min(x, x1 - 4), midY + Double.random(in: -9...9, using: &rng), z + 0.2))
            }
            c.stroke(p.polyline(pts), with: .color(Color.black), lineWidth: 2.2)
            c.stroke(p.polyline(pts.map { $0 + V3(0, 1.2, 0) }), with: .color(CausticPalette.ironEdge), lineWidth: 0.8)
            l.drawProjected(Text("SHUTTER").font(CausticType.engraved(5.5)).foregroundColor(CausticPalette.ivory.opacity(0.6)),
                            at: V3(x1 - 40, midY + 7, z), camera: cam)
        } else {
            // The fused light-bar: length = how long it took, focus = needle vs trail.
            let len = barMax * plate.barLength
            let width = 1.2 + (1 - plate.focus) * 7
            let col = plate.unfinished ? CausticPalette.ember.opacity(0.5)
                : Color(hex: plate.focus > 0.6 ? 0xF3C25C : plate.focus > 0.3 ? 0xE0892E : 0xB0643A)
            let bar = p.line(V3(barX0, midY, z + 0.3), V3(barX0 + len, midY, z + 0.3))
            c.glowStroke(bar, col, width: width * 1.6, radius: 2 + (1 - plate.focus) * 5, opacity: 0.8)
            c.stroke(bar, with: .color(col), style: StrokeStyle(lineWidth: max(0.8, width * plate.focus), lineCap: .round, dash: plate.unfinished ? [2, 3] : []))
            // Backups: sharp vertical echo-notches slicing across the bar.
            for n in 0..<plate.notches {
                let x = barX0 + len * (Double(n) + 1) / Double(plate.notches + 1)
                c.stroke(p.line(V3(x, midY - 7, z + 0.4), V3(x, midY + 7, z + 0.4)), with: .color(Color.black), lineWidth: 1.4)
            }
        }
        // Wake-up check seal at the right edge.
        let sealP = cam.point(V3(x1 - 14, midY, z + 0.3))
        let rr = 5.5 * cam.project(V3(x1 - 14, midY, z)).scale
        let ring = Path(ellipseIn: CGRect(x: sealP.x - rr, y: sealP.y - rr, width: rr * 2, height: rr * 2))
        switch plate.seal {
        case .sunRing:
            c.glowStroke(ring, CausticPalette.gold, width: 1.5, radius: 3, opacity: 0.7)
            c.stroke(ring, with: .color(CausticPalette.gold), lineWidth: 1.2)
        case .eclipsed:
            var half = Path()
            half.addArc(center: sealP, radius: rr, startAngle: .degrees(100), endAngle: .degrees(330), clockwise: false)
            c.stroke(half, with: .color(CausticPalette.slate), lineWidth: 1.2)
            var seam = Path()
            seam.addArc(center: sealP, radius: rr, startAngle: .degrees(330), endAngle: .degrees(460), clockwise: false)
            c.stroke(seam, with: .color(CausticPalette.ember), lineWidth: 1.4)
        case .none:
            break
        }
        // Date micro-engraved at the plate's left edge.
        let f = DateFormatter(); f.dateFormat = "EEE dd"
        l.drawProjected(Text(f.string(from: r.ringAt).uppercased()).font(CausticType.readout(6.5)).foregroundColor(CausticPalette.brass.opacity(0.85)),
                        at: V3(x0 + 6, midY, z + 0.3), camera: cam, anchor: .leading)
        if pop > 0.05 {
            var ll = l
            ll.opacity = pop * l.opacity
            ll.drawProjected(Text(CausticPlate.telemetry(r)).font(CausticType.readout(7.5, weight: .medium)).foregroundColor(CausticPalette.ivory),
                             at: V3((x0 + x1) / 2, midY + 24, Self.wellZ - 10), camera: cam)
        }
    }

    /// Plate index under a screen point (for the edge scrub).
    func plateIndex(at point: CGPoint) -> Int? {
        for i in records.indices {
            let y = plateY(i)
            let z = Self.wellZ - Double(i) * 1.2
            let a = cam.point(V3(plateLeft, y - Self.pitch / 2, z)), b = cam.point(V3(plateLeft, y + Self.pitch / 2, z))
            if point.y >= a.y, point.y < b.y { return i }
        }
        return nil
    }
}
