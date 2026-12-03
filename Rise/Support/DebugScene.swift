import Foundation

/// Fixed UI states for the design eval (evals/ui-council). Debug builds read them
/// from UserDefaults; the capture script passes them as launch arguments
/// (`-RiseScene editor-new`), which override stored values for that launch.
/// Release builds compile all of this down to "no scene".
enum DebugScene {
    #if DEBUG
    private static let defaults = UserDefaults.standard
    static let name: String? = defaults.string(forKey: "RiseScene").flatMap { $0.isEmpty ? nil : $0 }
    /// Pretend AlarmKit is authorized (the simulator always denies it).
    static let fakeAuthorized = defaults.bool(forKey: "RiseFakeAuthorized")
    /// Pretend AlarmKit hasn't asked yet (first launch).
    static let fakeUndetermined = defaults.bool(forKey: "RiseFakeUndetermined")
    // Launch arguments arrive as strings, so read numbers through double/integer(forKey:).
    static let fakeExpiryHours: Double? = defaults.object(forKey: "RiseFakeExpiryHours") == nil ? nil : defaults.double(forKey: "RiseFakeExpiryHours")
    /// Which alarm an editor scene opens.
    static let configID: UUID? = defaults.string(forKey: "RiseSceneConfig").flatMap(UUID.init(uuidString:))
    static let shakeCount: Int? = defaults.object(forKey: "RiseShakeCount") == nil ? nil : defaults.integer(forKey: "RiseShakeCount")
    /// The simulator has no camera: show a stand-in viewfinder.
    static let fakeCamera = defaults.bool(forKey: "RiseFakeCamera")
    /// Open a mission chain at this step.
    static let chainStep = defaults.integer(forKey: "RiseChainStep")
    /// Show a mission layer mid-interaction (code held, frame accepted, hollow pressed...).
    static let held = defaults.bool(forKey: "RiseHeld")
    /// Hide every alarm name and time inscription (the roll must read without them).
    static let hideLabels = defaults.bool(forKey: "RiseHideLabels")
    /// Which stand-in code a held Scan shows: "qr" or "bars".
    static let scanSymbol: String? = defaults.string(forKey: "RiseScanSymbol").flatMap { $0.isEmpty ? nil : $0 }
    /// Demo films: speak as a phone whose AlarmKit accepted everything (the simulator can't ring),
    /// and draw every real touch on the glass.
    static let demoArmed = defaults.bool(forKey: "RiseDemoArmed")
    #else
    static let name: String? = nil
    static let fakeAuthorized = false
    static let fakeUndetermined = false
    static let fakeExpiryHours: Double? = nil
    static let shakeCount: Int? = nil
    static let configID: UUID? = nil
    static let fakeCamera = false
    static let chainStep = 0
    static let held = false
    static let hideLabels = false
    static let scanSymbol: String? = nil
    static let demoArmed = false
    #endif

    static var active: Bool { name != nil }

    /// A numeric launch argument (debug builds only).
    static func double(_ key: String) -> Double? {
        #if DEBUG
        // Negative means unset (the capture tool resets every key between scenes).
        guard UserDefaults.standard.object(forKey: key) != nil else { return nil }
        let v = UserDefaults.standard.double(forKey: key)
        return v < 0 ? nil : v
        #else
        return nil
        #endif
    }

    static func `is`(_ scene: String) -> Bool { name == scene }
}
