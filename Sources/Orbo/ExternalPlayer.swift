import UIKit

/// Hands a stream link to another video app (Outplayer, VLC, Infuse) instead of Orbo's own player.
enum ExternalPlayer {
    static let key = "playerChoice"   // internal | outplayer | vlc | infuse
    static let all: [(id: String, name: String)] = [("internal", "Orbo"), ("outplayer", "Outplayer"), ("vlc", "VLC"), ("infuse", "Infuse")]

    static var choice: String { UserDefaults.standard.string(forKey: key) ?? "internal" }

    static func target(for url: URL, choice c: String, start: Double = 0) -> URL? {
        let raw = url.absoluteString
        let enc = raw.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? raw
        let pos = start > 0 ? "&position=\(Int(start.rounded()))" : ""   // resume point in seconds (same as web)
        switch c {
        case "vlc": return URL(string: "vlc-x-callback://x-callback-url/stream?url=\(enc)")
        case "infuse": return URL(string: "infuse://x-callback-url/play?url=\(enc)\(pos)")
        case "outplayer": return URL(string: start > 0 ? "outplayer://x-callback-url/play?url=\(enc)\(pos)" : "outplayer://\(raw)")
        default: return nil
        }
    }

    /// True when this link should go to the chosen app (http(s) links only, and the app must be installed).
    static func wants(_ url: URL, offline: Bool) -> Bool {
        let c = choice
        guard c != "internal", !offline, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let t = target(for: url, choice: c) else { return false }
        return UIApplication.shared.canOpenURL(t)
    }

    static func open(_ url: URL, start: Double = 0) {
        guard let t = target(for: url, choice: choice, start: start) else { return }
        UIApplication.shared.open(t)
    }
}
