import CoreMotion
import SwiftUI

/// How the phone is tilted, -1 ... 1 on each axis, relative to how it was held
/// when the slab appeared. Publishes only while the phone actually moves: once
/// it rests, nothing changes, so the slab is a static frame again.
@MainActor
@Observable
final class Tilt {
    static let shared = Tilt()

    private(set) var x: Double = 0
    private(set) var y: Double = 0

    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var reference: (Double, Double)?
    @ObservationIgnored private var smoothed = (0.0, 0.0)
    @ObservationIgnored private var users = 0

    func start() {
        users += 1
        guard users == 1, manager.isDeviceMotionAvailable,
              !UIAccessibility.isReduceMotionEnabled else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        reference = nil
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let a = motion?.attitude else { return }
            MainActor.assumeIsolated { self.update(roll: a.roll, pitch: a.pitch) }
        }
    }

    func stop() {
        users = max(users - 1, 0)
        guard users == 0 else { return }
        manager.stopDeviceMotionUpdates()
    }

    private func update(roll: Double, pitch: Double) {
        guard let ref = reference else { reference = (roll, pitch); return }
        let clamp = { (v: Double) in min(max(v / 0.35, -1), 1) }
        let target = (clamp(roll - ref.0), clamp(pitch - ref.1))
        smoothed = (smoothed.0 + (target.0 - smoothed.0) * 0.25, smoothed.1 + (target.1 - smoothed.1) * 0.25)
        // Slowly re-centre so whatever angle you hold it at becomes neutral.
        reference = (ref.0 + (roll - ref.0) * 0.004, ref.1 + (pitch - ref.1) * 0.004)
        let q = (( smoothed.0 * 200).rounded() / 200, (smoothed.1 * 200).rounded() / 200)
        if q.0 != x { x = q.0 }
        if q.1 != y { y = q.1 }
    }
}
