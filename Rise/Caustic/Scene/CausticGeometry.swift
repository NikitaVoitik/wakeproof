import SwiftUI
import simd

/// Mesh helpers for the software 3D chamber: every object is real geometry in
/// world space, projected through the off-axis camera and shaded per face
/// against the dawn key light. Drawn back-to-front (painter's algorithm).
struct CausticPainter {
    let camera: CausticCamera
    var ctx: GraphicsContext

    /// Key light: low, from the upper-left "dawn" side of the chamber.
    static let light = simd_normalize(V3(-0.45, -0.55, 0.7))

    func path(_ pts: [V3]) -> Path {
        var p = Path()
        let projected = pts.map { camera.project($0) }
        guard projected.allSatisfy(\.visible), let first = projected.first else { return p }
        p.move(to: first.point)
        for q in projected.dropFirst() { p.addLine(to: q.point) }
        p.closeSubpath()
        return p
    }

    func line(_ a: V3, _ b: V3) -> Path {
        var p = Path()
        let pa = camera.project(a), pb = camera.project(b)
        guard pa.visible, pb.visible else { return p }
        p.move(to: pa.point)
        p.addLine(to: pb.point)
        return p
    }

    func polyline(_ pts: [V3]) -> Path {
        var p = Path()
        var started = false
        for q in pts {
            let pr = camera.project(q)
            guard pr.visible else { started = false; continue }
            if started { p.addLine(to: pr.point) } else { p.move(to: pr.point); started = true }
        }
        return p
    }

    /// A circle lying on a horizontal plane (z = const) — projects as an ellipse.
    func ring(center c: V3, radius r: Double, segments: Int = 48, from a0: Double = 0, to a1: Double = 2 * .pi) -> [V3] {
        (0...segments).map { i in
            let a = a0 + (a1 - a0) * Double(i) / Double(segments)
            return V3(c.x + r * cos(a), c.y + r * sin(a), c.z)
        }
    }

    /// A circle standing in a vertical plane facing ±y (for the iris, lenses).
    func uprightRing(center c: V3, radius r: Double, segments: Int = 48) -> [V3] {
        (0...segments).map { i in
            let a = 2 * .pi * Double(i) / Double(segments)
            return V3(c.x + r * cos(a), c.y, c.z + r * sin(a))
        }
    }

    func lambert(_ normal: V3) -> Double {
        max(0, simd_dot(simd_normalize(normal), Self.light))
    }

    func facesViewer(_ pts: [V3]) -> Bool {
        guard pts.count >= 3 else { return false }
        let n = simd_cross(pts[1] - pts[0], pts[2] - pts[0])
        let centre = pts.reduce(V3.zero, +) / Double(pts.count)
        return simd_dot(n, camera.eye - centre) > 0
    }
}

/// A triangular cut-crystal prism lying along x (the alarm). `tip` 0 = upright
/// (apex up, locked into the stone), 1 = tipped flat on its spine.
struct CausticPrismMesh {
    var x0: Double, x1: Double
    var center: V3        // floor point under the prism's spine
    var height: Double
    var halfBase: Double
    var tip: Double

    /// Cross-section triangle (y, z) rotated about the x axis by tip·90°.
    var section: [(Double, Double)] {
        let a = -tip * .pi / 2 * 0.94
        let raw: [(Double, Double)] = [(-halfBase, 0), (halfBase, 0), (0, height)]
        // Rotate around the front-bottom edge so it falls forward onto its face.
        let pivot = (halfBase, 0.0)
        return raw.map { (y, z) in
            let dy = y - pivot.0, dz = z - pivot.1
            return (pivot.0 + dy * cos(a) - dz * sin(a), pivot.1 + dy * sin(a) + dz * cos(a))
        }
    }

    func vertex(_ i: Int, end: Double) -> V3 {
        let s = section[i]
        return V3(end, center.y + s.0, center.z + max(s.1, 0))
    }

    /// Faces as (points, normal-ish) ready to shade.
    var faces: [[V3]] {
        let a0 = (0..<3).map { vertex($0, end: x0) }
        let a1 = (0..<3).map { vertex($0, end: x1) }
        return [
            [a0[0], a0[1], a1[1], a1[0]], // base
            [a0[1], a0[2], a1[2], a1[1]], // front facet
            [a0[2], a0[0], a1[0], a1[2]], // back facet
            [a0[0], a0[2], a0[1]],        // left end
            [a1[0], a1[1], a1[2]],        // right end
        ]
    }

    var ridge: (V3, V3) { (vertex(2, end: x0), vertex(2, end: x1)) }
}

extension GraphicsContext {
    /// Fill with a soft outer glow (light, never a drop shadow).
    mutating func glow(_ path: Path, _ color: Color, radius: CGFloat, opacity: Double = 1) {
        var c = self
        c.addFilter(.blur(radius: radius))
        c.opacity = opacity
        c.fill(path, with: .color(color))
    }

    mutating func glowStroke(_ path: Path, _ color: Color, width: CGFloat, radius: CGFloat, opacity: Double = 1) {
        var c = self
        c.addFilter(.blur(radius: radius))
        c.opacity = opacity
        c.stroke(path, with: .color(color), lineWidth: width)
    }

    /// Text laid onto a plane with a local affine map (projected onto stone).
    func drawProjected(_ text: Text, at p: V3, camera: CausticCamera, anchor: UnitPoint = .center,
                       a: V3 = V3(1, 0, 0), b: V3 = V3(0, 1, 0)) {
        var c = self
        let t = camera.affine(at: p, a: a, b: b)
        guard t.a.isFinite, t.d.isFinite, abs(t.a * t.d - t.b * t.c) > 0.0001 else { return }
        c.concatenate(t)
        c.draw(text, at: .zero, anchor: anchor)
    }
}
