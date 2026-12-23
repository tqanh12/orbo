import Foundation
import Network

/// Debrid speed test + parallel-range proxy (APP_SPEC 6.14; same rules on Android). Big remux files (10-15 GB) stream faster over several
/// parallel Range requests than over the single connection mpv opens. The test measures a few (connections x chunk size) combinations on the
/// user's own link and remembers the fastest on this device; playback of debrid links then goes through a loopback proxy that fetches the
/// chunks in parallel and hands them to mpv in order. Off unless the test found a clear gain (>= 25 %) and the toggle is on.
struct DebridTune: Codable, Equatable {
    var conns: Int
    var chunkMB: Int
    var mbps: Double      // MB/s with this setting
    var base: Double      // MB/s with 1 connection (reference)
    var gain: Double { base > 0 ? mbps / base : 1 }

    private static let key = "debridTune", onKey = "debridTuneOn"
    static var saved: DebridTune? {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(DebridTune.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }
    }
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: onKey) }
    }
    /// What playback uses: the saved setting when it is on and clearly faster than one connection.
    static var active: DebridTune? { enabled ? saved.flatMap { $0.gain >= 1.25 && $0.conns > 1 ? $0 : nil } : nil }
    static let maxBufferMB = 96   // conns x chunk of one request stream (RAM)

    /// A debrid link: a resolved orbo-debrid entry, an addon link through a debrid service, or the service's own host.
    static func looksDebrid(_ url: URL, entry: Bool) -> Bool {
        entry || url.absoluteString.lowercased().range(of: StreamItem.debridURLRx, options: .regularExpression) != nil
    }

    // MARK: network

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpMaximumConnectionsPerHost = 16; c.timeoutIntervalForRequest = 30; c.waitsForConnectivity = false
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// Bytes a..b (inclusive) of the file, exactly that many or nil. Retries twice.
    static func fetch(_ url: URL, _ headers: [String: String], _ a: Int64, _ b: Int64) async -> Data? {
        for _ in 0..<3 {
            if Task.isCancelled { return nil }
            var r = URLRequest(url: url)
            headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
            r.setValue("bytes=\(a)-\(b)", forHTTPHeaderField: "Range")
            if let (d, resp) = try? await session.data(for: r), let h = resp as? HTTPURLResponse, h.statusCode == 206, Int64(d.count) == b - a + 1 { return d }
        }
        return nil
    }

    /// (size, content type) of the file when the server honours Range requests, else nil.
    static func probe(_ url: URL, _ headers: [String: String]) async -> (Int64, String)? {
        var r = URLRequest(url: url)
        headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
        r.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        guard let (_, resp) = try? await session.data(for: r), let h = resp as? HTTPURLResponse, h.statusCode == 206,
              let cr = h.value(forHTTPHeaderField: "Content-Range"), let total = cr.split(separator: "/").last.flatMap({ Int64($0) }), total > 0 else { return nil }
        return (total, h.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream")
    }

    // MARK: speed test

    /// Runs the test on `url`; `progress` gets a short status line. Returns nil when the link does not allow Range requests or is too small (< 512 MB).
    static func benchmark(_ url: URL, headers: [String: String] = [:], progress: @escaping (String) -> Void) async -> DebridTune? {
        guard let (total, _) = await probe(url, headers), total > 512 << 20 else { return nil }
        var cursor = total / 5   // every test reads fresh bytes (no cache effects), well inside the file
        func measure(_ conns: Int, _ chunkMB: Int, secs: Double = 4) async -> Double {
            let chunk = Int64(chunkMB) << 20
            let start = Date(); var bytes: Int64 = 0
            let base = cursor; cursor += Int64(conns) * chunk * 16
            await withTaskGroup(of: Int64.self) { g in
                for c in 0..<conns {
                    g.addTask {
                        var n: Int64 = 0, off = base + Int64(c) * chunk * 16
                        while Date().timeIntervalSince(start) < secs, off + chunk < total {
                            guard let d = await fetch(url, headers, off, off + chunk - 1) else { break }
                            n += Int64(d.count); off += chunk
                        }
                        return n
                    }
                }
                for await n in g { bytes += n }
            }
            return Double(bytes) / 1_048_576 / max(Date().timeIntervalSince(start), 0.5)
        }
        var best = (conns: 1, chunk: 8, mbps: 0.0), base = 0.0
        for c in [1, 2, 4, 8] {
            progress("\(c) × 8 MB…")
            let v = await measure(c, 8)
            if c == 1 { base = v }
            if v > best.mbps { best = (c, 8, v) }
        }
        for ch in [2, 32] where best.conns * ch <= maxBufferMB {
            progress("\(best.conns) × \(ch) MB…")
            let v = await measure(best.conns, ch)
            if v > best.mbps { best = (best.conns, ch, v) }
        }
        guard best.mbps > 0 else { return nil }
        let t = DebridTune(conns: best.conns, chunkMB: best.chunk, mbps: best.mbps, base: base)
        saved = t
        return t
    }
}

