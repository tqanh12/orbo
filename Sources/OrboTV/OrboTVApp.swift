import SwiftUI
import AVKit

// Apple TV client. Shares Models / AddonClient / Backend / Cinesense / Loc* with the iPhone app (see project-tv.yml).
// Phase 1: sign in, pick a profile, browse the profile's addon catalogs, open a title, play MP4/HLS with AVPlayer.
// (MKV needs the mpv engine, not wired on tvOS yet; the picker says so instead of failing silently.)

@main
struct OrboTVApp: App {
    @StateObject private var tv = TVState()
    var body: some Scene {
        WindowGroup {
            RootTV().environmentObject(tv).preferredColorScheme(.dark).task { await tv.boot() }
        }
    }
}

@MainActor
final class TVState: ObservableObject {
    enum Phase { case boot, login, profiles, home }
    @Published var phase = Phase.boot
    @Published var profiles: [Profile] = []
    @Published var current: Profile?
    @Published var error: String?
    let backend: Backend = Config.supabaseURL.isEmpty ? LocalBackend() : SupabaseBackend()

    var addons: [Addon] { (current?.addons ?? [Addon.openSubtitles]).filter { $0.disabled != true } + [Addon.cinemeta] }
    var hidden: Set<String> { Set((current?.hidden ?? []).map { $0.id }) }

    func boot() async {
        guard backend.isRemote else { error = "Supabase is not configured for this build."; phase = .login; return }
        if await backend.restore() != nil { await loadProfiles() } else { phase = .login }
    }
    func signIn(_ email: String, _ pw: String) async {
        error = nil
        do { _ = try await backend.signIn(email: email, password: pw); await loadProfiles() }
        catch { self.error = "Wrong email or password" }
    }
    func loadProfiles() async {
        profiles = (try? await backend.loadProfiles()) ?? []
        phase = .profiles
        Task { await Devices.hello(backend) }   // shows up in the phone's device list (APP_SPEC 9.10)
    }
    func pick(_ p: Profile) {
        current = p
        AddonClient.cineLang = p.language
        phase = .home
    }
    func signOut() async { await backend.signOut(); current = nil; profiles = []; phase = .login }
}

struct RootTV: View {
    @EnvironmentObject var tv: TVState
    var body: some View {
        ZStack {
            Color(red: 0.008, green: 0.012, blue: 0.05).ignoresSafeArea()
            switch tv.phase {
            case .boot: Text("ORBO").font(.system(size: 64, weight: .ultraLight)).tracking(16)
            case .login: LoginTV()
            case .profiles: ProfilesTV()
            case .home: MainTV()
            }
        }
    }
}

struct LoginTV: View {
    @EnvironmentObject var tv: TVState
    @State private var email = ""
    @State private var pw = ""
    var body: some View {
        VStack(spacing: 28) {
            Text("ORBO").font(.system(size: 64, weight: .ultraLight)).tracking(16)
            TextField("Email", text: $email).textContentType(.emailAddress).frame(width: 700)
            SecureField("Password", text: $pw).frame(width: 700)
            if let e = tv.error { Text(e).foregroundColor(.red) }
            Button("Sign in") { Task { await tv.signIn(email.trimmingCharacters(in: .whitespaces), pw) } }
                .disabled(email.isEmpty || pw.count < 6)
        }
    }
}

struct ProfilesTV: View {
    @EnvironmentObject var tv: TVState
    var body: some View {
        VStack(spacing: 50) {
            Text("Who's watching?").font(.title)
            ScrollView(.horizontal) {
                HStack(spacing: 50) {
                    ForEach(tv.profiles) { p in
                        Button { tv.pick(p) } label: {
                            VStack(spacing: 16) {
                                ZStack {
                                    Circle().fill(Color(hue: p.hue, saturation: 0.5, brightness: 0.55)).frame(width: 220, height: 220)
                                    Text(String(p.name.prefix(1)).uppercased()).font(.system(size: 90, weight: .semibold))
                                }
                                Text(p.name)
                            }
                        }.buttonStyle(.card)
                    }
                }.padding(40)
            }
            if tv.profiles.isEmpty { Text("No profiles yet. Create one in the Orbo iPhone or web app.").foregroundColor(.secondary) }
            Button("Sign out") { Task { await tv.signOut() } }
        }
    }
}

