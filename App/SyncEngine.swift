import Foundation
import WidgetKit

/// Pulls /api/ios/bootstrap and hands each part to its native owner:
/// widgets (snapshot), notifications (reminders), places (geofences) and the
/// Live Activity (focus session). Runs on launch, on return to the app and
/// whenever the page says something changed.
@MainActor
final class SyncEngine {
    static let shared = SyncEngine()
    private var running = false
    private var lastRun = Date.distantPast

    func run(using web: WebController, force: Bool = false) {
        guard !running else { return }
        if !force, Date().timeIntervalSince(lastRun) < 3 { return }
        running = true
        lastRun = Date()
        Task {
            defer { running = false }
            guard let token = await web.idToken() else { return }
            guard let boot = await Self.fetchBootstrap(token: token) else { return }
            apply(boot)
        }
    }

    static func fetchBootstrap(token: String) async -> [String: Any]? {
        var req = URLRequest(url: MadarConfig.baseURL.appendingPathComponent("api/ios/bootstrap"))
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 15
        guard
            let (data, response) = try? await URLSession.shared.data(for: req),
            (response as? HTTPURLResponse)?.statusCode == 200,
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json
    }

    private func apply(_ boot: [String: Any]) {
        // 1. Widgets
        let snapshot = MadarSnapshot(
            day: boot["todayKey"] as? String ?? "",
            now: Self.item(boot["nowTask"]),
            top3: (boot["top3Tasks"] as? [Any] ?? []).compactMap(Self.item),
            points: Self.int(boot["todayPoints"]) ?? 0,
            target: Self.int(boot["dailyTarget"]) ?? 80,
            streak: Self.int(boot["streakDays"]) ?? 0,
            recovery: Self.int((boot["whoopToday"] as? [String: Any])?["recoveryScore"]),
            updatedAt: Date()
        )
        if snapshot != MadarSnapshot.load() {
            snapshot.save()
            WidgetCenter.shared.reloadAllTimelines()
        }

        // 2. Notifications
        NotificationManager.shared.sync(reminders: boot["reminders"] as? [[String: Any]] ?? [])

        // 3. Places
        PlaceMonitor.shared.update(geofences: boot["geofences"] as? [[String: Any]] ?? [])

        // 4. Focus → Live Activity + «انتهت الجلسة» notification
        LiveActivityManager.shared.sync(focus: boot["liveActivity"] as? [String: Any], accentHex: "#1B5E4B")
    }

    // MARK: decoding helpers (the server sends Firestore documents as plain JSON)

    static func item(_ any: Any?) -> MadarSnapshot.Item? {
        guard let t = any as? [String: Any], let id = t["id"] as? String else { return nil }
        let title = (t["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return MadarSnapshot.Item(
            id: id,
            shortId: t["shortId"] as? String ?? "",
            title: title,
            code: t["projectCode"] as? String ?? t["badgeCode"] as? String ?? "",
            color: t["projectColor"] as? String ?? t["badgeColor"] as? String ?? "#1B5E4B",
            time: t["dueTime"] as? String ?? ""
        )
    }

    static func int(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let d = any as? Double { return Int(d.rounded()) }
        if let s = any as? String { return Int(s) }
        return nil
    }

    static let riyadh = TimeZone(identifier: "Asia/Riyadh") ?? .current

    /// "YYYY-MM-DD HH:mm" or ISO-8601 → Date (Riyadh time for the plain form).
    static func date(_ raw: String) -> Date? {
        if let iso = ISO8601DateFormatter().date(from: raw) { return iso }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = riyadh
        for format in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"] {
            f.dateFormat = format
            if let d = f.date(from: raw) { return d }
        }
        return nil
    }
}