/// Loopback HTTP server that serves one remote file by fetching `conns` chunks of `chunkMB` in parallel, in order (Range requests supported).
final class RangeProxy {
    static let shared = RangeProxy()
    private struct Target { var url: URL; var headers: [String: String]; var total: Int64; var type: String; var conns: Int; var chunk: Int64 }
    private var targets: [String: Target] = [:]
    private let lock = NSLock()
    private var listener: NWListener?
    private var port: UInt16 = 0

    /// A local URL for `url`, or nil (no Range support / listener failed): the caller then plays the original link.
    func wrap(_ url: URL, headers: [String: String]?, tune: DebridTune) async -> URL? {
        let h = headers ?? [:]
        guard let (total, type) = await DebridTune.probe(url, h), await startIfNeeded() else { return nil }
        let token = UUID().uuidString
        lock.lock(); targets[token] = Target(url: url, headers: h, total: total, type: type, conns: tune.conns, chunk: Int64(tune.chunkMB) << 20)
        if targets.count > 8 { targets.removeValue(forKey: targets.keys.first { $0 != token } ?? "") }
        lock.unlock()
        return URL(string: "http://127.0.0.1:\(port)/t/\(token)")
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

    private func serve(_ c: NWConnection) async {
        defer { c.cancel() }
        guard let head = await readHead(c) else { return }
        let lines = head.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ").map(String.init) ?? []
        guard first.count >= 2, let token = first[1].split(separator: "/").last.map(String.init) else { return }
        lock.lock(); let t = targets[token]; lock.unlock()
        guard let t else { _ = await send(c, Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)); return }
        var a: Int64 = 0, b = t.total - 1, partial = false
        if let r = lines.first(where: { $0.lowercased().hasPrefix("range:") }), let eq = r.range(of: "bytes=") {
            let parts = r[eq.upperBound...].split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, let s = Int64(parts[0]) { a = s; if let e = Int64(parts[1]) { b = min(e, t.total - 1) }; partial = true }
            else if parts.count == 2, parts[0].isEmpty, let n = Int64(parts[1]) { a = max(0, t.total - n); partial = true }
        }
        guard a <= b, a < t.total else { _ = await send(c, Data("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(t.total)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)); return }
        var h = partial ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n"
        h += "Content-Type: \(t.type)\r\nAccept-Ranges: bytes\r\nContent-Length: \(b - a + 1)\r\n"
        if partial { h += "Content-Range: bytes \(a)-\(b)/\(t.total)\r\n" }
        h += "Connection: close\r\n\r\n"
        guard await send(c, Data(h.utf8)) else { return }
        if first[0].uppercased() == "HEAD" { return }
        // parallel window: up to `conns` chunk requests in flight, delivered in order
        var next = a
        var window: [Task<Data?, Never>] = []
        func launch() {
            while next <= b, window.count < t.conns {
                let lo = next, hi = min(next + t.chunk - 1, b)
                window.append(Task { await DebridTune.fetch(t.url, t.headers, lo, hi) })
                next = hi + 1
            }
        }
        launch()
        while !window.isEmpty {
            let d = await window.removeFirst().value
            guard let d, await send(c, d) else { window.forEach { $0.cancel() }; return }
            launch()
        }
    }
}
