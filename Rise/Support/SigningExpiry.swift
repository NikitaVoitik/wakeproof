import Foundation
import UserNotifications

/// Apps signed with a free Apple ID stop launching 7 days after install.
/// Read the expiry from the embedded provisioning profile and warn ahead of time,
/// so a lapsed signature never silently costs you an alarm.
enum SigningExpiry {
    static let expirationDate: Date? = {
        // A negative debug value means no expiry at all (demo films; release builds never set one).
        if let hours = DebugScene.fakeExpiryHours { return hours < 0 ? nil : Date().addingTimeInterval(hours * 3600) }
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        // The profile is a CMS envelope around a plain XML plist; slice the plist out.
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return nil }
        let plistData = data[start.lowerBound..<end.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, options: .init(), format: nil) as? [String: Any] else { return nil }
        return plist["ExpirationDate"] as? Date
    }()

    static func timeRemaining(now: Date = Date()) -> TimeInterval? {
        expirationDate.map { $0.timeIntervalSince(now) }
    }

    private static let optedInKey = "rise.expiry.remind"
    static var remindersOn: Bool { UserDefaults.standard.bool(forKey: optedInKey) }

    /// At launch: refresh the reminders only if the person already turned them on. Nothing is
    /// asked here — the first thing on a clean sheet is setting their own alarm.
    static func refreshIfOptedIn() async {
        guard remindersOn, expirationDate != nil else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        await schedule()
    }

    /// The person asked to be reminded: only now is notification permission requested.
    @discardableResult
    static func enableReminders() async -> Bool {
        guard expirationDate != nil else { return false }
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        UserDefaults.standard.set(granted, forKey: optedInKey)
        if granted { await schedule() }
        return granted
    }

    /// Local notifications 2 days and 1 day before expiry (no push / paid account needed).
    private static func schedule() async {
        guard let expiry = expirationDate, DebugScene.fakeExpiryHours == nil else { return }
        let center = UNUserNotificationCenter.current()
        let ids = ["rise.expiry.48h", "rise.expiry.24h"]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        for (id, hoursBefore) in zip(ids, [48.0, 24.0]) {
            let fireDate = expiry.addingTimeInterval(-hoursBefore * 3600)
            guard fireDate > Date() else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Meet Me Here expires in \(Int(hoursBefore))h"
            content.body = "Reinstall it from your Mac (scripts/install.sh) so tomorrow's alarm still rings."
            content.sound = .default
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    /// Old entry point (the Reedglass UI's expiry sheet): the person asked, so this may prompt.
    static func scheduleReminders() async { await enableReminders() }
}
