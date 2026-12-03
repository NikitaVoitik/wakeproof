import CoreHaptics
import Foundation

/// The bespoke CoreHaptics library (§3 Sound-Free Haptics, §7.5). Every material
/// has its own procedural pattern; there are no audio files and no audio session
/// (`CHHapticEngine` is created with `audioSession: nil` and only haptic events).
@MainActor
final class CausticHaptics {
    static let shared = CausticHaptics()

    private var engine: CHHapticEngine?
    private var continuous: [String: CHHapticAdvancedPatternPlayer] = [:]
    /// Last requested parameters of each live continuous player, so a reset
    /// engine can bring them back exactly where they were.
    private var continuousParams: [String: (intensity: Float, sharpness: Float)] = [:]
    /// Last dynamic control values sent to each continuous player.
    private var continuousControl: [String: (intensity: Float, sharpness: Float)] = [:]
    /// `isAutoShutdownEnabled` lets iOS stop the engine while idle; the
    /// stopped handler records that so the next pattern restarts it first.
    private var running = false
    private var lastSwell = Date.distantPast
    let supported = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    private init() { start() }

    private func start() {
        guard supported else { return }
        do {
            let engine = try CHHapticEngine()
            engine.playsHapticsOnly = true
            engine.isAutoShutdownEnabled = true
            engine.stoppedHandler = { [weak self] _ in
                Task { @MainActor in self?.running = false }
            }
            engine.resetHandler = { [weak self] in
                // The server restarted: every player is invalid. Restart the
                // engine and rebuild the continuous players that were live.
                Task { @MainActor in self?.recoverFromReset() }
            }
            self.engine = engine
            try engine.start()
            running = true
        } catch {
            engine = nil
        }
    }

    /// Starts the engine if iOS stopped it (auto-shutdown, interruption,
    /// backgrounding). Returns false when haptics cannot play.
    @discardableResult
    func ensureRunning() -> Bool {
        guard let engine else { return false }
        if running { return true }
        do {
            try engine.start()
            running = true
        } catch {
            return false
        }
        // Players die with a stopped engine: rebuild the live continuous ones.
        if !continuousParams.isEmpty { rebuildContinuous() }
        return true
    }

    private func recoverFromReset() {
        running = false
        _ = ensureRunning()
        rebuildContinuous()
    }

    private func rebuildContinuous() {
        let live = continuousParams
        let control = continuousControl
        continuous.removeAll()
        continuousParams.removeAll()
        continuousControl.removeAll()
        for (key, p) in live {
            startContinuous(key, intensity: p.intensity, sharpness: p.sharpness)
            if let c = control[key] { modulate(key, intensity: c.intensity, sharpness: c.sharpness) }
        }
    }

    // MARK: Primitives

