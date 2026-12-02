import MetalKit
import SwiftUI
import simd

// MARK: Phosphor Ampoule (MTLComputeCommandEncoder particle advection)

struct PhosphorUniforms {
    var gravity: SIMD2<Float> = .zero
    var impulse: SIMD2<Float> = .zero
    var dt: Float = 1.0 / 60
    var charge: Float = 0
    var aspect: Float = 2.5
    var time: Float = 0
    var clear: Float = 0
    var pointSize: Float = 2.2
}

/// Shared inputs written by the mission (accelerometer, progress) and read by
/// the renderer every frame.
final class PhosphorInputs: @unchecked Sendable {
    var gravity = SIMD2<Float>(0, -1)
    var impulse = SIMD2<Float>(0, 0)
    var charge: Float = 0
    var clear: Float = 0
    /// Frames of motion left before the simulation may sleep.
    var awakeFrames = 120
    /// Set by the renderer: un-pauses the sleeping MTKView.
    var onWake: (() -> Void)?

    /// Any tilt or slosh calls this: keeps the fluid awake for `frames` and
    /// wakes the GPU simulation immediately if the view had settled to rest.
    func wake(frames: Int = 90) {
        awakeFrames = max(awakeFrames, frames)
        onWake?()
    }
}

struct CausticPhosphorView: UIViewRepresentable {
    let inputs: PhosphorInputs
    var particleCount = 100_000

    func makeCoordinator() -> PhosphorRenderer { PhosphorRenderer(inputs: inputs, count: particleCount) }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 60
        view.isUserInteractionEnabled = false
        view.delegate = context.coordinator
        context.coordinator.view = view
        inputs.onWake = { [weak renderer = context.coordinator] in renderer?.wake() }
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.wake(frames: 30)
    }
}

final class PhosphorRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice?
    let inputs: PhosphorInputs
    weak var view: MTKView?
    private var queue: MTLCommandQueue?
    private var compute: MTLComputePipelineState?
    private var render: MTLRenderPipelineState?
    private var resolve: MTLRenderPipelineState?
    /// HDR light buffer the particles accumulate into before tone mapping.
    private var light: MTLTexture?
    private var particles: MTLBuffer?
    private let count: Int
    private var uniforms = PhosphorUniforms()

    init(inputs: PhosphorInputs, count: Int) {
        self.inputs = inputs
        self.count = count
        device = MTLCreateSystemDefaultDevice()
        super.init()
        guard let device, let library = device.makeDefaultLibrary() else { return }
        queue = device.makeCommandQueue()
        if let fn = library.makeFunction(name: "phosphorStep") { compute = try? device.makeComputePipelineState(function: fn) }
        // Pass 1: particles add up into rgba16Float (unbounded light).
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "phosphorVertex")
        desc.fragmentFunction = library.makeFunction(name: "phosphorFragment")
        desc.colorAttachments[0].pixelFormat = .rgba16Float
        desc.colorAttachments[0].isBlendingEnabled = true
        desc.colorAttachments[0].rgbBlendOperation = .add
        desc.colorAttachments[0].alphaBlendOperation = .add
        desc.colorAttachments[0].sourceRGBBlendFactor = .one
        desc.colorAttachments[0].destinationRGBBlendFactor = .one
        desc.colorAttachments[0].sourceAlphaBlendFactor = .one
        desc.colorAttachments[0].destinationAlphaBlendFactor = .one
        render = try? device.makeRenderPipelineState(descriptor: desc)
        // Pass 2: tone-map / soft-clip resolve into the drawable.
        let rd = MTLRenderPipelineDescriptor()
        rd.vertexFunction = library.makeFunction(name: "phosphorResolveVertex")
        rd.fragmentFunction = library.makeFunction(name: "phosphorResolveFragment")
        rd.colorAttachments[0].pixelFormat = .bgra8Unorm
        resolve = try? device.makeRenderPipelineState(descriptor: rd)

        // Particles start settled in the lower dome of the vial (vial space,
        // radius units; the true aspect arrives with the first drawable).
        let aspect: Float = 3
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func rnd() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float((seed >> 33) & 0xFFFFFF) / Float(0xFFFFFF)
        }
        var data = [Float](repeating: 0, count: count * 6)
        for i in 0..<count {
            data[i * 6 + 0] = rnd() * 1.8 - 0.9
            data[i * 6 + 1] = -aspect + 0.2 + pow(rnd(), 1.6) * aspect * 1.1
            data[i * 6 + 4] = 0
            data[i * 6 + 5] = rnd()
        }
        particles = device.makeBuffer(bytes: data, length: data.count * MemoryLayout<Float>.stride, options: .storageModeShared)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        light = nil
    }

    private func lightTexture(for size: CGSize) -> MTLTexture? {
        let w = max(Int(size.width), 1), h = max(Int(size.height), 1)
        if let light, light.width == w, light.height == h { return light }
        guard let device else { return nil }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        td.storageMode = .private
        light = device.makeTexture(descriptor: td)
        return light
    }

    func draw(in view: MTKView) {
        guard let queue, let compute, let render, let resolve, let particles,
              let light = lightTexture(for: view.drawableSize),
              let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer() else { return }
        uniforms.gravity = inputs.gravity
        uniforms.impulse = inputs.impulse
        uniforms.charge = inputs.charge
        uniforms.clear = inputs.clear
        uniforms.time += uniforms.dt
        uniforms.aspect = Float(max(view.drawableSize.height / max(view.drawableSize.width, 1), 1))
        uniforms.pointSize = Float(view.contentScaleFactor) * 1.4
        inputs.impulse *= 0.6

        if let enc = buffer.makeComputeCommandEncoder() {
            enc.setComputePipelineState(compute)
            enc.setBuffer(particles, offset: 0, index: 0)
            enc.setBytes(&uniforms, length: MemoryLayout<PhosphorUniforms>.stride, index: 1)
            let w = compute.threadExecutionWidth
            enc.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: w, height: 1, depth: 1))
            enc.endEncoding()
        }
        let hdr = MTLRenderPassDescriptor()
        hdr.colorAttachments[0].texture = light
        hdr.colorAttachments[0].loadAction = .clear
        hdr.colorAttachments[0].storeAction = .store
        hdr.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        if let enc = buffer.makeRenderCommandEncoder(descriptor: hdr) {
            enc.setRenderPipelineState(render)
            enc.setVertexBuffer(particles, offset: 0, index: 0)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<PhosphorUniforms>.stride, index: 1)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<PhosphorUniforms>.stride, index: 1)
            enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
            enc.endEncoding()
        }
        if let enc = buffer.makeRenderCommandEncoder(descriptor: pass) {
            enc.setRenderPipelineState(resolve)
            enc.setFragmentTexture(light, index: 0)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<PhosphorUniforms>.stride, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
        buffer.present(drawable)
        buffer.commit()

        // Settle to rest: once the liquid is calm the renderer sleeps.
        inputs.awakeFrames -= 1
        if inputs.awakeFrames <= 0 { view.isPaused = true }
    }

    /// Un-pause the simulation (any accelerometer jerk or tilt).
    func wake(frames: Int = 90) {
        inputs.awakeFrames = max(inputs.awakeFrames, frames)
        if Thread.isMainThread {
            view?.isPaused = false
        } else {
            DispatchQueue.main.async { self.view?.isPaused = false }
        }
    }
}

