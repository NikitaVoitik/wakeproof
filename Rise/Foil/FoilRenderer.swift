import CoreText
import MetalKit
import simd
import UIKit

// MARK: GPU structs (layouts match FoilShaders.metal)

struct FoilGPUDent {
    var pos: SIMD2<Float> = .zero
    var skid: SIMD2<Float> = .zero
    var radius: Float = 22
    var depth: Float = 10
    var pull: Float = 1
    var highlight: Float = 0
    var dayMask: UInt32 = 1
    var ident: UInt32 = 0
    var splay: Float = 0
    var shim: Float = 0
    /// The alarm's whole recurrence (bit d: it rings on day pleat d), kept apart from `dayMask`,
    /// which names only the one occurrence this dent draws. 0: not an alarm's occurrence.
    var recurrence: UInt32 = 0
    /// 1 when this occurrence grows from a root it shares with another alarm on its date: its own alarm
    /// does not cross the week alone there, it is part of that root's bundle.
    var sharesRoot: UInt32 = 0
}

struct FoilGPUUniforms {
    var model: simd_float4x4 = matrix_identity_float4x4
    var light: SIMD4<Float> = SIMD4(-0.82, -0.25, 0.52, 0)
    var viewSize: SIMD2<Float> = .zero
    var eye: Float = 1600
    var gap: Float = 64
    var slideY: Float = 0
    var yTop: Float = 0
    var dayHeight: Float = 1000
    var zoom: Float = 1
    var night: Float = 0
    var dentCount: UInt32 = 0
    var idPass: UInt32 = 0
    var underside: Float = 0
    var inkAlpha: Float = 1
    var inkOn: Float = 0
    var fan: Float = 1
    /// An opening in today's face: sheet x, y, radius, how open (0 closed … 1).
    var aperture: SIMD4<Float> = .zero
    /// The week opened around a contact: sheet x, y, local fan 0…1, hinge open 0…1.
    var roll: SIMD4<Float> = .zero
    /// The opening drawn out into a slit: unit direction x, y, and its half-length (0: round).
    var apertureAxis: SIMD4<Float> = .zero
    /// The meeting's waking lip (a touch finish): this morning's slip direction x, y, its contact radius,
    /// and how far its slip draws it out (1: round).
    var waking: SIMD4<Float> = SIMD4(1, 0, 20, 1)
}

struct FoilGlyphInstance: Equatable {
    var rect: SIMD4<Float>
    var uv: SIMD4<Float>
    /// x: the day pleat this stroke is printed on (0 = today's face).
    var style: SIMD4<Float>
}

struct FoilSheetVertex {
    var rest: SIMD4<Float>
    var info: SIMD4<Float>
}

// MARK: Geometry shared by the GPU and the overlays

/// The layout of the folded week for a given screen size.
struct FoilLayout: Equatable {
    var size: CGSize
    static let gap: Double = 64
    static let eye: Double = 1600

    /// 00:00 sits just above the glass, 24:00 just below: the face fills the screen.
    var yTop: Double { -44 }
    var dayHeight: Double { size.height + 88 }
    var pointsPerMinute: Double { dayHeight / 1440 }

    func y(minute: Double) -> Double { yTop + minute / 1440 * dayHeight }
    func minute(y: Double) -> Double { (y - yTop) / dayHeight * 1440 }
}

/// The finger-anchored pose: every pivot and scale happens around `anchor`, a
/// point of the glass, so the contact stays under the same patch of skin.
struct FoilPose: Equatable {
    var anchor: CGPoint = .zero
    /// Turn about the vertical axis through the anchor (0 face-on, ~1.25 edge-on, π the reverse).
    var turn: Double = 0
    /// Small pitch about the horizontal axis through the anchor.
    var pitch: Double = 0
    var scale: Double = 1
    /// The sheet slid under the held point (points, sheet space).
    var slide: Double = 0
    /// Extra translation of the whole sheet (points).
    var pan: CGSize = .zero
    /// Depth of the touched surface point: pivots happen about the actual contact, not the glass.
    var anchorZ: Double = 0
    /// A uniform multiplier on pleat depths (1: the week's own spacing).
    var fan: Double = 1
    /// The week opened around a contact (0 closed … 1): the local fan and the crease of each contact.
    var roll: Double = 0
    /// The hinge through the contact (0 flat … 1 every layer turned through its quarter bend).
    var open: Double = 0
    /// The contact the week opens around (sheet point, unslid).
    var rollCenter: CGPoint = .zero

    var matrix: simd_float4x4 {
        let a = SIMD3<Float>(Float(anchor.x), Float(anchor.y), Float(anchorZ))
        let t1 = simd_float4x4(translation: a + SIMD3(Float(pan.width), Float(pan.height), 0))
        let ry = simd_float4x4(rotationY: Float(turn))
        let rx = simd_float4x4(rotationX: Float(pitch))
        let s = simd_float4x4(scale: Float(scale))
        let t0 = simd_float4x4(translation: -a)
        return t1 * ry * rx * s * t0
    }

    /// Sheet point (after slide) -> screen point, exactly as the vertex shader does.
    func project(_ p: SIMD3<Double>, layout: FoilLayout) -> CGPoint {
        let w = matrix * SIMD4<Float>(Float(p.x), Float(p.y + slide), Float(p.z), 1)
        let dz = max(FoilLayout.eye - Double(w.z), 40)
        let k = FoilLayout.eye / dz
        let half = SIMD2(layout.size.width / 2, layout.size.height / 2)
        return CGPoint(x: half.x + (Double(w.x) - half.x) * k, y: half.y + (Double(w.y) - half.y) * k)
    }

