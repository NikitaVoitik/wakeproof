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

    var body: some View {
        ZStack(alignment: .topLeading) {
            FoilCanvas(stage: sheet.stage) { sheet.handle($0) }
                .ignoresSafeArea()
            overlays
                .ignoresSafeArea()
        }
        .onAppear {
            let window = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow
            if let insets = window?.safeAreaInsets, insets.top > 0 {
                sheet.safeTop = insets.top
                sheet.safeBottom = insets.bottom
            }
        }
        .onChange(of: store.state.configs) { _, _ in sheet.now = Date(); sheet.stage.redraw() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { sheet.now = Date(); sheet.stage.redraw() }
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
        }
    }
}

// MARK: Face-on and edge-on

struct FoilFaceOverlay: View {
    @Bindable var sheet: FoilSheet
    @Environment(AlarmStore.self) private var store

    var body: some View {
        let size = sheet.size
        let turned = min(abs(sheet.stage.pose.turn) / 1.1, 1)
        ZStack(alignment: .topLeading) {
            dateLine
            if let featured = sheet.featured {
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
            dentLabels
            if let id = sheet.touchedID, let config = store.config(id: id) {
                readout(config)
            }
            datedEdge
            if let (config, session) = sheet.activeMorning {
                FoilCrease(sheet: sheet, config: config, session: session)
                FoilEmergencyStrip(configID: config.id, compact: true)
                    .frame(width: size.width)
                    .position(x: size.width / 2, y: size.height - sheet.safeBottom - 30)
            } else {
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
        .position(x: 16 + 150, y: sheet.safeTop + 6)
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
        let splay = sheet.splayOffsets()
        let showAll = sheet.mode == .edge || !splay.isEmpty
        let configs = store.configs
        ForEach(configs) { c in
            // Coincident alarms share a root; their names stack apart.
            let twins = configs.filter { $0.hour == c.hour && $0.minute == c.minute }
            let twinIndex = CGFloat(twins.firstIndex { $0.id == c.id } ?? 0)
            let root = sheet.dentPoint(c)
            let off = splay[c.id] ?? 0
            let apex = sheet.stage.screen(CGPoint(x: root.x + off, y: root.y), z: -14)
            let rootScreen = sheet.stage.screen(root, z: -14)
            ZStack(alignment: .topLeading) {
                if abs(off) > 1 {
                    Path { p in p.move(to: rootScreen); p.addLine(to: apex) }
                        .stroke(FoilInk.boneFaint, lineWidth: 0.8)
                }
                if showAll || !c.enabled {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(c.timeText).font(.foilMono(13, .semibold))
                        if showAll { Text(c.displayLabel).font(.foil(10)).lineLimit(1) }
                        if !c.enabled { Text("Off").font(.foil(9, .bold)).tracking(1).foregroundStyle(FoilInk.daylight.opacity(0.8)) }
                    }
                    .engraved(c.enabled ? FoilInk.bone : FoilInk.boneDim)
                    .fixedSize()
                    .position(x: apex.x + 34, y: apex.y - 14 + twinIndex * 30)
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

    private func readout(_ c: AlarmConfig) -> some View {
        let p = sheet.stage.screen(sheet.dentPoint(c))
        let x = min(max(p.x, 120), sheet.size.width - 130)
        // Clear of the finger and every splayed label: low on the sheet, unless the impression is there.
        let low = sheet.size.height - sheet.safeBottom - 160
        let y = p.y > low - 90 ? sheet.safeTop + 260 : low
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(c.timeText).font(.foilMono(30, .light))
                Text(c.displayLabel).font(.foil(15))
            }
            Text(FoilText.schedule(c, now: sheet.now)).font(.foil(12)).opacity(0.8)
            Text(c.enabled ? "On · hold the ridge to open it" : "Off · shim in · hold to open").font(.foil(11)).opacity(0.6)
        }
        .engraved()
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(FoilInk.violetDeep.opacity(0.55), in: .rect(cornerRadius: 10))
        .fixedSize()
        .position(x: x, y: y)
        .onTapGesture { sheet.clearReadout() }
    }

    /// The dated edge: seven pleat edges, one per day of the week ahead.
    private var datedEdge: some View {
        let r = sheet.datedEdge
        return ZStack(alignment: .topLeading) {
            ForEach(0..<7, id: \.self) { d in
                let day = sheet.startOfDay(d)
                let has = sheet.occurrences(onDay: d).count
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
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Dated edge")
        .accessibilityHint("Drag along it to scrub the week; roll it inward to turn the week edge-on.")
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
                    Button("Cancel") { sheet.cancelTest() }
                        .font(.foil(13, .semibold))
                        .foregroundStyle(FoilInk.amber)
                }
                .engraved()
            }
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
        // The Nap corner, measured from now.
        ZStack {
            if sheet.napArmed {
                let m = sheet.napMinutes
                VStack(alignment: .trailing, spacing: 2) {
                    Text("+\(m) min").font(.foilMono(22, .light))
                    Text(FoilText.time(Date().addingTimeInterval(Double(m * 60)))).font(.foilMono(13))
                    Text("Press it down to leave Nap").font(.foil(10)).opacity(0.7)
                }
                .engraved()
                .fixedSize()
                .position(x: size.width - 84, y: e.minY - 30 - (sheet.napDistance ?? 0) * 0.5)
            }
            Text("Nap")
                .font(.foil(12, .medium)).tracking(0.8)
                .engraved(FoilInk.boneDim)
                .position(x: size.width - 40, y: e.minY + 26)
            // A dog-eared corner lifting with the pull.
            Path { p in
                let lift = CGFloat(sheet.napDistance ?? 0) * 0.5
                p.move(to: CGPoint(x: size.width, y: e.minY + 60 - lift))
                p.addLine(to: CGPoint(x: size.width - 40 - lift * 0.6, y: e.minY + 60))
                p.addLine(to: CGPoint(x: size.width, y: e.minY + 60))
            }
            .fill(FoilInk.carbon.opacity(sheet.napArmed ? 0.9 : 0.5))
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sheet.napArmed ? "Nap, \(sheet.napMinutes) minutes" : "Nap corner")
        .accessibilityAdjustableAction { dir in
            sheet.napArmed = true
            sheet.napDistance = max((sheet.napDistance ?? 0) + (dir == .increment ? 15 : -15), 0)
        }
        .accessibilityAction(named: "Leave nap") { sheet.commitNap() }
    }

    private func looseImpression(_ c: AlarmConfig) -> some View {
        Button { sheet.pressBack() } label: {
            VStack(spacing: 2) {
                Text("\(c.timeText) · \(c.displayLabel)").font(.foil(14, .semibold))
                Text("Loose impression · press back to undo").font(.foil(10)).opacity(0.75)
            }
            .engraved(FoilInk.carbonInk)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(FoilInk.carbon, in: .rect(cornerRadius: 12))
            .rotationEffect(.degrees(-4))
        }
        .buttonStyle(.plain)
        .position(x: sheet.size.width / 2, y: sheet.nearEdge.minY - 50)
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
        let progress = store.missionProgress[config.id] ?? 0
        let steps = config.missionSteps
        let current = steps[min(progress, steps.count - 1)]
        let title = session.acceptsConfirmation(at: sheet.now) ? "Wake-up check · Answer" :
            "Missions unfinished · Resume \(FoilSpec.name(current.kind))"
        let y0 = size.height * 0.42, y1 = size.height * 0.52
        Button {
            AlarmScheduler.beginMission(configID: config.id)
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
}
