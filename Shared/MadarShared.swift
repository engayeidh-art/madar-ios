import Foundation
import Security
import SwiftUI

/// Server address and colors shared by the app and the widgets.
public enum MadarConfig {
    public static let baseURL: URL = {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "MadarBaseURL") as? String) ?? "https://madar.mudawen.app"
        return URL(string: raw) ?? URL(string: "https://madar.mudawen.app")!
    }()
    static let keychainService = "com.engayeidh.madar.app.snapshot"
    static let sharedSuffix = "com.engayeidh.madar.app.shared"
}

/// What the widgets show. The app writes it after every sync; the widgets
/// only read it (no network, no sign-in inside the widgets).
public struct MadarSnapshot: Codable, Equatable {
    public struct Item: Codable, Equatable, Identifiable {
        public var id: String
        public var shortId: String
        public var title: String
        public var code: String
        public var color: String
        public var time: String
    }

    public var day: String
    public var now: Item?
    public var top3: [Item]
    public var points: Int
    public var target: Int
    public var streak: Int
    public var recovery: Int?
    public var updatedAt: Date

    public var progress: Double {
        guard target > 0 else { return 0 }
        return min(1, Double(points) / Double(target))
    }

    public static let placeholder = MadarSnapshot(
        day: "",
        now: Item(id: "1", shortId: "M-12", title: "مراجعة مخطط لوحات التوزيع", code: "EVE", color: "#1B5E4B", time: "10:30"),
        top3: [
            Item(id: "2", shortId: "M-14", title: "إصدار تصريح عمل للحفر", code: "SMH", color: "#9A6B26", time: "08:00"),
            Item(id: "3", shortId: "M-15", title: "فحص تسليم شقة", code: "منت", color: "#2E6F62", time: ""),
        ],
        points: 45, target: 80, streak: 12, recovery: 72, updatedAt: Date()
    )

    static let key = "madar.snapshot.v1"

    public func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        MadarSharedStore.save(data, key: Self.key)
    }

    public static func load() -> MadarSnapshot? {
        guard let data = MadarSharedStore.load(key: key) else { return nil }
        return try? JSONDecoder().decode(MadarSnapshot.self, from: data)
    }
}

/// Stores bytes where both the app and the widget extension can read them.
/// Sideloaded builds do not always get an App Group, so this tries the App
/// Group, then a keychain group of the signing team (found at run time from
/// the embedded provisioning profile), then the bundle's own keychain.
enum MadarSharedStore {
    static let profile: [String: Any] = {
        guard
            let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
            let data = try? Data(contentsOf: url),
            let text = String(data: data, encoding: .isoLatin1),
            let start = text.range(of: "<?xml"),
            let end = text.range(of: "</plist>", range: start.upperBound..<text.endIndex),
            let plistData = String(text[start.lowerBound..<end.upperBound]).data(using: .isoLatin1),
            let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any]
        else { return [:] }
        return plist
    }()

    static var entitlements: [String: Any] { profile["Entitlements"] as? [String: Any] ?? [:] }

    static var teamID: String? {
        if let team = (profile["TeamIdentifier"] as? [String])?.first, !team.isEmpty { return team }
        if let appID = entitlements["application-identifier"] as? String, let dot = appID.firstIndex(of: ".") {
            return String(appID[appID.startIndex..<dot])
        }
        return nil
    }

    static var appGroups: [String] {
        (entitlements["com.apple.security.application-groups"] as? [String] ?? []).filter { !$0.contains("*") }
    }

    static var sharedKeychainGroup: String? { teamID.map { "\($0).\(MadarConfig.sharedSuffix)" } }

    static func save(_ data: Data, key: String) {
        for group in appGroups { UserDefaults(suiteName: group)?.set(data, forKey: key) }
        if let group = sharedKeychainGroup { keychainSave(data, key: key, group: group) }
        keychainSave(data, key: key, group: nil)
    }

    static func load(key: String) -> Data? {
        for group in appGroups {
            if let data = UserDefaults(suiteName: group)?.data(forKey: key) { return data }
        }
        if let group = sharedKeychainGroup, let data = keychainLoad(key: key, group: group) { return data }
        return keychainLoad(key: key, group: nil)
    }

    private static func query(key: String, group: String?) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: MadarConfig.keychainService,
            kSecAttrAccount as String: key,
        ]
        if let group { q[kSecAttrAccessGroup as String] = group }
        return q
    }

    @discardableResult
    private static func keychainSave(_ data: Data, key: String, group: String?) -> Bool {
        let q = query(key: key, group: group)
        SecItemDelete(q as CFDictionary)
        var attrs = q
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    private static func keychainLoad(key: String, group: String?) -> Data? {
        var q = query(key: key, group: group)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
}

public extension Color {
    init(madarHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        if cleaned.count == 6 {
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        } else {
            (r, g, b) = (0x1B, 0x5E, 0x4B)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }

    static let madarGreen = Color(madarHex: "#1B5E4B")
}
