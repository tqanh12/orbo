import SwiftUI
import UniformTypeIdentifiers
import PhotosUI

// Sources outside the Stremio addons: Jellyfin / Emby / Plex servers (Plex: Plex.swift) and local files (Files app, iCloud Drive, folders).

extension AppState {
    /// Tiny inline translation for the new screens (Vietnamese or English).
    func tr(_ vi: String, _ en: String) -> String { lang == "vi" ? vi : (Strings.trMore[lang]?[en] ?? en) }
    func trf(_ vi: String, _ en: String, _ args: Any...) -> String { String(format: tr(vi, en), arguments: args.map { "\($0)" as NSString }) }
}

// MARK: - Storage

struct ExtServer: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var kind: String          // "jellyfin" | "emby" | "plex"
    var name: String
    var url: String
    var userID: String        // Plex: server machine id
    var alts: [String]? = nil // Plex: every connection of the server, best first
    var token: String { Keychain.get("ext_" + id) ?? "" }
    var base: String { kind == "plex" ? (PX.live[id] ?? url) : url + (kind == "emby" ? "/emby" : "") }
    var kindName: String { kind == "emby" ? "Emby" : kind == "plex" ? "Plex" : "Jellyfin" }
}

struct ExtFolder: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var bookmark: Data
}

@MainActor
final class ExtStore: ObservableObject {
    static let shared = ExtStore()
    @Published var servers: [ExtServer] = []
    @Published var folders: [ExtFolder] = []

    init() {
        if let d = UserDefaults.standard.data(forKey: "extServers"), let v = try? JSONDecoder().decode([ExtServer].self, from: d) { servers = v }
        if let d = UserDefaults.standard.data(forKey: "extFolders"), let v = try? JSONDecoder().decode([ExtFolder].self, from: d) { folders = v }
    }
    private func save() {
        if let d = try? JSONEncoder().encode(servers) { UserDefaults.standard.set(d, forKey: "extServers") }
        if let d = try? JSONEncoder().encode(folders) { UserDefaults.standard.set(d, forKey: "extFolders") }
    }
    func add(_ s: ExtServer) { servers.append(s); save() }
    /// Plex sign-in returns every server of the account: a server already saved is replaced (new token / connections).
    func addPlex(_ list: [ExtServer]) {
        for s in list {
            if let old = servers.first(where: { $0.kind == "plex" && $0.userID == s.userID && !s.userID.isEmpty }) { Keychain.set(nil, "ext_" + old.id); servers.removeAll { $0.id == old.id } }
            servers.append(s)
        }
        save()
    }
    func remove(_ s: ExtServer) { Keychain.set(nil, "ext_" + s.id); servers.removeAll { $0.id == s.id }; save() }
    func add(_ f: ExtFolder) { folders.append(f); save() }
    func remove(_ f: ExtFolder) { folders.removeAll { $0.id == f.id }; save() }
}

/// Keeps security-scoped access to picked files/folders open while the app runs.
enum ScopedAccess {
    private static var held: [URL] = []
    static func hold(_ u: URL) { if u.startAccessingSecurityScopedResource() { held.append(u) } }
}

@MainActor
final class ExtPlayer: ObservableObject {
    @Published var request: PlayRequest?
}

// MARK: - Jellyfin / Emby client

enum JF {
    static var deviceID: String {
        if let s = UserDefaults.standard.string(forKey: "extDeviceID") { return s }
        let s = UUID().uuidString
        UserDefaults.standard.set(s, forKey: "extDeviceID")
        return s
    }

