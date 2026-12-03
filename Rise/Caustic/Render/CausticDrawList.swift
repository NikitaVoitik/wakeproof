import SwiftUI
import simd

typealias F2 = SIMD2<Float>
typealias F3 = SIMD3<Float>
typealias F4 = SIMD4<Float>

extension V3 {
    var f: F3 { F3(Float(x), Float(y), Float(z)) }
}

/// sRGB hex → linear-light RGB (the scene renders in linear HDR).
func causticLinear(_ hex: UInt32) -> F3 {
    func c(_ v: UInt32) -> Float {
        let s = Float(v) / 255
        return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }
    return F3(c((hex >> 16) & 0xFF), c((hex >> 8) & 0xFF), c(hex & 0xFF))
}

/// Linear-light versions of the chamber palette (§3).
enum CausticLight {
    static let obsidian = causticLinear(0x0B0C0E)
    static let obsidianDeep = causticLinear(0x060709)
    static let brass = causticLinear(0x7C694D)
    static let brassLit = causticLinear(0xB89A6A)
    static let slate = causticLinear(0x6E7782)
    static let slateDim = causticLinear(0x3A4048)
    static let amber = causticLinear(0xF0A442)
    static let titanium = causticLinear(0x1C1E22)
    static let titaniumLit = causticLinear(0x34373D)
    static let iron = causticLinear(0x15161A)
    static let nowSilver = causticLinear(0xE4E6EA)
    static let candle = causticLinear(0xE69038)
    static let ivory = causticLinear(0xDDD2C0)
    static let ember = causticLinear(0xC8472A)
    static let gold = causticLinear(0xF3C25C)
    static let deepAmber = causticLinear(0xE0892E)
    static let vermilionGold = causticLinear(0xD9622C)
    /// Deep vermilion (the eclipsed check seal's loop-back seam).
    static let vermilion = causticLinear(0xB8351E)

    static func fire(_ d: Difficulty) -> F3 {
        switch d {
        case .easy: gold
        case .normal: deepAmber
        case .hard: vermilionGold
        }
    }
}

// MARK: Materials

/// Physically based material for the chamber's real 3D objects.
struct CausticMaterial {
    enum Kind: Float { case stone = 0, metal = 1, glass = 2, emissive = 3, mirror = 4 }
    var kind: Kind
    var base: F3
    var opacity: Float = 1
    /// Emitted radiance (HDR, linear). For glass: the colour of trapped internal light.
    var emission: F3 = .zero
    /// Glass: strength of internal transmitted glow (0 = smoked dark quartz).
    var glow: Float = 0
    var roughness: Float = 0.5
    var metallic: Float = 0
    /// Brushed anisotropy 0…1 along the object's local x axis.
    var brushed: Float = 0
    /// Knurl frequency (rings) — 0 = smooth.
    var knurl: Float = 0
    /// Glass: 1 = smoked quartz (dense slate absorption, silver grazing rim).
    /// Stone: 0…1 honed finish (damps the specular so it never mirrors the key).
    var smoke: Float = 0

    static func brass(polish: Float = 0.35, brushed: Float = 0.6, knurl: Float = 0) -> CausticMaterial {
        CausticMaterial(kind: .metal, base: CausticLight.brassLit * 0.9, roughness: polish, metallic: 1, brushed: brushed, knurl: knurl)
    }
    static let titanium = CausticMaterial(kind: .metal, base: F3(0.075, 0.078, 0.085), roughness: 0.38, metallic: 1, brushed: 0.9)
    static let castIron = CausticMaterial(kind: .metal, base: F3(0.035, 0.035, 0.04), roughness: 0.62, metallic: 1, brushed: 0.3)
    static let obsidian = CausticMaterial(kind: .stone, base: CausticLight.obsidian, roughness: 0.32)
    static let basalt = CausticMaterial(kind: .stone, base: CausticLight.obsidianDeep, roughness: 0.7)
    static let mirror = CausticMaterial(kind: .mirror, base: F3(0.55, 0.56, 0.58), roughness: 0.08, metallic: 1)

    /// Cut crystal: armed glass glows from inside with `fire`; disarmed it is smoked quartz.
    static func crystal(fire: F3, glow: Float, opacity: Float = 0.55) -> CausticMaterial {
        CausticMaterial(kind: .glass, base: F3(0.10, 0.085, 0.07), opacity: opacity, emission: fire, glow: glow, roughness: 0.05)
    }
    static func smoked(opacity: Float = 0.5) -> CausticMaterial {
        CausticMaterial(kind: .glass, base: CausticLight.slate * 0.35, opacity: opacity, emission: CausticLight.slate * 0.06, glow: 0.12, roughness: 0.06, smoke: 1)
    }
    static func light(_ c: F3) -> CausticMaterial { CausticMaterial(kind: .emissive, base: .zero, emission: c) }
}

// MARK: Meshes

/// Interleaved mesh vertex: position, normal, uv, part (0 body, 1 obsidian detail, 2 brass, 3 mirror).
struct CausticVertex {
    var p: F3
    var n: F3
    var uv: F2
    var part: Float
}

