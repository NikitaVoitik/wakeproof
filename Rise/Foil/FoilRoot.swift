import AlarmKit
import SwiftUI

/// Home and morning for the Foil design: the sheet, with the mission chain
/// presented over it whenever a morning is pending.
struct FoilRoot: View {
    @Environment(AlarmStore.self) private var store

    // No onboarding screen: a fresh install opens on the sheet itself. Permission to ring is
    // asked at the first action that needs it, and the answer is shown on the sheet.
    var body: some View {
        @Bindable var store = store
        FoilSheetView()
            .fullScreenCover(item: $store.pendingMission) { pending in
                FoilMissionView(pending: pending)
            }
            .task {
                FoilDebug.applyMorning(store: store)
                for await state in AlarmManager.shared.authorizationUpdates {
                    if state == .authorized, !DebugScene.fakeUndetermined { await AlarmScheduler.sync() }
                }
            }
    }
}