    static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.contains("://") {
            let host = s.split(separator: "/").first.map(String.init) ?? s
            let local = host.range(of: "^[0-9.]+(:[0-9]+)?$", options: .regularExpression) != nil || host.hasSuffix(".local") || host.contains(":")
            s = (local ? "http://" : "https://") + s
        }
        return s
    }

    static func header(_ token: String?) -> String {
        var h = "MediaBrowser Client=\"Orbo\", Device=\"iPhone\", DeviceId=\"\(deviceID)\", Version=\"1.0\""
        if let t = token, !t.isEmpty { h += ", Token=\"\(t)\"" }
        return h
    }

    static func call(_ base: String, _ path: String, token: String?, query: [String: String] = [:], body: [String: Any]? = nil) async throws -> Data {
        guard var c = URLComponents(string: base + path) else { throw URLError(.badURL) }
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let u = c.url else { throw URLError(.badURL) }
        var r = URLRequest(url: u)
        r.timeoutInterval = 20
        r.setValue(header(token), forHTTPHeaderField: base.hasSuffix("/emby") ? "X-Emby-Authorization" : "Authorization")   // Jellyfin 12 only accepts the standard header
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let b = body {
            r.httpMethod = "POST"
            r.httpBody = try JSONSerialization.data(withJSONObject: b)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (d, resp) = try await URLSession.shared.data(for: r)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw URLError(.userAuthenticationRequired) }
        return d
    }

    static func login(kind: String, url: String, user: String, pass: String) async throws -> ExtServer {
        let root = normalize(url)
        let base = root + (kind == "emby" ? "/emby" : "")
        let d = try await call(base, "/Users/AuthenticateByName", token: nil, body: ["Username": user, "Pw": pass])
        guard let j = try JSONSerialization.jsonObject(with: d) as? [String: Any], let tok = j["AccessToken"] as? String,
              let u = j["User"] as? [String: Any], let uid = u["Id"] as? String else { throw URLError(.cannotParseResponse) }
        var name = root.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
        if let pd = try? await call(base, "/System/Info/Public", token: nil), let pj = try? JSONSerialization.jsonObject(with: pd) as? [String: Any],
           let n = pj["ServerName"] as? String, !n.isEmpty { name = n }
        let s = ExtServer(kind: kind, name: name, url: root, userID: uid)
        Keychain.set(tok, "ext_" + s.id)
        return s
    }
}

struct JFSub: Hashable {
    var index: Int
    var lang: String
    var title: String
    var key: String? = nil    // Plex: path of the sidecar file
}

struct JFItem: Identifiable, Hashable {
    var id = ""
    var name = ""
    var type = ""
    var overview = ""
    var year: Int?
    var minutes: Int?
    var index: Int?
    var parentIndex: Int?
    var played = false
    var resumeSec = 0.0
    var hasImage = false
    var container = "mkv"
    var mediaSourceID = ""
    var subs: [JFSub] = []
    var thumb: String?        // Plex: image path
    var partKey: String?      // Plex: path of the file to play

    init() {}

    static func == (a: JFItem, b: JFItem) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var playable: Bool { ["Movie", "Episode", "Video", "MusicVideo"].contains(type) }

    init(_ j: [String: Any]) {
        id = j["Id"] as? String ?? ""
        name = j["Name"] as? String ?? ""
        type = j["Type"] as? String ?? ""
        overview = j["Overview"] as? String ?? ""
        year = j["ProductionYear"] as? Int
        if let t = j["RunTimeTicks"] as? Double { minutes = Int(t / 600_000_000) }
        else if let t = j["RunTimeTicks"] as? Int { minutes = t / 600_000_000 }
        index = j["IndexNumber"] as? Int
        parentIndex = j["ParentIndexNumber"] as? Int
        if let ud = j["UserData"] as? [String: Any] {
            played = ud["Played"] as? Bool ?? false
            if let p = ud["PlaybackPositionTicks"] as? Double { resumeSec = p / 10_000_000 }
            else if let p = ud["PlaybackPositionTicks"] as? Int { resumeSec = Double(p) / 10_000_000 }
        }
        if let tags = j["ImageTags"] as? [String: Any] { hasImage = tags["Primary"] != nil }
        if let ms = (j["MediaSources"] as? [[String: Any]])?.first {
            if let c = ms["Container"] as? String, let first = c.split(separator: ",").first { container = String(first) }
            mediaSourceID = ms["Id"] as? String ?? id
            for st in (ms["MediaStreams"] as? [[String: Any]]) ?? [] {
                guard st["Type"] as? String == "Subtitle", st["IsExternal"] as? Bool == true, let idx = st["Index"] as? Int else { continue }
                let lang = st["Language"] as? String ?? "und"
                let title = st["DisplayTitle"] as? String ?? lang
                subs.append(JFSub(index: idx, lang: lang, title: title))
            }
        } else {
            mediaSourceID = id
        }
    }
}

