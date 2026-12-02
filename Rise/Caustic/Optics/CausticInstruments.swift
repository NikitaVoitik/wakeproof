import SwiftUI
import UIKit

/// The dark keyboard that rises out of the lower titanium rim. A hidden UIKit
/// field (so the keyboard is the dark one and every keystroke can be judged
/// before it lands); what you type is burned into stone by the scene.
struct CausticKeyboardField: UIViewRepresentable {
    var active: Bool
    /// Return false to reject a character (it sputters instead of landing).
    var onCharacter: (Character) -> Bool
    var onBackspace: () -> Void
    var onReturn: () -> Void
    var strictASCII = false

    func makeUIView(context: Context) -> UITextField {
        let f = UITextField(frame: .zero)
        f.keyboardAppearance = .dark
        f.autocorrectionType = .no
        f.autocapitalizationType = .none
        f.spellCheckingType = .no
        f.smartQuotesType = .no
        f.smartDashesType = .no
        f.returnKeyType = .done
        f.keyboardType = .asciiCapable
        f.tintColor = .clear
        f.textColor = .clear
        f.delegate = context.coordinator
        f.text = " " // a sentinel so backspace is always delivered
        return f
    }

    func updateUIView(_ f: UITextField, context: Context) {
        context.coordinator.parent = self
        if active, !f.isFirstResponder {
            DispatchQueue.main.async { f.becomeFirstResponder() }
        } else if !active, f.isFirstResponder {
            DispatchQueue.main.async { f.resignFirstResponder() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: CausticKeyboardField
        init(parent: CausticKeyboardField) { self.parent = parent }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            if string.isEmpty { parent.onBackspace() } else {
                for ch in string { _ = parent.onCharacter(ch) }
            }
            textField.text = " "
            return false
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onReturn()
            return false
        }
    }
}

/// The live circular Camera Obscura viewfinder opened inside the chamber from
/// a Photo crystal's pinhole (§4): press the brass shutter ring to expose your
/// chosen spot onto a warm monochrome glass plate inside the crystal.
struct CausticObscura: View {
    var title = "EXPOSE YOUR SPOT"
    let onPlate: (UIImage) -> Void
    let onClose: () -> Void

    @State private var rig = CausticCameraRig()
    @State private var exposing = false
    @State private var flash = 0.0

    var body: some View {
        VStack(spacing: 16) {
            Text(title).font(CausticType.engraved(9)).projectedLight(CausticPalette.brassLit, bloom: 3)
            ZStack {
                CausticViewfinder(rig: rig, lift: 0.5)
                    .clipShape(Circle())
                Circle().fill(CausticPalette.gold.opacity(flash))
                // Brass rim with engraved graduations.
                Circle().strokeBorder(CausticPalette.brass, lineWidth: 10)
                Circle().strokeBorder(CausticPalette.brassLit.opacity(0.6), lineWidth: 1).padding(9)
            }
            .frame(width: 270, height: 270)
            .overlay(alignment: .bottomTrailing) {
                CausticTorchToggle(on: rig.torch) { rig.setTorch(!rig.torch) }
                    .offset(x: 8, y: 8)
            }
            // The brass shutter ring.
            ZStack {
                Circle().strokeBorder(CausticPalette.brass, lineWidth: 6)
                Circle().strokeBorder(CausticPalette.brassLit.opacity(exposing ? 1 : 0.4), lineWidth: 1).padding(6)
            }
            .frame(width: 74, height: 74)
            .contentShape(Circle())
            .onTapGesture(perform: expose)
            .accessibilityLabel("Shutter ring")
            .accessibilityAddTraits(.isButton)
            Text("PRESS THE SHUTTER RING · PINCH TO CLOSE").font(CausticType.engraved(6.5)).projectedLight(CausticPalette.brass, bloom: 2)
        }
        .task { await rig.start(scanCodes: false) }
        .onDisappear { rig.stop() }
        .gesture(MagnifyGesture().onEnded { v in if v.magnification < 0.85 { onClose() } })
    }

    private func expose() {
        guard !exposing else { return }
        exposing = true
        CausticHaptics.shared.snick()
        withAnimation(.easeOut(duration: 0.08)) { flash = 0.7 }
        withAnimation(.easeOut(duration: 0.6).delay(0.08)) { flash = 0 }
        let image = rig.still() ?? CausticCameraRig.fakeFrame().map { UIImage(cgImage: $0) }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            if let image { onPlate(image) }
            exposing = false
        }
    }
}

/// The live laser slit opened from a Scan crystal's grating (§4): scan your
/// real-world code and watch its diffraction pattern etch into the glass bars.
struct CausticSlit: View {
    let onCode: (String) -> Void
    let onClose: () -> Void

    @State private var rig = CausticCameraRig()
    @State private var locked: String?

