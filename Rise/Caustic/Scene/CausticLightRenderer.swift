import SwiftUI

/// Everything that is *light focused onto stone* (§7.4): projected numerals,
/// the vernier readout, the nap delta, chiselled floor lettering. Drawn into
/// its own layer so the projection shader can bloom it and let the mineral
/// grain occlude it, instead of it sitting on top as flat UI.
@MainActor
struct CausticLightRenderer {
    let layout: CausticLayout
    let scene: CausticScene
    let now: Date
    let authorization: CausticAuthorization

    private var cam: CausticCamera { layout.camera }

    func draw(_ ctx: inout GraphicsContext) {
        let zen = (1 - layout.bench) * (1 - layout.archive)
        if zen > 0.01 {
            var c = ctx
            c.opacity = zen
            prismReadouts(&c)
            napReadout(&c)
            loupeReadout(&c)
            emptyState(&c)
            rimEngravings(&c)
        }
    }

    private func prismReadouts(_ c: inout GraphicsContext) {
        for p in layout.prisms where p.visible {
            if layout.ringingID != nil, !p.ringing { continue }
            let minute = Int(p.minute.rounded()) % 1440
            let text = String(format: "%02d:%02d", minute / 60, minute % 60)
            let armed = p.armed && p.tip < 0.5
            let color = p.ringing ? CausticPalette.ember : armed ? CausticPalette.gold : CausticPalette.slate
            let lift = scene.dragLift[p.config.id] ?? 0
            let at = layout.floor(x: 36, linear: p.linear + lift - 1)
            // Engravings past the floor's edge sit behind the titanium walls.
            if layout.bench < 0.5 {
                // The rim where the drum meets the walls (as drawn by the zenith renderer).
                let H = layout.size.height
                let rimZ = layout.floor(x: 0, linear: -CausticScene.drumRadius * asin(min(1, H / 2 / CausticScene.drumRadius))).z
                let top = cam.point(V3(0, 0, rimZ)).y, bottom = cam.point(V3(0, H, rimZ)).y
                let y = cam.point(at).y
                if y < top + 2 || y > bottom - 6 { continue }
            }
            let dialling = scene.draft[p.config.id] != nil
            let size: CGFloat = dialling ? 17 : 12.5
            c.drawProjected(Text(text).font(CausticType.readout(size, weight: armed ? .semibold : .regular)).foregroundColor(color),
                            at: at, camera: cam, anchor: .leading)
            if p.config.isQuick { continue }
            if !p.config.label.isEmpty {
                let lat = layout.floor(x: 36, linear: p.linear + lift + 12)
                c.drawProjected(Text(p.config.label.uppercased()).font(CausticType.engraved(6.5)).foregroundColor(color.opacity(0.75)),
                                at: lat, camera: cam, anchor: .leading)
            }
            if p.ringing {
                let rat = layout.floor(x: (p.x0 + p.x1) / 2, linear: p.linear + 26)
                c.drawProjected(Text("RINGING · TAP THE BEAM").font(CausticType.engraved(8)).foregroundColor(CausticPalette.ember),
                                at: rat, camera: cam)
            }
        }
    }

    private func napReadout(_ c: inout GraphicsContext) {
        if let minutes = scene.napMinutes, scene.napPull.value > 2 {
            let wake = now.addingTimeInterval(TimeInterval(minutes * 60))
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            let lin = layout.manifold.offset(of: layout.nowMinute + Double(minutes), from: layout.scroll)
            let at = layout.floor(x: layout.size.width * 0.6 + 22, linear: lin)
            c.drawProjected(Text("+\(minutes)m  \(f.string(from: wake))").font(CausticType.readout(13, weight: .semibold)).foregroundColor(CausticPalette.gold),
                            at: at, camera: cam, anchor: .leading)
        }
        for p in layout.prisms where p.config.isQuick && p.visible {
            let mins = max(0, Int(((p.config.oneShotDate ?? now).timeIntervalSince(now) / 60).rounded()))
            let at = layout.floor(x: layout.size.width * 0.6 + 16, linear: p.linear)
            c.drawProjected(Text("NAP +\(mins)m").font(CausticType.engraved(7)).foregroundColor(CausticPalette.amber.opacity(0.8)),
                            at: at, camera: cam, anchor: .leading)
        }
    }