/// Unit meshes built once and cached on the GPU.
enum CausticMeshKey: Hashable {
    case sphere
    case cylinder              // r 1, z 0…1, capped
    case torus(Int)            // major 1, minor = n/100
    case disc                  // r 1 at z 0 facing +z
    case crystalGlass(MissionKind)
    case crystalParts(MissionKind)
}

struct CausticMeshBuilder {
    var verts: [CausticVertex] = []

    var count: Int { verts.count }

    mutating func tri(_ a: F3, _ b: F3, _ c: F3, part: Float = 0, uv: (F2, F2, F2) = (.zero, .zero, .zero)) {
        let n = simd_normalize(simd_cross(b - a, c - a))
        guard n.x.isFinite else { return }
        verts.append(CausticVertex(p: a, n: n, uv: uv.0, part: part))
        verts.append(CausticVertex(p: b, n: n, uv: uv.1, part: part))
        verts.append(CausticVertex(p: c, n: n, uv: uv.2, part: part))
    }

    /// Triangle oriented so its normal points away from `inside`.
    mutating func triOut(_ a: F3, _ b: F3, _ c: F3, inside: F3, part: Float = 0) {
        let n = simd_cross(b - a, c - a)
        if simd_dot(n, (a + b + c) / 3 - inside) < 0 { tri(a, c, b, part: part) } else { tri(a, b, c, part: part) }
    }

    mutating func quadOut(_ a: F3, _ b: F3, _ c: F3, _ d: F3, inside: F3, part: Float = 0) {
        triOut(a, b, c, inside: inside, part: part)
        triOut(a, c, d, inside: inside, part: part)
    }

    /// Quad seen from inside a cavity (chamber shell, well walls): its normal
    /// points toward `inside`, so the camera within sees its front face.
    mutating func quadIn(_ a: F3, _ b: F3, _ c: F3, _ d: F3, inside: F3, part: Float = 0) {
        let centre = (a + b + c + d) / 4
        quadOut(a, b, c, d, inside: centre + (centre - inside), part: part)
    }

    /// Smooth-shaded quad with explicit per-corner normals.
    mutating func smoothQuad(_ p: [F3], _ n: [F3], uv: [F2] = [.zero, .zero, .zero, .zero], part: Float = 0) {
        for i in [0, 1, 2, 0, 2, 3] { verts.append(CausticVertex(p: p[i], n: n[i], uv: uv[i], part: part)) }
    }

    /// Convex hull-free chamfered box centred on `c` with half extents `h`.
    mutating func box(_ c: F3, _ h: F3, chamfer: Float, part: Float = 0) {
        let k = min(chamfer, min(h.x, min(h.y, h.z)) * 0.45)
        let i = h - F3(repeating: k)
        // Six faces.
        for axis in 0..<3 {
            for s: Float in [-1, 1] {
                var u = F3.zero, v = F3.zero, w = F3.zero
                u[(axis + 1) % 3] = i[(axis + 1) % 3]
                v[(axis + 2) % 3] = i[(axis + 2) % 3]
                w[axis] = s * h[axis]
                quadOut(c + w - u - v, c + w + u - v, c + w + u + v, c + w - u + v, inside: c, part: part)
            }
        }
        // Twelve edge chamfers.
        for axis in 0..<3 {
            let a1 = (axis + 1) % 3, a2 = (axis + 2) % 3
            for s1: Float in [-1, 1] {
                for s2: Float in [-1, 1] {
                    var p1 = F3.zero, p2 = F3.zero, e = F3.zero
                    p1[a1] = s1 * h[a1]; p1[a2] = s2 * i[a2]
                    p2[a1] = s1 * i[a1]; p2[a2] = s2 * h[a2]
                    e[axis] = i[axis]
                    quadOut(c + p1 - e, c + p1 + e, c + p2 + e, c + p2 - e, inside: c, part: part)
                }
            }
        }
        // Eight corners.
        for sx: Float in [-1, 1] {
            for sy: Float in [-1, 1] {
                for sz: Float in [-1, 1] {
                    let s = F3(sx, sy, sz)
                    triOut(c + s * F3(h.x, i.y, i.z), c + s * F3(i.x, h.y, i.z), c + s * F3(i.x, i.y, h.z), inside: c, part: part)
                }
            }
        }
    }

