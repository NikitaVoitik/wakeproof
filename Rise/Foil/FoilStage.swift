import MetalKit
import QuartzCore
import SwiftUI
import UIKit

/// One raw touch, as UIKit reports it: the gesture recognisers SwiftUI offers
/// can't keep two fingers apart or report the contact radius.
struct FoilTouch {
    enum Phase { case began, moved, ended, cancelled }
    let id: ObjectIdentifier
    let phase: Phase
    let location: CGPoint
    let radius: CGFloat
    let timestamp: TimeInterval
    /// Intermediate samples since the last event (for the recorded print).
    let coalesced: [(CGPoint, CGFloat, TimeInterval)]
}

/// A damped spring per pose component. The sheet settles to a fixed pose and
/// then the display link stops: the idle foil never breathes.
private struct Spring {
    var value: Double
    var velocity: Double = 0
    var target: Double

    init(_ v: Double) { value = v; target = v }

    mutating func step(_ dt: Double, response: Double) {
        let omega = 2 * Double.pi / max(response, 0.05)
        // Critically damped: a precision move arrives without overshoot (FoilTuning).
        let zeta = FoilTuning.springDamping
        let a = -omega * omega * (value - target) - 2 * zeta * omega * velocity
        velocity += a * dt
        value += velocity * dt
    }

    var settled: Bool { abs(value - target) < 0.0008 && abs(velocity) < 0.003 }
    mutating func snap() { value = target; velocity = 0 }
    mutating func set(_ v: Double) { value = v; target = v; velocity = 0 }
}

/// Owns the renderer and the pose. Overlays read `pose` to stay registered with
/// the foil; nothing here runs while the sheet is at rest.
@MainActor
@Observable
final class FoilStage {
    private(set) var pose = FoilPose()
    /// A material point held under a pixel (the planted thumb, the pressed contact): while set, every
    /// frame's pan is solved so it lands exactly there through roll, slide and zoom.
    var pin: FoilPin? {
        didSet {
            guard pin != oldValue else { return }
            if pin == nil {
                // Released: the pan carries on from where the pin held it, then settles.
                springs[4].value = pose.pan.width; springs[5].value = pose.pan.height
                start()
            }
            pose = pinned(read()); tick &+= 1; redraw()
        }
    }
    private(set) var layout = FoilLayout(size: .zero)
    /// Bumped on every rendered frame that moved the pose (for overlays that need it).
    private(set) var tick = 0

    @ObservationIgnored private var springs: [Spring] = Array(repeating: Spring(0), count: 9)
    @ObservationIgnored private var response: Double = 0.55
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTime: CFTimeInterval = 0
    @ObservationIgnored private var animateUntil: CFTimeInterval = 0
    @ObservationIgnored weak var view: MTKView?
    @ObservationIgnored var renderer: FoilRenderer?
    /// Builds the dents and glyphs for the current instant.
    @ObservationIgnored var content: (FoilPose, CFTimeInterval) -> FoilFrame = { pose, _ in FoilFrame(pose: pose) }
    /// Frames rendered (diagnostics: proves the idle sheet stops drawing).
    @ObservationIgnored private(set) var framesDrawn = 0

    init() {
        springs[3].set(1)
    }

    var isAnimating: Bool { link != nil }

    func attach(_ view: MTKView) {
        self.view = view
        if renderer == nil, let device = MTLCreateSystemDefaultDevice() {
            renderer = FoilRenderer(device: device)
        }
        renderer?.configure(view)
        renderer?.provideFrame = { [weak self] in
            guard let self else { return FoilFrame() }
            self.framesDrawn += 1
            let t0 = CACurrentMediaTime()
            let frame = self.content(self.pose, t0)
            FoilFrameMeter.shared.build(CACurrentMediaTime() - t0)
            return frame
        }
        redraw()
    }

    func resize(_ size: CGSize) {
        guard size != layout.size, size.width > 0 else { return }
        layout = FoilLayout(size: size)
        redraw()
    }

    // MARK: Pose

