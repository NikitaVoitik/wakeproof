import SwiftUI

/// The patch Erase cuts out of the sheet: exactly what was there. Its outline follows the alarm's own
/// impression (its recorded contact radius, stretched along its recorded skid) joined to the face's
/// own engraving where it actually stood (the date and time, the label, the full recurrence, as
/// many lines as the face had); inside it the sheet's graduations bend into the same whorl the
/// shader draws around that contact and run on as straight rules at the sheet's own phase. The
/// vacancy it leaves is the same outline, showing the next ruled pleat through the cut.
struct FoilPatchGeometry: Equatable {
    /// The contact radius and the skid, in screen points at rest (as `FoilSheet.frame` presses them).
    var radius: CGFloat
    var skid: CGVector
    /// Points between graduations (10 minutes at the resting scale) and the offset of the first rule
    /// below the contact's centre, so the patch's rules continue the sheet's.
    var spacing: CGFloat
    var phase: CGFloat
    /// The face's three engraved lines, as the face showed them.
    var dateLine: String
    var label: String
    var recurrence: String
    /// The engraving's block relative to the contact (the face's measured frame, padding included).
    var text: CGRect

    /// The face's text block when it was not measured (an erase from the accessibility action):
    /// beside the impression, where the inscription used to stand.
    static func defaultText(radius: CGFloat) -> CGRect {
        CGRect(x: radius * 1.6 + 10, y: -46, width: 250, height: 92)
    }

    static func of(_ c: AlarmConfig, layout: FoilLayout, now: Date = Date(), text: CGRect? = nil) -> FoilPatchGeometry {
        let print = c.touchPrint
        let radius = CGFloat(min(max((print?.meanRadius ?? 20) * 0.85, 13), 30))
        let skid = print.map { CGVector(dx: $0.skid.dx * layout.size.width * 3, dy: $0.skid.dy * layout.size.height * 3) } ?? .zero
        let ppm = CGFloat(layout.pointsPerMinute)
        let minute = Double(c.hour * 60 + c.minute)
        let next = (minute / 10).rounded(.up) * 10
        let date = (WakePlanner.nextOccurrence(of: c, after: now) ?? now).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return FoilPatchGeometry(radius: radius, skid: skid, spacing: ppm * 10, phase: CGFloat(next - minute) * ppm,
                                 dateLine: "\(date) · \(c.timeText)", label: c.label, recurrence: FoilText.schedule(c, now: now),
                                 text: text ?? defaultText(radius: radius))
    }

    var skidLength: CGFloat { hypot(skid.dx, skid.dy) }
    var direction: CGVector { skidLength > 0.5 ? CGVector(dx: skid.dx / skidLength, dy: skid.dy / skidLength) : CGVector(dx: 1, dy: 0) }
    /// The impression's semi-axes (along the skid, across it), as the shader's `dentR2`.
    var along: CGFloat { radius + skidLength * 0.6 }
    var across: CGFloat { radius }
    /// The whorl's centre, shifted along the skid as in the shader.
    var whorlOffset: CGVector { CGVector(dx: direction.dx * skidLength * 0.35, dy: direction.dy * skidLength * 0.35) }

    /// The impression's reach around the contact (relative to it).
    private var reach: CGRect {
        let r = along * 1.18
        return CGRect(x: whorlOffset.dx - r, y: whorlOffset.dy - r, width: r * 2, height: r * 2)
    }
    /// Everything the cut takes, relative to the contact.
    private var bounds: CGRect { reach.union(text).insetBy(dx: -3, dy: -3) }

    var size: CGSize { bounds.size }
    /// The contact's centre inside the patch.
    var contact: CGPoint { CGPoint(x: -bounds.minX, y: -bounds.minY) }
    /// The engraving's block inside the patch.
    var textFrame: CGRect { text.offsetBy(dx: contact.x, dy: contact.y) }

