import CoreLocation
import Foundation
import os

/// Arrive/leave reminders for the places saved in Madar.
/// Uses region monitoring only (no GPS stream), so the battery cost is close
/// to nothing. Needs «Always» location; without it the feature stays off.
/// The notification text comes from the last sync, so it works offline and
/// while the app is closed.
final class PlaceMonitor: NSObject, CLLocationManagerDelegate {
    static let shared = PlaceMonitor()
    private static let log = Logger(subsystem: "madar", category: "places")
    private static let prefix = "madar-pl-"
    private static let storeKey = "madar.geofences.v1"
    private static let lastFiredKey = "madar.geofences.lastFired"
    private static let minGap: TimeInterval = 20 * 60

    struct Fence: Codable, Equatable {
        var placeId: String
        var name: String
        var latitude: Double
        var longitude: Double
        var radius: Double
        var triggerOn: String // "arrive" | "leave"
        var tasks: [Task]

        struct Task: Codable, Equatable {
            var taskId: String
            var shortId: String
            var title: String
        }
    }

    private let manager = CLLocationManager()
    private var fences: [Fence]

    private override init() {
        if let data = UserDefaults.standard.data(forKey: Self.storeKey),
           let saved = try? JSONDecoder().decode([Fence].self, from: data) {
            fences = saved
        } else {
            fences = []
        }
        super.init()
        manager.delegate = self
        refresh()
    }

    /// Called after each sync with /api/ios/bootstrap → geofences.
    func update(geofences: [[String: Any]]) {
        let isArabic = Locale.preferredLanguages.first?.hasPrefix("ar") ?? true
        let next: [Fence] = geofences.compactMap { g in
            guard let id = g["placeId"] as? String,
                  let lat = g["latitude"] as? Double, let lon = g["longitude"] as? Double
            else { return nil }
            let nameAr = g["nameAr"] as? String ?? ""
            let nameEn = g["nameEn"] as? String ?? ""
            let tasks = (g["linkedTasks"] as? [[String: Any]] ?? []).compactMap { t -> Fence.Task? in
                guard let tid = t["taskId"] as? String, let title = t["title"] as? String else { return nil }
                return Fence.Task(taskId: tid, shortId: t["shortId"] as? String ?? "", title: title)
            }
            return Fence(
                placeId: id,
                name: (isArabic ? nameAr : nameEn).isEmpty ? (nameAr.isEmpty ? nameEn : nameAr) : (isArabic ? nameAr : nameEn),
                latitude: lat, longitude: lon,
                radius: min(max((g["radiusMeters"] as? Double) ?? 150, 100), 2000),
                triggerOn: (g["triggerOn"] as? String) == "leave" ? "leave" : "arrive",
                tasks: tasks
            )
        }
        guard next != fences else { return }
        fences = next
        if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: Self.storeKey) }
        if !next.isEmpty, manager.authorizationStatus != .authorizedAlways {
            manager.requestAlwaysAuthorization()
        }
        refresh()
    }

    private func refresh() {
        for region in manager.monitoredRegions where region.identifier.hasPrefix(Self.prefix) {
            manager.stopMonitoring(for: region)
        }
        guard manager.authorizationStatus == .authorizedAlways,
              CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        for fence in fences.prefix(18) {
            let region = CLCircularRegion(
                center: CLLocationCoordinate2D(latitude: fence.latitude, longitude: fence.longitude),
                radius: min(fence.radius, manager.maximumRegionMonitoringDistance),
                identifier: Self.prefix + fence.placeId
            )
            region.notifyOnEntry = fence.triggerOn == "arrive"
            region.notifyOnExit = fence.triggerOn == "leave"
            manager.startMonitoring(for: region)
        }
        Self.log.notice("monitoring \(min(self.fences.count, 18)) place(s)")
    }

    private func fire(regionId: String, event: String) {
        guard regionId.hasPrefix(Self.prefix) else { return }
        let placeId = String(regionId.dropFirst(Self.prefix.count))
        guard let fence = fences.first(where: { $0.placeId == placeId }), fence.triggerOn == event else { return }

        var last = UserDefaults.standard.dictionary(forKey: Self.lastFiredKey) as? [String: Double] ?? [:]
        let now = Date().timeIntervalSince1970
        if let prev = last[placeId], now - prev < Self.minGap { return }
        last[placeId] = now
        UserDefaults.standard.set(last, forKey: Self.lastFiredKey)

        let title = event == "arrive" ? "وصلت \(fence.name)" : "طلعت من \(fence.name)"
        let body: String
        if fence.tasks.isEmpty {
            body = "ما فيه مهام مربوطة بهالمكان."
        } else {
            body = fence.tasks.prefix(4).map { "• \($0.title)" }.joined(separator: "\n")
                + (fence.tasks.count > 4 ? "\n+\(fence.tasks.count - 4)" : "")
        }
        NotificationManager.shared.post(
            id: "madar-place-\(placeId)-\(Int(now))",
            title: title,
            body: body,
            taskId: fence.tasks.count == 1 ? fence.tasks[0].taskId : nil
        )
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { refresh() }
    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) { fire(regionId: region.identifier, event: "arrive") }
    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) { fire(regionId: region.identifier, event: "leave") }
    func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        Self.log.error("monitoring failed: \(error.localizedDescription, privacy: .public)")
    }
}