    private func transient(_ t: TimeInterval = 0, intensity: Float, sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: min(1, intensity * CausticFeel.hapticStrength)),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
        ], relativeTime: t)
    }

    private func ring(_ t: TimeInterval, duration: TimeInterval, intensity: Float, sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: min(1, intensity * CausticFeel.hapticStrength)),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
        ], relativeTime: t, duration: duration)
    }

    private func fade(_ t: TimeInterval, duration: TimeInterval, from: Float, to: Float) -> CHHapticParameterCurve {
        CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
            .init(relativeTime: t, value: from),
            .init(relativeTime: t + duration, value: to),
        ], relativeTime: 0)
    }

    private func play(_ events: [CHHapticEvent], curves: [CHHapticParameterCurve] = []) {
        guard CausticFeel.hapticStrength > 0.01, let engine, ensureRunning() else { return }
        do {
            let pattern = try CHHapticPattern(events: events, parameterCurves: curves)
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            // A stale engine (stopped between the check and the start): restart once.
            running = false
            guard ensureRunning(), let pattern = try? CHHapticPattern(events: events, parameterCurves: curves) else { return }
            try? engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        }
    }

    // MARK: Materials

    /// Obsidian stone: dense, matte, low-frequency thud.
    func stoneThud(_ weight: Float = 0.8) {
        play([transient(intensity: weight, sharpness: 0.08), ring(0.004, duration: 0.05, intensity: weight * 0.5, sharpness: 0.05)],
             curves: [fade(0.004, duration: 0.05, from: 1, to: 0)])
    }

    /// Day-String harp pluck: sharp transient then a 35 ms decaying ring, pitch
    /// rising 0.45 (Mon) → 0.92 (Sun). `index` is Monday-first 0…6.
    func harpPluck(dayIndex index: Int) {
        let sharp = 0.45 + (0.92 - 0.45) * Float(max(0, min(6, index))) / 6
        play([transient(intensity: 0.85, sharpness: sharp), ring(0.003, duration: 0.035, intensity: 0.30, sharpness: sharp)],
             curves: [fade(0.003, duration: 0.035, from: 1, to: 0)])
    }

    /// Vernier escapement: 6 ms transient, sharpness 0.95, intensity 0.60; a
    /// dual-impulse 0.85 detent on :00 :15 :30 :45.
    func escapement(minute: Int) {
        if minute % 15 == 0 {
            play([transient(intensity: 0.85, sharpness: 0.95), transient(0.028, intensity: 0.85, sharpness: 0.8)])
        } else {
            play([transient(intensity: 0.60, sharpness: 0.95)])
        }
    }

    /// Five-minute coarse detent while scrubbing fast.
    func coarseDetent() { play([transient(intensity: 0.45, sharpness: 0.7)]) }

    /// Crystal alignment / completion: rising resonant crystalline swell.
    func crystalSwell(steps: Int = 3) {
        // One completion = one swell: a mission's own swell and the mission
        // shell's "aligned" swell a moment later must not double up.
        let now = Date()
        if now.timeIntervalSince(lastSwell) < 1.2 { return }
        lastSwell = now
        var events: [CHHapticEvent] = []
        for i in 0..<steps {
            let t = Double(i) * 0.09
            events.append(transient(t, intensity: 0.5 + 0.15 * Float(i), sharpness: 0.6 + 0.1 * Float(i)))
        }
        events.append(ring(0, duration: Double(steps) * 0.09 + 0.25, intensity: 0.55, sharpness: 0.75))
        play(events, curves: [CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
            .init(relativeTime: 0, value: 0.2), .init(relativeTime: Double(steps) * 0.09, value: 1), .init(relativeTime: Double(steps) * 0.09 + 0.25, value: 0),
        ], relativeTime: 0)])
    }

    /// Cascading domino chord I → II → III → DAWN (§6.5).
    func dominoChord(count: Int) {
        var events: [CHHapticEvent] = []
        for i in 0...count {
            let t = Double(i) * 0.16
            let last = i == count
            events.append(transient(t, intensity: last ? 1 : 0.55 + 0.1 * Float(i), sharpness: last ? 0.55 : 0.6 + 0.08 * Float(i)))
            events.append(ring(t + 0.004, duration: last ? 0.6 : 0.12, intensity: last ? 0.7 : 0.35, sharpness: 0.7))
        }
        play(events)
    }

    /// Glowing amber meniscus heating under the thumb (rising harmonic).
    func meniscusRise() {
        play([ring(0, duration: 0.25, intensity: 0.7, sharpness: 0.25), transient(0.25, intensity: 0.8, sharpness: 0.5)],
             curves: [CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
                .init(relativeTime: 0, value: 0.1), .init(relativeTime: 0.25, value: 1)], relativeTime: 0),
                      CHHapticParameterCurve(parameterID: .hapticSharpnessControl, controlPoints: [
                .init(relativeTime: 0, value: -0.2), .init(relativeTime: 0.25, value: 0.3)], relativeTime: 0)])
    }

    /// Heavy magnetic-detent clack when a prism tips flat/upright.
    func magneticClack() {
        play([transient(intensity: 1, sharpness: 0.35), transient(0.035, intensity: 0.55, sharpness: 0.2)])
    }

    /// Prism clicking upright into the floor.
    func uprightClick() { play([transient(intensity: 0.75, sharpness: 0.75), transient(0.02, intensity: 0.4, sharpness: 0.3)]) }

    /// Crystal-stress while a prism hangs over the abyss lip (0…1 escalates).
    func crystalStress(_ level: Float) {
        play([transient(intensity: 0.3 + 0.6 * level, sharpness: 0.85 + 0.15 * level)])
    }

    /// Prism fracturing into dust.
    func fracture() {
        var events: [CHHapticEvent] = []
        for i in 0..<7 { events.append(transient(Double(i) * 0.03, intensity: 0.9 - Float(i) * 0.1, sharpness: 0.95)) }
        play(events)
    }

    /// Recondensing a deleted prism.
    func recondense() { crystalSwell(steps: 2) }

    /// Surface-tension pop as the nap teardrop's molten neck snaps.
    func surfaceTensionPop() { play([transient(intensity: 0.9, sharpness: 1.0), ring(0.005, duration: 0.03, intensity: 0.25, sharpness: 0.9)]) }

    /// Iris: crisp camera-shutter snick.
    func snick() { play([transient(intensity: 0.7, sharpness: 1.0), transient(0.012, intensity: 0.5, sharpness: 0.9)]) }

    /// Light-bounce as a backup slit ignites.
    func lightBounce(_ i: Int) { play([transient(intensity: 0.35 + min(Float(i), 20) * 0.02, sharpness: 0.85)]) }

    /// Mirrors snapping into 0.00° parallelism (∞): deep lock-in pulse.
    func lockIn() { play([transient(intensity: 1, sharpness: 0.1), ring(0.01, duration: 0.18, intensity: 0.8, sharpness: 0.1)], curves: [fade(0.01, duration: 0.18, from: 1, to: 0)]) }

    /// Laser chisel spark (one letter burned).
    func chisel() { play([transient(intensity: 0.55, sharpness: 1.0), transient(0.008, intensity: 0.2, sharpness: 1.0)]) }

    /// A dull thud for a wrong answer (never punishing).
    func dullThud() { play([transient(intensity: 0.5, sharpness: 0.05)]) }

    /// Mechanical key switch.
    func keySwitch() { play([transient(intensity: 0.65, sharpness: 0.8)]) }

    /// Glass latch / mirror tile pop.
    func glassLatch() { play([transient(intensity: 0.6, sharpness: 0.95), transient(0.015, intensity: 0.3, sharpness: 0.6)]) }

    /// Memory pattern micro-ticks.
    func microTick() { play([transient(intensity: 0.25, sharpness: 0.9)]) }

    /// Order mission: ascending marimba-glass note.
    func marimba(_ n: Int, of total: Int) {
        let s = 0.3 + 0.65 * Float(n) / Float(max(total, 1))
        play([transient(intensity: 0.7, sharpness: s), ring(0.003, duration: 0.08, intensity: 0.3, sharpness: s)], curves: [fade(0.003, duration: 0.08, from: 1, to: 0)])
    }

    /// Walk: grounded low footfall.
    func footfall() { play([transient(intensity: 0.7, sharpness: 0.12)]) }

    /// Test fuse / spark-fuse silent heartbeat.
    func heartbeat() { play([transient(intensity: 0.45, sharpness: 0.25), transient(0.14, intensity: 0.3, sharpness: 0.2)]) }

    /// Backup warning swell during the final 10 s.
    func warningSwell() {
        play([ring(0, duration: 0.6, intensity: 0.5, sharpness: 0.2)], curves: [CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
            .init(relativeTime: 0, value: 0), .init(relativeTime: 0.35, value: 1), .init(relativeTime: 0.6, value: 0)], relativeTime: 0)])
    }

    /// Spring detent while twisting the wake iris.
    func springDetent() { play([transient(intensity: 0.55, sharpness: 0.55)]) }

    /// The bright golden click when the iris pin locks open.
    func goldenClick() { play([transient(intensity: 1, sharpness: 1), ring(0.01, duration: 0.3, intensity: 0.4, sharpness: 0.8)], curves: [fade(0.01, duration: 0.3, from: 1, to: 0)]) }

    /// Iron shutter: 45 ms steel ratchet impulse (each second).
    func ironRatchet() {
        play([transient(intensity: 1, sharpness: 0.3), ring(0.005, duration: 0.045, intensity: 0.9, sharpness: 0.25), transient(0.045, intensity: 0.6, sharpness: 0.5)])
    }

    /// Violent double-transient spring recoil when the shutter is released early.
    func ironRecoil() { play([transient(intensity: 1, sharpness: 0.9), transient(0.06, intensity: 1, sharpness: 0.6), ring(0.07, duration: 0.12, intensity: 0.6, sharpness: 0.3)]) }

    /// The plates slam sealed: dull final iron thud.
    func ironSeal() { play([transient(intensity: 1, sharpness: 0.0), ring(0.005, duration: 0.4, intensity: 0.9, sharpness: 0.0)], curves: [fade(0.005, duration: 0.4, from: 1, to: 0)]) }

    /// Rangefinder proximity tick (photo match).
    func rangefinderTick(_ closeness: Float) { play([transient(intensity: 0.3 + 0.5 * closeness, sharpness: 0.9)]) }

    /// Optical lock (scan): resonant.
    func opticalLock() { play([transient(intensity: 0.9, sharpness: 0.8), ring(0.01, duration: 0.4, intensity: 0.6, sharpness: 0.6)], curves: [fade(0.01, duration: 0.4, from: 1, to: 0)]) }

    // MARK: Continuous, parameter-driven (CHHapticDynamicParameter)

    /// Starts (or retargets) a looping continuous player. Used for the iron
    /// shutter rumble (0.35 / 0.12), the thermal turbine and the phosphor slosh.
    func startContinuous(_ key: String, intensity: Float, sharpness: Float) {
        guard CausticFeel.hapticStrength > 0.01, let engine, continuous[key] == nil, ensureRunning() else { return }
        continuousParams[key] = (intensity, sharpness)
        func make() throws -> CHHapticAdvancedPatternPlayer {
            let pattern = try CHHapticPattern(events: [ring(0, duration: 30, intensity: intensity, sharpness: sharpness)], parameters: [])
            let player = try engine.makeAdvancedPlayer(with: pattern)
            player.loopEnabled = true
            try player.start(atTime: CHHapticTimeImmediate)
            return player
        }
        if let player = try? make() {
            continuous[key] = player
        } else {
            running = false
            if ensureRunning(), let player = try? make() { continuous[key] = player }
        }
    }

    /// Live modulation (e.g. accelerometer jerk → slosh intensity, heat → turbine pitch).
    /// Intensity control scales the player's base intensity (0…1); sharpness
    /// control is added to its base sharpness (−1…1).
    func modulate(_ key: String, intensity: Float, sharpness: Float) {
        guard continuous[key] != nil else { return }
        continuousControl[key] = (intensity, sharpness)
        ensureRunning()
        guard let player = continuous[key] else { return }
        try? player.sendParameters([
            CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: max(0, min(1, intensity)), relativeTime: 0),
            CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: max(-1, min(1, sharpness)), relativeTime: 0),
        ], atTime: CHHapticTimeImmediate)
    }

    func stopContinuous(_ key: String) {
        try? continuous[key]?.stop(atTime: CHHapticTimeImmediate)
        continuous[key] = nil
        continuousParams[key] = nil
        continuousControl[key] = nil
    }

    /// Directional liquid impact (shake): the jerk vector sets weight.
    func sloshImpact(_ jerk: Float) {
        play([transient(intensity: min(1, 0.3 + jerk * 0.25), sharpness: 0.15), ring(0.01, duration: 0.08, intensity: min(1, jerk * 0.2), sharpness: 0.05)])
    }
}
