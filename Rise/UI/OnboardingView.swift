import SwiftUI

/// One screen: what Rise is, a band of glass you can poke to see how anti-snooze works,
/// and the permission button (AlarmKit only shows its prompt from a user action).
struct OnboardingView: View {
    let onAllow: () async -> Void
    let onLater: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var stopped = false
    @State private var cleared = false
    @State private var asking = false

    private var caption: String {
        if cleared { return "Backups cleared. You're up." }
        if stopped { return "One ring silenced. 7 backups still armed." }
        return "1 main ring, then a backup every minute."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Stamp("Meet Me Here", color: Palette.signalText)
                    .padding(.top, 24)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Stop silences one ring.")
                        .font(.largeTitle.bold())
                        .foregroundStyle(Palette.ink)
                    Text("Finish your mission to cancel the backups. iOS rings even when Meet Me Here is closed.")
                        .font(.body)
                        .foregroundStyle(Palette.pencil)
                }
                // At accessibility sizes the action comes right after the promise; the demo follows.
                if typeSize.isAccessibilitySize {
                    actions
                }

                Slab(bandHeight: 72) {
                    VStack(alignment: .leading, spacing: 4) {
                        Stamp("Try it", color: Palette.signalText)
                        Text("07:00")
                            .font(.clock(64))
                            .tracking(-2)
                            .foregroundStyle(Palette.ink)
                    }
                } band: {
                    ReedBand(light: cleared ? .clarity : .at(minutes: 420), rib: 40,
                             amplitude: cleared ? 0 : 1, dimmed: stopped && !cleared ? 40 : 0, shift: 0)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(caption)

                Text(caption)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.ink)
                    .contentTransition(.opacity)
                    .frame(minHeight: 40, alignment: .topLeading)

                HStack(spacing: 10) {
                    Button("Try Stop", systemImage: "stop.fill") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) {
                            stopped = true
                            cleared = false
                        }
                    }
                    Button("Try mission", systemImage: "plus.forwardslash.minus") {
                        Task { await clear() }
                    }
                    .disabled(cleared)
                }
                .buttonStyle(.glass)
                .sensoryFeedback(.impact(weight: .light), trigger: stopped)
                .sensoryFeedback(.success, trigger: cleared)

                Text("Every alarm is handed to iOS up front. Meet Me Here never runs in the background or plays silent audio, so your battery and AirPods are left alone.")
                    .font(.footnote)
                    .foregroundStyle(Palette.pencil)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
            }
            .padding(.horizontal, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            // At accessibility sizes the buttons follow the demo instead of covering it.
            if !typeSize.isAccessibilitySize {
                actions
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                    .background(Palette.desk.ignoresSafeArea(edges: .bottom))
            }
        }
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .background(Palette.desk.ignoresSafeArea())
    }

    private var actions: some View {
        VStack(spacing: 8) {
            Button {
                asking = true
                Task {
                    await onAllow()
                    asking = false
                }
            } label: {
                Text("Allow alarms")
                    .font(.headline)
                    .foregroundStyle(Palette.onSignal)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.glassProminent)
            .tint(Palette.signal)
            .controlSize(.large)
            .disabled(asking)

            Button("Not now", action: onLater)
                .font(.subheadline)
                .foregroundStyle(Palette.pencil)
                .frame(minHeight: 44)
        }
    }

    private func clear() async {
        if !stopped {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { stopped = true }
            try? await Task.sleep(for: .milliseconds(350))
        }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.35) : .spring(response: 0.85, dampingFraction: 0.88)) {
            cleared = true
        }
    }
}
