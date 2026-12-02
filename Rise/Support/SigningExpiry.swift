import Foundation
import UserNotifications

/// Apps signed with a free Apple ID stop launching 7 days after install.
/// Read the expiry from the embedded provisioning profile and warn ahead of time,
/// so a lapsed signature never silently costs you an alarm.
enum SigningExpiry {
    static let expirationDate: Date? = {
        if let hours = DebugScene.fakeExpiryHours { return Date().addingTimeInterval(hours * 3600) }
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

    /// Local notifications 2 days and 1 day before expiry (no push / paid account needed).
    static func scheduleReminders() async {
        guard let expiry = expirationDate, DebugScene.fakeExpiryHours == nil else { return }
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else { return }
        let ids = ["rise.expiry.48h", "rise.expiry.24h"]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        for (id, hoursBefore) in zip(ids, [48.0, 24.0]) {
            let fireDate = expiry.addingTimeInterval(-hoursBefore * 3600)
            guard fireDate > Date() else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Rise expires in \(Int(hoursBefore))h"
            content.body = "Reinstall it from your Mac (scripts/install.sh) so tomorrow's alarm still rings."
            content.sound = .default
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }
}