    /// Screen point -> the sheet point (unslid) on the sheet-space plane of depth `z` that projects
    /// there, at any turn, pitch, scale and slide: the eye ray through the pixel meets the plane.
    func unproject(_ s: CGPoint, z: Double, layout: FoilLayout) -> CGPoint? {
        let half = SIMD2(layout.size.width / 2, layout.size.height / 2)
        let eye = FoilLayout.eye
        let inv = matrix.inverse
        // World points on the ray: W(ζ) = (half + (s − half)(eye − ζ)/eye, ζ); sheet points are affine in ζ.
        func sheet(_ zeta: Double) -> SIMD3<Double> {
            let f = (eye - zeta) / eye
            let w = SIMD4<Float>(Float(half.x + (s.x - half.x) * f), Float(half.y + (s.y - half.y) * f), Float(zeta), 1)
            let p = inv * w
            return SIMD3(Double(p.x), Double(p.y), Double(p.z))
        }
        let a = sheet(0), b = sheet(100)
        let dz = (b.z - a.z) / 100
        guard abs(dz) > 1e-9 else { return nil }
        let zeta = (z - a.z) / dz
        guard zeta < eye - 40 else { return nil }
        let p = sheet(zeta)
        return CGPoint(x: p.x, y: p.y - slide)
    }

    /// The pan that lands sheet point `m` (unslid, at depth m.z) exactly on `pixel`, everything else
    /// of the pose unchanged. Pan translates the world before perspective, so this is closed-form.
    func panPinning(_ m: SIMD3<Double>, to pixel: CGPoint, layout: FoilLayout) -> CGSize {
        var p = self
        p.pan = .zero
        let w = p.matrix * SIMD4<Float>(Float(m.x), Float(m.y + slide), Float(m.z), 1)
        let k = FoilLayout.eye / max(FoilLayout.eye - Double(w.z), 40)
        let half = SIMD2(layout.size.width / 2, layout.size.height / 2)
        return CGSize(width: (pixel.x - half.x) / k + half.x - Double(w.x),
                      height: (pixel.y - half.y) / k + half.y - Double(w.y))
    }
}

/// A point of the foil itself: where it lies on the sheet and which layer it belongs to (a day's face,
/// or +½ its night return), with the mesh row's rest depth. Its current position is never cached:
/// `FoilDeform` evaluates it under the current pose and dents every frame.
struct FoilMaterialPoint: Equatable {
    var sheet: CGPoint
    /// Day pleat (0 = today), +0.5 on that day's night return.
    var layer: Double
    /// The mesh row's undeformed depth (−day·gap on a face).
    var restZ: Double

    init(sheet: CGPoint, layer: Double = 0, restZ: Double? = nil) {
        self.sheet = sheet
        self.layer = layer
        self.restZ = restZ ?? -(layer.rounded(.down)) * FoilLayout.gap - (layer.truncatingRemainder(dividingBy: 1) > 0.25 ? FoilLayout.gap / 2 : 0)
    }

    var day: Int { Int(layer.rounded(.down)) }
    var isFace: Bool { layer.truncatingRemainder(dividingBy: 1) < 0.25 }
}

/// What a pick found under a pixel: the object, and the material point on the visible triangle.
struct FoilPick: Equatable {
    var ident: UInt32
    var material: FoilMaterialPoint?
    /// False when nothing could be asked (no renderer or view yet): not a miss, just no answer.
    var answered = true

    init(ident: UInt32, material: FoilMaterialPoint?, answered: Bool = true) {
        self.ident = ident
        self.material = material
        self.answered = answered
    }

    /// Decodes the ID pass's material texel: sheet x, y, rest depth, layer (layer 1e30: nothing drawn).
    init(ident: UInt32, texel m: SIMD4<Float>) {
        self.ident = ident
        material = m.w > 1e29 || ident == 0 ? nil
            : FoilMaterialPoint(sheet: CGPoint(x: Double(m.x), y: Double(m.y)), layer: Double(m.w), restZ: Double(m.z))
    }
}

/// A material point held under a pixel: every frame its current deformation is evaluated and the
/// pose's pan solved so it lands there.
struct FoilPin: Equatable {
    var material: FoilMaterialPoint
    var pixel: CGPoint
}

/// CPU mirror of the vertex shader's `deformSheet` (FoilShaders.metal): the same local fan, crease,
/// gathering and hinge, so pins and inscriptions sit on the material the GPU draws.
enum FoilDeform {
    static let hingeRadius = 12.0

    static func squash(_ pose: FoilPose) -> Double { 1 - 0.75 * pose.roll }

    static func dentR2(_ p: SIMD2<Double>, _ d: FoilGPUDent, xs: Double, ys: Double = 1) -> Double {
        var v = p - SIMD2(Double(d.pos.x + d.splay), Double(d.pos.y))
        v.x *= xs
        v.y *= ys
        let skid = SIMD2(Double(d.skid.x), Double(d.skid.y))
        let sk = simd_length(skid)
        let dir = sk > 0.5 ? skid / sk : SIMD2(1, 0)
        let along = simd_dot(v, dir) - sk * 0.35
        let perp = simd_dot(v, SIMD2(-dir.y, dir.x))
        let sa = Double(d.radius) + sk * 0.6, sp = Double(d.radius)
        return along * along / (sa * sa) + perp * perp / (sp * sp)
    }

    /// The pick pass's choice of dent at a face's material point (`foilSheetID`): the dent whose
    /// weight exp(−r²/3.2) is strongest above 0.22, among those pressed into that date (today: all).
    /// nil: bare foil (the panel). The touch path asks the GPU; this mirrors it for checking.
    static func pickIdent(_ m: FoilMaterialPoint, pose: FoilPose, dents: [FoilGPUDent]) -> UInt32? {
        let di = Int(Double(m.day) + 0.5)
        let p = SIMD2(Double(m.sheet.x), Double(m.sheet.y))
        var bestW = 0.22
        var best: UInt32?
        for d in dents.prefix(FoilRenderer.maxDents) {
            let applies = (di < 32 && (d.dayMask >> UInt32(di)) & 1 != 0) || di == 0
            guard applies, d.ident != 0 else { continue }
            let w = exp(-dentR2(p, d, xs: di == 0 ? 1 : squash(pose), ys: di == 0 ? 1 + 2.6 * pose.roll : 1) / 3.2)
            if w > bestW { bestW = w; best = d.ident }
        }
        return best
    }

