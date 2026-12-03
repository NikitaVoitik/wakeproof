import AVFoundation
import CoreImage
import SwiftUI
import Vision

/// One live camera for every optical instrument that looks at the real world:
/// the Camera Obscura (photo reference + Photo mission) and the Diffraction
/// Slit (code reference + Scan mission). Frames come from
/// `AVCaptureVideoDataOutput`, are drawn by SwiftUI (so the nocturnal shader
/// can keep them dark-adapted) and are analysed on-device with Vision:
/// `VNDetectBarcodesRequest` for codes and feature prints (5 fps) for the spot.
/// Nothing leaves the phone. The camera runs only while an instrument is open.
@MainActor
@Observable
final class CausticCameraRig {
    enum Access { case unknown, authorized, denied }

    private(set) var frame: CGImage?
    private(set) var access: Access = .unknown
    /// Latest detected code: payload and its four corners (normalised, top-left origin).
    private(set) var code: (payload: String, corners: [CGPoint])?
    private(set) var torch = false
    let fake: Bool

    @ObservationIgnored private let worker = CausticCameraWorker()
    @ObservationIgnored var onCode: ((String) -> Void)?

    init() {
        #if DEBUG
        fake = DebugScene.fakeCamera || !CausticCameraRig.hasCamera
        #else
        fake = !CausticCameraRig.hasCamera
        #endif
    }

    static var hasCamera: Bool {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
    }

    func start(scanCodes: Bool) async {
        if fake {
            access = .authorized
            frame = Self.fakeFrame()
            return
        }
        var status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined {
            status = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
        }
        guard status == .authorized else { access = .denied; return }
        access = .authorized
        worker.scanCodes = scanCodes
        worker.onFrame = { [weak self] image in
            Task { @MainActor in self?.frame = image }
        }
        worker.onCode = { [weak self] payload, corners in
            Task { @MainActor in
                guard let self else { return }
                self.code = (payload, corners)
                self.onCode?(payload)
            }
        }
        worker.start()
    }

    func stop() {
        worker.stop()
        if torch { setTorch(false) }
    }

    func setTorch(_ on: Bool) {
        torch = on
        worker.setTorch(on)
    }

    /// Simulator stand-in for Vision: a code appears under the hair with a
    /// slightly skewed quad (debug arg `RiseFakeScan`).
    func simulate(payload: String) {
        // The stand-in "code" is the frame drawn on the wall of `fakeFrame()` (image space, top-left origin).
        code = (payload, [CGPoint(x: 290.0 / 480, y: 240.0 / 640), CGPoint(x: 430.0 / 480, y: 240.0 / 640),
                          CGPoint(x: 430.0 / 480, y: 400.0 / 640), CGPoint(x: 290.0 / 480, y: 400.0 / 640)])
        onCode?(payload)
    }

    /// A still from the live stream (the brass shutter ring).
    func still() -> UIImage? {
        guard let frame else { return nil }
        return UIImage(cgImage: frame)
    }

    /// Simulator stand-in: a dim interior with a few strong edges, so the ghost
    /// plate and the match collar have something to work with.
    static func fakeFrame() -> CGImage? {
        let size = CGSize(width: 480, height: 640)
        let r = UIGraphicsImageRenderer(size: size)
        let img = r.image { ctx in
            let c = ctx.cgContext
            c.setFillColor(UIColor(white: 0.18, alpha: 1).cgColor)
            c.fill(CGRect(origin: .zero, size: size))
            c.setFillColor(UIColor(white: 0.32, alpha: 1).cgColor)
            c.fill(CGRect(x: 60, y: 120, width: 180, height: 300))       // a door
            c.setFillColor(UIColor(white: 0.55, alpha: 1).cgColor)
            c.fill(CGRect(x: 300, y: 80, width: 120, height: 90))        // a window
            c.setFillColor(UIColor(white: 0.08, alpha: 1).cgColor)
            c.fill(CGRect(x: 0, y: 470, width: 480, height: 170))       // floor
            c.setStrokeColor(UIColor(white: 0.7, alpha: 1).cgColor)
            c.setLineWidth(3)
            c.stroke(CGRect(x: 290, y: 240, width: 140, height: 160))  // a frame on the wall
        }
        return img.cgImage
    }
}

/// Capture session work off the main thread.
private final class CausticCameraWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "rise.caustic.camera")
    private let ci = CIContext(options: [.useSoftwareRenderer: false])
    private var configured = false
    private var device: AVCaptureDevice?
    private var lastFrame = CFAbsoluteTimeGetCurrent()
    private var lastScan = CFAbsoluteTimeGetCurrent()
    var scanCodes = false
    var onFrame: ((CGImage) -> Void)?
    var onCode: ((String, [CGPoint]) -> Void)?

    func start() {
        queue.async { [self] in
            if !configured { configure() }
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in if session.isRunning { session.stopRunning() } }
    }

    func setTorch(_ on: Bool) {
        queue.async { [self] in
            guard let device, device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
        }
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        if let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) {
            session.addInput(input)
            device = camera
        }
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        if let conn = output.connection(with: .video), conn.isVideoRotationAngleSupported(90) { conn.videoRotationAngle = 90 }
        session.commitConfiguration()
        configured = true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = CFAbsoluteTimeGetCurrent()
        // ~20 fps to SwiftUI is plenty for a dark-adapted viewfinder.
        if now - lastFrame > 0.05 {
            lastFrame = now
            let image = CIImage(cvPixelBuffer: pixels)
            if let cg = ci.createCGImage(image, from: image.extent) { onFrame?(cg) }
        }
        if scanCodes, now - lastScan > 0.1 {
            lastScan = now
            let request = VNDetectBarcodesRequest()
            try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([request])
            if let best = request.results?.first, let payload = best.payloadStringValue {
                // Vision is bottom-left origin; flip to top-left.
                let corners = [best.topLeft, best.topRight, best.bottomRight, best.bottomLeft].map { CGPoint(x: $0.x, y: 1 - $0.y) }
                onCode?(payload, corners)
            }
        }
    }
}

/// The live, dark-adapted viewfinder image (§5.7: low-glare, never white).
struct CausticViewfinder: View {
    let rig: CausticCameraRig
    var lift: Double = 0.3

    var body: some View {
        // The video fills whatever aperture it sits in, but never sizes it.
        Color.black
            .overlay {
                if let frame = rig.frame {
                    Image(decorative: frame, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .colorEffect(ShaderLibrary.causticNocturnal(.float(lift)))
                } else if rig.access == .denied {
                    Text("CAMERA ACCESS IS OFF\nSETTINGS › RISE › CAMERA")
                        .font(CausticType.engraved(8))
                        .multilineTextAlignment(.center)
                        .projectedLight(CausticPalette.ember, bloom: 3)
                }
            }
            .clipped()
    }
}
