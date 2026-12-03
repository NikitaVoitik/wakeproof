import Foundation
import QuartzCore
import os

/// Rolling frame-time statistics for the chamber (shown in the tuning panel and
/// the optional on-screen meter, and written out by the frame probe).
@MainActor
final class CausticFrameStats {
    static let shared = CausticFrameStats()
    static let signposts = OSSignposter(subsystem: "dev.nikitavoitik.rise.caustic", category: "Frame")

    struct Series {
        private(set) var samples: [Double] = []
        let capacity: Int
        init(capacity: Int = 240) { self.capacity = capacity }
        mutating func add(_ v: Double) {
            samples.append(v)
            if samples.count > capacity { samples.removeFirst(samples.count - capacity) }
        }
        mutating func reset() { samples.removeAll() }
        func percentile(_ p: Double) -> Double {
            guard !samples.isEmpty else { return 0 }
            let s = samples.sorted()
            return s[min(s.count - 1, Int(Double(s.count - 1) * p))]
        }
        var max: Double { samples.max() ?? 0 }
        var count: Int { samples.count }
    }

    /// CPU ms building the draw list (SwiftUI body → scene → geometry).
    var build = Series()
    /// CPU ms encoding the Metal frame.
    var encode = Series()
    /// GPU ms per frame.
    var gpu = Series()
    /// Display-link interval while animating (ms) and the frames it missed.
    var interval = Series()
    private(set) var frames = 0
    private(set) var missed = 0
    private var lastTimestamp: CFTimeInterval?

    /// Seconds per refresh of this display (1/60 on iPhone 13).
    var refresh: Double = 1.0 / 60

    func reset() {
        build.reset(); encode.reset(); gpu.reset(); interval.reset()
        frames = 0; missed = 0; lastTimestamp = nil
    }

    /// Called by the scene clock each tick while something moves.
    func tick(timestamp: CFTimeInterval, duration: CFTimeInterval) {
        if duration > 0 { refresh = duration }
        if let last = lastTimestamp {
            let dt = timestamp - last
            // Gaps longer than ~0.25 s are the clock sleeping, not dropped frames.
            if dt < 0.25 {
                interval.add(dt * 1000)
                frames += 1
                let lost = Int((dt / refresh).rounded()) - 1
                if lost > 0 { missed += lost }
            }
        }
        lastTimestamp = timestamp
    }

    /// The clock went to sleep: the next tick starts a fresh interval.
    func sleep() { lastTimestamp = nil }

    var droppedPercent: Double { frames + missed == 0 ? 0 : Double(missed) / Double(frames + missed) * 100 }

    func summary() -> [String: Double] {
        [
            "build_p50": build.percentile(0.5), "build_p95": build.percentile(0.95), "build_max": build.max,
            "encode_p50": encode.percentile(0.5), "encode_p95": encode.percentile(0.95),
            "gpu_p50": gpu.percentile(0.5), "gpu_p95": gpu.percentile(0.95), "gpu_max": gpu.max,
            "interval_p50": interval.percentile(0.5), "interval_p95": interval.percentile(0.95), "interval_max": interval.max,
            "frames": Double(frames), "missed": Double(missed), "dropped_pct": droppedPercent,
        ]
    }

    var line: String {
        String(format: "cpu %.1f/%.1f  gpu %.1f/%.1f  frame %.1f/%.1f ms  drop %.1f%%",
               build.percentile(0.5) + encode.percentile(0.5), build.percentile(0.95) + encode.percentile(0.95),
               gpu.percentile(0.5), gpu.percentile(0.95), interval.percentile(0.5), interval.percentile(0.95), droppedPercent)
    }

    static var meterEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "CausticFeel.frameMeter") }
        set { UserDefaults.standard.set(newValue, forKey: "CausticFeel.frameMeter") }
    }
}