extension ExtServer {
    func items(_ path: String, _ q: [String: String] = [:]) async throws -> [JFItem] {
        let d = try await JF.call(base, path, token: token, query: q)
        guard let j = try JSONSerialization.jsonObject(with: d) as? [String: Any], let arr = j["Items"] as? [[String: Any]] else { return [] }
        return arr.map { JFItem($0) }
    }
    func views() async throws -> [JFItem] { try await items("/Users/\(userID)/Views") }
    func children(_ parent: String) async throws -> [JFItem] {
        try await items("/Users/\(userID)/Items", ["ParentId": parent, "SortBy": "SortName", "SortOrder": "Ascending", "Limit": "1000",
                                                   "Fields": "Overview,MediaSources,ProductionYear,RunTimeTicks"])
    }
    func episodes(_ series: String) async throws -> [JFItem] {
        try await items("/Shows/\(series)/Episodes", ["UserId": userID, "Fields": "Overview,MediaSources,RunTimeTicks"])
    }
    func image(_ id: String) -> URL? { URL(string: "\(base)/Items/\(id)/Images/Primary?maxHeight=360") }
    func image(_ it: JFItem) -> URL? { kind == "plex" ? it.thumb.flatMap { plexImage($0) } : image(it.id) }

    // One entry point per action for every server kind (Jellyfin / Emby / Plex).
    func list(_ parent: JFItem?) async throws -> [JFItem] {
        if kind == "plex" {
            if let p = parent { return try await plexChildren(p) }
            return try await plexViews()
        }
        guard let p = parent else { return try await views() }
        return p.type == "Series" ? try await episodes(p.id) : try await children(p.id)
    }
    func play(_ it: JFItem, title: String) async -> PlayRequest? {
        if kind == "plex" { return await plexRequest(for: it, title: title) }
        return request(for: it, title: title)
    }

    func request(for it: JFItem, title: String) -> PlayRequest? {
        let ext = it.container.lowercased()
        let urlS = "\(base)/Videos/\(it.id)/stream.\(ext)?static=true&MediaSourceId=\(it.mediaSourceID)&api_key=\(token)&DeviceId=\(JF.deviceID)"
        guard let u = URL(string: urlS) else { return nil }
        let mid = "ext:jf:\(id):\(it.id)"
        var meta = Meta(id: mid, type: "movie", name: title, poster: image(it.id)?.absoluteString)
        meta.background = meta.poster
        var subs: [SubItem] = []
        for s in it.subs {
            let su = "\(base)/Videos/\(it.id)/\(it.mediaSourceID)/Subtitles/\(s.index)/0/Stream.srt?api_key=\(token)"
            var si = SubItem(id: "\(it.id)-\(s.index)", url: su, lang: s.lang, addon: name)
            si.stream = false
            subs.append(si)
        }
        return PlayRequest(meta: meta, videoID: mid, title: title, url: u, start: 0, extraSubs: subs, offline: true)
    }
}

// MARK: - Local files

func stableHash(_ s: String) -> UInt64 {
    var h: UInt64 = 5381
    for b in s.utf8 { h = (h &* 33) &+ UInt64(b) }
    return h
}

enum LocalMedia {
    static let exts: Set<String> = ["mkv", "mp4", "m4v", "mov", "avi", "wmv", "flv", "webm", "ts", "m2ts", "ogm", "mpg", "mpeg", "m3u8", "mp3", "m4a", "aac", "flac", "wav", "ogg", "opus"]
    static func isVideo(_ u: URL) -> Bool { exts.contains(u.pathExtension.lowercased()) }

    static func request(for url: URL) -> PlayRequest {
        let title = url.deletingPathExtension().lastPathComponent
        let mid = "ext:file:" + String(stableHash(url.path))
        var meta = Meta(id: mid, type: "movie", name: title)
        meta.background = nil
        var subs: [SubItem] = []
        let dir = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent.lowercased()
        let sibs = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for s in sibs where ["srt", "vtt"].contains(s.pathExtension.lowercased()) && s.lastPathComponent.lowercased().hasPrefix(base) {
            var si = SubItem(id: s.lastPathComponent, url: s.absoluteString, lang: "und", addon: "Files")
            si.stream = true
            subs.append(si)
        }
        return PlayRequest(meta: meta, videoID: mid, title: title, url: url, start: 0, extraSubs: subs, offline: true)
    }
}

// MARK: - UI

