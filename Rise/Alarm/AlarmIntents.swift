@preconcurrency import AlarmKit
import AppIntents
import Foundation

/// Runs when you tap Stop on the system alarm. It only stops that alarm and notes that it
/// rang: no scheduling happens here. Every appointment of the morning was handed to
/// AlarmKit in advance, and Rise reconciles the rest when it is next in the foreground.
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
            AlarmScheduler.noteRing(alarmID: id, evidence: .stopped)
        }
        return .result()
    }
}

/// The "Mission" button on the alarm: silences it and opens the app on the mission. The
/// remaining backups keep the appointments they were placed at.
struct StartMissionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Wake-up Mission"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @Parameter(title: "Alarm ID")
    var alarmID: String

    @Parameter(title: "Config ID")
    var configID: String

    /// For a check and its deadline: the occurrence and attempt that armed it (`MorningKey.token`).
    @Parameter(title: "Morning")
    var morning: String

    init(alarmID: String, configID: String, morning: String = "") {
        self.alarmID = alarmID
        self.configID = configID
        self.morning = morning
    }

    init() {
        self.alarmID = ""
        self.configID = ""
        self.morning = ""
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) {
            try? AlarmManager.shared.stop(id: id)
            AlarmScheduler.noteRing(alarmID: id, evidence: .opened)
        }
        if configID.hasPrefix("test:"), let test = UUID(uuidString: String(configID.dropFirst(5))) {
            AlarmScheduler.beginTest(id: test)
        } else {
            // Bound to the morning of the alarm that rang (main, backup, check or deadline), not
            // whichever of this alarm's mornings happens to be first.
            let config = UUID(uuidString: configID)
            let alarm = UUID(uuidString: alarmID)
            // The main alarm resolves to its due occurrence (one ID rings every occurrence), so an
            // earlier unfinished morning of the same alarm is never what this ring opens.
            // When no open morning owns that alarm, nothing opens (never another morning of it).
            // A check or its deadline carries the morning that armed it: that check, else its own
            // restarted attempt once; when that morning has ended, its cover (if up) goes.
            let store = AlarmStore.shared
            let armedFor = config.flatMap { MorningKey(configID: $0, token: morning) }
            let key = config.flatMap { c in alarm.flatMap { store.resolveRing(alarm: $0, configID: c, armedFor: armedFor) } }
            if let key {
                AlarmScheduler.beginMission(configID: config, morning: key)
            } else if let armedFor {
                AlarmScheduler.leaveLapsedCheck(armedFor)
            }
        }
        return .result()
    }
}
