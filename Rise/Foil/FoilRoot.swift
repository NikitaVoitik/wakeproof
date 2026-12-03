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
        // The Home indicator's swipe is the system's on the first try: the near edge (Nap, Leave a
        // touch, Test) and the emergency strip sit just inboard of it and ignore the indicator's band.
        FoilSheetView()
            // Hidden tuning panel: three fingers held anywhere (FoilTuning).
            .background(FoilTuningTrigger().allowsHitTesting(false))
            #if DEBUG
            .background(FoilDemoTouches().allowsHitTesting(false))
            #endif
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
