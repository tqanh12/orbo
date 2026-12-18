import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Data the app hands to its Home-screen widgets (APP_SPEC 17.1). Compiled into the app AND the widget extension.
///
/// Where it lives: the App Group container when the signature carries the App Group (Xcode / AltStore / SideStore signing).
/// Sideloaders such as Feather or KSign usually sign with a wildcard profile that has no App Group; then the same JSON goes
/// through a shared Keychain group (`<TEAM>.app.orbo.shared`), which wildcard profiles do allow. If neither works the
/// widget shows "Open Orbo" and stays empty – nothing else breaks.
enum SharedStore {
    static let group = "group.app.orbo.Orbo"
    private static let file = "widget.json"
    private static let service = "app.orbo.shared"

    struct Item: Codable, Hashable {
        var id: String          // imdb id (tt…) or other meta id
        var type: String        // movie / series
        var name: String
        var poster: String?
        var videoID: String?    // Continue watching: the episode / film to resume
        var progress: Double?   // 0…1
        var label: String?      // "S1 E3" or remaining time
    }
    struct Payload: Codable {
        var updated: Double = 0
        var lang: String = "en"
        var continueTitle: String = "Continue watching"
        var topTitle: String = "Top 10"
        var topMoviesTitle: String = "Top 10 movies"
        var topSeriesTitle: String = "Top 10 series"
        var continueItems: [Item] = []
        var topMovies: [Item] = []
        var topSeries: [Item] = []
        var signedIn = false
    }

    static var containerURL: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) }

    static func save(_ p: Payload) {
        guard let d = try? JSONEncoder().encode(p) else { return }
        if let u = containerURL?.appendingPathComponent(file) { try? d.write(to: u, options: .atomic) }
        keychainWrite(d)
    }

    static func load() -> Payload? {
        if let u = containerURL?.appendingPathComponent(file), let d = try? Data(contentsOf: u), let p = try? JSONDecoder().decode(Payload.self, from: d) { return p }
        if let d = keychainRead(), let p = try? JSONDecoder().decode(Payload.self, from: d) { return p }
        return nil
    }

    // MARK: keychain fallback

    /// "<TEAMID>.app.orbo.shared": the team prefix is read from an item this binary writes without a group (its default group).
    private static var sharedGroup: String? = {
        let probe: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service + ".probe", kSecAttrAccount as String: "probe",
                                    kSecReturnAttributes as String: true, kSecValueData as String: Data([1])]
        var out: CFTypeRef?
        var st = SecItemAdd(probe as CFDictionary, &out)
        if st == errSecDuplicateItem {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service + ".probe", kSecAttrAccount as String: "probe", kSecReturnAttributes as String: true]
            st = SecItemCopyMatching(q as CFDictionary, &out)
        }
        guard st == errSecSuccess, let attrs = out as? [String: Any], let g = attrs[kSecAttrAccessGroup as String] as? String,
              let team = g.split(separator: ".").first, team.count == 10 else { return nil }
        return team + ".app.orbo.shared"
    }()

    private static func keychainWrite(_ d: Data) {
        guard let g = sharedGroup else { return }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "widget", kSecAttrAccessGroup as String: g]
        let upd: [String: Any] = [kSecValueData as String: d, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        if SecItemUpdate(q as CFDictionary, upd as CFDictionary) == errSecItemNotFound {
            var add = q; add.merge(upd) { $1 }
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    private static func keychainRead() -> Data? {
        guard let g = sharedGroup else { return nil }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "widget",
                                kSecAttrAccessGroup as String: g, kSecReturnData as String: true]
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
}

/// Links the widgets, the Live Activity and the app-icon shortcuts open (handled by DeepLink in the app).
enum OrboLink {
    static func title(_ type: String, _ id: String) -> URL { URL(string: "orbo://title/\(type)/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)")! }
    static func resume(_ videoID: String) -> URL { URL(string: "orbo://resume/\(videoID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? videoID)")! }
    static let search = URL(string: "orbo://open/search")!
    static let downloads = URL(string: "orbo://open/downloads")!
    static let home = URL(string: "orbo://open/home")!
}

#if canImport(ActivityKit)
/// One Live Activity for all running downloads (lock screen + Dynamic Island), APP_SPEC 17.3.
@available(iOS 16.1, *)
struct DownloadActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String        // the download in front (film or "Series · S1 E2")
        var progress: Double     // 0…1 of that download
        var count: Int           // downloads still running
        var finished: Bool       // everything is done
        var paused: Bool
        var label: String        // localized status line ("Đang tải 2 mục", "Đã tải xong")
    }
    var poster: String?
}
#endif
