import SwiftUI

struct PlayRequest: Identifiable {
    let id = UUID()
    var meta: Meta
    var videoID: String
    var title: String
    var url: URL
    var start: Double
    var streams: [StreamItem] = []
    var fallback = false
    var extraSubs: [SubItem] = []
    var offline = false
    var chosen: StreamItem?
}

struct DetailView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var downloads: DownloadManager
    @State var meta: Meta
    @State private var season = 1
    @State private var pickVideo: String?
    @State private var pickTitle = ""
    @State private var streams: [StreamItem] = []
    @State private var loadingStreams = false
    @State private var play: PlayRequest?
    @State private var resolving = false
    @State private var downloadMode = false
    @State private var similar: [Meta] = []
    @State private var blocked = false

    init(meta: Meta) { _meta = State(initialValue: meta) }

    private var seasons: [Int] {
        Array(Set((meta.videos ?? []).compactMap { $0.season }.filter { $0 > 0 })).sorted()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Theme.deep.frame(height: 340).frame(maxWidth: .infinity)
                    .overlay {
                        AsyncImage(url: URL(string: (meta.background ?? meta.poster ?? "").hiRes)) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                    }
                    .clipped()
                    .overlay { LinearGradient(colors: [.clear, Theme.bg], startPoint: .center, endPoint: .bottom) }
                    .overlay(alignment: .bottomLeading) {
                        Group {
                            if let l = meta.logo, let u = URL(string: l) {
                                AsyncImage(url: u) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                                    .frame(maxWidth: 240, maxHeight: 80, alignment: .leading)
                            } else {
                                Text(meta.name).font(.title.bold()).foregroundColor(.white)
                            }
                        }.padding(.horizontal, 16).padding(.bottom, 8)
                    }
                VStack(alignment: .leading, spacing: 12) {
                    Text([meta.yearText, meta.runtime, meta.imdbRating.map { "★ \($0)" }].compactMap { $0 }.joined(separator: "  •  "))
                        .font(.footnote).foregroundColor(Theme.text.opacity(0.8))
                    if let g = meta.genres, !g.isEmpty { Text(g.joined(separator: " · ")).font(.footnote).foregroundColor(Theme.light) }
                    HStack(spacing: 10) {
                        Label(app.t("play"), systemImage: "play.fill").font(.subheadline.bold())
                            .padding(.horizontal, 26).padding(.vertical, 10).background(Color.white).foregroundColor(.black).cornerRadius(8)
                            .contentShape(Rectangle())
                            .onTapGesture { startPick(meta.isSeries ? firstEpisode() : meta.id, title: meta.name) }
                            .onLongPressGesture(minimumDuration: 0.5) { startPick(meta.isSeries ? firstEpisode() : meta.id, title: meta.name, manual: true) }
                        Button { app.toggleFavorite(meta) } label: {
                            Image(systemName: app.isFavorite(meta) ? "heart.fill" : "heart").font(.subheadline)
                                .padding(.horizontal, 14).padding(.vertical, 10).background(Color.white.opacity(0.18))
                                .foregroundColor(app.isFavorite(meta) ? .pink : .white).cornerRadius(8)
                        }
                        Button { app.toggleWatchlist(meta) } label: {
                            Label(app.t("myList"), systemImage: app.inWatchlist(meta) ? "checkmark" : "plus").font(.subheadline)
                                .padding(.horizontal, 18).padding(.vertical, 10).background(Color.white.opacity(0.18)).foregroundColor(.white).cornerRadius(8)
                        }
                    }
                    if let d = meta.description { Text(d).font(.subheadline).foregroundColor(Theme.text.opacity(0.9)).fixedSize(horizontal: false, vertical: true) }
                    if let c = meta.cast, !c.isEmpty {
                        Text("\(app.t("cast")): \(c.prefix(8).joined(separator: ", "))").font(.footnote).foregroundColor(Theme.text.opacity(0.7))
                    }
                    if !meta.isSeries {
                        Button { startPick(meta.id, title: meta.name, download: true) } label: {
                            Label(app.t("download"), systemImage: "arrow.down.circle").font(.footnote).foregroundColor(Theme.light)
                        }
                    }
                    if meta.isSeries, !seasons.isEmpty {
                        Picker(app.t("season"), selection: $season) {
                            ForEach(seasons, id: \.self) { Text("\(app.t("season")) \($0)").tag($0) }
                        }.pickerStyle(.menu).tint(Theme.light)
                        ForEach((meta.videos ?? []).filter { $0.season == season }.sorted { ($0.episode ?? 0) < ($1.episode ?? 0) }) { v in
                            let epTitle = "\(meta.name) S\(v.season ?? 0)E\(v.episode ?? 0)"
                            HStack {
                                Text("\(v.episode ?? 0). \(v.title ?? "")").foregroundColor(Theme.text).lineLimit(1)
                                Spacer()
                                Image(systemName: "arrow.down.circle").foregroundColor(Theme.light)
                                    .onTapGesture { startPick(v.id, title: epTitle, download: true) }
                                Image(systemName: "play.circle").foregroundColor(Theme.light)
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                            .onTapGesture { startPick(v.id, title: epTitle) }
                            .onLongPressGesture(minimumDuration: 0.5) { startPick(v.id, title: epTitle, manual: true) }
                            Divider().background(Color.white.opacity(0.1))
                        }
                    }
                    if !similar.isEmpty {
                        Text(app.t("moreLikeThis")).font(.headline).foregroundColor(Theme.text).padding(.top, 8)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 10) { ForEach(similar) { m in NavigationLink(value: m) { PosterCard(meta: m) } } }
                        }
                    }
                    Color.clear.frame(height: 30)
                }.padding(.horizontal)
            }
            .frame(maxWidth: .infinity)
        }
        .background(Theme.bg.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let p = app.current, p.kid {
                let a = await Kids.minAge(imdb: meta.imdbID, type: meta.type)
                if a == nil || a! > p.kidMaxAge { blocked = true; return }
            }
            if let full = await AddonClient.meta(app.addons, type: meta.type, id: meta.imdbID) { meta = meta.merged(with: full) }
            if let s = seasons.first, !seasons.contains(season) { season = s }
            if let g = meta.genres?.first, let cat = Addon.cinemeta.catalogs.first(where: { $0.type == meta.type }) {
                similar = await AddonClient.catalog(Addon.cinemeta, cat, genre: g).filter { $0.id != meta.id }
            }
        }
        .sheet(item: Binding(get: { pickVideo.map { PickID(id: $0) } }, set: { if $0 == nil { pickVideo = nil } })) { _ in
            NavigationStack { streamList }
        }
        .overlay { if blocked { ZStack { Theme.bg; Text(app.t("blockedKid")).foregroundColor(Theme.text) }.ignoresSafeArea() } }
        .overlay { if resolving { ZStack { Color.black.opacity(0.6); VStack(spacing: 10) { ProgressView(); Text(app.t("findingSources")).font(.footnote) } }.ignoresSafeArea() } }
        .fullScreenCover(item: $play) { r in PlayerScreen(request: r) }
    }

    private struct PickID: Identifiable { let id: String }

    private func firstEpisode() -> String {
        let v = (meta.videos ?? []).filter { ($0.season ?? 0) > 0 }.sorted { ($0.season ?? 0, $0.episode ?? 0) < ($1.season ?? 0, $1.episode ?? 0) }
        if let h = app.current?.history.first(where: { $0.imdb == meta.imdbID }) { return h.videoID }
        return v.first?.id ?? meta.id
    }

    private func startPick(_ videoID: String, title: String, manual: Bool = false, download: Bool = false) {
        downloadMode = download
        let manual = manual || download
        let prefs = app.current?.stream ?? StreamPrefs()
        pickTitle = title
        let start = app.current?.history.first { $0.videoID == videoID }.map { $0.progress < 0.95 ? $0.position : 0 } ?? 0
        let auto = !manual && prefs.mode != "manual" && (prefs.scope == "all" || (prefs.scope == "movies" && !meta.isSeries) || (prefs.scope == "series" && meta.isSeries))
        if !manual, prefs.reuseLast, let link = app.current?.lastLinks[videoID], let u = URL(string: link) {
            play = PlayRequest(meta: meta, videoID: videoID, title: title, url: u, start: start, streams: [], fallback: prefs.fallback)
            return
        }
        let addons = app.addons.filter { prefs.allowedAddons.isEmpty || prefs.allowedAddons.contains($0.id) }
        if auto {
            resolving = true
            Task {
                let all = await AddonClient.collectStreams(addons, type: meta.type, id: videoID, wait: prefs.timeout)
                resolving = false
                let ranked = StreamPicker.order(all, prefs)
                if let first = ranked.first, let u = first.url {
                    play = PlayRequest(meta: meta, videoID: videoID, title: title, url: u, start: start, streams: ranked, fallback: prefs.fallback, extraSubs: first.subs, chosen: first)
                } else {
                    streams = all; loadingStreams = false; pickVideo = videoID
                }
            }
        } else {
            pickVideo = videoID; streams = []; loadingStreams = true
            Task {
                streams = await AddonClient.collectStreams(addons, type: meta.type, id: videoID, wait: 25)
                loadingStreams = false
            }
        }
    }

    private var streamList: some View {
        List {
            if loadingStreams { ProgressView() }
            if !loadingStreams && streams.filter({ $0.playable }).isEmpty {
                Text(app.t("noStreams")).foregroundColor(.secondary)
            }
            ForEach(streams.filter { $0.playable }) { s in
                HStack {
                    Button {
                        let vid = pickVideo ?? meta.id
                        if downloadMode {
                            pickVideo = nil
                            let m = meta
                            Task {
                                let net = await AddonClient.subtitles(app.addons, type: m.type, id: vid)
                                var chosen = s.subs
                                for code in [app.current?.primarySub, app.current?.secondarySub].compactMap({ $0 }) {
                                    if let b = net.first(where: { Langs.matches($0.lang, code) }) { chosen.append(b) }
                                }
                                downloads.start(title: pickTitle, url: s.url!, meta: m, videoID: vid, subs: chosen)
                            }
                            return
                        }
                        let start = app.current?.history.first { $0.videoID == vid }.map { $0.progress < 0.95 ? $0.position : 0 } ?? 0
                        pickVideo = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            let ranked = StreamPicker.order(streams, StreamPrefs())
                            play = PlayRequest(meta: meta, videoID: vid, title: pickTitle, url: s.url!, start: start, streams: ranked,
                                               fallback: app.current?.stream.fallback ?? false, extraSubs: s.subs, chosen: s)
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(s.name).bold()
                            let l = s.info.label
                            if !l.isEmpty { Text(l).font(.caption.bold()).foregroundColor(Theme.accent) }
                            Text(s.detail).font(.caption).foregroundColor(.secondary).lineLimit(3)
                        }
                    }
                    Spacer()
                    if downloadMode { Image(systemName: "arrow.down.circle") }
                }
            }
        }
        .navigationTitle(app.t("streams"))
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(app.t("cancel")) { pickVideo = nil } } }
    }
}
