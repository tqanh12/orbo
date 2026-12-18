import WidgetKit
import SwiftUI
#if canImport(ActivityKit)
import ActivityKit
#endif

// Orbo Home-screen widgets + download Live Activity (APP_SPEC 17). Data comes from SharedStore (written by the app).

private let brand = Color(red: 0x46 / 255, green: 0x58 / 255, blue: 0xF0 / 255)
private var vi: Bool { (Locale.preferredLanguages.first ?? "en").hasPrefix("vi") }

struct OrboEntry: TimelineEntry {
    let date: Date
    let payload: SharedStore.Payload?
    let images: [String: UIImage]
}

/// Small poster thumbnails, fetched while building the timeline (widgets cannot load images while drawing).
private enum Thumbs {
    static func load(_ urls: [String]) async -> [String: UIImage] {
        await withTaskGroup(of: (String, UIImage?).self) { g in
            for u in Set(urls) {
                g.addTask {
                    // TMDB posters: ask for the small size, widgets show them at most ~110 pt wide
                    let small = u.replacingOccurrences(of: "/t/p/w342", with: "/t/p/w185").replacingOccurrences(of: "/t/p/w500", with: "/t/p/w185")
                    guard let url = URL(string: small), let (d, _) = try? await URLSession.shared.data(from: url), let img = UIImage(data: d) else { return (u, nil) }
                    return (u, img.preparingThumbnail(of: CGSize(width: 220, height: 330)) ?? img)
                }
            }
            var out: [String: UIImage] = [:]
            for await (u, i) in g { if let i { out[u] = i } }
            return out
        }
    }
}

struct OrboProvider: TimelineProvider {
    let kind: Kind
    enum Kind { case continueWatching, top10 }

    func placeholder(in context: Context) -> OrboEntry { OrboEntry(date: Date(), payload: nil, images: [:]) }

    func getSnapshot(in context: Context, completion: @escaping (OrboEntry) -> Void) {
        Task { completion(await entry(limit: limit(context.family))) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<OrboEntry>) -> Void) {
        Task {
            let e = await entry(limit: limit(context.family))
            // the app reloads the widgets whenever its data changes; this is only a safety refresh
            completion(Timeline(entries: [e], policy: .after(Date().addingTimeInterval(kind == .top10 ? 6 * 3600 : 3 * 3600))))
        }
    }

    private func limit(_ f: WidgetFamily) -> Int {
        switch f { case .systemSmall: return 1; case .systemMedium: return kind == .top10 ? 5 : 4; default: return kind == .top10 ? 10 : 8 }
    }

    private func entry(limit: Int) async -> OrboEntry {
        let p = SharedStore.load()
        var urls: [String] = []
        if let p {
            switch kind {
            case .continueWatching: urls = p.continueItems.prefix(limit).compactMap { $0.poster }
            case .top10: urls = (p.topMovies.prefix(limit == 10 ? 5 : limit) + (limit == 10 ? p.topSeries.prefix(5) : [])).compactMap { $0.poster }
            }
        }
        return OrboEntry(date: Date(), payload: p, images: await Thumbs.load(urls))
    }
}

// MARK: views

private struct Poster: View {
    let item: SharedStore.Item
    let image: UIImage?
    var body: some View {
        Color.white.opacity(0.08)
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else { Text(item.name).font(.system(size: 10, weight: .semibold)).foregroundColor(.white.opacity(0.8)).multilineTextAlignment(.center).padding(4) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct ProgressLine: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25))
                Capsule().fill(brand).frame(width: max(3, g.size.width * min(max(value, 0), 1)))
            }
        }.frame(height: 3)
    }
}

