import SwiftUI
import UserNotifications
import BackgroundTasks

struct NotifEntry: Codable, Identifiable { var id = UUID(); var title: String; var body: String; var date: Date; var imdb: String? }

/// Foreground delivery for local notifications (otherwise iOS shows nothing while the app is open).
final class NotifDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotifDelegate()
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
}

/// App update check: only shown inside the app (badge on the bell + row in the notifications list), never pushed.
enum UpdateCheck {
    static var current: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }
    static func refresh() async {
        guard let u = URL(string: "https://api.github.com/repos/tqanh12/orbo/releases/tags/latest"),
              let (d, _) = try? await URLSession.shared.data(from: u),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let assets = j["assets"] as? [[String: Any]] else { return }
        var best = 0
        for a in assets {
            guard let n = a["name"] as? String, let r = n.range(of: "(?<=-b)\\d+", options: .regularExpression), let v = Int(n[r]) else { continue }
            best = max(best, v)
        }
        UserDefaults.standard.set(best > current ? best : 0, forKey: "updateBuild")
    }
}

/// Notifies when a title from the library (My List + history) has a *playable source*:
/// new episodes of series and movies that were not out yet. Cheap: only recent, not yet notified episodes are checked.
enum Notifier {
    static let taskID = "app.orbo.Orbo.refresh"
    private static let ud = UserDefaults.standard

    static var log: [NotifEntry] {
        get { (ud.data(forKey: "notifLog").flatMap { try? JSONDecoder().decode([NotifEntry].self, from: $0) }) ?? [] }
        set { ud.set(try? JSONEncoder().encode(Array(newValue.prefix(60))), forKey: "notifLog") }
    }

    static func post(title: String, body: String, imdb: String? = nil, delay: TimeInterval = 1) {
        log = [NotifEntry(title: title, body: body, date: Date(), imdb: imdb)] + log
        let m = UNMutableNotificationContent()
        m.title = title; m.body = body; m.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: m,
                                                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)))
    }

    static func requestAuth() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            schedule()
            let work = Task {
                await scanSaved()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func schedule() {
        let r = BGAppRefreshTaskRequest(identifier: taskID)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 3 * 3600)
        try? BGTaskScheduler.shared.submit(r)
    }

    /// Reads the last used profile straight from storage (works without the UI).
    static func scanSaved() async {
        guard let data = ud.data(forKey: "profiles"), let ps = try? JSONDecoder().decode([Profile].self, from: data) else { return }
        let id = ud.string(forKey: "lastProfileID")
        guard let p = ps.first(where: { $0.id.uuidString == id }) ?? ps.first else { return }
        await scan(p)
    }

    static func scan(_ p: Profile) async {
        let libOn = ud.object(forKey: "notifEnabled") as? Bool ?? true
        let hotOn = ud.bool(forKey: "notifHot")
        guard libOn || hotOn else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        let addons = p.addons.filter { $0.disabled != true } + [Addon.cinemeta]
        let streamAddons = addons.filter { $0.has("stream") }
        guard !streamAddons.isEmpty else { return }
        let nk = "notified:" + p.id.uuidString
        var done = Set(ud.stringArray(forKey: nk) ?? [])
        var seen = Set<String>()
        var titles: [Saved] = []
        for s in p.watchlist where seen.insert(s.id).inserted { titles.append(s) }
        for h in p.history where seen.insert(h.imdb).inserted { titles.append(Saved(id: h.imdb, type: h.type, name: h.name, poster: h.poster)) }
        let today = Date()
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let iso2 = ISO8601DateFormatter()
        for t in (libOn ? titles : []).prefix(25) {
            if Task.isCancelled { return }
            if t.type == "series" {
                guard let meta = await AddonClient.meta(addons, type: "series", id: t.id) else { continue }
                let recent = (meta.videos ?? []).filter { v in
                    guard (v.season ?? 0) > 0, let r = v.released, let d = iso.date(from: r) ?? iso2.date(from: r) else { return false }
                    return d <= today && today.timeIntervalSince(d) < 14 * 86400 && !done.contains(v.id)
                }.sorted { ($0.season ?? 0, $0.episode ?? 0) > ($1.season ?? 0, $1.episode ?? 0) }
                for v in recent.prefix(2) {
                    let s = await AddonClient.streams(streamAddons, type: "series", id: v.id)
                    if s.contains(where: { $0.playable }) {
                        done.insert(v.id)
                        post(title: t.name, body: "S\(v.season ?? 0)E\(v.episode ?? 0)" + (v.title.map { " · " + $0 } ?? ""), imdb: t.id)
                    }
                }
            } else {
                let key = "movie:" + t.id
                if done.contains(key) { continue }
                let d = await Released.date(imdb: t.id)
                if d.isEmpty { continue }
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
                guard let rd = f.date(from: d), rd <= today, today.timeIntervalSince(rd) < 60 * 86400 else { continue }
                let s = await AddonClient.streams(streamAddons, type: "movie", id: t.id)
                if s.contains(where: { $0.playable }) { done.insert(key); post(title: t.name, body: "▶", imdb: t.id) }
            }
        }
        if hotOn {
            var sent = 0
            for m in await Tmdb.trendingKind("movie", lang: p.language).prefix(8) where sent < 2 {
                if Task.isCancelled { break }
                let key = "hot:" + m.id
                if done.contains(key) { continue }
                let st = await AddonClient.streams(streamAddons, type: "movie", id: m.id)
                if st.contains(where: { $0.playable }) { done.insert(key); sent += 1; post(title: m.name, body: "🔥 ▶", imdb: m.id) }
            }
        }
        ud.set(Array(done.suffix(400)), forKey: nk)
    }
}

struct NotificationsSheet: View {
    @EnvironmentObject var app: AppState
    @State private var items = Notifier.log
    @AppStorage("updateBuild") private var updateBuild = 0
    var body: some View {
        Group {
            if items.isEmpty && updateBuild == 0 {
                Text(app.t("noNotifications")).foregroundColor(Theme.text).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                if updateBuild > 0 {
                    Link(destination: URL(string: "https://github.com/tqanh12/orbo/releases/download/latest/Orbo.ipa")!) {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundColor(Theme.light)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.t("updateAvail")).bold().foregroundColor(Theme.text)
                                Text("Build \(updateBuild) · " + app.t("updateNow") + " (build \(UpdateCheck.current))").font(.caption).foregroundColor(Theme.text.opacity(0.7))
                            }
                        }
                    }.listRowBackground(Theme.surface.opacity(0.4))
                }
                ForEach(items) { n in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n.title).bold().foregroundColor(Theme.text)
                        Text(n.body).font(.subheadline).foregroundColor(Theme.text.opacity(0.7))
                        Text(n.date, style: .relative).font(.caption2).foregroundColor(Theme.text.opacity(0.4))
                    }.listRowBackground(Theme.surface.opacity(0.4))
                }
                }.scrollContentBackground(.hidden)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(app.t("notifications"))
        .task { await UpdateCheck.refresh() }
    }
}
