import CoreMotion
import Foundation
import Observation

/// Gyro-coupled viewing angle for the off-axis chamber (§7.2).
///
/// Device attitude (`xArbitraryCorrectedZVertical`) is low-pass filtered into a
/// tilt relative to a slowly re-centring rest pose, clamped to a ±6° viewing
/// cone. A sleep-gate watchdog drops the sensor to 1 Hz and stops publishing
/// once the phone is still and nobody touches the glass for 600 ms, so an
/// untouched chamber settles to total stillness.
@MainActor
@Observable
final class CausticMotion {
    static let shared = CausticMotion()

    /// Viewing angles in radians, x = roll (left/right), y = pitch (towards/away).
    private(set) var tilt = SIMD2<Double>(0, 0)
    /// True while the gate is awake (moving or touched).
    private(set) var awake = false

    static let cone = 6.0 * .pi / 180

    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var rest: SIMD2<Double>?
    @ObservationIgnored private var filtered = SIMD2<Double>(0, 0)
    @ObservationIgnored private var lastActivity = Date.distantPast
    @ObservationIgnored private var touching = false
    @ObservationIgnored private var running = false

    private init() {
        #if DEBUG
        if let fake = UserDefaults.standard.string(forKey: "RiseCausticTilt") {
            let parts = fake.split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 { tilt = SIMD2(parts[0], parts[1]) * .pi / 180 }
        }
        #endif
    }

    func start() {
        guard !running, manager.isDeviceMotionAvailable else { return }
        #if DEBUG
        if !(UserDefaults.standard.string(forKey: "RiseCausticTilt") ?? "").isEmpty { return }
        #endif
        running = true
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(using: .xArbitraryCorrectedZVertical, to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            MainActor.assumeIsolated { self.ingest(motion) }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        running = false
    }

    /// Touches keep the gate open (the chamber reacts while handled).
    func touch(_ down: Bool) {
        touching = down
        lastActivity = Date()
        wake()
    }

    private func wake() {
        if !awake { awake = true }
        if manager.deviceMotionUpdateInterval > 1.0 / 60 { manager.deviceMotionUpdateInterval = 1.0 / 60 }
    }

    private func ingest(_ motion: CMDeviceMotion) {
        let rate = motion.rotationRate
        let speed = (rate.x * rate.x + rate.y * rate.y + rate.z * rate.z).squareRoot()
        let now = Date()
        if speed > 0.05 { lastActivity = now; wake() }

        let raw = SIMD2(motion.attitude.roll, motion.attitude.pitch)
        if rest == nil { rest = raw; filtered = raw }
        // Low-pass the attitude; let the rest pose drift slowly towards how the
        // phone is held so "level" is wherever your hand naturally is.
        filtered += (raw - filtered) * 0.18
        rest! += (filtered - rest!) * 0.004

        // Sleep gate: still and untouched for 600 ms → 1 Hz, stop publishing.
        if !touching, now.timeIntervalSince(lastActivity) > 0.6 {
            if awake { awake = false; manager.deviceMotionUpdateInterval = 1.0 }
            return
        }
        let d = filtered - rest!
        let clamped = SIMD2(max(-Self.cone, min(Self.cone, d.x)), max(-Self.cone, min(Self.cone, d.y)))
        // Publish only perceptible changes (≈0.03°) so SwiftUI isn't woken for noise.
        if abs(clamped.x - tilt.x) > 0.0005 || abs(clamped.y - tilt.y) > 0.0005 {
            tilt = clamped
        }
    }
}
