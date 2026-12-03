import Foundation

/// Touch and motion tuning for a real thumb.
///
/// Every threshold that decides how a gesture feels lives here as a named
/// base value, scaled by the owner's multipliers from the hidden tuning panel
/// (three-finger long press). Multipliers are stored in UserDefaults and all
/// default to 1, so the base values below *are* the shipped feel.
enum CausticFeel {
    // MARK: Owner multipliers (UserDefaults, 1 = default)

    enum Knob: String, CaseIterable, Identifiable {
        case touch, scrub, drag, hold, flick, animation, haptics
        var id: String { rawValue }
        var key: String { "CausticFeel." + rawValue }
        var title: String {
            switch self {
            case .touch: "Overall touch sensitivity"
            case .scrub: "Scrub / turn sensitivity"
            case .drag: "Drag sensitivity"
            case .hold: "Hold durations"
            case .flick: "Flick sensitivity"
            case .animation: "Animation speed"
            case .haptics: "Haptic strength"
            }
        }
        var detail: String {
            switch self {
            case .touch: "Scales every scrub and drag gain."
            case .scrub: "Dial, rings, iris rail, mirror, turret, mission dials. Higher = less finger travel."
            case .drag: "Panning, crystals, flint, sliders. Higher = less finger travel."
            case .hold: "Long presses and hold-to-confirm. Higher = longer holds."
            case .flick: "Higher = a gentler flick counts."
            case .animation: "Camera moves and settles. Higher = faster."
            case .haptics: "0 = off."
            }
        }
        var range: ClosedRange<Double> {
            switch self {
            case .haptics: 0...1.5
            case .hold: 0.5...2
            default: 0.5...2
            }
        }
    }

    static func value(_ k: Knob) -> Double {
        let v = UserDefaults.standard.object(forKey: k.key) as? Double ?? 1
        return v.clamped(k.range.lowerBound, k.range.upperBound)
    }

    static func set(_ k: Knob, _ v: Double) { UserDefaults.standard.set(v, forKey: k.key) }

    static func resetAll() { for k in Knob.allCases { UserDefaults.standard.removeObject(forKey: k.key) } }

    /// Multiplier on scrub/turn gain (value change per point of travel).
    static var scrubGain: Double { value(.touch) * value(.scrub) }
    /// Multiplier on drag gain.
    static var dragGain: Double { value(.touch) * value(.drag) }
    /// Multiplier on hold durations.
    static var holdScale: Double { value(.hold) }
    /// Divides flick velocity thresholds (higher sensitivity = gentler flick).
    static var flickScale: Double { value(.touch) * value(.flick) }
    /// Multiplies animation time (spring time step).
    static var animationSpeed: Double { value(.animation) }
    static var hapticStrength: Float { Float(value(.haptics)) }

    // MARK: Base values (the shipped feel)

    /// Minimum radius of any touch target: 44 pt across.
    static let minTargetRadius = 22.0
    /// Travel before a touch commits to an axis (and stops being a tap).
    static let axisSlop = 10.0
    /// A touch that travels less than this, and lifts within `tapMaxDuration`, is a tap.
    static let tapSlop = 14.0
    static let tapMaxDuration = 0.5
    /// Two taps on the same target within this are a double tap.
    static let doubleTapWindow = 0.4

    /// Press-and-hold on bare stone raises a new prism.
    static var createHold: Double { 0.45 * holdScale }
    /// Press-and-hold on a mission crystal picks it up to reorder.
    static var crystalHold: Double { 0.4 * holdScale }

    /// Horizontal flick that tips a prism (arm/disarm).
    static var armFlick: Double { 900 / flickScale }
    /// Upward flick that lifts a mission crystal off the rail (deletes it).
    static var crystalFlick: Double { 1000 / flickScale }
    /// …and it must also travel this far, so a quick tap-drag never deletes.
    static let crystalFlickTravel = 40.0

    /// Loupe: the thumb is "still" below this speed for `loupeDwell`…
    static let loupeStill = 40.0
    static let loupeDwell = 0.14
    /// …and leaves the loupe above this speed (hysteresis band in between).
    static let loupeLeave = 110.0

    /// Velocity acceleration for scrubbed values: slow = fine (1×), fast = coarse.
    /// pt/s below `accelFloor` move at 1×, rising linearly to `accelMax` at `accelCeil`.
    static let accelFloor = 220.0
    static let accelCeil = 1100.0
    static let accelMax = 2.6
    static func accel(_ speed: Double) -> Double {
        let t = ((speed - accelFloor) / (accelCeil - accelFloor)).clamped(0, 1)
        return 1 + (accelMax - 1) * t
    }

    /// Points of finger travel per step (before acceleration and the owner's gain).
    static var hourStep: Double { 13 / scrubGain }            // micrometer outer ring (hours)
    static var minuteStep: Double { 9 / scrubGain }           // micrometer inner ring (minutes)
    static var irisMinuteStep: Double { 9 / scrubGain }       // iris rail, per minute
    static var mirrorGapStep: Double { 34 / scrubGain }       // echo cavity interval detents
    static var mirrorNotchStep: Double { 14 / scrubGain }     // echo cavity count notches
    static var turretStep: Double { 40 / scrubGain }          // mission turret, per kind
    static var difficultyStep: Double { 44 / scrubGain }      // close-up difficulty lift
    static var flintTravel: Double { 56 / dragGain }          // pull to strike (0…1)
    static var panGain: Double { 1.0 / 0.95 * dragGain }      // bench pan (world per pt)

    /// The prism dial over the front lip: points beyond the lip to full stress,
    /// and the stress at release that deletes (with an ember to undo).
    static let lipStressTravel = 80.0
    static let lipDeleteStress = 0.75
    /// How long the ember (undo) lingers after a deletion.
    static let emberUndo = 5.0

    /// A keypad key does not fire if the thumb slides this far off it before lifting.
    static let keySlideCancel = 44.0

    /// Wake Iris: lifting the fingers keeps the twist this long before the spring
    /// pulls the blades back (time to regrip).
    static var irisRegrip: Double { 0.8 * holdScale }

    /// Dawn Gate opens past this fraction of its track (was 0.9), or on a flick.
    static let gateOpenFraction = 0.8

    /// A pinch below this scale leaves a mission (was 0.7).
    static let missionExitPinch = 0.55

    /// Pinch-out scale and twist angle that cancel a single-finger gesture.
    static let multiTouchPinch = 0.05
    static let multiTouchTwist = 8.0
}