struct HomeTV: View {
    @EnvironmentObject var tv: TVState
    private var rows: [(Addon, CatalogDef)] {
        tv.addons.flatMap { a in a.catalogs.filter { c in !c.searchOnly && !c.requiresExtra && !(a.base.hasPrefix(Cinesense.base) && ["top10", "rank", "netflix"].contains { c.id.lowercased().contains($0) }) }.map { (a, $0) } }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 40) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in CatalogRowTV(addon: r.0, cat: r.1) }
            }.padding(.vertical, 40)
        }
    }
}

struct CatalogRowTV: View {
    @EnvironmentObject var tv: TVState
    let addon: Addon
    let cat: CatalogDef
    @State private var metas: [Meta]?
    var body: some View {
        Group {
            if metas == nil || !(metas ?? []).isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    Text(cat.name ?? "\(addon.name) \(cat.type)").font(.title3).padding(.horizontal, 60)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 30) {
                            ForEach(metas ?? []) { m in
                                NavigationLink(value: m) {
                                    AsyncImage(url: m.poster.flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }) { img in
                                        img.resizable().scaledToFill()
                                    } placeholder: { Color.white.opacity(0.08) }
                                    .frame(width: 220, height: 330).clipped().cornerRadius(14)
                                }.buttonStyle(.card)
                            }
                        }.padding(.horizontal, 60).padding(.vertical, 20)
                    }
                }
            }
        }
        .navigationDestination(for: Meta.self) { DetailTV(meta: $0) }
        .task {
            let hid = tv.hidden
            metas = await AddonClient.catalog(addon, cat).filter { !hid.contains($0.id) }
        }
    }
}

struct DetailTV: View {
    @EnvironmentObject var tv: TVState
    let meta: Meta
    @State private var full: Meta?
    @State private var season = 1
    @State private var streams: [StreamItem]?
    @State private var pickFor: String?
    @State private var playURL: URL?
    var m: Meta { full ?? meta }
    private var videos: [Video] { (m.videos ?? []).filter { $0.season != nil && $0.episode != nil }.sorted { ($0.season!, $0.episode!) < ($1.season!, $1.episode!) } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(m.name).font(.largeTitle)
                Text([m.yearText, m.runtime, m.genres?.prefix(3).joined(separator: " · ")].compactMap { $0 }.joined(separator: "  ·  ")).foregroundColor(.secondary)
                if let d = m.description { Text(d).lineLimit(6) }
                Button("Play") { start(m.isSeries ? (videos.first { ($0.season ?? 0) > 0 }?.id ?? m.id) : m.id) }
                if m.isSeries {
                    let seasons = Array(Set(videos.compactMap { $0.season })).sorted()
                    ScrollView(.horizontal) { HStack { ForEach(seasons, id: \.self) { s in Button(s == 0 ? "Specials" : "Season \(s)") { season = s } } } }
                    ForEach(videos.filter { $0.season == season }) { v in
                        Button("\(v.episode ?? 0). \(v.title ?? "")") { start(v.id) }
                    }
                }
            }.padding(60)
        }
        .task { full = await AddonClient.meta(tv.addons, type: meta.type, id: meta.id) ?? meta
                if let f = full, let s = f.videos?.compactMap({ $0.season }).filter({ $0 > 0 }).min() { season = s } }
        .sheet(item: Binding(get: { pickFor.map { Picked(id: $0) } }, set: { if $0 == nil { pickFor = nil; streams = nil } })) { _ in
            StreamsSheet(streams: streams) { url in playURL = url; pickFor = nil }
        }
        .fullScreenCover(item: Binding(get: { playURL.map { PlayItem(url: $0) } }, set: { if $0 == nil { playURL = nil } })) { PlayerTV(url: $0.url).ignoresSafeArea() }
    }
    private func start(_ videoID: String) {
        pickFor = videoID; streams = nil
        Task { streams = await AddonClient.streams(tv.addons, type: meta.type, id: videoID) }
    }
}

