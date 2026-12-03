import SwiftUI
import simd

/// The Archive Well beneath the floor (§4 Wake-Up History, §6.7): a museum
/// cabinet of beveled smoked-quartz Spectrographic Plates racked down a
/// titanium well, newest on top, each morning's metrics encoded in its glass.
/// The camera sinks until the rack is ≈1:1 behind the glass, so plates span
/// ~86 % of the width and ~55 pt of height.
@MainActor
struct CausticArchiveRenderer {
    let layout: CausticLayout
    let scene: CausticScene
    let records: [WakeRecord]   // newest first
    let now: Date

    private var cam: CausticCamera { layout.camera }
    static let pitch = 62.0
    static let halfHeight = 27.0
    static let wellZ = -CausticScene.depth - 230
    static let firstY = 196.0
    /// Gap the rack parts open below a popped plate (its telemetry window).
    static let parting = 32.0

    var plateLeft: Double { layout.size.width * 0.07 }
    var plateRight: Double { layout.size.width * 0.93 }

    private var poppedIndex: Int? { scene.popped.flatMap { id in records.firstIndex { $0.id == id } } }

    func plateY(_ i: Int) -> Double {
        var y = Self.firstY + Double(i) * Self.pitch - scene.archiveScroll
        if let p = poppedIndex, i > p { y += Self.parting * scene.popT.value }
        return y
    }

    func plateZ(_ i: Int) -> Double {
        var z = Self.wellZ - Double(min(i, 40)) * 4
        if let p = poppedIndex, p == i { z += 12 * scene.popT.value }
        return z
    }

    func build(_ d: inout CausticDrawList) {
        guard layout.archive > 0.01 else { return }
        let a = Float(min(1, layout.archive * 1.6))
        let W = layout.size.width, H = layout.size.height
        // Well walls: brushed titanium dropping into the dark, and the basalt backing.
        let top = -CausticScene.depth - 40, bottom = Self.wellZ - 260
        d.mesh(.identity, .titanium, alpha: a, doors: false) { b in
            for x in [10.0, W - 10] {
                let inside = F3(Float(W / 2), Float(H / 2), Float(Self.wellZ))
                b.quadIn(V3(x, -300, top).f, V3(x, H + 600, top).f, V3(x, H + 600, bottom).f, V3(x, -300, bottom).f, inside: inside)
            }
        }
        d.mesh(.identity, .basalt, alpha: a, doors: false) { b in
            b.quadIn(V3(0, -300, Self.wellZ - 70).f, V3(W, -300, Self.wellZ - 70).f, V3(W, H + 900, Self.wellZ - 70 - 160).f, V3(0, H + 900, Self.wellZ - 70 - 160).f,
                      inside: F3(Float(W / 2), Float(H / 2), 0))
        }
        // Brass rack rails.
        for x in [plateLeft - 7, plateRight + 7] {
            let pts = [V3(x, -200, Self.wellZ - 6).f, V3(x, H + 900, Self.wellZ - 6 - 160).f]
            d.mesh(.identity, .brass(polish: 0.3, brushed: 0.9), alpha: a, doors: false) { $0.tube(pts, radius: 2.2, sides: 10) }
        }
        // No overhead wash (the well stays obsidian): the chamber's prism glows
        // above don't reach down here; only a whisper of rim light on the rails.
        if layout.archive > 0.5 { d.lights.removeAll() }
        d.keyLight = Float(1 - 0.85 * layout.archive)
        for x in [plateLeft - 7, plateRight + 7] {
            d.line([V3(x, -200, Self.wellZ - 3.6), V3(x, H + 900, Self.wellZ - 3.6 - 160)], width: 0.5, color: CausticLight.nowSilver * 0.22,
                   alpha: a, soft: 0.8)
        }
        d.lights.append(.init(position: F3(Float(W * 0.5), Float(H * 0.55), Float(Self.wellZ + 70)), radius: 170, color: CausticLight.amber * 0.12))

        if records.isEmpty {
            d.anamorphic("NO MORNINGS YET", .engraved, at: V3(W / 2, H / 2, Self.wellZ - 60), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 10,
                         color: CausticLight.brassLit * 0.7, alpha: a)
        }
        d.anamorphic("SWIPE DOWN TO CLOSE", .engraved, at: V3(W / 2, 128, Self.wellZ + 4), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 7.5,
                     color: CausticLight.brassLit * 0.7, alpha: a)

        for i in records.indices {
            let y = plateY(i)
            guard y > 40, y < H + 60 else { continue }
            plate(i, &d, a)
        }
    }