    static func faceDepth(_ p: SIMD2<Double>, day: Double, z: Double, xs: Double, dents: [FoilGPUDent]) -> Double {
        let di = Int(day + 0.5)
        var out = z
        for d in dents.prefix(FoilRenderer.maxDents) {
            let applies = di < 32 && (d.dayMask >> UInt32(di)) & 1 != 0
            let e = (1 - xs) / 0.75
            let r2 = dentR2(p, d, xs: di == 0 ? 1 : xs, ys: di == 0 ? 1 + 2.6 * e : 1)
            let shim = Double(d.shim)
            if applies {
                let spread = 1 + day / 1.6
                let w = exp(-r2 / (2 * spread * spread)) * Double(d.pull)
                let tip = -Double(d.depth) * (1 - 0.55 * shim) * (di == 0 ? 1 - 0.35 * e : 1) - Double(di) * 0.6
                out += (tip - out) * w
            } else if di == 0 {
                out += -Double(d.depth) * 0.45 * exp(-r2 * 0.5) * (1 - 0.55 * shim) * (1 - e)
            }
        }
        return out
    }

    static func localFan(_ p: SIMD2<Double>, pose: FoilPose) -> Double {
        let e = pose.roll
        guard e > 0 else { return 1 }
        let v = p - SIMD2(pose.rollCenter.x, pose.rollCenter.y)
        let k = exp(-simd_dot(v, v) / (2 * 170 * 170))
        return 1 + (0.2 + 0.36 * k - 1) * e
    }

    /// The shader's weekRank: 1 near a day's own (unshared) alarm where no shared alarm gathers it, 0 for
    /// gathered days, -3 for a day with no alarm at all.
    static func weekRank(_ xy: SIMD2<Double>, day k: Int, pose: FoilPose, dents: [FoilGPUDent]) -> Double {
        guard k > 0 else { return 0 }
        let bit = UInt32(1) << UInt32(k)
        var any = false, own = 0.0, shared = 0.0
        let xs = squash(pose)
        for d in dents where d.dayMask & bit != 0 && d.pull >= 0.01 {
            any = true
            let r2 = dentR2(xy, d, xs: xs)
            if d.recurrence == bit && d.sharesRoot == 0 {
                own = max(own, exp(-r2 / 72) * Double(d.pull))
            } else {
                let spread = 1 + Double(k) / 1.6
                shared = max(shared, exp(-r2 / (2 * spread * spread)) * Double(d.pull))
            }
        }
        guard any else { return -3 }
        let t = min(max((shared - 0.05) / 0.45, 0), 1)
        return own * (1 - t * t * (3 - 2 * t))
    }

    /// A day's face depth as drawn: its dents, and, opened, kept behind the day in front of it (the
    /// shader's deformSheet).
    static func orderedFaceDepth(_ xy: SIMD2<Double>, day: Double, pose: FoilPose, dents: [FoilGPUDent]) -> Double {
        let gap = FoilLayout.gap
        let F = localFan(xy, pose: pose) * pose.fan
        let zFace = faceDepth(xy, day: day, z: -day * gap * F, xs: squash(pose), dents: dents)
        guard pose.roll > 0 else { return zFace }
        let di = min(Int(day + 0.5), 6)
        let sep = 0.3 + 0.02 * gap * F
        var zs = (0..<7).map { k in k == di ? zFace : faceDepth(xy, day: Double(k), z: -Double(k) * gap * F, xs: squash(pose), dents: dents) }
        // Only days an impression gathers here are kept in order (smoothly); the rest keep their depth.
        func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
        var g = (0..<7).map { k in k > 0 ? smooth(8, 24, zs[k] + Double(k) * gap * F) : 1 }
        // A day with an alarm of its own is carried forward by the deeper days a shared alarm gathers.
        let lone = dents.reduce(UInt32(0)) { $1.recurrence.nonzeroBitCount == 1 ? $0 | $1.recurrence : $0 }
        let crossing = dents.reduce(UInt32(0)) { $1.recurrence.nonzeroBitCount == 1 && $1.sharesRoot == 0 ? $0 | $1.recurrence : $0 }
        for k in stride(from: 5, through: 1, by: -1) where lone & (1 << UInt32(k)) != 0 {
            let carried = ((k + 1)..<7).map { smooth(2, 40, zs[$0] + Double($0) * gap * F) }.max() ?? 0
            let deepZ = ((k + 1)..<7).map { zs[$0] }.max() ?? -1e9
            // The shader's smaxAhead (rounded over 24 pt).
            let a = zs[k], b = deepZ + sep, h = max(24 - abs(a - b), 0) / 24
            zs[k] = zs[k] + (max(a, b) + h * h * 24 * 0.25 - zs[k]) * carried
            g[k] = max(g[k], carried)
        }
        var nearZ = zs[0]
        for k in 1..<7 {
            // The shader's rounded keep-behind (sminBehind, kKeepRound 16 pt).
            func sminBehind(_ a: Double, _ b: Double) -> Double { let h = max(16 - abs(a - b), 0) / 16; return min(a, b) - h * h * 16 * 0.25 }
            let alone = sminBehind(zs[k], zs[0] - sep * Double(k))
            let passes = crossing & (1 << UInt32(k)) != 0 && g[k] > 0.001 ? min(max(weekRank(xy, day: k, pose: pose, dents: dents), 0), 1) : 0
            zs[k] = alone + (min(zs[k], nearZ - sep) - alone) * g[k] * (1 - passes)
            nearZ = min(nearZ, zs[k] + (1 - g[k]) * 200)
        }
        return zFace + (zs[di] - zFace) * min(pose.roll * 4, 1)
    }

