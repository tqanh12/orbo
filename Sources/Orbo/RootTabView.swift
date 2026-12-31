import SwiftUI

struct RootTabView: View {
    @EnvironmentObject var app: AppState
    @State private var tab = 0

    private var profilePage: some View {
        Group {
            if app.current?.kid == true {
                ZStack { Theme.bg.ignoresSafeArea(); Button(app.t("switchProfile")) { app.currentID = nil }.buttonStyle(.borderedProminent) }
            } else {
                NavigationStack { ProfileSettingsView(profileID: app.currentID ?? UUID(), standalone: false) }
            }
        }
    }

    /// iPadOS puts a TabView's bar at the top; Orbo wants the same floating bar at the bottom as on iPhone.
    private var padBody: some View {
        ZStack {
            ZStack {
                HomeView().opacity(tab == 0 ? 1 : 0).allowsHitTesting(tab == 0)
                LibraryView().opacity(tab == 1 ? 1 : 0).allowsHitTesting(tab == 1)
                SearchView().opacity(tab == 2 ? 1 : 0).allowsHitTesting(tab == 2)
                profilePage.opacity(tab == 3 ? 1 : 0).allowsHitTesting(tab == 3)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 0) {
                    padItem(0, "house.fill", app.t("home")); padItem(1, "books.vertical.fill", app.t("library"))
                    padItem(2, "magnifyingglass", app.t("search")); padItem(3, "person.crop.circle.fill", app.t("profile"))
                }
                .padding(4).padBarGlass()
                .fixedSize().padding(.bottom, 6)
                .ignoresSafeArea(.keyboard, edges: .bottom)   // the bar stays put when the keyboard opens
            }
            // The detail page covers everything, the tab bar included, and runs the full height of the screen.
            if let m = app.padDetail { PadDetailPanel(meta: m).id(m.id) }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)   // the whole layer, so the floating bar (aligned to its bottom edge) does not ride up on the keyboard
    }

    private func padItem(_ i: Int, _ icon: String, _ title: String) -> some View {
        Button { if tab != i { Haptic.select() }; tab = i } label: {
            VStack(spacing: 1) { Image(systemName: icon).font(.system(size: 16)); Text(title).font(.system(size: 9.5)) }
                .foregroundColor(tab == i ? Theme.light : .white.opacity(0.75)).frame(width: 66).padding(.vertical, 5)
                .background(tab == i ? Color.black.opacity(0.35) : .clear, in: Capsule())
                .contentShape(Capsule())   // the whole item is tappable, not just the icon and the text
        }.buttonStyle(.plain)
    }

    var body: some View {
        Group { if UIDevice.current.userInterfaceIdiom == .pad { padBody.tint(Theme.light) } else { phoneBody } }
            .overlay { ToastOverlay() }
            .overlay { if let x = app.extPrompt { ExtPromptView(p: x).environmentObject(app) } }
            .modifier(DeepLinkHost(tab: $tab))
            .fullScreenCover(item: $app.playing) { PlayerScreen(request: $0).environmentObject(app) }
    }

    private var phoneBody: some View {
        TabView(selection: $tab) {
            HomeView().tag(0).tabItem { Label(app.t("home"), systemImage: "house.fill") }
            LibraryView().tag(1).tabItem { Label(app.t("library"), systemImage: "books.vertical.fill") }
            SearchView().tag(2).tabItem { Label(app.t("search"), systemImage: "magnifyingglass") }
            Group {
                if app.current?.kid == true {
                    ZStack { Theme.bg.ignoresSafeArea(); Button(app.t("switchProfile")) { app.currentID = nil }.buttonStyle(.borderedProminent) }
                } else {
                    NavigationStack { ProfileSettingsView(profileID: app.currentID ?? UUID(), standalone: false) }
                }
            }
                .tag(3).tabItem { Label(app.t("profile"), systemImage: "person.crop.circle") }
        }
        .onChange(of: tab) { _ in Haptic.select() }
        .tint(Theme.light)
    }
}

private struct InDetailSheetKey: EnvironmentKey { static let defaultValue = false }
private struct PadBackKey: EnvironmentKey { static let defaultValue: () -> Void = {} }
extension EnvironmentValues { var padBack: () -> Void { get { self[PadBackKey.self] } set { self[PadBackKey.self] = newValue } } }
extension EnvironmentValues { var inDetailSheet: Bool { get { self[InDetailSheetKey.self] } set { self[InDetailSheetKey.self] = newValue } } }

