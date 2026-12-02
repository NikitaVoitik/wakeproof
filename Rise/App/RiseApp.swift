import SwiftUI

@main
struct RiseApp: App {
    @Environment(\.scenePhase) private var scenePhase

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
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Only on foreground: cheap, and it catches edits made while away.
            guard phase == .active else { return }
            // Mission first, straight from stored state: it must be on screen before
            // AlarmKit is consulted. beginMission syncs behind it.
            if !openPendingMission() {
                Task { await AlarmScheduler.sync() }
            }
        }
    }

    /// Opening Rise while backups are still coming means you're here for the
    /// mission: go straight to it instead of making you find the button.
    @MainActor
    private func openPendingMission() -> Bool {
        let store = AlarmStore.shared
        guard !DebugScene.active, store.pendingMission == nil,
              let (config, _) = store.activeSessions().first else { return false }
        AlarmScheduler.beginMission(configID: config.id)
        return true
    }
}