    /// The material point's current position (sheet space, before the slide), and how far past the
    /// hinge's bend it has been rolled away (> 0: out of sight).
    static func position(_ m: FoilMaterialPoint, pose: FoilPose, dents: [FoilGPUDent]) -> (p: SIMD3<Double>, cut: Double) {
        let xy = SIMD2(Double(m.sheet.x), Double(m.sheet.y))
        let day = Double(m.day)
        let gap = FoilLayout.gap
        let faceZ = -day * gap
        let off = m.restZ - faceZ
        let F = localFan(xy, pose: pose) * pose.fan
        let zFace = orderedFaceDepth(xy, day: day, pose: pose, dents: dents)
        let z = m.isFace ? zFace : zFace + off * F * (1 + (0.12 - 1) * pose.roll)
        var p = SIMD3(xy.x, xy.y, z)
        var cut = -1.0
        if pose.open > 0.001 {
            let hu = pose.rollCenter.x - xy.x
            if hu > 0 {
                let rb = hingeRadius
                let tm = pose.open * Double.pi / 2
                let th = min(hu / rb, tm)
                let beyond = max(hu - rb * th, 0)
                p.x = pose.rollCenter.x - rb * sin(th) - beyond * cos(tm)
                p.z = z - rb * (1 - cos(th)) - beyond * sin(tm)
                cut = beyond - (1 - pose.open) * 900
            }
        }
        return (p, cut)
    }

    /// Where the material point is on the glass now.
    static func screen(_ m: FoilMaterialPoint, pose: FoilPose, dents: [FoilGPUDent], layout: FoilLayout) -> CGPoint {
        pose.project(position(m, pose: pose, dents: dents).p, layout: layout)
    }
}

extension simd_float4x4 {
    init(translation t: SIMD3<Float>) {
        self = matrix_identity_float4x4
        columns.3 = SIMD4(t.x, t.y, t.z, 1)
    }
    init(scale s: Float) {
        self = simd_float4x4(diagonal: SIMD4(s, s, s, 1))
    }
    init(rotationY a: Float) {
        let c = cos(a), s = sin(a)
        self = simd_float4x4(columns: (SIMD4(c, 0, -s, 0), SIMD4(0, 1, 0, 0), SIMD4(s, 0, c, 0), SIMD4(0, 0, 0, 1)))
    }
    init(rotationX a: Float) {
        let c = cos(a), s = sin(a)
        self = simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, c, s, 0), SIMD4(0, -s, c, 0), SIMD4(0, 0, 0, 1)))
    }
}

// MARK: What one frame shows

struct FoilFrame {
    var pose = FoilPose()
    var dents: [FoilGPUDent] = []
    /// The registered time: strokes, each owned by a day pleat (rendered into the ink texture).
    var glyphs: [FoilGlyphInstance] = []
    var inkAlpha: Double = 1
    var night: Double = 0
    var underside: Double = 0
    /// An opening in today's face over the evening print (the morning's meeting).
    var aperture: SIMD4<Float> = .zero
    /// The opening drawn out along the meeting lips: unit direction and half-length (0: round).
    var apertureAxis: SIMD4<Float> = .zero
    var waking: SIMD4<Float> = SIMD4(1, 0, 20, 1)
}

// MARK: Renderer

/// Renders the folded week on demand: nothing is drawn unless input, a state
/// change or a settling spring asks for a frame.
@MainActor
final class FoilRenderer: NSObject, MTKViewDelegate {
    /// Every alarm gets its dent (plus drafts, roots and morning contacts); no render cap below this.
    nonisolated static let maxDents = 256
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private var sheetPipeline: MTLRenderPipelineState!
    private var inkPipeline: MTLRenderPipelineState!
    private var inkTexture: MTLTexture?
    private var inkDepth: MTLTexture?
    private var inkGlyphs: [FoilGlyphInstance] = []
    private var inkSize: CGSize = .zero
    private var emptyInk: MTLTexture?
    private var idPipeline: MTLRenderPipelineState!
    private var depthOn: MTLDepthStencilState!
    private var depthOff: MTLDepthStencilState!
    private var vertexBuffer: MTLBuffer?
    private var indexBuffer: MTLBuffer?
    private var indexCount = 0
    private(set) var layout = FoilLayout(size: .zero)
    let atlas: FoilGlyphAtlas

    var frame = FoilFrame()
    /// Called before each draw so the stage can supply the current frame.
    var provideFrame: (() -> FoilFrame)?

    private var pendingPicks: [(CGPoint, (FoilPick) -> Void)] = []
    private var idTexture: MTLTexture?
    private var materialTexture: MTLTexture?
    private var idDepth: MTLTexture?

    init?(device: MTLDevice) {
        self.device = device
        guard let queue = device.makeCommandQueue(), let atlas = FoilGlyphAtlas(device: device) else { return nil }
        self.queue = queue
        self.atlas = atlas
        super.init()
        guard buildPipelines() else { return nil }
    }

