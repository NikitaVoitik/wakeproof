import AppIntents
import Foundation

// Siri and Shortcuts. These run inside Meet Me Here for a moment (no background mode)
// and hand the alarm to AlarmKit, exactly like the in-app buttons.

enum QuickLength: Int, AppEnum {
    // The sheet's Nap range (10…90 minutes).
    case m10 = 10, m15 = 15, m20 = 20, m30 = 30, m45 = 45, m60 = 60, m90 = 90

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Duration"
    static let caseDisplayRepresentations: [QuickLength: DisplayRepresentation] = [
        .m10: "10 minutes", .m15: "15 minutes", .m20: "20 minutes",
        .m30: "30 minutes", .m45: "45 minutes", .m60: "1 hour", .m90: "90 minutes",
    ]
}

struct QuickAlarmIntent: AppIntent {
    static let title: LocalizedStringResource = "Nap"
    static let description = IntentDescription("A Nap, exactly as the sheet's nap corner makes one: on the whole minute, a three-second Hold and one backup.")

    @Parameter(title: "In", default: .m20)
    var length: QuickLength

    static var parameterSummary: some ParameterSummary { Summary("Ring in \(\.$length)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard await AlarmScheduler.requestAuthorization() else {
            return .result(dialog: "\(Self.notAllowed)")
        }
        let config = await AlarmScheduler.addNap(minutes: length.rawValue)
        // Said from what the phone holds for its main alarm, not from the permission alone.
        let dialog = AlarmScheduler.napDialog(config, state: AlarmStore.shared.state)
        return .result(dialog: "\(dialog)")
    }

    /// Said wherever the person is (inside the app included): the one place to change it.
    static let notAllowed = "Meet Me Here isn't allowed to set alarms. In Settings, open Apps, then Meet Me Here, and turn on Alarms."
}

struct SetAlarmIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Meet Me Here Alarm"
    static let description = IntentDescription("Sets a one-time Meet Me Here alarm for the next time the clock shows this time.")

    @Parameter(title: "Time")
    var time: Date

    static var parameterSummary: some ParameterSummary { Summary("Set a Meet Me Here alarm for \(\.$time)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard await AlarmScheduler.requestAuthorization() else {
            return .result(dialog: "\(QuickAlarmIntent.notAllowed)")
        }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        let store = AlarmStore.shared
        var config = AlarmConfig()
        config.hour = parts.hour ?? 7
        config.minute = parts.minute ?? 0
        config.weekdays = []
        // Same missions as your regular alarm, if you have one.
        if let template = store.configs.first(where: { $0.enabled && !$0.isQuick }) {
            config.missions = template.missions
            config.scanPayload = template.scanPayload
            config.photoID = template.photoID
            config.backupsUntilDone = template.backupsUntilDone
            config.backupCount = template.backupCount
            config.backupIntervalMinutes = template.backupIntervalMinutes
            config.wakeCheckMinutes = template.wakeCheckMinutes
        }
        if let existing = store.configs.first(where: { !$0.repeats && $0.hour == config.hour && $0.minute == config.minute }) {
            config = existing
            config.enabled = true
        }
        store.upsert(config)
        await AlarmScheduler.sync()
        let saved = store.config(id: config.id) ?? config
        let when = saved.oneShotDate.map { "\(dayStamp($0).lowercased()) at \($0.formatted(date: .omitted, time: .shortened))" } ?? saved.timeText
        return .result(dialog: "Alarm set for \(when), \(saved.missionSummary.lowercased()).")
    }
}

struct NextAlarmIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Meet Me Here Alarm"
    static let description = IntentDescription("Tells you when Meet Me Here rings next.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let now = Date()
        let next = AlarmStore.shared.configs
            .filter(\.enabled)
            .compactMap { c in WakePlanner.nextOccurrence(of: c, after: now).map { (c, $0) } }
            .min { $0.1 < $1.1 }
        guard let (config, date) = next else {
            return .result(dialog: "No Meet Me Here alarms are on.")
        }
        let time = date.formatted(date: .omitted, time: .shortened)
        return .result(dialog: "\(config.displayLabel), \(dayStamp(date).lowercased()) at \(time), \(untilText(date)). Mission: \(config.missionSummary.lowercased()).")
    }
}

struct RiseShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: QuickAlarmIntent(),
            phrases: [
                "Quick alarm in \(.applicationName)",
                "Nap with \(.applicationName)",
                "\(.applicationName) me in \(\.$length)",
                "Quick \(.applicationName) alarm in \(\.$length)",
            ],
            shortTitle: "Nap",
            systemImageName: "timer"
        )
        AppShortcut(
            intent: SetAlarmIntent(),
            phrases: [
                "Set an alarm in \(.applicationName)",
                "Set a \(.applicationName) alarm",
            ],
            shortTitle: "Set Alarm",
            systemImageName: "alarm"
        )
        AppShortcut(
            intent: NextAlarmIntent(),
            phrases: [
                "When is my next \(.applicationName) alarm",
                "Next alarm in \(.applicationName)",
            ],
            shortTitle: "Next Alarm",
            systemImageName: "clock"
        )
    }
}
