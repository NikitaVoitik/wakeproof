import SwiftUI

/// The fold wedged open at a contact: time slides under the held point; around it
/// the dated edge, the weekday leaves, the label, the Off shim, the backup
/// accordion, the prise into the contact, Discard and the Erase perforation.
struct FoilMakeOverlay: View {
    @Bindable var sheet: FoilSheet
    @FocusState private var labelFocused: Bool
    @State private var discardPull: CGFloat = 0
    @State private var shimDrag: CGFloat = 0
    @State private var leafDrag: [Weekday: CGSize] = [:]
    @State private var eraseDrag: CGFloat = 0
    @State private var prise: CGFloat = 0
    @State private var secondDrag: CGFloat?
    @State private var endDrag: CGFloat?
    @State private var dateDetent: Int?

    var body: some View {
        if let draft = sheet.draft {
            content(draft)
        }
    }

    private var size: CGSize { sheet.size }

    @ViewBuilder
    private func content(_ draft: FoilDraft) -> some View {
        let a = CGPoint(x: draft.anchor.x, y: draft.anchor.y)
        let next = draft.next(now: sheet.now)
        ZStack(alignment: .topLeading) {
            fold(a)
            ridgeNumbers(draft, a)
            readout(draft, a, next: next)
            setEngraving(draft, a)
            discardTab
            datedEdge(draft)
            leaves(draft, a)
            shim(draft, a)
            priseLip(draft, a)
            accordion(draft, a)
            if !draft.isNew { erase(draft) }
        }
        .sensoryFeedback(.selection, trigger: dateDetent)
    }

    // MARK: The open fold and its ridges

    private func fold(_ a: CGPoint) -> some View {
        // The two lips of the open fold, above and below the held point.
        ZStack {
            ForEach([-1.0, 1.0], id: \.self) { s in
                Path { p in
                    p.move(to: CGPoint(x: 0, y: a.y + s * 150))
                    p.addQuadCurve(to: CGPoint(x: size.width, y: a.y + s * 150), control: CGPoint(x: a.x, y: a.y + s * 70))
                }
                .stroke(LinearGradient(colors: [.black.opacity(0.0), .black.opacity(0.55), .black.opacity(0.0)],
                                       startPoint: .leading, endPoint: .trailing), lineWidth: 10)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: a.y + s * 150 - 3))
                    p.addQuadCurve(to: CGPoint(x: size.width, y: a.y + s * 150 - 3), control: CGPoint(x: a.x, y: a.y + s * 70 - 3))
                }
                .stroke(FoilInk.bone.opacity(0.18), lineWidth: 1)
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func ridgeNumbers(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        if sheet.minutesOpen {
            // Sixty minute ridges, 12 points apart, numbered beside the held point.
            let m = draft.minuteOfDay
            ForEach(-6...6, id: \.self) { k in
                let mm = ((m + k) % 1440 + 1440) % 1440
                Text(k == 0 ? FoilText.time(mm / 60, mm % 60) : String(format: ":%02d", mm % 60))
                    .font(.foilMono(k == 0 ? 13 : 10, k == 0 ? .bold : .regular))
                    .engraved(k == 0 ? FoilInk.bone : FoilInk.boneFaint)
                    .fixedSize()
                    .position(x: a.x + 58, y: a.y + CGFloat(k) * 12)
            }
            .allowsHitTesting(false)
            Text("−1").font(.foil(10)).engraved(FoilInk.boneFaint).position(x: a.x - 30, y: a.y - 44).allowsHitTesting(false)
            Text("+1").font(.foil(10)).engraved(FoilInk.boneFaint).position(x: a.x - 30, y: a.y + 44).allowsHitTesting(false)
        } else {
            // The hour comb: sweep across it to move through hours; pull down to open the hour.
            let h = draft.config.hour
            ForEach(-4...4, id: \.self) { k in
                let hh = ((h + k) % 24 + 24) % 24
                Text(String(format: "%02d", hh))
                    .font(.foilMono(k == 0 ? 15 : 11, k == 0 ? .bold : .regular))
                    .engraved(k == 0 ? FoilInk.bone : FoilInk.boneFaint.opacity(1 - Double(abs(k)) * 0.15))
                    .position(x: a.x + CGFloat(k) * 40, y: a.y + 42)
            }
            .allowsHitTesting(false)
            Text("sweep for hours · pull down for minutes")
                .font(.foil(10)).tracking(0.4)
                .engraved(FoilInk.boneFaint)
                .fixedSize()
                .position(x: min(max(a.x, 120), size.width - 120), y: a.y + 64)
                .allowsHitTesting(false)
        }
    }

