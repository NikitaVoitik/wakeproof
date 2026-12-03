import AlarmKit
import SwiftUI

/// Which design the app shows. "Meet Me Here" (Foil) unless launched with
/// `-RiseDesign reedglass`.
enum FoilDesign {
    static var isActive: Bool {
        (UserDefaults.standard.string(forKey: "RiseDesign") ?? "foil") == "foil"
    }
}

/// Home and morning for the Foil design: the sheet, with the mission chain
/// presented over it whenever a morning is pending.
struct FoilRoot: View {
    @Environment(AlarmStore.self) private var store

    // No onboarding screen: a fresh install opens on the sheet itself. Permission to ring is
    // asked at the first action that needs it, and the answer is shown on the sheet.
    var body: some View {
        @Bindable var store = store
        FoilSheetView()
            // The near edge (Nap, Leave a touch, Test) and the emergency strip live at the bottom:
            // the first swipe there is the sheet's, a second still goes home.
            .defersSystemGestures(on: .bottom)
            // Hidden tuning panel: three fingers held anywhere (FoilTuning).
            .background(FoilTuningTrigger().allowsHitTesting(false))
            .fullScreenCover(item: $store.pendingMission) { pending in
                FoilMissionView(pending: pending)
                    .defersSystemGestures(on: .bottom)
            }
            .task {
                FoilDebug.applyMorning(store: store)
                for await state in AlarmManager.shared.authorizationUpdates {
                    if state == .authorized, !DebugScene.fakeUndetermined { await AlarmScheduler.sync() }
                }
            }
    }
}
