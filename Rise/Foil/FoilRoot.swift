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
    @State private var authorization = DebugScene.fakeAuthorized ? .authorized
        : DebugScene.fakeUndetermined ? .notDetermined : AlarmScheduler.authorization
    @AppStorage("rise.onboarded") private var onboarded = false

    var body: some View {
        @Bindable var store = store
        FoilSheetView()
            .fullScreenCover(item: $store.pendingMission) { pending in
                FoilMissionView(pending: pending)
            }
            .fullScreenCover(isPresented: Binding(
                get: { !onboarded && authorization == .notDetermined && store.pendingMission == nil },
                set: { if !$0 { onboarded = true } }
            )) {
                OnboardingView {
                    authorization = await AlarmScheduler.requestAuthorization() ? .authorized : AlarmScheduler.authorization
                    await AlarmScheduler.sync()
                    onboarded = true
                } onLater: {
                    onboarded = true
                }
            }
            .task {
                FoilDebug.applyMorning(store: store)
                for await state in AlarmManager.shared.authorizationUpdates {
                    authorization = DebugScene.fakeAuthorized ? .authorized : DebugScene.fakeUndetermined ? .notDetermined : state
                    if state == .authorized { await AlarmScheduler.sync() }
                }
            }
    }
}
