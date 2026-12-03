import SwiftUI

/// The Caustic Chamber's materials. Hex values come straight from the design
/// (§3 Light & Palette); nothing here is a "UI colour", every entry is a material.
enum CausticPalette {
    // Idle / planning
    static let abyss = Color(hex: 0x000000)          // zero-nit OLED
    static let obsidian = Color(hex: 0x0B0C0E)       // honed matte floor
    static let brass = Color(hex: 0x7C694D)          // muted architectural brass
    static let brassLit = Color(hex: 0xB89A6A)       // brass catching grazing rim light
    static let slate = Color(hex: 0x6E7782)          // cool silver-slate, disarmed glass
    static let slateDim = Color(hex: 0x3A4048)
    static let amber = Color(hex: 0xF0A442)          // armed light paths
    static let titanium = Color(hex: 0x1C1E22)       // inner chamber walls
    static let titaniumLit = Color(hex: 0x34373D)
    static let iron = Color(hex: 0x15161A)           // cast iron, Emergency Shutter only
    static let ironEdge = Color(hex: 0x2B2C31)
    static let nowSilver = Color(hex: 0xE4E6EA)      // the Now-Line hair

    // Active 6 a.m. missions: strictly dark-adapted
    static let candle = Color(hex: 0xE69038)
    static let ivory = Color(hex: 0xDDD2C0)
    static let ember = Color(hex: 0xC8472A)

    // Difficulty fire: warm gold → deep amber → vermilion-gold
    static let gold = Color(hex: 0xF3C25C)
    static let deepAmber = Color(hex: 0xE0892E)
    static let vermilionGold = Color(hex: 0xD9622C)

    // Blackbody ramp for the Thermal Capacitor (§7.6)
    static let blackbody: [UInt32] = [0x000000, 0x5A1408, 0xC8472A, 0xF0A442, 0xFFF1CC]

    // Circadian wash stops across the 24 h floor (§3)
    static let washInk = SIMD3<Float>(0.035, 0.040, 0.090)     // 00:00–04:30
    static let washEmber = SIMD3<Float>(0.160, 0.065, 0.020)   // 05:30–07:30
    static let washSlate = SIMD3<Float>(0.050, 0.058, 0.066)   // midday
    static let washCopper = SIMD3<Float>(0.120, 0.060, 0.035)  // dusk

    static func fire(_ difficulty: Difficulty) -> Color {
        switch difficulty {
        case .easy: gold
        case .normal: deepAmber
        case .hard: vermilionGold
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Typography is never a UI label: it is either light focused onto stone
/// (`projected`) or cut into obsidian/titanium (`engraved`).
enum CausticType {
    /// Leica-rangefinder style readout numerals.
    static func readout(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    /// Micro-engraved capitals.
    static func engraved(_ size: CGFloat) -> Font {
        .system(size: size, weight: .semibold, design: .default).width(.expanded)
    }
}

extension View {
    /// Light focused onto matte stone: a sharp core plus a warm chromatic bloom.
    func projectedLight(_ color: Color = CausticPalette.amber, bloom: CGFloat = 6) -> some View {
        self.foregroundStyle(color)
            .shadow(color: color.opacity(0.55), radius: bloom * 0.35)
            .shadow(color: color.opacity(0.28), radius: bloom)
    }

    /// Cut into stone: a dark groove with a hairline highlight on its lower lip.
    func engravedCut(_ color: Color = CausticPalette.brass, lit: Double = 0.35) -> some View {
        self.foregroundStyle(color)
            .shadow(color: .black.opacity(0.9), radius: 0, x: 0, y: -0.6)
            .shadow(color: CausticPalette.brassLit.opacity(lit), radius: 0, x: 0, y: 0.6)
    }
}
