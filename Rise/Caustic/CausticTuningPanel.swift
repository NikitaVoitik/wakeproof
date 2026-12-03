import SwiftUI
import UIKit

/// The hidden feel-tuning panel (three-finger long press anywhere, 1.2 s).
/// Plain system UI on purpose: it sits outside the designed chamber.
struct CausticTuningPanel: View {
    var runProbe: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var values: [CausticFeel.Knob: Double] = Dictionary(uniqueKeysWithValues: CausticFeel.Knob.allCases.map { ($0, CausticFeel.value($0)) })
    @State private var meter = CausticFrameStats.meterEnabled
    @State private var statsLine = CausticFrameStats.shared.line

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(CausticFeel.Knob.allCases) { knob in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(knob.title)
                                Spacer()
                                Text(String(format: "%.2f×", values[knob] ?? 1)).monospacedDigit().foregroundStyle(.secondary)
                            }
                            Slider(value: Binding(get: { values[knob] ?? 1 }, set: { v in
                                let snapped = (v * 20).rounded() / 20
                                values[knob] = snapped
                                CausticFeel.set(knob, snapped)
                            }), in: knob.range)
                            Text(knob.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("Feel")
                } footer: {
                    Text("Changes apply immediately and are kept on this phone.")
                }
                Section {
                    Button("Reset to defaults", role: .destructive) {
                        CausticFeel.resetAll()
                        for k in CausticFeel.Knob.allCases { values[k] = 1 }
                    }
                }
                Section("Performance") {
                    Toggle("On-screen frame meter", isOn: $meter)
                        .onChange(of: meter) { _, on in CausticFrameStats.meterEnabled = on }
                    Text(statsLine).font(.caption.monospaced())
                    Button("Reset frame stats") { CausticFrameStats.shared.reset(); statsLine = CausticFrameStats.shared.line }
                    Button("Run frame probe (≈ 20 s, camera only)") { dismiss(); runProbe() }
                    if !CausticFrameProbe.lastReport.isEmpty {
                        Text(CausticFrameProbe.lastReport).font(.caption2.monospaced()).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Tuning")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}

/// Plain on-screen frame meter (enabled from the tuning panel).
struct CausticFrameMeter: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            Text(CausticFrameStats.shared.line)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.green)
                .padding(4)
                .background(.black.opacity(0.7))
        }
        .allowsHitTesting(false)
    }
}

/// Installs a three-finger long press on the window: it cannot happen by
/// accident and never takes touches away from the chamber or a mission.
struct CausticTuningTrigger: UIViewRepresentable {
    let onTrigger: () -> Void

    final class Host: UIView {
        var onTrigger: (() -> Void)?
        private var recognizer: UILongPressGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let r = recognizer { r.view?.removeGestureRecognizer(r) }
            guard let window else { return }
            let r = UILongPressGestureRecognizer(target: self, action: #selector(fire(_:)))
            r.numberOfTouchesRequired = 3
            r.minimumPressDuration = CausticTuningTrigger.holdDuration
            r.allowableMovement = 40
            r.cancelsTouchesInView = false
            r.delaysTouchesBegan = false
            r.delaysTouchesEnded = false
            window.addGestureRecognizer(r)
            recognizer = r
        }

        @objc private func fire(_ r: UILongPressGestureRecognizer) {
            if r.state == .began { onTrigger?() }
        }
    }

    static let holdDuration = 1.2

    func makeUIView(context: Context) -> Host {
        let v = Host()
        v.isUserInteractionEnabled = false
        v.onTrigger = onTrigger
        return v
    }

    func updateUIView(_ v: Host, context: Context) { v.onTrigger = onTrigger }
}