    private func plate(_ i: Int, _ d: inout CausticDrawList, _ a: Float) {
        let r = records[i]
        let plate = CausticPlate.encode(r)
        let pop = poppedIndex == i ? scene.popT.value : 0
        let y = plateY(i), z = plateZ(i)
        let x0 = plateLeft, x1 = plateRight
        let hw = (x1 - x0) / 2, hh = Self.halfHeight
        let centre = V3((x0 + x1) / 2, y, z)
        // Beveled smoked-quartz slide.
        let quartz = CausticMaterial(kind: .glass, base: F3(0.05, 0.042, 0.035), opacity: Float(0.62 + 0.2 * pop),
                                     emission: CausticLight.amber, glow: Float(0.05 + 0.15 * pop), roughness: 0.05)
        d.mesh(CausticMatrix.translate(centre), quartz, alpha: a, doors: false) { $0.box(.zero, F3(Float(hw), Float(hh), 2.4), chamfer: 1.8) }
        // Specular rim light along the top bevel (stronger on the popped slide).
        d.line([V3(x0 + 3, y - hh + 0.6, z + 2.6), V3(x1 - 3, y - hh + 0.6, z + 2.6)], width: Float(0.6 + pop),
               color: CausticLight.ivory * Float(0.25 + 0.6 * pop), alpha: a, soft: 1.2)

        let surface = z + 2.5
        let barX0 = x0 + 62
        let barMax = (x1 - 34) - barX0
        if plate.fractured {
            // A jagged dark iron fracture across the plate body only: clear of the
            // date on the left and of the SHUTTER engraving in the lower right.
            var rng = SplitMix(seed: UInt64(i + 17))
            let fx0 = x0 + 56, fx1 = x1 - 6
            var pts: [V3] = [V3(fx0, y - 4, surface)]
            var x = fx0
            while x < fx1 {
                x += 8 + rng.unit() * 10
                pts.append(V3(min(x, fx1), y - 2 + (rng.unit() * 2 - 1) * 7, surface))
            }
            d.line(pts, width: 2.0, color: F3(0.002, 0.002, 0.002), alpha: a, ink: true, soft: 0.2)
            d.line(pts.map { $0 + V3(0, 1.3, 0.1) }, width: 0.6, color: CausticLight.slate * 0.5, alpha: a, soft: 0.4)
            d.anamorphic("SHUTTER", .engraved, at: V3(x1 - 52, y + 13, surface), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 6.5,
                         color: CausticLight.ivory * 0.6, alpha: a)
        } else {
            let len = max(4, barMax * plate.barLength)
            // Backups: razor echo-notches that cut *through* the light.
            let n = plate.notches
            var cuts: [Double] = []
            if n > 0 {
                let grouped = n >= 15
                let step = grouped ? 2.4 : len / Double(n + 1)
                for k in 0..<n {
                    let x: Double = grouped
                        ? barX0 + len * 0.12 + Double(k / 5) * (5 * step + 7) + Double(k % 5) * step
                        : barX0 + step * Double(k + 1)
                    guard x < barX0 + len - 1 else { break }
                    cuts.append(x)
                }
            }
            let slow = 1 - plate.focus                         // 0 = brisk (< 1 m) … 1 = 15 m
            if plate.unfinished {
                // A subdued, broken ember line (never striped squares), sliced by the notches.
                var x = barX0
                while x < barX0 + len {
                    d.line([V3(x, y, surface), V3(min(x + 6, barX0 + len), y, surface)], width: 1.3, color: CausticLight.ember * 0.55, alpha: a, soft: 0.8)
                    x += 10
                }
            } else {
                // One continuous stroke: a razor 1.4 pt gold needle for a brisk
                // morning widening smoothly into a diffused amber→copper band.
                let copper = causticLinear(0xB0643A)
                let width = Float(1.4 + slow * slow * 9.6)
                let col = slow < 0.5 ? CausticLight.gold * Float(1 - slow * 2) + CausticLight.amber * Float(slow * 2)
                                     : CausticLight.amber * Float(2 - slow * 2) + copper * Float(slow * 2 - 1)
                // Brisk mornings stay a hard, hot needle; slow ones diffuse into copper.
                let gain = Float(1.15 - 0.3 * slow)
                d.line([V3(barX0, y, surface), V3(barX0 + len, y, surface)], width: width, color: col * gain, alpha: a, soft: Float(0.25 + slow * slow * 3.8))
                if slow < 0.35 { d.point(V3(barX0 + len, y, surface), size: 3, color: CausticLight.ivory * 0.9, alpha: a) }
            }
            for x in cuts {
                // Each notch is cut after the light is laid down, so it slices
                // clean through the glowing bar (and its bloom) as a dark groove.
                d.line([V3(x, y - 10, surface + 0.1), V3(x, y + 10, surface + 0.1)], width: 1.2, color: F3(0.0006, 0.0006, 0.0008),
                       alpha: a, soft: 0.05, cut: true)
            }
        }
        // Wake-up check seal at the right edge.
        let sealC = V3(x1 - 17, y, surface)
        switch plate.seal {
        case .sunRing:
            // One crisp light ring on the plate face (no mesh, so no refracted ghost),
            // with fine sun ticks around it.
            d.ring(sealC, radius: 7, from: 0, to: 2 * .pi, width: 1.4, color: CausticLight.gold * 1.15, alpha: a, soft: 0.9)
            for t in 0..<8 {
                let ang = Double(t) / 8 * 2 * .pi
                d.line([sealC + V3(9.5 * cos(ang), 9.5 * sin(ang), 0), sealC + V3(11 * cos(ang), 11 * sin(ang), 0)],
                       width: 0.6, color: CausticLight.gold * 0.6, alpha: a, soft: 0.4)
            }
        case .eclipsed:
            // A split ring with a bright vermilion loop-back seam.
            // Crisp dark-slate split ring with a controlled deep-vermilion loop-back seam (capped below white).
            d.ring(sealC, radius: 7, from: 0.25 * .pi, to: 1.85 * .pi, width: 1.4, color: CausticLight.slate * 0.9, alpha: a)
            d.ring(sealC, radius: 7, from: -0.12 * .pi, to: 0.18 * .pi, width: 1.3, color: CausticLight.vermilion * 0.8, alpha: a, soft: 0.8)
            d.line([sealC + V3(7 * cos(0.18 * .pi), 7 * sin(0.18 * .pi), 0), sealC + V3(3.5, 1.5, 0)], width: 0.9,
                   color: CausticLight.vermilion * 0.7, alpha: a, soft: 0.7)
        case .none:
            break
        }
        // Date engraved at the plate's left edge.
        let f = DateFormatter(); f.dateFormat = "EEE dd"
        d.anamorphic(f.string(from: r.ringAt).uppercased(), .readout, at: V3(x0 + 9, y, surface), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 9,
                     color: CausticLight.brassLit * 0.95, alpha: a, anchor: .leading, weight: 0.3)
        if pop > 0.05 {
            // Telemetry projected in the dark window the rack parted beneath the slide.
            d.anamorphic(CausticPlate.telemetry(r), .readout, at: V3((x0 + x1) / 2, y + hh + Self.parting / 2 + 2, Self.wellZ - 30),
                         a: V3(1, 0, 0), b: V3(0, 1, 0), points: 8, color: CausticLight.ivory * 0.95, alpha: a * Float(pop), weight: 0.3,
                         maxWidth: layout.size.width * 0.88)
        }
    }

    /// Plate index under a screen point (for the edge scrub).
    func plateIndex(at point: CGPoint) -> Int? {
        for i in records.indices {
            let y = plateY(i), z = plateZ(i)
            let a = cam.point(V3(plateLeft, y - Self.pitch / 2, z)), b = cam.point(V3(plateLeft, y + Self.pitch / 2, z))
            if point.y >= a.y, point.y < b.y { return i }
        }
        return nil
    }

    /// Screen y of the first plate's top edge (the close gesture owns everything above it).
    var headerBottom: Double {
        guard !records.isEmpty else { return layout.size.height }
        return Double(cam.point(V3(plateLeft, plateY(0) - Self.halfHeight, plateZ(0))).y)
    }
}
