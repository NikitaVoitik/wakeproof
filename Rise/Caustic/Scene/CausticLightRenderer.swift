import SwiftUI

/// Everything that is *light focused onto stone* in the overview (§7.4): the
/// projected readouts, labels, nap delta and loupe minutes, plus the rim
/// engravings. All of it is SDF typography laid onto the real receiving
/// surface (floor or bevel) and sized anamorphically in screen points, so it
/// stays crisp at any angle; the scene shader adds the halo, dispersion,
/// grain occlusion and grazing attenuation.
@MainActor
struct CausticLightRenderer {
    let layout: CausticLayout
    let scene: CausticScene
    let now: Date
    let authorization: CausticAuthorization

    private var cam: CausticCamera { layout.camera }

    func build(_ d: inout CausticDrawList) {
        let z = CausticZenithRenderer(layout: layout, scene: scene, now: now)
        let zen = z.zen
        guard zen > 0.01 else { return }
        prismReadouts(&d, alpha: Float(zen))
        napReadout(&d, alpha: Float(zen), z)
        loupeReadout(&d, alpha: Float(zen))
        emptyState(&d, alpha: Float(zen))
        rimEngravings(&d, alpha: Float(zen))
    }

    /// Text lying on the drum at (x, linear), baseline along +x.
    @discardableResult
    func floorText(_ d: inout CausticDrawList, _ s: String, _ face: CausticGlyphAtlas.Face, x: Double, linear: Double, points: Double,
                   color: F3, alpha: Float, anchor: CausticDrawList.Anchor = .leading, weight: Float = 0, maxWidth: Double? = nil,
                   lift: Double = 0.2) -> Double {
        d.anamorphic(s, face, at: layout.floor(x: x, linear: linear, lift: lift), a: V3(1, 0, 0), b: layout.tangent(linear: linear),
                     points: points, color: color, alpha: alpha, anchor: anchor, weight: weight, maxWidth: maxWidth)
    }

    private var rimTop: Double { Double(cam.point(V3(6, 6, layout.drumZ(y: 6))).y) + 4 }
    private var rimBottom: Double { Double(cam.point(V3(6, layout.size.height - 6, layout.drumZ(y: layout.size.height - 6))).y) - 6 }

    private func prismReadouts(_ d: inout CausticDrawList, alpha: Float) {
        let x = CausticLayout.readoutX
        for p in layout.prisms where p.visible {
            if layout.ringingID != nil, !p.ringing { continue }
            let lift = scene.dragLift[p.config.id] ?? 0
            let lin = p.linear + lift
            let y = Double(cam.point(layout.floor(x: x, linear: lin)).y)
            if y < rimTop + 4 || y > rimBottom - 4 { continue }
            let minute = Int(p.minute.rounded()) % 1440
            let armed = p.armed && p.tip < 0.5
            let color = p.ringing ? CausticLight.ember * 1.6 : armed ? CausticLight.gold * 1.15 : CausticLight.slate * 0.9
            let dialling = scene.draft[p.config.id] != nil
            let a = alpha * Float(p.rise.clamped(0, 1))
            floorText(&d, String(format: "%02d:%02d", minute / 60, minute % 60), .readout, x: x, linear: lin - 0.5,
                      points: dialling ? 17 : 12.5, color: color, alpha: a, weight: armed ? 0.5 : 0)
            if p.config.isQuick { continue }
            // Label: confined to the readout column, shrunk then truncated before the echo slits.
            let room = Double(cam.point(layout.floor(x: p.x0 - 7, linear: lin)).x - cam.point(layout.floor(x: x, linear: lin)).x)
            if !p.config.label.isEmpty, !dialling {
                floorText(&d, p.config.label.uppercased(), .engraved, x: x, linear: lin + 11, points: 6.5, color: color * 0.7,
                          alpha: a, maxWidth: max(30, room))
            }
            if p.ringing {
                // Below the caustic envelope and lifted over the string plane, so
                // neither the caustic stripe nor a Day-String crosses the letters.
                let ll = CausticZenithRenderer.ringingLabelLinear(p, lin: lin)
                d.anamorphic("RINGING · TAP THE BEAM", .engraved, at: layout.floor(x: (p.x0 + p.x1) / 2, linear: ll, lift: 17), a: V3(1, 0, 0),
                             b: layout.tangent(linear: ll), points: 8, color: CausticLight.ember * 1.6, alpha: alpha, anchor: .center)
            }
        }
    }