    private func loupeReadout(_ c: inout GraphicsContext) {
        let gain = scene.loupe.value
        guard gain > 1.05 else { return }
        let k = min(1, (gain - 1) / 6)
        var cc = c
        cc.opacity = k
        let m = scene.loupeMinute.rounded()
        for d in -1...1 {
            let minute = Int(CausticTimeManifold.wrap(m + Double(d)))
            let l = layout.manifold.offset(of: Double(minute), from: layout.scroll)
            let t = String(format: "%02d:%02d", minute / 60, minute % 60)
            let main = d == 0
            cc.drawProjected(Text(t).font(CausticType.readout(main ? 11 : 8.5, weight: main ? .bold : .regular))
                                .foregroundColor(main ? CausticPalette.gold : CausticPalette.brassLit.opacity(0.8)),
                             at: layout.floor(x: layout.size.width - 22, linear: l), camera: cam, anchor: .trailing)
        }
    }

    private func emptyState(_ c: inout GraphicsContext) {
        guard layout.prisms.isEmpty, scene.embryo == nil else { return }
        let x = (layout.stringX[0] + layout.stringX[6]) / 2
        c.drawProjected(Text("HOLD STONE TO RAISE A GATE").font(CausticType.engraved(8.5)).foregroundColor(CausticPalette.brassLit.opacity(0.75)),
                        at: layout.floor(x: x, linear: 46), camera: cam)
    }

    /// Engraved into the bottom titanium rim: the STRATA tab, and the facts that
    /// keep the instrument honest (alarm permission, install expiry).
    private func rimEngravings(_ c: inout GraphicsContext) {
        let W = layout.size.width, H = layout.size.height
        let rimZ = -CausticScene.depth * 0.45
        c.drawProjected(Text("STRATA").font(CausticType.engraved(8.5)).foregroundColor(CausticPalette.brassLit.opacity(0.85)),
                        at: V3(W / 2, H, rimZ), camera: cam, a: V3(1, 0, 0), b: V3(0, 0, 1.1))
        // Tab notch lines either side.
        var notch = Path()
        let a = cam.point(V3(W / 2 - 34, H, rimZ)), b = cam.point(V3(W / 2 - 46, H, rimZ))
        let d = cam.point(V3(W / 2 + 34, H, rimZ)), e = cam.point(V3(W / 2 + 46, H, rimZ))
        notch.move(to: a); notch.addLine(to: b); notch.move(to: d); notch.addLine(to: e)
        c.stroke(notch, with: .color(CausticPalette.brass.opacity(0.6)), lineWidth: 0.7)

        var line2: String?
        switch authorization {
        case .denied: line2 = "ALARMS SILENCED IN SETTINGS · TAP HERE"
        case .undetermined: line2 = layout.prisms.isEmpty ? nil : "TAP TO ALLOW ALARMS"
        case .authorized: line2 = nil
        }
        if line2 == nil, let remaining = SigningExpiry.timeRemaining(), ExpiryTier(remaining: remaining) != .healthy, let exp = SigningExpiry.expirationDate {
            let f = DateFormatter(); f.dateFormat = "EEE HH:mm"
            line2 = remaining <= 0 ? "INSTALL EXPIRED · REINSTALL" : "REINSTALL BY \(f.string(from: exp).uppercased())"
        }
        if let line2 {
            c.drawProjected(Text(line2).font(CausticType.engraved(6.5)).foregroundColor(CausticPalette.ember.opacity(0.85)),
                            at: V3(W / 2, H, rimZ * 0.35), camera: cam, a: V3(1, 0, 0), b: V3(0, 0, 1.1))
        }
    }
}

enum CausticAuthorization { case authorized, undetermined, denied }
