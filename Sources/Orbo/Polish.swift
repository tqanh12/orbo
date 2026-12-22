import SwiftUI
import UIKit
import ImageIO

/// Small tactile / visual touches.
enum Haptic {
    static func tap(_ s: UIImpactFeedbackGenerator.FeedbackStyle = .light) { UIImpactFeedbackGenerator(style: s).impactOccurred() }
    private static let tickGen = UIImpactFeedbackGenerator(style: .rigid)
    /// Firm click for scrub marks; the generator is kept alive and prepared so it fires reliably mid-gesture.
    static func tick() { tickGen.impactOccurred(intensity: 1); tickGen.prepare() }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

/// Gentle breathing for loading placeholders.
struct Pulse: ViewModifier {
    @State private var on = false
    func body(content: Content) -> some View {
        content.opacity(on ? 0.45 : 1)
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { on = true } }
    }
}
extension View { func pulse() -> some View { modifier(Pulse()) } }

/// Short confirmation banner at the top of the screen.
struct ToastOverlay: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VStack {
            if let t = app.toast {
                Text(t).font(.footnote.weight(.semibold)).foregroundColor(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().stroke(Color.white.opacity(0.15)))
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, 8)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: app.toast)
    }
}

/// Poster loader: disk-cached (URLCache, even when the server asks to revalidate), decoded off the main thread and
/// downsampled to the size it is shown at, kept in memory. Much lighter than AsyncImage for long rows of posters.
enum ImageLoader {
    // bounded by count AND decoded bytes: 300 hero backdrops at 2000 px would otherwise be several GB of bitmaps
    private static let mem: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 300; c.totalCostLimit = 160 << 20; return c }()
    static func trim() { mem.removeAllObjects() }

    static func cached(_ url: String, _ maxPixel: CGFloat) -> UIImage? { mem.object(forKey: key(url, maxPixel)) }
    private static func key(_ u: String, _ m: CGFloat) -> NSString { "\(u)|\(Int(m))" as NSString }

    static func load(_ url: String, maxPixel: CGFloat) async -> UIImage? {
        if let i = cached(url, maxPixel) { return i }
        guard let u = URL(string: url) else { return nil }
        let img: UIImage? = await Task.detached(priority: .utility) {
            var req = URLRequest(url: u); req.cachePolicy = .returnCacheDataElseLoad; req.timeoutInterval = 20
            guard let (d, _) = try? await URLSession.shared.data(for: req) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixel)]
            guard let src = CGImageSourceCreateWithData(d as CFData, nil), let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return UIImage(data: d) }
            return UIImage(cgImage: cg)
        }.value
        if let img { mem.setObject(img, forKey: key(url, maxPixel), cost: Int(img.size.width * img.scale * img.size.height * img.scale * 4)) }
        return img
    }
}

struct CachedImage<Placeholder: View>: View {
    let url: String?
    let maxPixel: CGFloat
    /// Tried when `url` is empty or fails to load (e.g. metahub poster for IMDb ids).
    var fallback: String? = nil
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var img: UIImage?
    var body: some View {
        Group {
            if let img { Image(uiImage: img).resizable().scaledToFill() } else { placeholder() }
        }
        .task(id: (url ?? "") + "|" + (fallback ?? "")) {
            img = nil
            for u in [url, fallback] {
                guard let u, !u.isEmpty else { continue }
                if let c = ImageLoader.cached(u, maxPixel) { img = c; return }
                if let l = await ImageLoader.load(u, maxPixel: maxPixel) { img = l; return }
            }
        }
    }
}

/// Title-vs-query match level, computed on the device (no extra requests). Ignores case and accents.
enum Relevance {
    static func norm(_ s: String) -> String {
        let f = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "đ", with: "d")
        let cleaned = f.map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(cleaned).split(separator: " ").joined(separator: " ")
    }
    static func score(_ title: String, _ query: String) -> Int {
        let t = norm(title), q = norm(query)
        guard !q.isEmpty, !t.isEmpty else { return 0 }
        if t == q { return 100 }
        if t.hasPrefix(q + " ") || t.hasPrefix(q) { return 80 }
        let tw = Set(t.split(separator: " ").map(String.init)), qw = q.split(separator: " ").map(String.init)
        if qw.allSatisfy({ tw.contains($0) }) { return 60 }
        if t.contains(q) { return 40 }
        let tl = t.split(separator: " ").map(String.init)
        if qw.allSatisfy({ w in tl.contains { $0.hasPrefix(w) } }) { return 30 }
        return qw.contains { tw.contains($0) } ? 15 : 0
    }
}

