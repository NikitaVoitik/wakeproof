import CoreGraphics
import Foundation
import simd

typealias V3 = SIMD3<Double>

/// Generalised off-axis ("Kooima") perspective projection for a window-shaped
/// display (§7.2). The screen is a fixed rectangle in world space; the eye moves
/// with the hand's tilt; every world point is projected onto the screen rectangle
/// along the ray towards the eye. In the Zenith pose the rectangle *is* the
/// iPhone glass, so the chamber's outer bevel stays locked to the glass while
/// the floor recedes behind it.
///
/// World units are points. x → right, y → down the glass (time), z → out of the
/// glass towards the viewer. The chamber floor sits at `z = -depth`.
struct CausticCamera: Equatable {
    var eye: V3
    /// Screen rectangle: top-left corner, unit right / unit down vectors, size.
    var origin: V3
    var right: V3
    var down: V3
    var size: CGSize
    /// Extra magnification about the screen centre (macro lens).
    var zoom: Double = 1

    var normal: V3 { simd_normalize(simd_cross(right, down)) }

    struct Projected {
        var point: CGPoint
        /// Screen-size scale of an object at this point (1 at the glass).
        var scale: Double
        /// Distance from the eye along the view normal (larger is further).
        var depth: Double
        var visible: Bool
    }

    func project(_ p: V3) -> Projected {
        let n = normal
        let denom = simd_dot(p - eye, n)
        guard denom < -1e-6 else { return Projected(point: .zero, scale: 0, depth: .infinity, visible: false) }
        let t = simd_dot(origin - eye, n) / denom
        let q = eye + (p - eye) * t
        let u = simd_dot(q - origin, right)
        let v = simd_dot(q - origin, down)
        let cx = size.width / 2, cy = size.height / 2
        return Projected(point: CGPoint(x: (u - cx) * zoom + cx, y: (v - cy) * zoom + cy),
                         scale: t * zoom, depth: -denom, visible: true)
    }

    func point(_ p: V3) -> CGPoint { project(p).point }

    /// Inverse: the floor point (plane z = zPlane) under a screen point.
    func unproject(_ s: CGPoint, ontoZ zPlane: Double) -> V3? {
        let cx = size.width / 2, cy = size.height / 2
        let u = (Double(s.x) - cx) / zoom + cx
        let v = (Double(s.y) - cy) / zoom + cy
        let q = origin + right * u + down * v
        let dir = q - eye
        guard abs(dir.z) > 1e-9 else { return nil }
        let t = (zPlane - eye.z) / dir.z
        guard t > 0 else { return nil }
        return eye + dir * t
    }

    /// Local affine map of a small patch on a plane (spanned by `a`, `b` world
    /// axes at `p`) onto the screen: used to lay projected typography onto stone.
    func affine(at p: V3, a: V3 = V3(1, 0, 0), b: V3 = V3(0, 1, 0)) -> CGAffineTransform {
        let o = point(p), pa = point(p + a), pb = point(p + b)
        return CGAffineTransform(a: pa.x - o.x, b: pa.y - o.y, c: pb.x - o.x, d: pb.y - o.y, tx: o.x, ty: o.y)
    }
}

/// A camera pose of the single continuous scene graph (§7.8). Poses are blended
/// parameter-by-parameter with critically damped springs, so every change of
/// view is one continuous physical camera move.
struct CausticPose: Equatable {
    /// 90° = top-down zenith, 28° = low oblique macro bench.
    var pitch: Double
    /// The floor point the camera looks at (world).
    var focus: V3
    /// Eye distance from the screen plane.
    var eyeDistance: Double
    /// Distance from the focus point back to the screen plane along the view.
    var planeDistance: Double
    var zoom: Double

    static func zenith(size: CGSize, depth: Double) -> CausticPose {
        CausticPose(pitch: 90, focus: V3(size.width / 2, size.height / 2, -depth), eyeDistance: 1150, planeDistance: depth, zoom: 1)
    }

    func camera(size: CGSize, tilt: SIMD2<Double>) -> CausticCamera {
        let th = pitch * .pi / 180
        let forward = V3(0, -cos(th), -sin(th))
        let right = V3(1, 0, 0)
        let down = V3(0, sin(th), -cos(th))
        let centre = focus - forward * planeDistance
        let origin = centre - right * (size.width / 2) - down * (size.height / 2)
        // Off-axis: the eye slides parallel to the glass by E·tan(tilt); the glass stays put.
        let eye = centre - forward * eyeDistance + right * (eyeDistance * tan(tilt.x)) + down * (eyeDistance * tan(tilt.y))
        return CausticCamera(eye: eye, origin: origin, right: right, down: down, size: size, zoom: zoom)
    }

    static func mix(_ a: CausticPose, _ b: CausticPose, _ t: Double) -> CausticPose {
        CausticPose(pitch: a.pitch + (b.pitch - a.pitch) * t,
                    focus: a.focus + (b.focus - a.focus) * t,
                    eyeDistance: a.eyeDistance + (b.eyeDistance - a.eyeDistance) * t,
                    planeDistance: a.planeDistance + (b.planeDistance - a.planeDistance) * t,
                    zoom: a.zoom + (b.zoom - a.zoom) * t)
    }
}

/// Critically damped spring on a scalar (no overshoot: optics don't wobble).
struct CausticSpring {
    var value: Double
    var velocity: Double = 0
    var target: Double
    /// Natural frequency; 550 ms swoop ≈ ω 11.
    var omega: Double = 11

    init(_ v: Double, omega: Double = 11) { value = v; target = v; self.omega = omega }

    mutating func step(_ dt: Double) {
        let x = value - target
        // Exact critically damped integration.
        let e = exp(-omega * dt)
        let c = velocity + omega * x
        value = target + (x + c * dt) * e
        velocity = (velocity - omega * c * dt) * e
    }

    var settled: Bool { abs(value - target) < 0.0005 && abs(velocity) < 0.002 }
    mutating func snap() { value = target; velocity = 0 }
}