    /// Surface of revolution about the local z axis: profile = (radius, z) from bottom to top.
    mutating func lathe(_ profile: [(Float, Float)], segments: Int = 32, part: Float = 0,
                        transform: (F3) -> F3 = { $0 }, normalTransform: (F3) -> F3 = { $0 }) {
        // Profile normals from neighbouring points.
        var pn: [F2] = []
        for j in 0..<profile.count {
            let a = profile[max(0, j - 1)], b = profile[min(profile.count - 1, j + 1)]
            let t = F2(b.0 - a.0, b.1 - a.1)
            var n = F2(t.y, -t.x)
            if simd_length(n) < 1e-6 { n = F2(1, 0) }
            pn.append(simd_normalize(n))
        }
        for s in 0..<segments {
            let a0 = Float(s) / Float(segments) * 2 * .pi, a1 = Float(s + 1) / Float(segments) * 2 * .pi
            for j in 0..<(profile.count - 1) {
                let (r0, z0) = profile[j], (r1, z1) = profile[j + 1]
                let p = [F3(r0 * cos(a0), r0 * sin(a0), z0), F3(r0 * cos(a1), r0 * sin(a1), z0),
                         F3(r1 * cos(a1), r1 * sin(a1), z1), F3(r1 * cos(a0), r1 * sin(a0), z1)]
                let n = [F3(pn[j].x * cos(a0), pn[j].x * sin(a0), pn[j].y), F3(pn[j].x * cos(a1), pn[j].x * sin(a1), pn[j].y),
                         F3(pn[j + 1].x * cos(a1), pn[j + 1].x * sin(a1), pn[j + 1].y), F3(pn[j + 1].x * cos(a0), pn[j + 1].x * sin(a0), pn[j + 1].y)]
                let uv = [F2(Float(s) / Float(segments), Float(j)), F2(Float(s + 1) / Float(segments), Float(j)),
                          F2(Float(s + 1) / Float(segments), Float(j + 1)), F2(Float(s) / Float(segments), Float(j + 1))]
                smoothQuad(p.map(transform), n.map { simd_normalize(normalTransform($0)) }, uv: uv, part: part)
            }
        }
    }

    /// A smooth tube following a polyline (strings, wires, bridges).
    mutating func tube(_ pts: [F3], radius: Float, sides: Int = 8, part: Float = 0) {
        guard pts.count >= 2 else { return }
        var frames: [(F3, F3)] = []
        for j in 0..<pts.count {
            let t = simd_normalize(pts[min(pts.count - 1, j + 1)] - pts[max(0, j - 1)])
            var ref = F3(0, 0, 1)
            if abs(simd_dot(ref, t)) > 0.9 { ref = F3(1, 0, 0) }
            let u = simd_normalize(simd_cross(t, ref))
            let v = simd_cross(t, u)
            frames.append((u, v))
        }
        for j in 0..<(pts.count - 1) {
            for s in 0..<sides {
                let a0 = Float(s) / Float(sides) * 2 * .pi, a1 = Float(s + 1) / Float(sides) * 2 * .pi
                func dir(_ k: Int, _ a: Float) -> F3 { frames[k].0 * cos(a) + frames[k].1 * sin(a) }
                let n = [dir(j, a0), dir(j, a1), dir(j + 1, a1), dir(j + 1, a0)]
                let p = [pts[j] + n[0] * radius, pts[j] + n[1] * radius, pts[j + 1] + n[2] * radius, pts[j + 1] + n[3] * radius]
                smoothQuad(p, n, uv: [F2(Float(j), 0), F2(Float(j), 1), F2(Float(j + 1), 1), F2(Float(j + 1), 0)], part: part)
            }
        }
    }

    /// Extrudes a convex 2D polygon (x, z) through y ∈ [y0, y1].
    mutating func extrudeConvexXZ(_ poly: [F2], y0: Float, y1: Float, part: Float = 0) {
        let c2 = poly.reduce(F2.zero, +) / Float(poly.count)
        let inside = F3(c2.x, (y0 + y1) / 2, c2.y)
        for k in 0..<poly.count {
            let a = poly[k], b = poly[(k + 1) % poly.count]
            quadOut(F3(a.x, y0, a.y), F3(b.x, y0, b.y), F3(b.x, y1, b.y), F3(a.x, y1, a.y), inside: inside, part: part)
            triOut(F3(c2.x, y0, c2.y), F3(a.x, y0, a.y), F3(b.x, y0, b.y), inside: inside, part: part)
            triOut(F3(c2.x, y1, c2.y), F3(a.x, y1, a.y), F3(b.x, y1, b.y), inside: inside, part: part)
        }
    }

    /// Extrudes a convex 2D polygon (y, z) along x ∈ [x0, x1] (beveled slabs and plinths).
    mutating func extrudeConvexYZ(_ poly: [F2], x0: Float, x1: Float, part: Float = 0) {
        let c2 = poly.reduce(F2.zero, +) / Float(poly.count)
        let inside = F3((x0 + x1) / 2, c2.x, c2.y)
        for k in 0..<poly.count {
            let a = poly[k], b = poly[(k + 1) % poly.count]
            quadOut(F3(x0, a.x, a.y), F3(x0, b.x, b.y), F3(x1, b.x, b.y), F3(x1, a.x, a.y), inside: inside, part: part)
            triOut(F3(x0, c2.x, c2.y), F3(x0, a.x, a.y), F3(x0, b.x, b.y), inside: inside, part: part)
            triOut(F3(x1, c2.x, c2.y), F3(x1, a.x, a.y), F3(x1, b.x, b.y), inside: inside, part: part)
        }
    }

    // MARK: Chamber pieces

    /// The alarm: a triangular cut-crystal bar along x (0…L), cross-section
    /// y ∈ [−hb, hb] at the base, apex at height h; every edge chamfered so the
    /// bevels catch Fresnel light.
    /// The prism's end bevel length `e` and faceted end-crown overhang (shared by
    /// the mesh, the ridge/core lines and the bench beam that leaves the crown).
    static func prismEnds(length L: Float, halfBase hb: Float, height h: Float, chamfer: Float) -> (e: Float, crown: Float) {
        let c = min(chamfer, hb * 0.4, h * 0.24)
        let e = min(c * 1.4, L * 0.1)
        return (e, min(e * 0.9, L * 0.06))
    }