    var body: some View {
        VStack(spacing: 16) {
            Text(locked == nil ? "BRING YOUR CODE UNDER THE LASER" : "ETCHED").font(CausticType.engraved(9))
                .projectedLight(locked == nil ? CausticPalette.brassLit : CausticPalette.gold, bloom: 3)
            CausticSlitAperture(rig: rig, locked: locked != nil, mismatch: false)
                .frame(height: 150)
                .padding(.horizontal, 24)
            if let locked {
                CausticDiffractionBars(payload: locked).frame(height: 40).padding(.horizontal, 60)
            }
            Text("PINCH TO CLOSE").font(CausticType.engraved(6.5)).projectedLight(CausticPalette.brass, bloom: 2)
        }
        .task {
            rig.onCode = { payload in
                guard locked == nil else { return }
                CausticHaptics.shared.opticalLock()
                withAnimation(.easeOut(duration: 0.4)) { locked = payload }
                Task {
                    try? await Task.sleep(for: .milliseconds(900))
                    onCode(payload)
                }
            }
            await rig.start(scanCodes: true)
        }
        .onDisappear { rig.stop() }
        .gesture(MagnifyGesture().onEnded { v in if v.magnification < 0.85 { onClose() } })
    }
}

/// Horizontal crystal aperture between matte black baffles, a live view
/// bisected by the sweeping amber laser hair, and Vision corner brackets that
/// lock onto the printed bars.
struct CausticSlitAperture: View {
    let rig: CausticCameraRig
    var locked: Bool
    var mismatch: Bool

    @State private var sweep = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                CausticViewfinder(rig: rig, lift: 0.4)
                // The amber laser scan hair (moves only while the slit is live).
                Rectangle()
                    .fill(mismatch ? CausticPalette.ember : CausticPalette.amber)
                    .frame(height: 1.2)
                    .shadow(color: CausticPalette.amber, radius: 4)
                    .offset(y: locked ? 0 : (sweep ? geo.size.height * 0.3 : -geo.size.height * 0.3))
                    .animation(locked ? .easeOut(duration: 0.2) : .easeInOut(duration: 1.6).repeatForever(autoreverses: true), value: sweep)
                if let code = rig.code {
                    // Corner tracking brackets projected from Vision's quad.
                    Path { p in
                        let pts = code.corners.map { CGPoint(x: $0.x * geo.size.width, y: $0.y * geo.size.height) }
                        for (i, c) in pts.enumerated() {
                            let n = pts[(i + 1) % 4], pr = pts[(i + 3) % 4]
                            p.move(to: CGPoint(x: c.x + (n.x - c.x) * 0.2, y: c.y + (n.y - c.y) * 0.2))
                            p.addLine(to: c)
                            p.addLine(to: CGPoint(x: c.x + (pr.x - c.x) * 0.2, y: c.y + (pr.y - c.y) * 0.2))
                        }
                    }
                    .stroke(mismatch ? CausticPalette.ember : CausticPalette.gold, lineWidth: 2)
                }
                // Matte black optical baffles.
                VStack {
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: geo.size.height * 0.22)
                    Spacer()
                    LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom).frame(height: geo.size.height * 0.22)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(CausticPalette.ironEdge, lineWidth: 6))
            .overlay(alignment: .trailing) {
                CausticTorchToggle(on: rig.torch) { rig.setTorch(!rig.torch) }.offset(x: 10)
            }
        }
        .onAppear { sweep = true }
    }
}

/// Glowing golden diffraction bars derived from a code's payload (its etched signature).
struct CausticDiffractionBars: View {
    let payload: String
    var color: Color = CausticPalette.gold

    var body: some View {
        Canvas { ctx, size in
            let bytes = Array(payload.utf8)
            guard !bytes.isEmpty else { return }
            let n = 48
            for i in 0..<n {
                let b = bytes[i % bytes.count] ^ UInt8(truncatingIfNeeded: i * 37)
                let w = 0.6 + Double(b % 4) * 0.7
                let x = size.width * (Double(i) + 0.5) / Double(n)
                var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(p, with: .color(color.opacity(0.4 + Double(b % 5) * 0.12)), lineWidth: w)
            }
        }
        .shadow(color: color.opacity(0.6), radius: 4)
    }
}

/// The recessed warm torch toggle on a brass bezel.
struct CausticTorchToggle: View {
    let on: Bool
    let action: () -> Void

    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.04))
            Circle().strokeBorder(CausticPalette.brass, lineWidth: 2)
            Circle().fill(on ? CausticPalette.candle : CausticPalette.brass.opacity(0.25)).frame(width: 10, height: 10)
                .shadow(color: on ? CausticPalette.candle : .clear, radius: 6)
        }
        .frame(width: 36, height: 36)
        .contentShape(Circle())
        .onTapGesture { CausticHaptics.shared.snick(); action() }
        .accessibilityLabel(on ? "Torch on" : "Torch off")
        .accessibilityAddTraits(.isButton)
    }
}
