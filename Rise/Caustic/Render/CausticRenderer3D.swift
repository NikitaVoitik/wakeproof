import MetalKit
import SwiftUI
import simd

// MARK: GPU-side structs (layouts mirror CausticScene3D.metal)

private struct FrameU {
    var viewProj: simd_float4x4
    var eye: F4
    var screen: F4
    var key: F4
    var drum: F4
    var floorB: F4
    var heat: F4
    var doors: F4
    var post: F4
    var loupe: F4
    var arc: F4
    var fog: F4
}

private struct ViewVertexU {
    var pos: F4    // float3 + pad (Metal packs float3 to 16 bytes)
    var uv: F4
    init(_ p: V3, _ uv: F2) { pos = F4(p.f, 1); self.uv = F4(uv.x, uv.y, 0, 0) }
}

private struct ViewParamsU { var p: F4; var fill: F4 }

private struct ItemU {
    var model: simd_float4x4
    var normalM: simd_float4x4
    var base: F4
    var emission: F4
    var params: F4
    var params2: F4
}

private struct LightU { var pos: F4; var color: F4 }
private struct SourceU { var a: F4; var b: F4; var color: F4 }
private struct ShadowU { var seg: F4; var p: F4 }

extension CausticCamera {
    /// The Kooima off-axis projection as a clip-space matrix (row form derived
    /// in `project`): x/y are linear in the eye-relative point, w is the depth
    /// along the screen normal, z maps [near, far] → [0, 1].
    func viewProjection(near: Double = 12, far: Double = 8000) -> simd_float4x4 {
        let n = normal, R = right, D = down
        let W = Double(size.width), H = Double(size.height)
        let cx = W / 2, cy = H / 2
        let k = -simd_dot(origin - eye, n)
        let ue = simd_dot(eye - origin, R), ve = simd_dot(eye - origin, D)
        let wRow = SIMD4<Double>(-n.x, -n.y, -n.z, simd_dot(eye, n))
        let rRow = SIMD4<Double>(R.x, R.y, R.z, -simd_dot(eye, R))
        let dRow = SIMD4<Double>(D.x, D.y, D.z, -simd_dot(eye, D))
        let sx = 2 * zoom * k / W, sy = 2 * zoom * k / H
        let ax = (2 / W) * ((ue - cx) * zoom + cx) - 1
        let ay = 1 - (2 / H) * ((ve - cy) * zoom + cy)
        let xRow = rRow * sx + wRow * ax
        let yRow = dRow * (-sy) + wRow * ay
        let a = far / (far - near), b = -near * far / (far - near)
        let zRow = wRow * a + SIMD4<Double>(0, 0, 0, b)
        func f(_ v: SIMD4<Double>) -> F4 { F4(Float(v.x), Float(v.y), Float(v.z), Float(v.w)) }
        return simd_float4x4(rows: [f(xRow), f(yRow), f(zRow), f(wRow)])
    }
}

/// Renders a `CausticDrawList` with a deferred-free forward HDR pipeline:
/// 4× MSAA scene (floor, opaque PBR meshes, engraved ink, transmissive crystal
/// back→front, additive light), resolve, a 4-level bloom pyramid and a warm
/// soft-clip composite. Draws only when a new list arrives (idle = static).
@MainActor
final class CausticRenderer3D: NSObject, MTKViewDelegate {
    /// The winding outward faces project to. Every mesh builder winds CCW about
    /// its outward normal; the Kooima basis (+x right, +y down, +z toward the
    /// eye) mirrors that on screen, so true front faces are clockwise in NDC.
    nonisolated static let frontWinding: MTLWinding = .clockwise
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private var meshOpaque: MTLRenderPipelineState!
    private var meshGlass: MTLRenderPipelineState!
    // Single-sample twins for the half-resolution "behind the glass" pre-pass.
    private var floorPipe1: MTLRenderPipelineState!
    private var meshOpaque1: MTLRenderPipelineState!
    private var lineInk1: MTLRenderPipelineState!
    private var lineLight1: MTLRenderPipelineState!
    private var textInk1: MTLRenderPipelineState!
    private var floorPipe: MTLRenderPipelineState!
    private var lineLight: MTLRenderPipelineState!
    private var lineInk: MTLRenderPipelineState!
    private var textLight: MTLRenderPipelineState!
    private var textInk: MTLRenderPipelineState!
    private var prefilter: MTLRenderPipelineState!
    private var down: MTLRenderPipelineState!
    private var up: MTLRenderPipelineState!
    private var compositePipe: MTLRenderPipelineState!
    private var viewPipe: MTLRenderPipelineState!
    private var viewPipe1: MTLRenderPipelineState!
    /// The live camera frame as a texture (re-uploaded only when the frame changes).
    private var cameraTex: MTLTexture?
    private var cameraSource: CGImage?
    private var depthWrite: MTLDepthStencilState!
    private var depthTest: MTLDepthStencilState!
    private var depthNone: MTLDepthStencilState!