    /// Where the patch's centre goes so its contact sits on `point` (the impression it was cut from).
    func center(contactAt point: CGPoint) -> CGPoint {
        CGPoint(x: point.x + size.width / 2 - contact.x, y: point.y + size.height / 2 - contact.y)
    }

    /// The screen heights of the patch's straight rules with its contact at `contactY` and the rules
    /// slipped by `slip` (0 seated): seated, these are exactly the sheet's ten-minute rules.
    func ruleYs(contactY: CGFloat, slip: CGFloat = 0) -> [CGFloat] {
        let top = contactY - contact.y
        var y = contactY + phase + slip * spacing * 0.5
        while y - spacing > top { y -= spacing }
        var out: [CGFloat] = []
        while y < top + size.height { if y >= top { out.append(y) }; y += spacing }
        return out
    }

    /// The cut line: the impression's reach (rotated along the skid), the engraving's block, and the
    /// strip of foil joining them, one piece.
    var outline: Path {
        let c = contact
        let angle = atan2(direction.dy, direction.dx)
        let ellipse = Path(ellipseIn: CGRect(x: -along * 1.18, y: -across * 1.18, width: along * 2.36, height: across * 2.36))
            .applying(CGAffineTransform(rotationAngle: angle))
            .applying(CGAffineTransform(translationX: c.x + whorlOffset.dx, y: c.y + whorlOffset.dy))
        let block = Path(roundedRect: textFrame, cornerRadius: 4)
        // The bridge: from the contact to the nearest point of the block, as wide as the impression.
        let t = textFrame
        let near = CGPoint(x: min(max(c.x, t.minX + 8), t.maxX - 8), y: min(max(c.y, t.minY + 8), t.maxY - 8))
        let w = max(across * 2.2, 18)
        let dx = near.x - c.x, dy = near.y - c.y
        let len = max(hypot(dx, dy), 0.001)
        let n = CGPoint(x: -dy / len * w / 2, y: dx / len * w / 2)
        let bridge = Path { p in
            p.move(to: CGPoint(x: c.x + n.x, y: c.y + n.y)); p.addLine(to: CGPoint(x: near.x + n.x, y: near.y + n.y))
            p.addLine(to: CGPoint(x: near.x - n.x, y: near.y - n.y)); p.addLine(to: CGPoint(x: c.x - n.x, y: c.y - n.y))
            p.closeSubpath()
        }
        return ellipse.union(block).union(bridge)
    }
}

/// The patch's outline as a shape (for masking the lettering to the cut).
private struct FoilPatchShape: Shape {
    let geometry: FoilPatchGeometry
    func path(in rect: CGRect) -> Path { geometry.outline }
}

struct FoilPatch: View {
    let geometry: FoilPatchGeometry
    /// The vacancy left in the sheet (the next ruled pleat showing through the cut) rather than the piece.
    var negative = false
    /// 0 seated (its lines register with the sheet's) … 1 loose (the rules slipped half a spacing).
    var slip: CGFloat = 0

