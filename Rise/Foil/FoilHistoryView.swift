import SwiftUI

/// The back of the sheet: one continuous pressure map. Dates run across; distance
/// down measures time from the first ring. Every morning is a trace to its finish;
/// backups punch holes; checks leave paired or open prints; emergencies a straight cut.
struct FoilHistoryView: View {
    @Bindable var sheet: FoilSheet
    @Environment(AlarmStore.self) private var store
    @State private var scroll: CGFloat = 0
    @State private var scrollBase: CGFloat = 0
    @State private var scale: CGFloat = 9          // points per minute
    @State private var scaleBase: CGFloat = 9
    @State private var selected: UUID?

    private let column: CGFloat = 46
    private var size: CGSize { sheet.size }
    private var top: CGFloat { sheet.safeTop + 120 }

    private struct Trace: Identifiable {
        let record: WakeRecord
        let x: CGFloat
        let branch: Int
        var id: UUID { record.id }
    }

    private var days: [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: sheet.now)
        return (0..<21).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
    }

    private var traces: [Trace] {
        let cal = Calendar.current
        var out: [Trace] = []
        for (i, day) in days.enumerated() {
            let recs = store.state.history.filter { cal.isDate($0.ringAt, inSameDayAs: day) }.sorted { $0.ringAt < $1.ringAt }
            for (b, r) in recs.enumerated() {
                out.append(Trace(record: r, x: size.width - 70 - CGFloat(i) * column + scroll, branch: b))
            }
        }
        return out
    }

    private func y(_ seconds: TimeInterval) -> CGFloat { top + 16 + CGFloat(seconds / 60) * scale }

    /// A trace leaves its date mark straight down; further alarms that date branch off at an angle.
    private func point(_ t: Trace, _ seconds: TimeInterval) -> CGPoint {
        let yy = y(seconds)
        return CGPoint(x: t.x + CGFloat(t.branch) * (yy - top - 16) * 0.32, y: yy)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { g, _ in draw(g) }
                .allowsHitTesting(false)
            header
            dateMarks
            if let id = selected, let t = traces.first(where: { $0.id == id }) {
                readout(t)
            }
            if store.state.history.isEmpty {
                Text("Nothing has pressed through yet.\nEach morning will leave a trace here.")
                    .font(.foil(15)).multilineTextAlignment(.center).engraved(FoilInk.carbonInk)
                    .position(x: size.width / 2, y: size.height / 2)
            }
        }
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                if abs(v.translation.width) > 8 { scroll = min(max(scrollBase + v.translation.width, 0), column * 15) }
            }
            .onEnded { v in
                scrollBase = scroll
                if hypot(v.translation.width, v.translation.height) < 8 { select(at: v.location) }
            })
        .simultaneousGesture(MagnifyGesture()
            .onChanged { v in scale = min(max(scaleBase * v.magnification, 3), 40) }
            .onEnded { _ in scaleBase = scale })
        .onAppear {
            if DebugScene.is("foil-history-trace") { selected = store.state.history.last?.id }
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { sheet.turnBack() } label: {
                Text("Turn the sheet back").font(.foil(12, .semibold)).tracking(1).textCase(.uppercase)
                    .engraved(FoilInk.carbonInk).padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            Text("Mornings, pressed through").font(.foil(26, .light)).engraved(FoilInk.carbonInk)
            Text("down: minutes from the first ring · pinch to stretch · touch a trace").font(.foil(11)).engraved(FoilInk.carbonInk.opacity(0.6))
        }
        .padding(.horizontal, 20)
        .padding(.top, sheet.safeTop - 6)
    }

    private var dateMarks: some View {
        ForEach(Array(days.enumerated()), id: \.offset) { i, day in
            let x = size.width - 70 - CGFloat(i) * column + scroll
            if x > -20, x < size.width + 20 {
                VStack(spacing: 1) {
                    Text(day.formatted(.dateTime.weekday(.narrow))).font(.foil(10, .semibold))
                    Text(day.formatted(.dateTime.day())).font(.foilMono(11))
                }
                .engraved(FoilInk.carbonInk.opacity(0.8))
                .position(x: x, y: top - 6)
                .allowsHitTesting(false)
            }
        }
    }

    private func draw(_ g: GraphicsContext) {
        let ink = FoilInk.carbonInk
        // Minute graduations, pressed faintly into the back.
        for m in stride(from: 0, through: 120, by: 5) {
            let yy = y(Double(m) * 60)
            guard yy < size.height - 20 else { break }
            g.stroke(Path { p in p.move(to: CGPoint(x: 0, y: yy)); p.addLine(to: CGPoint(x: size.width, y: yy)) },
                     with: .color(ink.opacity(m % 15 == 0 ? 0.16 : 0.06)), lineWidth: 0.6)
            if m % 15 == 0 {
                g.draw(Text("+\(m)").font(.foilMono(9)).foregroundStyle(ink.opacity(0.5)), at: CGPoint(x: 18, y: yy - 6))
            }
        }
        for t in traces where t.x > -40 && t.x < size.width + 40 {
            let r = t.record
            let end = r.upAfter ?? (r.marks?.map { $0.at.timeIntervalSince(r.ringAt) }.max() ?? 25 * 60)
            let sel = selected == r.id
            var trace = Path()
            trace.move(to: point(t, 0))
            trace.addLine(to: point(t, end))
            let style = StrokeStyle(lineWidth: sel ? 5 : 3.5, lineCap: .round, dash: r.outcome == .unfinished ? [3, 4] : [])
            g.stroke(trace, with: .color(ink.opacity(sel ? 1 : 0.8)), style: style)
            // The date mark the trace leaves from.
            g.fill(Path(ellipseIn: CGRect(x: t.x - 4, y: y(0) - 4, width: 8, height: 8)), with: .color(ink))
            // Holes where backups rang.
            for at in backupTimes(r) {
                let p = point(t, at)
                g.fill(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(.black))
                g.stroke(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(ink.opacity(0.7)), lineWidth: 1)
            }
            // The wake-up check.
            let marks = r.marks ?? []
            if r.check == .passed {
                let at = marks.first { $0.kind == .checkPassed }?.at.timeIntervalSince(r.ringAt) ?? end + Double(r.checkMinutes * 60)
                let p = point(t, at)
                // A paired print: both impressions kept.
                g.fill(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 5, width: 9, height: 11)), with: .color(ink.opacity(0.85)))
                g.fill(Path(ellipseIn: CGRect(x: p.x - 1, y: p.y - 6, width: 9, height: 11)), with: .color(ink.opacity(0.55)))
                g.stroke(Path { q in q.move(to: point(t, end)); q.addLine(to: p) }, with: .color(ink.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            } else if r.check == .missed {
                let missed = marks.first { $0.kind == .checkMissed }?.at.timeIntervalSince(r.ringAt) ?? end + Double(r.checkMinutes * 60) + 120
                let p = point(t, missed)
                // An open print, and a new segment for the restarted chain.
                g.stroke(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)), with: .color(ink), lineWidth: 1.5)
                g.stroke(Path { q in q.move(to: point(t, end)); q.addLine(to: CGPoint(x: p.x, y: p.y - 7)) }, with: .color(ink.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                if let restart = marks.first(where: { $0.kind == .restartDone })?.at.timeIntervalSince(r.ringAt) {
                    g.stroke(Path { q in q.move(to: CGPoint(x: p.x, y: p.y + 7)); q.addLine(to: point(t, restart)) }, with: .color(ink.opacity(0.9)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                }
            }
            // An emergency: a permanent straight cut.
            if r.outcome == .escaped {
                let p = point(t, end)
                g.stroke(Path { q in q.move(to: CGPoint(x: p.x - 15, y: p.y)); q.addLine(to: CGPoint(x: p.x + 15, y: p.y)) },
                         with: .color(FoilInk.cut), style: StrokeStyle(lineWidth: 2.5, lineCap: .butt))
            }
        }
    }

    /// Actual backup times when recorded; older mornings only kept a count.
    private func backupTimes(_ r: WakeRecord) -> [TimeInterval] {
        if let marks = r.marks { return marks.filter { $0.kind == .backup }.map { $0.at.timeIntervalSince(r.ringAt) } }
        let interval = Double((store.config(id: r.configID)?.backupIntervalMinutes ?? 1) * 60)
        return (0..<r.backupsRung).map { Double($0 + 1) * interval }.filter { $0 < (r.upAfter ?? .infinity) }
    }

    private func select(at p: CGPoint) {
        var best: (UUID, CGFloat)?
        for t in traces {
            let end = t.record.upAfter ?? 25 * 60
            let a = point(t, 0), b = point(t, end)
            let yy = min(max(p.y, a.y), b.y)
            let f = b.y > a.y ? (yy - a.y) / (b.y - a.y) : 0
            let x = a.x + (b.x - a.x) * f
            let d = hypot(p.x - x, p.y - yy)
            if d < 28, d < (best?.1 ?? .infinity) { best = (t.id, d) }
        }
        selected = best?.0
        if best != nil { FoilHaptics.detent() }
    }

    private func readout(_ t: Trace) -> some View {
        let r = t.record
        return VStack(alignment: .leading, spacing: 3) {
            Text("\(r.label) · \(r.ringAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) \(FoilText.time(r.ringAt))")
                .font(.foil(12, .semibold))
            Text(FoilText.history(r)).font(.foil(14))
            if let restart = r.marks?.first(where: { $0.kind == .restartDone }) {
                Text("restarted · finished again \(FoilText.time(restart.at))").font(.foil(11)).opacity(0.75)
            }
        }
        .engraved(FoilInk.carbonInk)
        .padding(12)
        .background(Color.black.opacity(0.75), in: .rect(cornerRadius: 10))
        .frame(maxWidth: size.width - 40, alignment: .leading)
        .position(x: size.width / 2, y: size.height - sheet.safeBottom - 70)
        .accessibilityElement(children: .combine)
    }
}