    mutating func prism(length L: Float, halfBase hb: Float, height h: Float, chamfer: Float = 1.2) {
        let c = min(chamfer, hb * 0.4, h * 0.24)
        // Chamfered triangle (y, z): each corner replaced by two points.
        let A = F2(-hb, 0), B = F2(hb, 0), C = F2(0, h)
        func toward(_ p: F2, _ q: F2, _ d: Float) -> F2 { p + simd_normalize(q - p) * d }
        let section: [F2] = [toward(A, B, c), toward(B, A, c), toward(B, C, c), toward(C, B, c), toward(C, A, c), toward(A, C, c)]
        let centroid = (A + B + C) / 3
        let (e, crown) = Self.prismEnds(length: L, halfBase: hb, height: h, chamfer: chamfer)
        // End bevel rings: inset sections at the very ends.
        func inset(_ p: F2) -> F2 { centroid + (p - centroid) * (1 - min(0.35, c * 2.2 / max(h, 1))) }
        let rings: [(Float, [F2])] = [(0, section.map(inset)), (e, section), (L - e, section), (L, section.map(inset))]
        let inside = F3(L / 2, centroid.x, centroid.y)
        for r in 0..<(rings.count - 1) {
            let (x0, s0) = rings[r], (x1, s1) = rings[r + 1]
            for k in 0..<section.count {
                let k1 = (k + 1) % section.count
                quadOut(F3(x0, s0[k].x, s0[k].y), F3(x0, s0[k1].x, s0[k1].y), F3(x1, s1[k1].x, s1[k1].y), F3(x1, s1[k].x, s1[k].y), inside: inside)
            }
        }
        // Faceted end crowns: each end rises to a shallow point (cut, not sawn).
        for (x, s) in [rings[0], rings[3]] {
            let cc = F3(x == 0 ? -crown : L + crown, centroid.x, centroid.y)
            for k in 0..<s.count {
                let k1 = (k + 1) % s.count
                triOut(cc, F3(x, s[k].x, s[k].y), F3(x, s[k1].x, s[k1].y), inside: inside)
            }
        }
    }

    /// Torus about z: major radius R, minor r.
    mutating func torus(R: Float, r: Float, segments: Int = 72, sides: Int = 10, part: Float = 0) {
        for s in 0..<segments {
            let a0 = Float(s) / Float(segments) * 2 * .pi, a1 = Float(s + 1) / Float(segments) * 2 * .pi
            for t in 0..<sides {
                let b0 = Float(t) / Float(sides) * 2 * .pi, b1 = Float(t + 1) / Float(sides) * 2 * .pi
                func pt(_ a: Float, _ b: Float) -> (F3, F3) {
                    let n = F3(cos(b) * cos(a), cos(b) * sin(a), sin(b))
                    return (F3(cos(a) * R, sin(a) * R, 0) + n * r, n)
                }
                let q = [pt(a0, b0), pt(a1, b0), pt(a1, b1), pt(a0, b1)]
                smoothQuad(q.map(\.0), q.map(\.1),
                           uv: [F2(Float(s) / Float(segments), Float(t) / Float(sides)), F2(Float(s + 1) / Float(segments), Float(t) / Float(sides)),
                                F2(Float(s + 1) / Float(segments), Float(t + 1) / Float(sides)), F2(Float(s) / Float(segments), Float(t + 1) / Float(sides))],
                           part: part)
            }
        }
    }

    /// Flat disc (or annulus) at z = 0 facing +z.
    mutating func disc(r: Float, inner: Float = 0, segments: Int = 48, part: Float = 0) {
        for s in 0..<segments {
            let a0 = Float(s) / Float(segments) * 2 * .pi, a1 = Float(s + 1) / Float(segments) * 2 * .pi
            let o0 = F3(cos(a0), sin(a0), 0), o1 = F3(cos(a1), sin(a1), 0)
            let n = F3(0, 0, 1)
            if inner > 0 {
                smoothQuad([o0 * inner, o1 * inner, o1 * r, o0 * r], [n, n, n, n], part: part)
            } else {
                verts.append(CausticVertex(p: .zero, n: n, uv: .zero, part: part))
                verts.append(CausticVertex(p: o0 * r, n: n, uv: .zero, part: part))
                verts.append(CausticVertex(p: o1 * r, n: n, uv: .zero, part: part))
            }
        }
    }

    // MARK: Mission crystals — nine sculpted silhouettes (unit height, base at z 0)

