import SwiftUI
import WebKit
import Network

// Film4k (experimental): the viewer opens film4k.pl in a web view, passes the site's own verification and presses play.
// The app only listens for the master.m3u8 link the page itself requests, then plays it through a loopback proxy that
// unwraps the segments (the site serves each fMP4 segment inside a PNG, in a custom "raWa" chunk).

// MARK: - Loopback proxy

final class Film4kProxy {
    static let shared = Film4kProxy()
    private var listener: NWListener?
    private var port: UInt16 = 0

    /// Local playlist URL for a captured master.m3u8 link, or nil when the listener could not start.
    func wrap(_ master: URL) async -> URL? {
        guard await startIfNeeded() else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/p?u=\(Self.enc(master.absoluteString))")
    }

    private static func enc(_ s: String) -> String {
        Data(s.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    private static func dec(_ s: String) -> String? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b).flatMap { String(data: $0, encoding: .utf8) }
    }

    private func startIfNeeded() async -> Bool {
        if listener != nil, port != 0 { return true }
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        guard let l = try? NWListener(using: params) else { return false }
        l.newConnectionHandler = { [weak self] c in c.start(queue: .global(qos: .userInitiated)); Task { await self?.serve(c) } }
        let ok: Bool = await withCheckedContinuation { cont in
            var done = false
            l.stateUpdateHandler = { st in
                guard !done else { return }
                switch st { case .ready: done = true; cont.resume(returning: true); case .failed, .cancelled: done = true; cont.resume(returning: false); default: break }
            }
            l.start(queue: .global(qos: .userInitiated))
        }
        guard ok, let p = l.port?.rawValue else { l.cancel(); return false }
        listener = l; port = p
        return true
    }

    private func readHead(_ c: NWConnection) async -> String? {
        var buf = Data()
        while buf.count < 16384 {
            let part: Data? = await withCheckedContinuation { cont in
                c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { d, _, _, e in cont.resume(returning: e == nil ? d : nil) }
            }
            guard let part, !part.isEmpty else { return nil }
            buf.append(part)
            if buf.range(of: Data("\r\n\r\n".utf8)) != nil { return String(decoding: buf, as: UTF8.self) }
        }
        return nil
    }
    private func send(_ c: NWConnection, _ d: Data) async -> Bool {
        await withCheckedContinuation { cont in c.send(content: d, completion: .contentProcessed { e in cont.resume(returning: e == nil) }) }
    }
    private func reply(_ c: NWConnection, _ code: String, _ type: String, _ body: Data, head: Bool) async {
        var h = "HTTP/1.1 \(code)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nAccept-Ranges: none\r\nConnection: close\r\n\r\n"
        if head { h = h.replacingOccurrences(of: "Content-Length: \(body.count)", with: "Content-Length: \(body.count)") }
        guard await send(c, Data(h.utf8)) else { return }
        if !head { _ = await send(c, body) }
    }

    private func serve(_ c: NWConnection) async {
        defer { c.cancel() }
        guard let head = await readHead(c) else { return }
        let first = head.components(separatedBy: "\r\n").first?.split(separator: " ").map(String.init) ?? []
        guard first.count >= 2, let comps = URLComponents(string: "http://x" + first[1]),
              let u = comps.queryItems?.first(where: { $0.name == "u" })?.value, let up = Self.dec(u), let url = URL(string: up) else {
            await reply(c, "404 Not Found", "text/plain", Data(), head: false); return
        }
        let isHead = first[0].uppercased() == "HEAD"
        var req = URLRequest(url: url); req.timeoutInterval = 30
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else {
            await reply(c, "502 Bad Gateway", "text/plain", Data(), head: isHead); return
        }
        if comps.path == "/p" {
            let text = String(decoding: data, as: UTF8.self)
            await reply(c, "200 OK", "application/vnd.apple.mpegurl", Data(rewrite(text, base: url).utf8), head: isHead)
        } else {
            let out = Self.unwrap(data)
            await reply(c, "200 OK", out.starts(with: [0x00, 0x00]) ? "video/mp4" : (resp.mimeType ?? "application/octet-stream"), out, head: isHead)
        }
    }