    // MARK: Readout and label

    private func readout(_ draft: FoilDraft, _ a: CGPoint, next: Date?) -> some View {
        let resolved = draft.resolved(now: sheet.now)
        let dateText = (next ?? Date()).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        // Above the held point; when the point is held near the top, below the whole stack instead.
        let above = a.y - 128
        let y = above >= sheet.safeTop + 92 ? above : min(a.y + 196, size.height - 150)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(dateText) · \(FoilText.time(draft.config.hour, draft.config.minute))")
                    .font(.foilMono(26, .light))
                    .engraved()
                    .contentTransition(.numericText())
                    .fixedSize()
                // The blank inscription beside the time: type straight into the foil.
                TextField("", text: Binding(get: { sheet.draft?.config.label ?? "" },
                                            set: { v in sheet.updateDraft { $0.config.label = String(v.prefix(32)) } }),
                          prompt: Text("label").foregroundStyle(FoilInk.boneFaint))
                    .font(.foil(17, .regular))
                    .foregroundStyle(FoilInk.amber)
                    .focused($labelFocused)
                    .submitLabel(.done)
                    .frame(width: 120)
                    .padding(.vertical, 4)
                    .overlay(alignment: .bottom) { Rectangle().fill(FoilInk.boneFaint).frame(height: 0.5) }
                    .accessibilityLabel("Label")
            }
            Text(FoilText.schedule(resolved, now: sheet.now))
                .font(.foil(13))
                .engraved(sheet.datePrompt ? FoilInk.amber : FoilInk.boneDim)
                .fixedSize()
            if sheet.datePrompt {
                Text("Spent · choose its next date on the dated edge")
                    .font(.foil(11)).engraved(FoilInk.amber).fixedSize()
            }
        }
        .fixedSize()
        .position(x: min(max(a.x + 30, size.width / 2), size.width - 160), y: y)
    }

    private func setEngraving(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        // The original dent, now engraved: press it to seal. (The press itself is read
        // raw by the sheet so its final slip can be kept.)
        VStack(spacing: 0) {
            Text("Set \(FoilText.time(draft.config.hour, draft.config.minute))")
                .font(.foilMono(11, .bold)).tracking(0.6)
                .engraved(FoilInk.amber)
            if sheet.holdingAnchor {
                Text("lift, then press").font(.foil(9)).engraved(FoilInk.boneFaint)
            }
        }
        .fixedSize()
        .position(x: a.x, y: a.y - 30)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Set \(FoilText.time(draft.config.hour, draft.config.minute))")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { sheet.commit(print: nil) }
    }

    // MARK: Discard

    private var discardTab: some View {
        let pull = discardPull
        return ZStack(alignment: .topLeading) {
            // Torn edges that come apart as you pull.
            Path { p in
                p.move(to: CGPoint(x: 0, y: sheet.safeTop + 30))
                for i in 0..<8 { p.addLine(to: CGPoint(x: CGFloat(i) * 12 + 6, y: sheet.safeTop + 30 + (i % 2 == 0 ? 5 : -2) - pull * 0.3)) }
            }
            .stroke(FoilInk.boneFaint, lineWidth: 0.8)
            Text("Discard")
                .font(.foil(13, .semibold)).tracking(0.8)
                .engraved(pull > 50 ? FoilInk.cut : FoilInk.boneDim)
                .padding(10)
                .contentShape(.rect)
                .offset(x: 14 - pull * 0.6, y: sheet.safeTop + 34 - pull * 0.3)
                .gesture(DragGesture(minimumDistance: 4)
                    .onChanged { v in discardPull = max(-v.translation.width, -v.translation.height, 0) }
                    .onEnded { _ in
                        if discardPull > 60 { sheet.discard() }
                        withAnimation(.snappy) { discardPull = 0 }
                    })
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Pull the open edges apart to abandon this draft.")
                .accessibilityAction { sheet.discard() }
        }
    }

    // MARK: Date and repetition

    private func datedEdge(_ draft: FoilDraft) -> some View {
        let top = sheet.safeTop + 90
        let bottom = size.height - sheet.safeBottom - 150
        let step = (bottom - top) / 14
        return ZStack(alignment: .topLeading) {
            ForEach(0..<14, id: \.self) { d in
                let selected = !draft.config.repeats && draft.dayOffset == d
                Text(d == 0 ? "Today" : d == 1 ? "Tmrw" : sheet.startOfDay(d).formatted(.dateTime.weekday(.abbreviated).day()))
                    .font(.foil(9.5, selected ? .bold : .regular))
                    .engraved(selected ? FoilInk.amber : (sheet.datePrompt ? FoilInk.bone : FoilInk.boneFaint))
                    .fixedSize()
                    .position(x: size.width - 26, y: top + (CGFloat(d) + 0.5) * step)
            }
            Rectangle()
                .fill(.clear)
                .frame(width: 52, height: bottom - top)
                .contentShape(.rect)
                .position(x: size.width - 26, y: (top + bottom) / 2)
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let d = min(max(Int((v.location.y - top) / step), 0), 13)
                    if d != dateDetent || draft.config.repeats {
                        dateDetent = d
                        sheet.updateDraft { $0.config.weekdays = []; $0.dayOffset = d }
                        sheet.leavesOpen = false
                    }
                })
                .accessibilityElement()
                .accessibilityLabel("Date")
                .accessibilityValue(draft.config.repeats ? "Every week" : sheet.startOfDay(draft.dayOffset).formatted(date: .complete, time: .omitted))
                .accessibilityAdjustableAction { dir in
                    sheet.updateDraft { $0.config.weekdays = []; $0.dayOffset = max(0, min(13, $0.dayOffset + (dir == .increment ? 1 : -1))) }
                }
            // The edge marked Every week: turn it to expose the weekday leaves.
            Button {
                withAnimation(.snappy) { sheet.leavesOpen.toggle() }
                FoilHaptics.knock()
            } label: {
                Text("Every week")
                    .font(.foil(11, .semibold)).tracking(0.6)
                    .engraved(draft.config.repeats || sheet.leavesOpen ? FoilInk.amber : FoilInk.boneDim)
                    .rotationEffect(.degrees(-90))
                    .frame(width: 44, height: 110)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .position(x: size.width - 24, y: bottom + 64)
            .accessibilityValue(sheet.leavesOpen ? "open" : "closed")
        }
    }

    @ViewBuilder
    private func leaves(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        if sheet.leavesOpen || draft.config.repeats {
            let days = Weekday.mondayFirst
            ForEach(Array(days.enumerated()), id: \.element) { i, day in
                let on = draft.config.weekdays.contains(day)
                // Wanted leaves sit slipped under the held point, fanned; the rest wait by the edge.
                let home = CGPoint(x: size.width - 86, y: sheet.safeTop + 130 + CGFloat(i) * 46)
                let wanted = days.filter { draft.config.weekdays.contains($0) }
                let j = CGFloat(wanted.firstIndex(of: day) ?? 0), n = CGFloat(max(wanted.count, 1))
                let fanX = min(max(a.x, 16 + n * 16), size.width - 60 - n * 16)
                let under = CGPoint(x: fanX + (j - (n - 1) / 2) * 32, y: a.y + 96 + CGFloat(Int(j) % 2) * 6)
                let base = on ? under : home
                let drag = leafDrag[day] ?? .zero
                if sheet.leavesOpen || on {
                    Text(FoilText.weekdayShort(day))
                        .font(.foil(on ? 10 : 13, .semibold))
                        .engraved(on ? FoilInk.amber : FoilInk.bone)
                        .frame(width: on ? 30 : 52, height: on ? 22 : 36)
                        .background(
                            UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2, bottomTrailingRadius: 9, topTrailingRadius: 9)
                                .fill(FoilInk.violet.opacity(0.92))
                                .shadow(color: .black.opacity(0.6), radius: 3, x: -1, y: 2)
                        )
                        .position(x: base.x + drag.width, y: base.y + drag.height)
                        .gesture(DragGesture(minimumDistance: 3)
                            .onChanged { v in leafDrag[day] = v.translation }
                            .onEnded { v in
                                let end = CGPoint(x: base.x + v.translation.width, y: base.y + v.translation.height)
                                let nearAnchor = hypot(end.x - a.x, end.y - a.y) < 90
                                if !on, nearAnchor { toggle(day, true) }
                                if on, hypot(v.translation.width, v.translation.height) > 50, !nearAnchor { toggle(day, false) }
                                withAnimation(.snappy) { leafDrag[day] = .zero }
                            })
                        .onTapGesture { toggle(day, !on) }
                        .accessibilityLabel(FoilText.weekdayName(day))
                        .accessibilityValue(on ? "under the held point" : "out")
                        .accessibilityAddTraits(.isButton)
                }
            }
        }
    }

    private func toggle(_ day: Weekday, _ on: Bool) {
        sheet.updateDraft { d in
            if on { d.config.weekdays.insert(day) } else { d.config.weekdays.remove(day) }
        }
        sheet.datePrompt = false
        on ? FoilHaptics.knock() : FoilHaptics.slip()
    }

    // MARK: Off shim

    private func shim(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        let inserted = !draft.config.enabled
        let restX = a.x - (inserted ? 4 : 78)
        return ZStack {
            if inserted {
                // Daylight through the gap.
                Ellipse()
                    .fill(RadialGradient(colors: [FoilInk.daylight.opacity(0.35), .clear], center: .center, startRadius: 1, endRadius: 40))
                    .frame(width: 90, height: 34)
                    .position(x: a.x, y: a.y + 6)
                    .allowsHitTesting(false)
            }
            HStack(spacing: 4) {
                Rectangle().fill(FoilInk.daylight.opacity(0.8)).frame(width: 36, height: 2.5)
                Text("Off").font(.foil(10, .bold)).tracking(1)
            }
            .engraved(inserted ? FoilInk.daylight : FoilInk.boneDim)
            .padding(8)
            .contentShape(.rect)
            .position(x: restX + shimDrag - 10, y: a.y + 12)
            .gesture(DragGesture(minimumDistance: 3)
                .onChanged { v in shimDrag = v.translation.width }
                .onEnded { v in
                    if !inserted, v.translation.width > 40 { sheet.setShim(true) }
                    if inserted, v.translation.width < -40 { sheet.setShim(false) }
                    withAnimation(.snappy) { shimDrag = 0 }
                })
            .onTapGesture { sheet.setShim(!inserted) }
            .accessibilityLabel("Off shim")
            .accessibilityValue(inserted ? "slipped in, alarm off" : "withdrawn, alarm on")
            .accessibilityAddTraits(.isButton)
        }
    }

    // MARK: Into the contact

    private func priseLip(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        let n = draft.config.missionSteps.count
        let names = draft.config.missionSteps.map { FoilSpec.name($0.kind) }.joined(separator: " · ")
        return VStack(spacing: 1) {
            Text("Prise open").font(.foil(11, .semibold)).tracking(0.6)
            Text("\(n) layer\(n == 1 ? "" : "s") · \(names)").font(.foil(9.5)).lineLimit(1)
        }
        .engraved(FoilInk.boneDim)
        .fixedSize()
        .padding(8)
        .contentShape(.rect)
        .offset(y: prise * 0.5)
        .position(x: min(max(a.x, 90), size.width - 110), y: min(a.y + (sheet.leavesOpen || draft.config.repeats ? 138 : 92), size.height - 170))
        .gesture(DragGesture(minimumDistance: 2)
            .onChanged { v in prise = max(v.translation.height, 0) }
            .onEnded { _ in
                if prise > 30 { sheet.openChain() }
                withAnimation(.snappy) { prise = 0 }
            })
        .simultaneousGesture(MagnifyGesture().onEnded { v in if v.magnification > 1.2 { sheet.openChain() } })
        .onTapGesture { sheet.openChain() }
        .accessibilityLabel("Prise open the contact: missions")
        .accessibilityValue(names)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Backups: the actual future rings

    private func accordion(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        let state = FoilAccordion.state(of: draft.config)
        let left = a.x > size.width / 2
        let x = left ? max(a.x - 150, 40) : min(a.x + 130, size.width - 110)
        let top = a.y - 10
        let second = secondDrag ?? (state.interval.map { FoilAccordion.distance(forInterval: $0) } ?? 0)
        let interval = FoilAccordion.interval(forDistance: second)
        let travel = endDrag ?? FoilAccordion.travel(for: state.count)
        let count = FoilAccordion.count(forTravel: travel)
        let times = interval.map { FoilAccordion.impressions(hour: draft.config.hour, minute: draft.config.minute, interval: $0, count: count, limit: 20) } ?? []
        let endY = top + second + min(travel, 260) * 0.75
        return ZStack(alignment: .topLeading) {
            // The main impression.
            Circle().fill(FoilInk.carbon).frame(width: 12, height: 12).position(x: x, y: top)
            if interval != nil {
                // The accordion: compressed impressions between the second one and the end.
                ForEach(Array(times.enumerated()), id: \.offset) { i, m in
                    let f = times.count > 1 ? CGFloat(i) / CGFloat(times.count - 1) : 0
                    let y = top + second + (endY - top - second) * f
                    Capsule().fill(FoilInk.carbon.opacity(0.9))
                        .frame(width: 16 - CGFloat(i % 2) * 4, height: 3)
                        .position(x: x + (i % 2 == 0 ? -3 : 3), y: y)
                    if i < 3 || i == times.count - 1 {
                        Text(FoilText.time(m / 60, m % 60)).font(.foilMono(10)).engraved(FoilInk.boneDim)
                            .fixedSize()
                            .position(x: x + (left ? -32 : 32), y: y)
                    }
                }
                Path { p in p.move(to: CGPoint(x: x, y: top + 6)); p.addLine(to: CGPoint(x: x, y: endY)) }
                    .stroke(FoilInk.boneFaint, style: StrokeStyle(lineWidth: 0.6, dash: [2, 3]))
            }
            // The second impression, pulled out of the main one: its distance sets the interval.
            Circle()
                .strokeBorder(FoilInk.bone.opacity(0.7), lineWidth: 1.2)
                .background(Circle().fill(FoilInk.violetDeep))
                .frame(width: 22, height: 22)
                .padding(14)
                .contentShape(Circle())
                .position(x: x, y: top + max(second, 14))
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { v in
                        let base = state.interval.map { FoilAccordion.distance(forInterval: $0) } ?? 0
                        let d = min(max(base + v.translation.height, 0), FoilAccordion.distance(forInterval: 5) + 10)
                        if FoilAccordion.interval(forDistance: d) != FoilAccordion.interval(forDistance: secondDrag ?? base) { FoilHaptics.detent() }
                        secondDrag = d
                    }
                    .onEnded { _ in
                        let i = FoilAccordion.interval(forDistance: secondDrag ?? 0)
                        sheet.updateDraft { FoilAccordion.apply(interval: i, count: count, to: &$0.config) }
                        secondDrag = nil
                    })
                .accessibilityLabel("Backup interval")
                .accessibilityValue(interval.map { "\($0) minutes" } ?? "no backups")
                .accessibilityAdjustableAction { dir in
                    let cur = state.interval ?? 0
                    let n = min(max(cur + (dir == .increment ? 1 : -1), 0), 5)
                    sheet.updateDraft { FoilAccordion.apply(interval: n == 0 ? nil : n, count: state.count, to: &$0.config) }
                }
            if interval != nil {
                // The end of the accordion: draw it to the count, or through Until done.
                VStack(spacing: 1) {
                    Image(systemName: "chevron.compact.down").font(.system(size: 14, weight: .semibold))
                    Text(FoilAccordion.label(interval: interval, count: count)).font(.foil(10.5, .semibold))
                    if travel > FoilAccordion.travel(for: .fixed(20)) - 6 {
                        Text(count == .untilDone ? "detent: Until done" : "pull through: Until done").font(.foil(9)).opacity(0.7)
                    }
                }
                .engraved(count == .untilDone ? FoilInk.amber : FoilInk.bone)
                .fixedSize()
                .padding(6)
                .contentShape(.rect)
                .position(x: x, y: endY + 26)
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { v in
                        let base = FoilAccordion.travel(for: state.count)
                        let t = max(base + v.translation.height / 0.75, 0)
                        if FoilAccordion.count(forTravel: t) != FoilAccordion.count(forTravel: endDrag ?? base) { FoilHaptics.detent() }
                        endDrag = min(t, FoilAccordion.travel(for: .untilDone) + 20)
                    }
                    .onEnded { _ in
                        let c = FoilAccordion.count(forTravel: endDrag ?? 0)
                        sheet.updateDraft { FoilAccordion.apply(interval: interval, count: c, to: &$0.config) }
                        endDrag = nil
                    })
                .accessibilityLabel("Backups")
                .accessibilityValue(FoilAccordion.label(interval: interval, count: count))
                .accessibilityAdjustableAction { dir in
                    let next: FoilAccordion.Count
                    switch (state.count, dir) {
                    case (.fixed(let n), .increment): next = n >= 20 ? .untilDone : .fixed(n + 1)
                    case (.fixed(let n), _): next = .fixed(max(n - 1, 1))
                    case (.untilDone, .increment): next = .untilDone
                    case (.untilDone, _): next = .fixed(20)
                    }
                    sheet.updateDraft { FoilAccordion.apply(interval: interval, count: next, to: &$0.config) }
                }
            } else {
                Text("pull out a backup").font(.foil(9.5)).engraved(FoilInk.boneFaint).fixedSize()
                    .position(x: x, y: top + 34).allowsHitTesting(false)
            }
        }
    }

    // MARK: Erase

    private func erase(_ draft: FoilDraft) -> some View {
        let lineY = size.height - sheet.safeBottom - 46
        let chipY = lineY - 44 + eraseDrag
        return ZStack(alignment: .topLeading) {
            Path { p in p.move(to: CGPoint(x: 24, y: lineY)); p.addLine(to: CGPoint(x: size.width - 24, y: lineY)) }
                .stroke(FoilInk.boneFaint, style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            Text("Erase \(draft.config.displayLabel)")
                .font(.foil(10.5, .medium)).tracking(0.6)
                .engraved(eraseDrag > 30 ? FoilInk.cut : FoilInk.boneFaint)
                .fixedSize()
                .position(x: size.width / 2, y: lineY + 14)
            // The labelled impression itself, peeled down through the perforation.
            Text("\(draft.config.timeText) · \(draft.config.displayLabel)")
                .font(.foil(12, .semibold))
                .engraved(FoilInk.carbonInk)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(FoilInk.carbon.opacity(0.85), in: .rect(cornerRadius: 8))
                .rotationEffect(.degrees(Double(eraseDrag) * 0.08))
                .fixedSize()
                .position(x: size.width / 2, y: chipY)
                .gesture(DragGesture(minimumDistance: 3)
                    .onChanged { v in eraseDrag = max(v.translation.height, 0) }
                    .onEnded { _ in
                        if eraseDrag > 44 { sheet.erase() }
                        withAnimation(.snappy) { eraseDrag = 0 }
                    })
                .accessibilityLabel("Erase \(draft.config.displayLabel)")
                .accessibilityHint("Peel the impression down through the perforation to delete. It can be pressed back.")
                .accessibilityAction { sheet.erase() }
        }
    }
}