struct NoPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// Opens a title's detail: a push on iPhone, the centred sheet on iPad (inside the sheet itself it pushes).
struct MetaLink<Label: View>: View {
    @EnvironmentObject var app: AppState
    @Environment(\.inDetailSheet) private var inSheet
    let meta: Meta
    @State private var uid = UUID().uuidString
    private var tapped: Meta { var m = meta; m.zoomID = uid; return m }
    /// no press-dimming of the whole label (Top 10: only the poster reacts, never the big numeral)
    var noPressFX = false
    @ViewBuilder let label: () -> Label
    init(_ meta: Meta, noPressFX: Bool = false, @ViewBuilder label: @escaping () -> Label) { self.meta = meta; self.noPressFX = noPressFX; self.label = label }
    var body: some View {
        if AppState.isPad && !inSheet {
            // a plain tap recogniser: no press-dimming of the whole card, and it never competes with the scroll view's pan
            label().contentShape(Rectangle())
                .gesture(SpatialTapGesture(coordinateSpace: .global).onEnded { v in
                    Haptic.select()
                    app.padDetailFrom = CGRect(x: v.location.x - 55, y: v.location.y - 82, width: 110, height: 165)
                    app.padDetail = meta
                })
                .accessibilityAddTraits(.isButton)
        } else {
            if noPressFX { NavigationLink(value: tapped) { label().environment(\.zoomUID, uid) }.buttonStyle(NoPressStyle()) }
            else { NavigationLink(value: tapped) { label().environment(\.zoomUID, uid) } }
        }
    }
}

/// iPad: the detail page full screen, growing out of the tapped poster. The chevron (top left) goes back one page, or closes it from the first page.
struct PadDetailPanel: View {
    @EnvironmentObject var app: AppState
    let meta: Meta
    @State private var shown = false
    @State private var path = NavigationPath()

    private func close() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { app.padDetail = nil }
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let g = geo.frame(in: .global)
            let from = app.padDetailFrom
            let startScale: CGFloat = from == .zero ? 0.92 : max(0.1, from.width / w)
            let startOffset = from == .zero ? CGSize.zero : CGSize(width: from.midX - g.midX, height: from.midY - g.midY)
            ZStack {
                // the system's own backdrop blur fading in: far cheaper per frame than blurring the whole app view tree
                ZStack { Rectangle().fill(.ultraThinMaterial); Color.black.opacity(0.3) }
                    .opacity(shown ? 1 : 0).ignoresSafeArea().onTapGesture { close() }
                NavigationStack(path: $path) {
                    DetailView(meta: meta)
                        .navigationDestination(for: Meta.self) { DetailView(meta: $0) }
                }
                .frame(width: w, height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: shown ? 0 : 12, style: .continuous))
                .environment(\.inDetailSheet, true)
                .environment(\.padBack, { if !path.isEmpty { path.removeLast() } else { close() } })
                .scaleEffect(shown ? 1 : startScale)
                .offset(shown ? .zero : startOffset)
                .opacity(shown ? 1 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
        // let the detail page do its first layout before the animation starts, so those frames are not stolen from it
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) { shown = true } } }
    }
}

#if compiler(>=6.2)
/// System Liquid Glass drawn by UIKit with touches switched off, so the buttons above it get every tap.
@available(iOS 26.0, *)
private struct GlassBackdrop: UIViewRepresentable {
    func makeUIView(context: Context) -> UIVisualEffectView {
        let v = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ v: UIVisualEffectView, context: Context) {}
}
#endif

extension View {
    /// The iPad's floating tab bar uses the same system glass as the iPhone's native tab bar (iOS 26+), a frosted capsule before that.
    @ViewBuilder func padBarGlass() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.background { GlassBackdrop().clipShape(Capsule()).allowsHitTesting(false) }
        } else {
            self.background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().stroke(Color.white.opacity(0.12)))
        }
        #else
        self.background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().stroke(Color.white.opacity(0.12)))
        #endif
    }
}

private struct ZoomUIDKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues { var zoomUID: String? { get { self[ZoomUIDKey.self] } set { self[ZoomUIDKey.self] = newValue } } }

private struct ZoomNSKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues { var zoomNS: Namespace.ID? { get { self[ZoomNSKey.self] } set { self[ZoomNSKey.self] = newValue } } }

extension View {
    /// Netflix-style: the poster zooms from where it sits to the detail page (iOS 18+), and shrinks back to the same place.
    @ViewBuilder func zoomSource(_ id: String, _ ns: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let ns { self.matchedTransitionSource(id: id, in: ns) } else { self }
    }
    @ViewBuilder func zoomDest(_ id: String, _ ns: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let ns { self.navigationTransition(.zoom(sourceID: id, in: ns)) } else { self }
    }
}

