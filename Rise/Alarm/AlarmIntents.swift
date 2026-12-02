@preconcurrency import AlarmKit
import AppIntents
import Foundation

/// Runs when you tap Stop on the system alarm. iOS launches the app briefly in the
/// background for this (no background mode needed), so we can re-arm the next
/// morning even if the app is never opened.
struct StopAlarmIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Alarm"
    static let isDiscoverable = false

    @Parameter(title: "Alarm ID")
    var alarmID: String

    init(alarmID: String) { self.alarmID = alarmID }
    init() { self.alarmID = "" }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) {
            try? AlarmManager.shared.stop(id: id)
        }
        await AlarmScheduler.sync()
        return .result()
    }
}

/// The "Mission" button on the alarm: silences it, opens the app on the mission,
/// and pushes the backups out a little so they don't ring mid-mission.
struct StartMissionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Wake-up Mission"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @Parameter(title: "Alarm ID")
    var alarmID: String

    @Parameter(title: "Config ID")
    var configID: String

    init(alarmID: String, configID: String) {
        self.alarmID = alarmID
        self.configID = configID
    }

    init() {
        self.alarmID = ""
        self.configID = ""
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) {
            try? AlarmManager.shared.stop(id: id)
        }
        AlarmScheduler.beginMission(configID: UUID(uuidString: configID))
        return .result()
    }
}
