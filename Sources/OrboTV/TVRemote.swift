import SwiftUI
import UIKit
import GameController

// The remote on the main screen (menu, Home, Series, Films, My List, Search).
//
// Like the Samsung / LG app (`tv-common/src/focus.ts`) the app itself knows which item is selected (`TVNav`), and draws it. The tvOS focus engine
// has exactly ONE thing to focus here: `TVRemoteView`, a tiny view that receives the keys. It can therefore never pick another poster, scroll a list
// by itself or fight with our scrolling (the cause of every "Home jumps" bug up to build 88). Never add a Button / .focusable to these pages.
// Title pages, Settings, sign-in and the player keep the normal tvOS focus: while they are open this view cannot be focused.

/// `back` is not read here: SwiftUI's `onExitCommand` takes the Back button before any view sees it, so the page around the catcher passes it on.
enum TVKey { case up, down, left, right, ok, back, play }

/// What the remote did, for a failed simulator test (it prints the last lines). Nothing outside such a test.
func tvTrace(_ s: @autoclosure () -> String) {
    #if DEBUG
    guard TVTest.on else { return }
    let line = String(format: "%.3f ", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000)) + s() + "\n"
    let path = "/tmp/orbo-trace.txt"
    if let f = FileHandle(forWritingAtPath: path) { f.seekToEndOfFile(); f.write(Data(line.utf8)); try? f.close() } else { try? line.write(toFile: path, atomically: false, encoding: .utf8) }
    #endif
}