    private func buildPipelines() -> Bool {
        guard let library = device.makeDefaultLibrary() else { return false }
        let sheet = MTLRenderPipelineDescriptor()
        sheet.vertexFunction = library.makeFunction(name: "foilSheetVertex")
        sheet.fragmentFunction = library.makeFunction(name: "foilSheetFragment")
        sheet.colorAttachments[0].pixelFormat = .bgra8Unorm
        sheet.depthAttachmentPixelFormat = .depth32Float
        sheet.rasterSampleCount = 4
        // Slits cut along the time's strokes are antialiased through MSAA coverage.
        sheet.isAlphaToCoverageEnabled = true

        let ink = MTLRenderPipelineDescriptor()
        ink.vertexFunction = library.makeFunction(name: "foilInkVertex")
        ink.fragmentFunction = library.makeFunction(name: "foilInkFragment")
        ink.colorAttachments[0].pixelFormat = .rgba8Unorm
        ink.depthAttachmentPixelFormat = .depth32Float

        let id = MTLRenderPipelineDescriptor()
        id.vertexFunction = library.makeFunction(name: "foilSheetVertex")
        id.fragmentFunction = library.makeFunction(name: "foilSheetID")
        id.colorAttachments[0].pixelFormat = .r32Uint
        id.colorAttachments[1].pixelFormat = .rgba32Float
        id.depthAttachmentPixelFormat = .depth32Float

        let on = MTLDepthStencilDescriptor()
        on.depthCompareFunction = .less
        on.isDepthWriteEnabled = true
        let off = MTLDepthStencilDescriptor()
        off.depthCompareFunction = .always
        off.isDepthWriteEnabled = false
        do {
            sheetPipeline = try device.makeRenderPipelineState(descriptor: sheet)
            inkPipeline = try device.makeRenderPipelineState(descriptor: ink)
            idPipeline = try device.makeRenderPipelineState(descriptor: id)
        } catch {
            return false
        }
        depthOn = device.makeDepthStencilState(descriptor: on)
        depthOff = device.makeDepthStencilState(descriptor: off)
        let e = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        e.usage = .shaderRead
        emptyInk = device.makeTexture(descriptor: e)
        emptyInk?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8](repeating: 0, count: 4), bytesPerRow: 4)
        return true
    }

    func configure(_ view: MTKView) {
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.sampleCount = 4
        view.clearColor = MTLClearColor(red: 0.012, green: 0.010, blue: 0.018, alpha: 1)
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.delegate = self
    }

    /// Reads the object under `point` (screen points) from the ID buffer, with the visible
    /// surface's material point there.
    func pick(_ point: CGPoint, in view: MTKView, completion: @escaping (FoilPick) -> Void) {
        // The frame on the glass when the finger landed, not the next one: by the next draw a second
        // finger may already have moved the sheet, and the pick would name a different triangle.
        if let shown = onGlass, let vertexBuffer, let indexBuffer, let command = queue.makeCommandBuffer() {
            encodePicks([(point, completion)], command: command, view: view, vertexBuffer: vertexBuffer,
                        indexBuffer: indexBuffer, dents: shown.dents, u: shown.u, ink: shown.ink)
            command.commit()
            return
        }
        pendingPicks.append((point, completion))
        view.setNeedsDisplay()
    }

    /// What the last frame the display actually presented drew (the state a pick reads).
    struct Shown { var u: FoilGPUUniforms; var dents: [FoilGPUDent]; var ink: MTLTexture? }
    private(set) var onGlass: Shown?

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        MainActor.assumeIsolated { view.setNeedsDisplay() }
    }

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { render(view) }
    }

    private func ensureMesh(for size: CGSize) {
        guard size != layout.size || vertexBuffer == nil, size.width > 0 else { return }
        layout = FoilLayout(size: size)
        let (verts, indices) = Self.buildMesh(layout)
        vertexBuffer = device.makeBuffer(bytes: verts, length: MemoryLayout<FoilSheetVertex>.stride * verts.count)
        indexBuffer = device.makeBuffer(bytes: indices, length: MemoryLayout<UInt32>.stride * indices.count)
        indexCount = indices.count
    }

    private func uniforms(_ f: FoilFrame, idPass: Bool) -> FoilGPUUniforms {
        var u = FoilGPUUniforms()
        u.model = f.pose.matrix
        // The low sideways light follows most of the roll, so turned faces stay grazed rather
        // than falling into shadow; the lit lips and dark gaps between them carry the shape.
        let base = SIMD3<Float>(-0.82, -0.25, 0.52)
        let a = Float(f.pose.turn) * 0.8
        let rotated = SIMD3<Float>(base.x * cos(a) + base.z * sin(a), base.y, -base.x * sin(a) + base.z * cos(a))
        u.light = SIMD4(rotated, 0)
        u.viewSize = SIMD2(Float(layout.size.width), Float(layout.size.height))
        u.eye = Float(FoilLayout.eye)
        u.gap = Float(FoilLayout.gap)
        u.slideY = Float(f.pose.slide)
        u.yTop = Float(layout.yTop)
        u.dayHeight = Float(layout.dayHeight)
        u.zoom = Float(f.pose.scale)
        u.night = Float(f.night)
        u.dentCount = UInt32(min(f.dents.count, FoilRenderer.maxDents))
        u.idPass = idPass ? 1 : 0
        u.underside = Float(f.underside)
        u.inkAlpha = Float(f.inkAlpha)
        u.fan = Float(f.pose.fan)
        u.aperture = f.aperture
        u.apertureAxis = f.apertureAxis
        u.waking = f.waking
        u.roll = SIMD4(Float(f.pose.rollCenter.x), Float(f.pose.rollCenter.y), Float(f.pose.roll), Float(f.pose.open))
        u.inkOn = f.glyphs.isEmpty || inkTexture == nil ? 0 : 1
        return u
    }

    private func render(_ view: MTKView) {
        ensureMesh(for: view.bounds.size)
        if let provideFrame { frame = provideFrame() }
        guard let vertexBuffer, let indexBuffer,
              let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let command = queue.makeCommandBuffer() else { return }

        updateInk(frame.glyphs, view: view, command: command)
        var u = uniforms(frame, idPass: false)
        let inkTex = u.inkOn > 0.5 ? inkTexture : emptyInk
        var dents = frame.dents.isEmpty ? [FoilGPUDent(dayMask: 0)] : Array(frame.dents.prefix(FoilRenderer.maxDents))
        if frame.dents.isEmpty { u.dentCount = 0 }

        pass.colorAttachments[0].loadAction = .clear
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        if let enc = command.makeRenderCommandEncoder(descriptor: pass) {
            enc.setRenderPipelineState(sheetPipeline)
            enc.setDepthStencilState(depthOn)
            enc.setCullMode(.none)
            enc.setFrontFacing(.counterClockwise)
            enc.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
            enc.setVertexBytes(&u, length: MemoryLayout<FoilGPUUniforms>.stride, index: 1)
            enc.setFragmentBytes(&u, length: MemoryLayout<FoilGPUUniforms>.stride, index: 1)
            let dentBuffer = device.makeBuffer(bytes: &dents, length: MemoryLayout<FoilGPUDent>.stride * dents.count)
            enc.setVertexBuffer(dentBuffer, offset: 0, index: 2)
            enc.setFragmentBuffer(dentBuffer, offset: 0, index: 2)
            enc.setFragmentTexture(inkTex, index: 0)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: indexCount, indexType: .uint32, indexBuffer: indexBuffer, indexBufferOffset: 0)
            enc.endEncoding()
        }

        // Depth and object-ID picking, only when a touch asked for it.
        if !pendingPicks.isEmpty {
            let picks = pendingPicks
            pendingPicks = []
            encodePicks(picks, command: command, view: view, vertexBuffer: vertexBuffer, indexBuffer: indexBuffer, dents: dents, u: u, ink: inkTex)
        }
        // What a pick reads is the frame the eye has: it becomes `onGlass` when the display presents it,
        // not when it is submitted (a submitted frame can still be a refresh away from the glass).
        frameSerial &+= 1
        let presented = Presented(shown: Shown(u: u, dents: dents, ink: inkTex), serial: frameSerial)
        let onPresent: @Sendable () -> Void = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.didPresent(presented) } }
        }
        #if targetEnvironment(simulator)
        // The simulator's drawables report no presentation: its frame is on the glass once complete.
        command.addCompletedHandler { _ in onPresent() }
        #else
        drawable.addPresentedHandler { _ in onPresent() }
        #endif
        command.present(drawable)
        command.commit()
    }

    /// A frame and its submission order, carried to the presented handler.
    struct Presented: @unchecked Sendable { var shown: Shown; var serial: UInt64 }
    private var frameSerial: UInt64 = 0
    private var presentedSerial: UInt64 = 0

    /// The display presented a frame: it is now what the glass shows (a late handler for an older frame
    /// never replaces a newer one).
    func didPresent(_ p: Presented) {
        guard p.serial > presentedSerial else { return }
        presentedSerial = p.serial
        onGlass = p.shown
    }

    private func encodePicks(_ picks: [(CGPoint, (FoilPick) -> Void)], command: MTLCommandBuffer, view: MTKView,
                             vertexBuffer: MTLBuffer, indexBuffer: MTLBuffer, dents: [FoilGPUDent], u: FoilGPUUniforms, ink: MTLTexture?) {
        // Quarter resolution is plenty for a fingertip.
        let scale = 0.5 * view.contentScaleFactor
        let w = max(Int(layout.size.width * scale), 1), h = max(Int(layout.size.height * scale), 1)
        if idTexture?.width != w || idTexture?.height != h {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Uint, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            idTexture = device.makeTexture(descriptor: d)
            let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
            dd.usage = .renderTarget
            dd.storageMode = .private
            idDepth = device.makeTexture(descriptor: dd)
            let md = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: w, height: h, mipmapped: false)
            md.usage = .renderTarget
            md.storageMode = .private
            materialTexture = device.makeTexture(descriptor: md)
        }
        guard let idTexture, let idDepth, let materialTexture else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = idTexture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[1].texture = materialTexture
        pass.colorAttachments[1].loadAction = .clear
        pass.colorAttachments[1].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1e30)
        pass.colorAttachments[1].storeAction = .store
        pass.depthAttachment.texture = idDepth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        var uu = u
        uu.idPass = 1
        var dd = dents
        guard let enc = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.setRenderPipelineState(idPipeline)
        enc.setDepthStencilState(depthOn)
        enc.setCullMode(.none)
        enc.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        enc.setVertexBytes(&uu, length: MemoryLayout<FoilGPUUniforms>.stride, index: 1)
        enc.setFragmentBytes(&uu, length: MemoryLayout<FoilGPUUniforms>.stride, index: 1)
        let dentBuffer = device.makeBuffer(bytes: &dd, length: MemoryLayout<FoilGPUDent>.stride * dd.count)
        enc.setVertexBuffer(dentBuffer, offset: 0, index: 2)
        enc.setFragmentBuffer(dentBuffer, offset: 0, index: 2)
        enc.setFragmentTexture(ink, index: 0)
        enc.drawIndexedPrimitives(type: .triangle, indexCount: indexCount, indexType: .uint32, indexBuffer: indexBuffer, indexBufferOffset: 0)
        enc.endEncoding()

        guard let readback = device.makeBuffer(length: 4 * picks.count, options: .storageModeShared),
              let matback = device.makeBuffer(length: 16 * picks.count, options: .storageModeShared),
              let blit = command.makeBlitCommandEncoder() else { return }
        for (i, (point, _)) in picks.enumerated() {
            let x = min(max(Int(point.x * scale), 0), w - 1), y = min(max(Int(point.y * scale), 0), h - 1)
            blit.copy(from: idTexture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: x, y: y, z: 0),
                      sourceSize: MTLSize(width: 1, height: 1, depth: 1), to: readback, destinationOffset: 4 * i,
                      destinationBytesPerRow: 4, destinationBytesPerImage: 4)
            blit.copy(from: materialTexture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: x, y: y, z: 0),
                      sourceSize: MTLSize(width: 1, height: 1, depth: 1), to: matback, destinationOffset: 16 * i,
                      destinationBytesPerRow: 16, destinationBytesPerImage: 16)
        }
        blit.endEncoding()
        let completions = picks.map(\.1)
        command.addCompletedHandler { _ in
            let results = (0..<completions.count).map { i -> FoilPick in
                let id = readback.contents().load(fromByteOffset: 4 * i, as: UInt32.self)
                let m = matback.contents().load(fromByteOffset: 16 * i, as: SIMD4<Float>.self)
                return FoilPick(ident: id, texel: m)
            }
            DispatchQueue.main.async {
                for (done, r) in zip(completions, results) { done(r) }
            }
        }
    }

    // MARK: The registered ink

    /// Renders the time's strokes into resting screen space once per change: distance in R,
    /// the owning pleat in G. The sheet shader then prints or cuts every layer from it.
    private func updateInk(_ glyphs: [FoilGlyphInstance], view: MTKView, command: MTLCommandBuffer) {
        guard !glyphs.isEmpty else { return }
        let size = view.bounds.size
        guard glyphs != inkGlyphs || size != inkSize || inkTexture == nil, size.width > 0 else { return }
        let scale = view.contentScaleFactor
        let w = Int(size.width * scale), h = Int(size.height * scale)
        if inkTexture?.width != w || inkTexture?.height != h {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            inkTexture = device.makeTexture(descriptor: d)
            let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
            dd.usage = .renderTarget
            dd.storageMode = .private
            inkDepth = device.makeTexture(descriptor: dd)
        }
        guard let inkTexture, let inkDepth else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = inkTexture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = inkDepth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let enc = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.setRenderPipelineState(inkPipeline)
        enc.setDepthStencilState(depthOn)
        glyphs.withUnsafeBytes { raw in enc.setVertexBytes(raw.baseAddress!, length: raw.count, index: 0) }
        var vs = SIMD2<Float>(Float(size.width), Float(size.height))
        enc.setVertexBytes(&vs, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
        enc.setFragmentTexture(atlas.texture, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: glyphs.count)
        enc.endEncoding()
        inkGlyphs = glyphs
        inkSize = size
    }

    // MARK: The folded week as one continuous strip

    /// Face of day d at z = -d·gap running down from 00:00 to 24:00, folded back at
    /// midnight into its return at z = -(d + ½)·gap, folded again into day d + 1.
    static func buildMesh(_ layout: FoilLayout) -> ([FoilSheetVertex], [UInt32]) {
        struct Row { var y: Double; var z: Double; var face: Bool; var day: Int; var minute: Double; var panel: Int }
        let gap = FoilLayout.gap
        let r = gap / 4
        let top = layout.yTop, bottom = layout.yTop + layout.dayHeight
        var rows: [Row] = []
        let faceRows = 200, returnRows = 100, foldRows = 10
        for d in 0..<7 {
            let zf = -Double(d) * gap
            for i in 0...faceRows {
                let p = Double(i) / Double(faceRows)
                rows.append(Row(y: top + p * layout.dayHeight, z: zf, face: true, day: d, minute: p * 1440, panel: d * 2))
            }
            // Midnight fold at the bottom: a half turn bulging past 24:00.
            for i in 1..<foldRows {
                let a = Double.pi * Double(i) / Double(foldRows)
                rows.append(Row(y: bottom + sin(a) * r, z: zf - r + cos(a) * r, face: false, day: d, minute: -1, panel: d * 2 + 1))
            }
            let zr = zf - gap / 2
            for i in 0...returnRows {
                let p = Double(i) / Double(returnRows)
                rows.append(Row(y: bottom - p * layout.dayHeight, z: zr, face: false, day: d, minute: -1, panel: d * 2 + 1))
            }
            if d < 6 {
                for i in 1..<foldRows {
                    let a = Double.pi * Double(i) / Double(foldRows)
                    rows.append(Row(y: top - sin(a) * r, z: zr - r + cos(a) * r, face: false, day: d, minute: -1, panel: d * 2 + 1))
                }
            }
        }
        let cols = 192
        let x0 = -0.35 * layout.size.width, x1 = 1.35 * layout.size.width
        var verts: [FoilSheetVertex] = []
        verts.reserveCapacity(rows.count * (cols + 1))
        for row in rows {
            for c in 0...cols {
                let u = Double(c) / Double(cols)
                let x = x0 + (x1 - x0) * u
                verts.append(FoilSheetVertex(
                    rest: SIMD4(Float(x), Float(row.y), Float(row.z), row.face ? 1 : 0),
                    info: SIMD4(Float(row.day), Float(row.minute), Float(u), Float(row.panel))))
            }
        }
        var indices: [UInt32] = []
        indices.reserveCapacity((rows.count - 1) * cols * 6)
        let stride = UInt32(cols + 1)
        for r in 0..<(rows.count - 1) {
            for c in 0..<cols {
                let a = UInt32(r) * stride + UInt32(c)
                let b = a + 1, d = a + stride, e = d + 1
                indices += [a, d, b, b, d, e]
            }
        }
        return (verts, indices)
    }
}

