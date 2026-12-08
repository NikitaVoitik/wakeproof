@preconcurrency import AlarmKit
import Foundation

/// Proves from the outside that alarms are really armed on the phone.
///
/// Launch with arguments (e.g. `xcrun devicectl device process launch --console
/// --device <udid> dev.nikitavoitik.rise -RiseSelfCheck 1`) and the app prints what it
/// has stored next to what AlarmKit actually holds, and flags any alarm that iOS
/// doesn't know about. `-RiseSelfTest <seconds>` also arms the test alarm that far ahead.
/// The report is also written to Documents/selfcheck.txt.
@MainActor
enum SelfCheck {
    private static let defaults = UserDefaults.standard
    static var requested: Bool { defaults.bool(forKey: "RiseSelfCheck") || defaults.object(forKey: "RiseSelfTest") != nil }

    static func runIfRequested() async {
        guard requested else { return }
        var lines: [String] = []
        if let seconds = defaults.object(forKey: "RiseSelfTest").map({ _ in defaults.double(forKey: "RiseSelfTest") }), seconds > 0 {
            do {
                try await AlarmScheduler.scheduleTestAlarm(in: seconds)
                lines.append("TEST alarm armed for \(stamp(Date().addingTimeInterval(seconds)))")
            } catch {
                lines.append("PROBLEM: test alarm failed: \(error)")
            }
        }
        await AlarmScheduler.sync()
        lines += report()
        let text = lines.joined(separator: "\n")
        print("=== RISE SELF-CHECK ===\n\(text)\n=== END ===")
        if let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? text.write(to: dir.appendingPathComponent("selfcheck.txt"), atomically: true, encoding: .utf8)
        }
    }

    private static func stamp(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour(.twoDigits(amPM: .omitted)).minute().second())
    }

    private static func describe(_ schedule: Alarm.Schedule?) -> String {
        switch schedule {
        case .fixed(let date): return "once at \(stamp(date))"
        case .relative(let r):
            let time = String(format: "%02d:%02d", r.time.hour, r.time.minute)
            switch r.repeats {
            case .weekly(let days): return "\(time) weekly on \(days.map(\.rawValue).joined(separator: ","))"
            default: return "\(time) (no repeat)"
            }
        case nil: return "no schedule"
        @unknown default: return String(describing: schedule)
        }
    }

    static func report(now: Date = Date()) -> [String] {
        let store = AlarmStore.shared
        var out = ["now: \(stamp(now)) \(TimeZone.current.identifier)",
                   "authorization: \(AlarmManager.shared.authorizationState)"]
        let live: [Alarm]
        do { live = try AlarmManager.shared.alarms } catch {
            return out + ["PROBLEM: reading AlarmKit alarms failed: \(error)"]
        }
        let byID = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var problems = 0
        var accounted = Set<UUID>([AlarmScheduler.testAlarmID])
        out.append("stored alarms: \(store.configs.count), AlarmKit holds: \(live.count)")
        for config in store.configs {
            let next = WakePlanner.nextOccurrence(of: config, after: now)
            let missions = config.missionSteps.map(\.kind.title).joined(separator: "+")
            let backups = config.backupsUntilDone ? "until done" : "\(config.backupCount)"
            out.append("- \(config.timeText) \(config.repeatText) \"\(config.displayLabel)\" \(config.enabled ? "ON" : "off") · \(missions) · backups \(backups) every \(config.backupIntervalMinutes) min")
            accounted.insert(config.id)
            if let main = byID[config.id] {
                out.append("    main: \(describe(main.schedule)) [\(main.state)] · next \(next.map(stamp) ?? "none")")
                if case .relative(let r) = main.schedule, r.time.hour != config.hour || r.time.minute != config.minute {
                    out.append("    PROBLEM: AlarmKit time differs from the stored time"); problems += 1
                }
            } else if config.enabled, next != nil {
                out.append("    PROBLEM: enabled but iOS has no alarm for it"); problems += 1
            } else {
                out.append("    main: not armed (\(config.enabled ? "nothing upcoming" : "switched off"))")
            }
            let backupIDs = store.state.scheduledBackups[config.id] ?? [:]
            accounted.formUnion(backupIDs.keys)
            let armed = backupIDs.filter { byID[$0.key] != nil }.values.sorted()
            if let first = armed.first, let last = armed.last {
                out.append("    backups armed: \(armed.count), \(stamp(first)) … \(stamp(last))")
            } else if config.enabled, config.hasBackups {
                out.append("    PROBLEM: no backups armed"); problems += 1
            }
            let missing = backupIDs.keys.filter { byID[$0] == nil }.count
            if missing > 0 {
                out.append("    PROBLEM: \(missing) backups Rise thinks are armed are missing in iOS"); problems += 1
            }
        }
        for alarm in live where !accounted.contains(alarm.id) {
            out.append("- extra AlarmKit alarm \(alarm.id): \(describe(alarm.schedule)) [\(alarm.state)]")
        }
        if let test = byID[AlarmScheduler.testAlarmID] {
            out.append("test alarm: \(describe(test.schedule)) [\(test.state)]")
        }
        if AlarmManager.shared.authorizationState != .authorized {
            out.append("PROBLEM: alarms aren't allowed for Rise, so nothing can ring"); problems += 1
        }
        if !store.configs.contains(where: \.enabled) {
            out.append("PROBLEM: no alarm is switched on"); problems += 1
        }
        out.append(problems == 0 ? "RESULT: OK" : "RESULT: \(problems) PROBLEM(S)")
        return out
    }
}