struct PosterCard: View {
    @EnvironmentObject var app: AppState
    @Environment(\.zoomNS) private var zns
    @Environment(\.zoomUID) private var zuid
    @AppStorage("showTitles") private var showTitles = false
    let meta: Meta
    var width: CGFloat? = nil
    var hideTitle = false
    /// false when a parent supplies its own (fuller) long-press menu
    var menu = true
    var body: some View {
        let w = width ?? 100 * app.posterScale
        VStack(alignment: .leading, spacing: 5) {
            CachedImage(url: meta.poster, maxPixel: w * 3, fallback: meta.id.hasPrefix("tt") ? "https://images.metahub.space/poster/medium/\(meta.imdbID)/img" : nil) {
                ZStack { Theme.surface; Text(meta.name).font(.caption2).foregroundColor(Theme.text).padding(4) }
            }
            .frame(width: w, height: w * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.2), lineWidth: 1))   // Glass edge
            .zoomSource(zuid ?? meta.id, zns)
            if showTitles && !hideTitle { Text(meta.name).font(.footnote).foregroundColor(Theme.text.opacity(0.85)).lineLimit(1).frame(width: w, alignment: .leading) }
        }
        .contextMenu(menuItems: { if menu {
            Button { app.toggleWatchlist(meta) } label: { Label(app.inWatchlist(meta) ? app.t("removeFromList") : app.t("addToList"), systemImage: app.inWatchlist(meta) ? "minus.circle" : "plus.circle") }
            if !app.isWatched(meta) { Button { app.markWatched(meta) } label: { Label(app.t("markWatched"), systemImage: "checkmark.circle") } }
            Button(role: .destructive) { app.hide(meta) } label: { Label(app.t("hideTitle"), systemImage: "eye.slash") }
        } })
    }
}

/// Title logo image. Tries, in order: the catalog's own logo (Cinesense), TMDB logos (profile language, English, none),
/// metahub, any addon logo; only when none of them loads does it fall back to the plain text title.
/// iPad detail: where the logo's blur ellipse sits, in the coordinate space "dtop" (the art + info block).
struct LogoPatchKey: PreferenceKey {
    static var defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) { value = nextValue() ?? value }
}

struct LogoView: View {
    @EnvironmentObject var app: AppState
    let meta: Meta
    var maxWidth: CGFloat = 260
    var maxHeight: CGFloat = 90
    var font: Font = .system(size: 30, weight: .heavy)
    var alignment: Alignment = .leading
    /// brightness of the picture behind the logo (iPad detail): when the logo's own brightness is close to it, the logo is drawn white
    var bgLum: CGFloat? = nil
    /// iPad detail: the logo fills its box (small ones are enlarged) and the picture behind it is blurred in a soft ellipse that follows the logo's size (only once the logo has loaded)
    var fit: Bool = true
    var blurPatch: Bool = false
    /// detail page: told the localized name to print under the logo (nil = nothing), see `subtitle(...)`
    var onSub: ((String?) -> Void)? = nil
    @State private var img: UIImage?
    @State private var logoRgb: RGB?
    @State private var dark = false
    @State private var failed = false

    private var isImdb: Bool { meta.id.hasPrefix("tt") }
    /// brightness difference between the logo and the picture behind the text
    private var contrast: CGFloat? { if let b = bgLum, let l = logoRgb { return abs((0.299 * l.r + 0.587 * l.g + 0.114 * l.b) - b) }; return nil }
    private var halo: Bool { !blurPatch && (contrast ?? 1) < 0.45 }   // a coloured logo keeps its colours (never turns white); a dark halo helps it stand out

