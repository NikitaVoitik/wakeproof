import SwiftUI

/// The fold wedged open at a contact: time slides under the held point; around it
/// the dated edge, the weekday leaves, the label, the Off shim, the backup
/// accordion, the prise into the contact, Discard and the Erase perforation.
struct FoilMakeOverlay: View {
    @Bindable var sheet: FoilSheet
    @FocusState private var labelFocused: Bool
    @State private var discardPull: CGFloat = 0
    @State private var shimDrag: CGFloat = 0
    @State private var eraseDrag: CGFloat = 0
    @State private var prise: CGFloat = 0
    @State private var secondDrag: CGFloat?
    @State private var endDrag: CGFloat?
    @State private var dateDetent: Int?
    @State private var backupsOpen = false
    @State private var stripScroll: CGFloat = 0
    @State private var stripScrollBase: CGFloat?
    @State private var keyboardTop: CGFloat?

    var body: some View {
        if let draft = sheet.draft {
            content(draft)
                .onAppear {
                    // Capture scenes: the backup section open, a peel half way, the label being typed.
                    if DebugScene.is("foil-edit") { backupsOpen = true }
                    if DebugScene.is("foil-peel") { eraseDrag = 150 }
                    if DebugScene.is("foil-label") { Task { try? await Task.sleep(for: .milliseconds(600)); labelFocused = true } }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
                    guard let r = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                    keyboardTop = r.minY < UIScreen.main.bounds.height - 1 ? r.minY : nil
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardTop = nil }
        }
    }

    private var size: CGSize { sheet.size }

    /// Room above the held point for the wedge's upper face; otherwise the wedge opens downward.
    private func opensUp(_ a: CGPoint) -> Bool { a.y - 132 >= sheet.safeTop + 70 }

    /// The lips' row: low on the glass, or up top when the hand is down there.
    private func lipsY(_ a: CGPoint) -> CGFloat {
        a.y > size.height - 290 ? sheet.safeTop + 86 : size.height - sheet.safeBottom - 104
    }

    @ViewBuilder
    private func content(_ draft: FoilDraft) -> some View {
        let a = CGPoint(x: draft.anchor.x, y: draft.anchor.y)
        let next = draft.next(now: sheet.now)
        ZStack(alignment: .topLeading) {
            // Leaves lie in the gap, their tips under the thumb, and slide under the faces:
            // never over the writing.
            wedge(a, part: .gap)
            leaves(draft, a)
            wedge(a, part: .faces)
            graduations(draft, a)
            face(draft, a, next: next)
            setEngraving(draft, a)
            shim(draft, a)
            discardTab
            datedEdge(draft)
            lips(draft, a)
            if backupsOpen { accordion(draft, a) }
            if !draft.isNew { erase(draft, a) }
        }
        .sensoryFeedback(.selection, trigger: dateDetent)
    }

    // MARK: The wedge

    /// The fold actually wedged open at the contact: a lit upper face, a shadowed lower face, the
    /// dark gap between them narrowing to the held point, with a grazing highlight on each lip.
    enum WedgePart { case gap, faces }

