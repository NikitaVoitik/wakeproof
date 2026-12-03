import Foundation
import os

/// Launch with `-CausticProbe YES` to drive the chamber's heaviest camera moves
/// (drum flywheel, bench swoop, a thumb-speed bench pan, the archive) and write
/// per-phase frame statistics to Documents/caustic-probe.json. It only moves
/// the camera: nothing is written to the alarms.
@MainActor
enum CausticFrameProbe {
    static var requested: Bool { UserDefaults.standard.bool(forKey: "CausticProbe") }
    private static let log = Logger(subsystem: "dev.nikitavoitik.rise.caustic", category: "Probe")

    static func runIfRequested(scene: CausticScene, store: AlarmStore) {
        guard requested else { return }
        run(scene: scene, store: store, delay: 2.5)
    }

    /// Last run's one-line results per phase (shown in the tuning panel).
    static var lastReport: String { UserDefaults.standard.string(forKey: "CausticProbe.last") ?? "" }

    static func run(scene: CausticScene, store: AlarmStore, delay: Double = 0.8) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            var report: [String] = []
            var results: [String: [String: Double]] = [:]
            @MainActor func phase(_ name: String, seconds: Double, _ body: @MainActor () async -> Void) async {
                CausticFrameStats.shared.reset()
                await body()
                try? await Task.sleep(for: .seconds(seconds))
                results[name] = CausticFrameStats.shared.summary()
                let line = CausticFrameStats.shared.line
                report.append("\(name): \(line)")
                log.info("probe \(name, privacy: .public): \(line, privacy: .public)")
            }
            // A thumb dragging: a value change every display frame.
            @MainActor func drag(seconds: Double, _ step: @MainActor (Double) -> Void) async {
                let start = Date()
                while Date().timeIntervalSince(start) < seconds {
                    step(Date().timeIntervalSince(start) / seconds)
                    scene.animate()
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }

            await phase("zenith-drum-drag", seconds: 0) {
                let s0 = scene.scroll
                await drag(seconds: 2) { t in scene.scroll = CausticTimeManifold.wrap(s0 + 240 * sin(t * .pi)) }
            }
            await phase("zenith-flywheel", seconds: 1.6) { scene.flywheel = 400; scene.animate() }
            if let id = store.configs.first?.id {
                await phase("bench-swoop", seconds: 1.2) { scene.enterBench(id) }
                await phase("bench-pan-drag", seconds: 0) {
                    let r = CausticBenchStation.panRange
                    await drag(seconds: 3) { t in
                        let v = r.lowerBound + (r.upperBound - r.lowerBound) * (0.5 - 0.5 * cos(t * 2 * .pi))
                        scene.pan.value = v; scene.pan.target = v
                    }
                }
                await phase("bench-closeup", seconds: 1.2) {
                    if let c = store.config(id: id), !c.missions.isEmpty { scene.setFocus(.closeUp(0)) }
                }
                await phase("bench-back", seconds: 1.2) { scene.setFocus(.none) }
                await phase("rise-zenith", seconds: 1.2) { scene.riseToZenith() }
            }
            await phase("archive-open", seconds: 1.4) { scene.openArchive() }
            await phase("archive-glide", seconds: 1.6) { scene.archiveVelocity = 1400; scene.animate() }
            await phase("archive-close", seconds: 1.4) { scene.closeArchive() }

            var out: [String: Any] = ["phases": results]
            out["refresh_ms"] = CausticFrameStats.shared.refresh * 1000
            if let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
               let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: dir.appendingPathComponent("caustic-probe.json"))
            }
            UserDefaults.standard.set(report.joined(separator: "\n"), forKey: "CausticProbe.last")
            log.info("probe done")
        }
    }
}
