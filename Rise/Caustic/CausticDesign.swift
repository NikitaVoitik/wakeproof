import Foundation

/// Caustic-specific launch behaviour. Which design is on screen is `RiseDesign`.
enum CausticDesign {
    /// Opening Rise from the Home Screen icon during an active morning shows the
    /// chamber's Ignition Override (the ringing prism blazing; tap the beam to
    /// plunge in) instead of jumping straight to the mission. The alarm's own
    /// Mission button still lands directly inside the beam.
    @MainActor static var ignitionOverrideOnLaunch: Bool { RiseDesign.current == .caustic && !RiseDesign.reedglassForDebug }
}
