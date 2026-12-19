import SwiftUI

@main
struct RiseApp: App {
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(AlarmStore.shared)
                .task {
                    // Authorization is requested from a user action (banner / first save):
                    // AlarmKit silently denies prompts fired during launch.
                    PhotoStore.backUp(AlarmStore.shared.state.configs.compactMap(\.photoID))
                    await SigningExpiry.scheduleReminders()
                    await SelfCheck.runIfRequested()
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