struct SourcesView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var store = ExtStore.shared
    @StateObject private var player = ExtPlayer()
    @State private var addKind: String?
    @State private var err: String?
    @State private var plexBusy = false
    @State private var showFilm4k = false
    @Environment(\.dismiss) private var dismiss

    private func addPlex() {
        plexBusy = true; err = nil
        Task {
            do {
                let list = try await PlexLogin.run()
                if list.isEmpty { err = app.tr("Không thấy máy chủ Plex nào truy cập được từ máy này.", "No Plex server is reachable from this device.") }
                else { store.addPlex(list) }
            } catch is CancellationError {
            } catch {
                err = app.tr("Không kết nối được Plex. Thử lại.", "Could not connect to Plex. Try again.")
            }
            plexBusy = false
        }
    }

    /// A picked file/folder/video. The picker is still closing, so the player is presented a moment later (otherwise the request is dropped).
    private func handle(_ u: URL?, folder: Bool) {
        guard let u else { return }
        if !folder, !LocalMedia.isVideo(u) { err = app.tr("Định dạng này chưa hỗ trợ (chỉ video và nhạc).", "Unsupported file type (video and audio only)."); return }
        err = nil
        ScopedAccess.hold(u)
        if folder {
            if let b = try? u.bookmarkData() { store.add(ExtFolder(name: u.lastPathComponent, bookmark: b)) } else { err = app.tr("Không lưu được thư mục.", "Could not save the folder.") }
        } else {
            let r = LocalMedia.request(for: u)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { player.request = r }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text("Jellyfin / Emby / Plex"), footer: Text(app.tr("Phát trực tiếp từ máy chủ của bạn (file gốc, không chuyển mã).", "Plays straight from your own server (original file, no transcoding)."))) {
                    ForEach(store.servers) { s in
                        NavigationLink(value: JFNode(server: s, item: nil)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.name)
                                Text("\(s.kindName) · \(s.url)").font(.caption).foregroundColor(.secondary).lineLimit(1)
                            }
                        }
                    }.onDelete { idx in for i in idx { store.remove(store.servers[i]) } }
                    Button { addKind = "jellyfin" } label: { Label(app.tr("Thêm máy chủ Jellyfin", "Add Jellyfin server"), systemImage: "plus.circle") }
                    Button { addKind = "emby" } label: { Label(app.tr("Thêm máy chủ Emby", "Add Emby server"), systemImage: "plus.circle") }
                    if plexBusy {
                        HStack(spacing: 10) { ProgressView(); Text(app.tr("Đăng nhập trên trang Plex vừa mở…", "Sign in on the Plex page that opened…")).foregroundColor(.secondary) }
                    } else {
                        Button { addPlex() } label: { Label(app.tr("Thêm máy chủ Plex", "Add Plex server"), systemImage: "plus.circle") }
                    }
                }
                Section(header: Text(app.tr("File trên máy", "Local files")), footer: Text(app.tr("Chọn file từ ứng dụng Tệp (Files), iCloud Drive hoặc ổ USB. Phụ đề .srt cùng tên sẽ tự được nhận.", "Pick files from the Files app, iCloud Drive or a USB drive. A .srt with the same name is picked up automatically."))) {
                    Button { ExtPickers.files(folder: false) { handle($0, folder: false) } } label: { Label(app.tr("Mở file từ Tệp…", "Open from Files…"), systemImage: "doc.badge.plus") }
                    Button { ExtPickers.photos { handle($0, folder: false) } } label: { Label(app.tr("Chọn video từ Ảnh…", "Pick a video from Photos…"), systemImage: "photo.on.rectangle") }
                    Button { ExtPickers.files(folder: true) { handle($0, folder: true) } } label: { Label(app.tr("Thêm thư mục…", "Add a folder…"), systemImage: "folder.badge.plus") }
                    ForEach(store.folders) { f in
                        NavigationLink(value: f) { Label(f.name, systemImage: "folder") }
                    }.onDelete { idx in for i in idx { store.remove(store.folders[i]) } }
                }
                Section(header: Text("Film4k (beta)"), footer: Text(app.tr("Mở trang Film4k, tự bấm xác minh rồi bấm phát; Orbo bắt link và phát bằng trình phát của app.", "Opens the Film4k site: pass its check and press play; Orbo picks up the link and plays it in its own player."))) {
                    Button { showFilm4k = true } label: { Label(app.tr("Mở Film4k", "Open Film4k"), systemImage: "globe") }
                }
                if let e = err { Section { Text(e).foregroundColor(.red) } }
            }
            .sheet(isPresented: $showFilm4k) { Film4kSheet { player.request = $0 }.environmentObject(app) }
            .fullScreenCover(item: $player.request) { PlayerScreen(request: $0) }
            .navigationTitle(app.tr("Nguồn ngoài", "External sources"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button(app.tr("Đóng", "Close")) { dismiss() } } }
            .navigationDestination(for: JFNode.self) { JFListView(node: $0) }
            .navigationDestination(for: ExtFolder.self) { f in LocalFolderView(folder: f) }
            .navigationDestination(for: LocalDir.self) { d in LocalFolderView(dir: d.url) }
        }
        .environmentObject(player)
        .sheet(item: Binding(get: { addKind.map { AddKind(id: $0) } }, set: { addKind = $0?.id })) { k in
            AddServerSheet(kind: k.id) { store.add($0) }
        }

    }
}

