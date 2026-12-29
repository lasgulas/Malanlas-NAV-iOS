import Foundation
import UserNotifications

/// Free Apple ID signing expires after 7 days. The expiry date lives in the
/// embedded provisioning profile, so the app can read its own deadline and
/// remind the driver to refresh in SideStore before it stops opening.
enum ExpiryReminder {
    static func expirationDate() -> Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1) else { return nil }
        // The profile is a CMS blob wrapping an XML plist; pull the date out.
        guard let keyRange = text.range(of: "ExpirationDate"),
              let dateStart = text.range(of: "<date>", range: keyRange.upperBound..<text.endIndex),
              let dateEnd = text.range(of: "</date>", range: dateStart.upperBound..<text.endIndex)
        else { return nil }
        let raw = String(text[dateStart.upperBound..<dateEnd.lowerBound])
        let fmt = ISO8601DateFormatter()
        return fmt.date(from: raw)
    }

    static func daysLeft() -> Int? {
        guard let expiry = expirationDate() else { return nil }
        let secs = expiry.timeIntervalSinceNow
        if secs <= 0 { return 0 }
        return Int(ceil(secs / 86_400))
    }

    /// Ask once, then schedule local notifications 2 days and 1 day before
    /// expiry (rescheduled on every launch, so a refresh moves them).
    static func schedule() {
        guard let expiry = expirationDate() else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            center.removePendingNotificationRequests(
                withIdentifiers: ["expiry-2d", "expiry-1d", "expiry-0d"])
            for (id, daysBefore, body) in [
                ("expiry-2d", 2.0, "導航 App 簽名剩 2 天到期，開 SideStore 按 Refresh All 刷新"),
                ("expiry-1d", 1.0, "導航 App 簽名明天到期，今天記得開 SideStore 刷新"),
                ("expiry-0d", 0.05, "導航 App 簽名快到期了，現在開 SideStore 刷新"),
            ] {
                let fire = expiry.addingTimeInterval(-daysBefore * 86_400)
                guard fire > Date() else { continue }
                let content = UNMutableNotificationContent()
                content.title = "開車導航"
                content.body = body
                content.sound = .default
                let trigger = UNTimeIntervalNotificationTrigger(
                    timeInterval: fire.timeIntervalSinceNow, repeats: false)
                center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            }
        }
    }
}