// MARK: Thermal Capacitor (heat-diffusion PDE)

struct ThermalUniforms {
    var touch: SIMD2<Float> = .zero
    var heating: Float = 0
    var radius: Float = 10
    var dt: Float = 1.0 / 60
    var diffusion: Float = 9
    var cooling: Float = 0.4
    var charge: Float = 0
    var critical: Float = 0
}

final class ThermalInputs: @unchecked Sendable {
    /// Touch in 0…1 lens space.
    var touch = SIMD2<Float>(0.5, 0.5)
    var heating = false
    var charge: Float = 0
    var critical: Float = 0
    var awakeFrames = 60
}

struct CausticThermalView: UIViewRepresentable {
    let inputs: ThermalInputs

    func makeCoordinator() -> ThermalRenderer { ThermalRenderer(inputs: inputs) }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 60
        view.isUserInteractionEnabled = false
        view.delegate = context.coordinator
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        view.isPaused = false
        context.coordinator.inputs.awakeFrames = max(context.coordinator.inputs.awakeFrames, 30)
    }
}

final class ThermalRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice?
    let inputs: ThermalInputs
    weak var view: MTKView?
    private var queue: MTLCommandQueue?
    private var compute: MTLComputePipelineState?
    private var render: MTLRenderPipelineState?
    private var textures: [MTLTexture] = []
    private var current = 0
    private var uniforms = ThermalUniforms()
    private let side = 160

    init(inputs: ThermalInputs) {
        self.inputs = inputs
        device = MTLCreateSystemDefaultDevice()
        super.init()
        guard let device, let library = device.makeDefaultLibrary() else { return }
        queue = device.makeCommandQueue()
        if let fn = library.makeFunction(name: "thermalStep") { compute = try? device.makeComputePipelineState(function: fn) }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "thermalVertex")
        desc.fragmentFunction = library.makeFunction(name: "thermalFragment")
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        render = try? device.makeRenderPipelineState(descriptor: desc)
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: side, height: side, mipmapped: false)
        td.usage = [.shaderRead, .shaderWrite]
        td.storageMode = .private
        textures = (0..<2).compactMap { _ in device.makeTexture(descriptor: td) }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let queue, let compute, let render, textures.count == 2,
              let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer() else { return }
        uniforms.touch = inputs.touch * Float(side)
        uniforms.heating = inputs.heating ? 1 : 0
        uniforms.radius = Float(side) * 0.07
        uniforms.cooling = inputs.heating ? 0.25 : 2.6
        uniforms.charge = inputs.charge
        uniforms.critical = inputs.critical
        // Several PDE substeps per frame for a smooth, stable spread.
        for _ in 0..<4 {
            guard let enc = buffer.makeComputeCommandEncoder() else { break }
            enc.setComputePipelineState(compute)
            enc.setTexture(textures[current], index: 0)
            enc.setTexture(textures[1 - current], index: 1)
            var u = uniforms
            u.dt = 1.0 / 240
            enc.setBytes(&u, length: MemoryLayout<ThermalUniforms>.stride, index: 0)
            let tg = MTLSize(width: 16, height: 16, depth: 1)
            enc.dispatchThreads(MTLSize(width: side, height: side, depth: 1), threadsPerThreadgroup: tg)
            enc.endEncoding()
            current = 1 - current
        }
        if let enc = buffer.makeRenderCommandEncoder(descriptor: pass) {
            enc.setRenderPipelineState(render)
            enc.setFragmentTexture(textures[current], index: 0)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<ThermalUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
        buffer.present(drawable)
        buffer.commit()

        if inputs.heating { inputs.awakeFrames = 90 } else { inputs.awakeFrames -= 1 }
        if inputs.awakeFrames <= 0 { view.isPaused = true }
    }
}
