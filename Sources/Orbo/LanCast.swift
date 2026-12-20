import SwiftUI
import Network
import CryptoKit
import AVKit
import GoogleCast

/// "Cast to Orbo TV" over the Wi-Fi (APP_SPEC 16.7), no server involved: the Orbo TV app advertises `_orbo._tcp`
/// with a tiny HTTP server; the phone browses only while the cast list is open and sends commands straight to the TV.
/// TXT `a` = account tag, so only TVs of this account show. Protocol: see android Lan.kt (POST /play, /cmd, /stop, GET /state).
@MainActor
final class OrboLan: ObservableObject {
    static let shared = OrboLan()
    struct Tv: Identifiable, Equatable { let name: String; let endpoint: NWEndpoint; var id: String { name } }
    @Published var tvs: [Tv] = []
    /// The TV this phone casts to (like a Cast session): the player sends what it plays here.
    @Published var target: Tv?
    @Published var playing = false
    /// The open player sets this: picking a TV while it is open sends the current video.
    var onSelected: (() -> Void)?
    private var browser: NWBrowser?
    /// Set by the cast list / player (account email for the tag, language for messages).
    weak var app: AppState?
    private func tr(_ vi: String, _ en: String) -> String { app?.tr(vi, en) ?? en }

    static func tag(_ email: String?) -> String {
        guard let e = email?.trimmingCharacters(in: .whitespaces).lowercased(), !e.isEmpty else { return "" }
        return SHA256.hash(data: Data(("orbo-tv:" + e).utf8)).map { String(format: "%02x", $0) }.joined().prefix(16).description
    }
    var myTag: String { Self.tag(app?.email) }

    func startDiscovery() {
        guard browser == nil else { return }
        tvs = []
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: "_orbo._tcp", domain: nil), using: .tcp)
        let mine = myTag
        b.browseResultsChangedHandler = { results, _ in
            var found: [Tv] = []
            for r in results {
                guard case let .bonjour(txt) = r.metadata, txt["a"] == mine, !mine.isEmpty else { continue }
                var name = txt["n"] ?? ""
                if name.isEmpty, case let .service(n, _, _, _) = r.endpoint { name = n }
                found.append(Tv(name: name, endpoint: r.endpoint))
            }
            Task { @MainActor in OrboLan.shared.tvs = found }
        }
        b.start(queue: .main)
        browser = b
    }
    func stopDiscovery() { browser?.cancel(); browser = nil }

    /// One HTTP/1.0 request over a raw TCP connection (LAN only).
    func call(_ tv: Tv, _ method: String, _ path: String, body: [String: Any] = [:], timeout: Double = 6) async -> (Int, [String: Any]?) {
        var b = body; b["a"] = myTag
        let data = (try? JSONSerialization.data(withJSONObject: b)) ?? Data()
        var req = Data("\(method) \(path) HTTP/1.0\r\nHost: orbo\r\nContent-Type: application/json\r\nContent-Length: \(data.count)\r\n\r\n".utf8)
        req.append(data)
        let conn = NWConnection(to: tv.endpoint, using: .tcp)
        return await withCheckedContinuation { (cont: CheckedContinuation<(Int, [String: Any]?), Never>) in
            let lock = NSLock(); var done = false
            func finish(_ r: (Int, [String: Any]?)) { lock.lock(); defer { lock.unlock() }; if done { return }; done = true; conn.cancel(); cont.resume(returning: r) }
            var buf = Data()
            func read() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { d, _, complete, err in
                    if let d { buf.append(d) }
                    if complete || err != nil {
                        let s = String(decoding: buf, as: UTF8.self)
                        let code = Int(s.split(separator: "\r\n").first?.split(separator: " ").dropFirst().first ?? "") ?? 0
                        let json = s.range(of: "\r\n\r\n").flatMap { try? JSONSerialization.jsonObject(with: Data(s[$0.upperBound...].utf8)) as? [String: Any] }
                        finish((code, json))
                    } else { read() }
                }
            }
            conn.stateUpdateHandler = { st in
                switch st {
                case .ready: conn.send(content: req, completion: .contentProcessed { e in if e != nil { finish((0, nil)) } else { read() } })
                case .failed, .cancelled: finish((0, nil))
                default: break
                }
            }
            conn.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish((0, nil)) }
        }
    }

    /// Hand the video to the TV. nil = it plays there, else a message for the phone.
    func play(_ tv: Tv, meta: Meta, videoID: String, title: String, url: URL?, position: Double, duration: Double) async -> String? {
        let item: [String: Any] = ["id": meta.imdbID, "type": meta.type, "name": meta.name, "poster": meta.poster ?? NSNull(), "videoID": videoID,
                                   "title": title, "url": url?.absoluteString ?? NSNull(), "position": position, "duration": duration]
        let (c, o) = await call(tv, "POST", "/play", body: ["item": item], timeout: 8)
        if c == 200 { playing = true; return nil }
        switch c {
        case 409: return tr("Mở app Orbo trên TV rồi thử lại.", "Open the Orbo app on the TV, then try again.")
        case 403: return tr("TV này đăng nhập tài khoản Orbo khác.", "That TV is signed in to another Orbo account.")
        default: return (o?["error"] as? String) ?? tr("Không kết nối được TV", "Could not reach the TV")
        }
    }
    func toggle() async { if let t = target { _ = await call(t, "POST", "/cmd", body: ["do": "toggle"]) }; await refresh() }
    func seek(by s: Double) async { if let t = target { _ = await call(t, "POST", "/cmd", body: ["do": "seek", "by": s]) } }
    func refresh() async { guard let t = target else { return }; let (c, o) = await call(t, "GET", "/state"); if c == 200, let o { playing = o["playing"] as? Bool ?? false } }
    /// Ends playback on the TV; returns where it stopped.
    func stop() async -> Double {
        guard let t = target else { return 0 }
        target = nil; playing = false
        let (_, o) = await call(t, "POST", "/stop")
        return (o?["position"] as? Double) ?? Double(o?["position"] as? Int ?? 0)
    }
}

