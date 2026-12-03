import QuartzCore
import SwiftUI
import UIKit

/// The feel of Meet Me Here under a real thumb: every touch threshold, gain and spring the gestures
/// use, in one place, scaled by a hidden tuning panel (three-finger long press anywhere).
///
/// Sensitivity > 1 makes a gesture travel further per point and need less movement / less time to
/// decide; < 1 the reverse. Slops (the distance a finger may wander and still count as a tap or a
/// hold) shrink as sensitivity rises. Every value is read live from UserDefaults, so a slider takes
/// effect on the next touch without relaunching.
enum FoilTuning {
    enum Family: String, CaseIterable, Identifiable {
        case sheet, roll, hold, peel, missions
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sheet: "Sheet drag and scrub"
            case .roll: "Two-finger roll and turn-over"
            case .hold: "Ridge hold and long presses"
            case .peel: "Peel, erase and pull tabs"
            case .missions: "Missions"
            }
        }
    }

    enum Key: String, CaseIterable {
        case overall, sheet, roll, hold, peel, missions, animation, haptics, meter
        var defaultsKey: String { "foil.tune.\(rawValue)" }
    }

    static var store: UserDefaults = .standard
    static let range: ClosedRange<Double> = 0.5...2.0

    static func value(_ key: Key) -> Double {
        (store.object(forKey: key.defaultsKey) as? Double) ?? 1
    }

    static func set(_ key: Key, _ v: Double) {
        let clamped: Double = switch key {
        case .meter: v > 0.5 ? 1 : 0
        case .haptics: min(max(v, 0), 2)
        default: min(max(v, range.lowerBound), range.upperBound)
        }
        store.set(clamped, forKey: key.defaultsKey)
    }

    /// Back to the shipped feel: every slider at 1, the meter off.
    static func reset() {
        for k in Key.allCases { store.removeObject(forKey: k.defaultsKey) }
    }

    static var meterOn: Bool { store.double(forKey: Key.meter.defaultsKey) > 0.5 }

    /// Overall × the family's own slider.
    static func sensitivity(_ family: Family) -> Double {
        let k: Key = switch family {
        case .sheet: .sheet
        case .roll: .roll
        case .hold: .hold
        case .peel: .peel
        case .missions: .missions
        }
        return min(max(value(.overall) * value(k), 0.25), 4)
    }

    /// A distance the finger must travel, scaled down as sensitivity rises.
    static func travel(_ base: Double, _ family: Family) -> Double { base / sensitivity(family) }
    /// A slop (wander still counted as stationary): wider when the gesture is less sensitive.
    static func slop(_ base: Double, _ family: Family) -> Double { base / sensitivity(family) }
    /// A hold duration: shorter when the gesture is more sensitive.
    static func hold(_ base: Double, _ family: Family) -> Double { base / sensitivity(family) }

    /// Animation speed: 2 halves every response, 0.5 doubles it.
    static var animationSpeed: Double { value(.animation) }
    static func duration(_ base: Double) -> Double { base / max(animationSpeed, 0.1) }
    /// Haptic strength: scales every impact's intensity (clamped to UIKit's 0…1).
    static var hapticStrength: Double { value(.haptics) }
    static func intensity(_ base: CGFloat) -> CGFloat { min(max(base * CGFloat(hapticStrength), 0), 1) }

    // MARK: The shipped values (before → after this pass, see foil-feel-inventory.md)

    /// Horizontal travel of the second finger for the whole face-on → edge-on roll (was 240 pt: more
    /// than half the glass for a finger that starts on the dated edge).
    static let rollSpan = 180.0
    /// Release velocity (pt/s) that decides a roll or a turn-over by its direction, whatever the
    /// progress (before: progress alone, 0.4 for the roll and ½ for the turn).
    static let flickVelocity = 450.0
    /// Ridge hold: how far a thumb may roll on its pad before the hold becomes a splay (was 10 pt).
    static let ridgeSlop = 16.0
    /// A bare-foil hold before it opens a draft (was 12 pt) and its durations (unchanged 420 / 520 ms).
    static let holdSlop = 16.0
    static let draftHold = 0.42
    static let editHold = 0.52
    /// A tap: shorter than this and within this wander (was 0.32 s, 10 pt).
    static let tapTime = 0.35
    static let tapSlop = 14.0
    /// A thumb counts as planted (the roll pivot) while it stays within this of its landing (was 14 pt).
    static let plantSlop = 20.0
    /// Dated-edge scrub → roll: inward travel that turns a scrub into a roll (was 28 pt).
    static let scrubToRoll = 24.0
    /// Hour sweep while making: 40 pt per hour at a slow, deliberate pace (fine control near the
    /// target), up to 3× as many hours per point for a fast sweep (before: 40 pt flat, 960 pt a day).
    static let hourPitch = 40.0
    static let hourAccel = 2.0
    static let hourAccelFrom = 250.0   // pt/s where acceleration begins
    static let hourAccelFull = 900.0   // pt/s where it is complete
    /// Nap detents: a minute boundary must be passed by this much before the reading changes back,
    /// so a resting thumb no longer chatters between two minutes (before: no hysteresis).
    static let napHysteresis = 1.2
    /// Spring damping for every pose settle (was 0.9: a slight overshoot on precision moves).
    static let springDamping = 1.0

    /// Points per hour for a sweep moving at `speed` pt/s.
    static func hourPoints(speed: Double, family: Family = .sheet) -> Double {
        let f = min(max((speed - hourAccelFrom) / (hourAccelFull - hourAccelFrom), 0), 1)
        return travel(hourPitch, family) / (1 + hourAccel * f)
    }

    /// A release decided by its flick when it is fast enough, otherwise by how far it got.
    /// `velocity` is signed along the gesture's opening direction (positive = towards `true`).
    static func releaseOpens(progress: Double, threshold: Double, velocity: Double, family: Family) -> Bool {
        let v = flickVelocity / sensitivity(family)
        if velocity > v { return true }
        if velocity < -v { return false }
        return progress > threshold
    }

    /// A value read off a ruler of `step`-sized detents, kept on `current` until the reading passes a
    /// boundary by `band` (hysteresis: no chatter on the boundary).
    static func detent(_ raw: Double, step: Double, current: Int?, band: Double) -> Int {
        let plain = Int((raw / step).rounded(.down))
        guard let current, plain != current else { return plain }
        let lower = Double(current) * step, upper = Double(current + 1) * step
        if raw >= lower - band, raw < upper + band { return current }
        return plain
    }

    /// The release velocity (pt/s) of a sampled path along x and y, from its last ~80 ms.
    static func velocity(_ samples: [(CGPoint, TimeInterval)]) -> CGVector {
        guard let last = samples.last else { return .zero }
        let window = samples.filter { last.1 - $0.1 <= 0.08 }
        guard let first = window.first, last.1 - first.1 > 0.008 else { return .zero }
        let dt = last.1 - first.1
        return CGVector(dx: (last.0.x - first.0.x) / dt, dy: (last.0.y - first.0.y) / dt)
    }
}

