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
                b.quadOut(V3(x, -300, top).f, V3(x, H + 600, top).f, V3(x, H + 600, bottom).f, V3(x, -300, bottom).f, inside: inside)
            }
        }
        d.mesh(.identity, .basalt, alpha: a, doors: false) { b in
            b.quadOut(V3(0, -300, Self.wellZ - 70).f, V3(W, -300, Self.wellZ - 70).f, V3(W, H + 900, Self.wellZ - 70 - 160).f, V3(0, H + 900, Self.wellZ - 70 - 160).f,
                      inside: F3(Float(W / 2), Float(H / 2), 0))
        }
        // Brass rack rails.
        for x in [plateLeft - 7, plateRight + 7] {
            let pts = [V3(x, -200, Self.wellZ - 6).f, V3(x, H + 900, Self.wellZ - 6 - 160).f]
            d.mesh(.identity, .brass(polish: 0.3, brushed: 0.9), alpha: a, doors: false) { $0.tube(pts, radius: 2.2, sides: 10) }
        }
        d.lights.append(.init(position: F3(Float(W * 0.3), -40, Float(Self.wellZ + 90)), radius: 260, color: CausticLight.amber * 0.5))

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
            // Cracked straight through by a jagged iron fracture; no warm beam.
            var rng = SplitMix(seed: UInt64(i + 17))
            var pts: [V3] = [V3(x0 + 4, y - 8, surface)]
            var x = x0 + 4
            while x < x1 - 4 {
                x += 8 + rng.unit() * 10
                pts.append(V3(min(x, x1 - 4), y + (rng.unit() * 2 - 1) * 12, surface))
            }
            d.line(pts, width: 2.0, color: F3(0.002, 0.002, 0.002), alpha: a, ink: true, soft: 0.2)
            d.line(pts.map { $0 + V3(0, 1.3, 0.1) }, width: 0.6, color: CausticLight.slate * 0.5, alpha: a, soft: 0.4)
            d.anamorphic("SHUTTER", .engraved, at: V3(x1 - 52, y + 13, surface), a: V3(1, 0, 0), b: V3(0, 1, 0), points: 6.5,
                         color: CausticLight.ivory * 0.6, alpha: a)
        } else {
            let len = max(4, barMax * plate.barLength)
            let p0 = V3(barX0, y, surface), p1 = V3(barX0 + len, y, surface)
            if plate.focus > 0.6 {
                // Brisk morning: a razor gold needle with a bright tip glint.
                d.line([p0, p1], width: 1.1, color: CausticLight.gold * 1.6, alpha: a, soft: 1.4)
                d.point(p1, size: 3, color: CausticLight.ivory * 0.9, alpha: a)
            } else {
                // Slow morning: a graduated, textured amber→copper band.
                let width = 3 + (1 - plate.focus) * 8
                let copper = causticLinear(0xB0643A)
                var rng = SplitMix(seed: UInt64(i + 101))
                let rows = 7
                for k in 0..<rows {
                    let t = Double(k) / Double(rows - 1) - 0.5
                    let fall = Float(exp(-t * t * 6))
                    let col = CausticLight.amber * (1 - Float(abs(t))) + copper * Float(abs(t) * 2)
                    var segs: [V3] = []
                    let n = 24
                    for j in 0...n {
                        let x = barX0 + len * Double(j) / Double(n)
                        segs.append(V3(x, y + t * width + (rng.unit() - 0.5) * 0.5, surface))
                    }
                    if plate.unfinished {
                        for j in stride(from: 0, to: n, by: 3) { d.line([segs[j], segs[j + 1]], width: 0.9, color: CausticLight.ember, alpha: a * fall, soft: 0.6) }
                    } else {
                        d.line(segs, width: Float(width / Double(rows) + 0.4), color: col * (0.9 + 0.5 * fall), alpha: a * (0.35 + 0.65 * fall), soft: 0.6)
                    }
                }
            }
            // Backups: razor dark echo-notches; 15 + read as a grouped grating.
            let n = plate.notches
            if n > 0 {
                let grouped = n >= 15
                let step = grouped ? 2.2 : len / Double(n + 1)
                for k in 0..<n {
                    let x: Double = grouped
                        ? barX0 + len * 0.12 + Double(k / 5) * (5 * step + 7) + Double(k % 5) * step
                        : barX0 + step * Double(k + 1)
                    guard x < barX0 + len + 6 else { break }
                    d.line([V3(x, y - 10, surface + 0.1), V3(x, y + 10, surface + 0.1)], width: 1.0, color: F3(0.001, 0.001, 0.0012),
                           alpha: a, ink: true, soft: 0.05)
                }
            }
        }
        // Wake-up check seal at the right edge.
        let sealC = V3(x1 - 17, y, surface)
        switch plate.seal {
        case .sunRing:
            d.add(.torus(14), CausticMatrix.translate(sealC) * CausticMatrix.scale(7), .light(CausticLight.gold * 1.4), alpha: a, doors: false)
        case .eclipsed:
            // A split ring with a bright vermilion loop-back seam.
            d.ring(sealC, radius: 7, from: 0.25 * .pi, to: 1.85 * .pi, width: 1.4, color: CausticLight.slate * 0.9, alpha: a)
            d.ring(sealC, radius: 7, from: -0.12 * .pi, to: 0.18 * .pi, width: 1.6, color: CausticLight.vermilionGold * 2.2, alpha: a, soft: 2)
            d.line([sealC + V3(7 * cos(0.18 * .pi), 7 * sin(0.18 * .pi), 0), sealC + V3(3.5, 1.5, 0)], width: 1.1,
                   color: CausticLight.vermilionGold * 2, alpha: a, soft: 1.5)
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