private struct AddKind: Identifiable { let id: String }

struct JFNode: Hashable {
    var server: ExtServer
    var item: JFItem?
}

struct LocalDir: Hashable { var url: URL }

struct AddServerSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let kind: String
    let onDone: (ExtServer) -> Void
    @State private var url = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var busy = false
    @State private var err: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(footer: Text(app.tr("Ví dụ: https://jellyfin.example.com hoặc 192.168.1.10:8096", "Example: https://jellyfin.example.com or 192.168.1.10:8096"))) {
                    TextField(app.tr("Địa chỉ máy chủ", "Server address"), text: $url).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    TextField(app.tr("Tên đăng nhập", "Username"), text: $user).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField(app.tr("Mật khẩu (có thể để trống)", "Password (may be empty)"), text: $pass)
                }
                if kind == "jellyfin" {
                    Section {
                        Button(app.tr("Dùng máy chủ demo của Jellyfin", "Use the public Jellyfin demo server")) {
                            url = "https://demo.jellyfin.org/stable"; user = "demo"; pass = ""
                        }
                    }
                }
                if let e = err { Section { Text(e).foregroundColor(.red) } }
                Section {
                    Button {
                        Task { await connect() }
                    } label: {
                        if busy { ProgressView() } else { Text(app.tr("Đăng nhập", "Sign in")).frame(maxWidth: .infinity) }
                    }.disabled(busy || url.isEmpty || user.isEmpty)
                }
            }
            .navigationTitle(kind == "emby" ? "Emby" : "Jellyfin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(app.t("cancel")) { dismiss() } } }
        }
    }

    private func connect() async {
        busy = true; err = nil
        do {
            let s = try await JF.login(kind: kind, url: url, user: user, pass: pass)
            onDone(s)
            dismiss()
        } catch {
            err = app.tr("Không đăng nhập được. Kiểm tra địa chỉ, tên đăng nhập và mật khẩu.", "Could not sign in. Check the address, username and password.")
        }
        busy = false
    }
}

struct JFListView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: ExtPlayer
    let node: JFNode
    @State private var items: [JFItem] = []
    @State private var loading = true
    @State private var err: String?
    @State private var q = ""

    private var filtered: [JFItem] { q.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(q) } }
    private var isSeries: Bool { node.item?.type == "Series" }
    private var seasons: [Int] { Array(Set(filtered.map { $0.parentIndex ?? 0 })).sorted() }

    var body: some View {
        List {
            if isSeries {
                ForEach(seasons, id: \.self) { s in
                    Section(header: Text(s == 0 ? app.tr("Đặc biệt", "Specials") : "\(app.tr("Mùa", "Season")) \(s)")) {
                        ForEach(filtered.filter { ($0.parentIndex ?? 0) == s }) { row($0) }
                    }
                }
            } else {
                ForEach(filtered) { row($0) }
            }
        }
        .overlay {
            if loading { ProgressView() }
            else if let e = err { Text(e).foregroundColor(.secondary).padding() }
            else if items.isEmpty { Text(app.t("empty")).foregroundColor(.secondary) }
        }
        .navigationTitle(node.item?.name ?? node.server.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $q)
        .task { await load() }
    }

    @ViewBuilder private func row(_ it: JFItem) -> some View {
        if it.playable {
            Button { Task { if let r = await node.server.play(it, title: title(it)) { player.request = r } } } label: { JFRow(server: node.server, item: it) }
                .buttonStyle(.plain)
        } else {
            NavigationLink(value: JFNode(server: node.server, item: it)) { JFRow(server: node.server, item: it) }
        }
    }

    private func title(_ it: JFItem) -> String {
        if it.type == "Episode", let e = it.index { return "\(node.item?.name ?? "") S\(it.parentIndex ?? 1)E\(e) · \(it.name)" }
        return it.name
    }

    private func load() async {
        loading = true; err = nil
        do {
            items = try await node.server.list(node.item)
        } catch {
            err = app.tr("Không tải được. Kiểm tra kết nối tới máy chủ.", "Could not load. Check the connection to the server.")
        }
        loading = false
    }
}

struct JFRow: View {
    @EnvironmentObject var app: AppState
    let server: ExtServer
    let item: JFItem