// MARK: Hit areas

extension View {
    /// Grows the touchable area by `outset` on every side without moving anything drawn: the padded
    /// shape takes the touches, then the layout is given back.
    func foilHitSlop(_ outset: CGFloat = 12) -> some View {
        padding(outset).contentShape(.rect).padding(-outset)
    }
}

// MARK: Frame time

/// Frame intervals while the sheet animates (display link) and the CPU time each frame's content
/// takes to build: mean, p95 and frames over the 60 Hz budget. Only collected while the meter is on.
@MainActor
final class FoilFrameMeter {
    static let shared = FoilFrameMeter()
    private(set) var intervals: [Double] = []
    private(set) var builds: [Double] = []
    private let cap = 600

    struct Stats: Equatable {
        var count: Int, mean: Double, p95: Double, over: Int
        var text: String { count == 0 ? "—" : String(format: "%.1f ms mean · %.1f ms p95 · %d over budget / %d", mean * 1000, p95 * 1000, over, count) }
    }

    func interval(_ dt: Double) {
        guard FoilTuning.meterOn, dt > 0, dt < 0.5 else { return }
        intervals.append(dt)
        if intervals.count > cap { intervals.removeFirst(intervals.count - cap) }
    }

    func build(_ seconds: Double) {
        guard FoilTuning.meterOn else { return }
        builds.append(seconds)
        if builds.count > cap { builds.removeFirst(builds.count - cap) }
    }

    func clear() { intervals = []; builds = [] }

