import SwiftUI

@main
struct RiseApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Nothing is on screen at launch: a finished test whose finale never closed is forgotten.
        FoilTestChain.releaseFinished()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(AlarmStore.shared)
                .task {
                    // Nothing is asked at launch (alarms or notifications): permission comes from
                    // the person's own first action. Reminders already turned on are refreshed.
                    await SigningExpiry.refreshIfOptedIn()
                }
                .task {
                    // Rings Rise can see while it is in the foreground become observed history.
                    await AlarmScheduler.observeAlerts()
                }
                .task(id: scenePhase == .active) {
                    // While Rise is open (only then), the stored mornings follow the clock: a
                    // chain going quiet, a check's window closing, an open-ended chain needing
                    // more appointments armed. Settled synchronously at each, then re-armed.
                    guard scenePhase == .active else { return }
                    await Self.followDeadlines()
                }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Only on foreground: cheap, and it catches edits made while away.
            guard phase == .active else { return }
            // The clock first, synchronously, then the morning straight from stored state: it
            // must be on screen before AlarmKit is consulted. beginMission syncs behind it.
            AlarmStore.shared.settle(now: Date())
            openPendingMission()
            Task { await AlarmScheduler.sync() }
        }
    }

    /// Opening Rise while a morning is open (ringing, its check ringing, or spent and silent) goes
    /// straight to that morning, at its layer, with its target and input: the one last opened
    /// (persisted, through Week and backgrounding), else the first. A finish killed during its
    /// release reopens its own finale.
    @MainActor
    private func openPendingMission() {
        let store = AlarmStore.shared
        let now = Date()
        // A screen already open keeps its place only while its own morning is still open; one left
        // behind (a check whose deadline passed while locked) gives way to the restarted attempt.
        guard !DebugScene.active else { return }
        store.settle(now: now)
        let entry: PendingMission
        // A late system action that brought Rise forward holds the screen: nothing opens in its place.
        let action = AlarmScheduler.foregroundAction(current: store.pendingMission, entry: store.state.entry(at: now),
                                                     state: store.state, now: now)
        switch AlarmScheduler.foregroundEntry(action, hold: AlarmScheduler.lateActionHold, now: now) {
        case .keep: return
        case .dismiss: AlarmScheduler.present(nil); return
        case .show(let m): entry = m
        }
        let before = store.pendingMission
        if entry.finish != nil {
            AlarmScheduler.present(entry)
        } else {
            AlarmScheduler.beginMission(configID: nil, morning: entry.morning)
        }
        AlarmScheduler.lastForegroundEntry = .init(at: now, before: before, shown: store.pendingMission)
    }

    /// Sleeps until the next stored deadline (at most a minute at a time), then settles and syncs.
    @MainActor
    private static func followDeadlines() async {
        while !Task.isCancelled {
            let now = Date()
            let next = AlarmStore.shared.state.nextDeadline(after: now)
            let wait = min(max((next ?? now.addingTimeInterval(60)).timeIntervalSince(now), 0.5), 60)
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            if let next, Date() >= next {
                AlarmStore.shared.settle(now: Date())
                await AlarmScheduler.sync()
            }
        }
    }
}
