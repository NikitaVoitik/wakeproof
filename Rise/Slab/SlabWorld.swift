import AlarmKit
import SwiftUI

/// What the slab can ask the app to do.
struct SlabActions {
    var edit: (AlarmConfig) -> Void
    var quick: (Int) -> Void
    var test: () -> Void
    var showExpiry: () -> Void
    var requestAuth: () -> Void
    var beginMission: (UUID) -> Void
    var preview: (AlarmConfig) -> Void
}

/// Home, as one slab of stone. Slice across the days to cut an alarm; tap a cut
/// to split the slab open around it; pinch a cut shut to seal it; pull the NOW
/// wire down for a nap; flip the slab to read its underside.
struct SlabWorld: View {
    let authorization: AlarmManager.AuthorizationState
    let actions: SlabActions
    var notice: String?
    @Binding var flipped: Bool
    @Binding var openCut: UUID?

    @Environment(AlarmStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var tilt = Tilt.shared
    @State private var now = Date()
    @State private var frame = Frame()

    // Gesture state
    private enum Mode: Equatable { case idle, pending, cutting, napping, edge, ignored }
    @State private var mode = Mode.idle
    @State private var draftDays = 0...0
    @State private var draftMinute = 420
    @State private var draftPoint = CGPoint.zero
    @State private var lastY: CGFloat = 0
    @State private var accum: CGFloat = 0
    @State private var napIndex: Int?
    @State private var splitY: CGFloat = 0
    @State private var sealed = 0
    @State private var committed = 0

    private static let napOptions = [10, 15, 20, 30, 45, 60, 90]

    var body: some View {
        let layout = SlabLayout(size: frame.size, safeTop: frame.insets.top, safeBottom: frame.insets.bottom,
                                alarmMinutes: store.configs.map { $0.hour * 60 + $0.minute })
        let cuts = SlabCuts.make(store, layout: layout, now: now)
        ZStack {
            if frame.size.width > 0 {
                FlipCard(angle: flipped ? 180 : 0) {
                    front(layout, cuts)
                } back: {
                    Underside(layout: layout, records: Array(store.state.history.suffix(14).reversed()),
                              onFlip: flip, onTest: actions.test, onExpiry: actions.showExpiry)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Frame.self) { proxy in
            Frame(size: proxy.size, insets: proxy.safeAreaInsets)
        } action: { new in
            frame = Self.resolved(new)
        }
        .ignoresSafeArea()
        .background(Color.black)
        .preferredColorScheme(.dark)
        .onAppear { tilt.start(); now = .now }
        .onDisappear { tilt.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = .now; tilt.start() } else { tilt.stop() }
        }
        .onChange(of: store.configs) { _, _ in now = .now }
        // Opened from outside a tap (a debug scene): split the slab at the cut.
        .onChange(of: openCut, initial: true) { _, id in
            if let id, let cut = cuts.first(where: { $0.id == id }), abs(splitY - (cut.y + 30)) > 1 { splitY = cut.y + 30 }
        }
        .onChange(of: frame) { _, _ in
            if let id = openCut, let cut = cuts.first(where: { $0.id == id }) { splitY = cut.y + 30 }
        }
        .sensoryFeedback(.selection, trigger: draftDays)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.5), trigger: draftMinute)
        .sensoryFeedback(.impact(weight: .medium), trigger: napIndex)
        .sensoryFeedback(.impact(flexibility: .rigid), trigger: sealed)
        .sensoryFeedback(.success, trigger: committed)
    }

    private struct Frame: Equatable {
        var size = CGSize.zero
        var insets = EdgeInsets()
    }