    private var cache: [CausticMeshKey: (MTLBuffer, Int)] = [:]

    private var meshCentres: [CausticMeshKey: F3] = [:]
    private var floorMesh: (key: SIMD4<Float>, buffer: MTLBuffer, count: Int)?

    private var msaa: MTLTexture?
    private var depth: MTLTexture?
    private var hdr: MTLTexture?
    /// The opaque scene (floor, metal, stone, engraving) at half resolution:
    /// what refracting crystal sees behind itself.
    private var behind: MTLTexture?
    private var behindDepth: MTLTexture?
    private var dummy: MTLTexture?
    private var bloom: [MTLTexture] = []
    private var targetSize: CGSize = .zero

    var list: CausticDrawList?
    private static let sampleCount = 4

    init?(device: MTLDevice) {
        self.device = device
        guard let q = device.makeCommandQueue(), let lib = device.makeDefaultLibrary() else { return nil }
        queue = q
        super.init()
        do { try build(lib) } catch { return nil }
    }

    private func build(_ lib: MTLLibrary) throws {
        func pipe(_ v: String, _ f: String, format: MTLPixelFormat = .rgba16Float, samples: Int = CausticRenderer3D.sampleCount, depth: Bool = true,
                  blend: ((MTLRenderPipelineColorAttachmentDescriptor) -> Void)? = nil) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: v)
            d.fragmentFunction = lib.makeFunction(name: f)
            d.colorAttachments[0].pixelFormat = format
            d.rasterSampleCount = samples
            if depth { d.depthAttachmentPixelFormat = .depth32Float }
            if let blend {
                d.colorAttachments[0].isBlendingEnabled = true
                blend(d.colorAttachments[0])
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        let alpha: (MTLRenderPipelineColorAttachmentDescriptor) -> Void = { c in
            c.sourceRGBBlendFactor = .sourceAlpha
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.sourceAlphaBlendFactor = .one
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        let add: (MTLRenderPipelineColorAttachmentDescriptor) -> Void = { c in
            c.sourceRGBBlendFactor = .one
            c.destinationRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .zero
            c.destinationAlphaBlendFactor = .one
        }
        meshOpaque = try pipe("c3d_meshVertex", "c3d_meshFragment", blend: alpha)
        meshGlass = try pipe("c3d_meshVertex", "c3d_meshFragment", blend: alpha)
        floorPipe = try pipe("c3d_floorVertex", "c3d_floorFragment")
        lineLight = try pipe("c3d_lineVertex", "c3d_lineLightFragment", blend: add)
        lineInk = try pipe("c3d_lineVertex", "c3d_lineInkFragment", blend: alpha)
        textLight = try pipe("c3d_textVertex", "c3d_textLightFragment", blend: add)
        textInk = try pipe("c3d_textVertex", "c3d_textInkFragment", blend: alpha)
        prefilter = try pipe("c3d_fullscreenVertex", "c3d_bloomPrefilter", samples: 1, depth: false)
        down = try pipe("c3d_fullscreenVertex", "c3d_bloomDown", samples: 1, depth: false)
        up = try pipe("c3d_fullscreenVertex", "c3d_bloomUp", samples: 1, depth: false, blend: add)
        compositePipe = try pipe("c3d_fullscreenVertex", "c3d_composite", format: .bgra8Unorm_srgb, samples: 1, depth: false)
        floorPipe1 = try pipe("c3d_floorVertex", "c3d_floorFragment", samples: 1)
        meshOpaque1 = try pipe("c3d_meshVertex", "c3d_meshFragment", samples: 1, blend: alpha)
        lineInk1 = try pipe("c3d_lineVertex", "c3d_lineInkFragment", samples: 1, blend: alpha)
        lineLight1 = try pipe("c3d_lineVertex", "c3d_lineLightFragment", samples: 1, blend: add)
        textInk1 = try pipe("c3d_textVertex", "c3d_textInkFragment", samples: 1, blend: alpha)
        viewPipe = try pipe("c3d_viewVertex", "c3d_viewFragment", blend: alpha)
        viewPipe1 = try pipe("c3d_viewVertex", "c3d_viewFragment", samples: 1, blend: alpha)
        let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 1, height: 1, mipmapped: false)
        dd.usage = [.shaderRead]
        dummy = device.makeTexture(descriptor: dd)

        let dw = MTLDepthStencilDescriptor()
        dw.depthCompareFunction = .lessEqual
        dw.isDepthWriteEnabled = true
        depthWrite = device.makeDepthStencilState(descriptor: dw)
        let dt = MTLDepthStencilDescriptor()
        dt.depthCompareFunction = .lessEqual
        dt.isDepthWriteEnabled = false
        depthTest = device.makeDepthStencilState(descriptor: dt)
        let dn = MTLDepthStencilDescriptor()
        dn.depthCompareFunction = .always
        dn.isDepthWriteEnabled = false
        depthNone = device.makeDepthStencilState(descriptor: dn)
    }

