import SwiftUI

/// The back of the sheet: one continuous pressure map. Dates run across; distance
/// down measures time from the first ring. Every morning is a trace to its finish;
/// backups punch holes; checks leave paired or open prints; emergencies a straight cut.
struct FoilHistoryView: View {
    @Bindable var sheet: FoilSheet
    @Environment(AlarmStore.self) private var store
    @State private var scroll: CGFloat = 0
    @State private var scrollBase: CGFloat = 0
    @State private var vScroll: CGFloat = 0
    @State private var vScrollBase: CGFloat = 0
    @State private var scale: CGFloat = 9          // points per minute
    @State private var scaleBase: CGFloat = 9
    @State private var pinchAnchor: CGFloat?
    @State private var selected: Pick?

    private let column: CGFloat = 46
    private var size: CGSize { sheet.size }
    private var top: CGFloat { sheet.safeTop + 120 }

    /// Everything on the reverse that can be touched.
    enum Pick: Equatable {
        case trace(UUID), endpoint(UUID), backup(UUID, Int), check(UUID), restart(UUID), emergency(UUID)
        var id: UUID {
            switch self {
            case .trace(let i), .endpoint(let i), .backup(let i, _), .check(let i), .restart(let i), .emergency(let i): i
            }
        }
    }

    private struct Trace: Identifiable {
        let record: WakeRecord
        let x: CGFloat
        let branch: Int
        var id: UUID { record.id }
    }