    /// The slab ignores the safe area, so take the insets from the window when the proxy reports none.
    private static func resolved(_ f: Frame) -> Frame {
        var f = f
        if f.insets.top < 1, let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
            f.insets = EdgeInsets(top: window.safeAreaInsets.top, leading: 0, bottom: window.safeAreaInsets.bottom, trailing: 0)
        }
        return f
    }

    private var todayIndex: Int {
        Weekday(rawValue: Calendar.current.component(.weekday, from: now))?.mondayFirstIndex ?? 0
    }

    private var nowMinute: Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    // MARK: Front face

    @ViewBuilder
    private func front(_ layout: SlabLayout, _ cuts: [Cut]) -> some View {
        let opening = openCut != nil
        // The cut itself stays in view just above the opening.
        let chamberHeight = min(560, layout.size.height - layout.safeTop - layout.safeBottom - 134)
        let top = min(max(splitY, layout.safeTop + 110), layout.size.height - layout.safeBottom - 12 - chamberHeight)
        ZStack(alignment: .topLeading) {
            if let id = openCut, let cut = cuts.first(where: { $0.id == id }) {
                Chamber(config: cut.config, sky: Sky.rgbAt(Double(cut.config.hour * 60 + cut.config.minute)),
                        onClose: closeChamber, onAdvanced: { c in closeChamber(c); actions.edit(c) },
                        onPreview: actions.preview, onDelete: { delete(cut.config) })
                    .frame(width: layout.size.width, height: chamberHeight)
                    .offset(y: top)
                    .transition(.opacity)
                    .id(id)
            }
            world(layout, cuts)
                .mask { VStack(spacing: 0) { Rectangle().frame(height: max(splitY, 0)); Color.clear } }
                .offset(y: opening ? top - splitY : 0)
                .allowsHitTesting(!opening)
            world(layout, cuts)
                .mask { VStack(spacing: 0) { Color.clear.frame(height: max(splitY, 0)); Rectangle() } }
                .offset(y: opening ? top + chamberHeight - splitY : 0)
                .allowsHitTesting(!opening)
            if opening {
                // Tapping the stone above or below closes the chamber.
                Color.clear.frame(height: max(top, 0)).contentShape(.rect).onTapGesture { closeChamber(nil) }
                Color.clear.frame(height: max(layout.size.height - top - chamberHeight, 0)).contentShape(.rect)
                    .offset(y: top + chamberHeight).onTapGesture { closeChamber(nil) }
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.86), value: openCut)
        .contentShape(.rect)
        .gesture(drag(layout, cuts), including: opening ? .subviews : .all)
        .simultaneousGesture(pinch(layout, cuts), including: opening ? .subviews : .all)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rise. Turn on VoiceOver mode to edit alarms as a list.")
    }

    private func world(_ layout: SlabLayout, _ cuts: [Cut]) -> some View {
        let t = CGPoint(x: tilt.x, y: tilt.y)
        let draft = mode == .cutting ? draftCut(layout) : nil
        let next = cuts.first { $0.nextDay != nil }
        let today = todayIndex
        let minute = nowMinute
        let tether: (CGFloat, String)? = napIndex.map { i in
            let m = Self.napOptions[i]
            let when = now.addingTimeInterval(Double(m * 60)).formatted(date: .omitted, time: .shortened)
            return (CGFloat(36 + i * 36), "+\(m) min · \(when)")
        }
        return ZStack {
            // The sky, a few millimetres behind the stone.
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(Sky.gradient(layout, brightness: 0.92), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                if let next, let day = next.nextDay {
                    let c = CGPoint(x: layout.x(day: day) + layout.colWidth / 2, y: next.y)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 110, y: c.y - 110, width: 220, height: 220)),
                             with: .radialGradient(Gradient(colors: [.white.opacity(0.55), .white.opacity(0)]), center: c, startRadius: 0, endRadius: 110))
                }
                for cut in cuts where cut.live != nil {
                    for r in cut.rects(layout) {
                        ctx.fill(Path(r.insetBy(dx: -30, dy: -30)), with: .color(SlabPainter.ember))
                    }
                }
            }
            .scaleEffect(1.08)
            .offset(x: t.x * 9, y: t.y * 9)

            // The stone, with everything cut through it.
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(SlabPainter.stone))
                SlabPainter.holes(&ctx, layout: layout, cuts: cuts, draft: draft)
            }
            .colorEffect(ShaderLibrary.stoneGrain(.float2(layout.size), .float2(Float(t.x), Float(t.y)), .float(1)))

            // On the stone: bevels, crossbars, engravings, the present.
            Canvas { ctx, size in
                SlabPainter.bezel(&ctx, layout: layout, today: today, nextDay: next?.nextDay)
                SlabPainter.details(&ctx, layout: layout, cuts: cuts, draft: draft, tilt: t, now: now)
                if cuts.isEmpty, draft == nil { ghost(&ctx, layout) }
                SlabPainter.now(&ctx, layout: layout, today: today, minute: minute, next: next, tether: tether)
                if let draft { loupe(&ctx, layout, draft) }
                status(&ctx, layout, cuts: cuts, next: next)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .clipped()
    }

    // MARK: Drawing helpers

    private func ghost(_ ctx: inout GraphicsContext, _ layout: SlabLayout) {
        let y = layout.y(minute: 420)
        var p = Path()
        p.move(to: CGPoint(x: layout.x(day: 0) + 8, y: y))
        p.addLine(to: CGPoint(x: layout.x(day: 5) - 8, y: y))
        ctx.stroke(p, with: .color(SlabPainter.engravingLit.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
        SlabPainter.engrave(&ctx, Text("Slice across the stone, Monday to Friday,\nto cut your first alarm.")
            .font(.system(size: 13, weight: .medium)), at: CGPoint(x: layout.x(day: 0) + 8, y: y + 14), anchor: .topLeading, lit: true)
    }

    private func loupe(_ ctx: inout GraphicsContext, _ layout: SlabLayout, _ draft: Cut) {
        let days = draftDays.count == 7 ? "EVERY DAY"
            : draftDays.count == 1 ? Weekday.mondayFirst[draftDays.lowerBound].fullName.uppercased()
            : "\(Weekday.mondayFirst[draftDays.lowerBound].shortName) – \(Weekday.mondayFirst[draftDays.upperBound].shortName)".uppercased()
        let p = CGPoint(x: min(max(draftPoint.x, 110), layout.size.width - 110), y: max(draftPoint.y - 96, layout.safeTop + 40))
        ctx.drawLayer { l in
            l.addFilter(.shadow(color: .black.opacity(0.9), radius: 18))
            l.draw(Text(draft.config.timeText).font(.system(size: 58, weight: .semibold).monospacedDigit()).foregroundStyle(SlabPainter.wire),
                   at: p, anchor: .center)
        }
        ctx.draw(Text(days).font(.system(size: 11, weight: .bold, design: .monospaced)).tracking(1.5).foregroundStyle(SlabPainter.wire.opacity(0.8)),
                 at: CGPoint(x: p.x, y: p.y + 38), anchor: .center)
    }

    private func status(_ ctx: inout GraphicsContext, _ layout: SlabLayout, cuts: [Cut], next: Cut?) {
        let y = layout.fieldBottom + 22
        var line: String
        var lit = false
        if let live = cuts.first(where: { $0.live != nil }), let session = live.live {
            let ring = session.nextBackup(after: now).map { $0.formatted(date: .omitted, time: .shortened) } ?? "soon"
            line = "● BACKUPS RINGING · NEXT \(ring) · TAP HERE"
            lit = true
        } else if authorization == .notDetermined {
            line = "● ALARMS AREN'T ALLOWED YET · TAP HERE"
            lit = true
        } else if authorization == .denied {
            line = "● ALARMS ARE OFF IN SETTINGS · TAP HERE"
            lit = true
        } else if let notice {
            line = notice.uppercased()
            lit = true
        } else if let next, let config = Optional(next.config), let when = WakePlanner.nextOccurrence(of: config, after: now) {
            line = "NEXT · \(dayStamp(when).uppercased()) \(config.timeText) · \(untilText(when, now: now).uppercased())"
        } else {
            line = cuts.isEmpty ? "NO ALARMS CUT YET" : "EVERY CUT IS SEALED"
        }
        SlabPainter.engrave(&ctx, Text(line).font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1.1),
                            at: CGPoint(x: 16, y: y), anchor: .leading, lit: true, color: lit ? SlabPainter.ember : nil)
        SlabPainter.engrave(&ctx, Text("SLICE TO CUT · TAP TO OPEN · PINCH TO SEAL · PULL NOW TO NAP")
            .font(.system(size: 8, weight: .semibold, design: .monospaced)).tracking(0.6),
                            at: CGPoint(x: 16, y: y + 17), anchor: .leading)
        // The milled corner you turn the slab over by.
        let corner = CGPoint(x: layout.size.width - 22, y: y + 6)
        var glyph = ctx.resolve(Image(systemName: "arrow.trianglehead.2.clockwise.rotate.90"))
        glyph.shading = .color(SlabPainter.engravingLit)
        ctx.draw(glyph, in: CGRect(x: corner.x - 9, y: corner.y - 9, width: 18, height: 18))
        if let remaining = SigningExpiry.timeRemaining(), ExpiryTier(remaining: remaining) != .healthy,
           let expiry = SigningExpiry.expirationDate {
            let text = remaining <= 0 ? "INSTALL EXPIRED · TAP" : "REINSTALL BY \(expiry.formatted(.dateTime.weekday(.abbreviated).hour().minute()).uppercased())"
            SlabPainter.engrave(&ctx, Text(text).font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1),
                                at: CGPoint(x: layout.size.width - 16, y: layout.fieldTop - 44), anchor: .trailing, lit: true,
                                color: ExpiryTier(remaining: remaining).color)
        }
    }

    // MARK: Draft

    private func draftCut(_ layout: SlabLayout) -> Cut {
        var config = AlarmConfig()
        config.hour = draftMinute / 60
        config.minute = draftMinute % 60
        config.weekdays = Set(draftDays.map { Weekday.mondayFirst[$0] })
        return Cut(config: config, shape: .span, segments: [draftDays], y: layout.y(minute: Double(draftMinute)))
    }

    // MARK: Gestures

    private func drag(_ layout: SlabLayout, _ cuts: [Cut]) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                let p = v.startLocation
                let dx = v.translation.width, dy = v.translation.height
                switch mode {
                case .idle:
                    mode = p.x > layout.size.width - 18 ? .edge : .pending
                case .pending:
                    guard hypot(dx, dy) > 10 else { return }
                    let nowY = layout.y(minute: nowMinute)
                    let inToday = p.x >= layout.x(day: todayIndex) - 12 && p.x <= layout.x(day: todayIndex) + layout.colWidth + 12
                    if inToday, abs(p.y - nowY) < 26, dy > 0, abs(dy) > abs(dx) {
                        mode = .napping
                    } else if abs(dx) > abs(dy), !cuts.contains(where: { $0.hitRect(layout).contains(p) }) {
                        let start = Int((layout.minute(at: p.y) / 5).rounded()) * 5
                        draftMinute = min(max(start, 0), 1435)
                        let d = layout.column(at: p.x)
                        draftDays = d...d
                        lastY = v.location.y
                        accum = 0
                        mode = .cutting
                    } else {
                        mode = .ignored
                    }
                case .cutting:
                    let d0 = layout.column(at: p.x), d1 = layout.column(at: v.location.x)
                    let range = min(d0, d1)...max(d0, d1)
                    if range != draftDays { draftDays = range }
                    // Vernier: slow moves are single minutes, fast moves jump in fives.
                    let fast = abs(v.velocity.height) > 280
                    let per: CGFloat = fast ? 6 : 5
                    accum += v.location.y - lastY
                    lastY = v.location.y
                    var m = draftMinute
                    while abs(accum) >= per {
                        let s = accum > 0 ? 1 : -1
                        m += fast ? 5 * s : s
                        accum -= per * CGFloat(s)
                    }
                    if fast { m = Int((Double(m) / 5).rounded()) * 5 }
                    m = min(max(m, 0), 1439)
                    if m != draftMinute { draftMinute = m }
                    draftPoint = v.location
                case .napping:
                    let i = Int((dy - 24) / 36)
                    let idx = dy < 24 ? nil : min(max(i, 0), Self.napOptions.count - 1)
                    if idx != napIndex { napIndex = idx }
                default:
                    break
                }
            }
            .onEnded { v in
                defer { mode = .idle; napIndex = nil }
                switch mode {
                case .pending, .idle:
                    tap(at: v.location, layout, cuts)
                case .cutting:
                    commitDraft(layout)
                case .napping:
                    if let i = napIndex { actions.quick(Self.napOptions[i]) }
                case .edge:
                    if v.translation.width < -50 { flip() }
                default:
                    break
                }
            }
    }

    private func pinch(_ layout: SlabLayout, _ cuts: [Cut]) -> some Gesture {
        MagnifyGesture()
            .onEnded { v in
                guard let cut = cuts.first(where: { $0.hitRect(layout).insetBy(dx: -10, dy: -20).contains(v.startLocation) }),
                      cut.live == nil else { return }
                var config = cut.config
                if v.magnification < 0.78, config.enabled { config.enabled = false }
                else if v.magnification > 1.25, !config.enabled { config.enabled = true }
                else { return }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { store.upsert(config) }
                sealed += 1
                Task {
                    if config.enabled { await AlarmScheduler.requestAuthorization() }
                    await AlarmScheduler.sync()
                }
            }
    }

    private func tap(at p: CGPoint, _ layout: SlabLayout, _ cuts: [Cut]) {
        let bottom = layout.fieldBottom + 6
        if p.y > bottom, p.x > layout.size.width - 64 { flip(); return }
        if p.y > bottom {
            if let live = cuts.first(where: { $0.live != nil }) { actions.beginMission(live.id) }
            else if authorization != .authorized { actions.requestAuth() }
            return
        }
        if p.y < layout.fieldTop - 30, p.x > layout.size.width / 2,
           let remaining = SigningExpiry.timeRemaining(), ExpiryTier(remaining: remaining) != .healthy {
            actions.showExpiry()
            return
        }
        if let cut = cuts.first(where: { $0.hitRect(layout).contains(p) }) {
            if cut.live != nil { actions.beginMission(cut.id); return }
            open(cut)
        }
    }

    private func open(_ cut: Cut) {
        splitY = cut.y + 30
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { openCut = cut.id }
    }

    private func closeChamber(_ config: AlarmConfig?) {
        if let config, config != store.config(id: config.id) {
            store.upsert(config)
            Task {
                await AlarmScheduler.requestAuthorization()
                await AlarmScheduler.sync()
            }
        }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { openCut = nil }
    }

    private func delete(_ config: AlarmConfig) {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { openCut = nil }
        store.delete(id: config.id)
        Task { await AlarmScheduler.sync() }
    }

    private func commitDraft(_ layout: SlabLayout) {
        var config = AlarmConfig()
        config.hour = draftMinute / 60
        config.minute = draftMinute % 60
        config.weekdays = Set(draftDays.map { Weekday.mondayFirst[$0] })
        // A new cut carries the missions and backups of the alarm above it, if any.
        if let template = store.configs.first(where: { !$0.isQuick && $0.repeats }) {
            config.missions = template.missions.filter { $0.kind != .scan && $0.kind != .photo }
            if config.missions.isEmpty { config.missions = [MissionStep(kind: .math)] }
            config.backupsUntilDone = template.backupsUntilDone
            config.backupCount = template.backupCount
            config.backupIntervalMinutes = template.backupIntervalMinutes
        }
        store.upsert(config)
        committed += 1
        Task {
            await AlarmScheduler.requestAuthorization()
            await AlarmScheduler.sync()
        }
        let id = config.id
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            let fresh = SlabLayout(size: layout.size, safeTop: layout.safeTop, safeBottom: layout.safeBottom,
                                   alarmMinutes: store.configs.map { $0.hour * 60 + $0.minute })
            if let cut = SlabCuts.make(store, layout: fresh, now: .now).first(where: { $0.id == id }) { open(cut) }
        }
    }

    private func flip() {
        withAnimation(.spring(response: 0.8, dampingFraction: 0.82)) { flipped.toggle() }
    }
}

extension Weekday {
    var fullName: String { Calendar.current.weekdaySymbols[rawValue - 1] }
    var shortName: String { Calendar.current.shortWeekdaySymbols[rawValue - 1] }
}

/// A two-faced object turned about its vertical axis.
struct FlipCard<Front: View, Back: View>: View, Animatable {
    var angle: Double
    @ViewBuilder var front: Front
    @ViewBuilder var back: Back

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let lift = sin(angle * .pi / 180)
        ZStack {
            front.opacity(angle < 90 ? 1 : 0).allowsHitTesting(angle < 90)
            back
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                .opacity(angle >= 90 ? 1 : 0)
                .allowsHitTesting(angle >= 90)
        }
        .scaleEffect(1 - lift * 0.14)
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
        .background(Color.black)
    }
}