    // MARK: Resources

    /// Upload the camera frame (BGRA, top-left origin) into a reusable texture.
    private func cameraTexture(_ image: CGImage?) -> MTLTexture? {
        guard let image else { return nil }
        if let cameraTex, cameraSource === image { return cameraTex }
        let w = image.width, h = image.height
        if cameraTex?.width != w || cameraTex?.height != h {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            d.usage = .shaderRead
            d.storageMode = .shared
            cameraTex = device.makeTexture(descriptor: d)
        }
        guard let cameraTex else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        bytes.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            cameraTex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: w * 4)
        }
        cameraSource = image
        return cameraTex
    }

    private func ensureTargets(_ size: CGSize) {
        guard size != targetSize, size.width > 0, size.height > 0 else { return }
        targetSize = size
        let w = Int(size.width), h = Int(size.height)
        #if targetEnvironment(simulator)
        let transient: MTLStorageMode = .private
        #else
        let transient: MTLStorageMode = .memoryless
        #endif
        let m = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
        m.textureType = .type2DMultisample
        m.sampleCount = Self.sampleCount
        m.usage = .renderTarget
        m.storageMode = transient
        msaa = device.makeTexture(descriptor: m)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
        d.textureType = .type2DMultisample
        d.sampleCount = Self.sampleCount
        d.usage = .renderTarget
        d.storageMode = transient
        depth = device.makeTexture(descriptor: d)
        let r = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
        r.usage = [.renderTarget, .shaderRead]
        r.storageMode = .private
        hdr = device.makeTexture(descriptor: r)
        let bw = max(1, w / 2), bh = max(1, h / 2)
        let bt = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: bw, height: bh, mipmapped: false)
        bt.usage = [.renderTarget, .shaderRead]
        bt.storageMode = .private
        behind = device.makeTexture(descriptor: bt)
        let bd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: bw, height: bh, mipmapped: false)
        bd.usage = .renderTarget
        bd.storageMode = transient
        behindDepth = device.makeTexture(descriptor: bd)
        bloom = (1...4).compactMap { i in
            let b = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: max(1, w >> i), height: max(1, h >> i), mipmapped: false)
            b.usage = [.renderTarget, .shaderRead]
            b.storageMode = .private
            return device.makeTexture(descriptor: b)
        }
    }

    /// World-space bounding-box centre of an item's mesh.
    private func worldCentre(_ it: CausticDrawList.Item, _ l: CausticDrawList) -> F3 {
        let local: F3
        switch it.mesh {
        case .cached(let key):
            if let c = meshCentres[key] { local = c } else { _ = mesh(key); local = meshCentres[key] ?? .zero }
        case .dynamic(let r):
            local = Self.boundsCentre(l.dynamic.verts[r])
        }
        let w = it.model * F4(local, 1)
        return F3(w.x, w.y, w.z)
    }

    private static func boundsCentre<S: Sequence>(_ v: S) -> F3 where S.Element == CausticVertex {
        var lo = F3(repeating: .greatestFiniteMagnitude), hi = -lo
        for x in v { lo = simd_min(lo, x.p); hi = simd_max(hi, x.p) }
        return lo.x <= hi.x ? (lo + hi) / 2 : .zero
    }

    private func mesh(_ key: CausticMeshKey) -> (MTLBuffer, Int)? {
        if let m = cache[key] { return m }
        var b = CausticMeshBuilder()
        switch key {
        case .sphere: b.lathe((0...12).map { i in let a = -Float.pi / 2 + Float(i) / 12 * .pi; return (cos(a), sin(a)) }, segments: 24)
        case .cylinder: b.lathe([(0, 0), (1, 0), (1, 0), (1, 1), (1, 1), (0, 1)], segments: 32)
        case .torus(let n): b.torus(R: 1, r: Float(n) / 100, segments: 96, sides: 10)
        case .disc: b.disc(r: 1, segments: 64)
        case .crystalGlass(let k): b.crystal(k, glass: true)
        case .crystalParts(let k): b.crystal(k, glass: false)
        }
        guard !b.verts.isEmpty, let buf = device.makeBuffer(bytes: b.verts, length: b.verts.count * MemoryLayout<CausticVertex>.stride) else { return nil }
        cache[key] = (buf, b.verts.count)
        meshCentres[key] = Self.boundsCentre(b.verts)
        return (buf, b.verts.count)
    }

    /// The obsidian drum: a grid over (x, arc) wrapped onto the cylinder.
    private func floor(_ l: CausticDrawList) -> (MTLBuffer, Int)? {
        let key = SIMD4<Float>(l.floorX.lowerBound, l.floorX.upperBound, l.floorArc.lowerBound, l.floorArc.upperBound)
        if let f = floorMesh, f.key == key { return (f.buffer, f.count) }
        var b = CausticMeshBuilder()
        let cols = 24, rows = 96
        let cy = l.drumCentre.x, cz = l.drumCentre.y, R = l.drumRadius
        func vtx(_ i: Int, _ j: Int) -> CausticVertex {
            let x = l.floorX.lowerBound + (l.floorX.upperBound - l.floorX.lowerBound) * Float(i) / Float(cols)
            let s = l.floorArc.lowerBound + (l.floorArc.upperBound - l.floorArc.lowerBound) * Float(j) / Float(rows)
            let phi = s / R
            let n = F3(0, sin(phi), cos(phi))
            return CausticVertex(p: F3(x, cy + R * sin(phi), cz + R * cos(phi)), n: n, uv: F2(x, s), part: 0)
        }
        for j in 0..<rows {
            for i in 0..<cols {
                let q = [vtx(i, j), vtx(i + 1, j), vtx(i + 1, j + 1), vtx(i, j + 1)]
                for k in [0, 1, 2, 0, 2, 3] { b.verts.append(q[k]) }
            }
        }
        guard let buf = device.makeBuffer(bytes: b.verts, length: b.verts.count * MemoryLayout<CausticVertex>.stride) else { return nil }
        floorMesh = (key, buf, b.verts.count)
        return (buf, b.verts.count)
    }

    // MARK: Frame

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { render(view) }
    }

    private func render(_ view: MTKView) {
        let t0 = CACurrentMediaTime()
        let signpost = CausticFrameStats.signposts.beginInterval("encode")
        defer {
            CausticFrameStats.shared.encode.add((CACurrentMediaTime() - t0) * 1000)
            CausticFrameStats.signposts.endInterval("encode", signpost)
        }
        guard let l = list, let drawable = view.currentDrawable else { return }
        let px = view.drawableSize
        ensureTargets(px)
        guard let msaa, let depth, let hdr, bloom.count == 4, let cmd = queue.makeCommandBuffer() else { return }
        let scale = Float(px.width / max(l.camera.size.width, 1))

        var frame = FrameU(
            viewProj: l.camera.viewProjection(),
            eye: F4(l.camera.eye.f, 0),
            screen: F4(Float(l.camera.size.width), Float(l.camera.size.height), scale, Float(l.camera.zoom)),
            key: F4(simd_normalize(F3(-0.42, -0.78, 0.62)), l.keyLight),
            drum: F4(l.drumCentre.x, l.drumCentre.y, l.drumRadius, l.missionBlack),
            floorB: F4(l.floorDim, l.vermilion, Float(min(l.sources.count, 32)), Float(min(l.shadows.count, 96))),
            heat: l.heat,
            doors: F4(l.doors.x, l.doors.y, -Float(CausticScene.depth) - 200, 0),
            post: F4(l.bloom, 0, l.loupeStrength, Float(max(l.minutes.count, 1))),
            loupe: l.loupe,
            arc: F4(l.floorX.lowerBound, l.floorX.upperBound, l.floorArc.lowerBound, l.floorArc.upperBound),
            fog: l.fog)
        frame.heat.w = Float(min(l.lights.count, 16))

        // Over budget: keep the lights that land nearest the middle of the glass
        // (off-screen spill matters least).
        var chosen = l.lights
        if chosen.count > 16 {
            let c = CGPoint(x: l.camera.size.width / 2, y: l.camera.size.height / 2)
            func rank(_ p: CausticDrawList.PointLight) -> Double {
                let q = l.camera.project(V3(Double(p.position.x), Double(p.position.y), Double(p.position.z)))
                return q.visible ? hypot(q.point.x - c.x, q.point.y - c.y) : .infinity
            }
            chosen = Array(chosen.map { ($0, rank($0)) }.sorted { $0.1 < $1.1 }.prefix(16).map(\.0))
        }
        var lights = chosen.prefix(16).map { LightU(pos: F4($0.position, $0.radius), color: F4($0.color, $0.skipsGlass ? 2 : $0.skipsFloor ? 1 : 0)) }
        if lights.isEmpty { lights = [LightU(pos: .zero, color: .zero)] }
        var sources = l.sources.prefix(32).map {
            SourceU(a: F4($0.x0, $0.x1, $0.s, $0.height), b: F4($0.halfBase, $0.intensity, $0.focus, 0), color: F4($0.color, 0))
        }
        if sources.isEmpty { sources = [SourceU(a: .zero, b: .zero, color: .zero)] }
        var shadows = l.shadows.prefix(96).map { ShadowU(seg: F4($0.a.x, $0.a.y, $0.b.x, $0.b.y), p: F4($0.width, $0.darkness, 0, 0)) }
        if shadows.isEmpty { shadows = [ShadowU(seg: .zero, p: .zero)] }
        var minutes = l.minutes.isEmpty ? [Float(0)] : l.minutes

        func itemU(_ it: CausticDrawList.Item, doors: Float = 1) -> ItemU {
            let m = it.model
            var nm = simd_transpose(simd_inverse(m))
            nm.columns.3 = F4(0, 0, 0, 1)
            let mat = it.material
            return ItemU(model: m, normalM: nm, base: F4(mat.base, mat.opacity), emission: F4(mat.emission, mat.glow),
                         params: F4(mat.kind.rawValue, mat.roughness, mat.metallic, mat.brushed),
                         params2: F4(mat.knurl, it.alpha, doors, mat.smoke))
        }
        // Dynamic vertex buffer.
        let dyn: MTLBuffer? = l.dynamic.verts.isEmpty ? nil :
            device.makeBuffer(bytes: l.dynamic.verts, length: l.dynamic.verts.count * MemoryLayout<CausticVertex>.stride)
        let atlas = CausticGlyphAtlas.shared.texture
        let hasGlass = l.items.contains { $0.material.kind == .glass }

        /// Floor, opaque PBR meshes and engraved ink into `enc` (shared by the
        /// main 4× MSAA pass and the half-resolution pre-pass behind the glass).
        func encodeOpaque(_ enc: MTLRenderCommandEncoder, pre: Bool, pxScale: Float, pxW: Int, pxH: Int) {
            enc.setVertexBytes(&frame, length: MemoryLayout<FrameU>.stride, index: 1)
            enc.setFragmentBytes(&frame, length: MemoryLayout<FrameU>.stride, index: 1)
            lights.withUnsafeBytes { enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 3) }
            if let t = pre ? dummy : behind { enc.setFragmentTexture(t, index: 0) }
            // 1. Floor.
            if l.drawFloor, let (fb, fc) = floor(l) {
                enc.setRenderPipelineState(pre ? floorPipe1 : floorPipe)
                enc.setDepthStencilState(depthWrite)
                enc.setCullMode(.none)
                sources.withUnsafeBytes { enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 4) }
                shadows.withUnsafeBytes { enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 5) }
                minutes.withUnsafeMutableBytes { enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 6) }
                enc.setVertexBuffer(fb, offset: 0, index: 0)
                for side: Float in (l.doors.x > 0 ? [-1, 1] : [0]) {
                    var u = ItemU(model: CausticMatrix.translate(V3(Double(side * l.doors.x), 0, 0)), normalM: matrix_identity_float4x4,
                                  base: .zero, emission: .zero, params: .zero, params2: .zero)
                    enc.setVertexBytes(&u, length: MemoryLayout<ItemU>.stride, index: 2)
                    enc.setFragmentBytes(&u, length: MemoryLayout<ItemU>.stride, index: 2)
                    if side == 0 {
                        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: fc)
                    } else {
                        // Each shutter door is the half of the floor on its side of the split.
                        let mid = V3(Double(l.doors.y), Double(l.drumCentre.x), -CausticScene.depth)
                        let s0 = Float(l.camera.point(mid).x), s1 = Float(l.camera.point(mid + V3(Double(l.doors.x), 0, 0)).x)
                        let edge = Int(((s0 + side * (s1 - s0)) * pxScale).rounded())
                        let r = side < 0
                            ? MTLScissorRect(x: 0, y: 0, width: max(0, min(pxW, edge)), height: pxH)
                            : MTLScissorRect(x: max(0, min(pxW, edge)), y: 0, width: max(0, pxW - max(0, min(pxW, edge))), height: pxH)
                        if r.width > 0 {
                            enc.setScissorRect(r)
                            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: fc)
                        }
                    }
                }
                enc.setScissorRect(MTLScissorRect(x: 0, y: 0, width: pxW, height: pxH))
            }
            // 2. Opaque meshes (front-to-back is not needed with a depth buffer).
            enc.setRenderPipelineState(pre ? meshOpaque1 : meshOpaque)
            enc.setDepthStencilState(depthWrite)
            enc.setCullMode(.back)
            enc.setFrontFacing(Self.frontWinding)
            for it in l.items where it.material.kind != .glass { drawItem(enc, it) }
            // 3. Engraved typography and ink grooves.
            enc.setCullMode(.none)
            enc.setDepthStencilState(depthTest)
            drawLines(enc, l.inkLines, pre ? lineInk1 : lineInk)
            drawText(enc, l.inkText, pre ? textInk1 : textInk)
            // 3b. Live camera apertures, seated in their bezels.
            drawViewports(enc, pre ? viewPipe1 : viewPipe)
        }
        func drawViewports(_ enc: MTLRenderCommandEncoder, _ p: MTLRenderPipelineState) {
            guard !l.viewports.isEmpty, let tex = cameraTexture(l.cameraImage) else { return }
            enc.setRenderPipelineState(p)
            enc.setDepthStencilState(depthTest)
            enc.setFragmentTexture(tex, index: 1)
            let iw = Double(tex.width), ih = Double(tex.height)
            for vp in l.viewports {
                let c = vp.centre, u = vp.u, v = vp.v
                var verts: [ViewVertexU] = [
                    .init(c - u - v, F2(0, 0)), .init(c + u - v, F2(1, 0)), .init(c + u + v, F2(1, 1)),
                    .init(c - u - v, F2(0, 0)), .init(c + u + v, F2(1, 1)), .init(c - u + v, F2(0, 1)),
                ]
                // Aspect-fill (centred crop) in the aperture's own proportions.
                let aw = simd_length(u), ah = simd_length(v)
                let s = max(aw / iw, ah / ih)
                var params = ViewParamsU(p: F4(vp.circle ? 1 : 0, vp.lift, vp.flash, vp.alpha),
                                         fill: F4(Float(aw / (iw * s)), Float(ah / (ih * s)), 0, 0))
                enc.setVertexBytes(&verts, length: MemoryLayout<ViewVertexU>.stride * verts.count, index: 0)
                enc.setFragmentBytes(&params, length: MemoryLayout<ViewParamsU>.stride, index: 2)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
            }
        }
        func drawItem(_ enc: MTLRenderCommandEncoder, _ it: CausticDrawList.Item) {
            var u = itemU(it, doors: it.doors)
            enc.setVertexBytes(&u, length: MemoryLayout<ItemU>.stride, index: 2)
            enc.setFragmentBytes(&u, length: MemoryLayout<ItemU>.stride, index: 2)
            switch it.mesh {
            case .cached(let key):
                guard let (b, c) = mesh(key) else { return }
                enc.setVertexBuffer(b, offset: 0, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: c)
            case .dynamic(let r):
                guard let dyn else { return }
                enc.setVertexBuffer(dyn, offset: 0, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: r.lowerBound, vertexCount: r.count)
            }
        }
        func drawLines(_ enc: MTLRenderCommandEncoder, _ v: [CausticDrawList.LineVertex], _ p: MTLRenderPipelineState) {
            guard !v.isEmpty, let b = device.makeBuffer(bytes: v, length: v.count * MemoryLayout<CausticDrawList.LineVertex>.stride) else { return }
            enc.setRenderPipelineState(p)
            enc.setVertexBuffer(b, offset: 0, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: v.count)
        }
        func drawText(_ enc: MTLRenderCommandEncoder, _ v: [CausticDrawList.TextVertex], _ p: MTLRenderPipelineState) {
            guard !v.isEmpty, let atlas, let b = device.makeBuffer(bytes: v, length: v.count * MemoryLayout<CausticDrawList.TextVertex>.stride) else { return }
            enc.setRenderPipelineState(p)
            enc.setVertexBuffer(b, offset: 0, index: 0)
            enc.setFragmentTexture(atlas, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: v.count)
        }

        // 0. Pre-pass: the opaque scene at half resolution, for refraction.
        if hasGlass, let behind, let behindDepth {
            let bp = MTLRenderPassDescriptor()
            bp.colorAttachments[0].texture = behind
            bp.colorAttachments[0].loadAction = .clear
            bp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            bp.colorAttachments[0].storeAction = .store
            bp.depthAttachment.texture = behindDepth
            bp.depthAttachment.loadAction = .clear
            bp.depthAttachment.clearDepth = 1
            bp.depthAttachment.storeAction = .dontCare
            if let e = cmd.makeRenderCommandEncoder(descriptor: bp) {
                encodeOpaque(e, pre: true, pxScale: scale / 2, pxW: behind.width, pxH: behind.height)
                // Light on the stone behind standing crystal, so it refracts through it.
                e.setCullMode(.none)
                e.setDepthStencilState(depthTest)
                drawLines(e, l.behindLines, lineLight1)
                e.endEncoding()
            }
        }

        // Scene pass.
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = msaa
        rp.colorAttachments[0].resolveTexture = hdr
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        rp.colorAttachments[0].storeAction = .multisampleResolve
        rp.depthAttachment.texture = depth
        rp.depthAttachment.loadAction = .clear
        rp.depthAttachment.clearDepth = 1
        rp.depthAttachment.storeAction = .dontCare
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        encodeOpaque(enc, pre: false, pxScale: scale, pxW: Int(px.width), pxH: Int(px.height))
        enc.setFragmentTexture(hasGlass ? behind : dummy, index: 0)

        // 4. Transmissive crystal, far → near, inner faces then outer faces.
        let eye = l.camera.eye.f
        // Sorted by each mesh's true world centre (not its model origin, which
        // for a prism is one end).
        let glass = l.items.filter { $0.material.kind == .glass }
            .map { ($0, simd_distance(worldCentre($0, l), eye)) }
            .sorted { $0.1 > $1.1 }.map(\.0)
        enc.setRenderPipelineState(meshGlass)
        for it in glass {
            enc.setDepthStencilState(depthTest)
            enc.setCullMode(.front)
            drawItem(enc, it)
            // Solid crystal's outer face writes depth so light on the stone behind
            // it is hidden (and seen refracted instead); thin panes stay see-through.
            enc.setDepthStencilState(it.material.opacity >= 0.3 ? depthWrite : depthTest)
            enc.setCullMode(.back)
            drawItem(enc, it)
        }
        enc.setDepthStencilState(depthTest)

        // 5. Projected light.
        enc.setCullMode(.none)
        enc.setDepthStencilState(depthTest)
        drawLines(enc, l.lightLines, lineLight)
        drawText(enc, l.lightText, textLight)
        if !l.trappedLines.isEmpty {
            enc.setDepthStencilState(depthNone)
            drawLines(enc, l.trappedLines, lineLight)
            enc.setDepthStencilState(depthTest)
        }
        // 6. Post-light cutouts (dark grooves through the light, before bloom).
        drawLines(enc, l.cutLines, lineInk)
        enc.endEncoding()

        // Bloom pyramid.
        func pass(_ target: MTLTexture, _ p: MTLRenderPipelineState, _ src: MTLTexture, load: Bool = false) {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = target
            d.colorAttachments[0].loadAction = load ? .load : .dontCare
            d.colorAttachments[0].storeAction = .store
            guard let e = cmd.makeRenderCommandEncoder(descriptor: d) else { return }
            e.setRenderPipelineState(p)
            e.setFragmentTexture(src, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
        pass(bloom[0], prefilter, hdr)
        pass(bloom[1], down, bloom[0])
        pass(bloom[2], down, bloom[1])
        pass(bloom[3], down, bloom[2])
        pass(bloom[2], up, bloom[3], load: true)
        pass(bloom[1], up, bloom[2], load: true)
        pass(bloom[0], up, bloom[1], load: true)

        // Composite.
        let c = MTLRenderPassDescriptor()
        c.colorAttachments[0].texture = drawable.texture
        c.colorAttachments[0].loadAction = .dontCare
        c.colorAttachments[0].storeAction = .store
        if let e = cmd.makeRenderCommandEncoder(descriptor: c) {
            e.setRenderPipelineState(compositePipe)
            e.setFragmentBytes(&frame, length: MemoryLayout<FrameU>.stride, index: 1)
            e.setFragmentTexture(hdr, index: 0)
            e.setFragmentTexture(bloom[0], index: 1)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
        cmd.present(drawable)
        cmd.addCompletedHandler { b in
            let ms = (b.gpuEndTime - b.gpuStartTime) * 1000
            Task { @MainActor in CausticFrameStats.shared.gpu.add(ms) }
        }
        cmd.commit()
    }
}

/// SwiftUI host: an `MTKView` that redraws only when SwiftUI hands it a new
/// draw list (the scene's display link drives that while anything moves, so an
/// idle chamber is a static frame).
struct CausticMetalChamber: UIViewRepresentable {
    let list: CausticDrawList

    final class Coordinator {
        var renderer: CausticRenderer3D?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let device = MTLCreateSystemDefaultDevice()
        let view = MTKView(frame: .zero, device: device)
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.depthStencilPixelFormat = .invalid
        view.framebufferOnly = true
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.autoResizeDrawable = true
        view.isOpaque = true
        view.backgroundColor = .black
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.isUserInteractionEnabled = false
        if let device, let r = CausticRenderer3D(device: device) {
            context.coordinator.renderer = r
            view.delegate = r
        }
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.renderer?.list = list
        view.setNeedsDisplay()
    }
}
