import SwiftUI

/// Rise as one sheet of smoke-violet foil. Replaces the card home when the Foil
/// design is active; everything below is drawn on, or engraved into, the foil.
struct FoilSheetView: View {
    @Environment(AlarmStore.self) private var store
    @State private var sheet: FoilSheet?

    var body: some View {
        ZStack {
            FoilInk.night.ignoresSafeArea()
            if let sheet {
                FoilSheetBody(sheet: sheet)
            }
        }
        // The sheet is the whole glass and never moves for the keyboard (the working text and the
        // emergency edge lift themselves above it).
        .ignoresSafeArea(.keyboard)
        .preferredColorScheme(.dark)
        .onAppear {
            if sheet == nil {
                let s = FoilSheet(store: store)
                sheet = s
                FoilDebug.apply(to: s)
            }
        }
    }
}

private struct FoilSheetBody: View {
    @Bindable var sheet: FoilSheet
    @Environment(AlarmStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var keyboardHeight: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The overlays ride on the canvas itself (the whole glass), so nothing they lay out can
            // resize or re-centre the sheet, keyboard or not.
            FoilCanvas(stage: sheet.stage) { sheet.handle($0) }
                .overlay(alignment: .topLeading) { overlays }
                .overlay(alignment: .topLeading) {
                    // Debug captures of mid-gesture states: the simulated fingertips' outlines.
                    ForEach(Array(sheet.shownTouches.enumerated()), id: \.offset) { _, p in
                        Ellipse().strokeBorder(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                            .frame(width: 38, height: 46)
                            .overlay(Circle().fill(Color.white.opacity(0.8)).frame(width: 3, height: 3))
                            .position(p)
                            .allowsHitTesting(false)
                    }
                    // Debug demo films: the scripted fingertips, drawn plainly enough to follow on video.
                    ForEach(sheet.demoFingers.keys.sorted(), id: \.self) { k in
                        if let p = sheet.demoFingers[k] {
                            Circle().fill(Color.white.opacity(0.2))
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.6))
                                .frame(width: 46, height: 46)
                                .shadow(color: .black.opacity(0.5), radius: 6)
                                .position(p)
                                .transition(.opacity.combined(with: .scale(scale: 1.4)))
                                .allowsHitTesting(false)
                        }
                    }
                    .animation(.easeOut(duration: 0.18), value: sheet.demoFingers.keys.sorted())
                }
                .ignoresSafeArea()
            // While a morning is outstanding (missions, spent backups, unfinished, the check) one
            // reserved lower edge carries its emergency stop in every view of the sheet: the week,
            // the edge, history, editing, the chain and capture, riding above any keyboard.
            if let (config, session) = sheet.outstandingMorning {
                // On the keys it takes exactly `FoilKeyboardFaceLayout.emergencyBand`, the band the
                // label editor lays its lines out above.
                let keys = keyboardHeight > 0 ? keyboardHeight : sheet.standInKeyboard
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    FoilEmergencyStrip(configID: config.id, morning: session.key(config.id), compact: true)
                        .frame(height: FoilKeyboardFaceLayout.stripHeight)
                        .padding(.top, FoilKeyboardFaceLayout.stripTopPad)
                        .padding(.bottom, keys > 0 ? FoilKeyboardFaceLayout.stripKeyGap : sheet.safeBottom)
                        .background(FoilInk.night.opacity(0.92))
                        .padding(.bottom, keys)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
            }
        }
        .onAppear {
            let window = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow
            if let insets = window?.safeAreaInsets, insets.top > 0 {
                sheet.safeTop = insets.top
                sheet.safeBottom = insets.bottom
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
            guard let r = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            keyboardHeight = max(UIScreen.main.bounds.height - r.minY, 0)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardHeight = 0 }
        .onChange(of: store.state.configs) { _, _ in sheet.now = Date(); sheet.stage.redraw() }
        // When the shown occurrence passes, move on to the next one.
        .task(id: sheet.nextAlarm?.date) {
            guard let due = sheet.nextAlarm?.date else { return }
            try? await Task.sleep(for: .seconds(max(due.timeIntervalSinceNow + 1, 0.5)))
            guard !Task.isCancelled else { return }
            sheet.now = Date()
            sheet.stage.redraw()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                sheet.now = Date(); sheet.stage.redraw()
                // Back from Settings: show what is true now.
                if sheet.access != .unasked { sheet.access = FoilSheet.currentAccess }
            }
        }
    }

    @ViewBuilder
    private var overlays: some View {
        let _ = sheet.stage.tick
        if sheet.size.width > 0 {
            ZStack(alignment: .topLeading) {
                switch sheet.mode {
                case .face, .edge:
                    FoilFaceOverlay(sheet: sheet)
                case .making:
                    FoilMakeOverlay(sheet: sheet)
                case .chain:
                    FoilChainView(sheet: sheet)
                case .history:
                    FoilHistoryView(sheet: sheet)
                }
            }
            .frame(width: sheet.size.width, height: sheet.size.height, alignment: .topLeading)
            // Flexible and anchored at the top-left, so ignoring the safe area (keyboard included)
            // spans the whole glass instead of re-centring a fixed-size block.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: Face-on and edge-on

struct FoilFaceOverlay: View {
    @Bindable var sheet: FoilSheet
    @Environment(AlarmStore.self) private var store
    /// Undo: how far the loose patch has travelled back into its void (0 loose … 1 seated).
    @State private var seat: CGFloat = DebugScene.double("RiseSeat").map { CGFloat($0) } ?? 0

    var body: some View {
        let size = sheet.size
        let turned = min(max(abs(sheet.stage.pose.turn) / 0.6, sheet.rollProgress * 1.6), 1)
        ZStack(alignment: .topLeading) {
            dateLine
            accessLine
            signingLine
                .onChange(of: sheet.header) { _, _ in sheet.stage.redraw() }
            if let featured = sheet.featured, !DebugScene.hideLabels {
                Text(FoilText.dayAndLabel(featured.date, label: featured.config.label, now: sheet.now) + (featured.config.enabled ? "" : " · off"))
                    .font(.foil(19, .regular))
                    .tracking(0.4)
                    .engraved()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: size.width * 0.84, alignment: .leading)
                    .position(x: size.width * 0.5, y: sheet.bigTimeTop + sheet.bigTimeHeight * 0.90)
                    .opacity(1 - turned)
                    .allowsHitTesting(false)
                    .accessibilityLabel("Next alarm \(FoilText.time(featured.date)), \(FoilText.dayAndLabel(featured.date, label: featured.config.label, now: sheet.now))")
            } else if store.configs.isEmpty {
                emptyHollow
            }
            if !DebugScene.hideLabels { dentLabels }
            if let id = sheet.touchedID, let config = store.config(id: id), !DebugScene.hideLabels {
                readout(config)
            }
            datedEdge
            if let sealed = sheet.sealCoverage {
                // What AlarmKit accepted for the alarm just sealed: none, part, or through a time.
                // A line that asks to be armed again is the action itself: touching it asks the phone.
                let asks = FoilText.asksToArm(sealed)
                Text(sealed)
                    .font(.foil(11.5, .medium))
                    .engraved(asks || sealed.contains("not armed") ? FoilInk.amber : FoilInk.bone)
                    .fixedSize()
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .onTapGesture { if asks { Task { await AlarmScheduler.sync() } } }
                    .position(x: size.width / 2, y: sheet.nearEdge.minY - 84)
                    .transition(.opacity)
                    .allowsHitTesting(asks)
                    .accessibilityAddTraits(asks ? .isButton : [])
            }
            let pages = sheet.pages
            if pages.count > 1 {
                // A week too dense for one pass is pressed in working pages of whole days; the dated
                // edge's scrub jumps to the page holding its day, and this turns to the next one.
                let shown = pages[sheet.currentPage]
                Button { sheet.turnPage() } label: {
                    Text("Pressed: \(dayRange(FoilSheet.days(shown))) · page \(sheet.currentPage + 1) of \(pages.count) · next")
                        .font(.foil(10.5, .semibold)).engraved(FoilInk.amber)
                        .fixedSize().frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .position(x: size.width / 2, y: sheet.nearEdge.minY - 16)
            } else if sheet.culledDents > 0 {
                Text("\(sheet.culledDents) impressions not pressed")
                    .font(.foil(10)).engraved(FoilInk.amber)
                    .position(x: size.width / 2, y: sheet.nearEdge.minY - 16)
                    .allowsHitTesting(false)
            }
            if let (config, session) = sheet.activeMorning {
                FoilCrease(sheet: sheet, config: config, session: session)
            }
            // The emergency stop sits on the sheet's one reserved lower edge (FoilSheetBody).
            if sheet.outstandingMorning == nil {
                nearEdge
            }
            if let loose = sheet.loose { looseImpression(loose) }
            if sheet.mode == .edge {
                Text("Edge-on · tap the dated edge to lay it flat")
                    .font(.foil(12)).tracking(0.6).engraved(FoilInk.boneDim)
                    .position(x: size.width / 2, y: sheet.safeTop + 30)
                    .allowsHitTesting(false)
            }
        }
    }

    private func dayRange(_ days: [Int]) -> String {
        func name(_ d: Int) -> String { d == 0 ? "Today" : sheet.startOfDay(d).formatted(.dateTime.weekday(.abbreviated)) }
        guard let a = days.first, let b = days.last else { return "" }
        return a == b ? name(a) : "\(name(a))–\(name(b))"
    }

    /// The honest answer about ringing, engraved under the date once it has been asked.
    @ViewBuilder
    private var accessLine: some View {
        let text: String? = switch sheet.access {
        case .denied: "Meet Me Here isn’t allowed to ring · open Settings"
        case .unavailable: "This device can’t ring alarms · simulator"
        case .unasked, .granted: nil
        }
        if let text {
            Button {
                if sheet.access == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text(text).font(.foil(12, .semibold)).tracking(0.4).engraved(FoilInk.amber)
                    .fixedSize().frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(sheet.access != .denied)
            .position(x: sheet.size.width / 2, y: sheet.header.accessY ?? sheet.safeTop + 28)
        }
    }

    /// A provisioned install stops launching when its signature ends. Said quietly at the top
    /// right once there is an alarm to protect; notification permission is asked only if the
    /// person taps to be reminded.
    @ViewBuilder
    private var signingLine: some View {
        if let expiry = SigningExpiry.expirationDate, let y = sheet.header.signingY {
            Button {
                Task {
                    sheet.remindersOn = await SigningExpiry.enableReminders()
                    sheet.stage.redraw()
                }
            } label: {
                Text("Ends \(expiry.formatted(.dateTime.weekday(.abbreviated).day())) · remind me")
                    .font(.foil(10, .semibold)).engraved(FoilInk.amber.opacity(0.85))
                    .fixedSize().frame(minWidth: 44, minHeight: 30)
                    .foilHitSlop(7)
            }
            .buttonStyle(.plain)
            // Its own measured line under the date line (and under the ringing notice when that is
            // shown), left-aligned with it: it never shares a line with "turn over for history".
            .frame(width: sheet.size.width - 32, alignment: .leading)
            .position(x: sheet.size.width / 2, y: y)
            .accessibilityHint("Asks to send a notification two days and one day before Meet Me Here needs reinstalling.")
        }
    }

    private var dateLine: some View {
        HStack(spacing: 8) {
            Text(sheet.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.foil(12, .medium))
                .tracking(1.2)
                .textCase(.uppercase)
            Text("· turn over for history")
                .font(.foil(11))
                .opacity(0.55)
        }
        .engraved(FoilInk.boneFaint)
        .fixedSize()
        .position(x: 16 + 150, y: sheet.header.dateY)
        .frame(width: 330, alignment: .leading)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { sheet.turnOver() }
    }

    private var emptyHollow: some View {
        let p = sheet.hollow
        return ZStack {
            Ellipse()
                .fill(RadialGradient(colors: [.black.opacity(0.35), .clear], center: .center, startRadius: 2, endRadius: 70))
                .frame(width: 150, height: 120)
            Text("Hold here.\nPull a time underneath.")
                .font(.foil(16, .regular))
                .multilineTextAlignment(.center)
                .engraved(FoilInk.boneDim)
        }
        .position(p)
        .allowsHitTesting(false)
        .accessibilityLabel("Empty. Hold here and pull a time underneath to set an alarm.")
    }

    /// Edge-on (or splayed), every fold carries its name at its apex; roots stay put.
    @ViewBuilder
    private var dentLabels: some View {
        // The page's fan, measured once and read by every name, leader and tip below.
        let fan = sheet.fan()
        let showAll = sheet.mode == .edge || fan != nil
        // Only the alarms pressed on the page in view carry a name.
        let drawn = sheet.drawnOnPage()
        let configs = store.configs.filter { drawn.contains($0.id) }
        let bounds = labelBounds
        let layout = labelLayout(fan: fan, drawn: drawn)
        ForEach(configs) { c in
            // Coincident alarms share a root; collapsed, their names stack beside it, and when the
            // tips fan each name rides its own tip.
            let twins = sheet.coincident(c)
            let twinIndex = CGFloat(twins.firstIndex { $0.id == c.id } ?? 0)
            let root = sheet.dentPoint(c)
            let fanned = fannedTip(c, fan: fan)
            let off: Double = fanned == nil ? 0 : 2
            let apex = fanned?.tip ?? sheet.stage.screen(root, z: sheet.labelDepth(c))
            let rootScreen = fanned?.root ?? sheet.stage.screen(root, z: -14)
            // Once fanned, a name has one destination, its own tip: no second leader to the shared lip.
            let lip = fanned == nil ? sheet.nameLeaderEnd(c, fan: fan) : nil
            ZStack(alignment: .topLeading) {
                if let fanned {
                    // The picked date's own fold: from the stationary root it shares to its own tip,
                    // and the name led straight to that tip.
                    FoilLeader(from: fanned.root, to: fanned.tip, ring: false)
                    if let at = layout[c.id] {
                        FoilLeader(from: CGPoint(x: at.x - 34, y: at.y + 6), to: fanned.tip, ring: true)
                    }
                }
                if let lip, let at = layout[c.id] {
                    // Opened: the name sits in the cleared space beside the hinge, led to its own lip.
                    FoilLeader(from: CGPoint(x: at.x + 36, y: at.y), to: lip, ring: true)
                }
                if showAll || !c.enabled {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(c.timeText).font(.foilMono(13, .semibold))
                        if showAll { Text(c.displayLabel).font(.foil(10)).lineLimit(1) }
                        if !c.enabled { Text("Off").font(.foil(9, .bold)).tracking(1).foregroundStyle(FoilInk.daylight.opacity(0.8)) }
                    }
                    .engraved(c.enabled ? FoilInk.bone : FoilInk.boneDim)
                    .fixedSize()
                    // Kept on the sheet: never under the big time, the dated edge or the near edge.
                    .position(layout[c.id] ?? CGPoint(x: min(max(apex.x + 34, bounds.minX), bounds.maxX),
                                                       y: min(max(apex.y - 14 + (abs(off) > 1 ? 0 : twinIndex * 30), bounds.minY), bounds.maxY)))
                }
                if !c.enabled {
                    // The Off shim: daylight through the gap between dent and glass.
                    Capsule()
                        .fill(LinearGradient(colors: [FoilInk.daylight.opacity(0.55), FoilInk.daylight.opacity(0.05)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: 46, height: 3)
                        .position(x: rootScreen.x - 4, y: rootScreen.y + 15)
                }
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(c.timeText), \(c.displayLabel), \(c.repeatText), \(c.enabled ? "on" : "off")")
            .accessibilityAction(named: "Open") { sheet.edit(c) }
        }
    }

    /// A fanned occurrence of the date in focus: its stationary root and its own tip as drawn.
    private func fannedTip(_ c: AlarmConfig, fan: FoilFan?) -> (root: CGPoint, tip: CGPoint)? {
        sheet.fannedTip(c, in: fan)
    }

    /// The rectangles the engraved names occupy right now (to keep the readout off them).
    private func labelRects() -> [CGRect] {
        labelLayout(fan: sheet.fan(), drawn: sheet.drawnOnPage()).values.map { CGRect(x: $0.x - 34, y: $0.y - 18, width: 68, height: 36) }
    }

    /// Each shown name's centre: beside its impression, then moved clear of every name already
    /// placed (dents of one day can project almost on top of each other once the week is rolled).
    private func labelLayout(fan: FoilFan?, drawn: Set<UUID>) -> [UUID: CGPoint] {
        let showAll = sheet.mode == .edge || fan != nil
        let bounds = labelBounds
        var wanted: [(UUID, CGPoint)] = []
        for c in store.configs where (showAll || !c.enabled) && drawn.contains(c.id) {
            let fanned = fannedTip(c, fan: fan)
            let off: Double = fanned == nil ? 0 : 2
            let root = sheet.dentPoint(c)
            let apex = fanned?.tip ?? sheet.stage.screen(root, z: sheet.labelDepth(c))
            if let fanned {
                // Fanned: the name stands just above and outside its own tip, on the side it fanned to.
                let side: CGFloat = fanned.tip.x >= fanned.root.x ? 1 : -1
                wanted.append((c.id, CGPoint(x: min(max(fanned.tip.x + side * 52, bounds.minX), bounds.maxX),
                                             y: min(max(fanned.tip.y - 34, bounds.minY), bounds.maxY))))
                continue
            }
            let twins = sheet.coincident(c)
            let twinIndex = CGFloat(twins.firstIndex { $0.id == c.id } ?? 0)
            if let lip = sheet.lipScreen(c) {
                // Opened: beside its lip, in the space the hinge cleared (left of it), never over the time.
                wanted.append((c.id, CGPoint(x: max(lip.x - 58, 46), y: min(max(lip.y, sheet.safeTop + 70), bounds.maxY))))
                continue
            }
            wanted.append((c.id, CGPoint(x: min(max(apex.x + 34, bounds.minX), bounds.maxX),
                                         y: min(max(apex.y - 14 + (abs(off) > 1 ? 0 : twinIndex * 30), bounds.minY), bounds.maxY))))
        }
        wanted.sort { $0.1.y < $1.1.y || ($0.1.y == $1.1.y && $0.1.x < $1.1.x) }
        var placed: [UUID: CGPoint] = [:]
        func box(_ p: CGPoint) -> CGRect { CGRect(x: p.x - 36, y: p.y - 15, width: 76, height: 30) }
        for (id, p) in wanted {
            var q = p
            var tries = 0
            while placed.values.contains(where: { box($0).intersects(box(q)) }), tries < 12 {
                tries += 1
                // Step below the name it hits; past the sheet's lower bound, step right instead.
                if let hit = placed.values.first(where: { box($0).intersects(box(q)) }) {
                    if hit.y + 30 <= bounds.maxY { q.y = hit.y + 30 } else { q.x = hit.x + 78; q.y = p.y }
                }
            }
            placed[id] = q
        }
        return placed
    }

    /// Where engraved names may sit: below the big time, left of the dated edge, above the near edge.
    private var labelBounds: CGRect {
        let top = sheet.bigTimeTop + sheet.bigTimeHeight + 30
        // A lifted Nap length (and its hint) takes the band above the near edge.
        let bottom = sheet.nearEdge.minY - (sheet.napArmed ? 96 : 30)
        return CGRect(x: 44, y: top, width: max(sheet.datedEdge.minX - 44 - 44, 10), height: max(bottom - top, 10))
    }

    private func readout(_ c: AlarmConfig) -> some View {
        // Led to the deformed tip actually touched (its own date, splayed), not the alarm in general.
        let p = sheet.touchedTip(c)
        // On the clear face beside the impression (the side away from the nearer screen edge),
        // level with it, and inside the free band between the big time and the near edge.
        let half: CGFloat = 112, tall: CGFloat = 44
        let right = p.x < sheet.size.width / 2
        let free = labelBounds
        let x = min(max(right ? p.x + 44 + half : p.x - 44 - half, 16 + half), sheet.datedEdge.minX - 6 - half)
        // Just below the impression, else above it, else at either end of the free band: the first
        // place that covers no engraved name and no fanned tip.
        let taken = labelRects()
        // Inscribed on the face right beside its ridge (level with it), moving off only as far as
        // it must to clear another engraving.
        let preferred = p.y
        let candidates = stride(from: free.minY + tall, through: max(free.maxY - tall, free.minY + tall), by: 8)
            .sorted { abs($0 - preferred) < abs($1 - preferred) }
        let y = candidates.first { cy in
            let r = CGRect(x: x - half, y: cy - tall, width: half * 2, height: tall * 2)
            return !taken.contains { $0.intersects(r) }
        } ?? min(max(preferred, free.minY + tall), free.maxY - tall)
        // The date actually picked (its own lip), named in the readout.
        let day = sheet.pickedDay(c)
        let dated = day < 7 ? sheet.startOfDay(day).formatted(.dateTime.weekday(.abbreviated).day()) : nil
        // A fine leader from the readout's near edge to the picked tip.
        let edgeX = right ? x - half - 4 : x + half + 4
        let leaderEnd = CGPoint(x: edgeX, y: y - tall + 18)
        return ZStack {
            FoilLeader(from: leaderEnd, to: p, ring: true)
            readoutText(c, dated: dated).position(x: x, y: y)
        }
        .allowsHitTesting(true)
    }

    private func readoutText(_ c: AlarmConfig, dated: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(c.timeText).font(.foilMono(30, .light))
                Text(c.displayLabel).font(.foil(15))
            }
            if let dated {
                Text(dated).font(.foil(13, .semibold)).tracking(0.6)
            }
            Text(FoilText.schedule(c, now: sheet.now)).font(.foil(12)).opacity(0.8)
            Text(c.enabled ? "On · hold the ridge to open it" : "Off · shim in · hold to open").font(.foil(11)).opacity(0.6)
            // What the system actually holds for its next morning (none, part, or through a time).
            // A main ring the phone refused (or couldn't confirm) says so first, with its retry; the
            // backups' coverage never stands in for it.
            if let main = FoilText.mainLine(c, state: store.state, now: sheet.now) {
                Text(main).font(.foil(11)).engraved(FoilInk.amber)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .highPriorityGesture(TapGesture().onEnded { Task { await AlarmScheduler.sync() } })
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { Task { await AlarmScheduler.sync() } }
            } else if c.enabled, let coverage = FoilText.coverage(store.session(for: c.id), now: sheet.now) {
                Text(coverage).font(.foil(11)).engraved(FoilText.asksToArm(coverage) ? FoilInk.amber : FoilInk.boneDim)
                    .frame(minHeight: FoilText.asksToArm(coverage) ? 44 : nil)
                    .contentShape(.rect)
                    .highPriorityGesture(TapGesture().onEnded { Task { await AlarmScheduler.sync() } }, including: FoilText.asksToArm(coverage) ? .all : .none)
            }
        }
        .engraved()
        .fixedSize()
        .onTapGesture { sheet.clearReadout() }
    }

    /// The dated edge: seven pleat edges, one per day of the week ahead.
    private var datedEdge: some View {
        let r = sheet.datedEdge
        return ZStack(alignment: .topLeading) {
            ForEach(0..<7, id: \.self) { d in
                let day = sheet.startOfDay(d)
                let occ = sheet.occurrences(onDay: d)
                let has = occ.count
                let y = r.minY + (CGFloat(d) + 0.5) * r.height / 7
                let selected = sheet.scrubDay == d
                HStack(spacing: 3) {
                    if has > 0 {
                        ForEach(0..<min(has, 3), id: \.self) { _ in Circle().frame(width: 3, height: 3) }
                    }
                    Text(d == 0 ? "Today" : day.formatted(.dateTime.weekday(.abbreviated).day()))
                        .font(.foil(10, selected ? .bold : .medium))
                }
                .engraved(selected ? FoilInk.amber : (has > 0 ? FoilInk.bone : FoilInk.boneFaint))
                .fixedSize()
                .rotationEffect(.degrees(-90))
                .position(x: r.maxX - 12, y: y)
                Rectangle().fill(FoilInk.boneFaint.opacity(0.5)).frame(width: 14, height: 0.6)
                    .position(x: r.maxX - 7, y: r.minY + CGFloat(d) * r.height / 7)
                // One notch per occurrence in the day's band (off ones hollow), so each is reachable.
                ForEach(Array(occ.enumerated()), id: \.offset) { i, o in
                    let band = r.height / 7
                    let yy = r.minY + CGFloat(d) * band + (CGFloat(i) + 0.5) * band / CGFloat(max(has, 1))
                    let on = sheet.scrubDay == d && sheet.scrubIndex == i
                    Capsule()
                        .stroke(o.config.enabled ? FoilInk.bone : FoilInk.boneFaint, lineWidth: 0.8)
                        .background(Capsule().fill(o.config.enabled ? FoilInk.bone.opacity(on ? 1 : 0.6) : .clear))
                        .frame(width: on ? 12 : 7, height: 2.4)
                        .position(x: r.minX + 6, y: yy)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Dated edge")
        .accessibilityValue(sheet.featured.map { "\(FoilText.time($0.date)), \(FoilText.dayAndLabel($0.date, label: $0.config.label, now: sheet.now))\($0.config.enabled ? "" : ", off")" } ?? "")
        .accessibilityHint("Swipe up or down to step through every alarm this week; roll it inward to turn the week edge-on.")
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: sheet.scrubStep(1)
            case .decrement: sheet.scrubStep(-1)
            @unknown default: break
            }
        }
    }

    @ViewBuilder
    private var nearEdge: some View {
        let e = sheet.nearEdge
        let size = sheet.size
        // The always-exposed corner.
        Text("Leave a touch")
            .font(.foil(12, .medium)).tracking(0.8)
            .engraved(FoilInk.boneDim)
            .opacity(sheet.testEnds == nil ? 1 : 0.25)
            .position(x: 64, y: e.minY + 26)
            .allowsHitTesting(false)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { sheet.startMaking(at: CGPoint(x: 64, y: e.minY - 40), isNew: true) }
        // The lip: an isolated proof impression.
        if let ends = sheet.testEnds {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 14) {
                    Text("Test · \(max(Int(ends.timeIntervalSince(ctx.date).rounded(.up)), 0)) s\(sheet.testSimulated ? " · simulated" : "")")
                        .font(.foilMono(13, .semibold))
                    Button { sheet.cancelTest() } label: {
                        Text("Cancel").font(.foil(13, .semibold)).foregroundStyle(FoilInk.amber).foilHitSlop(14)
                    }
                    .buttonStyle(.plain)
                }
                .engraved()
            }
            .position(x: size.width / 2, y: e.minY - 4)
        } else if let failure = sheet.testFailure {
            // A real failure to arm the test, said plainly on the lip.
            Button {
                if sheet.access == .denied, let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                sheet.testFailure = nil
            } label: {
                Text("Test not armed · \(failure)")
                    .font(.foil(12, .semibold)).engraved(FoilInk.amber)
                    .fixedSize().frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .position(x: size.width / 2, y: e.minY - 4)
        } else {
            Button { sheet.startTest() } label: {
                Text("Test in 10 s")
                    .font(.foil(12, .medium)).tracking(0.8)
                    .engraved(FoilInk.boneDim)
                    .frame(width: 120, height: 44)
            }
            .buttonStyle(.plain)
            .position(x: size.width / 2, y: e.minY + 26)
            .accessibilityHint("Schedules a real alarm ten seconds from now that runs the selected mission chain.")
        }
        // Nap: a length of the near edge lifts from the right, one minute per 3 pt, and carries its reading.
        ZStack {
            let d = CGFloat(sheet.napDistance ?? 0)
            let length = sheet.napArmed ? min(150 + d, size.width - 16) : 56
            let lift = sheet.napArmed ? 10 + min(d, 240) * 0.1 : 4
            let x0 = size.width - length
            let edgeY = e.minY + 8
            // The daylight under the lifted length.
            Path { p in
                p.move(to: CGPoint(x: x0, y: edgeY))
                p.addLine(to: CGPoint(x: x0 + 18, y: edgeY - lift))
                p.addLine(to: CGPoint(x: size.width, y: edgeY - lift))
                p.addLine(to: CGPoint(x: size.width, y: edgeY))
                p.closeSubpath()
            }
            .fill(Color.black.opacity(0.75))
            // The lifted length itself, its fold at x0.
            Path { p in
                p.move(to: CGPoint(x: x0, y: edgeY))
                p.addLine(to: CGPoint(x: x0 + 18, y: edgeY - lift - 30))
                p.addLine(to: CGPoint(x: size.width, y: edgeY - lift - 30))
                p.addLine(to: CGPoint(x: size.width, y: edgeY - lift))
                p.addLine(to: CGPoint(x: x0 + 18, y: edgeY - lift))
                p.closeSubpath()
            }
            .fill(LinearGradient(colors: [FoilInk.carbon.opacity(sheet.napArmed ? 0.95 : 0.6), FoilInk.night.opacity(0.95)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                // Lit fold line.
                Path { p in p.move(to: CGPoint(x: x0, y: edgeY)); p.addLine(to: CGPoint(x: x0 + 18, y: edgeY - lift - 30)) }
                    .stroke(FoilInk.bone.opacity(0.35), lineWidth: 1)
            }
            if sheet.napArmed {
                // Graduations along the lifted length: a tick every 5 minutes, long every 30.
                Path { p in
                    var m = 5
                    while CGFloat(m - FoilDefaults.napRange.lowerBound) * 3 <= d, m <= FoilDefaults.napRange.upperBound {
                        if m >= FoilDefaults.napRange.lowerBound {
                            let x = size.width - 150 - CGFloat(m - FoilDefaults.napRange.lowerBound) * 3
                            if x > x0 + 20 {
                                p.move(to: CGPoint(x: x, y: edgeY - lift))
                                p.addLine(to: CGPoint(x: x, y: edgeY - lift - (m % 30 == 0 ? 9 : 5)))
                            }
                        }
                        m += 5
                    }
                }
                .stroke(FoilInk.bone.opacity(0.45), lineWidth: 0.8)
                let m = sheet.napMinutes
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("+\(m) min").font(.foilMono(17, .medium))
                    Text(FoilText.time(sheet.now.addingTimeInterval(Double(m * 60)))).font(.foilMono(13))
                }
                .engraved(FoilInk.bone)
                .fixedSize()
                .frame(width: 130, alignment: .trailing)
                .position(x: size.width - 14 - 65, y: edgeY - lift - 15)
                Text("Press the lifted edge down to seal it")
                    .font(.foil(10)).engraved(FoilInk.boneDim)
                    .fixedSize()
                    .frame(width: 220, alignment: .trailing)
                    .position(x: size.width - 14 - 110, y: edgeY - lift - 42)
            } else {
                Text("Nap")
                    .font(.foil(12, .medium)).tracking(0.8)
                    .engraved(FoilInk.boneDim)
                    .position(x: size.width - 30, y: edgeY - lift - 15)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sheet.napArmed ? "Nap, \(sheet.napMinutes) minutes" : "Nap corner")
        .accessibilityAdjustableAction { dir in
            sheet.napArmed = true
            sheet.napDistance = max((sheet.napDistance ?? 0) + (dir == .increment ? 15 : -15), 0)
        }
        .accessibilityAction(named: "Seal nap") { sheet.commitNap(print: nil) }
    }

    /// The erased patch's void stays in the sheet where it was; the same patch lies curled just below
    /// it. Undo seats that patch back into its void (it travels, flattens and its rules slide until
    /// they register with the sheet's) and only then is the alarm restored; a neighbour sharing the
    /// root was never cut and stays as it is.
    private func looseImpression(_ c: AlarmConfig) -> some View {
        // The cut as it was frozen at detachment (silhouette and lettering), never recomputed.
        let g = sheet.loosePatch ?? FoilPatchGeometry.of(c, layout: sheet.layout, now: sheet.now, text: sheet.looseText)
        let at = sheet.looseAt ?? CGPoint(x: sheet.size.width / 2, y: sheet.nearEdge.minY - 120)
        let void = g.center(contactAt: at)
        // Loose: slid a little down and aside, kept on the glass.
        let loosePos = CGPoint(x: min(max(void.x + 18, g.size.width / 2 + 4), max(sheet.size.width - g.size.width / 2 - 4, g.size.width / 2 + 4)),
                               y: min(void.y + 64, sheet.nearEdge.minY - g.size.height / 2 - 20))
        let k = seat
        let piece = FoilPatchGeometry.piece(void: void, loose: loosePos, seat: k)
        return ZStack(alignment: .topLeading) {
            FoilPatch(geometry: g, negative: true)
                .position(void)
                .allowsHitTesting(false)
            Path { p in p.move(to: void); p.addLine(to: loosePos) }
                .stroke(FoilInk.boneFaint, style: StrokeStyle(lineWidth: 0.6, dash: [2, 3]))
                .opacity(1 - k)
                .allowsHitTesting(false)
            Button {
                // Accepted the moment it is pressed: the loose piece can no longer lapse while it
                // travels home; the alarm is restored once the patch lies in its vacancy.
                guard sheet.acceptUndo() else { return }
                withAnimation(.easeInOut(duration: 0.7)) { seat = 1 }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(760))
                    sheet.pressBack()
                    seat = 0
                }
            } label: {
                // The label is the patch alone (its frame is the cut's), so seated its centre is the
                // vacancy's; the caption hangs below it without moving it.
                FoilPatch(geometry: g, slip: 1 - k)
                    .rotation3DEffect(.degrees(30 * (1 - k)), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.6)
                    .shadow(color: .black.opacity(0.7 * (1 - k)), radius: 6, x: 0, y: 5)
                    .overlay(alignment: .bottom) {
                        Text("loose · press it back").font(.foil(10)).engraved(FoilInk.boneDim).opacity(1 - k)
                            .fixedSize()
                            .offset(y: 16)
                            .allowsHitTesting(false)
                    }
                    // Only the impression itself is the grip: whatever shares its minute stays
                    // selectable around and under the lettering.
                    .contentShape(Path(ellipseIn: CGRect(x: g.contact.x - 40, y: g.contact.y - 40, width: 80, height: 80)))
            }
            .buttonStyle(.plain)
            .rotationEffect(.degrees(-5 * (1 - k)))
            .position(piece)
            .accessibilityLabel("Loose impression \(c.timeText) \(c.displayLabel)")
            .accessibilityHint("Press it back into its void to restore the alarm.")
        }
    }
}

// MARK: The crease while a morning is unfinished

struct FoilCrease: View {
    let sheet: FoilSheet
    let config: AlarmConfig
    let session: WakeSession
    @Environment(AlarmStore.self) private var store

    var body: some View {
        let size = sheet.size
        // This morning's own chain and progress (held as it rang).
        let progress = session.progress?.solved ?? 0
        let steps = (session.held ?? config).missionSteps
        let current = steps[min(progress, steps.count - 1)]
        let title = Self.title(label: (session.held ?? config).displayLabel, kind: current.kind,
                               check: session.acceptsConfirmation(at: sheet.now),
                               several: store.activeSessions(now: sheet.now).count > 1)
        let y0 = size.height * 0.42, y1 = size.height * 0.52
        Button {
            AlarmScheduler.beginMission(configID: config.id, morning: session.key(config.id))
        } label: {
            ZStack {
                // One taut crease: a ridge of light over a line of shadow.
                Path { p in p.move(to: CGPoint(x: -10, y: y0)); p.addLine(to: CGPoint(x: size.width + 10, y: y1)) }
                    .stroke(.black.opacity(0.7), lineWidth: 3)
                Path { p in p.move(to: CGPoint(x: -10, y: y0 - 2)); p.addLine(to: CGPoint(x: size.width + 10, y: y1 - 2)) }
                    .stroke(FoilInk.bone.opacity(0.45), lineWidth: 1)
                Text(title)
                    .font(.foil(14, .semibold)).tracking(0.6)
                    .engraved(FoilInk.amber)
                    .rotationEffect(.radians(atan2(y1 - y0, size.width)))
                    .position(x: size.width / 2, y: (y0 + y1) / 2 - 14)
            }
            .contentShape(Path { p in
                p.move(to: CGPoint(x: 0, y: y0 - 30)); p.addLine(to: CGPoint(x: size.width, y: y1 - 30))
                p.addLine(to: CGPoint(x: size.width, y: y1 + 20)); p.addLine(to: CGPoint(x: 0, y: y0 + 20)); p.closeSubpath()
            })
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// With several mornings open the crease names the one it returns to: "Swimming · Resume Tap in order".
    static func title(label: String, kind: MissionKind, check: Bool, several: Bool) -> String {
        let action = check ? "Answer the wake-up check" : "Resume \(FoilSpec.name(kind))"
        if several { return "\(label) · \(action)" }
        return check ? "Wake-up check · Answer" : "Missions unfinished · \(action)"
    }
}


/// A leader engraved into the foil: a cut line with its lit lower lip and a shadowed upper one, so it
/// stays legible across the graduations, ending in a small ring around the tip it names.
struct FoilLeader: View {
    let from: CGPoint
    let to: CGPoint
    var ring = true

    var body: some View {
        let len = max(hypot(to.x - from.x, to.y - from.y), 0.001)
        // Stop short of the tip so the ring, not the line, marks it.
        let stop = ring ? min(5, len) : 0
        let end = CGPoint(x: to.x - (to.x - from.x) / len * stop, y: to.y - (to.y - from.y) / len * stop)
        let line = Path { p in p.move(to: from); p.addLine(to: end) }
        ZStack {
            line.stroke(Color.black.opacity(0.75), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                .offset(y: -0.6)
            line.stroke(FoilInk.bone.opacity(0.95), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
            if ring {
                Circle().stroke(Color.black.opacity(0.75), lineWidth: 2.4).frame(width: 9, height: 9).position(to)
                Circle().stroke(FoilInk.bone.opacity(0.95), lineWidth: 1.1).frame(width: 9, height: 9).position(to)
            }
        }
        .allowsHitTesting(false)
    }
}