// MARK: Signed-distance glyph atlas

/// Digits and the colon, rendered once with Core Text and turned into a signed
/// distance field, so the big time stays crisp at any depth and magnification.
@MainActor
final class FoilGlyphAtlas {
    static let characters: [Character] = Array("0123456789:")
    static let cell = CGSize(width: 160, height: 212)
    static let spread: Double = 14
    /// Baseline from the cell's bottom, and the font size used.
    static let baseline: CGFloat = 44
    static let fontSize: CGFloat = 186

    let texture: MTLTexture
    /// Advance of each character, in cell pixels.
    private(set) var advances: [Character: CGFloat] = [:]

    init?(device: MTLDevice) {
        let cw = Int(Self.cell.width), ch = Int(Self.cell.height)
        let width = cw * Self.characters.count
        let font = UIFont.monospacedDigitSystemFont(ofSize: Self.fontSize, weight: .light)
        var pixels = [UInt8](repeating: 0, count: width * ch)
        for (i, c) in Self.characters.enumerated() {
            let s = String(c) as NSString
            let adv = s.size(withAttributes: [.font: font]).width
            advances[c] = adv
            let space = CGColorSpaceCreateDeviceGray()
            guard let ctx = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw,
                                      space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(c), attributes: [
                .font: font, .foregroundColor: UIColor.white,
            ]))
            ctx.textPosition = CGPoint(x: (CGFloat(cw) - adv) / 2, y: Self.baseline)
            CTLineDraw(line, ctx)
            guard let data = ctx.data else { return nil }
            let cellPixels = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: cw * ch))
            let sdf = Self.distanceField(cellPixels, width: cw, height: ch, spread: Self.spread)
            for y in 0..<ch {
                for x in 0..<cw { pixels[y * width + i * cw + x] = sdf[y * cw + x] }
            }
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: ch, mipmapped: false)
        d.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, width, ch), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width)
        texture = tex
    }

    /// Two-pass Euclidean distance transform (8SSEDT) inside and outside.
    static func distanceField(_ img: [UInt8], width w: Int, height h: Int, spread: Double) -> [UInt8] {
        func transform(_ inside: Bool) -> [Double] {
            let big = 1e6
            var dx = [Double](repeating: big, count: w * h), dy = [Double](repeating: big, count: w * h)
            for i in 0..<(w * h) where (img[i] > 127) != inside { dx[i] = 0; dy[i] = 0 }
            func check(_ x: Int, _ y: Int, _ ox: Int, _ oy: Int) {
                let nx = x + ox, ny = y + oy
                guard nx >= 0, ny >= 0, nx < w, ny < h else { return }
                let j = ny * w + nx, i = y * w + x
                let cx = dx[j] + Double(abs(ox)), cy = dy[j] + Double(abs(oy))
                if cx * cx + cy * cy < dx[i] * dx[i] + dy[i] * dy[i] { dx[i] = cx; dy[i] = cy }
            }
            for y in 0..<h {
                for x in 0..<w { check(x, y, -1, 0); check(x, y, 0, -1); check(x, y, -1, -1); check(x, y, 1, -1) }
                for x in stride(from: w - 1, through: 0, by: -1) { check(x, y, 1, 0) }
            }
            for y in stride(from: h - 1, through: 0, by: -1) {
                for x in stride(from: w - 1, through: 0, by: -1) { check(x, y, 1, 0); check(x, y, 0, 1); check(x, y, 1, 1); check(x, y, -1, 1) }
                for x in 0..<w { check(x, y, -1, 0) }
            }
            return zip(dx, dy).map { ($0 * $0 + $1 * $1).squareRoot() }
        }
        let outside = transform(false) // distance to nearest ink, for blank pixels
        let inside = transform(true)   // distance to nearest blank, for ink pixels
        var out = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            // Sub-pixel edge from the antialiased coverage.
            let v = Double(img[i]) / 255
            let d = (img[i] > 127 ? inside[i] - 0.5 : -(outside[i] - 0.5)) + (v > 0.02 && v < 0.98 ? (v - 0.5) : 0)
            out[i] = UInt8(max(0, min(255, (0.5 + d / (2 * spread)) * 255)))
        }
        return out
    }

    /// Glyph quads for `text` laid out so it spans `width` points with its top at
    /// `origin.y`. Each character is cut into horizontal strokes printed on
    /// different pleats; from the resting eye they register into one time.
    /// `pleats` are the day pleats the strokes may live on (the featured alarm's days), so turning
    /// the sheet finds the time folded into the days it rings. The colon's two points take
    /// pleats of neighbouring layers, so they separate at different depths and both stay in view.
    func layout(_ text: String, origin: CGPoint, width: CGFloat, pleats: [Int] = Array(0..<7)) -> [FoilGlyphInstance] {
        let pleats = pleats.isEmpty ? [0] : pleats
        let chars = Array(text)
        let total = chars.reduce(CGFloat(0)) { $0 + (advances[$1] ?? Self.cell.width * 0.5) }
        guard total > 0 else { return [] }
        let k = width / total                      // points per cell pixel
        let texW = Float(Self.cell.width) * Float(Self.characters.count)
        var x = origin.x
        var out: [FoilGlyphInstance] = []
        for (i, c) in chars.enumerated() {
            guard let idx = Self.characters.firstIndex(of: c), let adv = advances[c] else { x += Self.cell.width * 0.5 * k; continue }
            let cellX = x - (Self.cell.width - adv) / 2 * k
            let u0 = Float(idx) * Float(Self.cell.width) / texW, u1 = Float(idx + 1) * Float(Self.cell.width) / texW
            // Horizontal strokes of each figure, each printed on its own pleat. The colon splits
            // between its two points (the cut falls at the cell's middle).
            let cuts: [Float] = c == ":" ? [0, 0.62, 1] : [0, 0.36, 0.64, 1]
            for s in 0..<(cuts.count - 1) {
                let v0 = cuts[s], v1 = cuts[s + 1]
                let y = origin.y + CGFloat(v0) * Self.cell.height * k
                let h = CGFloat(v1 - v0) * Self.cell.height * k
                let pleat: Int
                if c == ":" {
                    // The two points on neighbouring layers of the alarm's days: opened, both stay in
                    // view at different depths beside the hinge.
                    pleat = s == 0 ? pleats[0] : pleats[min(1, pleats.count - 1)]
                } else {
                    pleat = pleats[(i * 2 + s * 3 + 1) % pleats.count]
                }
                out.append(FoilGlyphInstance(
                    rect: SIMD4(Float(cellX), Float(y), Float(Self.cell.width * k), Float(h)),
                    uv: SIMD4(u0, v0, u1, v1),
                    style: SIMD4(Float(pleat), 1, 0, 0)))
            }
            x += adv * k
        }
        return out
    }

    /// The laid-out height of the cell for a given text width.
    func height(_ text: String, width: CGFloat) -> CGFloat {
        let total = Array(text).reduce(CGFloat(0)) { $0 + (advances[$1] ?? Self.cell.width * 0.5) }
        return total > 0 ? Self.cell.height * width / total : 0
    }
}
