import SwiftUI

/// Mission-instrument materials (§3 Materials). The base palette lives in
/// `CausticPalette`; these are the extra albedos the machined parts need.
/// Every one stays inside the dark-adapted 6 a.m. range: no white, no blue.
enum CausticSurfaceMaterial {
    /// Honed basalt / slate albedos.
    static let basalt = Color(hex: 0x24221F)
    static let slate = Color(hex: 0x2A2B2C)
    static let wellStone = Color(hex: 0x1B1A18)
    /// Brass albedo and its specular (warm, below parchment).
    static let brassBody = Color(hex: 0x8A7250)
    static let brassSpec = Color(hex: 0xE2C08A)
    static let brassDark = Color(hex: 0x4A3D2B)
    /// Titanium bezel.
    static let titanium = Color(hex: 0x3A3B3E)
    /// Cast iron.
    static let castIron = Color(hex: 0x2A2A2C)
    static let ironSpec = Color(hex: 0x8C8274)
    /// Obsidian glass.
    static let obsidian = Color(hex: 0x0B0B0C)
    static let glassSheen = Color(hex: 0x9A8B74)
    /// Smoked quartz.
    static let quartz = Color(hex: 0x1C1916)
    /// The top of the blackbody ramp for missions: molten gold, never white.
    static let moltenGold = Color(hex: 0xF5CC85)

    enum Kind: Float { case box = 0, ring = 1, vCapsule = 2, disc = 3, hCapsule = 4, chamfer = 5 }
    enum Surface: Float { case stone = 0, brass = 1, brushed = 2, iron = 3, glass = 4 }
}

/// One machined part rendered by the `cmPart` shader: a silhouette, a bevel
/// (raised, or a recessed well that casts the key light's shadow), a material,
/// optional knurling, and an internal emission.
struct CausticPart: View {
    var kind: CausticSurfaceMaterial.Kind = .box
    /// Corner radius (box), inner-radius fraction (ring) or chamfer (chamfer).
    var shape: CGFloat = 4
    var bevel: CGFloat = 3
    var recessed = false
    var surface: CausticSurfaceMaterial.Surface = .stone
    var base: Color = CausticSurfaceMaterial.basalt
    var tint: Color = CausticSurfaceMaterial.brassSpec
    var grain: CGFloat = 0.6
    var knurl: CGFloat = 0
    var knurlPhase: CGFloat = 0
    var seed: CGFloat = 1
    var shadow: CGFloat = 0
    var emission: CGFloat = 0
    var specular: CGFloat = 1

    var body: some View {
        Rectangle().fill(CausticPart.shader(kind: kind, shape: shape, bevel: bevel, recessed: recessed, surface: surface, base: base, tint: tint,
                                            grain: grain, knurl: knurl, knurlPhase: knurlPhase, seed: seed, shadow: shadow, emission: emission,
                                            specular: specular, rect: nil))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The shader itself (for Canvas use pass `rect`; for a shape fill pass nil = bounding rect).
    static func shader(kind: CausticSurfaceMaterial.Kind = .box, shape: CGFloat = 4, bevel: CGFloat = 3, recessed: Bool = false,
                       surface: CausticSurfaceMaterial.Surface = .stone, base: Color = CausticSurfaceMaterial.basalt, tint: Color = CausticSurfaceMaterial.brassSpec,
                       grain: CGFloat = 0.6, knurl: CGFloat = 0, knurlPhase: CGFloat = 0, seed: CGFloat = 1, shadow: CGFloat = 0,
                       emission: CGFloat = 0, specular: CGFloat = 1, rect: CGRect?) -> Shader {
        let r: Shader.Argument = rect.map { .float4($0.minX, $0.minY, $0.width, $0.height) } ?? .boundingRect
        return ShaderLibrary.cmPart(r,
                                    .float4(CGFloat(kind.rawValue), shape, bevel, recessed ? 1 : 0),
                                    .float4(CGFloat(surface.rawValue), grain, knurl, knurlPhase),
                                    .float4(seed, shadow, emission, specular),
                                    .color(base), .color(tint))
    }

    /// A flat face of a perspective solid, lit by the same key light.
    static func face(normal: SIMD3<Double>, grain: Double = 0.6, seed: Double = 1, fog: Double = 0, specular: Double = 0.2,
                     base: Color, tint: Color = CausticSurfaceMaterial.brassSpec) -> Shader {
        ShaderLibrary.cmFace(.float4(normal.x, normal.y, normal.z, grain), .float4(seed, fog, specular, 0), .color(base), .color(tint))
    }

    /// Focused caustic filaments.
    static func caustic(intensity: Double, scale: Double = 60, seed: Double = 3, sharpness: Double = 8,
                        color: Color = CausticPalette.candle, rect: CGRect?) -> Shader {
        let r: Shader.Argument = rect.map { .float4($0.minX, $0.minY, $0.width, $0.height) } ?? .boundingRect
        return ShaderLibrary.cmCaustic(r, .float4(intensity, scale, seed, sharpness), .color(color))
    }
}

/// A recessed caustic pool: light focused onto stone beneath a raised glass part.
struct CausticCausticPool: View {
    var intensity: Double
    var scale: Double = 26
    var seed: Double = 3
    var color: Color = CausticPalette.candle

