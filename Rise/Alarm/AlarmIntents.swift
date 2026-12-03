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

    /// The alarm and, for a check, deadline or backup, the morning and appointment it was armed for:
    /// a late press from another morning silences and records nothing.
    @Parameter(title: "Config ID")
    var configID: String

    @Parameter(title: "Morning")
    var morning: String

    @Parameter(title: "Appointment")
    var appointment: String

    init(alarmID: String, configID: String = "", morning: String = "", appointment: String = "") {
        self.alarmID = alarmID
        self.configID = configID
        self.morning = morning
        self.appointment = appointment
    }
    init() { self.alarmID = ""; self.configID = ""; self.morning = ""; self.appointment = "" }

    var systemAction: AlarmScheduler.SystemAction {
        .init(kind: .stop, alarmID: alarmID, configID: configID, morning: morning, appointment: appointment)
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AlarmScheduler.runSystemAction(systemAction)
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

    /// The fixed appointment it was armed for ("" for the recurring main alarm).
    @Parameter(title: "Appointment")
    var appointment: String

    init(alarmID: String, configID: String, morning: String = "", appointment: String = "") {
        self.alarmID = alarmID
        self.configID = configID
        self.morning = morning
        self.appointment = appointment
    }

    init() {
        self.alarmID = ""
        self.configID = ""
        self.morning = ""
        self.appointment = ""
    }

    var systemAction: AlarmScheduler.SystemAction {
        .init(kind: .mission, alarmID: alarmID, configID: configID, morning: morning, appointment: appointment)
    }

    /// Identity first (before anything is silenced or recorded), then the morning it belongs to.
    @MainActor
    func perform() async throws -> some IntentResult {
        AlarmScheduler.runSystemAction(systemAction)
        return .result()
    }
}
