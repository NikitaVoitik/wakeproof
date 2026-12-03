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

    /// Fired from a test alarm (either design's Test): run its frozen chain without touching
    /// any morning. Its `configID` is `test:<test request ID>`.
    @Parameter(title: "Test", default: false)
    var isTest: Bool

    /// The test request this alarm rang for (its AlarmKit alarm carries the same identity).
    private var testID: UUID? {
        if configID.hasPrefix("test:") { return UUID(uuidString: String(configID.dropFirst(5))) }
        return isTest ? UUID(uuidString: alarmID) : nil
    }

    init(alarmID: String, configID: String, isTest: Bool = false) {
        self.alarmID = alarmID
        self.configID = configID
        self.isTest = isTest
    }

    init() {
        self.alarmID = ""
        self.configID = ""
        self.isTest = false
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) {
            try? AlarmManager.shared.stop(id: id)
            AlarmScheduler.noteRing(alarmID: id, evidence: .opened)
        }
        if let test = testID {
            AlarmScheduler.beginTest(id: test)
        } else {
            // Bound to the morning of the alarm that rang (main, backup, check or deadline), not
            // whichever of this alarm's mornings happens to be first.
            let config = UUID(uuidString: configID)
            let alarm = UUID(uuidString: alarmID)
            let store = AlarmStore.shared
            store.settle(now: Date())
            let key = config.flatMap { c in alarm.flatMap { store.state.morningKey(alarm: $0, configID: c, at: Date()) } }
            AlarmScheduler.beginMission(configID: config, morning: key)
        }
        return .result()
    }
}
