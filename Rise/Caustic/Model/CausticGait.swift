import Foundation

/// Gait-cadence verification for the Walk mission (§5.5, §7.7): pedometer
/// steps only count while the phone's vertical acceleration oscillates at a
/// walking cadence (1.2–2.8 Hz), so shaking the phone in bed doesn't walk you
/// down the corridor.
struct CausticGait {
    static let band: ClosedRange<Double> = 1.2...2.8
    /// CMPedometer flushes steps in ~2–3 s batches, so a batch can land just
    /// after you stop (a pause at a doorway). Steps still count if a walking
    /// cadence was verified within this many seconds.
    static let grace: TimeInterval = 2.5
    /// Seconds of history used to measure cadence.
    var window: TimeInterval = 3
    private(set) var samples: [(t: TimeInterval, a: Double)] = []
    private var mean = 0.0
    /// Sensor time (seconds since boot, the CMLogItem clock) of the last
    /// sample at which a walking cadence was verified.
    private(set) var lastWalking: TimeInterval?

    mutating func add(time t: TimeInterval, vertical a: Double) {
        // Remove the slow drift so zero-crossings follow the bounce of each step.
        mean += (a - mean) * 0.05
        samples.append((t, a - mean))
        while let first = samples.first, t - first.t > window { samples.removeFirst() }
        if isWalking { lastWalking = t }
    }

    /// True while walking, or within `grace` seconds of the last verified
    /// walking cadence. `now` is on the same clock as the samples
    /// (`ProcessInfo.systemUptime` ≡ CMDeviceMotion timestamps).
    func recentlyWalking(at now: TimeInterval) -> Bool {
        if isWalking { return true }
        guard let lastWalking else { return false }
        return now - lastWalking <= Self.grace && now >= lastWalking - 0.001
    }

    /// Dominant oscillation frequency from upward zero-crossings with hysteresis.
    var cadence: Double? {
        guard let first = samples.first, let last = samples.last, last.t - first.t > 1.5 else { return nil }
        var crossings: [TimeInterval] = []
        var armed = false
        for s in samples {
            if s.a < -0.04 { armed = true }
            if armed, s.a > 0.04 { crossings.append(s.t); armed = false }
        }
        guard crossings.count >= 3 else { return nil }
        let span = crossings.last! - crossings.first!
        guard span > 0 else { return nil }
        return Double(crossings.count - 1) / span
    }

    /// Also requires a real bounce (not sensor noise).
    var isWalking: Bool {
        guard let c = cadence, Self.band.contains(c) else { return false }
        let energy = samples.map { $0.a * $0.a }.reduce(0, +) / Double(max(samples.count, 1))
        return energy > 0.004
    }
}