    /// Builds either the transmissive glass of a mission crystal (`glass: true`)
    /// or its opaque obsidian / brass / mirror details.
    mutating func crystal(_ kind: MissionKind, glass: Bool) {
        let G: Float = 0, D: Float = 1, M: Float = 2, S: Float = 3
        func body(_ f: () -> Void) { if glass { f() } }
        func parts(_ f: () -> Void) { if !glass { f() } }
        switch kind {
        case .math:
            // Faceted slab with a gem crown.
            body {
                box(F3(0, 0, 0.36), F3(0.34, 0.1, 0.36), chamfer: 0.05)
                extrudeConvexXZ([F2(-0.34, 0.72), F2(0.34, 0.72), F2(0.2, 0.9), F2(0, 1.0), F2(-0.2, 0.9)], y0: -0.1, y1: 0.1)
            }
            parts { box(F3(0, 0, 0.03), F3(0.38, 0.13, 0.03), chamfer: 0.012, part: M) }
        case .shake:
            // Thick blown-glass ampoule between machined brass end caps.
            body {
                lathe([(0.0, 0.1), (0.14, 0.11), (0.21, 0.18), (0.22, 0.3), (0.22, 0.72), (0.21, 0.82), (0.14, 0.89), (0.0, 0.9)], segments: 28)
            }
            parts {
                lathe([(0, 0), (0.27, 0), (0.27, 0.1), (0.2, 0.12), (0, 0.12)], segments: 28, part: M)
                lathe([(0, 0.88), (0.2, 0.88), (0.27, 0.9), (0.27, 1.0), (0, 1.0)], segments: 28, part: M)
            }
        case .memory:
            // Stepped mirror prism.
            body {
                box(F3(0, 0, 0.17), F3(0.32, 0.15, 0.17), chamfer: 0.03)
                box(F3(0, 0, 0.5), F3(0.24, 0.13, 0.16), chamfer: 0.03)
                box(F3(0, 0, 0.82), F3(0.16, 0.11, 0.16), chamfer: 0.03)
            }
            parts {
                box(F3(0, 0.152, 0.17), F3(0.27, 0.006, 0.12), chamfer: 0.004, part: S)
                box(F3(0, 0.132, 0.5), F3(0.19, 0.006, 0.11), chamfer: 0.004, part: S)
                box(F3(0, 0.112, 0.82), F3(0.11, 0.006, 0.11), chamfer: 0.004, part: S)
            }
        case .typing:
            // A flat slate prism: a wedge of glass carrying a matte slate plate.
            body { extrudeConvexXZ([F2(-0.36, 0), F2(0.36, 0), F2(0.33, 0.86), F2(0, 0.96), F2(-0.33, 0.86)], y0: -0.07, y1: 0.07) }
            parts {
                // Honed slate plate in a fine machined brass bezel.
                // Honed slate plate, framed by a chamfered brass bezel seated just
                // proud of its face so a thin warm border catches the rake light.
                box(F3(0, 0.075, 0.48), F3(0.27, 0.008, 0.2), chamfer: 0.006, part: 5)
                for sx: Float in [-1, 1] {
                    box(F3(sx * 0.2775, 0.076, 0.48), F3(0.0075, 0.009, 0.215), chamfer: 0.003, part: M)
                    box(F3(0, 0.076, 0.48 + sx * 0.2075), F3(0.285, 0.009, 0.0075), chamfer: 0.003, part: M)
                }
            }
        case .walk:
            // Arched corridor crystal: two pillars and a vaulted arch.
            body {
                box(F3(-0.26, 0, 0.32), F3(0.09, 0.16, 0.32), chamfer: 0.025)
                box(F3(0.26, 0, 0.32), F3(0.09, 0.16, 0.32), chamfer: 0.025)
                let n = 12
                for k in 0..<n {
                    let a0 = Float(k) / Float(n) * .pi, a1 = Float(k + 1) / Float(n) * .pi
                    let r0: Float = 0.17, r1: Float = 0.35
                    func p(_ a: Float, _ r: Float) -> F2 { F2(cos(a) * r, 0.64 + sin(a) * r) }
                    extrudeConvexXZ([p(a0, r0), p(a0, r1), p(a1, r1), p(a1, r0)], y0: -0.16, y1: 0.16)
                }
            }
            parts { box(F3(0, 0, 0.015), F3(0.36, 0.17, 0.015), chamfer: 0.006, part: D) }
        case .order:
            // Multi-lens cluster on a brass stem.
            body {
                for (dx, z, r) in [(-0.18 as Float, 0.48 as Float, 0.16 as Float), (0.18, 0.48, 0.16), (0, 0.8, 0.18)] {
                    lathe([(0, -0.07), (r * 0.7, -0.05), (r, 0), (r * 0.7, 0.05), (0, 0.07)], segments: 24,
                          transform: { F3($0.x + dx, $0.z, -$0.y + z) }, normalTransform: { F3($0.x, $0.z, -$0.y) })
                }
            }
            parts {
                lathe([(0, 0), (0.05, 0), (0.04, 0.62), (0, 0.62)], segments: 12, part: M)
                for (dx, z, r) in [(-0.18 as Float, 0.48 as Float, 0.16 as Float), (0.18, 0.48, 0.16), (0, 0.8, 0.18)] {
                    torus(R: r, r: 0.018, segments: 24, sides: 6, part: M)
                    let tr = verts.count
                    // Rotate the just-added bezel to face +y and move it into place.
                    for i in (tr - 24 * 6 * 6)..<tr { var v = verts[i]; v.p = F3(v.p.x + dx, v.p.z, -v.p.y + z); v.n = F3(v.n.x, v.n.z, -v.n.y); verts[i] = v }
                }
            }
        case .photo:
            // Recessed pinhole barrel mounted in a crystal column.
            body { lathe([(0, 0), (0.24, 0), (0.24, 0.74), (0.18, 0.86), (0, 0.9)], segments: 6) }
            parts {
                lathe([(0.15, 0), (0.15, 0.36), (0.12, 0.4), (0.07, 0.38), (0.05, 0.3)], segments: 24, part: M,
                      transform: { F3($0.x, $0.z + 0.05, -$0.y + 0.5) }, normalTransform: { F3($0.x, $0.z, -$0.y) })
                disc(r: 0.05, segments: 20, part: D)
                let tr = verts.count
                for i in (tr - 20 * 3)..<tr { var v = verts[i]; v.p = F3(v.p.x, 0.36, -v.p.y + 0.5); v.n = F3(0, 1, 0); verts[i] = v }
            }
        case .scan:
            // Slotted diffraction crystal.
            body { box(F3(0, 0, 0.46), F3(0.28, 0.12, 0.46), chamfer: 0.04) }
            parts {
                for k in 0..<6 {
                    box(F3(0, 0.122, 0.2 + Float(k) * 0.11), F3(0.22, 0.005, 0.018), chamfer: 0.003, part: D)
                }
            }
        case .none:
            // Domed obsidian lens on a machined brass housing.
            body { lathe([(0, 0.2), (0.28, 0.2), (0.27, 0.3), (0.22, 0.4), (0.13, 0.47), (0, 0.5)], segments: 32) }
            parts {
                lathe([(0, 0), (0.34, 0), (0.34, 0.16), (0.3, 0.22), (0.27, 0.2), (0, 0.2)], segments: 32, part: M)
            }
        }
    }
}

