import SwiftUI
import UIKit

/// The foil's colours: dry bone lettering on smoke-violet, blue-black carbon
/// underneath. The 6 a.m. palette is the same material with the light turned down.
enum FoilInk {
    static let bone = Color(red: 0.90, green: 0.87, blue: 0.79)
    static let boneDim = Color(red: 0.90, green: 0.87, blue: 0.79).opacity(0.62)
    static let boneFaint = Color(red: 0.90, green: 0.87, blue: 0.79).opacity(0.34)
    static let violet = Color(red: 0.215, green: 0.180, blue: 0.275)
    static let violetDeep = Color(red: 0.10, green: 0.085, blue: 0.135)
    static let carbon = Color(red: 0.035, green: 0.045, blue: 0.085)
    static let carbonInk = Color(red: 0.36, green: 0.46, blue: 0.78)
    static let amber = Color(red: 0.78, green: 0.56, blue: 0.26)
    static let amberDim = Color(red: 0.55, green: 0.40, blue: 0.20)
    static let night = Color(red: 0.012, green: 0.010, blue: 0.018)
    static let daylight = Color(red: 0.98, green: 0.93, blue: 0.82)
    static let cut = Color(red: 0.62, green: 0.20, blue: 0.20)
}

extension Font {
    /// Engraved inscriptions: small, wide-tracked, dry.
    static func foil(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
    static func foilMono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default).monospacedDigit()
    }
}

/// Text pressed into the foil: a highlight below, a shadow above.
struct Engraved: ViewModifier {
    var color: Color = FoilInk.bone
    var depth: CGFloat = 1
    func body(content: Content) -> some View {
        content
            .foregroundStyle(color)
            .shadow(color: .black.opacity(0.65), radius: 0, x: 0, y: -0.6 * depth)
            .shadow(color: .white.opacity(0.10), radius: 0, x: 0, y: 0.7 * depth)
    }
}

extension View {
    func engraved(_ color: Color = FoilInk.bone, depth: CGFloat = 1) -> some View {
        modifier(Engraved(color: color, depth: depth))
    }
}

/// Haptics as material feedback: a minute detent is a fine transient, a committed
/// contact two low transients close together, a released mission one short dry catch.
@MainActor
enum FoilHaptics {
    private static let fine = UIImpactFeedbackGenerator(style: .rigid)
    private static let low = UIImpactFeedbackGenerator(style: .soft)
    private static let dry = UIImpactFeedbackGenerator(style: .rigid)
    private static let thud = UIImpactFeedbackGenerator(style: .heavy)
    /// Last fired, for the haptics log in debug scenes.
    private(set) static var log: [String] = []

    static func prepare() { fine.prepare(); low.prepare(); dry.prepare() }

    /// Each minute ridge passing under the held point.
    static func detent() {
        fine.impactOccurred(intensity: FoilTuning.intensity(0.38))
        note("detent")
    }

    /// The contact is committed: two low transients 70 ms apart.
    static func commit() {
        low.impactOccurred(intensity: FoilTuning.intensity(1.0))
        note("commit")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { low.impactOccurred(intensity: FoilTuning.intensity(0.85)) }
    }

    /// A mission layer released: one short, dry catch.
    static func release() {
        dry.impactOccurred(intensity: FoilTuning.intensity(0.9))
        note("release")
    }

    /// A soft knock (Hold's surfaces meeting, a leaf taking the dent).
    static func knock() {
        low.impactOccurred(intensity: FoilTuning.intensity(0.7))
        note("knock")
    }

    /// A tooth catching (Shake), a blister sinking (Order).
    static func tooth() {
        fine.impactOccurred(intensity: FoilTuning.intensity(0.6))
        note("tooth")
    }

    /// A mistake: still a material sound, never an alert.
    static func slip() {
        low.impactOccurred(intensity: FoilTuning.intensity(0.45))
        note("slip")
    }

    /// The emergency strip flattening by a second.
    static func flatten() {
        thud.impactOccurred(intensity: FoilTuning.intensity(0.5))
        note("flatten")
    }

    private static func note(_ s: String) {
        log.append(s)
        if log.count > 20 { log.removeFirst() }
    }
}
