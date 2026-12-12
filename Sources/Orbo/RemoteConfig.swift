import SwiftUI

/// Remote switch: a small JSON file on GitHub Pages (docs/remote.json) that the app reads when it opens.
/// It can announce a stable update (shown only inside the app), require a minimum build, switch the app off with a message,
/// and show a custom notice. Test builds never trigger update notices: only the "stable" entry counts.
struct RemoteConfig: Codable, Equatable {
    struct Stable: Codable, Equatable { var version: String?; var build: Int?; var url: String?; var notes: String? }
    struct Notice: Codable, Equatable, Identifiable {
 var id: String?; var title: String?; var body: String?; var force: Bool? }
    var stable: Stable?
    var minBuild: Int?
    var disabled: Bool?
    var message: String?
    var notice: Notice?

    static let urlString = "https://tqanh12.github.io/orbo/remote.json"
    static var currentBuild: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }
    static let defaultDownload = "https://github.com/tqanh12/orbo/releases/download/stable/Orbo.ipa"

    var downloadURL: URL? { URL(string: stable?.url ?? Self.defaultDownload) }
    var updateAvailable: Bool { (stable?.build ?? 0) > Self.currentBuild }
    /// Off, or older than the minimum build: the app shows a full-screen message instead of the content.
    var blocked: Bool { disabled == true || Self.currentBuild < (minBuild ?? 0) }
    var blockMessage: String {
        if let m = message, !m.isEmpty { return m }
        return disabled == true ? "Orbo is temporarily unavailable." : "Please install the latest version of Orbo."
    }

    /// Last known config (used when offline: a switched-off app stays switched off).
    static var saved: RemoteConfig? {
        UserDefaults.standard.data(forKey: "remoteConfig").flatMap { try? JSONDecoder().decode(RemoteConfig.self, from: $0) }
    }

    static func fetch() async -> RemoteConfig? {
        guard let d = try? await Net.data(urlString + "?t=\(Int(Date().timeIntervalSince1970 / 60))", timeout: 10, fresh: true),
              let c = try? JSONDecoder().decode(RemoteConfig.self, from: d) else { return nil }
        UserDefaults.standard.set(d, forKey: "remoteConfig")
        UserDefaults.standard.set(c.updateAvailable ? (c.stable?.build ?? 0) : 0, forKey: "updateBuild")
        return c
    }
}

/// Full-screen block (app switched off / too old).
struct BlockedView: View {
    let cfg: RemoteConfig
    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: cfg.disabled == true ? "pause.circle" : "arrow.down.circle").font(.system(size: 54)).foregroundColor(Theme.light)
                Text(cfg.blockMessage).font(.headline).foregroundColor(Theme.text).multilineTextAlignment(.center).padding(.horizontal, 30)
                if cfg.disabled != true, let u = cfg.downloadURL {
                    Link(destination: u) {
                        Text("Download").font(.headline).foregroundColor(.black).padding(.horizontal, 30).padding(.vertical, 12).background(Color.white, in: Capsule())
                    }
                }
            }
        }
    }
}

struct NoticeSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let notice: RemoteConfig.Notice
    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "bell.badge.fill").font(.system(size: 40)).foregroundColor(Theme.light)
                if let t = notice.title, !t.isEmpty { Text(t).font(.title3.bold()).foregroundColor(Theme.text).multilineTextAlignment(.center) }
                if let b = notice.body, !b.isEmpty { Text(b).font(.subheadline).foregroundColor(Theme.text.opacity(0.85)).multilineTextAlignment(.center) }
                if notice.force == true, let u = app.remote?.downloadURL {
                    Link(destination: u) { Text("Download").font(.headline).foregroundColor(.black).padding(.horizontal, 30).padding(.vertical, 12).background(Color.white, in: Capsule()) }
                } else {
                    Button { UserDefaults.standard.set(notice.id, forKey: "seenNotice"); dismiss() } label: {
                        Text("OK").font(.headline).foregroundColor(.black).padding(.horizontal, 40).padding(.vertical, 12).background(Color.white, in: Capsule())
                    }
                }
            }.padding(30)
        }
        .interactiveDismissDisabled(notice.force == true)
        .presentationDetents([.medium])
    }
}