/// Gives the tvOS focus to `v`. Set in the same update that shows the view, it is often dropped, so it is asked for again until it is there.
@MainActor func tvFocus<T: Hashable>(_ focus: FocusState<T?>.Binding, _ v: T) {
    Task { @MainActor in
        for i in 0..<8 {
            tvTrace("focus \(i): want \(v), is \(String(describing: focus.wrappedValue))")
            if i > 0, focus.wrappedValue == v || (i > 2 && focus.wrappedValue != nil) { return }   // it is there, or the remote has moved on
            focus.wrappedValue = v
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}

struct TVRemoteCatcher: UIViewRepresentable {
    let active: Bool
    let onKey: (TVKey, Bool) -> Void
    var onRelease: (TVKey) -> Void = { _ in }
    /// Set: a sideways swipe is not turned into steps but handed on as it is (the player seeks with it).
    var onSwipe: ((TVSwipeMove) -> Void)? = nil
    /// What is selected, for VoiceOver (and the simulator test).
    let spoken: () -> String
    let place: () -> String
    func makeUIView(context: Context) -> TVRemoteView { TVRemoteView() }
    func updateUIView(_ v: TVRemoteView, context: Context) {
        v.onKey = onKey; v.onRelease = onRelease; v.onSwipe = onSwipe; v.spoken = spoken; v.place = place
        v.active = active
    }
    static func dismantleUIView(_ v: TVRemoteView, coordinator: ()) { v.active = false }
}
/// `dx` points since the last call (the pad is about 1900 wide), `speed` points a second.
enum TVSwipeMove { case began, moved(dx: CGFloat, speed: CGFloat), ended(speed: CGFloat) }

final class TVRemoteView: UIView {
    var onKey: (TVKey, Bool) -> Void = { _, _ in }
    var active = false {
        didSet {
            guard active != oldValue else { return }
            tvTrace("catcher active \(active)")
            isHidden = !active; isAccessibilityElement = active
            if active { claim() } else { release() }
        }
    }
    var onRelease: (TVKey) -> Void = { _ in }
    var onSwipe: ((TVSwipeMove) -> Void)?
    var spoken: () -> String = { "" }, place: () -> String = { "" }
    override var accessibilityLabel: String? { get { spoken() } set {} }
    override var accessibilityValue: String? { get { place() } set {} }
    private var holding: UIPress.PressType?
    private var repeatTask: Task<Void, Never>?
    private var glide: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    /// Steps already sent for the swipe in progress, and its direction (a swipe never turns a corner).
    private var sent = 0
    private var lastX: CGFloat = 0
    private var horizontal: Bool?
    /// How far the finger must go before it is a swipe: more after a click in the same touch, whose slip is none.
    private var slack = TVRemoteView.light
    private static let light: CGFloat = 80, afterClick: CGFloat = 170
    private var pressing = 0
    private var pan: UIPanGestureRecognizer!

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        accessibilityIdentifier = "orbo.focus"
        accessibilityTraits = .button
        pan = UIPanGestureRecognizer(target: self, action: #selector(swiped(_:)))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        addGestureRecognizer(pan)
        let nc = NotificationCenter.default
        // The system may drop the focus (alert, app switch, a covering page going away): there is only this view to give it back to.
        observers.append(nc.addObserver(forName: UIFocusSystem.didUpdateNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { guard let self, self.active, !self.isFocused else { return }; self.claim() }
        })
        observers.append(nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.claim() })
        observers.append(nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.release() })
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    override var canBecomeFocused: Bool { active }
    override func didMoveToWindow() { super.didMoveToWindow(); claim() }

    /// Asks for the focus until it is here: a request made while tvOS is still handling a move from a SwiftUI button can be dropped.
    private func claim() {
        claiming?.cancel()
        claiming = Task { [weak self] in
            for _ in 0..<15 {
                guard !Task.isCancelled, let self, self.active, self.window != nil, !self.isFocused else { return }
                if let fs = UIFocusSystem.focusSystem(for: self) { fs.requestFocusUpdate(to: self); fs.updateFocusIfNeeded() }
                tvTrace("claim -> \(self.isFocused)")
                if self.isFocused { return }
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
    }
    private var claiming: Task<Void, Never>?
    /// The remote is with a `TVRemoteView`, whatever SwiftUI's own focus state still says.
    static var hasFocus: Bool {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.contains { UIFocusSystem.focusSystem(for: $0)?.focusedItem is TVRemoteView }
    }
    private func release() { claiming?.cancel(); claiming = nil; repeatTask?.cancel(); repeatTask = nil; holding = nil; glide?.cancel(); glide = nil; if horizontal == true, sent != 0 { onSwipe?(.ended(speed: 0)) }; sent = 0; horizontal = nil; pressing = 0 }

    // MARK: buttons

    private static func key(_ t: UIPress.PressType) -> TVKey? {
        switch t {
        case .upArrow: return .up
        case .downArrow: return .down
        case .leftArrow: return .left
        case .rightArrow: return .right
        case .select: return .ok
        case .playPause: return .play
        default: return nil
        }
    }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var rest = presses
        for p in presses {
            tvTrace("press \(p.type.rawValue) active \(active)")
            if p.type == .menu { rest.remove(p); continue }
            guard active, let k = Self.key(p.type) else { continue }
            rest.remove(p)
            glide?.cancel(); pressing += 1; restart()
            onKey(k, false)
            switch k {
            case .up, .down, .left, .right: hold(p.type, k)
            default: break
            }
        }
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) { finish(presses) { super.pressesEnded($0, with: event) } }
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) { finish(presses) { super.pressesCancelled($0, with: event) } }
    private func finish(_ presses: Set<UIPress>, _ pass: (Set<UIPress>) -> Void) {
        if presses.contains(where: { $0.type == holding }) { repeatTask?.cancel(); repeatTask = nil; holding = nil }
        for p in presses { if let k = Self.key(p.type) { pressing = max(0, pressing - 1); restart(); onRelease(k) } }
        let rest = presses.filter { Self.key($0.type) == nil && $0.type != .menu }
        if !rest.isEmpty { pass(rest) }
    }
    /// A held arrow keeps going (0.4 s, then 9 steps a second).
    private func hold(_ t: UIPress.PressType, _ k: TVKey) {
        repeatTask?.cancel(); holding = t
        repeatTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            while !Task.isCancelled, let self, self.active, self.holding == t { self.onKey(k, true); try? await Task.sleep(nanoseconds: 110_000_000) }
        }
    }

    // MARK: touch pad

    /// A click ends the swipe that was going on; the thumb may stay down and start another one from here.
    private func restart() { if horizontal == true, sent != 0 { onSwipe?(.ended(speed: 0)) }; pan.setTranslation(.zero, in: window); sent = 0; horizontal = nil; slack = Self.afterClick }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { super.touchesBegan(touches, with: event); if pressing == 0 { slack = Self.light } }

    /// Pad distance for one step (the pad is about one screen wide), and the speed above which a swipe runs on.
    private static let stepX: CGFloat = 330, stepY: CGFloat = 300, fast: CGFloat = 3200

    @objc private func swiped(_ g: UIPanGestureRecognizer) {
        guard active else { return }
        let t = g.translation(in: window), v = g.velocity(in: window)
        switch g.state {
        case .began: glide?.cancel(); sent = 0; horizontal = nil
        case .changed:
            guard pressing == 0 else { return }
            if horizontal == nil, max(abs(t.x), abs(t.y)) > slack { horizontal = abs(t.x) > abs(t.y) }
            guard let h = horizontal else { return }
            if let onSwipe {
                if h { if sent == 0 { sent = 1; lastX = t.x; onSwipe(.began) } else { onSwipe(.moved(dx: t.x - lastX, speed: v.x)); lastX = t.x } }
                else if sent == 0, abs(t.y) > 200 { sent = 1; onKey(t.y < 0 ? .up : .down, false) }
                return
            }
            // the first step comes at half the distance, so a short flick already moves by one
            let d = h ? t.x / Self.stepX : t.y / Self.stepY
            let want = Int((abs(d) + 0.5).rounded(.down)) * (d < 0 ? -1 : 1)
            step(h, want - sent); sent = want
        case .ended:
            defer { horizontal = nil }
            if let onSwipe { if horizontal == true, sent != 0 { onSwipe(.ended(speed: v.x)) }; return }
            guard pressing == 0 else { return }
            let h = horizontal ?? (abs(t.x) > abs(t.y)), speed = h ? v.x : v.y
            if sent == 0 { if max(abs(t.x), abs(t.y)) > (slack == Self.light ? 40 : slack) { step(h, (h ? t.x : t.y) < 0 ? -1 : 1) }; return }
            // a hard swipe along a row runs on a few cards and slows down, like a tvOS list; rows go one by one
            let more = h ? min(6, Int(abs(speed) / Self.fast)) : 0
            guard more > 0, (speed < 0) == (sent < 0) else { return }
            let k: TVKey = speed < 0 ? .left : .right
            glide = Task { [weak self] in
                for i in 0..<more { try? await Task.sleep(nanoseconds: UInt64(70 + i * 35) * 1_000_000); guard !Task.isCancelled, let self, self.active else { return }; self.onKey(k, true) }
            }
        case .cancelled, .failed: if horizontal == true, sent != 0 { onSwipe?(.ended(speed: 0)) }; horizontal = nil
        default: break
        }
    }
    private func step(_ h: Bool, _ n: Int) {
        guard n != 0 else { return }
        let k: TVKey = h ? (n < 0 ? .left : .right) : (n < 0 ? .up : .down)
        for i in 0..<abs(n) { onKey(k, sent != 0 || i > 0) }   // only the first step of a swipe may leave the page for the menu
    }
}