    var body: some View {
        Rectangle().fill(CausticPart.caustic(intensity: intensity, scale: scale, seed: seed, color: color, rect: nil))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Text cut into a surface and filled with light or pigment: a dark groove on
/// the light side and a grazing-lit lip on the shadow side.
struct CausticEtched: ViewModifier {
    var fill: Color
    var depth: CGFloat = 0.8
    var glow: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .foregroundStyle(fill)
            .shadow(color: .black.opacity(0.95), radius: 0, x: -depth * 0.5, y: -depth)
            .shadow(color: CausticSurfaceMaterial.brassSpec.opacity(0.28), radius: 0, x: depth * 0.3, y: depth * 0.7)
            .shadow(color: fill.opacity(glow > 0 ? 0.5 : 0), radius: glow)
    }
}

extension View {
    func causticEtched(_ fill: Color, depth: CGFloat = 0.8, glow: CGFloat = 0) -> some View {
        modifier(CausticEtched(fill: fill, depth: depth, glow: glow))
    }
}

/// A faceted crystal (the finale's aligned crystals): table, crown and
/// pavilion facets each lit by the key light, edges catching rim light.
struct CausticFacetCrystal: View {
    var lit: Double          // 0 dormant smoked quartz … 1 blazing amber
    var gold = false

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let top = CGPoint(x: w / 2, y: 0), bottom = CGPoint(x: w / 2, y: h)
            let l = CGPoint(x: 0, y: h * 0.36), r = CGPoint(x: w, y: h * 0.36)
            let tl = CGPoint(x: w * 0.28, y: h * 0.12), tr = CGPoint(x: w * 0.72, y: h * 0.12)
            let c = CGPoint(x: w / 2, y: h * 0.36)
            let hot = gold ? CausticPalette.gold : CausticPalette.candle
            let facets: [([CGPoint], Double)] = [
                ([top, tl, c], 0.95), ([top, tr, c], 0.55), ([tl, l, c], 0.8), ([tr, r, c], 0.35),
                ([l, bottom, c], 0.6), ([r, bottom, c], 0.22),
            ]
            for (pts, light) in facets {
                var p = Path(); p.addLines(pts); p.closeSubpath()
                let dormant = Color(hex: 0x2A2723).opacity(0.5 + 0.5 * light)
                ctx.fill(p, with: .color(dormant))
                ctx.fill(p, with: .color(hot.opacity(lit * (0.35 + 0.6 * light))))
            }
            var outline = Path(); outline.addLines([top, tr, r, bottom, l, tl]); outline.closeSubpath()
            ctx.stroke(outline, with: .color(CausticSurfaceMaterial.brassSpec.opacity(0.35 + 0.4 * lit)), lineWidth: 0.8)
            var girdle = Path(); girdle.move(to: l); girdle.addLine(to: r)
            ctx.stroke(girdle, with: .color(CausticPalette.ivory.opacity(0.25 + 0.45 * lit)), lineWidth: 0.6)
            var table = Path(); table.move(to: tl); table.addLine(to: tr)
            ctx.stroke(table, with: .color(CausticPalette.ivory.opacity(0.3 + 0.5 * lit)), lineWidth: 0.7)
        }
        .shadow(color: (gold ? CausticPalette.gold : CausticPalette.candle).opacity(0.7 * lit), radius: 8 * lit)
        .accessibilityHidden(true)
    }
}