/// While the intro plays: warm what Home / the profile screen will need first.
enum Prefetch {
    @MainActor static func run(_ app: AppState) async {
        guard let p = app.current else { await ProfileBackdrop.prewarm(lang: app.lang); return }
        guard !p.kid else { return }
        let heroes = await Snap.load(p.heroKey(app.lang))
        await withTaskGroup(of: Void.self) { g in
            for m in heroes.prefix(3) {
                if let l = m.logo, !l.isEmpty { g.addTask { _ = await LogoTone.image(l) } }
                if let b = m.bgURL, let u = URL(string: b) { g.addTask { _ = await FocusStore.shared.load(u) } }
                if let po = m.poster { g.addTask { _ = await ImageLoader.load(po, maxPixel: 300) } }
            }
        }
    }
}

/// Detail pages already opened in this session (per language): reopening shows them instantly while the data refreshes quietly.
enum DetailMemo {
    private static var store: [String: (meta: Meta, info: TmdbInfo?, similar: [Meta])] = [:]
    private static let lock = NSLock()   // read and written from several tasks
    private static func key(_ id: String) -> String { id + "|" + AddonClient.cineLang }
    static func get(_ id: String) -> (meta: Meta, info: TmdbInfo?, similar: [Meta])? { lock.lock(); defer { lock.unlock() }; return store[key(id)] }
    static func trim() { lock.lock(); store.removeAll(); lock.unlock() }
    static func set(_ id: String, meta: Meta, info: TmdbInfo?, similar: [Meta]) {
        lock.lock(); defer { lock.unlock() }
        if store.count > 60 { store.removeAll() }
        store[key(id)] = (meta, info, similar)
    }
}

/// Quietly prepares the top of detail pages for titles on Home: one batch request for the text, then the art and logo.
/// Runs after Home is on screen; cached for the session and on disk.
enum MetaPrefetch {
    private static var mem: [String: Meta] = [:]
    private static let lock = NSLock()   // load() runs on several tasks at once
    private static func memGet(_ k: String) -> Meta? { lock.lock(); defer { lock.unlock() }; return mem[k] }
    private static func memPut(_ k: String, _ m: Meta) { lock.lock(); if mem.count > 500 { mem.removeAll() }; mem[k] = m; lock.unlock() }
    static func trim() { lock.lock(); mem.removeAll(); lock.unlock() }
    private static var disabled = false
    private static func key(_ id: String) -> String { id + "|" + AddonClient.cineLang }

    static func cached(_ id: String) -> Meta? { memGet(key(id)) }
    static func load(_ id: String) async -> Meta? {
        if let m = memGet(key(id)) { return m }
        guard let d = await ResponseCache.shared.stale("metasnap|" + key(id)), let s = try? JSONDecoder().decode(MetaSnap.self, from: d) else { return nil }
        var m = s.meta; m.fromCinesense = true
        memPut(key(id), m)
        return m
    }

    @MainActor static func run(_ app: AppState, heroes: [Meta]) async {
        guard !disabled, let p = app.current, !p.kid, let t = p.cinesenseToken, let k = p.appKey else { return }
        let stamp = "metaPrefetch-\(p.id.uuidString)-\(app.lang)"
        if Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: stamp) < 6 * 3600 { return }
        var ids: [(type: String, id: String)] = []
        var seen = Set<String>()
        func add(_ m: Meta) { if m.id.hasPrefix("tt"), seen.insert(m.id).inserted, memGet(key(m.id)) == nil { ids.append((m.type == "series" ? "series" : "movie", m.id)) } }
        heroes.forEach(add)
        for c in app.catalogRows.filter({ c0 in p.homeRows.contains(where: { $0.key == c0.key && $0.on }) }).prefix(4) {
            for m in (await AddonClient.cachedCatalog(c.addon, c.cat)).prefix(10) { add(m) }
        }
        guard !ids.isEmpty else { return }
        let lang = app.lang
        guard let metas = await Cinesense.metas(token: t, appKey: k, items: Array(ids.prefix(50)), lang: lang) else { disabled = true; return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: stamp)
        for m in metas {
            if mem.count > 500 { mem.removeAll() }
            memPut(key(m.id), m)
            if let d = try? JSONEncoder().encode(MetaSnap(m)) { await ResponseCache.shared.set("metasnap|" + key(m.id), d) }
        }
        // art and logo last, a few at a time so Home stays smooth
        for m in metas {
            if Task.isCancelled { return }
            if let l = m.logo, !l.isEmpty { _ = await LogoTone.image(l) }
            if let b = m.background ?? m.poster, !b.isEmpty { _ = await ImageLoader.load(b.hiRes, maxPixel: 1500) }
        }
    }
}
