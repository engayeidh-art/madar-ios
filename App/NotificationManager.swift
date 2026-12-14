import Foundation
import UserNotifications

/// Local notifications built from Madar's reminders. Nothing is pushed from a
/// server: the app reschedules everything on each sync, so the phone keeps
/// reminding even when Madar is closed or offline.
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    /// (action, taskId) — "openTask" or "completeTask".
    var onTaskAction: ((String, String) -> Void)?

    private let reminderPrefix = "madar-r-"
    private let focusFinishedId = "madar-focus-finished"
    private let taskCategory = "MADAR_TASK"
    private let doneAction = "MADAR_DONE"
    private let snoozeAction = "MADAR_SNOOZE"

    private override init() {
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let done = UNNotificationAction(identifier: doneAction, title: "تمّت ✓", options: [.foreground])
        let snooze = UNNotificationAction(identifier: snoozeAction, title: "بعد 15 دقيقة", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: taskCategory, actions: [done, snooze], intentIdentifiers: [], options: []),
        ])
    }

    func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge, .timeSensitive]) { _, _ in }
    }

    /// Replaces every reminder notification with the current list.
    /// scheduleTime "HH:mm" repeats daily; "YYYY-MM-DD HH:mm" fires once.
    /// Location reminders are left to PlaceMonitor.
    func sync(reminders: [[String: Any]]) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix(self.reminderPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)

            var count = 0
            for r in reminders {
                guard count < 60,
                      (r["enabled"] as? Bool) ?? true,
                      (r["kind"] as? String) != "location",
                      let id = r["id"] as? String,
                      let when = (r["scheduleTime"] as? String)?.trimmingCharacters(in: .whitespaces), !when.isEmpty
                else { continue }

                let content = UNMutableNotificationContent()
                content.title = MadarClock.normalizeText(r["title"] as? String ?? "مدار")
                content.body = MadarClock.normalizeText(r["body"] as? String ?? "")
                content.sound = .default
                content.interruptionLevel = .timeSensitive
                if let taskId = r["taskId"] as? String, !taskId.isEmpty {
                    content.userInfo = ["taskId": taskId]
                    content.categoryIdentifier = self.taskCategory
                }

                let trigger: UNNotificationTrigger
                let parts = when.split(separator: ":").compactMap { Int($0) }
                if when.count <= 5, parts.count == 2 {
                    var comps = DateComponents()
                    comps.hour = parts[0]
                    comps.minute = parts[1]
                    comps.timeZone = SyncEngine.riyadh
                    trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
                } else if let date = SyncEngine.date(when), date > Date().addingTimeInterval(10) {
                    trigger = UNTimeIntervalNotificationTrigger(timeInterval: date.timeIntervalSinceNow, repeats: false)
                } else {
                    continue
                }
                center.add(UNNotificationRequest(identifier: self.reminderPrefix + id, content: content, trigger: trigger))
                count += 1
            }
        }
    }

    func scheduleFocusFinished(title: String, in seconds: TimeInterval) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [focusFinishedId])
        guard seconds > 2 else { return }
        let content = UNMutableNotificationContent()
        content.title = "انتهت جلسة التركيز"
        content.body = title
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        center.add(UNNotificationRequest(
            identifier: focusFinishedId,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        ))
    }

    func cancelFocusFinished() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [focusFinishedId])
    }

    /// Immediate notification (used by place alerts).
    func post(id: String, title: String, body: String, taskId: String?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        if let taskId { content.userInfo = ["taskId": taskId]; content.categoryIdentifier = taskCategory }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    // MARK: delegate

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        let taskId = content.userInfo["taskId"] as? String ?? ""
        switch response.actionIdentifier {
        case snoozeAction:
            let copy = content.mutableCopy() as? UNMutableNotificationContent ?? UNMutableNotificationContent()
            try? await center.add(UNNotificationRequest(
                identifier: "madar-snooze-\(UUID().uuidString)",
                content: copy,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 15 * 60, repeats: false)
            ))
        case doneAction where !taskId.isEmpty:
            await MainActor.run { self.onTaskAction?("completeTask", taskId) }
        default:
            if !taskId.isEmpty { await MainActor.run { self.onTaskAction?("openTask", taskId) } }
        }
    }
}
