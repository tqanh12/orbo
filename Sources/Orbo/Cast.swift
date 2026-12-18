import SwiftUI
import GoogleCast

/// Google Cast: send what the player shows to a Chromecast or an Android TV / Google TV (built-in Chromecast), APP_SPEC 17.5.
/// Uses Google's Default Media Receiver (no receiver app of our own). The TV fetches the stream link itself, so the phone
/// can lock or leave the app. Subtitles: the chosen main subtitle goes along as WebVTT, converted by the web app's Cloudflare function (/api/vtt, not Vercel),
/// because Cast receivers only read WebVTT with CORS. Downloaded (offline) files cannot be cast.
@MainActor
final class CastBridge: NSObject, ObservableObject, GCKSessionManagerListener, GCKRemoteMediaClientListener {
    static let shared = CastBridge()
    /// Name of the connected TV, nil when not casting.
    @Published var device: String?
    @Published var playing = false
    /// The player asks for this when a session starts while it is open.
    var onConnected: (() -> Void)?

    static func setup() {
        let crit = GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID)
        let o = GCKCastOptions(discoveryCriteria: crit)
        o.physicalVolumeButtonsWillControlDeviceVolume = true
        o.stopReceiverApplicationWhenEndingSession = true
        GCKCastContext.setSharedInstanceWith(o)
        GCKCastContext.sharedInstance().sessionManager.add(shared)
        // no discovery here: the Wi-Fi is searched only while the cast list is open (CastDevices, LanCast.swift)
    }

    private var session: GCKCastSession? { GCKCastContext.sharedInstance().sessionManager.currentCastSession }
    var connected: Bool { session != nil }

    nonisolated func sessionManager(_ m: GCKSessionManager, didStart s: GCKCastSession) {
        Task { @MainActor in
            device = s.device.friendlyName
            s.remoteMediaClient?.add(self)
            onConnected?()
        }
    }
    nonisolated func sessionManager(_ m: GCKSessionManager, didResumeCastSession s: GCKCastSession) {
        Task { @MainActor in device = s.device.friendlyName; s.remoteMediaClient?.add(self) }
    }
    nonisolated func sessionManager(_ m: GCKSessionManager, didEnd s: GCKCastSession, withError error: Error?) {
        Task { @MainActor in device = nil; playing = false }
    }
    nonisolated func remoteMediaClient(_ c: GCKRemoteMediaClient, didUpdate st: GCKMediaStatus?) {
        let p = st?.playerState == .playing || st?.playerState == .buffering
        Task { @MainActor in playing = p }
    }

    /// Position on the TV (seconds), to continue on the phone after "Stop casting".
    var position: Double { session?.remoteMediaClient?.approximateStreamPosition() ?? 0 }

    static func contentType(_ url: URL, mkv: Bool) -> String {
        switch url.pathExtension.lowercased() {
        case "m3u8": return "application/x-mpegURL"
        case "mpd": return "application/dash+xml"
        case "webm": return "video/webm"
        case "mkv": return "video/x-matroska"
        case "mp4", "m4v", "mov": return "video/mp4"
        default: return mkv ? "video/x-matroska" : "video/mp4"
        }
    }

    func load(url: URL, title: String, subtitle: String?, poster: String?, start: Double, mkv: Bool, sub: SubItem?, subName: String?) {
        guard let client = session?.remoteMediaClient else { return }
        let md = GCKMediaMetadata(metadataType: subtitle == nil ? .movie : .tvShow)
        md.setString(title, forKey: kGCKMetadataKeyTitle)
        if let subtitle { md.setString(subtitle, forKey: kGCKMetadataKeySubtitle) }
        if let p = poster, let u = URL(string: p) { md.addImage(GCKImage(url: u, width: 342, height: 513)) }
        let b = GCKMediaInformationBuilder(contentURL: url)
        b.streamType = .buffered
        b.contentType = Self.contentType(url, mkv: mkv)
        b.metadata = md
        var active: [NSNumber]?
        if let sub, let enc = sub.url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=?+"))),
           let vtt = URL(string: "https://orbo-tv.pages.dev/api/vtt?u=" + enc + "&lang=" + sub.lang) {
            if let t = GCKMediaTrack(identifier: 1, contentIdentifier: vtt.absoluteString, contentType: "text/vtt", type: .text, textSubtype: .subtitles,
                                     name: subName ?? sub.lang, languageCode: sub.lang, customData: nil) {
                b.mediaTracks = [t]
                active = [1]
            }
            let style = GCKMediaTextTrackStyle.createDefault()
            style.backgroundColor = GCKColor(cssString: "#00000000"); style.edgeType = .outline; style.edgeColor = GCKColor(cssString: "#000000FF")
            b.textTrackStyle = style
        }
        let req = GCKMediaLoadRequestDataBuilder()
        req.mediaInformation = b.build()
        req.startTime = start
        req.autoplay = true
        req.activeTrackIDs = active
        client.loadMedia(with: req.build())
    }

    func togglePause() {
        guard let c = session?.remoteMediaClient else { return }
        if playing { c.pause() } else { c.play() }
    }
    func seek(by s: Double) {
        guard let c = session?.remoteMediaClient else { return }
        let o = GCKMediaSeekOptions(); o.interval = max(0, c.approximateStreamPosition() + s); c.seek(with: o)
    }
    func stop() { GCKCastContext.sharedInstance().sessionManager.endSessionAndStopCasting(true) }
}

/// Google's cast button: shows the device picker, turns blue while casting.
struct CastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> GCKUICastButton {
        let b = GCKUICastButton(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        b.tintColor = .white
        return b
    }
    func updateUIView(_ v: GCKUICastButton, context: Context) {}
}

/// Shown over the player while the video plays on the TV: title, device, play/pause, ±10 s, stop.
struct CastingOverlay: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var cast = CastBridge.shared
    @ObservedObject var lan = OrboLan.shared
    let title: String
    let poster: String?
    let onStop: () -> Void
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            AsyncImage(url: URL(string: poster ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                .ignoresSafeArea().blur(radius: 30).opacity(0.35)
            VStack(spacing: 22) {
                HStack { Spacer(); Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 20, weight: .semibold)).foregroundColor(.white).frame(width: 44, height: 44) } }
                Spacer()
                Image(systemName: "tv").font(.system(size: 44)).foregroundColor(Theme.brand)
                Text(title).font(.title2.bold()).foregroundColor(.white).multilineTextAlignment(.center)
                Text(String(format: app.tr("Đang phát trên %@", "Playing on %@"), CastHub.device ?? "TV")).font(.callout).foregroundColor(.white.opacity(0.75))
                HStack(spacing: 40) {
                    Button { CastHub.seek(by: -10) } label: { Image(systemName: "gobackward.10").font(.system(size: 30)) }
                    Button { CastHub.toggle() } label: { Image(systemName: CastHub.playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 64)) }
                    Button { CastHub.seek(by: 10) } label: { Image(systemName: "goforward.10").font(.system(size: 30)) }
                }.foregroundColor(.white)
                Button(action: onStop) {
                    Text(app.tr("Dừng truyền, xem tiếp trên máy này", "Stop casting, continue here")).font(.callout.weight(.semibold)).foregroundColor(.white)
                        .padding(.horizontal, 20).padding(.vertical, 12).background(Color.white.opacity(0.15), in: Capsule())
                }
                Spacer()
            }.padding(24)
        }
    }
}
