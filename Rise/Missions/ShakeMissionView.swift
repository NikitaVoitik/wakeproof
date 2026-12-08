import CoreMotion
import SwiftUI

/// Counts vigorous shakes as 40 tally marks in 5 groups of 8. The accelerometer
/// runs only while this screen is visible.
struct ShakeMissionView: View {
    var target = 40
    let onComplete: () -> Void

    @State private var count = DebugScene.shakeCount ?? 0
    @State private var motion = CMMotionManager()
    @State private var lastShake = Date.distantPast
    @State private var badge: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    private let groupSize = 8

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Group {
                if typeSize.isAccessibilitySize {
                    Text("Shake your phone")
                } else {
                    Label("Shake your phone", systemImage: "iphone.gen3.radiowaves.left.and.right")
                }
            }
            .font(.title3.weight(.semibold))
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            Text("\(max(target - count, 0))")
                .font(.system(size: 112, weight: .heavy).monospacedDigit())
                .foregroundStyle(Palette.ink)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy(duration: 0.15), value: count)
            Stamp("Shakes to go", color: Palette.pencil)
                .padding(.top, -16)

            VStack(spacing: typeSize.isAccessibilitySize || target > 40 ? 7 : 12) {
                ForEach(0..<(target + groupSize - 1) / groupSize, id: \.self) { group in
                    HStack(spacing: 7) {
                        ForEach(0..<groupSize, id: \.self) { i in
                            let index = group * groupSize + i
                            if index < target {
                                Capsule()
                                    .fill(index < count ? (badge != nil ? Palette.ok : Palette.signal) : Palette.faint)
                                    .frame(width: 9, height: typeSize.isAccessibilitySize || target > 40 ? 16 : 30)
                            }
                        }
                    }
                }
            }
            .animation(.snappy(duration: 0.15), value: count)
            .padding(.top, 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Progress")
            .accessibilityValue("\(min(count, target)) of \(target) complete, \(max(target - count, 0)) remaining")

            Spacer()
            if !motion.isAccelerometerAvailable, !DebugScene.active {
                Button("No accelerometer — skip", action: onComplete)
                    .buttonStyle(.glass)
            }
        }
        .padding(24)
        .successBadge(badge)
        .sensoryFeedback(trigger: count) { _, new in
            new % groupSize == 0 ? .impact(weight: .heavy) : .impact(weight: .light, intensity: 0.5)
        }
        .onChange(of: count) { _, new in
            if new % 10 == 0, new < target {
                AccessibilityNotification.Announcement("\(target - new) to go").post()
            }
        }
        .onAppear(perform: start)
        .onDisappear { motion.stopAccelerometerUpdates() }
    }

    private func start() {
        guard motion.isAccelerometerAvailable else { return }
        motion.accelerometerUpdateInterval = 1.0 / 30.0
        motion.startAccelerometerUpdates(to: .main) { data, _ in
            guard let a = data?.acceleration else { return }
            let g = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            let now = Date()
            guard badge == nil, g > 2.2, now.timeIntervalSince(lastShake) > 0.25 else { return }
            lastShake = now
            count += 1
            if count >= target {
                motion.stopAccelerometerUpdates()
                badge = "\(target) shakes. Done!"
                Task {
                    try? await Task.sleep(for: SuccessTiming.beat)
                    onComplete()
                }
            }
        }
    }
}
