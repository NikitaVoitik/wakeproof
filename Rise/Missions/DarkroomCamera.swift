import AVFoundation
import SwiftUI
import UIKit

/// A camera that stays in the darkroom: black frame, the reference photo laid
/// faintly over the viewfinder to line the shot up, one big shutter. The camera
/// only runs while this screen is up.
struct DarkroomCamera: View {
    let title: String
    var hint: String? = nil
    /// Shown faintly over the viewfinder, to line the shot up.
    var reference: UIImage? = nil
    let onImage: (UIImage?) -> Void

    @State private var camera = CameraModel()
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var overlay = true
    @State private var torch = false
    @State private var shooting = false
    @Environment(\.openURL) private var openURL

    static var isAvailable: Bool {
        #if DEBUG
        if DebugScene.fakeCamera { return true }
        #endif
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
    }

    var body: some View {
        VStack(spacing: 16) {
            topBar
            viewfinder
            if let hint {
                Text(hint)
                    .font(.subheadline)
                    .foregroundStyle(Palette.pencil)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
            }
            Spacer(minLength: 0)
            controls
        }
        .padding(.bottom, 12)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task { await start() }
        .onDisappear { camera.stop() }
    }

    private var topBar: some View {
        HStack {
            Button { onImage(nil) } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Cancel")
            Spacer()
            Stamp(title, color: Palette.pencil)
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var viewfinder: some View {
        // The frame is fixed first; the preview fills it and is clipped, never the other way round.
        Color(white: 0.06)
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay { viewfinderContent }
            .clipShape(.rect(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.white.opacity(0.08), lineWidth: 1))
            .padding(.horizontal, 16)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(reference == nil ? "Viewfinder" : "Viewfinder, with your reference photo laid over it")
    }

    @ViewBuilder
    private var viewfinderContent: some View {
        ZStack {
            switch access {
            case .authorized:
                preview
                if let reference, overlay {
                    Image(uiImage: reference)
                        .resizable()
                        .scaledToFill()
                        .opacity(0.35)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            case .denied, .restricted:
                VStack(spacing: 12) {
                    Text("Camera access is off")
                        .font(.headline)
                        .foregroundStyle(Palette.ink)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.glass)
                }
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        #if DEBUG
        if DebugScene.fakeCamera {
            // Simulator has no camera: a stand-in for design review.
            (reference.map { Image(uiImage: $0).resizable() } ?? Image(systemName: "photo").resizable())
                .scaledToFill()
                .scaleEffect(1.08)
                .offset(x: 14, y: -10)
                .saturation(0.7)
                .brightness(-0.25)
        } else {
            CameraPreview(session: camera.session)
        }
        #else
        CameraPreview(session: camera.session)
        #endif
    }

    private var controls: some View {
        HStack {
            sideButton(torch ? "flashlight.on.fill" : "flashlight.off.fill", label: torch ? "Torch on" : "Torch off", active: torch) {
                torch.toggle()
                camera.setTorch(torch)
            }
            Spacer()
            Button(action: shoot) {
                ZStack {
                    Circle().stroke(Palette.ink, lineWidth: 4).frame(width: 82, height: 82)
                    Circle().fill(shooting ? Palette.pencil : Palette.signal).frame(width: 66, height: 66)
                }
                .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .disabled(shooting || access != .authorized)
            .sensoryFeedback(.impact(weight: .medium), trigger: shooting)
            .accessibilityLabel("Take photo")
            Spacer()
            if reference != nil {
                sideButton(overlay ? "square.on.square.fill" : "square.on.square", label: overlay ? "Hide reference overlay" : "Show reference overlay", active: overlay) {
                    overlay.toggle()
                }
            } else {
                Color.clear.frame(width: 56, height: 56)
            }
        }
        .padding(.horizontal, 32)
    }

    private func sideButton(_ symbol: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(active ? Palette.signal : Palette.ink)
                .frame(width: 56, height: 56)
                .background(Color(white: 0.12), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func start() async {
        #if DEBUG
        if DebugScene.fakeCamera { access = .authorized; return }
        #endif
        if access == .notDetermined {
            access = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
        }
        if access == .authorized { camera.start() }
    }

    private func shoot() {
        shooting = true
        camera.capture { image in
            shooting = false
            camera.setTorch(false)
            onImage(image)
        }
    }
}

/// Owns the capture session. Session work happens on its own queue so opening
/// the camera never blocks the UI.
final class CameraModel: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "rise.camera")
    private var configured = false
    private var device: AVCaptureDevice?
    /// Each exposure's own completion, keyed by its settings' unique id (guarded by `ledgerLock`:
    /// photos are delivered on the capture output's queue).
    private var ledger = FoilExposureLedger()
    private let ledgerLock = NSLock()

    func start() {
        queue.async { [self] in
            if !configured { configure() }
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func setTorch(_ on: Bool) {
        queue.async { [self] in
            guard let device, device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
        }
    }

    func capture(_ done: @escaping (UIImage?) -> Void) {
        #if DEBUG
        if DebugScene.fakeCamera { done(nil); return }
        #endif
        queue.async { [self] in
            guard session.isRunning else {
                DispatchQueue.main.async { done(nil) }
                return
            }
            let settings = AVCapturePhotoSettings()
            ledgerLock.withLock { ledger.request(settings.uniqueID, done) }
            output.capturePhoto(with: settings, delegate: self)
        }
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .photo
        if let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) {
            session.addInput(input)
            device = camera
        }
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        configured = true
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let image = photo.fileDataRepresentation().flatMap(UIImage.init(data:))
        // Only the exposure that asked for this photo receives it.
        let done = ledgerLock.withLock { ledger.deliver(photo.resolvedSettings.uniqueID) }
        DispatchQueue.main.async { done?(image) }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

/// Which completion a delivered photo belongs to: each exposure is paired with the request that
/// started it, so a photo from an earlier exposure never reaches a later exposure's callback.
struct FoilExposureLedger {
    private var pending: [Int64: (UIImage?) -> Void] = [:]

    mutating func request(_ id: Int64, _ done: @escaping (UIImage?) -> Void) {
        pending[id] = done
    }

    /// The completion for exposure `id` (nil: none asked for it, or it was already delivered).
    mutating func deliver(_ id: Int64) -> ((UIImage?) -> Void)? {
        pending.removeValue(forKey: id)
    }
}