    private func read() -> FoilPose {
        var p = pose
        p.turn = springs[0].value
        p.pitch = springs[1].value
        p.slide = springs[2].value
        p.scale = springs[3].value
        p.pan = CGSize(width: springs[4].value, height: springs[5].value)
        p.roll = springs[6].value
        p.anchorZ = springs[7].value
        p.open = springs[8].value
        return p
    }

    /// The current dents (the sheet supplies them), so a pinned material point is evaluated under
    /// exactly the deformation this frame draws: fan, crease, hinge, and a draft's zoom-sized dent.
    @ObservationIgnored var dents: (FoilPose) -> [FoilGPUDent] = { _ in [] }

    /// The pinned material point's position under `p`.
    func pinPosition(_ pin: FoilPin, under p: FoilPose) -> SIMD3<Double> {
        FoilDeform.position(pin.material, pose: p, dents: dents(p)).p
    }

    private func pinned(_ p: FoilPose) -> FoilPose {
        guard let pin, layout.size.width > 0 else { return p }
        var q = p
        // The pan does not change the deformation, so one evaluation lands it exactly.
        q.pan = p.panPinning(pinPosition(pin, under: p), to: pin.pixel, layout: layout)
        return q
    }

    /// Moves the pose with the finger: no lag, no spring.
    func set(_ change: (inout FoilPose) -> Void) {
        var p = read()
        change(&p)
        pose.anchor = p.anchor
        springs[0].set(p.turn); springs[1].set(p.pitch); springs[2].set(p.slide); springs[3].set(p.scale)
        springs[4].set(p.pan.width); springs[5].set(p.pan.height)
        springs[6].set(p.roll); springs[7].set(p.anchorZ); springs[8].set(p.open)
        pose.rollCenter = p.rollCenter
        pose = pinned(read())
        tick &+= 1
        redraw()
    }

    /// Lets go of the pinned point without disturbing the gesture in flight: only the pan constraint is
    /// released (the pan carries on from where the pin held it and stays there); turn, pitch, scale,
    /// roll and opening keep their targets and velocities, so a settle already under way reaches its
    /// chosen endpoint instead of stopping at the intermediate pose it had reached.
    func releasePin() {
        guard pin != nil else { return }
        pin = nil
        springs[4].target = springs[4].value; springs[4].velocity = 0
        springs[5].target = springs[5].value; springs[5].velocity = 0
        start()
    }

    /// Advances the springs by `seconds` as the display link would (tests drive the settle with it).
    func advance(_ seconds: Double, frame: Double = 1.0 / 60) {
        var t = 0.0
        while t < seconds {
            for i in springs.indices {
                for _ in 0..<2 { springs[i].step(frame / 2, response: response) }
                if springs[i].settled { springs[i].snap() }
            }
            pose = pinned(read())
            t += frame
        }
        tick &+= 1
    }

    /// Lets the pose settle to `change`'s result with a damped spring.
    func settle(response: Double = 0.55, _ change: (inout FoilPose) -> Void) {
        var p = targetPose
        change(&p)
        // Changing the pivot mid-flight must not jump: keep the screen image where it is.
        if p.anchor != pose.anchor {
            pose.anchor = p.anchor
        }
        springs[0].target = p.turn; springs[1].target = p.pitch; springs[2].target = p.slide; springs[3].target = p.scale
        springs[4].target = p.pan.width; springs[5].target = p.pan.height
        springs[6].target = p.roll; springs[7].target = p.anchorZ; springs[8].target = p.open
        pose.rollCenter = p.rollCenter
        // The animation-speed slider scales every settle (1: as designed).
        self.response = FoilTuning.duration(response)
        start()
    }

    var targetPose: FoilPose {
        var p = FoilPose(anchor: pose.anchor, turn: springs[0].target, pitch: springs[1].target, scale: springs[3].target,
                         slide: springs[2].target, pan: CGSize(width: springs[4].target, height: springs[5].target))
        p.roll = springs[6].target
        p.anchorZ = springs[7].target
        p.open = springs[8].target
        p.rollCenter = pose.rollCenter
        return p
    }

