import SwiftUI
import simd

// Shared helpers for the renderers that emit the chamber into a `CausticDrawList`.

extension CausticLayout {
    /// Unit vector along the drum surface (increasing time) at a floor coordinate.
    func tangent(linear: Double) -> V3 {
        let phi = max(-.pi / 2, min(.pi / 2, linear / CausticScene.drumRadius))
        return V3(0, cos(phi), -sin(phi))
    }

    /// Outward drum normal at a floor coordinate.
    func normal(linear: Double) -> V3 {
        let phi = max(-.pi / 2, min(.pi / 2, linear / CausticScene.drumRadius))
        return V3(0, sin(phi), cos(phi))
    }

    /// Local frame standing on the drum: x → world x, y → along time, z → up out of the stone.
    func floorModel(x: Double, linear: Double, lift: Double = 0) -> simd_float4x4 {
        CausticMatrix.frame(floor(x: x, linear: linear, lift: lift), V3(1, 0, 0), tangent(linear: linear), normal(linear: linear))
    }

    /// Floor arc coordinate (linear) of a world point (inverse of `floor(x:linear:)`).
    func arc(of p: V3) -> Double {
        let R = CausticScene.drumRadius
        return R * atan2(p.y - size.height / 2, p.z - (-depth - R))
    }

    /// The visible extent of the drum (where it meets the top and bottom walls).
    var arcLimit: Double { CausticScene.drumRadius * asin(min(1, (size.height / 2 - CausticChamberGeometry.wallInset) / CausticScene.drumRadius)) }

    /// Height of the drum surface at a world y (z), used to keep bench machinery seated on the stone.
    func drumZ(y: Double) -> Double {
        let R = CausticScene.drumRadius
        let dy = y - size.height / 2
        return -depth - R + (R * R - dy * dy).squareRoot()
    }
}

extension CausticCamera {
    /// Eye ray through a screen point.
    func ray(_ s: CGPoint) -> (origin: V3, dir: V3) {
        let cx = size.width / 2, cy = size.height / 2
        let u = (Double(s.x) - cx) / zoom + cx
        let v = (Double(s.y) - cy) / zoom + cy
        let q = origin + right * u + down * v
        return (eye, simd_normalize(q - eye))
    }

    /// Intersection of the eye ray through `s` with the plane `dot(n, p) = d`.
    func onPlane(_ s: CGPoint, normal n: V3, d: Double) -> V3? {
        let (o, dir) = ray(s)
        let den = simd_dot(n, dir)
        guard abs(den) > 1e-9 else { return nil }
        let t = (d - simd_dot(n, o)) / den
        return t > 0 ? o + dir * t : nil
    }
}

/// The machined chamber shell: glass aperture at z = 0, a 45° chamfered lip,
/// vertical titanium walls dropping to the drum and a cove where they meet it.
enum CausticChamberGeometry {
    /// Inset of the vertical wall face from the glass edge (the chamfer width).
    static let wallInset = 6.0
    /// Depth at which the lip chamfer meets the vertical wall.
    static let lipDepth = 6.0
}

@MainActor
extension CausticDrawList {
    /// A circle of light/ink lines in the plane spanned by `a`, `b` around `c`.
    mutating func ring(_ c: V3, radius: Double, a: V3 = V3(1, 0, 0), b: V3 = V3(0, 1, 0), segments: Int = 64,
                       from: Double = 0, to: Double = 2 * .pi, width: Float, color: F3, alpha: Float = 1, ink: Bool = false, soft: Float = 1) {
        let pts = (0...segments).map { i -> V3 in
            let t = from + (to - from) * Double(i) / Double(segments)
            return c + a * (cos(t) * radius) + b * (sin(t) * radius)
        }
        line(pts, width: width, color: color, alpha: alpha, ink: ink, soft: soft)
    }

    /// Unit-mesh sphere at `c` with radius `r`.
    mutating func sphere(_ c: V3, _ r: Double, _ m: CausticMaterial, alpha: Float = 1) {
        add(.sphere, CausticMatrix.translate(c) * CausticMatrix.scale(Float(r)), m, alpha: alpha)
    }

    /// A small hovering crystalline spark: faceted glass shell around a hot core.
    mutating func spark(_ c: V3, size: Double, fire: F3, intensity: Float, alpha: Float = 1, spin: Double = 0) {
        let model = CausticMatrix.translate(c) * CausticMatrix.rotate(spin, F3(0.3, 0.2, 1)) * CausticMatrix.scale(F3(Float(size), Float(size), Float(size * 1.5)))
        mesh(model, .crystal(fire: fire, glow: 1.6 * intensity, opacity: 0.6), alpha: alpha) { b in
            let pts: [F3] = [F3(1, 0, 0), F3(0, 1, 0), F3(-1, 0, 0), F3(0, -1, 0)]
            for k in 0..<4 {
                b.triOut(pts[k], pts[(k + 1) % 4], F3(0, 0, 1), inside: .zero)
                b.triOut(pts[k], pts[(k + 1) % 4], F3(0, 0, -1), inside: .zero)
            }
        }
        point(c, size: Float(size * 0.9), color: fire * (1.4 * intensity), alpha: alpha)
    }

    /// The chamber shell (titanium bevel walls). Static per screen size.
    mutating func chamberWalls(size: CGSize, layout: CausticLayout, alpha: Float = 1) {
        let W = size.width, H = size.height
        let k = CausticChamberGeometry.wallInset, lip = CausticChamberGeometry.lipDepth
        let n = 28
        let R = CausticScene.drumRadius, depth = layout.depth
        mesh(.identity, .titanium, alpha: alpha, doors: false) { b in
            func floorZ(_ y: Double) -> Double {
                let dy = min(max(y, k), H - k) - H / 2
                return -depth - R + (R * R - dy * dy).squareRoot() - 6
            }
            // Left and right walls (vary with y because the drum curves away).
            for side in [0.0, 1.0] {
                let xGlass = side == 0 ? 0 : W
                let xWall = side == 0 ? k : W - k
                let inside = F3(Float(W / 2), Float(H / 2), -60)
                for j in 0..<n {
                    let y0 = Double(j) / Double(n) * H, y1 = Double(j + 1) / Double(n) * H
                    // Chamfered lip.
                    b.quadOut(V3(xGlass, y0, 0).f, V3(xGlass, y1, 0).f, V3(xWall, y1, -lip).f, V3(xWall, y0, -lip).f, inside: inside)
                    // Vertical face down to (below) the drum.
                    b.quadOut(V3(xWall, y0, -lip).f, V3(xWall, y1, -lip).f, V3(xWall, y1, floorZ(y1)).f, V3(xWall, y0, floorZ(y0)).f, inside: inside)
                }
            }
            // Top and bottom walls.
            for side in [0.0, 1.0] {
                let yGlass = side == 0 ? 0 : H
                let yWall = side == 0 ? k : H - k
                let zb = floorZ(yWall)
                let inside = F3(Float(W / 2), Float(H / 2), -60)
                b.quadOut(V3(0, yGlass, 0).f, V3(W, yGlass, 0).f, V3(W - k, yWall, -lip).f, V3(k, yWall, -lip).f, inside: inside)
                b.quadOut(V3(k, yWall, -lip).f, V3(W - k, yWall, -lip).f, V3(W - k, yWall, zb).f, V3(k, yWall, zb).f, inside: inside)
            }
        }
    }
}

extension simd_float4x4 {
    static let identity = matrix_identity_float4x4
}