    var body: some View {
        Group {
            if let img {
                Group { if dark && !((bgLum ?? 0) >= 0.35) { Image(uiImage: img).renderingMode(.template).resizable().scaledToFit().foregroundColor(.white) } else { Image(uiImage: img).resizable().scaledToFit() } }
                    .frame(width: fit ? fitSize(img).width : nil, height: fit ? fitSize(img).height : nil)
                    .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: alignment)
                    .background {
                        if blurPatch {
                            let s = fitSize(img)
                            // Same shape as Android's patch (Detail.kt): ellipse 1.6w+40 x 1.7h+100 around the logo, centred 0.05h+30 below its middle.
                            // Not drawn here: the logo only reports where the ellipse is; WideDetailArt blurs the PICTURE itself inside it (no material, so no grey tint, like Android).
                            GeometryReader { g in
                                let f = g.frame(in: .named("dtop"))
                                let W = s.width * 1.6 + 40, H = s.height * 1.7 + 100
                                Color.clear.preference(key: LogoPatchKey.self, value: CGRect(x: f.midX - W / 2, y: f.midY + s.height * 0.05 + 30 - H / 2, width: W, height: H))
                            }
                        }
                    }
                    .shadow(color: .black.opacity(0.45), radius: 4)
                    .shadow(color: .black.opacity(halo ? 0.9 : 0), radius: 7)
                    .shadow(color: .black.opacity(halo ? 0.9 : 0), radius: 7)
                    .shadow(color: .black.opacity(halo ? 0.9 : 0), radius: 7)
                    .shadow(color: .black.opacity(halo ? 0.9 : 0), radius: 7)
            } else if failed {
                Text(meta.name).font(font).foregroundColor(.white).multilineTextAlignment(alignment == .center ? .center : .leading).shadow(radius: 4)
            } else { Color.clear.frame(width: 10, height: maxHeight) }
        }
        .task(id: meta.id + app.lang + (meta.logo ?? "")) { await load() }
    }

    /// the size the logo is drawn at when it fills its box
    private func fitSize(_ i: UIImage) -> CGSize {
        let asp = max(0.01, i.size.width / max(1, i.size.height)); let w = (maxWidth / asp <= maxHeight) ? maxWidth : maxHeight * asp
        return CGSize(width: w, height: w / asp)
    }

    private func firstLoadable(_ urls: [String]) async -> String? {
        for u in urls { if await LogoTone.image(u) != nil { return u } }
        return nil
    }

    /// Cane 31/12: a logo that is not in the profile language gets the localized name in small text under it. Nothing when the profile is English,
    /// when the logo's language is unknown ("?"), or when the name equals the title's original / English name.
    private func subtitle(iso: String?, unknown: Bool, names: [String]) -> String? {
        func plain(_ x: String) -> String { String(x.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().replacingOccurrences(of: "đ", with: "d").filter { $0.isASCII && ($0.isLetter || $0.isNumber) }) }
        guard app.lang != "en", !unknown, iso != app.lang, !meta.name.isEmpty else { return nil }
        let n = plain(meta.name); guard !n.isEmpty, !names.contains(where: { plain($0) == n }) else { return nil }
        return meta.name
    }

    private func load() async {
        let given = (meta.logo?.isEmpty == false) ? meta.logo : nil
        var found: String?
        let memo = "\(meta.id)|\(app.lang)"
        var iso: String? = nil, unknown = true   // language of the logo that is shown
        var tl: (logos: [(url: String, iso: String?)], names: [String])? = nil
        if onSub != nil, !Config.tmdbKey.isEmpty, isImdb { tl = await TmdbDetail.logoSet(imdb: meta.imdbID, series: meta.type == "series", lang: app.lang) }
        // a Cinesense logo is the same TMDB file in another size (w300/w780/original): match by file name, not by whole URL
        func tail(_ u: String) -> String { (u.split(separator: "?").first.map(String.init) ?? u).components(separatedBy: "/").last ?? u }
        func setIso(_ u: String) { if let h = tl?.logos.first(where: { $0.url == u || (u.contains("image.tmdb.org") && tail($0.url) == tail(u)) }) { iso = h.iso; unknown = false } else if u.contains("images.metahub.space") { iso = "en"; unknown = false } else { unknown = true } }
        if let r = LogoTone.resolved(memo) {   // worked last time: straight to it
            found = await firstLoadable([r])
            if found != nil { if let m = LogoTone.resolved(memo + "|iso") { unknown = m == "?"; iso = (m == "?" || m.isEmpty) ? nil : m } else { setIso(r) } }
        }
        if found == nil, meta.fromCinesense, let g = given { found = await firstLoadable([g]); if let f = found { setIso(f) } }
        if found == nil, !Config.tmdbKey.isEmpty, isImdb {
            var urls = tl?.logos.map { $0.url }
            if urls == nil { urls = await TmdbDetail.logos(imdb: meta.imdbID, series: meta.type == "series", lang: app.lang) }
            let cands = Array((urls ?? []).prefix(6))
            // first logo that loads and is readable on the dark fade wins; a dark one is kept as the fallback
            var darkOne: String?
            for c in cands {
                guard await LogoTone.image(c) != nil else { continue }
                if await LogoTone.isDark(c) { if darkOne == nil { darkOne = c } } else { found = c; break }
            }
            if found == nil { found = darkOne }
            if let f = found { setIso(f) }
        }
        if found == nil, isImdb { found = await firstLoadable(["https://images.metahub.space/logo/medium/\(meta.imdbID)/img"]); if found != nil { iso = "en"; unknown = false } }
        if found == nil, let g = given { found = await firstLoadable([g]); if let f = found { setIso(f) } }
        guard let u = found, let i = await LogoTone.image(u) else { img = nil; failed = true; onSub?(nil); return }
        LogoTone.remember(memo, u); LogoTone.remember(memo + "|iso", unknown ? "?" : (iso ?? ""))
        dark = await LogoTone.isDark(u)
        logoRgb = ArtLumCalc.logo(i)
        img = i; failed = false
        onSub?(subtitle(iso: iso, unknown: unknown, names: tl?.names ?? []))
    }
}
