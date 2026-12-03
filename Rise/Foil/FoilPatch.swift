import SwiftUI

/// The patch Erase cuts out of the sheet: exactly what was there. Its outline follows the alarm's own
/// impression (its recorded contact radius, stretched along its recorded skid) joined to its
/// inscription; inside it the sheet's graduations bend into the same whorl the shader draws around
/// that contact and run on as straight rules at the sheet's own phase; and the inscription is the
/// alarm's time and name as engraved. The void it leaves is the same outline and the same lines,
/// reversed.
struct FoilPatchGeometry: Equatable {
    /// The contact radius and the skid, in screen points at rest (as `FoilSheet.frame` presses them).
    var radius: CGFloat
    var skid: CGVector
    /// Points between graduations (10 minutes at the resting scale) and the offset of the first rule
    /// below the contact's centre, so the patch's rules continue the sheet's.
    var spacing: CGFloat
    var phase: CGFloat
    var time: String
    var label: String

    static func of(_ c: AlarmConfig, layout: FoilLayout) -> FoilPatchGeometry {
        let print = c.touchPrint
        let radius = CGFloat(min(max((print?.meanRadius ?? 20) * 0.85, 13), 30))
        let skid = print.map { CGVector(dx: $0.skid.dx * layout.size.width * 3, dy: $0.skid.dy * layout.size.height * 3) } ?? .zero
        let ppm = CGFloat(layout.pointsPerMinute)
        let minute = Double(c.hour * 60 + c.minute)
        let next = (minute / 10).rounded(.up) * 10
        return FoilPatchGeometry(radius: radius, skid: skid, spacing: ppm * 10, phase: CGFloat(next - minute) * ppm,
                                 time: c.timeText, label: c.displayLabel)
    }

    var skidLength: CGFloat { hypot(skid.dx, skid.dy) }
    var direction: CGVector { skidLength > 0.5 ? CGVector(dx: skid.dx / skidLength, dy: skid.dy / skidLength) : CGVector(dx: 1, dy: 0) }
    /// The impression's semi-axes (along the skid, across it), as the shader's `dentR2`.
    var along: CGFloat { radius + skidLength * 0.6 }
    var across: CGFloat { radius }
    /// The whorl's centre, shifted along the skid as in the shader.
    var whorlOffset: CGVector { CGVector(dx: direction.dx * skidLength * 0.35, dy: direction.dy * skidLength * 0.35) }

    /// The patch's size: the impression's reach plus the inscription beside it.
    var size: CGSize { CGSize(width: along * 2.4 + 18 + CGFloat(time.count + label.count) * 7.2 + 20, height: max(across * 2.4, 46)) }
    /// The contact's centre inside the patch.
    var contact: CGPoint { CGPoint(x: along * 1.2 + 4, y: size.height / 2) }

    /// The cut line: the impression's reach (rotated along the skid) joined to the inscription's strip,
    /// with a slight tear wherever the two meet.
    var outline: Path {
        let c = contact
        let angle = atan2(direction.dy, direction.dx)
        let ellipse = Path(ellipseIn: CGRect(x: -along * 1.18, y: -across * 1.18, width: along * 2.36, height: across * 2.36))
            .applying(CGAffineTransform(rotationAngle: angle))
            .applying(CGAffineTransform(translationX: c.x + whorlOffset.dx, y: c.y + whorlOffset.dy))
        let strip = Path(roundedRect: CGRect(x: c.x, y: c.y - 15, width: size.width - c.x - 2, height: 30), cornerRadius: 3)
        return ellipse.union(strip)
    }
}

struct FoilPatch: View {
    let geometry: FoilPatchGeometry
    /// The void left in the sheet (the same lines, as grooves into the dark) rather than the piece.
    var negative = false
    /// 0 seated (its lines register with the sheet's) … 1 loose (the rules slipped half a spacing).
    var slip: CGFloat = 0

    var body: some View {
        let g = geometry
        Canvas { ctx, _ in
            let outline = g.outline
            if negative {
                ctx.fill(outline, with: .color(FoilInk.night))
            } else {
                ctx.fill(outline, with: .linearGradient(Gradient(colors: [Color(red: 0.31, green: 0.27, blue: 0.37), FoilInk.violet]),
                                                       startPoint: .zero, endPoint: CGPoint(x: 0, y: g.size.height)))
            }
            var inner = ctx
            inner.clip(to: outline)
            let line = negative ? Color.black.opacity(0.85) : FoilInk.bone.opacity(0.42)
            let lit = negative ? FoilInk.bone.opacity(0.22) : Color.black.opacity(0.45)
            let c = CGPoint(x: g.contact.x + g.whorlOffset.dx, y: g.contact.y + g.whorlOffset.dy)
            let angle = atan2(g.direction.dy, g.direction.dx)
            // The whorl: rings where sqrt(r2)·radius is a whole number of spacings, exactly as the shader buckles the rules.
            let rings = max(Int((g.along * 1.15 * g.radius / g.along) / g.spacing), 1)
            var whorl = Path()
            for n in 1...rings {
                let k = CGFloat(n) * g.spacing / g.radius
                let e = Path(ellipseIn: CGRect(x: -g.along * k, y: -g.across * k, width: g.along * k * 2, height: g.across * k * 2))
                    .applying(CGAffineTransform(rotationAngle: angle))
                    .applying(CGAffineTransform(translationX: c.x, y: c.y))
                whorl.addPath(e)
            }
            inner.stroke(whorl, with: .color(line), lineWidth: 0.8)
            inner.stroke(whorl.offsetBy(dx: 0, dy: 0.7), with: .color(lit), lineWidth: 0.5)
            // Beyond the whorl, the straight rules at the sheet's phase (slipped while loose).
            let outerK = CGFloat(rings) * g.spacing / g.radius
            let reach = Path(ellipseIn: CGRect(x: -g.along * outerK, y: -g.across * outerK, width: g.along * outerK * 2, height: g.across * outerK * 2))
                .applying(CGAffineTransform(rotationAngle: angle))
                .applying(CGAffineTransform(translationX: c.x, y: c.y))
            var rules = inner
            var outside = Path(CGRect(origin: .zero, size: g.size))
            outside.addPath(reach)
            rules.clip(to: outside, style: FillStyle(eoFill: true))
            var y = g.contact.y + g.phase + slip * g.spacing * 0.5
            while y > 0 { y -= g.spacing }
            var lines = Path()
            while y < g.size.height {
                lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: g.size.width, y: y))
                y += g.spacing
            }
            rules.stroke(lines, with: .color(line.opacity(0.6)), lineWidth: 0.6)
            // The inscription as engraved beside the impression.
            if !negative {
                let text = Text("\(Text(g.time).font(.foilMono(13, .semibold)))  \(Text(g.label).font(.foil(12, .medium)))")
                    .foregroundStyle(FoilInk.bone)
                inner.draw(text, at: CGPoint(x: g.contact.x + g.along * 1.2 + 8, y: g.contact.y), anchor: .leading)
            }
            ctx.stroke(outline, with: .color(negative ? FoilInk.bone.opacity(0.3) : FoilInk.bone.opacity(0.35)), lineWidth: negative ? 1.1 : 0.7)
        }
        .frame(width: g.size.width, height: g.size.height)
        .accessibilityHidden(true)
    }
}
