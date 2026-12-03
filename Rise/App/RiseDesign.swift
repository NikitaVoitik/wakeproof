import AppIntents
import Foundation
import Observation

/// Which of Rise's two designs is on screen: the Caustic Chamber or Meet Me Here (Foil).
/// One setting for the whole app (UserDefaults key `RiseDesign`), read by ContentView and the
/// mission presentation. A launch argument (`-RiseDesign foil`) picks the design for that
/// launch, for debug captures; switching in the app still works live and is remembered.
enum RiseDesign: String, CaseIterable, Sendable {
    case caustic
    case foil

    static let key = "RiseDesign"
    static let `default`: RiseDesign = .caustic

    /// The stored (or launch-argument) value; anything unknown is the default.
    static func stored(_ defaults: UserDefaults = .standard) -> RiseDesign {
        defaults.string(forKey: key).flatMap(RiseDesign.init(rawValue:)) ?? .default
    }

    var other: RiseDesign { self == .caustic ? .foil : .caustic }

    /// The design on screen now.
    @MainActor static var current: RiseDesign { RiseDesignSetting.shared.design }

    /// The pre-redesign Reedglass UI, kept compiled for comparison: debug builds launched with
    /// `-RiseDesign reedglass` only. Never reachable from the switch.
    static var reedglassForDebug: Bool {
        #if DEBUG
        UserDefaults.standard.string(forKey: key) == "reedglass"
        #else
        false
        #endif
    }
}

/// The live switch. Held in memory so a swap is seen at once (even while a launch argument
/// pins the UserDefaults value for this launch) and persisted for the next launch.
@MainActor
@Observable
final class RiseDesignSetting {
    static let shared = RiseDesignSetting()

    private(set) var design: RiseDesign
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        design = RiseDesign.stored(defaults)
    }

    /// Swaps the root view live; no relaunch.
    func set(_ new: RiseDesign) {
        guard new != design else { return }
        design = new
        defaults.set(new.rawValue, forKey: RiseDesign.key)
    }

    func toggle() { set(design.other) }
}

// MARK: Shortcuts fallback

extension RiseDesign: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Design"
    static let caseDisplayRepresentations: [RiseDesign: DisplayRepresentation] = [
        .caustic: "Caustic Chamber",
        .foil: "Meet Me Here",
    ]
}

/// "Switch Rise design": the fallback way to change design, outside either UI.
struct SwitchRiseDesignIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch Rise design"
    static let description = IntentDescription("Switches Rise between the Caustic Chamber and Meet Me Here. Leave the design empty to swap to the other one.")
    static let openAppWhenRun = true

    @Parameter(title: "Design")
    var design: RiseDesign?

    init() {}

    init(design: RiseDesign?) {
        self.design = design
    }

    static var parameterSummary: some ParameterSummary { Summary("Switch Rise to \(\.$design)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let setting = RiseDesignSetting.shared
        setting.set(design ?? setting.design.other)
        let name = RiseDesign.caseDisplayRepresentations[setting.design]?.title ?? "\(setting.design.rawValue)"
        return .result(dialog: "Rise now shows \(name).")
    }
}