    /// Every day from today back to the oldest kept record (at least three weeks).
    private var days: [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: sheet.now)
        let oldest = store.state.history.map(\.ringAt).min().map { cal.startOfDay(for: $0) } ?? today
        let span = max(cal.dateComponents([.day], from: oldest, to: today).day ?? 0, 20)
        return (0...span).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
    }

    private var maxScroll: CGFloat { max(CGFloat(days.count) * column - (size.width - 90), 0) }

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

    private func y(_ seconds: TimeInterval) -> CGFloat { top + 16 + CGFloat(seconds / 60) * scale - vScroll }

    /// A trace leaves its date mark straight down; further alarms that date branch off at an angle.
    private func point(_ t: Trace, _ seconds: TimeInterval) -> CGPoint {
        let yy = y(seconds)
        return CGPoint(x: t.x + CGFloat(t.branch) * CGFloat(seconds / 60) * scale * 0.32, y: yy)
    }

    // MARK: Recorded events only

    private func offset(_ r: WakeRecord, _ kind: WakeMark.Kind) -> TimeInterval? {
        r.marks?.first { $0.kind == kind }?.at.timeIntervalSince(r.ringAt)
    }

    /// Where the trace ends: when it was done, or the last thing recorded.
    private func end(_ r: WakeRecord) -> TimeInterval? {
        if let up = r.upAfter { return up }
        return r.marks?.map { $0.at.timeIntervalSince(r.ringAt) }.max()
    }

    /// Recorded backup times (older records kept only a count: no holes are invented for them).
    private func backupTimes(_ r: WakeRecord) -> [TimeInterval] {
        (r.marks ?? []).filter { $0.kind == .backup }.map { $0.at.timeIntervalSince(r.ringAt) }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { g, _ in draw(g) }
                .allowsHitTesting(false)
            countLabels
            header
            dateMarks
            if let selected, let t = traces.first(where: { $0.id == selected.id }) {
                readout(t, selected)
            }
            if store.state.history.isEmpty {
                Text("Nothing has pressed through yet.\nEach morning will leave a trace here.")
                    .font(.foil(15)).multilineTextAlignment(.center).engraved(FoilInk.boneDim)
                    .position(x: size.width / 2, y: size.height / 2)
            }
        }
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                guard pinchAnchor == nil else { return }
                if abs(v.translation.width) > 8 { scroll = min(max(scrollBase + v.translation.width, 0), maxScroll) }
                if abs(v.translation.height) > 8 { vScroll = max(vScrollBase - v.translation.height, 0) }
            }
            .onEnded { v in
                scrollBase = scroll
                vScrollBase = vScroll
                if hypot(v.translation.width, v.translation.height) < 8 { select(at: v.location) }
            })
        // Pinch stretches time about the point under the fingers, which stays where it is.
        .simultaneousGesture(MagnifyGesture()
            .onChanged { v in
                let anchorY = pinchAnchor ?? v.startLocation.y
                pinchAnchor = anchorY
                let minutes = (anchorY - top - 16 + vScrollBase) / scaleBase
                scale = min(max(scaleBase * v.magnification, 3), 40)
                vScroll = max(minutes * scale - (anchorY - top - 16), 0)
            }
            .onEnded { _ in scaleBase = scale; vScrollBase = vScroll; pinchAnchor = nil })
        .onAppear {
            if DebugScene.is("foil-history-trace") {
                if let r = store.state.history.first(where: { $0.check == .missed }) ?? store.state.history.last { selected = .restart(r.id) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { sheet.turnBack() } label: {
                Text("Turn the sheet back").font(.foil(12, .semibold)).tracking(1).textCase(.uppercase)
                    .engraved(FoilInk.boneDim).padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            Text("Mornings, pressed through").font(.foil(26, .light)).engraved(FoilInk.bone)
            Text("down: minutes from the first ring · pinch to stretch · touch any mark").font(.foil(11)).engraved(FoilInk.boneFaint)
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
                    if Calendar.current.component(.day, from: day) == 1 || i == days.count - 1 {
                        Text(day.formatted(.dateTime.month(.abbreviated))).font(.foil(8))
                    }
                }
                .engraved(FoilInk.boneDim)
                .position(x: x, y: top - 6)
                .allowsHitTesting(false)
            }
        }
    }

    /// Where only a count was kept, the count is shown (no positions are invented).
    private var countLabels: some View {
        ForEach(traces.filter { ($0.record.marks ?? []).isEmpty && $0.record.backupsRung > 0 }) { t in
            let e = end(t.record) ?? 0
            Text("\(t.record.backupsRung)×").font(.foilMono(10, .semibold)).engraved(FoilInk.boneDim)
                .position(x: point(t, e / 2).x + 14, y: point(t, e / 2).y)
                .allowsHitTesting(false)
        }
    }

    /// A groove pressed into the back: dark channel with a lit lower lip.
    private func groove(_ g: GraphicsContext, _ path: Path, width: CGFloat, dash: [CGFloat] = []) {
        g.stroke(path, with: .color(FoilInk.bone.opacity(0.22)), style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dash))
        g.stroke(path.offsetBy(dx: 0, dy: -0.7), with: .color(FoilInk.night), style: StrokeStyle(lineWidth: width - 0.8, lineCap: .round, dash: dash))
    }

    private func draw(_ g: GraphicsContext) {
        // Minute graduations, pressed faintly into the back.
        for m in stride(from: 0, through: 240, by: 5) {
            let yy = y(Double(m) * 60)
            guard yy < size.height - 20 else { break }
            guard yy > top else { continue }
            g.stroke(Path { p in p.move(to: CGPoint(x: 0, y: yy)); p.addLine(to: CGPoint(x: size.width, y: yy)) },
                     with: .color(FoilInk.bone.opacity(m % 15 == 0 ? 0.07 : 0.025)), lineWidth: 0.6)
            if m % 15 == 0 {
                g.draw(Text("+\(m)").font(.foilMono(9)).foregroundStyle(FoilInk.boneFaint), at: CGPoint(x: 18, y: yy - 6))
            }
        }
        for t in traces where t.x > -40 && t.x < size.width + 40 {
            let r = t.record
            let marks = r.marks ?? []
            let sel = selected?.id == r.id
            // The date mark the trace leaves from.
            g.fill(Path(ellipseIn: CGRect(x: t.x - 4, y: y(0) - 4, width: 8, height: 8)), with: .color(FoilInk.night))
            g.stroke(Path(ellipseIn: CGRect(x: t.x - 4, y: y(0) - 4, width: 8, height: 8)), with: .color(FoilInk.bone.opacity(0.3)), lineWidth: 0.8)
            guard let e = end(r) else { continue }
            var trace = Path()
            trace.move(to: point(t, 0))
            trace.addLine(to: point(t, e))
            groove(g, trace, width: sel ? 5.5 : 4, dash: r.outcome == .unfinished ? [3, 4] : [])
            // The finish endpoint.
            if r.outcome == .done {
                let p = point(t, e)
                g.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(FoilInk.bone.opacity(sel ? 0.8 : 0.45)))
            }
            // Backup holes, each with a recessed rim (shadowed upper lip, lit lower lip).
            for at in backupTimes(r) where at <= e {
                let p = point(t, at)
                let rect = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
                g.fill(Path(ellipseIn: rect), with: .color(.black))
                g.stroke(Path(ellipseIn: rect.insetBy(dx: -1, dy: -1)), with: .linearGradient(
                    Gradient(colors: [.black, FoilInk.bone.opacity(0.45)]), startPoint: CGPoint(x: p.x, y: p.y - 6), endPoint: CGPoint(x: p.x, y: p.y + 6)), lineWidth: 1.4)
            }
            // The wake-up check, only where it was recorded.
            if r.check == .passed, let at = offset(r, .checkPassed) {
                let p = point(t, at)
                // The paired print, drawn from the saved contacts: last night's (the alarm's own
                // sealing press) and this morning's confirming touch. A contact that wasn't saved
                // stays an open outline rather than an invented print.
                let evening = store.config(id: r.configID)?.touchPrint
                let morning = marks.first { $0.kind == .checkPassed }?.print
                Self.drawPrint(g, evening, center: CGPoint(x: p.x - 5, y: p.y), color: FoilInk.bone.opacity(0.5))
                Self.drawPrint(g, morning, center: CGPoint(x: p.x + 6, y: p.y - 1), color: FoilInk.bone.opacity(0.75))
                groove(g, Path { q in q.move(to: point(t, e)); q.addLine(to: p) }, width: 1.6, dash: [2, 3])
            } else if r.check == .missed, let missed = offset(r, .checkMissed) {
                let p = point(t, missed)
                // An open mark, and the new segment of the restarted chain.
                g.stroke(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)), with: .color(FoilInk.bone.opacity(0.6)), lineWidth: 1.4)
                groove(g, Path { q in q.move(to: point(t, e)); q.addLine(to: CGPoint(x: p.x, y: p.y - 7)) }, width: 1.6, dash: [2, 3])
                let restartEnd = offset(r, .restartDone) ?? marks.map { $0.at.timeIntervalSince(r.ringAt) }.max() ?? missed
                if restartEnd > missed {
                    groove(g, Path { q in q.move(to: CGPoint(x: p.x, y: p.y + 7)); q.addLine(to: point(t, restartEnd)) },
                           width: selected == .restart(r.id) ? 5.5 : 4)
                }
            }
            // An emergency: a straight cut at the actual stop.
            if r.outcome == .escaped {
                let at = offset(r, .emergency) ?? e
                let p = point(t, at)
                g.stroke(Path { q in q.move(to: CGPoint(x: p.x - 15, y: p.y)); q.addLine(to: CGPoint(x: p.x + 15, y: p.y)) },
                         with: .color(FoilInk.cut), style: StrokeStyle(lineWidth: 2.5, lineCap: .butt))
            }
        }
    }

    /// A saved contact drawn small: its path (position over time) inside a fingertip outline sized
    /// from its own radius; absent, an open dashed outline.
    static func drawPrint(_ g: GraphicsContext, _ print: TouchPrint?, center c: CGPoint, color: Color) {
        let box: CGFloat = 12
        guard let print, !print.samples.isEmpty else {
            g.stroke(Path(ellipseIn: CGRect(x: c.x - 4.5, y: c.y - 6, width: 9, height: 12)), with: .color(color.opacity(0.6)),
                     style: StrokeStyle(lineWidth: 0.7, dash: [1.5, 1.5]))
            return
        }
        let xs = print.samples.map(\.x), ys = print.samples.map(\.y)
        let span = max((xs.max()! - xs.min()!), (ys.max()! - ys.min()!), 1e-4)
        let mx = (xs.max()! + xs.min()!) / 2, my = (ys.max()! + ys.min()!) / 2
        let k = min(Double(box) * 0.6 / span, 900)
        let r = CGFloat(min(max((print.samples.map(\.radius).max() ?? 20) / 3.2, 4), 8))
        g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r * 1.3, width: r * 2, height: r * 2.6)), with: .color(FoilInk.night))
        g.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r * 1.3, width: r * 2, height: r * 2.6)), with: .color(color), lineWidth: 0.8)
        var path = Path()
        for (i, s) in print.samples.enumerated() {
            let q = CGPoint(x: c.x + CGFloat((s.x - mx) * k), y: c.y + CGFloat((s.y - my) * k))
            if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
        }
        g.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
    }

    private func select(at p: CGPoint) {
        var best: (Pick, CGFloat)?
        /// `priority` points are taken off the distance: a straight emergency cut wins over an
        /// endpoint at the same place.
        func consider(_ pick: Pick, _ q: CGPoint, _ radius: CGFloat, priority: CGFloat = 0) {
            let d = hypot(p.x - q.x, p.y - q.y)
            if d < radius, d - priority < (best?.1 ?? .infinity) { best = (pick, d - priority) }
        }
        for t in traces {
            let r = t.record
            guard let e = end(r) else {
                // A record that kept only a count (`14×`): its date mark and count are selectable.
                consider(.trace(r.id), point(t, 0), 22)
                consider(.trace(r.id), CGPoint(x: point(t, 0).x + 14, y: point(t, 0).y), 22)
                continue
            }
            // Marks first (they win over the trace they sit on).
            consider(.endpoint(r.id), point(t, e), 18)
            for (i, at) in backupTimes(r).enumerated() { consider(.backup(r.id, i), point(t, at), 14) }
            if let at = offset(r, r.check == .missed ? .checkMissed : .checkPassed), r.check != nil { consider(.check(r.id), point(t, at), 18) }
            if r.check == .missed, let missed = offset(r, .checkMissed) {
                let restartEnd = offset(r, .restartDone) ?? missed
                consider(.restart(r.id), point(t, (missed + restartEnd) / 2), 22)
                consider(.restart(r.id), point(t, restartEnd), 16)
            }
            if r.outcome == .escaped { consider(.emergency(r.id), point(t, offset(r, .emergency) ?? e), 22, priority: 12) }
            if best == nil || best!.1 > 10 {
                let a = point(t, 0), b = point(t, e)
                let yy = min(max(p.y, a.y), b.y)
                let f = b.y > a.y ? (yy - a.y) / (b.y - a.y) : 0
                consider(.trace(r.id), CGPoint(x: a.x + (b.x - a.x) * f, y: yy), 26)
            }
        }
        selected = best?.0
        if best != nil { FoilHaptics.detent() }
    }

    private func readout(_ t: Trace, _ pick: Pick) -> some View {
        let r = t.record
        let detail: String = {
            switch pick {
            case .trace: return FoilText.history(r)
            case .endpoint:
                return r.outcome == .done ? "Finished \(r.doneAt.map { FoilText.time($0) } ?? "—") · \(r.upAfter.map(WakeRecord.duration) ?? "—") after the first ring"
                    : r.outcome == .escaped ? "Stopped \(r.doneAt.map { FoilText.time($0) } ?? "—")" : "Left unfinished"
            case .backup(_, let i):
                let at = backupTimes(r)[min(i, max(backupTimes(r).count - 1, 0))]
                return "Backup \(i + 1) rang \(FoilText.time(r.ringAt.addingTimeInterval(at)))"
            case .check:
                let kind: WakeMark.Kind = r.check == .missed ? .checkMissed : .checkPassed
                let at = r.marks?.first { $0.kind == kind }?.at
                return r.check == .missed ? "Check missed \(at.map { FoilText.time($0) } ?? "") · mission one came back"
                    : "I’m up \(at.map { FoilText.time($0) } ?? "") · both impressions kept"
            case .restart:
                let done = r.marks?.first { $0.kind == .restartDone }?.at
                return done.map { "Restarted chain · finished again \(FoilText.time($0))" } ?? "Restarted chain · not finished"
            case .emergency:
                let at = r.marks?.first { $0.kind == .emergency }?.at ?? r.doneAt
                return "Emergency stop \(at.map { FoilText.time($0) } ?? "—") · cut here"
            }
        }()
        return VStack(alignment: .leading, spacing: 3) {
            Text("\(r.label) · \(r.ringAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) \(FoilText.time(r.ringAt))")
                .font(.foil(12, .semibold))
            Text(detail).font(.foil(14))
        }
        .engraved(FoilInk.bone)
        .padding(12)
        .background(FoilInk.night.opacity(0.85), in: .rect(cornerRadius: 8))
        .frame(maxWidth: size.width - 40, alignment: .leading)
        .position(x: size.width / 2, y: size.height - sheet.safeBottom - 70)
        .accessibilityElement(children: .combine)
    }
}