/// Either kind of TV session: Orbo TV over the Wi-Fi or a Google Cast session.
@MainActor
enum CastHub {
    static var active: Bool { OrboLan.shared.target != nil || CastBridge.shared.device != nil }
    static var device: String? { OrboLan.shared.target?.name ?? CastBridge.shared.device }
    static var playing: Bool { OrboLan.shared.target != nil ? OrboLan.shared.playing : CastBridge.shared.playing }
    static func toggle() { if OrboLan.shared.target != nil { Task { await OrboLan.shared.toggle() } } else { CastBridge.shared.togglePause() } }
    static func seek(by s: Double) { if OrboLan.shared.target != nil { Task { await OrboLan.shared.seek(by: s) } } else { CastBridge.shared.seek(by: s) } }
    static func disconnect() { if OrboLan.shared.target != nil { Task { _ = await OrboLan.shared.stop() } } else { CastBridge.shared.stop() } }
}

/// Chromecasts on the Wi-Fi while the cast list is open (discovery is not running otherwise).
@MainActor
final class CastDevices: NSObject, ObservableObject, GCKDiscoveryManagerListener {
    static let shared = CastDevices()
    @Published var devices: [GCKDevice] = []
    private var listening = false
    func start() {
        let m = GCKCastContext.sharedInstance().discoveryManager
        if !listening { m.add(self); listening = true }
        m.startDiscovery(); sync()
    }
    func stop() { GCKCastContext.sharedInstance().discoveryManager.stopDiscovery() }
    private func sync() {
        let m = GCKCastContext.sharedInstance().discoveryManager
        devices = (0..<m.deviceCount).map { m.device(at: $0) }
    }
    nonisolated func didUpdateDeviceList() { Task { @MainActor in sync() } }
    func connect(_ d: GCKDevice) { GCKCastContext.sharedInstance().sessionManager.startSession(with: d) }
}

/// The one cast list: Orbo TVs (open Orbo and play with the TV's own player), Chromecasts / Google TVs, then AirPlay.
struct CastSheet: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var lan = OrboLan.shared
    @ObservedObject var cc = CastDevices.shared
    @ObservedObject var bridge = CastBridge.shared
    /// Orbo's own player (MKV) cannot AirPlay video: the AirPlay row then explains screen mirroring.
    var mirrorOnly = false
    var allowCast = true
    let close: () -> Void
    @State private var mirrorHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(app.tr("Truyền tới TV", "Cast to TV")).font(.title3.bold()).foregroundColor(.white).padding(.bottom, 10)
            if CastHub.active {
                Text(app.tr("Đang kết nối: ", "Connected: ") + (CastHub.device ?? "TV")).foregroundColor(Theme.text)
                Button { CastHub.disconnect(); close() } label: {
                    Text(app.tr("Ngắt kết nối", "Disconnect")).font(.callout.weight(.semibold)).foregroundColor(.white)
                        .padding(.horizontal, 20).padding(.vertical, 10).background(Color.white.opacity(0.15), in: Capsule())
                }.padding(.top, 8)
            } else {
                if allowCast {
                    ForEach(lan.tvs) { tv in
                        row(tv.name, app.tr("App Orbo · phát bằng player của TV", "Orbo app · plays with the TV's own player")) {
                            if bridge.connected { bridge.stop() }
                            lan.target = tv; close(); lan.onSelected?()
                        }
                    }
                    ForEach(cc.devices, id: \.deviceID) { d in
                        row(d.friendlyName ?? "Chromecast", "Chromecast") { cc.connect(d); close() }
                    }
                    if lan.tvs.isEmpty && cc.devices.isEmpty {
                        HStack(spacing: 10) { ProgressView().tint(.white); Text(app.tr("Đang tìm TV trong cùng mạng Wi-Fi…", "Looking for TVs on this Wi-Fi…")).foregroundColor(Theme.text.opacity(0.75)) }
                            .padding(.vertical, 8)
                    }
                }
                // AirPlay: Apple's own picker
                ZStack {
                    rowLabel("AirPlay", mirrorOnly ? app.tr("Phản chiếu màn hình", "Screen Mirroring") : "Apple TV", icon: "airplayvideo")
                    if mirrorOnly { Color.clear.contentShape(Rectangle()).onTapGesture { mirrorHint = true } }
                    else { AirPlayButton().opacity(0.02) }
                }.frame(height: 56)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.deep.ignoresSafeArea())
        .presentationDetents([.medium])
        .onAppear { lan.app = app; if allowCast { lan.startDiscovery(); cc.start() } }
        .onDisappear { lan.stopDiscovery(); cc.stop() }
        .alert(app.t("mirrorTitle"), isPresented: $mirrorHint) { Button("OK", role: .cancel) {} } message: { Text(app.t("mirrorHint")) }
    }

    private func rowLabel(_ name: String, _ sub: String, icon: String = "tv") -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 20)).foregroundColor(.white).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) { Text(name).foregroundColor(.white); Text(sub).font(.caption).foregroundColor(Theme.text.opacity(0.6)) }
            Spacer()
        }.padding(.vertical, 10).contentShape(Rectangle())
    }
    private func row(_ name: String, _ sub: String, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) { rowLabel(name, sub) }.buttonStyle(.plain)
    }
}