/// Finger circling on the ring of the newer Siri Remote (2021 on): fine seeking, like in Apple's own player.
@MainActor final class TVWheel {
    /// Turned by this part of a full turn, clockwise positive.
    var onTurn: (Double) -> Void = { _ in }
    /// The finger is circling, so its sideways part is no swipe.
    private(set) var on = false
    private var last: Double?, sum = 0.0, seen: NSObjectProtocol?
    func start() {
        guard seen == nil else { return }
        hook()
        seen = NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.hook() } }
    }
    func stop() {
        if let s = seen { NotificationCenter.default.removeObserver(s) }; seen = nil; reset()
        for c in GCController.controllers() { c.microGamepad?.dpad.valueChangedHandler = nil; c.microGamepad?.reportsAbsoluteDpadValues = false }
    }
    private func hook() {
        for c in GCController.controllers() {
            guard let pad = c.microGamepad else { continue }
            pad.reportsAbsoluteDpadValues = true
            pad.dpad.valueChangedHandler = { [weak self] _, x, y in MainActor.assumeIsolated { self?.finger(Double(x), Double(y)) } }
        }
    }
    private func reset() { last = nil; sum = 0; on = false }
    private func finger(_ x: Double, _ y: Double) {
        let r = (x * x + y * y).squareRoot()
        if r < 0.05 { reset(); return }           // lifted
        guard r > (on ? 0.35 : 0.65) else { last = nil; if !on { sum = 0 }; return }
        let a = atan2(y, x)
        defer { last = a }
        guard let l = last else { return }
        var d = l - a; if d > .pi { d -= 2 * .pi } else if d < -.pi { d += 2 * .pi }
        guard abs(d) < 1.2 else { return }
        if on { onTurn(d / (2 * .pi)); return }
        sum = sum * d < 0 ? d : sum + d
        if abs(sum) > 0.6 { on = true }           // a tenth of a turn along the edge: no straight swipe does that
    }
}