// MARK: Draw list

/// Everything one frame of the chamber needs: real 3D meshes with PBR
/// materials, SDF typography, light lines, point lights, caustic sources for
/// the floor shader and the camera. Built on the main actor by the scene
/// renderers and handed to the Metal view.
@MainActor
struct CausticDrawList {
    enum MeshRef { case cached(CausticMeshKey), dynamic(Range<Int>) }

    struct Item {
        var mesh: MeshRef
        var model: simd_float4x4
        var material: CausticMaterial
        var alpha: Float = 1
        /// Rides the archive shutter doors (floor-attached) or stays put (chamber walls).
        var doors: Float = 1
    }

    struct LineVertex {
        var a: F3
        var b: F3
        var prev: F3       // previous polyline point (== a at the first segment)
        var next: F3       // next polyline point (== b at the last segment)
        var color: F4      // rgb (HDR), alpha
        var params: F4     // side ±1, end 0/1, width (pt), softness
    }

    struct TextVertex {
        var p: F3
        var uv: F2
        var color: F4      // rgb (HDR), alpha
        var params: F4     // style (0 light, 1 engraved), weight, halo, screen px per em (filled in shader)
    }

    enum TextStyle: Float { case light = 0, engraved = 1 }
    enum Anchor { case leading, center, trailing }

    struct PointLight {
        var position: F3; var radius: Float; var color: F3
        /// Lights objects only, never the stone floor (no hotspot under it).
        var skipsFloor = false
        /// Also leaves crystal glass alone: lights what sits inside a crystal
        /// without a specular hotspot on the glass in front of it.
        var skipsGlass = false
    }

    /// A caustic source on the floor: a standing crystal bar the dawn light refracts through.
    struct CausticSource {
        var x0: Float, x1: Float
        var s: Float          // floor arc coordinate of the spine
        var height: Float
        var halfBase: Float
        var color: F3
        var intensity: Float
        var focus: Float      // focal throw in floor units
    }

    /// A contact shadow segment on the floor (floor coordinates x, s).
    struct Shadow { var a: F2; var b: F2; var width: Float; var darkness: Float }

    /// A live camera aperture in the scene: a planar disc or rectangle (centre,
    /// half-extent axes) that samples `cameraImage` aspect-filled through the
    /// nocturnal candle-amber curve. Depth-tested like any other surface.
    struct Viewport {
        var centre: V3
        var u: V3
        var v: V3
        var circle: Bool
        var lift: Float = 0.4
        var flash: Float = 0
        var alpha: Float = 1
    }
    var viewports: [Viewport] = []
    /// Key-light intensity (the archive well dims it so the backing stays obsidian).
    var keyLight: Float = 1
    /// Dark cut strokes drawn *after* the additive light (alpha-blended), so a
    /// groove can slice clean through glowing light (archive echo-notches).
    var cutLines: [LineVertex] = []
    /// The latest live camera frame (only while an optical instrument is open).
    var cameraImage: CGImage?

    var camera: CausticCamera
    var items: [Item] = []
    var dynamic = CausticMeshBuilder()
    var lightLines: [LineVertex] = []
    /// Light lying on the stone that standing crystal must hide and refract:
    /// also drawn into the half-resolution "behind the glass" pre-pass.
    var behindLines: [LineVertex] = []
    /// Light trapped inside transparent crystal: drawn after the glass without
    /// depth, so it glows through the body that holds it.
    var trappedLines: [LineVertex] = []
    var inkLines: [LineVertex] = []
    var lightText: [TextVertex] = []
    var inkText: [TextVertex] = []
    var lights: [PointLight] = []
    var sources: [CausticSource] = []
    var shadows: [Shadow] = []

