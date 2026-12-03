import SwiftUI

/// The back of the slab: every past morning carved in as a scar of light.
/// Clean mornings are smooth sage grooves, rough ones jagged ember fractures
/// notched once per backup, stopped or unfinished ones welded shut in crimson.
/// Drag down the stone to feel them and read one.
struct Underside: View {
    let layout: SlabLayout
    /// Newest first.
    let records: [WakeRecord]
    let onFlip: () -> Void
    let onTest: () -> Void
    let onExpiry: () -> Void

    @State private var selected: Int?
    @State private var tilt = Tilt.shared

    private static let sage = Color(red: 0.44, green: 0.72, blue: 0.56)
    private static let crimson = Color(red: 0.80, green: 0.28, blue: 0.26)

    private var rowHeight: CGFloat {
        let available = layout.fieldBottom - layout.fieldTop - 150
        return min(46, max(28, available / CGFloat(max(records.count, 1))))
    }

    var body: some View {
        let t = CGPoint(x: tilt.x, y: tilt.y)
        ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(SlabPainter.stone))
                for (i, r) in records.enumerated() {
                    scar(&ctx, r, y: y(i), selected: i == selected)
                }
            }
            .colorEffect(ShaderLibrary.stoneGrain(.float2(layout.size), .float2(Float(-t.x), Float(t.y)), .float(1)))

            Canvas { ctx, size in
                SlabPainter.engrave(&ctx, Text("THE UNDERSIDE").font(.system(size: 11, weight: .heavy, design: .monospaced)).tracking(3),
                                    at: CGPoint(x: 16, y: layout.fieldTop - 40), anchor: .leading, lit: true)
                SlabPainter.engrave(&ctx, Text(records.isEmpty ? "NO MORNINGS CARVED YET" : "LAST \(records.count) MORNINGS · DRAG DOWN TO READ")
                    .font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.2),
                                    at: CGPoint(x: 16, y: layout.fieldTop - 22), anchor: .leading)
                for (i, r) in records.enumerated() {
                    let day = r.ringAt.formatted(.dateTime.weekday(.abbreviated).day()).uppercased()
                    SlabPainter.engrave(&ctx, Text(day).font(.system(size: 9, weight: .bold, design: .monospaced)),
                                        at: CGPoint(x: 16, y: y(i)), anchor: .leading, lit: i == selected)
                }
                readout(&ctx)
                summary(&ctx)
                bezel(&ctx)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                guard v.startLocation.y > layout.fieldTop - 10, v.startLocation.y < layout.fieldBottom else { return }
                let i = Int(((v.location.y - layout.fieldTop) / rowHeight).rounded(.down))
                let idx = records.indices.contains(i) ? i : nil
                if idx != selected { selected = idx }
            }
            .onEnded { v in
                if hypot(v.translation.width, v.translation.height) < 8 { tap(v.location) }
            })
        .sensoryFeedback(trigger: selected) { _, new in
            guard let new, records.indices.contains(new) else { return nil }
            let r = records[new]
            // Smooth glass for a clean morning, gravel for a rough one.
            if r.outcome != .done { return .impact(flexibility: .rigid, intensity: 1) }
            return r.isClean ? .selection : .impact(flexibility: .rigid, intensity: min(0.4 + Double(r.backupsRung) * 0.1, 1))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("History, last \(records.count) mornings")
    }

    private func y(_ i: Int) -> CGFloat { layout.fieldTop + rowHeight * (CGFloat(i) + 0.5) }

    private func scar(_ ctx: inout GraphicsContext, _ r: WakeRecord, y: CGFloat, selected: Bool) {
        let x0: CGFloat = 70, x1 = layout.size.width - 18
        var lightCtx = ctx
        if selected { lightCtx.addFilter(.shadow(color: .white.opacity(0.35), radius: 6)) }
        if r.outcome != .done {
            // Welded shut: a dull crimson seam.
            var p = Path()
            p.move(to: CGPoint(x: x0, y: y))
            p.addLine(to: CGPoint(x: x1 - 60, y: y))
            lightCtx.stroke(p, with: .color(Self.crimson.opacity(selected ? 0.95 : 0.7)), lineWidth: 2)
            for i in stride(from: x0 + 10, to: x1 - 70, by: 14) {
                var stitch = Path()
                stitch.move(to: CGPoint(x: i, y: y - 3))
                stitch.addLine(to: CGPoint(x: i + 5, y: y + 3))
                ctx.stroke(stitch, with: .color(Self.crimson.opacity(0.45)), lineWidth: 1)
            }
        } else if r.isClean {
            let length = (x1 - x0) * CGFloat(min(1, 0.55 + 0.45 * (1 - min((r.upAfter ?? 300) / 900, 1))))
            lightCtx.fill(Path(roundedRect: CGRect(x: x0, y: y - 3, width: length, height: 6), cornerRadius: 3),
                          with: .linearGradient(Gradient(colors: [Self.sage, Self.sage.opacity(0.6)]),
                                                startPoint: CGPoint(x: x0, y: y), endPoint: CGPoint(x: x0 + length, y: y)))
        } else {
            // A rough morning: a jagged ember fracture, notched per backup.
            var p = Path()
            p.move(to: CGPoint(x: x0, y: y))
            var x = x0
            var up = true
            let end = x1 - 20
            while x < end {
                x += 9
                p.addLine(to: CGPoint(x: min(x, end), y: y + (up ? -2.5 : 2.5)))
                up.toggle()
            }
            lightCtx.stroke(p, with: .color(SlabPainter.ember.opacity(selected ? 1 : 0.8)), lineWidth: 2)
            let notches = min(r.backupsRung, 24)
            for i in 0..<notches {
                let nx = x0 + (end - x0) * CGFloat(i + 1) / CGFloat(notches + 1)
                ctx.fill(Path(CGRect(x: nx - 1, y: y - 7, width: 2, height: 14)), with: .color(SlabPainter.ember.opacity(0.55)))
            }
        }
    }

    private func readout(_ ctx: inout GraphicsContext) {
        guard let i = selected, records.indices.contains(i) else { return }
        let r = records[i]
        let backups = "\(r.backupsRung) backup\(r.backupsRung == 1 ? "" : "s")"
        let text: String
        switch r.outcome {
        case .done: text = "Up after \(r.upAfter.map(WakeRecord.duration) ?? "?") · \(backups)\(r.check == .passed ? " · check passed" : r.check == .missed ? " · check missed" : "")"
        case .escaped: text = "Emergency stop · \(backups)"
        case .unfinished: text = "Never finished · \(backups)"
        }
        let y = y(i) - rowHeight * 0.5
        ctx.draw(Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(SlabPainter.wire),
                 at: CGPoint(x: 70, y: y), anchor: .leading)
    }

    private func summary(_ ctx: inout GraphicsContext) {
        guard !records.isEmpty else { return }
        let finished = records.filter { $0.outcome == .done }
        let ups = finished.compactMap(\.upAfter).sorted()
        let typical = ups.isEmpty ? "–" : WakeRecord.duration(ups[ups.count / 2])
        let avg = Double(records.map(\.backupsRung).reduce(0, +)) / Double(records.count)
        let checks = records.compactMap(\.check)
        let line = "UP AFTER \(typical.uppercased()) · \(String(format: "%.1f", avg)) BACKUPS · CHECKS \(checks.filter { $0 == .passed }.count)/\(checks.count)"
        let y = layout.fieldTop + rowHeight * CGFloat(records.count) + 30
        SlabPainter.engrave(&ctx, Text(line).font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1),
                            at: CGPoint(x: 16, y: y), anchor: .leading, lit: true)
        let verdict: String
        if avg >= 4 { verdict = "You lean on the backups. A harder first crossbar, or tighter fractures, would get you up sooner." }
        else if let t = ups.isEmpty ? nil : ups[ups.count / 2], t <= 300 { verdict = "Up within minutes. The stone is holding." }
        else { verdict = "Each morning is carved here once you finish, or stop, its missions." }
        SlabPainter.engrave(&ctx, Text(verdict).font(.system(size: 13, weight: .medium)),
                            in: CGRect(x: 16, y: y + 16, width: layout.size.width - 32, height: 60), lit: true)
    }

    private func bezel(_ ctx: inout GraphicsContext) {
        let y = layout.fieldBottom + 22
        SlabPainter.engrave(&ctx, Text("[ RING A TEST IN 10 S ]").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1),
                            at: CGPoint(x: 16, y: y), anchor: .leading, lit: true)
        if let remaining = SigningExpiry.timeRemaining() {
            SlabPainter.engrave(&ctx, Text("INSTALL · \(expiryText(remaining).uppercased())").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1),
                                at: CGPoint(x: 16, y: y + 18), anchor: .leading,
                                color: ExpiryTier(remaining: remaining) == .healthy ? nil : ExpiryTier(remaining: remaining).color)
        }
        var glyph = ctx.resolve(Image(systemName: "arrow.trianglehead.2.clockwise.rotate.90"))
        glyph.shading = .color(SlabPainter.engravingLit)
        ctx.draw(glyph, in: CGRect(x: layout.size.width - 31, y: y - 3, width: 18, height: 18))
    }

    private func tap(_ p: CGPoint) {
        let y = layout.fieldBottom + 6
        guard p.y > y else { return }
        if p.x > layout.size.width - 64 { onFlip() }
        else if p.y < y + 26 { onTest() }
        else { onExpiry() }
    }
}
