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
    /// Keep the memory pattern up this long (seconds), so a script can read it.
    static let memoryShow: Double? = defaults.object(forKey: "RiseMemoryShow") == nil ? nil : defaults.double(forKey: "RiseMemoryShow")
    #else
    static let name: String? = nil
    static let fakeAuthorized = false
    static let fakeUndetermined = false
    static let fakeExpiryHours: Double? = nil
    static let shakeCount: Int? = nil
    static let configID: UUID? = nil
    static let fakeCamera = false
    static let chainStep = 0
    static let memoryShow: Double? = nil
    #endif

    static var active: Bool { name != nil }

    static func `is`(_ scene: String) -> Bool { name == scene }
}