    /// Keep drawing for `seconds` (a replayed print, a mission release…), then stop.
    func animate(for seconds: Double) {
        animateUntil = max(animateUntil, CACurrentMediaTime() + seconds)
        start()
    }

    /// Ask for exactly one new frame (a state change).
    func redraw() {
        view?.setNeedsDisplay()
    }

    private func start() {
        guard link == nil else { return }
        lastTime = CACurrentMediaTime()
        let link = CADisplayLink(target: LinkTarget(self), selector: #selector(LinkTarget.fire(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    fileprivate func step(_ now: CFTimeInterval) {
        FoilFrameMeter.shared.interval(now - lastTime)
        let dt = min(max(now - lastTime, 1.0 / 240), 1.0 / 30)
        lastTime = now
        var allSettled = true
        for i in springs.indices {
            // Sub-step for stability at stiff responses.
            for _ in 0..<2 { springs[i].step(dt / 2, response: response) }
            if springs[i].settled { springs[i].snap() } else { allSettled = false }
        }
        pose = pinned(read())
        tick &+= 1
        redraw()
        if allSettled && now >= animateUntil {
            link?.invalidate()
            link = nil
            // One last frame at exactly the resting pose.
            redraw()
        }
    }

    // MARK: Projection helpers for overlays

    func screen(_ sheet: CGPoint, z: Double = 0) -> CGPoint {
        pose.project(SIMD3(sheet.x, sheet.y, z), layout: layout)
    }

    func screen(minute: Double, x: Double, z: Double = 0) -> CGPoint {
        screen(CGPoint(x: x, y: layout.y(minute: minute)), z: z)
    }

    func pick(_ point: CGPoint, completion: @escaping (UInt32) -> Void) {
        pickMaterial(point) { completion($0.ident) }
    }

    /// The object and the material point of the visible triangle under `point`.
    func pickMaterial(_ point: CGPoint, completion: @escaping (FoilPick) -> Void) {
        // Always delivered after the caller has recorded the touch, like a GPU readback.
        guard let view, let renderer else { DispatchQueue.main.async { completion(FoilPick(ident: 0, material: nil, answered: false)) }; return }
        renderer.pick(point, in: view, completion: completion)
    }
}

/// Breaks the retain cycle between CADisplayLink and the stage.
@MainActor
private final class LinkTarget: NSObject {
    weak var stage: FoilStage?
    init(_ stage: FoilStage) { self.stage = stage }
    @objc func fire(_ link: CADisplayLink) { stage?.step(link.targetTimestamp) }
}

// MARK: The Metal view with raw multi-touch

final class FoilMetalView: MTKView {
    var onTouch: ((FoilTouch) -> Void)?
    var onSize: ((CGSize) -> Void)?

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        isMultipleTouchEnabled = true
        isOpaque = true
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        onSize?(bounds.size)
    }

    private func send(_ touches: Set<UITouch>, _ event: UIEvent?, _ phase: FoilTouch.Phase) {
        for t in touches {
            let samples = (event?.coalescedTouches(for: t) ?? []).map { ($0.location(in: self), $0.majorRadius, $0.timestamp) }
            onTouch?(FoilTouch(id: ObjectIdentifier(t), phase: phase, location: t.location(in: self),
                               radius: t.majorRadius, timestamp: t.timestamp, coalesced: samples))
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches, event, .began) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches, event, .moved) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches, event, .ended) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches, event, .cancelled) }
}

struct FoilCanvas: UIViewRepresentable {
    let stage: FoilStage
    var onTouch: (FoilTouch) -> Void = { _ in }

    func makeUIView(context: Context) -> FoilMetalView {
        let view = FoilMetalView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        stage.attach(view)
        view.onTouch = onTouch
        view.onSize = { [weak stage] size in stage?.resize(size) }
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ view: FoilMetalView, context: Context) {
        view.onTouch = onTouch
    }
}