    private var metaLine: String {
        var m: [String] = []
        if let y = item.year { m.append(String(y)) }
        if let n = item.minutes, n > 0 { m.append("\(n) min") }
        return m.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            let wide = item.type == "Episode"
            Group {
                if item.hasImage || item.type == "CollectionFolder" || item.type == "UserView" {
                    AsyncImage(url: server.image(item)) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                } else {
                    ZStack { Color.gray.opacity(0.2); Image(systemName: item.playable ? "film" : "folder").foregroundColor(.secondary) }
                }
            }
            .frame(width: wide ? 100 : 56, height: wide ? 56 : 84).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.type == "Episode" ? "\(item.index ?? 0). \(item.name)" : item.name).font(.body.weight(.semibold)).lineLimit(2)
                if !metaLine.isEmpty { Text(metaLine).font(.caption).foregroundColor(.secondary) }
                if !item.overview.isEmpty { Text(item.overview).font(.caption).foregroundColor(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
            if item.played { Image(systemName: "checkmark.circle.fill").foregroundColor(.green) }
        }.contentShape(Rectangle())
    }
}

struct LocalFolderView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: ExtPlayer
    var folder: ExtFolder?
    var dir: URL?
    @State private var root: URL?
    @State private var files: [URL] = []

    init(folder: ExtFolder) { self.folder = folder; self.dir = nil }
    init(dir: URL) { self.folder = nil; self.dir = dir }

    var body: some View {
        List(files, id: \.self) { u in
            if u.hasDirectoryPath || (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                NavigationLink(value: LocalDir(url: u)) { Label(u.lastPathComponent, systemImage: "folder") }
            } else {
                Button { player.request = LocalMedia.request(for: u) } label: { Label(u.deletingPathExtension().lastPathComponent, systemImage: "film") }.buttonStyle(.plain)
            }
        }
        .overlay { if files.isEmpty { Text(app.t("empty")).foregroundColor(.secondary) } }
        .navigationTitle(folder?.name ?? dir?.lastPathComponent ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task { load() }
    }

    private func load() {
        var target = dir
        if let f = folder {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: f.bookmark, bookmarkDataIsStale: &stale) { ScopedAccess.hold(u); target = u }
        }
        guard let t = target else { return }
        let all = (try? FileManager.default.contentsOfDirectory(at: t, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        files = all.filter { u in
            (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true || LocalMedia.isVideo(u)
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}

/// Pickers presented straight from UIKit on the top-most view controller (more reliable than nesting SwiftUI sheets).
@MainActor
enum ExtPickers {
    private static var holder: AnyObject?

    static func present(_ vc: UIViewController) { top()?.present(vc, animated: true) }

    private static func top() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var vc = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene?.windows.first?.rootViewController
        while let p = vc?.presentedViewController { vc = p }
        return vc
    }

    static func files(folder: Bool, completion: @escaping (URL?) -> Void) {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: folder ? [.folder] : [.item], asCopy: !folder)
        p.allowsMultipleSelection = false
        let d = DocDelegate(completion)
        p.delegate = d
        holder = d
        top()?.present(p, animated: true)
    }

    static func photos(completion: @escaping (URL?) -> Void) {
        var cfg = PHPickerConfiguration()
        cfg.filter = .videos
        cfg.selectionLimit = 1
        cfg.preferredAssetRepresentationMode = .current
        let p = PHPickerViewController(configuration: cfg)
        let d = PhotoDelegate(completion)
        p.delegate = d
        holder = d
        top()?.present(p, animated: true)
    }

    private final class DocDelegate: NSObject, UIDocumentPickerDelegate {
        let done: (URL?) -> Void
        init(_ done: @escaping (URL?) -> Void) { self.done = done }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls.first) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done(nil) }
    }

    private final class PhotoDelegate: NSObject, PHPickerViewControllerDelegate {
        let done: (URL?) -> Void
        init(_ done: @escaping (URL?) -> Void) { self.done = done }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let item = results.first?.itemProvider else { done(nil); return }
            // the system deletes the provided file when this handler returns: keep a copy
            item.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                var out: URL?
                if let url {
                    let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
                    let dst = FileManager.default.temporaryDirectory.appendingPathComponent("orbo-" + UUID().uuidString + "." + ext)
                    if (try? FileManager.default.copyItem(at: url, to: dst)) != nil { out = dst }
                }
                DispatchQueue.main.async { self.done(out) }
            }
        }
    }
}