    /// Playlist lines (and URI="…" attributes) are pointed back at this proxy: playlists via /p, everything else via /s.
    private func rewrite(_ text: String, base: URL) -> String {
        func map(_ ref: String) -> String {
            guard let abs = URL(string: ref, relativeTo: base)?.absoluteURL else { return ref }
            let kind = abs.path.hasSuffix(".m3u8") ? "p" : "s"
            return "http://127.0.0.1:\(port)/\(kind)?u=\(Self.enc(abs.absoluteString))"
        }
        return text.components(separatedBy: "\n").map { line -> String in
            if line.hasPrefix("#") {
                guard let r = line.range(of: "URI=\"") else { return line }
                let rest = line[r.upperBound...]
                guard let end = rest.firstIndex(of: "\"") else { return line }
                return line[..<r.upperBound] + map(String(rest[..<end])) + rest[end...]
            }
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? line : map(t)
        }.joined(separator: "\n")
    }

    /// PNG container → the payload of its "raWa" chunk. Anything that is not such a PNG is returned unchanged.
    static func unwrap(_ d: Data) -> Data {
        let sig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard d.count > 16, Array(d.prefix(8)) == sig else { return d }
        var p = 8
        while p + 12 <= d.count {
            let len = Int(d[p]) << 24 | Int(d[p + 1]) << 16 | Int(d[p + 2]) << 8 | Int(d[p + 3])
            let type = String(decoding: d[(p + 4)..<(p + 8)], as: UTF8.self)
            if type == "raWa" { return d.subdata(in: (p + 8)..<min(p + 8 + len, d.count)) }
            if type == "IEND" { break }
            p += 12 + len
        }
        return d
    }
}

// MARK: - Web view that reports the m3u8 link the page asks for

private struct Film4kWeb: UIViewRepresentable {
    var onFound: (URL, String) -> Void
    static let script = """
    (function(){
      function hit(u){ try{ if(typeof u==='string' && /\\/master\\.m3u8/.test(u)) window.webkit.messageHandlers.m3u8.postMessage({u:new URL(u,location.href).href,t:document.title}); }catch(e){} }
      var f=window.fetch; if(f){ window.fetch=function(a){ try{ hit(typeof a==='string'?a:(a&&a.url)); }catch(e){} return f.apply(this,arguments); }; }
      var o=XMLHttpRequest.prototype.open; XMLHttpRequest.prototype.open=function(m,u){ hit(String(u)); return o.apply(this,arguments); };
      setInterval(function(){ performance.getEntriesByType('resource').forEach(function(e){ hit(e.name); }); }, 700);
    })();
    """
    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.userContentController.add(context.coordinator, name: "m3u8")
        cfg.userContentController.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.load(URLRequest(url: URL(string: "https://film4k.pl/")!))
        return w
    }
    func updateUIView(_ v: WKWebView, context: Context) {}
    final class Coordinator: NSObject, WKScriptMessageHandler {
        var onFound: (URL, String) -> Void
        var fired = false
        init(onFound: @escaping (URL, String) -> Void) { self.onFound = onFound }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard !fired, let d = m.body as? [String: Any], let s = d["u"] as? String, let u = URL(string: s), u.host == "film4k.pl" else { return }
            fired = true
            onFound(u, (d["t"] as? String) ?? "Film4k")
        }
    }
}

struct Film4kSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    var onPlay: (PlayRequest) -> Void
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Film4kWeb { url, title in
                Task {
                    guard let local = await Film4kProxy.shared.wrap(url) else { failed = true; return }
                    let name = title.replacingOccurrences(of: " · Film4k", with: "")
                    let mid = "ext:film4k:" + name
                    let r = PlayRequest(meta: Meta(id: mid, type: "movie", name: name), videoID: mid, title: name, url: local, start: 0, offline: true)
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { onPlay(r) }
                }
            }
            .navigationTitle("Film4k")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button(app.tr("Đóng", "Close")) { dismiss() } } }
            .alert(app.tr("Không mở được proxy cục bộ.", "Could not start the local proxy."), isPresented: $failed) { Button("OK", role: .cancel) {} }
        }
    }
}