    // Floor
    var drawFloor = true
    var floorX: ClosedRange<Float> = 0...402
    var drumCentre = F2(437, -1020)   // (y, z) of the drum axis
    var drumRadius: Float = 900
    var floorArc: ClosedRange<Float> = -800...800
    /// Minute of day sampled along the floor arc (for the circadian wash).
    var minutes: [Float] = []
    var heat = F4.zero           // world xyz, amount
    var floorDim: Float = 1
    var vermilion: Float = 0
    /// 1 = the active morning: floor is pure zero-nit black.
    var missionBlack: Float = 0
    /// Archive shutter doors: half-floor offset in x and the split line.
    var doors = F2(0, 201)
    var tilt = F2.zero

    // Post
    var bloom: Float = 0.7
    /// Bench horizon falloff to black: centre (x, y), clear radius, width (0 = off).
    var fog: F4 = .zero
    /// When set, anamorphic labels fade out within this many points of the screen edge instead of clipping.
    var edgeFade: Double?
    var nocturnal: Float = 0
    /// Loupe refraction band in screen points (y0, y1, x0, x1); strength in `loupeStrength`.
    var loupe = F4.zero
    var loupeStrength: Float = 0

    init(camera: CausticCamera) { self.camera = camera }

    // MARK: Meshes

    mutating func add(_ key: CausticMeshKey, _ model: simd_float4x4, _ m: CausticMaterial, alpha: Float = 1, doors: Bool = true) {
        guard alpha > 0.002 else { return }
        items.append(Item(mesh: .cached(key), model: model, material: m, alpha: alpha, doors: doors ? 1 : 0))
    }

    /// Records geometry appended to `dynamic` by `build` as one item.
    mutating func mesh(_ model: simd_float4x4 = matrix_identity_float4x4, _ m: CausticMaterial, alpha: Float = 1, doors: Bool = true,
                       _ build: (inout CausticMeshBuilder) -> Void) {
        guard alpha > 0.002 else { return }
        let start = dynamic.count
        build(&dynamic)
        guard dynamic.count > start else { return }
        items.append(Item(mesh: .dynamic(start..<dynamic.count), model: model, material: m, alpha: alpha, doors: doors ? 1 : 0))
    }

    // MARK: Lines

    mutating func line(_ pts: [V3], width: Float, color: F3, alpha: Float = 1, ink: Bool = false, soft: Float = 1, cut: Bool = false,
                       refracted: Bool = false, trapped: Bool = false) {
        guard alpha > 0.002, pts.count >= 2 else { return }
        // A closed loop joins its last segment back onto the first seamlessly.
        let closed = pts.count > 3 && simd_distance(pts[0], pts[pts.count - 1]) < 1e-6
        for j in 0..<(pts.count - 1) {
            let a = pts[j].f, b = pts[j + 1].f
            let prev = j > 0 ? pts[j - 1].f : closed ? pts[pts.count - 2].f : a
            let next = j + 2 < pts.count ? pts[j + 2].f : closed ? pts[1].f : b
            let col = F4(color, alpha)
            let quad: [(Float, Float)] = [(-1, 0), (1, 0), (1, 1), (-1, 0), (1, 1), (-1, 1)]
            for (side, end) in quad {
                let v = LineVertex(a: a, b: b, prev: prev, next: next, color: col, params: F4(side, end, width, soft))
                if cut { cutLines.append(v) } else if ink { inkLines.append(v) } else if !trapped { lightLines.append(v) }
                if refracted && !cut && !ink { behindLines.append(v) }
                if trapped && !cut && !ink { trappedLines.append(v) }
            }
        }
    }

    /// A tiny round point of light (a mote, a bead glint).
    mutating func point(_ p: V3, size: Float, color: F3, alpha: Float = 1) {
        line([p, p], width: size, color: color, alpha: alpha)
    }

    // MARK: Text

