import SwiftUI
import UIKit

/// The patch Erase cuts out of the sheet: exactly what was there. Its outline is the alarm's own
/// impression (its recorded contact radius, stretched along its recorded skid), a shoulder that
/// leaves that impression along the same skid and flares into the lettering, and the outline of
/// the face's engraved lines themselves (the date and time, the label, each line of the full
/// recurrence, each as long as its own ink). Inside it the sheet's graduations bend into the same
/// whorl the shader draws around that contact and run on as straight rules at the sheet's own
/// phase, softened where they cross the letters and at full register again at the cut edge. The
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
    /// The engraved lines' ink as the face actually laid them out (relative to the contact), when
    /// measured: the date and time, the label, then each wrapped line of the recurrence.
    var measured: [CGRect]? = nil

    /// The face's text block when it was not measured (an erase from the accessibility action):
    /// beside the impression, where the inscription used to stand.
    static func defaultText(radius: CGFloat) -> CGRect {
        CGRect(x: radius * 1.6 + 10, y: -46, width: 250, height: 92)
    }

    static func of(_ c: AlarmConfig, layout: FoilLayout, now: Date = Date(), text: CGRect? = nil,
                   lines: [CGRect]? = nil, strings: FoilFaceStrings? = nil) -> FoilPatchGeometry {
        let print = c.touchPrint
        let radius = CGFloat(min(max((print?.meanRadius ?? 20) * 0.85, 13), 30))
        let skid = print.map { CGVector(dx: $0.skid.dx * layout.size.width * 3, dy: $0.skid.dy * layout.size.height * 3) } ?? .zero
        let ppm = CGFloat(layout.pointsPerMinute)
        let minute = Double(c.hour * 60 + c.minute)
        let next = (minute / 10).rounded(.up) * 10
        let date = (WakePlanner.nextOccurrence(of: c, after: now) ?? now).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return FoilPatchGeometry(radius: radius, skid: skid, spacing: ppm * 10, phase: CGFloat(next - minute) * ppm,
                                 dateLine: strings?.dateLine ?? "\(date) · \(c.timeText)", label: strings?.label ?? c.label,
                                 recurrence: strings?.recurrence ?? FoilText.schedule(c, now: now),
                                 text: text ?? defaultText(radius: radius), measured: lines.flatMap { $0.isEmpty ? nil : $0 })
    }

    var skidLength: CGFloat { hypot(skid.dx, skid.dy) }
    var direction: CGVector { skidLength > 0.5 ? CGVector(dx: skid.dx / skidLength, dy: skid.dy / skidLength) : CGVector(dx: 1, dy: 0) }
    /// The impression's semi-axes (along the skid, across it), as the shader's `dentR2`.
    var along: CGFloat { radius + skidLength * 0.6 }
    var across: CGFloat { radius }
    /// The whorl's centre, shifted along the skid as in the shader.
    var whorlOffset: CGVector { CGVector(dx: direction.dx * skidLength * 0.35, dy: direction.dy * skidLength * 0.35) }

    // MARK: The engraving's own lines

    /// The faces the face engraves its three lines in (as `FoilMakeOverlay.face` sets them).
    static let dateFont = UIFont.monospacedDigitSystemFont(ofSize: 26, weight: .light)
    static let labelFont = UIFont.systemFont(ofSize: 19, weight: .regular)
    static let recurrenceFont = UIFont.systemFont(ofSize: 13, weight: .medium)
    /// How far the cut stands off the lettering, along and across a line.
    static let margin = CGSize(width: 7, height: 4)

    private static func width(_ s: String, _ font: UIFont) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Each wrapped line's ink in a block of text laid out at `frame`'s width (TextKit, the same
    /// font and width the face's Text wraps at), placed in that frame.
    static func wrappedLines(_ string: String, font: UIFont, in frame: CGRect) -> [CGRect] {
        guard !string.isEmpty, frame.width > 1 else { return [] }
        let storage = NSTextStorage(string: string, attributes: [.font: font])
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: frame.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        var out: [CGRect] = []
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { _, used, _, glyphs, _ in
            // The ink of the line: its used width without the trailing space it broke on.
            let chars = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let text = (string as NSString).substring(with: chars).trimmingCharacters(in: .whitespaces)
            let w = min(ceil((text as NSString).size(withAttributes: [.font: font]).width), ceil(used.width))
            out.append(CGRect(x: frame.minX, y: frame.minY + used.minY, width: max(w, 1), height: ceil(used.height)))
        }
        return out
    }

    /// The ink extent of each engraved line (date and time, label, then each wrapped line of the
    /// recurrence), relative to the contact: as the face measured them, else the same stack,
    /// paddings and wrap width as the face.
    var lines: [CGRect] {
        if let measured { return measured }
        let x = text.minX + 10
        let avail = max(text.width - 20, 40)
        var top = text.minY + 6
        var out: [CGRect] = []
        let dateH = ceil(Self.dateFont.lineHeight)
        out.append(CGRect(x: x, y: top, width: min(Self.width(dateLine, Self.dateFont), avail), height: dateH))
        top += dateH + 3
        if !label.isEmpty {
            let h = ceil(Self.labelFont.lineHeight)
            out.append(CGRect(x: x, y: top + 3, width: min(Self.width(label, Self.labelFont), avail), height: h))
            top += h + 6 + 3
        }
        if !recurrence.isEmpty {
            // Every wrapped line at its own laid-out width (no estimate for the last one).
            out += Self.wrappedLines(recurrence, font: Self.recurrenceFont,
                                     in: CGRect(x: x, y: top, width: avail, height: .greatestFiniteMagnitude))
        }
        return out
    }

    /// Each line's own piece of the cut: its ink with the cut's margin.
    private var lineCuts: [CGRect] { lines.map { $0.insetBy(dx: -Self.margin.width, dy: -Self.margin.height) } }

    // MARK: The shoulder

    /// The line the shoulder runs into (the one whose cut lies nearest the impression), the point it
    /// enters by and the direction it enters in.
    private var shoulderTarget: (rect: CGRect, point: CGPoint, enter: CGVector)? {
        let s = CGPoint(x: whorlOffset.dx, y: whorlOffset.dy)
        var best: (rect: CGRect, point: CGPoint, enter: CGVector, d: CGFloat)?
        for r in lineCuts {
            let inset = min(r.width / 2, 24)
            let enter: CGVector
            let q: CGPoint
            if s.y >= r.maxY || s.y <= r.minY {
                // Below or above the line: in through its long edge.
                enter = CGVector(dx: 0, dy: s.y >= r.maxY ? -1 : 1)
                q = CGPoint(x: min(max(s.x, r.minX + inset), r.maxX - inset), y: s.y >= r.maxY ? r.maxY : r.minY)
            } else {
                // Beside it: in through its end.
                enter = CGVector(dx: s.x <= r.minX ? 1 : -1, dy: 0)
                q = CGPoint(x: s.x <= r.minX ? r.minX : r.maxX, y: min(max(s.y, r.minY + 4), r.maxY - 4))
            }
            let d = hypot(q.x - s.x, q.y - s.y)
            if best == nil || d < best!.d { best = (r, q, enter, d) }
        }
        return best.map { ($0.rect, $0.point, $0.enter) }
    }

    private var spineControls: (CGPoint, CGPoint, CGPoint, CGPoint)? {
        guard let target = shoulderTarget else { return nil }
        let s = CGPoint(x: whorlOffset.dx, y: whorlOffset.dy)
        let t = target.point
        let len = hypot(t.x - s.x, t.y - s.y)
        guard len > across * 1.18 else { return nil }   // the lettering already touches the impression
        let to = CGVector(dx: (t.x - s.x) / len, dy: (t.y - s.y) / len)
        var d = direction
        if d.dx * to.dx + d.dy * to.dy < 0 { d = CGVector(dx: -d.dx, dy: -d.dy) }
        if skidLength <= 0.5 { d = to }
        // Mostly the skid, leaning a little toward the line so the curve never doubles back.
        var tan = CGVector(dx: d.dx * 0.75 + to.dx * 0.25, dy: d.dy * 0.75 + to.dy * 0.25)
        let tl = max(hypot(tan.dx, tan.dy), 0.001)
        tan = CGVector(dx: tan.dx / tl, dy: tan.dy / tl)
        let end = CGPoint(x: t.x + target.enter.dx * 6, y: t.y + target.enter.dy * 6)
        return (s, CGPoint(x: s.x + tan.dx * len * 0.5, y: s.y + tan.dy * len * 0.5),
                CGPoint(x: t.x - target.enter.dx * len * 0.45, y: t.y - target.enter.dy * len * 0.45), end)
    }

    /// The shoulder's spine (relative to the contact), t 0 at the impression … 1 into its line. It
    /// leaves along the impression's own skid (whichever way faces the lettering) and turns to meet
    /// the line square to its edge. Nil when the lettering already touches the impression.
    func shoulderSpine(_ t: CGFloat) -> CGPoint? {
        guard let b = spineControls else { return nil }
        let u = 1 - t
        let x = u * u * u * b.0.x + 3 * u * u * t * b.1.x + 3 * u * t * t * b.2.x + t * t * t * b.3.x
        let y = u * u * u * b.0.y + 3 * u * u * t * b.1.y + 3 * u * t * t * b.2.y + t * t * t * b.3.y
        return CGPoint(x: x, y: y)
    }

    /// The shoulder's half-width at `t`: the impression's own width, flaring into its line.
    func shoulderHalfWidth(_ t: CGFloat) -> CGFloat {
        let w0 = across * 0.95
        let lineHalf = (shoulderTarget?.rect.width ?? 0) / 2
        let w1 = max(min(lineHalf - 2, 72), w0 + 8)
        return w0 + (w1 - w0) * pow(t, 2.4)
    }

    private var shoulder: Path? {
        guard spineControls != nil else { return nil }
        let steps = 28
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            guard let p = shoulderSpine(t), let a = shoulderSpine(max(t - 0.01, 0)), let b = shoulderSpine(min(t + 0.01, 1)) else { return nil }
            let dl = max(hypot(b.x - a.x, b.y - a.y), 0.0001)
            let n = CGVector(dx: -(b.y - a.y) / dl, dy: (b.x - a.x) / dl)
            let w = shoulderHalfWidth(t)
            left.append(CGPoint(x: p.x + n.dx * w, y: p.y + n.dy * w))
            right.append(CGPoint(x: p.x - n.dx * w, y: p.y - n.dy * w))
        }
        return Path { p in
            p.addLines(left + right.reversed())
            p.closeSubpath()
        }
    }

    /// The cut relative to the contact: the impression stretched along its skid, the shoulder
    /// flaring from it, and the outline of the engraved lines themselves.
    /// The radius of the fillet where the shoulder leaves the impression.
    static let fillet: CGFloat = 7

    /// The impression and its shoulder as one piece: their union closed by a round fillet, so the
    /// shoulder grows out of the oval without a kink.
    var impressionAndShoulder: Path { impressionAndShoulder(filleted: true) }

    func impressionAndShoulder(filleted: Bool) -> Path {
        let angle = atan2(direction.dy, direction.dx)
        let oval = Path(ellipseIn: CGRect(x: -along * 1.18, y: -across * 1.18, width: along * 2.36, height: across * 2.36))
            .applying(CGAffineTransform(rotationAngle: angle))
            .applying(CGAffineTransform(translationX: whorlOffset.dx, y: whorlOffset.dy))
        guard let shoulder else { return oval }
        let joined = oval.union(shoulder)
        guard filleted else { return joined }
        // Closing (grow by r, then shrink by r): concave corners become arcs of radius r; convex
        // edges are unchanged.
        let r = Self.fillet
        let grown = joined.union(Path(joined.cgPath.copy(strokingWithWidth: r * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)))
        let band = Path(grown.cgPath.copy(strokingWithWidth: r * 2, lineCap: .round, lineJoin: .round, miterLimit: 1))
        return grown.subtracting(band)
    }

    private var relativeOutline: Path {
        var out = impressionAndShoulder
        let cuts = lineCuts
        for r in cuts { out = out.union(Path(roundedRect: r, cornerRadius: 6)) }
        // The lines share their left margin: one straight edge down it (no notch between rows).
        if let first = cuts.first, let last = cuts.last, cuts.count > 1, let narrow = cuts.map(\.width).min() {
            out = out.union(Path(CGRect(x: first.minX, y: first.minY + 6, width: max(narrow - 12, 1), height: max(last.maxY - first.minY - 12, 1))))
        }
        return out
    }

    /// Everything the cut takes, relative to the contact.
    private var bounds: CGRect { relativeOutline.boundingRect.insetBy(dx: -3, dy: -3) }

    var size: CGSize { bounds.size }
    /// The contact's centre inside the patch.
    var contact: CGPoint { CGPoint(x: -bounds.minX, y: -bounds.minY) }
    /// The engraving's block inside the patch.
    var textFrame: CGRect { text.offsetBy(dx: contact.x, dy: contact.y) }
    /// The engraved lines' ink inside the patch.
    var lineFrames: [CGRect] { lines.map { $0.offsetBy(dx: contact.x, dy: contact.y) } }

    /// Where the patch's centre goes so its contact sits on `point` (the impression it was cut from).
    func center(contactAt point: CGPoint) -> CGPoint {
        CGPoint(x: point.x + size.width / 2 - contact.x, y: point.y + size.height / 2 - contact.y)
    }

    /// Where the loose patch's centre stands as Undo seats it: `seat` 0 lying loose … 1 exactly over
    /// its vacancy (the patch alone is positioned; nothing beside it shifts its centre).
    static func piece(void: CGPoint, loose: CGPoint, seat: CGFloat) -> CGPoint {
        let k = min(max(seat, 0), 1)
        return CGPoint(x: loose.x + (void.x - loose.x) * k, y: loose.y + (void.y - loose.y) * k + 8 * (1 - k))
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

    /// How strongly a rule is drawn at a point of the patch: softened where it crosses the
    /// lettering, back to full before the cut edge (which stands `margin` off the ink).
    static let softRule: CGFloat = 0.28
    static let softRamp: CGFloat = 9
    func ruleWeight(at p: CGPoint) -> CGFloat {
        var w: CGFloat = 1
        for r in lineFrames where p.y >= r.minY - 1 && p.y <= r.maxY + 1 {
            let depth = min(p.x - r.minX, r.maxX - p.x)
            guard depth > 0 else { continue }
            let s = min(depth / Self.softRamp, 1)
            w = min(w, 1 - (1 - Self.softRule) * s * s * (3 - 2 * s))
        }
        return w
    }

    /// The cut line (in patch coordinates).
    var outline: Path { relativeOutline.applying(CGAffineTransform(translationX: contact.x, y: contact.y)) }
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
                let ruleColor = line.opacity(negative ? 1 : 0.6)
                let frames = negative ? [] : g.lineFrames
                for y in g.ruleYs(contactY: g.contact.y, slip: slip) {
                    var rule = Path()
                    rule.move(to: CGPoint(x: 0, y: y)); rule.addLine(to: CGPoint(x: g.size.width, y: y))
                    // Where the rule crosses a line of lettering it softens, ramping back to full
                    // register before it reaches the cut edge.
                    if let r = frames.first(where: { y >= $0.minY - 1 && y <= $0.maxY + 1 }), r.width > FoilPatchGeometry.softRamp * 2 {
                        let w = g.size.width
                        let soft = FoilPatchGeometry.softRule
                        let stops: [Gradient.Stop] = [
                            .init(color: ruleColor, location: 0),
                            .init(color: ruleColor, location: max(r.minX / w, 0)),
                            .init(color: ruleColor.opacity(soft), location: (r.minX + FoilPatchGeometry.softRamp) / w),
                            .init(color: ruleColor.opacity(soft), location: (r.maxX - FoilPatchGeometry.softRamp) / w),
                            .init(color: ruleColor, location: min(r.maxX / w, 1)),
                            .init(color: ruleColor, location: 1),
                        ]
                        inner.stroke(rule, with: .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: w, y: 0)),
                                     lineWidth: 0.6)
                    } else {
                        inner.stroke(rule, with: .color(ruleColor), lineWidth: 0.6)
                    }
                }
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
