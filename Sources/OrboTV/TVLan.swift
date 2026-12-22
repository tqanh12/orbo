import SwiftUI
import Network
import CryptoKit
import UIKit

/// Controls the running player for the phone (Cast to Orbo TV, APP_SPEC 16.7).
@MainActor
protocol TVRemoteHook: AnyObject {
    var rPosition: Double { get }
    var rPlaying: Bool { get }
    var rTitle: String { get }
    func rToggle()
    func rSeek(_ by: Double)
}

/// TV side of "Cast to Orbo TV": advertises `_orbo._tcp` on the Wi-Fi and answers the phone (POST /play, /cmd, /stop, GET /state).
/// Only while the app is on screen; it never opens the app itself (answers 409 {"error":"open"} instead). Same protocol as Android Lan.kt.
@MainActor
final class TVLan {
    static let shared = TVLan()
    weak var tv: TVState?
    weak var hook: TVRemoteHook?
    private var listener: NWListener?
    private var tag = ""
    private var visible = true
    private var obs: [NSObjectProtocol] = []

    static func tag(_ email: String?) -> String {
        guard let e = email?.trimmingCharacters(in: .whitespaces).lowercased(), !e.isEmpty else { return "" }
        return SHA256.hash(data: Data(("orbo-tv:" + e).utf8)).map { String(format: "%02x", $0) }.joined().prefix(16).description
    }

    /// Idempotent: (re)advertises when the signed-in account changes.
    func start() {
        guard let tv else { return }
        let t = Self.tag(tv.email)
        if obs.isEmpty {
            let nc = NotificationCenter.default
            obs.append(nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.visible = true; self?.start() } })
            obs.append(nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.visible = false; self?.stop() } })
        }
        guard !t.isEmpty else { stop(); return }
        if listener != nil, tag == t { return }
        stop()
        guard let l = try? NWListener(using: .tcp) else { return }
        let name = UIDevice.current.name
        l.service = NWListener.Service(name: "Orbo " + name, type: "_orbo._tcp", txtRecord: NWTXTRecord(["a": t, "n": name, "v": "1"]))
        l.newConnectionHandler = { [weak self] c in
            c.start(queue: .global())
            Self.read(c, Data()) { req in
                Task { @MainActor in
                    let (code, out) = await self?.handle(req) ?? (404, [:])
                    Self.send(c, code, out)
                }
            }
        }
        l.start(queue: .global())
        listener = l; tag = t
    }

    func stop() { listener?.cancel(); listener = nil; tag = "" }

    private struct Req { var method = ""; var path = ""; var body: [String: Any] = [:] }

    nonisolated private static func read(_ c: NWConnection, _ acc: Data, _ done: @escaping (Req) -> Void) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, fin, err in
            var buf = acc; if let data { buf.append(data) }
            if let r = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[..<r.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                var len = 0
                for h in head.dropFirst() where h.lowercased().hasPrefix("content-length:") { len = Int(h.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) ?? 0 }
                if len <= 64_000, buf.count - r.upperBound >= len {
                    let parts = (head.first ?? "").split(separator: " ")
                    var q = Req(); q.method = parts.count > 0 ? String(parts[0]) : ""; q.path = parts.count > 1 ? String(parts[1]) : "/"
                    q.body = (try? JSONSerialization.jsonObject(with: buf[r.upperBound..<(r.upperBound + len)])) as? [String: Any] ?? [:]
                    done(q); return
                }
                if len > 64_000 { c.cancel(); return }
            }
            if fin || err != nil || buf.count > 80_000 { c.cancel(); return }
            read(c, buf, done)
        }
    }
    nonisolated private static func send(_ c: NWConnection, _ code: Int, _ out: [String: Any]) {
        let b = (try? JSONSerialization.data(withJSONObject: out)) ?? Data("{}".utf8)
        let status = code == 200 ? "OK" : code == 403 ? "Forbidden" : code == 404 ? "Not Found" : "Conflict"
        var d = Data("HTTP/1.0 \(code) \(status)\r\nContent-Type: application/json\r\nContent-Length: \(b.count)\r\nConnection: close\r\n\r\n".utf8); d.append(b)
        c.send(content: d, completion: .contentProcessed { _ in c.cancel() })
    }

    private func handle(_ r: Req) async -> (Int, [String: Any]) {
        guard let tv else { return (404, [:]) }
        guard !tag.isEmpty, (r.body["a"] as? String) == tag else { return (403, ["error": "account"]) }
        switch (r.method, r.path) {
        case ("POST", "/play"):
            guard let item = r.body["item"] as? [String: Any] else { return (404, [:]) }
            guard visible, tv.current != nil else { return (409, ["error": "open"]) }
            Task { await open(item, tv) }
            return (200, ["ok": true])
        case ("POST", "/cmd"):
            if r.body["do"] as? String == "toggle" { hook?.rToggle() } else if r.body["do"] as? String == "seek" { hook?.rSeek((r.body["by"] as? Double) ?? 0) }
            return (200, ["ok": true])
        case ("POST", "/stop"):
            let p = hook?.rPosition ?? 0
            if tv.stack.last == .player { tv.stack.removeLast() }
            return (200, ["position": p])
        case ("GET", "/state"):
            if let h = hook { return (200, ["playing": h.rPlaying, "position": h.rPosition, "title": h.rTitle]) }
            return (200, ["playing": false, "position": 0])
        default: return (404, [:])
        }
    }

    private func open(_ it: [String: Any], _ tv: TVState) async {
        var m = Meta(id: it["id"] as? String ?? "", type: it["type"] as? String ?? "movie", name: it["name"] as? String ?? "", poster: (it["poster"] as? String).flatMap { $0.hasPrefix("http") ? $0 : nil })
        let vid = it["videoID"] as? String ?? m.imdbID
        let pos = (it["position"] as? Double) ?? Double(it["position"] as? Int ?? 0)
        tv.error = tv.tr("Từ điện thoại: ", "From your phone: ") + m.name
        tv.stack = []
        m = await tv.fullMeta(m)
        tv.stack.append(.detail(m, autoPlay: false))
        var src: StreamItem?
        if let u = (it["url"] as? String).flatMap({ $0.hasPrefix("http") ? URL(string: $0) : nil }) { src = StreamItem(addon: "", name: "", detail: "", url: u) }
        if let e = await tv.play(meta: m, videos: m.videos ?? [], videoID: vid, source: src, startAt: pos > 0 ? pos : nil) { tv.error = e }
    }
}