private struct Header: View {
    let title: String
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(brand).frame(width: 8, height: 8)
            Text(title).font(.system(size: 13, weight: .bold)).foregroundColor(.white).lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

private struct EmptyNote: View {
    let signedIn: Bool
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "play.circle.fill").font(.system(size: 26)).foregroundColor(brand)
            Text(signedIn ? (vi ? "Chưa có gì để xem tiếp" : "Nothing to continue yet") : (vi ? "Mở Orbo để cập nhật" : "Open Orbo to update"))
                .font(.system(size: 12, weight: .medium)).foregroundColor(.white.opacity(0.75)).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ContinueWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: OrboEntry
    var body: some View {
        let p = entry.payload
        let items = Array((p?.continueItems ?? []).prefix(family == .systemSmall ? 1 : (family == .systemMedium ? 4 : 8)))
        Group {
            if items.isEmpty { EmptyNote(signedIn: p?.signedIn ?? false) }
            else if family == .systemSmall, let it = items.first {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .top, spacing: 8) {
                        Poster(item: it, image: it.poster.flatMap { entry.images[$0] }).frame(height: 92)
                        VStack(alignment: .leading, spacing: 3) {
                            Image(systemName: "play.fill").font(.system(size: 14)).foregroundColor(.white).padding(7).background(brand, in: Circle())
                            Spacer(minLength: 0)
                        }
                    }
                    Text(it.name).font(.system(size: 12, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                    if let l = it.label { Text(l).font(.system(size: 10)).foregroundColor(.white.opacity(0.65)).lineLimit(1) }
                    ProgressLine(value: it.progress ?? 0)
                }
                .widgetURL(it.videoID.map(OrboLink.resume) ?? OrboLink.title(it.type, it.id))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Header(title: p?.continueTitle ?? "")
                    VStack(spacing: 10) {
                        ForEach(Array(stride(from: 0, to: items.count, by: 4)), id: \.self) { start in
                            HStack(spacing: 8) {
                                ForEach(items[start..<min(start + 4, items.count)], id: \.self) { it in
                                    Link(destination: it.videoID.map(OrboLink.resume) ?? OrboLink.title(it.type, it.id)) {
                                        VStack(spacing: 4) {
                                            Poster(item: it, image: it.poster.flatMap { entry.images[$0] })
                                            ProgressLine(value: it.progress ?? 0)
                                        }
                                    }
                                }
                                ForEach(0..<max(0, 4 - (min(start + 4, items.count) - start)), id: \.self) { _ in Color.clear.aspectRatio(2 / 3, contentMode: .fit) }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .orboBackground()
    }
}

struct Top10WidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: OrboEntry
    private func row(_ items: [SharedStore.Item], title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Header(title: title)
            HStack(spacing: 6) {
                ForEach(Array(items.prefix(5).enumerated()), id: \.offset) { i, it in
                    Link(destination: OrboLink.title(it.type, it.id)) {
                        Poster(item: it, image: it.poster.flatMap { entry.images[$0] })
                            .overlay(alignment: .bottomLeading) {
                                Text("\(i + 1)").font(.system(size: 22, weight: .black)).foregroundColor(.white)
                                    .shadow(color: .black.opacity(0.9), radius: 2).padding(.leading, 3).padding(.bottom, 1)
                            }
                    }
                }
            }
        }
    }
    var body: some View {
        let p = entry.payload
        Group {
            if (p?.topMovies ?? []).isEmpty && (p?.topSeries ?? []).isEmpty { EmptyNote(signedIn: false) }
            else if family == .systemSmall, let it = (p?.topMovies.first ?? p?.topSeries.first) {
                VStack(alignment: .leading, spacing: 4) {
                    Header(title: "Top 10")
                    Poster(item: it, image: it.poster.flatMap { entry.images[$0] })
                        .overlay(alignment: .bottomLeading) { Text("1").font(.system(size: 30, weight: .black)).foregroundColor(.white).shadow(radius: 2).padding(4) }
                }.widgetURL(OrboLink.title(it.type, it.id))
            } else if family == .systemMedium {
                row(p?.topMovies.isEmpty == false ? p!.topMovies : p!.topSeries, title: p?.topMovies.isEmpty == false ? p!.topMoviesTitle : p!.topSeriesTitle)
            } else {
                VStack(spacing: 10) {
                    if let m = p?.topMovies, !m.isEmpty { row(m, title: p!.topMoviesTitle) }
                    if let s = p?.topSeries, !s.isEmpty { row(s, title: p!.topSeriesTitle) }
                    Spacer(minLength: 0)
                }
            }
        }
        .orboBackground()
    }
}

private extension View {
    @ViewBuilder func orboBackground() -> some View {
        if #available(iOS 17.0, *) { self.containerBackground(for: .widget) { Color.black } }
        else { self.padding(12).background(Color.black) }
    }
}

struct ContinueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OrboContinue", provider: OrboProvider(kind: .continueWatching)) { ContinueWidgetView(entry: $0) }
            .configurationDisplayName(vi ? "Xem tiếp" : "Continue watching")
            .description(vi ? "Phim và tập đang xem dở. Bấm để xem tiếp." : "What you were watching. Tap to resume.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct Top10Widget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OrboTop10", provider: OrboProvider(kind: .top10)) { Top10WidgetView(entry: $0) }
            .configurationDisplayName("Top 10")
            .description(vi ? "Top 10 phim và series hôm nay." : "Today's Top 10 movies and series.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: Live Activity (downloads)

@available(iOS 16.1, *)
struct DownloadLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadActivityAttributes.self) { ctx in
            let s = ctx.state
            HStack(spacing: 12) {
                Image(systemName: s.finished ? "checkmark.circle.fill" : "arrow.down.circle.fill").font(.system(size: 30)).foregroundColor(brand)
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.title).font(.system(size: 15, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                    Text(s.label).font(.system(size: 12)).foregroundColor(.white.opacity(0.7)).lineLimit(1)
                    if !s.finished { ProgressView(value: s.progress).tint(brand) }
                }
                if !s.finished { Text("\(Int(s.progress * 100))%").font(.system(size: 15, weight: .bold).monospacedDigit()).foregroundColor(.white) }
            }
            .padding(14)
            .activityBackgroundTint(Color.black.opacity(0.85))
            .activitySystemActionForegroundColor(.white)
            .widgetURL(OrboLink.downloads)
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: s.finished ? "checkmark.circle.fill" : "arrow.down.circle.fill").font(.system(size: 26)).foregroundColor(brand)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(s.finished ? "✓" : "\(Int(s.progress * 100))%").font(.system(size: 16, weight: .bold).monospacedDigit())
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(s.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s.label).font(.system(size: 12)).foregroundColor(.secondary).lineLimit(1)
                        if !s.finished { ProgressView(value: s.progress).tint(brand) }
                    }
                }
            } compactLeading: {
                Image(systemName: s.finished ? "checkmark.circle.fill" : "arrow.down.circle.fill").foregroundColor(brand)
            } compactTrailing: {
                Text(s.finished ? "✓" : "\(Int(s.progress * 100))%").font(.system(size: 13, weight: .semibold).monospacedDigit())
            } minimal: {
                Gauge(value: s.finished ? 1 : s.progress) { EmptyView() }.gaugeStyle(.accessoryCircularCapacity).tint(brand)
            }
            .widgetURL(OrboLink.downloads)
        }
    }
}

@main
struct OrboWidgetBundle: WidgetBundle {
    var body: some Widget {
        ContinueWidget()
        Top10Widget()
        DownloadLiveActivity()
    }
}
