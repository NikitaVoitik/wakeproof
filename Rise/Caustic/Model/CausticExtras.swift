import Foundation

// Retired: the custom typing phrase, the Hard scan sequence and empty chains
// now live on `AlarmConfig` (`typingPhrase`, `scanExtraCodes`, `missions: []`),
// and `AlarmStore` migrates the old sidecar on load. This thin shim forwards to
// the store only so call sites not yet moved keep compiling; delete it once
// nothing references it.

/// Deprecated view of the Caustic-only fields of an `AlarmConfig`.
struct CausticExtra: Equatable {
    var phrase: String?
    var extraCodes: [String] = []
    var dawnGate: Bool?
}

@MainActor
@available(*, deprecated, message: "Use AlarmConfig.typingPhrase / scanExtraCodes / missions directly.")
enum CausticExtras {
    static func get(_ id: UUID) -> CausticExtra {
        guard let c = AlarmStore.shared.config(id: id) else { return CausticExtra() }
        return CausticExtra(phrase: c.typingPhrase, extraCodes: c.scanExtraCodes, dawnGate: c.missions.isEmpty ? true : nil)
    }

    static func update(_ id: UUID, _ body: (inout CausticExtra) -> Void) {
        guard var c = AlarmStore.shared.config(id: id) else { return }
        var e = get(id)
        body(&e)
        c.typingPhrase = e.phrase?.isEmpty == true ? nil : e.phrase
        c.scanExtraCodes = Array(e.extraCodes.prefix(AlarmConfig.maxScanCodes - 1))
        AlarmStore.shared.upsert(c)
    }

    /// No-op: an empty chain is stored natively.
    static func note(_ config: AlarmConfig) {}

    /// No-op: empty chains decode as empty now.
    static func restoreDawnGates(in store: AlarmStore) {}
}
