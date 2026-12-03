import XCTest
@testable import Rise

/// CPU cost of building one frame's content (dents, glyphs, splay) during the roll, the splay and
/// the scrub. Simulator numbers (host CPU), printed for the feel inventory; the budget asserted is
/// loose (a 60 Hz frame is 16.7 ms; the build should leave most of it to the GPU).
@MainActor
final class FoilFrameCostTests: XCTestCase {
    private let size = CGSize(width: 390, height: 844)   // iPhone 13

    private func sheet(alarms: Int) -> FoilSheet {
        let store = AlarmStore(defaults: UserDefaults(suiteName: "FoilFrameCost-\(UUID().uuidString)")!)
        let names = ["First train", "Bins out", "Swimming", "Pills", "Gym", "Call"]
        for i in 0..<alarms {
            var c = AlarmConfig()
            c.hour = 5 + (i * 7) % 15; c.minute = (i * 13) % 60
            c.label = names[i % names.count]
            c.weekdays = i % 3 == 0 ? [.monday, .tuesday, .wednesday, .thursday, .friday] : (i % 3 == 1 ? [.sunday] : [.tuesday, .saturday])
            store.upsert(c)
        }
        let s = FoilSheet(store: store)
        s.stage.resize(size)
        s.pressIdents()
        return s
    }

    /// Mean and worst milliseconds of `n` frame builds.
    private func cost(_ s: FoilSheet, _ n: Int = 20, each: (Int) -> Void = { _ in }) -> (mean: Double, worst: Double) {
        var total = 0.0, worst = 0.0
        for i in 0..<n {
            each(i)
            let t0 = CACurrentMediaTime()
            s.pressIdents()
            let dt = (CACurrentMediaTime() - t0) * 1000
            total += dt; worst = max(worst, dt)
        }
        return (total / Double(n), worst)
    }

    func testFrameBuildCostDuringRollSplayAndScrub() {
        for count in [4, 12] {
            let s = sheet(alarms: count)
            let face = cost(s)
            let roll = cost(s) { i in s.freezeRoll(Double(i) / 20) }
            s.settleEdge(); s.stage.advance(1.5)
            let splay = cost(s) { i in s.splayFinger = CGPoint(x: 200, y: 200 + Double(i) * 6) }
            s.splayFinger = nil
            let scrub = cost(s) { i in s.scrubDay = i % 7 }
            print(String(format: "FRAME-COST alarms=%d face %.2f/%.2f ms · roll %.2f/%.2f · splay %.2f/%.2f · scrub %.2f/%.2f (mean/worst)",
                         count, face.mean, face.worst, roll.mean, roll.worst, splay.mean, splay.worst, scrub.mean, scrub.worst))
            // Generous: the simulator host is not an A15, this only catches a gross regression.
            XCTAssertLessThan(roll.mean, 8, "roll frame build with \(count) alarms")
            XCTAssertLessThan(splay.mean, 8, "splay frame build with \(count) alarms")
        }
    }
}