    private func napReadout(_ d: inout CausticDrawList, alpha: Float, _ z: CausticZenithRenderer) {
        if let minutes = scene.napMinutes, scene.napPull.value > 2 {
            let wake = now.addingTimeInterval(TimeInterval(minutes * 60))
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            let lin = layout.nowLinear + z.napBend + 12
            floorText(&d, "+\(minutes)m  \(f.string(from: wake))", .readout, x: z.napX + 16, linear: lin, points: 13,
                      color: CausticLight.gold * 1.2, alpha: alpha, weight: 0.5, lift: 16)
        }
        for p in layout.prisms where p.config.isQuick && p.visible {
            let mins = max(0, Int(((p.config.oneShotDate ?? now).timeIntervalSince(now) / 60).rounded()))
            floorText(&d, "NAP +\(mins)m", .engraved, x: z.napX + 14, linear: p.linear, points: 7, color: CausticLight.amber, alpha: alpha * 0.85)
        }
    }

    /// Minute readouts inside the loupe, in the readout column (≥ 14 pt apart).
    private func loupeReadout(_ d: inout CausticDrawList, alpha: Float) {
        let gain = scene.loupe.value
        guard gain > 1.05 else { return }
        let k = Float(min(1, (gain - 1) / 6))
        let m = scene.loupeMinute.rounded()
        let dialled = layout.prisms.first { scene.draft[$0.config.id] != nil }
        for dm in [-2, -1, 1, 2] {
            let minute = Int(CausticTimeManifold.wrap(m + Double(dm)))
            let l = layout.manifold.offset(of: Double(minute), from: layout.scroll)
            // The dialled prism's own readout already sits at the centre minute.
            if let dialled, abs(l - dialled.linear) < 9 { continue }
            floorText(&d, String(format: "%02d:%02d", minute / 60, minute % 60), .readout, x: CausticLayout.readoutX, linear: l,
                      points: abs(dm) == 1 ? 8.5 : 7, color: CausticLight.brassLit * 0.85, alpha: alpha * k * (abs(dm) == 1 ? 1 : 0.6))
        }
    }

    private func emptyState(_ d: inout CausticDrawList, alpha: Float) {
        guard layout.prisms.isEmpty, scene.embryo == nil else { return }
        let x = (layout.stringX[0] + layout.stringX[6]) / 2
        // Projected just above the plane of the strings so they never cut through the words.
        d.anamorphic("HOLD STONE TO RAISE A GATE", .engraved, at: layout.floor(x: x, linear: 46, lift: 16), a: V3(1, 0, 0),
                     b: layout.tangent(linear: 46), points: 8.5, color: CausticLight.brassLit * 0.8, alpha: alpha, anchor: .center)
    }

    /// Engraved into the bottom titanium bevel, held above the Home Indicator.
    private func rimEngravings(_ d: inout CausticDrawList, alpha: Float) {
        let W = layout.size.width, H = layout.size.height
        let yFace = H - CausticChamberGeometry.wallInset - 0.05
        func onRim(_ screenY: Double, _ x: Double = W / 2) -> V3? {
            cam.onPlane(CGPoint(x: x, y: screenY), normal: V3(0, 1, 0), d: yFace)
        }
        let strataY = H - 44
        if let p = onRim(strataY) {
            d.anamorphic("STRATA", .engraved, at: p, a: V3(1, 0, 0), b: V3(0, 0, 1), points: 9, color: CausticLight.brassLit * 0.85, alpha: alpha, weight: 0.3)
            for side in [-1.0, 1.0] {
                if let a = onRim(strataY, W / 2 + side * 36), let b = onRim(strataY, W / 2 + side * 50) {
                    d.line([a, b], width: 0.7, color: CausticLight.brass * 0.8, alpha: alpha, soft: 0.3)
                }
            }
        }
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
        if let line2, let p = onRim(H - 60) {
            d.anamorphic(line2, .engraved, at: p, a: V3(1, 0, 0), b: V3(0, 0, 1), points: 7.5, color: CausticLight.ember * 1.5, alpha: alpha, weight: 0.3)
        }
    }
}

enum CausticAuthorization { case authorized, undetermined, denied }
