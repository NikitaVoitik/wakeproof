import SwiftUI

// MARK: - The light behind the glass

/// A warm light seen through the glass. Its warmth and where its brightest point
/// sits follow the alarm time: slate-amber before dawn, hearth amber at seven,
/// honey-gold late morning. Computed once; it never changes by itself.
struct DawnLight: Equatable {
    var deep: SIMD3<Double>
    var core: SIMD3<Double>
    var glow: SIMD3<Double>
    var sky: SIMD3<Double>
    /// Horizontal position of the brightest point, 0 ... 1.
    var sun: Double = 0.55

    private static func rgb(_ hex: UInt32) -> SIMD3<Double> {
        SIMD3(Double((hex >> 16) & 0xFF), Double((hex >> 8) & 0xFF), Double(hex & 0xFF)) / 255
    }

    private static let stops: [(minute: Double, light: DawnLight)] = [
        (240, DawnLight(deep: rgb(0x1A1620), core: rgb(0x6A3220), glow: rgb(0xB0602E), sky: rgb(0x2A2430))),
        (345, DawnLight(deep: rgb(0x34160E), core: rgb(0xB8441A), glow: rgb(0xE98A4A), sky: rgb(0x47262A))),
        (420, DawnLight(deep: rgb(0x8C2D0F), core: rgb(0xD9531E), glow: rgb(0xF5A66B), sky: rgb(0xB0441A))),
        (510, DawnLight(deep: rgb(0x9C4210), core: rgb(0xE4762A), glow: rgb(0xF8C57A), sky: rgb(0xC86222))),
        (660, DawnLight(deep: rgb(0xA4561A), core: rgb(0xE99A3A), glow: rgb(0xFBDDA0), sky: rgb(0xD48A38))),
    ]

    /// The light for an alarm at `minutes` past midnight.
    static func at(minutes: Int) -> DawnLight {
        // Evenings count as "night before": map 18:00 ... 04:00 onto the first stop.
        let m = Double(minutes < 240 || minutes > 18 * 60 ? 240 : minutes)
        let s = stops
        var light: DawnLight
        if m <= s[0].minute {
            light = s[0].light
        } else if m >= s[s.count - 1].minute {
            light = s[s.count - 1].light
        } else {
            let i = s.firstIndex { $0.minute > m }! - 1
            let t = (m - s[i].minute) / (s[i + 1].minute - s[i].minute)
            light = s[i].light.mixed(with: s[i + 1].light, t)
        }
        // The sun rises left to right through the morning.
        light.sun = min(max((m - 240) / 420, 0), 1) * 0.7 + 0.15
        return light
    }

    /// Cleared: low, velvety dawn sage.
    static let clarity = DawnLight(deep: rgb(0x0E1A14), core: rgb(0x2C5C44), glow: rgb(0x6FB08C), sky: rgb(0x1A3327), sun: 0.5)
    /// Override: obsidian crimson for the emergency stop.
    static let override = DawnLight(deep: rgb(0x150707), core: rgb(0x5A1A18), glow: rgb(0xA0342E), sky: rgb(0x2A0C0C), sun: 0.5)
    /// An alarm that's off: cool mineral, no glow.
    static let resting = DawnLight(deep: rgb(0x8E8A84), core: rgb(0xA9A59E), glow: rgb(0xC4C0B8), sky: rgb(0x9D9992), sun: 0.5)
    static let restingDark = DawnLight(deep: rgb(0x1A1A1D), core: rgb(0x2A2A2E), glow: rgb(0x3A3A3F), sky: rgb(0x222226), sun: 0.5)

    func mixed(with other: DawnLight, _ t: Double) -> DawnLight {
        DawnLight(deep: deep + (other.deep - deep) * t, core: core + (other.core - core) * t,
                  glow: glow + (other.glow - glow) * t, sky: sky + (other.sky - sky) * t,
                  sun: sun + (other.sun - sun) * t)
    }

    /// The darkroom version: same hue, at a fraction of the brightness, so it
    /// never blinds dark-adapted eyes.
    func dimmed(_ k: Double) -> DawnLight {
        DawnLight(deep: deep * k, core: core * k, glow: glow * k, sky: sky * k, sun: sun)
    }

    private func color(_ v: SIMD3<Double>) -> Color { Color(red: v.x, green: v.y, blue: v.z) }

    var points: [SIMD2<Float>] {
        let s = Float(sun)
        return [[0, 0], [s, 0], [1, 0],
                [0, 0.5], [s, 0.6], [1, 0.5],
                [0, 1], [s, 1], [1, 1]]
    }

    var colors: [Color] {
        [color(deep), color(core), color(sky),
         color(core), color(glow), color(core),
         color(deep), color(core), color(deep)]
    }
}

// MARK: - Fluted band