    /// A frame interval over 1.5 × 16.7 ms is a dropped frame at 60 Hz; a build over 8 ms leaves the
    /// GPU too little of the 16.7 ms budget.
    static func stats(_ xs: [Double], budget: Double) -> Stats {
        guard !xs.isEmpty else { return Stats(count: 0, mean: 0, p95: 0, over: 0) }
        let s = xs.sorted()
        let p95 = s[min(Int(Double(s.count - 1) * 0.95), s.count - 1)]
        return Stats(count: s.count, mean: s.reduce(0, +) / Double(s.count), p95: p95, over: s.filter { $0 > budget }.count)
    }

    var frameStats: Stats { Self.stats(intervals, budget: 1.5 / 60) }
    var buildStats: Stats { Self.stats(builds, budget: 0.008) }
}

// MARK: The hidden panel

/// Three fingers held anywhere for 0.8 s opens the panel over whatever is on screen (the sheet, the
/// chain, a morning). It never takes part in one- or two-finger gestures.
struct FoilTuningTrigger: UIViewRepresentable {
    func makeUIView(context: Context) -> Host { let v = Host(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: Host, context: Context) {}
    static func dismantleUIView(_ v: Host, coordinator: ()) { v.detach() }

    final class Host: UIView, UIGestureRecognizerDelegate {
        private var recognizer: UILongPressGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard let window else { return }
            let r = UILongPressGestureRecognizer(target: self, action: #selector(fire(_:)))
            r.numberOfTouchesRequired = 3
            r.minimumPressDuration = 0.8
            r.allowableMovement = 40
            r.cancelsTouchesInView = false
            r.delaysTouchesBegan = false
            r.delaysTouchesEnded = false
            r.delegate = self
            window.addGestureRecognizer(r)
            recognizer = r
        }

        func detach() {
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            recognizer = nil
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc private func fire(_ r: UILongPressGestureRecognizer) {
            guard r.state == .began, var top = window?.rootViewController else { return }
            while let next = top.presentedViewController { top = next }
            guard !(top is TuningHost) else { return }
            let host = TuningHost(rootView: FoilTuningPanel())
            host.sheetPresentationController?.detents = [.medium(), .large()]
            top.present(host, animated: true)
        }
    }

    final class TuningHost: UIHostingController<FoilTuningPanel> {}
}

struct FoilTuningPanel: View {
    @State private var values: [FoilTuning.Key: Double] = Self.read()
    @State private var meter = FoilTuning.meterOn
    @Environment(\.dismiss) private var dismiss

    private static func read() -> [FoilTuning.Key: Double] {
        Dictionary(uniqueKeysWithValues: FoilTuning.Key.allCases.map { ($0, FoilTuning.value($0)) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Touch sensitivity") {
                    slider("Overall", .overall)
                    slider("Sheet drag and scrub", .sheet)
                    slider("Two-finger roll and turn-over", .roll)
                    slider("Ridge hold and long presses", .hold)
                    slider("Peel, erase and pull tabs", .peel)
                    slider("Missions", .missions)
                }
                Section("Motion") {
                    slider("Animation speed", .animation)
                    slider("Haptic strength", .haptics, range: 0...2)
                }
                Section("Frame time") {
                    Toggle("Measure while animating", isOn: $meter)
                        .onChange(of: meter) { _, on in FoilTuning.set(.meter, on ? 1 : 0); if !on { FoilFrameMeter.shared.clear() } }
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Frame interval: \(FoilFrameMeter.shared.frameStats.text)")
                            Text("Content build: \(FoilFrameMeter.shared.buildStats.text)")
                        }
                        .font(.footnote.monospacedDigit())
                    }
                    Button("Clear samples") { FoilFrameMeter.shared.clear() }
                }
                Section {
                    Button("Reset to defaults", role: .destructive) {
                        FoilTuning.reset()
                        FoilFrameMeter.shared.clear()
                        values = Self.read()
                        meter = false
                    }
                }
            }
            .navigationTitle("Tuning")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func slider(_ title: String, _ key: FoilTuning.Key, range: ClosedRange<Double> = FoilTuning.range) -> some View {
        let binding = Binding<Double>(
            get: { values[key] ?? 1 },
            set: { values[key] = $0; FoilTuning.set(key, $0) })
        return VStack(alignment: .leading, spacing: 2) {
            HStack { Text(title); Spacer(); Text(String(format: "%.2f×", binding.wrappedValue)).monospacedDigit().foregroundStyle(.secondary) }
            Slider(value: binding, in: range, step: 0.05)
        }
    }
}
