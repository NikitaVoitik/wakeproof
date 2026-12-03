import SwiftUI

/// Everything drawn on or through the stone. Pure drawing: given the layout and
/// the cuts it produces one frame, so the slab is static until something moves.
enum SlabPainter {
    static let stone = Color(red: 0.052, green: 0.052, blue: 0.060)
    static let crossbar = Color(red: 0.085, green: 0.085, blue: 0.095)
    static let engraving = Color(red: 0.30, green: 0.295, blue: 0.32)
    static let engravingLit = Color(red: 0.62, green: 0.60, blue: 0.58)
    static let ember = Color(red: 1.0, green: 0.42, blue: 0.16)
    static let wire = Color(red: 1.0, green: 0.92, blue: 0.80)

    // MARK: Holes (drawn with .destinationOut into the stone)

    static func holes(_ ctx: inout GraphicsContext, layout: SlabLayout, cuts: [Cut], draft: Cut?) {
        ctx.blendMode = .destinationOut
        for cut in cuts + (draft.map { [$0] } ?? []) {
            let isDraft = cut.id == draft?.id
            if cut.open || isDraft {
                for r in cut.rects(layout) {
                    ctx.fill(cut.shape == .borehole ? Path(ellipseIn: r) : Path(roundedRect: r, cornerRadius: r.height / 2), with: .color(.black))
                }
                fractures(&ctx, cut: cut, layout: layout)
                tripwire(&ctx, cut: cut, layout: layout)
            }
            if cut.open || isDraft, cut.shape != .borehole {
                // The time is cut clean through: the sky shows in the numerals.
                let text = numerals(cut, isDraft: isDraft)
                let r = cut.rects(layout)[0]
                let anchorX = min(r.minX + 2, layout.fieldRight - ctx.resolve(text).measure(in: layout.size).width)
                ctx.draw(text, at: CGPoint(x: max(anchorX, layout.fieldLeft), y: r.minY - 5), anchor: .bottomLeading)
            }
        }
        ctx.blendMode = .normal
    }

    static func numerals(_ cut: Cut, isDraft: Bool = false) -> Text {
        Text(cut.config.timeText)
            .font(.system(size: cut.nextDay != nil || isDraft ? 40 : 30, weight: .semibold).monospacedDigit())
            .tracking(-1)
    }

    /// Backups: hairline fractures under the slit's lower lip. Tight for every
    /// minute, wide for every five; a fixed count stops, "until done" bleeds away.
    static func fractures(_ ctx: inout GraphicsContext, cut: Cut, layout: SlabLayout) {
        guard cut.shape != .borehole, cut.config.hasBackups else { return }
        let spacing: CGFloat = [1: 4, 2: 6, 3: 8, 4: 9, 5: 11][cut.config.backupIntervalMinutes] ?? 11
        let rects = cut.rects(layout)
        var remaining = cut.config.backupsUntilDone ? Int.max : cut.config.backupCount
        for r in rects {
            var x = r.minX + r.height / 2
            var i = 0
            while x < r.maxX - r.height / 2 + 0.5, remaining > 0 {
                let len: CGFloat = cut.config.backupsUntilDone ? 16 + CGFloat((i * 7) % 5) * 2 : 10
                let crack = CGRect(x: x - 0.6, y: r.maxY + 1.5, width: 1.2, height: len)
                if cut.config.backupsUntilDone {
                    ctx.fill(Path(crack), with: .linearGradient(Gradient(colors: [.black, .black.opacity(0)]),
                                                                startPoint: CGPoint(x: x, y: crack.minY), endPoint: CGPoint(x: x, y: crack.maxY)))
                } else {
                    ctx.fill(Path(crack), with: .color(.black))
                }
                x += spacing
                i += 1
                remaining -= 1
            }
        }
    }

    /// The wake-up check: a detached wire of light, further down the lip.
    static func tripwire(_ ctx: inout GraphicsContext, cut: Cut, layout: SlabLayout) {
        guard cut.config.wakeCheckMinutes > 0, cut.shape != .borehole else { return }
        let r = cut.rects(layout)[0]
        let drop = 22 + min(CGFloat(cut.config.wakeCheckMinutes), 30) * 0.6
        let wire = CGRect(x: r.minX + r.height / 2, y: r.maxY + drop, width: min(r.width * 0.55, 120), height: cut.check != nil ? 2 : 1.2)
        ctx.fill(Path(roundedRect: wire, cornerRadius: 1), with: .color(.black))
    }