struct Picked: Identifiable { let id: String }
struct PlayItem: Identifiable { let url: URL; var id: String { url.absoluteString } }

struct StreamsSheet: View {
    let streams: [StreamItem]?
    let onPick: (URL) -> Void
    var body: some View {
        NavigationStack {
            Group {
                if let s = streams {
                    let list = s.filter { $0.playable }.sorted { $0.info.res > $1.info.res }
                    if list.isEmpty { Text("No playable streams.").foregroundColor(.secondary) }
                    else {
                        List(list) { st in
                            let mkv = (st.url?.pathExtension.lowercased() == "mkv")
                            Button { if let u = st.url { onPick(u) } } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(st.name).font(.headline)
                                    Text([st.info.label, mkv ? "MKV: may not play on Apple TV yet" : ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundColor(.secondary)
                                    Text(st.detail).font(.caption2).foregroundColor(.secondary).lineLimit(2)
                                }
                            }
                        }
                    }
                } else { ProgressView() }
            }.navigationTitle("Streams")
        }
    }
}

struct PlayerTV: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = AVPlayer(url: url)
        // Speed menu 0.25x–4x like the phone player (APP_SPEC 6.3); the system menu only offers 0.5–2 by default
        vc.speeds = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4].map { AVPlaybackSpeed(rate: Float($0), localizedName: ($0 == 1 ? "1" : String(format: "%g", $0)) + "×") }
        vc.player?.play()
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
}

struct MainTV: View {
    var body: some View {
        TabView {
            NavigationStack { HomeTV() }.tabItem { Text("Home") }
            NavigationStack { SearchTV() }.tabItem { Text("Search") }
            NavigationStack { LibraryTV() }.tabItem { Text("Library") }
        }
    }
}

struct PosterGridTV: View {
    let metas: [Meta]
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 30)], spacing: 40) {
                ForEach(metas) { m in
                    NavigationLink(value: m) {
                        AsyncImage(url: m.poster.flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }) { img in
                            img.resizable().scaledToFill()
                        } placeholder: { Color.white.opacity(0.08) }
                        .frame(width: 220, height: 330).clipped().cornerRadius(14)
                    }.buttonStyle(.card)
                }
            }.padding(60)
        }
        .navigationDestination(for: Meta.self) { DetailTV(meta: $0) }
    }
}

struct SearchTV: View {
    @EnvironmentObject var tv: TVState
    @State private var q = ""
    @State private var results: [Meta] = []
    var body: some View {
        PosterGridTV(metas: results)
            .searchable(text: $q)
            .task(id: q) {
                let term = q.trimmingCharacters(in: .whitespaces)
                guard term.count >= 2 else { results = []; return }
                try? await Task.sleep(nanoseconds: 500_000_000)   // debounce: only the last term hits the addons
                if Task.isCancelled { return }
                var seen = Set<String>(); var out: [Meta] = []
                let hid = tv.hidden
                for a in tv.addons { for c in a.catalogs where c.searchable {
                    for m in await AddonClient.catalog(a, c, search: term) where !hid.contains(m.id) && seen.insert(m.id).inserted { out.append(m) }
                } }
                if !Task.isCancelled { results = out }
            }
    }
}

struct LibraryTV: View {
    @EnvironmentObject var tv: TVState
    var body: some View {
        let list = (tv.current?.watchlist ?? []).map { $0.meta }
        if list.isEmpty { Text("Nothing here yet").foregroundColor(.secondary) } else { PosterGridTV(metas: list) }
    }
}