    /// Lays SDF text onto a plane: `a` = unit baseline direction, `b` = unit glyph
    /// "down" direction (both world), `size` = em in world units. Returns the width.
    @discardableResult
    mutating func text(_ s: String, _ face: CausticGlyphAtlas.Face, at p: V3, a: V3 = V3(1, 0, 0), b: V3 = V3(0, 1, 0),
                       size: Double, color: F3, alpha: Float = 1, anchor: Anchor = .center, style: TextStyle = .light,
                       weight: Float = 0, halo: Float = 1, tracking: Float = 0.02, maxWidth: Double? = nil) -> Double {
        guard alpha > 0.002, !s.isEmpty else { return 0 }
        let atlas = CausticGlyphAtlas.shared
        var (glyphs, width) = atlas.layout(s, face, tracking: tracking)
        var em = size
        if let maxWidth, Double(width) * em > maxWidth {
            // Fit: shrink down to 72 %, then truncate with an ellipsis.
            em = max(size * 0.72, maxWidth / Double(width))
            if Double(width) * em > maxWidth {
                var t = s
                while t.count > 1 {
                    t.removeLast()
                    let (g2, w2) = atlas.layout(t.trimmingCharacters(in: .whitespaces) + "…", face, tracking: tracking)
                    if Double(w2) * em <= maxWidth { glyphs = g2; width = w2; break }
                }
            }
        }
        let ox: Double = switch anchor {
        case .leading: 0
        case .center: -Double(width) / 2
        case .trailing: -Double(width)
        }
        // Vertically centred on the cap height (baseline sits 0.36 em below the anchor).
        let base = p + b * (0.36 * em)
        let col = F4(color, alpha)
        let nrm = simd_cross(a, b)
        let view = camera.eye - p
        let graze = simd_length(nrm) > 1e-9 ? abs(simd_dot(simd_normalize(nrm), simd_normalize(view))) : 1
        let params = F4(style.rawValue, weight, halo, Float(graze))
        for g in glyphs where g.glyph.uv != .zero {
            let q = g.glyph.quad
            func corner(_ qx: Float, _ qy: Float) -> F3 {
                (base + a * ((ox + Double(g.penX + qx)) * em) + b * (Double(qy) * em)).f
            }
            let uv = g.glyph.uv
            let v = [
                TextVertex(p: corner(q.x, q.y), uv: F2(uv.x, uv.y), color: col, params: params),
                TextVertex(p: corner(q.z, q.y), uv: F2(uv.z, uv.y), color: col, params: params),
                TextVertex(p: corner(q.z, q.w), uv: F2(uv.z, uv.w), color: col, params: params),
                TextVertex(p: corner(q.x, q.w), uv: F2(uv.x, uv.w), color: col, params: params),
            ]
            let tri = [v[0], v[1], v[2], v[0], v[2], v[3]]
            if style == .engraved { inkText += tri } else { lightText += tri }
        }
        return Double(width) * em
    }

    /// Width in world units a string would take (for layout decisions).
    func measure(_ s: String, _ face: CausticGlyphAtlas.Face, size: Double, tracking: Float = 0.02) -> Double {
        Double(CausticGlyphAtlas.shared.layout(s, face, tracking: tracking).1) * size
    }

    /// Text pinned to a world point but sized and oriented in *screen* space on
    /// the plane spanned by `a` (baseline) and `b`: the plane's foreshortening is
    /// cancelled (anamorphic engraving), so steep bevels still read cleanly.
    @discardableResult
    mutating func anamorphic(_ s: String, _ face: CausticGlyphAtlas.Face, at p: V3, a: V3, b: V3, points: Double,
                             color: F3, alpha: Float = 1, anchor: Anchor = .center, style: TextStyle = .light,
                             weight: Float = 0, halo: Float = 1, tracking: Float = 0.02, maxWidth: Double? = nil) -> Double {
        let o = camera.point(p)
        let pa = camera.point(p + a), pb = camera.point(p + b)
        let la = hypot(pa.x - o.x, pa.y - o.y), lb = hypot(pb.x - o.x, pb.y - o.y)
        guard la > 1e-4, lb > 1e-4 else { return 0 }
        // Stretch each axis so one em measures `points` on screen along both.
        let ea = a / Double(la), eb = b / Double(lb)
        var alpha = alpha
        if let margin = edgeFade {
            // A label that would be cut by the glass edge fades out instead of clipping.
            var w = measure(s, face, size: points, tracking: tracking)
            if let maxWidth { w = min(w, maxWidth) }
            let dirX = Double(pa.x - o.x) / Double(la)
            let half = w * abs(dirX)
            let left: Double, right: Double
            switch anchor {
            case .leading: left = Double(o.x); right = Double(o.x) + 2 * half
            case .trailing: left = Double(o.x) - 2 * half; right = Double(o.x)
            case .center: left = Double(o.x) - half; right = Double(o.x) + half
            }
            let room = min(left - margin, camera.size.width - margin - right)
            alpha *= Float(max(0, min(1, 1 + room / 14)))
            if alpha < 0.004 { return w }
        }
        return text(s, face, at: p, a: ea, b: eb, size: points, color: color, alpha: alpha, anchor: anchor, style: style,
                    weight: weight, halo: halo, tracking: tracking, maxWidth: maxWidth)
    }
}

// MARK: Matrices

enum CausticMatrix {
    static func translate(_ t: V3) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = F4(t.f, 1)
        return m
    }
    static func scale(_ s: F3) -> simd_float4x4 { simd_float4x4(diagonal: F4(s, 1)) }
    static func scale(_ s: Float) -> simd_float4x4 { scale(F3(repeating: s)) }
    static func rotate(_ angle: Double, _ axis: F3) -> simd_float4x4 {
        simd_float4x4(simd_quatf(angle: Float(angle), axis: simd_normalize(axis)))
    }
    /// Basis from three axes (columns) at an origin.
    static func frame(_ o: V3, _ x: V3, _ y: V3, _ z: V3) -> simd_float4x4 {
        simd_float4x4(columns: (F4(x.f, 0), F4(y.f, 0), F4(z.f, 0), F4(o.f, 1)))
    }
}