    var body: some View {
        let g = geometry
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                let outline = g.outline
                if negative {
                    // The next pleat down, seen through the cut: the same foil a step darker and
                    // translucent, so whatever is pressed there (a coincident alarm) still shows.
                    ctx.fill(outline, with: .color(Color(red: 0.10, green: 0.08, blue: 0.14).opacity(0.55)))
                } else {
                    ctx.fill(outline, with: .linearGradient(Gradient(colors: [Color(red: 0.31, green: 0.27, blue: 0.37), FoilInk.violet]),
                                                           startPoint: .zero, endPoint: CGPoint(x: 0, y: g.size.height)))
                }
                var inner = ctx
                inner.clip(to: outline)
                let line = negative ? FoilInk.bone.opacity(0.16) : FoilInk.bone.opacity(0.42)
                let lit = negative ? Color.black.opacity(0.35) : Color.black.opacity(0.45)
                if !negative {
                    // The whorl: rings where sqrt(r2)·radius is a whole number of spacings, exactly as the shader buckles the rules.
                    let c = CGPoint(x: g.contact.x + g.whorlOffset.dx, y: g.contact.y + g.whorlOffset.dy)
                    let angle = atan2(g.direction.dy, g.direction.dx)
                    let rings = max(Int(g.radius * 1.15 / g.spacing), 1)
                    var whorl = Path()
                    for n in 1...rings {
                        let k = CGFloat(n) * g.spacing / g.radius
                        whorl.addPath(Path(ellipseIn: CGRect(x: -g.along * k, y: -g.across * k, width: g.along * k * 2, height: g.across * k * 2))
                            .applying(CGAffineTransform(rotationAngle: angle))
                            .applying(CGAffineTransform(translationX: c.x, y: c.y)))
                    }
                    inner.stroke(whorl, with: .color(line), lineWidth: 0.8)
                    inner.stroke(whorl.offsetBy(dx: 0, dy: 0.7), with: .color(lit), lineWidth: 0.5)
                    // Beyond the whorl, the straight rules.
                    let outerK = CGFloat(rings) * g.spacing / g.radius
                    let reach = Path(ellipseIn: CGRect(x: -g.along * outerK, y: -g.across * outerK, width: g.along * outerK * 2, height: g.across * outerK * 2))
                        .applying(CGAffineTransform(rotationAngle: angle))
                        .applying(CGAffineTransform(translationX: c.x, y: c.y))
                    var outside = Path(CGRect(origin: .zero, size: g.size))
                    outside.addPath(reach)
                    inner.clip(to: outside, style: FillStyle(eoFill: true))
                }
                // The rules at the sheet's phase (slipped while loose; the next pleat's own rules in the vacancy).
                var lines = Path()
                for y in g.ruleYs(contactY: g.contact.y, slip: slip) {
                    lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: g.size.width, y: y))
                }
                inner.stroke(lines, with: .color(line.opacity(negative ? 1 : 0.6)), lineWidth: 0.6)
                if negative {
                    // The contact shadow cast by the cut's upper wall onto the pleat below, and the thin
                    // lit edge of its lower wall.
                    var shade = ctx
                    shade.clip(to: outline)
                    shade.addFilter(.blur(radius: 5))
                    shade.stroke(outline.offsetBy(dx: 0, dy: 4), with: .color(.black.opacity(0.6)), lineWidth: 10)
                    var edge = ctx
                    edge.clip(to: outline)
                    edge.stroke(outline.offsetBy(dx: 0, dy: -1), with: .color(FoilInk.bone.opacity(0.5)), lineWidth: 0.9)
                } else {
                    ctx.stroke(outline, with: .color(FoilInk.bone.opacity(0.35)), lineWidth: 0.7)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            if !negative {
                // The engraving as the face carried it, at the same place, the same faces and sizes.
                VStack(alignment: .leading, spacing: 3) {
                    Text(g.dateLine).font(.foilMono(26, .light)).engraved().fixedSize()
                    if !g.label.isEmpty {
                        Text(g.label).font(.foil(19, .regular)).engraved(FoilInk.amber)
                            .padding(.vertical, 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text(g.recurrence).font(.foil(13)).engraved(FoilInk.boneDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(width: g.textFrame.width, height: g.textFrame.height, alignment: .topLeading)
                // Masked by the cut in the text's own coordinates, then moved to its place (a mask
                // after the offset would sit at the text's unmoved frame and cut the lettering away).
                .mask(alignment: .topLeading) {
                    FoilPatchShape(geometry: g).fill()
                        .frame(width: g.size.width, height: g.size.height)
                        .offset(x: -g.textFrame.minX, y: -g.textFrame.minY)
                }
                .offset(x: g.textFrame.minX, y: g.textFrame.minY)
            }
        }
        .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// The perforation Erase pulls through: one crossing decides both what is drawn (the patch comes
/// away) and what happens on release (the alarm is erased). The crossing is the impression itself
/// passing the perforated line.
enum FoilPerforation {
    static func crossed(contactY: CGFloat, lineY: CGFloat) -> Bool { contactY > lineY }
}
