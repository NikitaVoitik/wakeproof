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
    /// The backup summary's measured size: its room is reserved inside the strip.
    @State private var summarySize = CGSize(width: 150, height: 30)
    @State private var keyboardTop: CGFloat?
    /// Capture only: the keyboard stood in at its real height (a simulator with a hardware keyboard).
    @State private var debugKeyboard = false
    /// A leaf being carried: its tip follows the finger.
    @State private var leafDrag: (day: Weekday, offset: CGSize)?

    var body: some View {
        if let draft = sheet.draft {
            content(draft)
                .onAppear {
                    // Capture scenes: the backup section open, a peel half way, the label being typed.
                    if DebugScene.is("foil-edit") { backupsOpen = true }
                    if DebugScene.is("foil-peel") { eraseDrag = 150 }
                    if DebugScene.is("foil-label") || DebugScene.is("foil-label-high") || DebugScene.is("foil-label-low") {
                        Task {
                            try? await Task.sleep(for: .milliseconds(600))
                            labelFocused = true
                            // A simulator with a hardware keyboard raises no keys: stand the keyboard
                            // in at its real height so the capture shows the face reaching it.
                            try? await Task.sleep(for: .milliseconds(900))
                            if keyboardTop == nil {
                                debugKeyboard = true
                                keyboardTop = size.height - FoilKeyboardFaceLayout.debugKeyboardHeight
                                // The Emergency strip rides on the stand-in keys as on real ones.
                                sheet.standInKeyboard = FoilKeyboardFaceLayout.debugKeyboardHeight
                            }
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
                    guard !debugKeyboard, let r = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                    keyboardTop = r.minY < UIScreen.main.bounds.height - 1 ? r.minY : nil
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                    if !debugKeyboard { keyboardTop = nil }
                }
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
            // Editing backups exposes a clear strip along the gap: the weekday leaves and the hour
            // comb tuck away so every backup's clock inscription stands clear.
            if !backupsOpen { leaves(draft, a) }
            wedge(a, part: .faces)
            if !backupsOpen { graduations(draft, a) }
            // While the piece peels, its inscription goes with it: the face no longer carries it.
            face(draft, a, next: next).opacity(eraseDrag > 2 ? 0 : 1)
            setEngraving(draft, a).opacity(eraseDrag > 2 ? 0 : 1)
            // The weekday names sit at their hinges above everything that slides over the leaves.
            if !backupsOpen { leafNames(draft) }
            shim(draft, a)
            discardTab(a)
            datedEdge(draft)
            // The secondary lips step aside while the keyboard is up (the label is being typed).
            if keyboardTop == nil { lips(draft, a) }
            if backupsOpen { accordion(draft, a) }
            if !draft.isNew { erase(draft, a) }
            if debugKeyboard, let kb = keyboardTop {
                // Capture stand-in for the system keyboard (dark, at its real height).
                Rectangle().fill(Color(white: 0.11)).frame(width: size.width, height: size.height - kb)
                    .overlay(alignment: .top) { Text("keyboard").font(.foil(10)).foregroundStyle(.white.opacity(0.25)).padding(.top, 10) }
                    .position(x: size.width / 2, y: kb + (size.height - kb) / 2)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(.named(Self.space))
        .sensoryFeedback(.selection, trigger: dateDetent)
    }

    static let space = "foilMake"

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
        // The three strings come from the one place Erase also reads them.
        let strings = FoilFaceStrings.of(draft, now: sheet.now)
        let up = opensUp(a)
        // The face's own room: it grows away from the held point (upward when it opens up), so the
        // date, the complete recurrence and the label wrap without reaching the lips.
        var edge = up ? a.y - 50 : a.y + 50
        var growsUp = up
        let room = FoilKeyboardFaceLayout.room
        // With the keyboard open the face carries its three lines down onto the keyboard-facing
        // section: the working text rides just above the keys, from a high or a low hold alike.
        // While a morning is outstanding its Emergency strip rides on the keys: the lines stand
        // above the strip's actual top, not behind it.
        let kbFace = keyboardTop.map { FoilKeyboardFaceLayout(anchorY: a.y, keyboardTop: $0, safeTop: sheet.safeTop,
                                                              emergency: sheet.outstandingMorning != nil) }
        if let kbFace { edge = kbFace.textBottom; growsUp = true }
        return VStack(alignment: .leading, spacing: 3) {
            Text(strings.dateLine)
                .font(.foilMono(26, .light))
                .engraved()
                .contentTransition(.numericText())
                .fixedSize()
                // Each engraved line is measured where it stands: Erase cuts around exactly these.
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { sheet.faceDateFrame = $0 }
            // The blank inscription on the face: type straight into the foil.
            TextField("", text: Binding(get: { sheet.draft?.config.label ?? "" },
                                        set: { v in sheet.updateDraft { $0.config.label = String(v.prefix(32)) } }),
                      prompt: Text("label").foregroundStyle(FoilInk.boneFaint))
                .font(.foil(19, .regular))
                .foregroundStyle(FoilInk.amber)
                .focused($labelFocused)
                .submitLabel(.done)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { sheet.faceLabelFrame = $0 }
                .padding(.vertical, 3)
                .overlay(alignment: .bottom) { Rectangle().fill(FoilInk.boneFaint).frame(height: 0.5) }
                .accessibilityLabel("Label")
            // The complete recurrence, on its own line, wrapping rather than ellipsized.
            Text(strings.recurrence)
                .font(.foil(13))
                .engraved(sheet.datePrompt ? FoilInk.amber : FoilInk.boneDim)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { sheet.faceRecurrenceFrame = $0 }
            if sheet.datePrompt {
                Text("Spent · choose its next date on the dated edge")
                    .font(.foil(11)).engraved(FoilInk.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(width: sheet.datedEdge.minX - 24, alignment: .leading)
        // Measured where it actually stands: Erase cuts exactly this block out with the impression.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { sheet.faceTextFrame = $0 }
        .frame(height: room, alignment: growsUp ? .bottom : .top)
        .background(alignment: .bottom) {
            if let kbFace {
                // The opened face itself carried down to the keyboard: the same foil, ruled in its
                // own graduations, edge to edge, with the three lines engraved straight onto it.
                // Never shorter than the lines it carries, however low the hold.
                FoilKeyboardFace(top: kbFace.top, bottom: kbFace.bottom)
                    .frame(width: size.width, height: kbFace.height)
                    .offset(x: (size.width - (sheet.datedEdge.minX - 24)) / 2 - 12, y: kbFace.bottom - edge)
                    .allowsHitTesting(false)
            }
        }
        .position(x: 12 + (sheet.datedEdge.minX - 24) / 2, y: growsUp ? edge - room / 2 : edge + room / 2)
    }

    private func setEngraving(_ draft: FoilDraft, _ a: CGPoint) -> some View {
        // The original dent, now engraved: press it to seal. (The press itself is read
        // raw by the sheet so its final slip can be kept.)
        return VStack(spacing: 0) {
            Text("Set \(FoilText.time(draft.config.hour, draft.config.minute))")
                .font(.foilMono(11, .bold)).tracking(0.6)
                .engraved(FoilInk.amber)
            if sheet.holdingAnchor {
                Text("lift, then press").font(.foil(9)).engraved(FoilInk.boneFaint)
            }
        }
        .fixedSize()
        .position(sheet.setEngravingCenter(draft))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Set \(FoilText.time(draft.config.hour, draft.config.minute))")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { sheet.commit(print: nil) }
    }

    // MARK: Discard

    /// The perforation sits top-left, or low on the left when the hand and the face are up there.
    private func discardTop(_ a: CGPoint) -> CGFloat {
        a.y < sheet.safeTop + 300 ? lipsY(a) - 70 : sheet.safeTop + 30
    }

    private func discardTab(_ a: CGPoint) -> some View {
        let pull = discardPull
        let top = discardTop(a)
        return ZStack(alignment: .topLeading) {
            // Torn edges that come apart as you pull.
            Path { p in
                p.move(to: CGPoint(x: 0, y: top))
                for i in 0..<8 { p.addLine(to: CGPoint(x: CGFloat(i) * 12 + 6, y: top + (i % 2 == 0 ? 5 : -2) - pull * 0.3)) }
            }
            .stroke(FoilInk.boneFaint, lineWidth: 0.8)
            Text("Discard")
                .font(.foil(13, .semibold)).tracking(0.8)
                .engraved(pull > 50 ? FoilInk.cut : FoilInk.boneDim)
                .padding(10)
                .contentShape(.rect)
                .offset(x: 14 - pull * 0.6, y: top + 4 - pull * 0.3)
                .gesture(DragGesture(minimumDistance: 4)
                    .onChanged { v in discardPull = max(-v.translation.width, -v.translation.height, 0) }
                    .onEnded { _ in
                        if discardPull > FoilTuning.travel(60, .peel) { sheet.discard() }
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
                // A still thumb on an untouched draft: the second finger here is a roll, decided by
                // the raw touch path exactly as before the hold opened the draft.
                .allowsHitTesting(!sheet.datedEdgeYieldsToRoll)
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
                // Every selected leaf passes through the same dent: the tips meet in the contact.
                let rest = on ? CGPoint(x: a.x + 2, y: a.y) : CGPoint(x: h.x - 54, y: h.y + 4)
                // A carried leaf's tip follows the finger.
                let drag = leafDrag?.day == day ? leafDrag!.offset : .zero
                let tip = CGPoint(x: rest.x + drag.width, y: rest.y + drag.height)
                if sheet.leavesOpen || on {
                    FoilLeaf(hinge: h, tip: tip, name: FoilText.weekdayShort(day), on: on,
                             tension: min(hypot(drag.width, drag.height) / 80, 1))
                        .animation(.spring(response: 0.4, dampingFraction: 1), value: on)
                        .onTapGesture { toggle(day, !on) }
                        // 10 pt before a carry starts: a tap that wanders a little is still a tap.
                        .gesture(DragGesture(minimumDistance: 10)
                            .onChanged { v in leafDrag = (day, v.translation) }
                            .onEnded { v in
                                let end = CGPoint(x: rest.x + v.translation.width, y: rest.y + v.translation.height)
                                let nearAnchor = hypot(end.x - a.x, end.y - a.y) < 90
                                withAnimation(.spring(response: 0.4, dampingFraction: 1)) {
                                    leafDrag = nil
                                    if !on, nearAnchor { toggle(day, true) }
                                    if on, !nearAnchor { toggle(day, false) }
                                }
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

    /// Each weekday's name, engraved on its leaf right at the hinge (inside the dated edge, clear of
    /// the writing face), so it stays readable wherever the leaf's tip has gone.
    @ViewBuilder
    private func leafNames(_ draft: FoilDraft) -> some View {
        if sheet.leavesOpen || draft.config.repeats {
            ForEach(Weekday.mondayFirst, id: \.self) { day in
                let on = draft.config.weekdays.contains(day)
                if sheet.leavesOpen || on {
                    let h = hinge(day)
                    Text(FoilText.weekdayShort(day))
                        .font(.foil(11, .semibold))
                        .engraved(on ? FoilInk.amber : FoilInk.bone)
                        .fixedSize()
                        .position(x: h.x - 16, y: h.y)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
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
                // The impression's lower lip, lifted off the glass by the plate: a lit rim with its
                // own shadow, and daylight showing under it.
                Path { p in
                    p.move(to: CGPoint(x: a.x - 40, y: a.y + 16))
                    p.addQuadCurve(to: CGPoint(x: a.x + 40, y: a.y + 16), control: CGPoint(x: a.x, y: a.y + 4))
                    p.addQuadCurve(to: CGPoint(x: a.x - 40, y: a.y + 16), control: CGPoint(x: a.x, y: a.y + 10))
                }
                .fill(LinearGradient(colors: [FoilInk.violet, FoilInk.violetDeep], startPoint: .top, endPoint: .bottom))
                .overlay(Path { p in
                    p.move(to: CGPoint(x: a.x - 40, y: a.y + 16))
                    p.addQuadCurve(to: CGPoint(x: a.x + 40, y: a.y + 16), control: CGPoint(x: a.x, y: a.y + 4))
                }.stroke(FoilInk.bone.opacity(0.6), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.8), radius: 2, y: 2)
                .allowsHitTesting(false)
                // The slit of daylight under the lifted lip.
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
            .gesture(DragGesture(minimumDistance: 10)
                .onChanged { v in shimDrag = v.translation.width }
                .onEnded { v in
                    let slip = FoilTuning.travel(40, .peel)
                    if !inserted, v.translation.width > slip { sheet.setShim(true) }
                    if inserted, v.translation.width < -slip { sheet.setShim(false) }
                    withAnimation(.snappy) { shimDrag = 0 }
                })
            .onTapGesture { sheet.setShim(!inserted) }
            .accessibilityLabel("Off shim")
            .accessibilityValue(inserted ? "slipped under the impression, alarm off" : "withdrawn, alarm on")
            .accessibilityAddTraits(.isButton)
        }
        .animation(.spring(response: 0.35, dampingFraction: 1), value: inserted)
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
                .gesture(DragGesture(minimumDistance: 10)
                    .onChanged { v in prise = max(v.translation.height, 0) }
                    .onEnded { _ in
                        if prise > FoilTuning.travel(30, .peel) { sheet.openChain() }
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
            // The second impression, pulled straight out of the main one: with no backups it sits as
            // a rim on the dent itself (the dent's centre still seals), and the pull starts there.
            Circle()
                .strokeBorder(FoilInk.bone.opacity(0.8), lineWidth: 1.2)
                .background(Circle().fill(interval == nil ? Color.clear : FoilInk.violetDeep))
                .frame(width: interval == nil ? 46 : 20, height: interval == nil ? 46 : 20)
                .padding(interval == nil ? 4 : 12)
                .contentShape(interval == nil ? AnyShape(FoilAnnulus(inner: 0.42)) : AnyShape(Circle()), eoFill: interval == nil)
                .position(x: interval.map { x(CGFloat($0)) } ?? a.x, y: a.y)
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
                .multilineTextAlignment(.center)
                .frame(maxWidth: max(window - 12, 60))
                .fixedSize(horizontal: false, vertical: true)
                .padding(6)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { summarySize = $0 }
                .contentShape(.rect)
                // Its whole width stays inside the strip, clear of the dated rail.
                .position(x: FoilBackupStrip.summaryCenter(end: x(CGFloat(interval * shown)) + s * 16, width: summarySize.width,
                                                           from: a.x, to: windowEnd),
                          y: a.y + 40)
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
            Rectangle().fill(.clear).frame(width: window, height: 44).contentShape(.rect)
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
        // Cut from what is there: the impression at the held point and the face's engraving where it stands.
        let strings = FoilFaceStrings.of(draft, now: sheet.now)
        let g = FoilPatchGeometry.of(draft.config, layout: sheet.layout, now: sheet.now,
                                     text: sheet.faceTextFrame.map { $0.offsetBy(dx: -a.x, dy: -a.y) },
                                     lines: sheet.faceLineFrames(strings)?.map { $0.offsetBy(dx: -a.x, dy: -a.y) },
                                     strings: strings)
        // The impression travels with the finger (its contact is what crosses the perforation).
        let contact = CGPoint(x: a.x + (size.width / 2 - a.x) * f * 0.5, y: a.y + eraseDrag)
        let detached = FoilPerforation.crossed(contactY: contact.y, lineY: lineY)
        return ZStack(alignment: .topLeading) {
            Path { p in p.move(to: CGPoint(x: 24, y: lineY)); p.addLine(to: CGPoint(x: size.width - 24, y: lineY)) }
                .stroke(detached ? FoilInk.cut : FoilInk.boneFaint, style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            Text(detached ? "Release to erase \(draft.config.displayLabel)" : "Perforation · peel \(draft.config.displayLabel) down through it to erase")
                .font(.foil(10.5, .medium)).tracking(0.4)
                .engraved(detached ? FoilInk.cut : FoilInk.boneFaint)
                .fixedSize()
                .position(x: size.width / 2, y: lineY + 14)
            if eraseDrag > 2 {
                // The vacancy where it was: the next pleat through the cut.
                FoilPatch(geometry: g, negative: true)
                    .position(g.center(contactAt: a))
                    .allowsHitTesting(false)
            }
            // The patch itself: peeling from its own place while attached, curling and coming away once
            // its impression has crossed the perforation.
            FoilPatch(geometry: g, slip: detached ? 1 : f * 0.4)
                .rotation3DEffect(.degrees(Double(f) * (detached ? 30 : 14)), axis: (x: 1, y: 0, z: 0),
                                  anchor: UnitPoint(x: g.contact.x / g.size.width, y: g.contact.y / g.size.height), perspective: 0.6)
                .shadow(color: .black.opacity(0.7), radius: detached ? 9 : 3 + f * 4, x: 0, y: detached ? 8 : 2 + f * 4)
                .position(g.center(contactAt: contact))
                .opacity(eraseDrag > 2 ? 1 : 0.001)
                .allowsHitTesting(false)
            // Grip: the impression's trailing edge, just below the held point.
            // 44 pt tall, grown downward only so it never reaches the held dent's own press.
            Rectangle().fill(.clear).frame(width: 120, height: 44).contentShape(.rect)
                .position(x: a.x, y: a.y + 37 + eraseDrag)
                .gesture(DragGesture(minimumDistance: 8)
                    .onChanged { v in
                        guard !sheet.holdingAnchor else { return }
                        let was = FoilPerforation.crossed(contactY: a.y + eraseDrag, lineY: lineY)
                        eraseDrag = max(v.translation.height, 0)
                        if FoilPerforation.crossed(contactY: a.y + eraseDrag, lineY: lineY) != was { FoilHaptics.detent() }
                    }
                    .onEnded { _ in
                        // The same crossing that drew it coming away.
                        if FoilPerforation.crossed(contactY: a.y + eraseDrag, lineY: lineY) { sheet.erase(at: a) }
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
    /// 0 at rest … 1 pulled hard: the graduations across the leaf stretch from hinge to fingertip.
    var tension: CGFloat = 0

    var body: some View {
        let dx = tip.x - hinge.x, dy = tip.y - hinge.y
        let len = max(hypot(dx, dy), 1)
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
            // The leaf's own graduations, across it from hinge to fingertip: evenly spaced at rest;
            // pulled, they draw out toward the tip (the foil stretching where the finger has it) and
            // two taut lines run the leaf's length.
            Path { p in
                let n = 9
                for i in 1..<n {
                    let u = CGFloat(i) / CGFloat(n)
                    let f = pow(u, 1 + tension * 1.4)       // spacing grows toward the tip under tension
                    let c = CGPoint(x: hinge.x + dx * f, y: hinge.y + dy * f)
                    let w = 11 - 7 * f
                    let nx = -dy / len * w, ny = dx / len * w
                    p.move(to: CGPoint(x: c.x + nx * 0.8, y: c.y + ny * 0.8)); p.addLine(to: CGPoint(x: c.x - nx * 0.8, y: c.y - ny * 0.8))
                }
            }
            .stroke(FoilInk.bone.opacity(0.16 + 0.3 * tension), lineWidth: 0.6)
            if tension > 0.02 {
                Path { p in
                    for side in [-1.0, 1.0] {
                        let nx = -dy / len * 4 * side, ny = dx / len * 4 * side
                        p.move(to: CGPoint(x: hinge.x + nx * 1.8, y: hinge.y + ny * 1.8)); p.addLine(to: CGPoint(x: tip.x + nx * 0.6, y: tip.y + ny * 0.6))
                    }
                }
                .stroke(FoilInk.bone.opacity(0.35 * tension), lineWidth: 0.5)
            }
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

/// A ring: the outer circle less an inner one (`inner` as a fraction of the radius), for a grip
/// that leaves the centre it surrounds pressable.
struct FoilAnnulus: Shape {
    var inner: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path(ellipseIn: rect)
        let r = rect.insetBy(dx: rect.width * (1 - inner) / 2, dy: rect.height * (1 - inner) / 2)
        p.addEllipse(in: r)
        return p
    }
}


/// The working face continued down to the keyboard: foil violet with its minute graduations and a
/// lit fold lip where it leaves the opened section (no detached panel).
/// The face opened toward the keyboard: from the lip under the held point (or, when the hold is
/// low, from as high as its three lines need) straight down to the keyboard's top edge. Its lines
/// sit just above the keys.
struct FoilKeyboardFaceLayout: Equatable {
    /// The system keyboard's height on a 6.3-inch iPhone with suggestions (capture stand-in only).
    static let debugKeyboardHeight: CGFloat = 336
    /// The height the date, the label and the full recurrence take, with their margins.
    static let room: CGFloat = 220
    /// The Emergency strip's band riding on the keys while a morning is outstanding (as
    /// `FoilSheetBody` lays it out): its top margin, the strip itself and its gap above the keys.
    static let stripTopPad: CGFloat = 6
    static let stripHeight: CGFloat = 46
    static let stripKeyGap: CGFloat = 8
    static let emergencyBand: CGFloat = stripTopPad + stripHeight + stripKeyGap
    var anchorY: CGFloat
    var keyboardTop: CGFloat
    var safeTop: CGFloat
    /// What stands on the keys between them and the face: the Emergency strip's band, or nothing.
    var reserved: CGFloat = 0

    init(anchorY: CGFloat, keyboardTop: CGFloat, safeTop: CGFloat, emergency: Bool = false) {
        self.anchorY = anchorY
        self.keyboardTop = keyboardTop
        self.safeTop = safeTop
        self.reserved = emergency ? Self.emergencyBand : 0
    }

    var bottom: CGFloat { keyboardTop }
    /// The top of whatever rides on the keys (the strip's actual top), or the keys themselves.
    var stripTop: CGFloat { keyboardTop - reserved }
    /// Where the face starts: the lip just under the held point, raised (never lowered) so the
    /// lines always fit above the strip; never above the clock's header.
    var top: CGFloat { max(min(anchorY + 34, stripTop - Self.room - 8), safeTop + 8) }
    var height: CGFloat { max(bottom - top, 0) }
    /// The last line's baseline area ends just above the strip (or the keys).
    var textBottom: CGFloat { stripTop - 8 }
    var textTop: CGFloat { textBottom - Self.room }
}

struct FoilKeyboardFace: View {
    var top: CGFloat
    var bottom: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let r = CGRect(origin: .zero, size: size)
            ctx.fill(Path(r), with: .linearGradient(Gradient(colors: [FoilInk.violet, FoilInk.violet.opacity(0.97), Color(red: 0.17, green: 0.14, blue: 0.22)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            // The sheet's own rules: every 10 minutes at the resting scale, faint, continuous with the foil above.
            var y: CGFloat = 6.7
            var i = 0
            while y < size.height {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(FoilInk.bone.opacity(i % 6 == 0 ? 0.10 : 0.05)), lineWidth: 0.6)
                y += 6.7; i += 1
            }
            // The lit lip where the face turns out of the opened section.
            var lip = Path()
            lip.move(to: .zero); lip.addLine(to: CGPoint(x: size.width, y: 0))
            ctx.stroke(lip, with: .color(FoilInk.bone.opacity(0.35)), lineWidth: 1)
        }
    }
}