/// Netflix-style cast button for the top-right corner (detail page).
struct CastCornerButton: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var lan = OrboLan.shared
    @ObservedObject var bridge = CastBridge.shared
    @State private var open = false
    var size: CGFloat = 34
    var body: some View {
        Button { open = true } label: {
            CastGlyph(on: CastHub.active).frame(width: size * 0.53, height: size * 0.44).cornerCircle(size)
        }
        .sheet(isPresented: $open) { CastSheet { open = false }.environmentObject(app) }
    }
}

extension View {
    /// One round frame for the corner buttons over artwork (back, cast, close): system Liquid Glass on iOS 26, a dark disc before that.
    @ViewBuilder func cornerCircle(_ d: CGFloat) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.frame(width: d, height: d).contentShape(Circle()).glassEffect(.regular.interactive(), in: Circle())
        } else {
            self.frame(width: d, height: d).background(.black.opacity(0.55), in: Circle())
        }
        #else
        self.frame(width: d, height: d).background(.black.opacity(0.55), in: Circle())
        #endif
    }
}

/// Swipe-from-edge back keeps working on pages that hide the navigation bar (iOS 16/17; iOS 18+ uses the zoom transition's own gestures).
extension UINavigationController: UIGestureRecognizerDelegate {
    open override func viewDidLoad() {
        super.viewDidLoad()
        if #unavailable(iOS 18.0) { interactivePopGestureRecognizer?.delegate = self }
    }
    public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { viewControllers.count > 1 }
}

/// The usual cast icon (screen + waves from the bottom-left corner); filled screen while connected.
struct CastGlyph: View {
    var on = false
    var body: some View {
        Canvas { c, size in
            let w = size.width, h = size.height, lw = max(1.6, w * 0.1)
            var screen = Path()
            screen.move(to: CGPoint(x: lw / 2, y: h * 0.32))
            screen.addLine(to: CGPoint(x: lw / 2, y: lw / 2 + 1.5)); screen.addQuadCurve(to: CGPoint(x: lw / 2 + 1.5, y: lw / 2), control: CGPoint(x: lw / 2, y: lw / 2))
            screen.addLine(to: CGPoint(x: w - lw / 2 - 1.5, y: lw / 2)); screen.addQuadCurve(to: CGPoint(x: w - lw / 2, y: lw / 2 + 1.5), control: CGPoint(x: w - lw / 2, y: lw / 2))
            screen.addLine(to: CGPoint(x: w - lw / 2, y: h - lw / 2 - 1.5)); screen.addQuadCurve(to: CGPoint(x: w - lw / 2 - 1.5, y: h - lw / 2), control: CGPoint(x: w - lw / 2, y: h - lw / 2))
            screen.addLine(to: CGPoint(x: w * 0.42, y: h - lw / 2))
            c.stroke(screen, with: .color(.white), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
            if on { c.fill(Path(CGRect(x: w * 0.3, y: h * 0.28, width: w * 0.52, height: h * 0.44)), with: .color(.white)) }
            let o = CGPoint(x: 0, y: h)
            for r in [h * 0.62, h * 0.36] {
                var a = Path(); a.addArc(center: o, radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
                c.stroke(a, with: .color(.white), style: StrokeStyle(lineWidth: lw, lineCap: .round))
            }
            c.fill(Path(ellipseIn: CGRect(x: -lw * 0.2, y: h - lw * 1.4, width: lw * 1.4, height: lw * 1.4)), with: .color(.white))
        }
    }
}