extension EnvironmentValues {
    /// Light angle from the Home scroll position, -18 ... 18 pt. Zero elsewhere.
    @Entry var reedShift: CGFloat = 0
}

/// A band of reeded glass over a warm light.
/// - `rib`: rib width; tight ribs for a 1-minute backup cadence, wide for 5.
/// - `ribs`: how many ribs are carved before the glass goes clear (`nil`: all the way).
/// - `horizon`: ribs crowd towards the right edge ("until done").
/// - `dimmed`: how much of the band, from the left, has already rung.
struct ReedBand: View {
    var light: DawnLight
    var rib: CGFloat = 13
    var amplitude: Double = 1
    var ribs: Double? = nil
    var horizon: Double = 0
    var dimmed: CGFloat = 0
    var shift: CGFloat? = nil

    @Environment(\.reedShift) private var envShift
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MeshGradient(width: 3, height: 3, points: light.points, colors: light.colors)
            .modifier(ReedEffect(rib: rib, amplitude: amplitude, ribs: ribs ?? 400, horizon: horizon,
                                 dimmed: dimmed, shift: reduceMotion ? 0 : (shift ?? envShift)))
            .accessibilityHidden(true)
    }
}

private struct ReedEffect: ViewModifier, Animatable {
    var rib: CGFloat
    var amplitude: Double
    var ribs: Double
    var horizon: Double
    var dimmed: CGFloat
    var shift: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, Double>, AnimatablePair<Double, CGFloat>> {
        get { AnimatablePair(AnimatablePair(rib, amplitude), AnimatablePair(ribs, dimmed)) }
        set {
            rib = newValue.first.first
            amplitude = newValue.first.second
            ribs = newValue.second.first
            dimmed = newValue.second.second
        }
    }

    func body(content: Content) -> some View {
        let rib = Float(rib), amplitude = Float(amplitude), ribs = Float(ribs)
        let horizon = Float(horizon), dimmed = Float(dimmed), shift = Float(shift)
        content.visualEffect { view, proxy in
            view.layerEffect(
                ShaderLibrary.reedGlass(
                    .float2(proxy.size), .float(rib), .float(amplitude), .float(shift),
                    .float(ribs * rib), .float(horizon), .float(dimmed)),
                maxSampleOffset: CGSize(width: CGFloat(rib) * 1.4 + 24, height: 0))
        }
    }
}

// MARK: - Hold lens

/// A round lens of reeded glass that melts clear from the centre as `clear`
/// goes 0 → 1, the light behind turning to `tint`.
struct ReedLens: View {
    var light: DawnLight
    var tint: Color
    var clear: Double
    var rib: CGFloat = 14
    var amplitude: Double = 1

    var body: some View {
        MeshGradient(width: 3, height: 3, points: light.points, colors: light.colors)
            .modifier(RadialReedEffect(rib: rib, amplitude: amplitude, clear: clear, tint: tint))
            .clipShape(.circle)
            .accessibilityHidden(true)
    }
}

private struct RadialReedEffect: ViewModifier, Animatable {
    var rib: CGFloat
    var amplitude: Double
    var clear: Double
    var tint: Color

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(amplitude, clear) }
        set { amplitude = newValue.first; clear = newValue.second }
    }

    func body(content: Content) -> some View {
        let rib = Float(rib), amplitude = Float(amplitude), clear = Float(clear), tint = tint
        content.visualEffect { view, proxy in
            view.layerEffect(
                ShaderLibrary.radialReedGlass(.float2(proxy.size), .float(rib), .float(amplitude), .float(clear), .color(tint)),
                maxSampleOffset: CGSize(width: CGFloat(rib) * 1.4 + 24, height: 0))
        }
    }
}

// MARK: - Alarm → glass

extension AlarmConfig {
    /// Rib width from the backup cadence: relentless ribs for every minute,
    /// wide calm flutes for every five.
    var reedRib: CGFloat {
        switch backupIntervalMinutes {
        case ...1: 9
        case 2: 13
        case 3: 17
        case 4: 20
        default: 22
        }
    }

    /// Ribs carved before the glass goes clear: one per backup, or all the way.
    var reedRibs: Double? {
        backupsUntilDone ? nil : Double(backupCount)
    }

    var reedHorizon: Double { backupsUntilDone ? 1.6 : 0 }

    var dawn: DawnLight { DawnLight.at(minutes: hour * 60 + minute) }

    /// The band for this alarm as printed on Home and in the editor.
    func band(dark: Bool, amplitude: Double = 1) -> ReedBand {
        ReedBand(light: enabled ? dawn : (dark ? .restingDark : .resting), rib: reedRib,
                 amplitude: enabled ? amplitude : 0.25, ribs: reedRibs, horizon: reedHorizon)
    }
}