    // MARK: On the stone

    static func details(_ ctx: inout GraphicsContext, layout: SlabLayout, cuts: [Cut], draft: Cut?, tilt: CGPoint, now: Date) {
        for cut in cuts + (draft.map { [$0] } ?? []) {
            let isDraft = cut.id == draft?.id
            if cut.open || isDraft {
                for r in cut.rects(layout) { bevel(&ctx, rect: r, round: cut.shape == .borehole, tilt: tilt) }
                crossbars(&ctx, cut: cut, layout: layout, tilt: tilt)
            } else {
                seam(&ctx, cut: cut, layout: layout, tilt: tilt)
            }
            caption(&ctx, cut: cut, layout: layout, isDraft: isDraft)
        }
    }

    /// Light on the cut edges: the stone's shadow falls inside the top lip, the
    /// bottom lip catches the light. Both shift with tilt.
    static func bevel(_ ctx: inout GraphicsContext, rect r: CGRect, round: Bool, tilt: CGPoint) {
        let shape = round ? Path(ellipseIn: r) : Path(roundedRect: r, cornerRadius: r.height / 2)
        var inner = ctx
        inner.clip(to: shape)
        let depth = 7 + tilt.y * 3
        inner.fill(Path(CGRect(x: r.minX, y: r.minY, width: r.width, height: max(depth, 3))),
                   with: .linearGradient(Gradient(colors: [.black.opacity(0.78), .black.opacity(0)]),
                                         startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.minY + max(depth, 3))))
        inner.fill(Path(CGRect(x: r.minX, y: r.minY, width: 5 + max(tilt.x, 0) * 4, height: r.height)), with: .color(.black.opacity(0.35)))
        var lip = Path()
        lip.move(to: CGPoint(x: r.minX + r.height / 2, y: r.maxY - 0.8))
        lip.addLine(to: CGPoint(x: r.maxX - r.height / 2, y: r.maxY - 0.8))
        inner.stroke(lip, with: .color(.white.opacity(0.22 + max(-tilt.y, 0) * 0.3)), lineWidth: 1)
        // The outer rim of the stone above the cut.
        ctx.stroke(shape, with: .color(.white.opacity(0.045 + max(tilt.y, 0) * 0.08)), lineWidth: 0.75)
    }

    /// Missions: stone crossbars bolted across the slit, casting shadow on the sky.
    static func crossbars(_ ctx: inout GraphicsContext, cut: Cut, layout: SlabLayout, tilt: CGPoint) {
        guard cut.shape == .span else { return }
        let rects = cut.rects(layout)
        guard let first = rects.first else { return }
        let total = rects.reduce(CGRect.null) { $0.union($1) }
        let steps = cut.config.missionSteps
        let n = steps.count
        for (i, step) in steps.enumerated() {
            let w: CGFloat = step.kind.hasDifficulty ? [Difficulty.easy: 10, .normal: 15, .hard: 21][step.difficulty] ?? 15 : 10
            var cx = total.minX + total.width * CGFloat(i + 1) / CGFloat(n + 1)
            // Keep bars on a segment, never in the gap between two.
            if let seg = rects.first(where: { $0.minX <= cx && cx <= $0.maxX }) { cx = min(max(cx, seg.minX + 14), seg.maxX - 14) }
            else { cx = first.midX }
            let bar = CGRect(x: cx - w / 2, y: first.minY - 4, width: w, height: first.height + 8)
            var shadow = ctx
            if let seg = rects.first(where: { $0.minX <= cx && cx <= $0.maxX }) {
                shadow.clip(to: Path(roundedRect: seg, cornerRadius: seg.height / 2))
            }
            shadow.fill(Path(bar.offsetBy(dx: 3 + tilt.x * 3, dy: 2 + tilt.y * 2)), with: .color(.black.opacity(0.5)))
            ctx.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(crossbar))
            ctx.stroke(Path(roundedRect: bar.insetBy(dx: 0.25, dy: 0.25), cornerRadius: 2), with: .color(.white.opacity(0.07)), lineWidth: 0.5)
            var glyph = ctx.resolve(Image(systemName: step.kind.systemImage))
            glyph.shading = .color(engravingLit)
            ctx.draw(glyph, in: CGRect(x: cx - 4.5, y: first.midY - 4.5, width: 9, height: 9))
        }
    }

    /// A sealed (off) alarm: the cut welded shut into a hairline seam.
    static func seam(_ ctx: inout GraphicsContext, cut: Cut, layout: SlabLayout, tilt: CGPoint) {
        for r in cut.rects(layout) {
            var p = Path()
            p.move(to: CGPoint(x: r.minX + 4, y: r.midY))
            p.addLine(to: CGPoint(x: r.maxX - 4, y: r.midY))
            ctx.stroke(p, with: .color(.black), lineWidth: 1.6)
            ctx.stroke(p.offsetBy(dx: 0, dy: 1), with: .color(.white.opacity(0.06 + max(tilt.y, 0) * 0.1)), lineWidth: 0.6)
        }
        if cut.shape != .borehole {
            let r = cut.rects(layout)[0]
            engrave(&ctx, Text(cut.config.timeText).font(.system(size: 30, weight: .semibold).monospacedDigit()).tracking(-1),
                    at: CGPoint(x: r.minX + 2, y: r.minY - 5), anchor: .bottomLeading)
        }
    }

    /// "Weekday wake · Math → Walk" engraved beside the numerals.
    static func caption(_ ctx: inout GraphicsContext, cut: Cut, layout: SlabLayout, isDraft: Bool) {
        guard cut.shape != .borehole else {
            let r = cut.rects(layout)[0]
            engrave(&ctx, Text("NAP \(cut.config.timeText)").font(.system(size: 10, weight: .semibold, design: .monospaced)),
                    at: CGPoint(x: r.maxX + 6, y: r.midY), anchor: .leading, lit: true)
            return
        }
        let r = cut.rects(layout)[0]
        let numerals = ctx.resolve(numerals(cut, isDraft: isDraft)).measure(in: layout.size)
        var x = r.minX + 2 + numerals.width + 8
        var y = r.minY - 10
        var anchor = UnitPoint.bottomLeading
        if x + 60 > layout.fieldRight {
            // No room beside the numerals: tuck the caption under the slit.
            x = r.minX + 2
            y = r.maxY + 20
            anchor = .topLeading
        }
        let state: String
        if let live = cut.live {
            state = live.phase == .check ? "CHECK NOW" : "BACKUPS RINGING"
        } else if let check = cut.check {
            state = "CHECK \(check.occurrence.formatted(date: .omitted, time: .shortened))"
        } else if !cut.open && !isDraft {
            state = "SEALED"
        } else {
            state = cut.config.label.isEmpty ? cut.config.repeatText.uppercased() : cut.config.label.uppercased()
        }
        let lit = cut.live != nil || cut.check != nil
        engrave(&ctx, Text(state).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.2),
                at: CGPoint(x: x, y: y - 11), anchor: anchor, lit: lit, color: lit ? ember : nil)
        engrave(&ctx, Text(cut.config.missionSummary).font(.system(size: 11, weight: .medium)),
                at: CGPoint(x: x, y: y + (anchor == .topLeading ? 13 : 2)), anchor: anchor)
    }

    /// Text cut a hair into the stone: a dark letterform with a lit lower edge.
    static func engrave(_ ctx: inout GraphicsContext, _ text: Text, at p: CGPoint, anchor: UnitPoint,
                        lit: Bool = false, color: Color? = nil) {
        ctx.draw(text.foregroundStyle(.white.opacity(0.07)), at: CGPoint(x: p.x, y: p.y + 0.7), anchor: anchor)
        ctx.draw(text.foregroundStyle(color ?? (lit ? engravingLit : engraving)), at: p, anchor: anchor)
    }

    /// Engraves wrapping text inside a rectangle.
    static func engrave(_ ctx: inout GraphicsContext, _ text: Text, in rect: CGRect, lit: Bool = false, color: Color? = nil) {
        ctx.draw(text.foregroundStyle(.white.opacity(0.07)), in: rect.offsetBy(dx: 0, dy: 0.7))
        ctx.draw(text.foregroundStyle(color ?? (lit ? engravingLit : engraving)), in: rect)
    }

    // MARK: Bezel, hours, now

    static func bezel(_ ctx: inout GraphicsContext, layout: SlabLayout, today: Int, nextDay: Int?) {
        let symbols = Weekday.mondayFirst.map(\.shortSymbol)
        for (i, s) in symbols.enumerated() {
            let p = CGPoint(x: layout.x(day: i) + layout.colWidth / 2, y: layout.fieldTop - 22)
            engrave(&ctx, Text(s).font(.system(size: 12, weight: .bold, design: .monospaced)), at: p, anchor: .center,
                    lit: i == today || i == nextDay, color: i == today ? ember : nil)
        }
        engrave(&ctx, Text("RISE").font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(3),
                at: CGPoint(x: 16, y: layout.fieldTop - 44), anchor: .leading)
        for h in 0..<24 where layout.hourHeight(h) >= 20 {
            let y = layout.y(minute: Double(h * 60))
            engrave(&ctx, Text(String(format: "%02d", h)).font(.system(size: 10, weight: .medium, design: .monospaced)),
                    at: CGPoint(x: layout.fieldLeft - 12, y: y), anchor: .trailing)
            var tick = Path()
            tick.move(to: CGPoint(x: layout.fieldLeft - 7, y: y))
            tick.addLine(to: CGPoint(x: layout.fieldLeft - 3, y: y))
            ctx.stroke(tick, with: .color(engraving.opacity(0.7)), lineWidth: 0.75)
        }
    }

    /// The present moment: a thin wire across today, and a plumb line to the next cut.
    static func now(_ ctx: inout GraphicsContext, layout: SlabLayout, today: Int, minute: Double, next: Cut?, tether: (CGFloat, String)?) {
        let y = layout.y(minute: minute)
        let x0 = layout.x(day: today), x1 = x0 + layout.colWidth
        if let next, let day = next.nextDay, let r = next.rects(layout).first(where: { _ in true }) {
            let tx = layout.x(day: day) + layout.colWidth / 2
            var plumb = Path()
            plumb.move(to: CGPoint(x: (x0 + x1) / 2, y: y))
            if day != today { plumb.addLine(to: CGPoint(x: tx, y: y)) }
            plumb.addLine(to: CGPoint(x: tx, y: next.y < y ? r.maxY + 2 : r.minY - 2))
            ctx.stroke(plumb, with: .color(wire.opacity(0.28)), style: StrokeStyle(lineWidth: 0.75, dash: [2, 3]))
        }
        var line = Path()
        line.move(to: CGPoint(x: x0 + 3, y: y))
        line.addLine(to: CGPoint(x: x1 - 3, y: y))
        var glow = ctx
        glow.addFilter(.shadow(color: wire.opacity(0.8), radius: 4))
        glow.stroke(line, with: .color(wire), lineWidth: 1.2)
        glow.fill(Path(ellipseIn: CGRect(x: x0 + 1, y: y - 3.5, width: 7, height: 7)), with: .color(wire))
        engrave(&ctx, Text("NOW").font(.system(size: 8, weight: .bold, design: .monospaced)).tracking(1),
                at: CGPoint(x: x1 - 3, y: y - 4), anchor: .bottomTrailing, lit: true)
        if let (dy, label) = tether {
            var t = Path()
            t.move(to: CGPoint(x: x0 + 4.5, y: y))
            t.addLine(to: CGPoint(x: x0 + 4.5, y: y + dy))
            glow.stroke(t, with: .color(wire), lineWidth: 2)
            glow.fill(Path(ellipseIn: CGRect(x: x0 - 3, y: y + dy - 7.5, width: 15, height: 15)), with: .color(wire))
            ctx.draw(Text(label).font(.system(size: 22, weight: .semibold).monospacedDigit()).foregroundStyle(wire),
                     at: CGPoint(x: x0 + 20, y: y + dy), anchor: .leading)
        }
    }
}
