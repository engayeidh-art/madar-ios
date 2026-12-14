import ActivityKit
import Foundation
import UIKit

/// The focus timer on the lock screen and in the Dynamic Island, driven by
/// Madar's focus session (users/{uid}/focusSessions/current).
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private var lastKey = ""

    func sync(focus: [String: Any]?, accentHex: String) {
        let status = focus?["status"] as? String ?? "idle"
        guard let focus, status == "running" || status == "paused" else {
            lastKey = ""
            endAll()
            NotificationManager.shared.cancelFocusFinished()
            FocusSession.setAwake(on: false)
            return
        }

        let title = (focus["taskTitle"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "جلسة تركيز"
        let duration = SyncEngine.int(focus["durationSeconds"]) ?? 1500
        let remaining = SyncEngine.int(focus["remainingSeconds"]) ?? duration
        let started = (focus["startedAtIso"] as? String).flatMap(SyncEngine.date) ?? Date()
        let ends = (focus["endsAtIso"] as? String).flatMap(SyncEngine.date) ?? Date().addingTimeInterval(TimeInterval(remaining))
        let running = status == "running"
        let color = (focus["badgeColor"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? accentHex

        let key = "\(status)|\(title)|\(Int(ends.timeIntervalSince1970))|\(remaining)"
        guard key != lastKey else { return }
        lastKey = key

        let state = MadarFocusAttributes.ContentState(
            taskTitle: title,
            mode: "countdown",
            isRunning: running,
            durationSec: duration,
            remainingSec: running ? max(0, Int(ends.timeIntervalSinceNow)) : remaining,
            startedAtEpoch: started.timeIntervalSince1970,
            endsAtEpoch: ends.timeIntervalSince1970,
            accentHex: color
        )

        if running { NotificationManager.shared.scheduleFocusFinished(title: title, in: ends.timeIntervalSinceNow) }
        else { NotificationManager.shared.cancelFocusFinished() }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(state: state, staleDate: ends.addingTimeInterval(600))
        if let existing = Activity<MadarFocusAttributes>.activities.first {
            Task { await existing.update(content) }
        } else {
            _ = try? Activity.request(
                attributes: MadarFocusAttributes(taskId: focus["taskId"] as? String ?? "focus"),
                content: content,
                pushType: nil
            )
        }
    }

    func endAll() {
        for activity in Activity<MadarFocusAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}

/// Keeps the screen awake and allows landscape while the focus screen is up.
enum FocusSession {
    static var mask: UIInterfaceOrientationMask = .portrait
    private static var focusOn = false
    private static var awake = false

    static func setFocus(on: Bool) { focusOn = on; apply() }
    static func setAwake(on: Bool) { awake = on; apply() }
    static func reapply() { apply() }

    private static func apply() {
        UIApplication.shared.isIdleTimerDisabled = focusOn || awake
        let next: UIInterfaceOrientationMask = focusOn ? .allButUpsideDown : .portrait
        guard next != mask else { return }
        mask = next
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
            scene.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        }
    }
}

final class MadarAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        FocusSession.mask
    }
}
