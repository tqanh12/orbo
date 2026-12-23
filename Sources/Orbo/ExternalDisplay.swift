import SwiftUI
import UIKit

// MARK: - External display (USB-C / HDMI): the TV shows only the picture + subtitles, the phone keeps the controls.
//
// A wired display arrives as a scene (role UIWindowSceneSessionRoleExternalDisplayNonInteractive). Info.plist declares that
// role (project.yml) and AppDelegate hands it to ExternalDisplaySceneDelegate. iOS 27 additionally needs a scene accessory
// registered from an on-screen view controller (ExternalDisplayRegistrar), otherwise the phone is simply mirrored.

extension Notification.Name {
    static let orboExternalDisplayChanged = Notification.Name("OrboExternalDisplayChanged")
}

@MainActor
final class ExternalDisplayHub {
    static let shared = ExternalDisplayHub()
    private(set) var window: UIWindow?
    var hostView: UIView? { window?.rootViewController?.view }
    private init() {}

    func attach(_ w: UIWindow) {
        window = w
        NotificationCenter.default.post(name: .orboExternalDisplayChanged, object: nil)
    }
    func detach(_ w: UIWindow) {
        guard window === w else { return }
        window = nil
        NotificationCenter.default.post(name: .orboExternalDisplayChanged, object: nil)
    }
    func layoutChanged() { NotificationCenter.default.post(name: .orboExternalDisplayChanged, object: nil) }

    /// Subtitle layer drawn above the video on the TV (nil removes it).
    func setOverlay(_ root: AnyView?) { (window?.rootViewController as? ExternalDisplayViewController)?.setOverlay(root) }
}

final class ExternalDisplaySceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: windowScene)
        w.rootViewController = ExternalDisplayViewController()
        w.backgroundColor = .black
        w.isHidden = false
        window = w
        MainActor.assumeIsolated { ExternalDisplayHub.shared.attach(w) }
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        if let w = window { MainActor.assumeIsolated { ExternalDisplayHub.shared.detach(w) } }
        window = nil
    }
}

/// Black full-screen view on the TV; the player puts its video layer in it.
final class ExternalDisplayViewController: UIViewController {
    private var overlay: UIHostingController<AnyView>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        MainActor.assumeIsolated { ExternalDisplayHub.shared.layoutChanged() }
    }

    func setOverlay(_ root: AnyView?) {
        guard let root else {
            overlay?.willMove(toParent: nil); overlay?.view.removeFromSuperview(); overlay?.removeFromParent(); overlay = nil
            return
        }
        if let o = overlay { o.rootView = root; return }
        let o = UIHostingController(rootView: root)
        o.view.backgroundColor = .clear
        o.view.frame = view.bounds
        o.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addChild(o); view.addSubview(o.view); o.didMove(toParent: self)
        overlay = o
    }
}

/// Subtitles on the TV: the phone's cue layout (dual language, size, position, style) scaled to the TV's width.
struct ExternalSubsView: View {
    @ObservedObject var model: PlayerModel
    var body: some View {
        GeometryReader { g in
            let design = max(UIScreen.main.bounds.width, UIScreen.main.bounds.height)
            let s = g.size.width / design
            SubtitleLayer(model: model)
                .frame(width: design, height: g.size.height / s)
                .scaleEffect(s, anchor: .topLeading)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Phone side while the picture is on the TV (sits under the controls).
struct ExternalDisplayPlaceholder: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                Image(systemName: "tv").font(.system(size: 44)).foregroundColor(.white.opacity(0.45))
                Text(app.tr("Đang phát trên màn hình ngoài", "Playing on external display")).font(.system(size: 15, weight: .medium)).foregroundColor(.white.opacity(0.55))
            }
        }.allowsHitTesting(false)
    }
}

/// Invisible view controller inside the player. iOS 27 only delivers the external scene while an on-screen view controller holds
/// a scene-accessory registration, so it registers in viewDidAppear (not viewDidLoad) and keeps a strong reference.
struct ExternalDisplayRegistrar: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> RegistrarController { RegistrarController() }
    func updateUIViewController(_ vc: RegistrarController, context: Context) {}

    final class RegistrarController: UIViewController {
        private var disable: (() -> Void)?
        private var registered = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard !registered else { return }
            if #available(iOS 27.0, *) {
                let config = UISceneConfiguration(name: "External Display", sessionRole: .windowExternalDisplayNonInteractive)
                config.delegateClass = ExternalDisplaySceneDelegate.self
                let reg = registerSceneAccessory(UISceneAccessory.externalNonInteractive(sceneConfiguration: config))
                reg.isEnabled = true   // always on: isAvailable stays false until a display is plugged in
                registered = true
                disable = { reg.isEnabled = false }
            }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            disable?(); disable = nil; registered = false
        }
    }
}

/// The cue views the player draws over the video (primary + secondary, APP_SPEC 6.3). Shared by the phone and the TV.
struct SubtitleLayer: View {
    @ObservedObject var model: PlayerModel
    @AppStorage("subSize") private var subSize = 20.0
    @AppStorage("subPos") private var subPos = 0.05
    @AppStorage("sub2_pos") private var sub2Pos = "below"
    @AppStorage("sub2_size") private var sub2Size = 18.0

    var body: some View {
        ZStack {
            if sub2Pos == "top", let s = model.text(model.secondaryCues) {
                VStack { StyledCue(text: s, size: sub2Size, secondary: true).padding(.top, 24); Spacer() }.padding(.horizontal, 60).allowsHitTesting(false)
            }
            VStack(spacing: 4) {
                Spacer()
                if model.mpvDraws { EmptyView() }
                else if model.primaryIsEmbedded { if let e = model.clean(model.embeddedText), !e.isEmpty { StyledCue(text: e, size: subSize) } }
                else if let p = model.text(model.primaryCues) { StyledCue(text: p, size: subSize) }
                if sub2Pos != "top", let s = model.text(model.secondaryCues) { StyledCue(text: s, size: sub2Size, secondary: true) }
            }
            // fixed: the cue never jumps up when the controls show (APP_SPEC 6.3)
            .padding(.bottom, 12 + subPos * (min(UIScreen.main.bounds.width, UIScreen.main.bounds.height) - 120)).padding(.horizontal, 60).allowsHitTesting(false)
        }
    }
}
