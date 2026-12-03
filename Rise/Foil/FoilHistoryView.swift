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

    /// Everything on the reverse that can be touched (per attempt, per backup).
    typealias Pick = FoilHistoryMap.Pick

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

    /// Where the whole morning ends (every attempt, check and stop included).
    private func end(_ r: WakeRecord) -> TimeInterval? { FoilHistoryMap(r).end }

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
            if DebugScene.is("foil-history-restart"),
               let r = store.state.history.last(where: { ($0.marks ?? []).contains { $0.attemptIndex == 1 } }) {
                selected = .check(r.id, attempt: 1)
            }
            if DebugScene.is("foil-history-trace") {
                if let r = store.state.history.first(where: { $0.check == .missed }) ?? store.state.history.last { selected = .restart(r.id, attempt: 1) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { sheet.turnBack() } label: {
                Text("Turn the sheet back").font(.foil(12, .semibold)).tracking(1).textCase(.uppercase)
                    .engraved(FoilInk.boneDim).padding(.vertical, 10).foilHitSlop(4)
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
            let map = FoilHistoryMap(r)
            let sel = selected?.id == r.id
            // The date mark the trace leaves from.
            g.fill(Path(ellipseIn: CGRect(x: t.x - 4, y: y(0) - 4, width: 8, height: 8)), with: .color(FoilInk.night))
            g.stroke(Path(ellipseIn: CGRect(x: t.x - 4, y: y(0) - 4, width: 8, height: 8)), with: .color(FoilInk.bone.opacity(0.3)), lineWidth: 0.8)
            // Each attempt its own segment: the first from the date mark, a restarted one from the
            // open print of the check it followed.
            for s in map.segments {
                let start = s.attempt == 0 ? point(t, s.from) : CGPoint(x: point(t, s.from).x, y: point(t, s.from).y + 7)
                let isSel = selected == .restart(r.id, attempt: s.attempt) || selected == .endpoint(r.id, attempt: s.attempt) || (sel && selected == .trace(r.id))
                groove(g, Path { q in q.move(to: start); q.addLine(to: point(t, s.to)) }, width: isSel ? 5.5 : 4,
                       dash: s.finished || map.emergency != nil ? [] : [3, 4])
                if s.finished {
                    let p = point(t, s.to)
                    g.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(FoilInk.bone.opacity(isSel ? 0.8 : 0.45)))
                }
            }
            // Backup holes on whichever attempt they rang in (never clipped at an earlier finish):
            // a seen ring is punched through; an armed one whose delivery is unknown is an outline.
            for h in map.holes {
                let p = point(t, h.at)
                let rect = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
                if h.known, !h.delivered {
                    // It rang (seen alerting, its Stop or its Mission says so) by the observation,
                    // but when it began is not known: the appointment stays an open outline and the
                    // observation is its own mark at its own time.
                    let obsSel = selected == .observation(r.id, attempt: h.attempt, ordinal: h.ordinal)
                    g.stroke(Path(ellipseIn: rect), with: .color(FoilInk.bone.opacity(0.55)), style: StrokeStyle(lineWidth: 1))
                    if let mq = observationPoint(t, h) {
                        if mq.y - p.y > 9 {
                            groove(g, Path { l in l.move(to: CGPoint(x: p.x, y: p.y + 5)); l.addLine(to: CGPoint(x: mq.x, y: mq.y - 3)) }, width: 0.8, dash: [1.5, 2])
                        }
                        g.fill(Path(CGRect(x: mq.x - 3, y: mq.y - 3, width: 6, height: 6)), with: .color(.black))
                        g.stroke(Path(CGRect(x: mq.x - 3.5, y: mq.y - 3.5, width: 7, height: 7)),
                                 with: .color(FoilInk.bone.opacity(obsSel ? 0.9 : 0.45)), lineWidth: obsSel ? 1.2 : 0.8)
                    }
                } else if h.known {
                    let p = point(t, h.deliveredAt ?? h.at)
                    let rect = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
                    g.fill(Path(ellipseIn: rect), with: .color(.black))
                    g.stroke(Path(ellipseIn: rect.insetBy(dx: -1, dy: -1)), with: .linearGradient(
                        Gradient(colors: [.black, FoilInk.bone.opacity(0.45)]), startPoint: CGPoint(x: p.x, y: p.y - 6), endPoint: CGPoint(x: p.x, y: p.y + 6)), lineWidth: 1.4)
                } else {
                    g.stroke(Path(ellipseIn: rect), with: .color(FoilInk.bone.opacity(0.35)), style: StrokeStyle(lineWidth: 0.8, dash: [1.5, 2]))
                }
            }
            // Each attempt's wake-up check, where it was recorded.
            // A check's appointment: open (its delivery time unknown) unless delivery was timestamped.
            let appointments = map.checks.map { ($0.appointment, $0.rang) } + [(map.stoppedCheck, nil)]
            for case let (appt?, rang) in appointments {
                let a = point(t, rang ?? appt)
                let rect = CGRect(x: a.x - 4, y: a.y - 4, width: 8, height: 8)
                if rang != nil {
                    g.fill(Path(ellipseIn: rect), with: .color(.black))
                } else {
                    g.stroke(Path(ellipseIn: rect), with: .color(FoilInk.bone.opacity(0.4)), style: StrokeStyle(lineWidth: 0.8, dash: [1.5, 1.5]))
                }
            }
            // A check seen alerting (or its own Stop or Mission): its own mark at its own time, tied to
            // the open appointment by a fine groove, whatever outcome followed.
            for o in map.checkSightings {
                let a = point(t, o.appointment)
                let q = checkSightingPoint(t, o)
                let sel = selected == .checkObservation(r.id, attempt: o.attempt)
                if q.y - a.y > 9 {
                    groove(g, Path { l in l.move(to: CGPoint(x: a.x, y: a.y + 4)); l.addLine(to: CGPoint(x: q.x, y: q.y - 3)) }, width: 0.8, dash: [1.5, 2])
                }
                g.fill(Path(CGRect(x: q.x - 3, y: q.y - 3, width: 6, height: 6)), with: .color(.black))
                g.stroke(Path(CGRect(x: q.x - 3.5, y: q.y - 3.5, width: 7, height: 7)),
                         with: .color(FoilInk.bone.opacity(sel ? 0.9 : 0.45)), lineWidth: sel ? 1.2 : 0.8)
            }
            for c in map.checks {
                let p = point(t, c.at)
                let from = map.segments.first { $0.attempt == c.attempt }.map { point(t, $0.to) } ?? point(t, 0)
                if c.passed {
                    // The paired print, from the record's own contacts: last night's (kept with the
                    // morning when it rang) and this morning's confirming touch. A contact that wasn't
                    // saved stays an open outline rather than an invented print.
                    Self.drawPrint(g, map.evening, center: CGPoint(x: p.x - 5, y: p.y), color: FoilInk.bone.opacity(0.5))
                    Self.drawPrint(g, c.waking, center: CGPoint(x: p.x + 6, y: p.y - 1), color: FoilInk.bone.opacity(0.75))
                    groove(g, Path { q in q.move(to: from); q.addLine(to: p) }, width: 1.6, dash: [2, 3])
                } else {
                    // An open print where the join closed; the next attempt's segment leaves from it.
                    g.stroke(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)),
                             with: .color(FoilInk.bone.opacity(selected == .check(r.id, attempt: c.attempt) ? 0.9 : 0.6)), lineWidth: 1.4)
                    groove(g, Path { q in q.move(to: from); q.addLine(to: CGPoint(x: p.x, y: p.y - 7)) }, width: 1.6, dash: [2, 3])
                }
            }
            // An emergency: a straight cut at the actual stop.
            if let at = map.emergency {
                let p = point(t, at)
                g.stroke(Path { q in q.move(to: CGPoint(x: p.x - 15, y: p.y)); q.addLine(to: CGPoint(x: p.x + 15, y: p.y)) },
                         with: .color(FoilInk.cut), style: StrokeStyle(lineWidth: 2.5, lineCap: .butt))
            }
        }
    }

    /// Where a rung backup's observation sits: at its own time on the trace, or beside the
    /// appointment's outline when it was seen within moments of it (never on top of it).
    private func observationPoint(_ t: Trace, _ h: FoilHistoryMap.Hole) -> CGPoint? {
        guard h.known, !h.delivered, let act = h.actionAt else { return nil }
        let p = point(t, h.at), q = point(t, act)
        return q.y - p.y > 9 ? q : CGPoint(x: p.x + 11, y: q.y)
    }

    /// Where a check's sighting sits: at its own time, or beside the appointment when seen within
    /// moments of it (never on top of it).
    private func checkSightingPoint(_ t: Trace, _ o: FoilHistoryMap.CheckSighting) -> CGPoint {
        let p = point(t, o.appointment), q = point(t, o.at)
        return q.y - p.y > 9 ? q : CGPoint(x: p.x + 11, y: q.y)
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
            let map = FoilHistoryMap(r)
            guard let e = map.end else {
                // A record that kept only a count (`14×`): its date mark and count are selectable.
                consider(.trace(r.id), point(t, 0), 22)
                consider(.trace(r.id), CGPoint(x: point(t, 0).x + 14, y: point(t, 0).y), 22)
                continue
            }
            // Marks first (they win over the trace they sit on); each one on its own.
            for s in map.segments {
                consider(.endpoint(r.id, attempt: s.attempt), point(t, s.to), 18)
                if s.attempt > 0 {
                    consider(.restart(r.id, attempt: s.attempt), point(t, (s.from + s.to) / 2), 22)
                }
            }
            for h in map.holes {
                consider(h.known ? .backup(r.id, attempt: h.attempt, ordinal: h.ordinal) : .armed(r.id, attempt: h.attempt, ordinal: h.ordinal),
                         point(t, h.deliveredAt ?? h.at), 14, priority: 2)
                // The observation (seen alerting, Stop, Mission) at its own time.
                if let q = observationPoint(t, h) {
                    consider(.observation(r.id, attempt: h.attempt, ordinal: h.ordinal), q, 12, priority: 3)
                }
            }
            for c in map.checks { consider(.check(r.id, attempt: c.attempt), point(t, c.at), 18, priority: 1) }
            for o in map.checkSightings { consider(.checkObservation(r.id, attempt: o.attempt), checkSightingPoint(t, o), 12, priority: 3) }
            if let at = map.emergency { consider(.emergency(r.id), point(t, at), 22, priority: 12) }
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

    /// What one selected element says, from the record alone.
    static func detail(_ r: WakeRecord, _ pick: Pick) -> String {
        let map = FoilHistoryMap(r)
        func at(_ s: TimeInterval) -> String { FoilText.time(r.ringAt.addingTimeInterval(s)) }
        func attemptName(_ a: Int) -> String { a == 0 ? "" : " · attempt \(a + 1)" }
        switch pick {
        case .trace: return FoilText.history(r)
        case .endpoint(_, let a):
            guard let s = map.segments.first(where: { $0.attempt == a }) else { return FoilText.history(r) }
            if s.finished { return "Finished \(at(s.to))\(attemptName(a)) · \(WakeRecord.duration(s.to)) after the first ring" }
            if map.emergency != nil { return "Stopped \(at(map.emergency ?? s.to))\(attemptName(a))" }
            return "Left unfinished\(attemptName(a))"
        case .backup(_, let a, let n):
            let h = map.holes.first { $0.attempt == a && $0.ordinal == n && $0.known }
            let count = rangCount(map.rang(attempt: a))
            guard let h else { return "Backup \(n) rang\(attemptName(a))" }
            if h.delivered, let d = h.deliveredAt {
                return "Backup \(n) for \(at(h.at)) rang \(FoilText.timeSeconds(r.ringAt.addingTimeInterval(d)))\(count)\(attemptName(a))"
            }
            guard let seen = h.observedAt else {
                return "Backup \(n) for \(at(h.at)) rang · when is unknown\(count)\(attemptName(a))"
            }
            return "Backup \(n) for \(at(h.at)) · rang by \(FoilText.timeSeconds(seen)) · when it began is unknown\(count)\(attemptName(a))"
        case .observation(_, let a, let n):
            let h = map.holes.first { $0.attempt == a && $0.ordinal == n && $0.known }
            guard let h, let seen = h.observedAt else { return "Backup \(n) rang\(attemptName(a))" }
            return "\(evidenceName(h.evidence)) \(FoilText.timeSeconds(seen)) · backup \(n) for \(at(h.at))\(rangCount(map.rang(attempt: a)))\(attemptName(a))"
        case .armed(_, let a, let n):
            let h = map.holes.first { $0.attempt == a && $0.ordinal == n && !$0.known }
            return "Backup \(n) armed for \(h.map { at($0.at) } ?? "—") · whether it rang is unknown\(attemptName(a))"
        case .check(_, let a):
            guard let c = map.checks.first(where: { $0.attempt == a }) else { return FoilText.history(r) }
            let appt = c.appointment.map { " for \(at($0))" } ?? ""
            // Delivery only where timestamped. A sighting is its own mark, never folded in here.
            let rang = c.rang.map { " · rang \(FoilText.timeSeconds(r.ringAt.addingTimeInterval($0)))" } ?? ""
            if c.passed {
                // The answer establishes only itself and its time.
                return "I’m up \(FoilText.timeSeconds(r.ringAt.addingTimeInterval(c.at))) · check\(appt)\(rang)\(attemptName(a)) · both impressions kept"
            }
            return "Check\(appt) missed · no answer by \(at(c.at))\(rang)\(attemptName(a)) · mission one came back"
        case .checkObservation(_, let a):
            guard let o = map.checkSightings.first(where: { $0.attempt == a }) else { return FoilText.history(r) }
            return "\(evidenceName(o.evidence)) \(FoilText.timeSeconds(r.ringAt.addingTimeInterval(o.at))) · check for \(at(o.appointment))\(attemptName(a))"
        case .restart(_, let a):
            guard let s = map.segments.first(where: { $0.attempt == a }) else { return "Restarted chain" }
            let rang = map.holes.filter { $0.attempt == a && $0.known }.count
            let tail = rang == 0 ? "" : " · \(rang) backup\(rang == 1 ? "" : "s") rang"
            return (s.finished ? "Restarted chain · finished again \(at(s.to))" : "Restarted chain · not finished") + tail
        case .emergency:
            guard let cut = map.emergency else { return "Stopped" }
            let check = map.stoppedCheck.map { " · check for \(at($0)) cancelled" } ?? ""
            return "Stopped after \(WakeRecord.duration(cut)) · \(at(cut))\(check)"
        }
    }

    private static func rangCount(_ n: Int) -> String { n == 0 ? "" : " · \(n) backup\(n == 1 ? "" : "s") rang" }

    private static func evidenceName(_ e: RingEvidence?) -> String {
        switch e {
        case .stopped: "Stopped from the alarm"
        case .opened: "Opened from the alarm"
        case .confirmed: "Answered"
        case .emergency: "Emergency stop"
        default: "Seen ringing"
        }
    }

    private func readout(_ t: Trace, _ pick: Pick) -> some View {
        let r = t.record
        let detail = Self.detail(r, pick)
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
