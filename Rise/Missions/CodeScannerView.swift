import AVFoundation
import SwiftUI
import VisionKit

/// Live QR/barcode scanner (VisionKit). Calls `onCode` for every recognized payload.
struct CodeScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    static var isAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode()],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item, let payload = barcode.payloadStringValue {
                    onCode(payload)
                }
            }
        }
    }
}

/// Full-bleed camera with a static bracket reticle and a torch for dark bathrooms.
struct ScanMissionView: View {
    let expectedPayload: String
    let onComplete: () -> Void

    @State private var wrongCode = false
    @State private var wrongCount = 0
    @State private var matched = false
    @State private var torch = false

    var body: some View {
        ZStack {
            CodeScannerView { payload in
                guard !matched else { return }
                if payload == expectedPayload {
                    matched = true
                    setTorch(false)
                    Task {
                        try? await Task.sleep(for: SuccessTiming.beat)
                        onComplete()
                    }
                } else {
                    wrongCount += 1
                    wrongCode = true
                    AccessibilityNotification.Announcement("Wrong code").post()
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        wrongCode = false
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 24))
            .padding(12)

            Brackets()
                .stroke(matched ? Palette.ok : wrongCode ? Palette.error : Palette.signal,
                        style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .frame(width: 220, height: 220)
                .scaleEffect(matched ? 0.88 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: matched)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            VStack {
                Spacer()
                if wrongCode {
                    Text("Different code — scan the one you registered")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .glassEffect(.regular, in: .capsule)
                        .transition(.opacity)
                }
                Button(torch ? "Torch on" : "Torch", systemImage: torch ? "flashlight.on.fill" : "flashlight.off.fill") {
                    torch.toggle()
                    setTorch(torch)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
            .padding(.bottom, 28)
            .animation(.easeOut(duration: 0.2), value: wrongCode)
        }
        .successBadge(matched ? "Code matched" : nil)
        .sensoryFeedback(.error, trigger: wrongCount)
        .onDisappear { setTorch(false) }
    }

    private func setTorch(_ on: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
        } catch {}
    }
}

/// Four corner brackets.
private struct Brackets: Shape {
    func path(in r: CGRect) -> Path {
        let l: CGFloat = 30
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + l)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + l, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - l, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - l)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX - l, y: r.maxY))
        p.move(to: CGPoint(x: r.minX + l, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY - l))
        return p
    }
}