    @ViewBuilder
    private func wedge(_ a: CGPoint, part: WedgePart) -> some View {
        let up = opensUp(a)
        let s: CGFloat = up ? -1 : 1
        // The faces stop short of the dated edge so its rows (and the leaves' hinges) stay in view.
        let w = sheet.datedEdge.minX - 10
        let faceFar = a.y + s * 132, lipEdge = a.y + s * 46, lipIn = a.y + s * 12
        let lowFar = a.y - s * 70, lowEdge = a.y - s * 40
        let upper = Path { p in
            p.move(to: CGPoint(x: 0, y: faceFar)); p.addLine(to: CGPoint(x: w, y: faceFar))
            p.addLine(to: CGPoint(x: w, y: lipEdge))
            p.addQuadCurve(to: CGPoint(x: a.x + 26, y: lipIn), control: CGPoint(x: a.x + 90, y: lipEdge))
            p.addLine(to: CGPoint(x: a.x - 26, y: lipIn))
            p.addQuadCurve(to: CGPoint(x: 0, y: lipEdge), control: CGPoint(x: a.x - 90, y: lipEdge))
            p.closeSubpath()
        }
        let upperLip = Path { p in
            p.move(to: CGPoint(x: w, y: lipEdge))
            p.addQuadCurve(to: CGPoint(x: a.x + 26, y: lipIn), control: CGPoint(x: a.x + 90, y: lipEdge))
            p.addLine(to: CGPoint(x: a.x - 26, y: lipIn))
            p.addQuadCurve(to: CGPoint(x: 0, y: lipEdge), control: CGPoint(x: a.x - 90, y: lipEdge))
        }
        let lower = Path { p in
            p.move(to: CGPoint(x: 0, y: lowFar)); p.addLine(to: CGPoint(x: w, y: lowFar))
            p.addLine(to: CGPoint(x: w, y: lowEdge))
            p.addQuadCurve(to: CGPoint(x: a.x + 22, y: a.y - s * 8), control: CGPoint(x: a.x + 80, y: lowEdge))
            p.addLine(to: CGPoint(x: a.x - 22, y: a.y - s * 8))
            p.addQuadCurve(to: CGPoint(x: 0, y: lowEdge), control: CGPoint(x: a.x - 80, y: lowEdge))
            p.closeSubpath()
        }
        let gap = Path { p in
            p.move(to: CGPoint(x: 0, y: lipEdge)); p.addQuadCurve(to: CGPoint(x: a.x, y: a.y), control: CGPoint(x: a.x - 90, y: lipEdge))
            p.addQuadCurve(to: CGPoint(x: w, y: lipEdge), control: CGPoint(x: a.x + 90, y: lipEdge))
            p.addLine(to: CGPoint(x: w, y: lowEdge))
            p.addQuadCurve(to: CGPoint(x: a.x, y: a.y), control: CGPoint(x: a.x + 80, y: lowEdge))
            p.addQuadCurve(to: CGPoint(x: 0, y: lowEdge), control: CGPoint(x: a.x - 80, y: lowEdge))
            p.closeSubpath()
        }
        if part == .gap {
            gap.fill(LinearGradient(colors: [FoilInk.night, FoilInk.carbon.opacity(0.9)], startPoint: .leading, endPoint: .trailing))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
          ZStack {
            lower.fill(LinearGradient(colors: [FoilInk.violetDeep.opacity(0.94), FoilInk.violetDeep.opacity(0.0)],
                                      startPoint: UnitPoint(x: 0.5, y: up ? 0 : 1), endPoint: UnitPoint(x: 0.5, y: up ? 1 : 0)))
            upper.fill(LinearGradient(colors: [FoilInk.violet.opacity(0.0), FoilInk.violet.opacity(0.97), Color(red: 0.27, green: 0.23, blue: 0.33)],
                                      startPoint: UnitPoint(x: 0.5, y: up ? 0 : 1), endPoint: UnitPoint(x: 0.5, y: up ? 1 : 0)))
            // Contact shadow under the lip, then the narrow grazing highlight along it.
            upperLip.stroke(.black.opacity(0.7), style: StrokeStyle(lineWidth: 5, lineCap: .round)).blur(radius: 3).offset(y: -s * 3)
            upperLip.stroke(FoilInk.bone.opacity(0.55), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
            Ellipse().fill(.black.opacity(0.6)).frame(width: 70, height: 16).blur(radius: 6).position(x: a.x, y: a.y + s * 6)
          }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        }
    }

    // MARK: Graduations right at the held point

    @ViewBuilder
    private func graduations(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        let up = opensUp(a)
        if sheet.minutesOpen {
            // Sixty minute ridges, 12 points apart, numbered right beside the held point.
            let m = draft.minuteOfDay
            let side: CGFloat = a.x > size.width - 130 ? -1 : 1
            ForEach(-3...3, id: \.self) { k in
                let mm = ((m + k) % 1440 + 1440) % 1440
                HStack(spacing: 4) {
                    Rectangle().fill(k == 0 ? FoilInk.bone : FoilInk.boneFaint).frame(width: k == 0 ? 14 : (mm % 5 == 0 ? 10 : 6), height: k == 0 ? 1.4 : 0.8)
                    Text(k == 0 ? FoilText.time(mm / 60, mm % 60) : String(format: ":%02d", mm % 60))
                        .font(.foilMono(k == 0 ? 15 : 11, k == 0 ? .bold : .regular))
                }
                .engraved(k == 0 ? FoilInk.bone : FoilInk.boneDim)
                .fixedSize()
                .position(x: a.x + side * 62, y: a.y - CGFloat(k) * 12)
            }
            .allowsHitTesting(false)
        } else {
            // The hour comb at the finger: 40 points per hour, the same as the sweep.
            let h = draft.config.hour
            ForEach(-3...3, id: \.self) { k in
                let hh = ((h + k) % 24 + 24) % 24
                VStack(spacing: 2) {
                    Rectangle().frame(width: k == 0 ? 1.4 : 0.8, height: k == 0 ? 10 : 6)
                    Text(String(format: "%02d", hh)).font(.foilMono(k == 0 ? 15 : 11, k == 0 ? .bold : .regular))
                }
                .engraved(k == 0 ? FoilInk.bone : FoilInk.boneDim.opacity(1 - Double(abs(k)) * 0.18))
                .fixedSize()
                .position(x: a.x + CGFloat(k) * 40, y: a.y + (up ? 34 : -34))
            }
            .allowsHitTesting(false)
            if draft.isNew, draft.minuteOfDay == sheet.draftOpenedMinute {
                Text("sweep for hours · pull down for minutes")
                    .font(.foil(10)).tracking(0.4).engraved(FoilInk.boneFaint).fixedSize()
                    .position(x: min(max(a.x, 120), size.width - 120), y: a.y + (up ? 60 : -60))
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: The upper face: resolved date, time and label

    private func face(_ draft: FoilDraft, _ a: CGPoint, next: Date?) -> some View {
        let resolved = draft.resolved(now: sheet.now)
        let dateText = (next ?? Date()).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let up = opensUp(a)
        var y = up ? a.y - 92 : a.y + 92
        // With the keyboard open the working text rides just above it.
        if let kb = keyboardTop, y + 46 > kb - 8 { y = kb - 54 }
        return VStack(alignment: .leading, spacing: 3) {
            Text("\(dateText) · \(FoilText.time(draft.config.hour, draft.config.minute))")
                .font(.foilMono(26, .light))
                .engraved()
                .contentTransition(.numericText())
                .fixedSize()
            HStack(spacing: 10) {
                // The blank inscription on the face: type straight into the foil.
                TextField("", text: Binding(get: { sheet.draft?.config.label ?? "" },
                                            set: { v in sheet.updateDraft { $0.config.label = String(v.prefix(32)) } }),
                          prompt: Text("label").foregroundStyle(FoilInk.boneFaint))
                    .font(.foil(19, .regular))
                    .foregroundStyle(FoilInk.amber)
                    .focused($labelFocused)
                    .submitLabel(.done)
                    .frame(width: 180)
                    .padding(.vertical, 3)
                    .overlay(alignment: .bottom) { Rectangle().fill(FoilInk.boneFaint).frame(height: 0.5) }
                    .accessibilityLabel("Label")
                Text(FoilText.schedule(resolved, now: sheet.now))
                    .font(.foil(13))
                    .engraved(sheet.datePrompt ? FoilInk.amber : FoilInk.boneDim)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            if sheet.datePrompt {
                Text("Spent · choose its next date on the dated edge")
                    .font(.foil(11)).engraved(FoilInk.amber).fixedSize()
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background {
            if keyboardTop != nil { RoundedRectangle(cornerRadius: 6).fill(FoilInk.violet.opacity(0.96)) }
        }
        .frame(width: sheet.datedEdge.minX - 24, alignment: .leading)
        .position(x: 12 + (sheet.datedEdge.minX - 24) / 2, y: y)
    }

    private func setEngraving(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        // The original dent, now engraved: press it to seal. (The press itself is read
        // raw by the sheet so its final slip can be kept.)
        let side: CGFloat = sheet.minutesOpen && a.x > size.width - 130 ? 1 : -1
        return VStack(spacing: 0) {
            Text("Set \(FoilText.time(draft.config.hour, draft.config.minute))")
                .font(.foilMono(11, .bold)).tracking(0.6)
                .engraved(FoilInk.amber)
            if sheet.holdingAnchor {
                Text("lift, then press").font(.foil(9)).engraved(FoilInk.boneFaint)
            }
        }
        .fixedSize()
        .position(x: min(max(a.x + side * 66, 44), size.width - 44), y: a.y)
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

    private var edgeTop: CGFloat { sheet.safeTop + 90 }
    private var edgeBottom: CGFloat { size.height - sheet.safeBottom - 150 }
    private var edgeStep: CGFloat { (edgeBottom - edgeTop) / 14 }
    private func edgeRowY(_ d: Int) -> CGFloat { edgeTop + (CGFloat(d) + 0.5) * edgeStep }

    private func datedEdge(_ draft: FoilDraft) -> some View {
        // The highlight, the dented day and the saved date all come from the same resolved date.
        let resolvedDay = draft.resolvedDayOffset(now: sheet.now)
        return ZStack(alignment: .topLeading) {
            ForEach(0..<14, id: \.self) { d in
                let selected = !draft.config.repeats && resolvedDay == d
                Text(d == 0 ? "Today" : d == 1 ? "Tmrw" : sheet.startOfDay(d).formatted(.dateTime.weekday(.abbreviated).day()))
                    .font(.foil(9.5, selected ? .bold : .regular))
                    .engraved(selected ? FoilInk.amber : (sheet.datePrompt ? FoilInk.bone : FoilInk.boneFaint))
                    .fixedSize()
                    .position(x: size.width - 26, y: edgeRowY(d))
            }
            Rectangle()
                .fill(.clear)
                .frame(width: 52, height: edgeBottom - edgeTop)
                .contentShape(.rect)
                .position(x: size.width - 26, y: (edgeTop + edgeBottom) / 2)
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let d = min(max(Int((v.location.y - edgeTop) / edgeStep), 0), 13)
                    if d != dateDetent || draft.config.repeats {
                        dateDetent = d
                        sheet.updateDraft { $0.config.weekdays = []; $0.dayOffset = d }
                        sheet.leavesOpen = false
                    }
                })
                .accessibilityElement()
                .accessibilityLabel("Date")
                .accessibilityValue(draft.config.repeats ? "Every week"
                    : sheet.startOfDay(resolvedDay ?? draft.dayOffset).formatted(date: .complete, time: .omitted))
                .accessibilityAdjustableAction { dir in
                    sheet.updateDraft { $0.config.weekdays = []; $0.dayOffset = max(0, min(13, ($0.resolvedDayOffset(now: sheet.now) ?? $0.dayOffset) + (dir == .increment ? 1 : -1))) }
                }
            // The edge marked Every week: turn it to expose the weekday leaves hinged along it.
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
            .position(x: size.width - 24, y: edgeBottom + 64)
            .accessibilityValue(sheet.leavesOpen ? "open" : "closed")
        }
    }

    /// Each weekday's leaf is hinged from its own row on the dated edge (its next date this week).
    private func hinge(_ day: Weekday) -> CGPoint {
        let cal = Calendar.current
        let d = (0..<7).first { cal.component(.weekday, from: sheet.startOfDay($0)) == day.rawValue } ?? 0
        return CGPoint(x: size.width - 48, y: edgeRowY(d))
    }

    @ViewBuilder
    private func leaves(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        if sheet.leavesOpen || draft.config.repeats {
            let days = Weekday.mondayFirst
            let wanted = days.filter { draft.config.weekdays.contains($0) }
            ForEach(days, id: \.self) { day in
                let on = draft.config.weekdays.contains(day)
                let h = hinge(day)
                // Selected leaves swing so their tips slide beneath the thumb, a few points apart;
                // the others lie folded against the edge.
                let j = CGFloat(wanted.firstIndex(of: day) ?? 0), n = CGFloat(max(wanted.count, 1))
                // The tips end fanned in the open gap right beside the contact, slid under the thumb's edge.
                let tip = on ? CGPoint(x: a.x + 30 + j * 9, y: a.y - 3 + (j - (n - 1) / 2) * 3)
                             : CGPoint(x: h.x - 54, y: h.y + 4)
                if sheet.leavesOpen || on {
                    FoilLeaf(hinge: h, tip: tip, name: FoilText.weekdayShort(day), on: on)
                        .animation(.spring(response: 0.4, dampingFraction: 0.78), value: on)
                        .onTapGesture { toggle(day, !on) }
                        .gesture(DragGesture(minimumDistance: 6).onEnded { v in
                            let end = CGPoint(x: tip.x + v.translation.width, y: tip.y + v.translation.height)
                            let nearAnchor = hypot(end.x - a.x, end.y - a.y) < 90
                            if !on, nearAnchor { toggle(day, true) }
                            if on, !nearAnchor { toggle(day, false) }
                        })
                        .accessibilityElement()
                        .accessibilityLabel(FoilText.weekdayName(day))
                        .accessibilityValue(on ? "slid under the held point" : "folded against the edge")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { toggle(day, !on) }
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

    /// A thin plate slid in from the left edge under the dent: it lifts the impression off the
    /// glass far enough to show a slit of daylight beneath it.
    private func shim(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        let inserted = !draft.config.enabled
        let restX: CGFloat = inserted ? a.x - 34 : 10
        let x = min(max(restX + shimDrag, 10), a.x - 34)
        return ZStack(alignment: .topLeading) {
            if inserted {
                // The slit of daylight under the lifted dent.
                Capsule()
                    .fill(LinearGradient(colors: [FoilInk.daylight.opacity(0.0), FoilInk.daylight.opacity(0.95), FoilInk.daylight.opacity(0.0)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: 76, height: 3)
                    .shadow(color: FoilInk.daylight.opacity(0.7), radius: 5)
                    .position(x: a.x, y: a.y + 17)
                    .allowsHitTesting(false)
            }
            // The plate itself, its leading edge reaching under the dent.
            HStack(spacing: 6) {
                Text("Off").font(.foil(11, .bold)).tracking(1)
                    .engraved(inserted ? FoilInk.daylight : FoilInk.boneDim)
                Rectangle().fill(LinearGradient(colors: [FoilInk.daylight.opacity(0.25), FoilInk.daylight.opacity(inserted ? 0.9 : 0.45)],
                                                startPoint: .leading, endPoint: .trailing))
                    .frame(width: 34, height: 2.5)
            }
            .padding(.vertical, 14).padding(.trailing, 2)
            .contentShape(.rect)
            .fixedSize()
            .position(x: x + 26, y: a.y + 17)
            .gesture(DragGesture(minimumDistance: 3)
                .onChanged { v in shimDrag = v.translation.width }
                .onEnded { v in
                    if !inserted, v.translation.width > 40 { sheet.setShim(true) }
                    if inserted, v.translation.width < -40 { sheet.setShim(false) }
                    withAnimation(.snappy) { shimDrag = 0 }
                })
            .onTapGesture { sheet.setShim(!inserted) }
            .accessibilityLabel("Off shim")
            .accessibilityValue(inserted ? "slipped under the impression, alarm off" : "withdrawn, alarm on")
            .accessibilityAddTraits(.isButton)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: inserted)
    }

    // MARK: Lips

    /// The remaining operations, each on its own reachable lip; touching one reveals its detail.
    private func lips(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        let y = lipsY(a)
        let state = FoilAccordion.state(of: draft.config)
        let n = draft.config.missionSteps.count
        let names = draft.config.missionSteps.map { FoilSpec.name($0.kind) }.joined(separator: " · ")
        return ZStack(alignment: .topLeading) {
            lip(title: "Backups", detail: FoilAccordion.label(interval: state.interval, count: state.count), active: backupsOpen)
                .position(x: 82, y: y)
                .onTapGesture { withAnimation(.snappy) { backupsOpen.toggle(); stripScroll = 0 }; FoilHaptics.knock() }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens the backup impressions on the minute scale.")
            lip(title: "Prise open", detail: "\(n) layer\(n == 1 ? "" : "s") · \(names)", active: prise > 0)
                .offset(y: prise * 0.5)
                .position(x: min(size.width * 0.6, sheet.datedEdge.minX - 90), y: y)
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
    }

    private func lip(title: String, detail: String, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.foil(12, .semibold)).tracking(0.6)
            Text(detail).font(.foil(10)).lineLimit(1).opacity(0.8)
        }
        .engraved(active ? FoilInk.amber : FoilInk.boneDim)
        .frame(width: 132, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(alignment: .top) {
            // A lifted lip: a lit top edge and a short shadow beneath.
            VStack(spacing: 0) {
                Rectangle().fill(FoilInk.bone.opacity(active ? 0.5 : 0.25)).frame(height: 0.8)
                Rectangle().fill(LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom)).frame(height: 8)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    // MARK: Backups: the actual future rings, on one local scale

    /// Points per minute of the backup section: one scale for every impression.
    static let backupScale: CGFloat = 14

    /// The backup section opens along the wedge's gap, out of the held impression: every backup
    /// lands at its own minute on one scale; long chains scroll along it; past the twentieth there
    /// is a hard stop, and pulling through it seats Until done.
    private func accordion(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        let k = Self.backupScale
        let state = FoilAccordion.state(of: draft.config)
        let s: CGFloat = a.x < size.width - 170 ? 1 : -1
        let windowEnd = s > 0 ? sheet.datedEdge.minX - 18 : 18
        let window = abs(windowEnd - a.x)
        let interval: Int? = secondDrag != nil ? FoilAccordion.interval(forDistance: secondDrag! / k * FoilAccordion.pointsPerIntervalMinute) : state.interval
        let count: FoilAccordion.Count = {
            guard let interval, let endDrag else { return state.count }
            let step = CGFloat(interval) * k
            let n = Int((endDrag / step).rounded(.down))
            if n > 20 { return endDrag > 20 * step + 46 ? .untilDone : .fixed(20) }
            return .fixed(max(n, 1))
        }()
        let shown: Int = { if case .fixed(let n) = count { return n }; return 20 }()
        let length = interval.map { CGFloat($0 * shown) * k } ?? 0
        let scroll = max(stripScroll, endDrag.map { max($0 - window + 50, 0) } ?? 0)
        func x(_ minutes: CGFloat) -> CGFloat { a.x + s * (minutes * k - scroll) }
        let inWindow: (CGFloat) -> Bool = { xx in s > 0 ? (xx >= a.x + 8 && xx <= windowEnd) : (xx <= a.x - 8 && xx >= windowEnd) }
        let clampX: (CGFloat) -> CGFloat = { min(max($0, min(a.x, windowEnd)), max(a.x, windowEnd)) }
        return ZStack(alignment: .topLeading) {
            // The scale along the gap, one tick per minute.
            if let interval {
                ForEach(0...max(interval * shown, 1), id: \.self) { m in
                    let xx = x(CGFloat(m))
                    if inWindow(xx), m % interval != 0 {
                        Rectangle().fill(FoilInk.boneFaint).frame(width: 0.6, height: 5).position(x: xx, y: a.y - 9)
                    }
                }
                ForEach(1...max(shown, 1), id: \.self) { i in
                    let xx = x(CGFloat(i * interval))
                    if inWindow(xx) {
                        Ellipse().fill(FoilInk.night).frame(width: 9, height: 13)
                            .overlay(Ellipse().strokeBorder(FoilInk.bone.opacity(0.45), lineWidth: 0.7))
                            .position(x: xx, y: a.y)
                        let m = (draft.minuteOfDay + i * interval) % 1440
                        Text(FoilText.time(m / 60, m % 60)).font(.foilMono(9.5)).engraved(FoilInk.bone).fixedSize()
                            .position(x: xx, y: a.y + (i % 2 == 0 ? -20 : 20))
                    }
                }
            }
            // The second impression, pulled straight out of the main one.
            Circle()
                .strokeBorder(FoilInk.bone.opacity(0.8), lineWidth: 1.2)
                .background(Circle().fill(FoilInk.violetDeep))
                .frame(width: 20, height: 20)
                .padding(12)
                .contentShape(Circle())
                .position(x: interval.map { x(CGFloat($0)) } ?? a.x + s * 22, y: a.y)
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { v in
                        let base = CGFloat(state.interval ?? 0) * k
                        let d = min(max(base + s * v.translation.width, 0), 5 * k + 8)
                        let before: Int? = secondDrag != nil ? FoilAccordion.interval(forDistance: secondDrag! / k * FoilAccordion.pointsPerIntervalMinute) : state.interval
                        if FoilAccordion.interval(forDistance: d / k * FoilAccordion.pointsPerIntervalMinute) != before { FoilHaptics.detent() }
                        secondDrag = d
                    }
                    .onEnded { _ in
                        sheet.updateDraft { FoilAccordion.apply(interval: interval, count: state.count, to: &$0.config) }
                        secondDrag = nil
                    })
                .accessibilityLabel("Backup interval")
                .accessibilityValue(interval.map { "\($0) minutes" } ?? "no backups")
                .accessibilityAdjustableAction { dir in
                    let cur = state.interval ?? 0
                    let n = min(max(cur + (dir == .increment ? 1 : -1), 0), 5)
                    sheet.updateDraft { FoilAccordion.apply(interval: n == 0 ? nil : n, count: state.count, to: &$0.config) }
                }
            if let interval {
                let stopX = x(CGFloat(interval * 20)) + s * 30
                if inWindow(stopX) || count == .untilDone {
                    // The physical end stop beyond the twentieth impression.
                    Capsule().fill(count == .untilDone ? FoilInk.amber : FoilInk.bone.opacity(0.6))
                        .frame(width: 3, height: 30)
                        .position(x: clampX(stopX), y: a.y)
                        .allowsHitTesting(false)
                }
                VStack(spacing: 1) {
                    Rectangle().frame(width: 1.4, height: 14)
                    Text(FoilAccordion.label(interval: interval, count: count)).font(.foil(10, .semibold))
                    if count == .untilDone || shown >= 20 {
                        Text(count == .untilDone ? "seated past the stop" : "pull through the stop").font(.foil(9)).opacity(0.7)
                    }
                }
                .engraved(count == .untilDone ? FoilInk.amber : FoilInk.bone)
                .fixedSize()
                .padding(6)
                .contentShape(.rect)
                .position(x: clampX(x(CGFloat(interval * shown)) + s * 16), y: a.y + 40)
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { v in
                        let step = CGFloat(interval) * k
                        let base = CGFloat({ if case .fixed(let n) = state.count { return n }; return 21 }()) * step
                        let raw = max(base + s * v.translation.width, step)
                        let stop = 20 * step
                        let t = raw > stop ? stop + (raw - stop) * 0.45 : raw   // resistance at the stop
                        let old = endDrag
                        endDrag = t
                        if old.map({ Int($0 / step) != Int(t / step) }) ?? true { t > stop + 46 ? FoilHaptics.knock() : FoilHaptics.detent() }
                    }
                    .onEnded { _ in
                        sheet.updateDraft { FoilAccordion.apply(interval: interval, count: count, to: &$0.config) }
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
            }
            // Scroll along the scale: drag the gap itself.
            Rectangle().fill(.clear).frame(width: window, height: 26).contentShape(.rect)
                .position(x: (a.x + windowEnd) / 2 + s * 30, y: a.y - 22)
                .gesture(DragGesture(minimumDistance: 6)
                    .onChanged { v in
                        let base = stripScrollBase ?? stripScroll
                        stripScrollBase = base
                        stripScroll = min(max(base - s * v.translation.width, 0), max(length - window + 60, 0))
                    }
                    .onEnded { _ in stripScrollBase = nil })
                .accessibilityHidden(true)
        }
    }

    // MARK: Erase

    /// The labelled ridge peels from where it actually is, down through the perforation, leaving
    /// its void in the sheet.
    private func erase(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        let lineY = size.height - sheet.safeBottom - 46
        let travel = max(lineY - a.y, 1)
        let f = min(eraseDrag / travel, 1)
        let chip = CGPoint(x: a.x + (size.width / 2 - a.x) * f, y: a.y + eraseDrag)
        return ZStack(alignment: .topLeading) {
            Path { p in p.move(to: CGPoint(x: 24, y: lineY)); p.addLine(to: CGPoint(x: size.width - 24, y: lineY)) }
                .stroke(FoilInk.boneFaint, style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            Text("Perforation · peel \(draft.config.displayLabel) down through it to erase")
                .font(.foil(10.5, .medium)).tracking(0.4)
                .engraved(eraseDrag > travel * 0.6 ? FoilInk.cut : FoilInk.boneFaint)
                .fixedSize()
                .position(x: size.width / 2, y: lineY + 14)
            if eraseDrag > 2 {
                // The void left where the ridge was.
                FoilVoid(label: draft.config.displayLabel, time: draft.config.timeText)
                    .position(x: a.x, y: a.y)
                    .allowsHitTesting(false)
            }
            // The ridge itself, lifting from its own place as it peels.
            FoilRidgePiece(time: draft.config.timeText, label: draft.config.displayLabel, curl: f)
                .position(chip)
                .opacity(eraseDrag > 2 ? 1 : 0.001)
                .allowsHitTesting(false)
            // Grip: the impression's trailing edge, just below the held point.
            Rectangle().fill(.clear).frame(width: 120, height: 30).contentShape(.rect)
                .position(x: a.x, y: a.y + 30 + eraseDrag)
                .gesture(DragGesture(minimumDistance: 8)
                    .onChanged { v in
                        guard !sheet.holdingAnchor else { return }
                        eraseDrag = max(v.translation.height, 0)
                    }
                    .onEnded { _ in
                        if eraseDrag > travel * 0.85 { sheet.erase(at: a) }
                        withAnimation(.snappy) { eraseDrag = 0 }
                    })
                .accessibilityLabel("Erase \(draft.config.displayLabel)")
                .accessibilityHint("Peel the impression down through the perforation to delete. It can be pressed back.")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { sheet.erase(at: a) }
        }
    }
}

/// A weekday leaf: a long tapered flap hinged at its date row, its tip slid under the thumb.
/// Every selected leaf carries the same crease at its tip.
struct FoilLeaf: View {
    let hinge: CGPoint
    var tip: CGPoint
    let name: String
    let on: Bool

    var body: some View {
        let dx = tip.x - hinge.x, dy = tip.y - hinge.y
        let len = max(hypot(dx, dy), 1)
        let angle = Angle(radians: atan2(dy, dx))
        ZStack {
            LeafShape(hinge: hinge, tip: tip)
                .fill(LinearGradient(colors: [FoilInk.violet, Color(red: 0.25, green: 0.21, blue: 0.31)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.65), radius: 3, x: 0, y: 2)
            LeafShape(hinge: hinge, tip: tip)
                .stroke(FoilInk.bone.opacity(0.28), lineWidth: 0.6)
            if on {
                // The shared crease pressed into the tip under the thumb.
                Path { p in
                    let c = CGPoint(x: tip.x - dx / len * 16, y: tip.y - dy / len * 16)
                    let nx = -dy / len * 6, ny = dx / len * 6
                    p.move(to: CGPoint(x: c.x + nx, y: c.y + ny)); p.addLine(to: CGPoint(x: c.x - nx, y: c.y - ny))
                }
                .stroke(FoilInk.amber.opacity(0.9), lineWidth: 1.2)
            }
            Text(name)
                .font(.foil(on ? 11 : 12, .semibold))
                .engraved(on ? FoilInk.amber : FoilInk.bone)
                .fixedSize()
                .rotationEffect(abs(angle.degrees) > 90 ? angle + .degrees(180) : angle)
                .position(x: hinge.x + dx * min(24 / len, 0.5), y: hinge.y + dy * min(24 / len, 0.5))
        }
        .contentShape(LeafShape(hinge: hinge, tip: tip, pad: 10))
    }
}

struct LeafShape: Shape {
    var hinge: CGPoint
    var tip: CGPoint
    var pad: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(tip.x, tip.y) }
        set { tip = CGPoint(x: newValue.first, y: newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let dx = tip.x - hinge.x, dy = tip.y - hinge.y
        let len = max(hypot(dx, dy), 1)
        let nx = -dy / len, ny = dx / len
        let wh: CGFloat = 11 + pad, wt: CGFloat = 4 + pad
        return Path { p in
            p.move(to: CGPoint(x: hinge.x + nx * wh, y: hinge.y + ny * wh))
            p.addLine(to: CGPoint(x: tip.x + nx * wt, y: tip.y + ny * wt))
            p.addQuadCurve(to: CGPoint(x: tip.x - nx * wt, y: tip.y - ny * wt), control: CGPoint(x: tip.x + dx / len * 6, y: tip.y + dy / len * 6))
            p.addLine(to: CGPoint(x: hinge.x - nx * wh, y: hinge.y - ny * wh))
            p.closeSubpath()
        }
    }
}

/// The ridge as a loose piece of foil: its time and label, curling as it peels.
struct FoilRidgePiece: View {
    let time: String
    let label: String
    var curl: CGFloat = 0
    var body: some View {
        HStack(spacing: 6) {
            Text(time).font(.foilMono(13, .semibold))
            Text(label).font(.foil(12, .medium))
        }
        .engraved(FoilInk.bone)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background {
            Capsule().fill(LinearGradient(colors: [Color(red: 0.30, green: 0.26, blue: 0.36), FoilInk.violet], startPoint: .top, endPoint: .bottom))
                .overlay(Capsule().strokeBorder(FoilInk.bone.opacity(0.3), lineWidth: 0.6))
                .shadow(color: .black.opacity(0.7), radius: 4 + curl * 6, x: 0, y: 2 + curl * 6)
        }
        .rotation3DEffect(.degrees(Double(curl) * 28), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.6)
        .fixedSize()
    }
}

/// The matching void: a ridge-shaped hole in the sheet showing the carbon beneath.
struct FoilVoid: View {
    let label: String
    let time: String
    var body: some View {
        HStack(spacing: 6) {
            Text(time).font(.foilMono(13, .semibold))
            Text(label).font(.foil(12, .medium))
        }
        .hidden()
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background {
            Capsule().fill(FoilInk.night)
                .overlay(Capsule().strokeBorder(LinearGradient(colors: [.black, FoilInk.bone.opacity(0.35)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
                .shadow(color: .black, radius: 3, x: 0, y: -1)
        }
        .fixedSize()
    }
}
