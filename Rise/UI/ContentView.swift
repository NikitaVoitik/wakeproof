import AlarmKit
import SwiftUI

struct ContentView: View {
    @Environment(AlarmStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Namespace private var zoom

    @State private var editing: EditRequest?
    @State private var authorization = DebugScene.fakeAuthorized ? .authorized
        : DebugScene.fakeUndetermined ? .notDetermined : AlarmScheduler.authorization
    @State private var testScheduled = false
    @State private var showingExpiry = false
    @State private var showingHistory = false
    @State private var quickSet: Date?
    @State private var startTap = 0
    /// Light angle behind the glass, from the scroll position.
    @State private var reedShift: CGFloat = 0
    @AppStorage("rise.onboarded") private var onboarded = false
    @State private var flipped = false
    @State private var openCut: UUID?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The slab is home; VoiceOver and the largest text sizes get the same model
    /// as a plain list of cards.
    private var useSlab: Bool { !voiceOver && !typeSize.isAccessibilitySize && !DebugScene.is("cards") }

    var body: some View {
        @Bindable var store = store
        let now = Date()
        let live = store.activeSessions(now: now)
        let liveIDs = Set(live.map(\.0.id))
        // While a mission is pending it is the only hero; everything else stays compact.
        let featured = live.isEmpty ? featuredConfig(excluding: liveIDs, now: now) : nil
        let featuredNext = featured.flatMap { WakePlanner.nextOccurrence(of: $0, after: now) }
        // Alarms that ring at the same moment as the featured one come right after it.
        let sameTime: (AlarmConfig) -> Bool = { c in
            c.enabled && featuredNext != nil && WakePlanner.nextOccurrence(of: c, after: now) == featuredNext
        }
        // A paused mission's alarm lives in its live card until it's done.
        let rest = store.configs.filter { $0.id != featured?.id && !liveIDs.contains($0.id) }
        let companions = rest.filter(sameTime)
        let others = rest.filter { !sameTime($0) }
        let canCreate = authorization != .denied

        Group {
          if useSlab {
            SlabWorld(authorization: authorization, actions: slabActions, notice: slabNotice,
                      flipped: $flipped, openCut: $openCut)
          } else {
          NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    header(canCreate: canCreate && !store.configs.isEmpty)
                    notices

                    ForEach(live, id: \.0.id) { config, session in
                        LiveTicket(config: config, session: session, progress: store.missionProgress[config.id] ?? 0) {
                            startTap += 1
                            AlarmScheduler.beginMission(configID: config.id)
                        }
                    }

                    ForEach(store.pendingChecks(now: now), id: \.0.id) { config, session in
                        CheckTicket(config: config, session: session)
                    }

                    let expiresFirst = SigningExpiry.expirationDate.map { exp in featuredNext.map { exp < $0 } ?? true } ?? false
                    if expiresFirst { expiryWarning }

                    if let featured {
                        FeaturedTicket(config: featured, next: featuredNext, companions: companions,
                                       onToggle: toggle, onEdit: { edit($0, isNew: false) })
                        .modifier(TicketInteractions(config: featured, zoom: zoom, edit: edit, actions: actions))
                    }

                    if !expiresFirst { expiryWarning }

                    if !live.isEmpty, !others.isEmpty {
                        Stamp("Scheduled alarms")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                            .accessibilityAddTraits(.isHeader)
                    }

                    ForEach(others) { config in
                        CompactTicket(config: config, pending: liveIDs.contains(config.id)) { toggle(config, $0) }
                            .modifier(TicketInteractions(config: config, zoom: zoom, edit: edit, actions: actions))
                    }

                    if store.configs.isEmpty, authorization == .authorized { emptyState }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .animation(.spring(response: 0.3, dampingFraction: 0.9), value: store.configs)
            }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, y in
                let shift = (max(-18, min(18, y * 0.16)) * 2).rounded() / 2
                if shift != reedShift { reedShift = shift }
            }
            .environment(\.reedShift, reedShift)
            .background(Palette.desk.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
          }
          }
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: startTap)
        .sheet(item: $editing) { request in
            AlarmEditView(config: request.config, isNew: request.isNew)
                .navigationTransition(.zoom(sourceID: request.sourceID, in: zoom))
        }
        .sheet(isPresented: $showingHistory) { HistoryView() }
        .sheet(isPresented: $showingExpiry) {
            if let expiry = SigningExpiry.expirationDate {
                ExpirySheet(expiry: expiry)
            }
        }
        .fullScreenCover(item: $store.pendingMission) { pending in
            MissionView(pending: pending)
        }
        .fullScreenCover(isPresented: Binding(
            get: { !onboarded && authorization == .notDetermined && store.pendingMission == nil },
            set: { if !$0 { onboarded = true } }
        )) {
            OnboardingView {
                await requestAuthorization()
                onboarded = true
            } onLater: {
                onboarded = true
            }
        }
        .task {
            applyDebugScene()
            for await state in AlarmManager.shared.authorizationUpdates {
                authorization = DebugScene.fakeAuthorized ? .authorized : DebugScene.fakeUndetermined ? .notDetermined : state
                if state == .authorized { await AlarmScheduler.sync() }
            }
        }
    }

    // MARK: Sections

    private func header(canCreate: Bool) -> some View {
        HStack(spacing: 10) {
            Text("RISE")
                .font(.system(.subheadline, design: .monospaced).weight(.heavy))
                .tracking(3.2)
                .foregroundStyle(Palette.ink)
            Spacer()
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    if canCreate {
                        Button {
                            edit(freshAlarm(), isNew: true)
                        } label: {
                            Image(systemName: "plus")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(Palette.onSignal)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.circle)
                        .tint(Palette.signal)
                        .matchedTransitionSource(id: EditRequest.newSourceID, in: zoom)
                        .accessibilityLabel("New alarm")
                        .contextMenu { quickAlarmButtons }
                        .accessibilityAction(named: "Quick alarm in 20 minutes") { quick(20) }
                    }
                    Menu {
                        Menu("Quick alarm", systemImage: "timer") { quickAlarmButtons }
                            .disabled(authorization == .denied)
                        Button("Wake-up history", systemImage: "chart.bar.xaxis") { showingHistory = true }
                        Button("Test alarm in 10 seconds", systemImage: "bell.badge") { scheduleTest() }
                            .disabled(authorization == .denied)
                        if let remaining = SigningExpiry.timeRemaining() {
                            Button("Install: \(expiryText(remaining))", systemImage: "clock.arrow.circlepath") { showingExpiry = true }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Palette.ink)
                            .frame(width: 44, height: 44)
                            .overlay(alignment: .topTrailing) {
                                if let remaining = SigningExpiry.timeRemaining(), ExpiryTier(remaining: remaining) != .healthy {
                                    Circle().fill(ExpiryTier(remaining: remaining).color).frame(width: 10, height: 10).offset(x: -4, y: 4)
                                }
                            }
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("More")
                }
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var quickAlarmButtons: some View {
        ForEach([10, 20, 30, 45, 60, 90], id: \.self) { minutes in
            Button(minutes < 60 ? "In \(minutes) min" : minutes == 60 ? "In 1 h" : "In 1 h 30 min") { quick(minutes) }
        }
    }

    private func quick(_ minutes: Int) {
        Task {
            guard await AlarmScheduler.requestAuthorization() else { return }
            let config = await AlarmScheduler.addQuickAlarm(minutes: minutes)
            withAnimation { quickSet = config.oneShotDate }
            AccessibilityNotification.Announcement("Quick alarm set for \(config.timeText)").post()
            try? await Task.sleep(for: .seconds(6))
            withAnimation { quickSet = nil }
        }
    }

    @ViewBuilder
    private var notices: some View {
        if let quickSet {
            Notice(systemImage: "timer", title: "Quick alarm at \(quickSet.formatted(date: .omitted, time: .shortened))",
                   message: "Same missions and backups as your regular alarm. It deletes itself once you're up.") { EmptyView() }
                .transition(.opacity)
        }
        if testScheduled {
            Notice(systemImage: "bell.badge.fill", title: "Test alarm in 10 seconds",
                   message: "Lock your phone. Tap Mission on the alarm to try the whole morning.") { EmptyView() }
                .transition(.opacity)
        }
        if authorization == .notDetermined {
            Notice(systemImage: "alarm.fill", title: "Allow alarms so Rise can wake you",
                   message: "iOS rings your alarms even when Rise is closed. Finish your mission to stop the backups.") {
                Button { Task { await requestAuthorization() } } label: {
                    Text("Allow alarms").fontWeight(.semibold).foregroundStyle(Palette.onSignal)
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.signal)
            }
        } else if authorization == .denied {
            Notice(systemImage: "exclamationmark.triangle.fill", title: "Alarms are off for Rise",
                   message: "Nothing will ring until alarms are allowed in Settings.", tint: Palette.error) {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Text("Open Settings").fontWeight(.semibold).foregroundStyle(Palette.onSignal)
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.signal)
            }
        }
    }

    /// Only once the install is close to expiring; healthy status lives in the ••• menu.
    @ViewBuilder
    private var expiryWarning: some View {
        if let remaining = SigningExpiry.timeRemaining(), let expiry = SigningExpiry.expirationDate,
           ExpiryTier(remaining: remaining) != .healthy {
            Button { showingExpiry = true } label: {
                Notice(systemImage: remaining <= 0 ? "xmark.seal.fill" : "clock.badge.exclamationmark",
                       title: remaining <= 0 ? "Install expired — reinstall now"
                                             : "Reinstall by \(expiry.formatted(.dateTime.weekday(.wide).hour().minute()))",
                       message: "After that, Rise can't open to cancel backups. Scheduled alarms keep ringing until they finish.",
                       tint: ExpiryTier(remaining: remaining).color,
                       disclosure: true) { EmptyView() }
            }
            .buttonStyle(.plain)
        }
    }

    private var emptyState: some View {
        Slab(bandHeight: 0) {
            VStack(alignment: .leading, spacing: 14) {
                ReedBand(light: .at(minutes: 420), rib: 11, horizon: 1.6)
                    .frame(height: 72)
                    .clipShape(.rect(cornerRadius: 14))
                Text("Set your first alarm")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                Text("iOS rings even when Rise is closed. Finish your mission to clear the backups.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.pencil)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    edit(freshAlarm(), isNew: true)
                } label: {
                    Label("New alarm", systemImage: "plus")
                        .font(.headline)
                        .foregroundStyle(Palette.onSignal)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Palette.signal, in: .rect(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .matchedTransitionSource(id: EditRequest.newSourceID, in: zoom)
            }
        } band: { EmptyView() }
    }

    // MARK: Actions

    private func featuredConfig(excluding live: Set<UUID>, now: Date) -> AlarmConfig? {
        store.configs
            .filter { $0.enabled && !live.contains($0.id) }
            .compactMap { config in WakePlanner.nextOccurrence(of: config, after: now).map { (config, $0) } }
            .min { $0.1 < $1.1 }?.0
    }

    /// A new alarm starts at 07:00, or the next half hour nobody else uses.
    private func freshAlarm() -> AlarmConfig {
        var config = AlarmConfig()
        let taken = Set(store.configs.map { $0.hour * 60 + $0.minute })
        var minutes = config.hour * 60 + config.minute
        for _ in 0..<48 where taken.contains(minutes) { minutes = (minutes + 30) % (24 * 60) }
        config.hour = minutes / 60
        config.minute = minutes % 60
        return config
    }

    private func edit(_ config: AlarmConfig, isNew: Bool) {
        editing = EditRequest(config: config, isNew: isNew)
    }

    private func toggle(_ config: AlarmConfig, _ enabled: Bool) {
        var updated = config
        updated.enabled = enabled
        store.upsert(updated)
        Task {
            if enabled { await AlarmScheduler.requestAuthorization() }
            await AlarmScheduler.sync()
        }
    }

    private func scheduleTest() {
        Task {
            do {
                await AlarmScheduler.requestAuthorization()
                try await AlarmScheduler.scheduleTestAlarm()
                withAnimation { testScheduled = true }
                try? await Task.sleep(for: .seconds(15))
            } catch {}
            withAnimation { testScheduled = false }
        }
    }

    /// Opens the screen a design-eval scene asks for (debug builds only).
    private func applyDebugScene() {
        guard let scene = DebugScene.name else { return }
        let live = store.activeSessions().first?.0
        switch scene {
        case "editor-new": edit(freshAlarm(), isNew: true)
        case "editor-edit", "editor-add":
            if let config = DebugScene.configID.flatMap(store.config(id:)) ?? store.configs.first { edit(config, isNew: false) }
        case "expiry-sheet": showingExpiry = true
        case "history": if useSlab { flipped = true } else { showingHistory = true }
        case "chamber": openCut = DebugScene.configID ?? store.configs.first?.id
        case "mission", "finale", "emergency":
            if let live { store.pendingMission = PendingMission(configID: live.id, steps: live.missionSteps, startAt: DebugScene.chainStep) }
        case "check":
            if let live { store.pendingMission = PendingMission(configID: live.id, steps: [], isCheck: true) }
        default: break
        }
    }

    private func requestAuthorization() async {
        authorization = await AlarmScheduler.requestAuthorization() ? .authorized : AlarmScheduler.authorization
        await AlarmScheduler.sync()
    }

    private var slabNotice: String? {
        if let quickSet { return "Nap cut · rings \(quickSet.formatted(date: .omitted, time: .shortened))" }
        if testScheduled { return "Test alarm in 10 s · lock your phone" }
        return nil
    }

    private var slabActions: SlabActions {
        SlabActions(
            edit: { edit($0, isNew: false) },
            quick: quick,
            test: scheduleTest,
            showExpiry: { showingExpiry = true },
            requestAuth: {
                if authorization == .denied {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } else {
                    Task { await requestAuthorization() }
                }
            },
            beginMission: { id in
                startTap += 1
                AlarmScheduler.beginMission(configID: id)
            },
            preview: { config in
                store.pendingMission = PendingMission(configID: config.id, steps: config.missionSteps, preview: true)
            }
        )
    }

    private var actions: TicketActions {
        TicketActions(
            preview: { config in
                store.pendingMission = PendingMission(configID: config.id, steps: config.missionSteps, preview: true)
            },
            duplicate: { config in
                var copy = config
                copy.id = UUID()
                copy.enabled = false
                store.upsert(copy)
            },
            delete: { config in
                store.delete(id: config.id)
                Task { await AlarmScheduler.sync() }
            }
        )
    }
}

struct EditRequest: Identifiable {
    static let newSourceID = "rise.new-alarm"
    let config: AlarmConfig
    let isNew: Bool
    var id: UUID { config.id }
    var sourceID: AnyHashable { isNew ? AnyHashable(Self.newSourceID) : AnyHashable(config.id) }
}

struct TicketActions {
    let preview: (AlarmConfig) -> Void
    let duplicate: (AlarmConfig) -> Void
    let delete: (AlarmConfig) -> Void
}

/// Tap to edit (zooming out of the ticket), long-press for more.
private struct TicketInteractions: ViewModifier {
    let config: AlarmConfig
    let zoom: Namespace.ID
    let edit: (AlarmConfig, Bool) -> Void
    let actions: TicketActions

    func body(content: Content) -> some View {
        content
            .matchedTransitionSource(id: config.id, in: zoom)
            .contentShape(.rect)
            .onTapGesture { edit(config, false) }
            .accessibilityAction(named: "Edit") { edit(config, false) }
            .contextMenu {
                Button("Edit", systemImage: "pencil") { edit(config, false) }
                Button("Try the mission", systemImage: config.mission.systemImage) { actions.preview(config) }
                Button("Duplicate", systemImage: "plus.square.on.square") { actions.duplicate(config) }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { actions.delete(config) }
            }
    }
}
