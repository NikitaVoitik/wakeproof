import Foundation

/// Which UI Rise shows. The Caustic Chamber is the default; the previous
/// Reedglass UI stays compiled and can be brought back with the launch
/// argument `-RiseDesign reedglass` (debug) for comparison and merging.
enum CausticDesign {
    static var isActive: Bool {
        UserDefaults.standard.string(forKey: "RiseDesign").map { $0 != "reedglass" } ?? true
    }

    /// Opening Rise from the Home Screen icon during an active morning shows the
    /// chamber's Ignition Override (the ringing prism blazing; tap the beam to
    /// plunge in) instead of jumping straight to the mission. The alarm's own
    /// Mission button still lands directly inside the beam.
    static var ignitionOverrideOnLaunch: Bool { isActive }
}
