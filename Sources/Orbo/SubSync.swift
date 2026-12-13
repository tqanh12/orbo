import Foundation

/// OpenSubtitles movie hash (size + checksum of first and last 64 KiB) computed with two HTTP range requests.
enum OSHash {
    private static func readRange(_ url: URL, _ from: Int64, _ to: Int64) async -> (Data, Int64?)? {
        var r = URLRequest(url: url)
        r.setValue("bytes=\(from)-\(to)", forHTTPHeaderField: "Range")
        r.timeoutInterval = 12
        guard let (bytes, resp) = try? await URLSession.shared.bytes(for: r),
              let h = resp as? HTTPURLResponse, h.statusCode == 206 else { return nil }
        var total: Int64?
        if let cr = h.value(forHTTPHeaderField: "Content-Range"), let t = cr.split(separator: "/").last { total = Int64(t) }
        var data = Data()
        let want = Int(to - from + 1)
        do { for try await b in bytes { data.append(b); if data.count >= want { break } } } catch { return nil }
        return data.count == want ? (data, total) : nil
    }

    private static func sum(_ d: Data) -> UInt64 {
        var s: UInt64 = 0
        d.withUnsafeBytes { raw in
            for i in stride(from: 0, to: raw.count - 7, by: 8) { s = s &+ raw.loadUnaligned(fromByteOffset: i, as: UInt64.self) }
        }
        return s
    }

    static func compute(_ url: URL) async -> (hash: String, size: Int64)? {
        guard let (head, total) = await readRange(url, 0, 65535), let size = total, size > 131072,
              let (tail, _) = await readRange(url, size - 65536, size - 1) else { return nil }
        let h = sum(head) &+ sum(tail) &+ UInt64(size)
        return (String(format: "%016llx", h), size)
    }
}

/// Subtitle clean-up and timing alignment helpers.
enum SDH {
    /// Drops sound descriptions "[door slams]", "(sighs)", musical-note lines and "NAME:" speaker labels. nil when nothing is left.
    static func strip(_ s: String) -> String? {
        let lines = s.components(separatedBy: "\n").compactMap { l -> String? in
            if l.contains("♪") || l.contains("♫") { return nil }
            var t = l.replacingOccurrences(of: "\\[[^\\]]*\\]|\\([^)]*\\)", with: "", options: .regularExpression)
            t = t.replacingOccurrences(of: "^\\s*[-–]?\\s*[A-Z][A-Z0-9 .'’#-]{1,24}:\\s*", with: "", options: .regularExpression)
            t = t.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t == "-" || t == "–" { return nil }
            return t
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

enum SubAlign {
    /// Shift (seconds, to put into subOffset) that makes the addon cue starts line up with the starts heard from an embedded track.
    /// nil unless the match is clearly better than the current timing.
    static func bestOffset(emb: [Double], ext: [Double]) -> Double? {
        guard emb.count >= 8, ext.count >= 20 else { return nil }
        let xs = ext.sorted()
        func nearest(_ v: Double) -> Double {
            var lo = 0, hi = xs.count - 1
            while lo < hi { let m = (lo + hi) / 2; if xs[m] < v { lo = m + 1 } else { hi = m } }
            var best = abs(xs[lo] - v)
            if lo > 0 { best = min(best, abs(xs[lo - 1] - v)) }
            return best
        }
        func score(_ d: Double) -> Int { emb.reduce(0) { $0 + (nearest($1 - d) <= 0.3 ? 1 : 0) } }
        var bestD = 0.0, bestS = -1
        for k in -1200...1200 {
            let d = Double(k) * 0.1
            let s = score(d)
            if s > bestS || (s == bestS && abs(d) < abs(bestD)) { bestS = s; bestD = d }
        }
        var refinedD = bestD, refinedS = bestS
        for k in -5...5 {
            let d = bestD + Double(k) * 0.02
            let s = score(d)
            if s > refinedS { refinedS = s; refinedD = d }
        }
        let base = score(0)
        guard Double(refinedS) / Double(emb.count) >= 0.6, refinedS >= base + 3 else { return nil }
        return refinedD
    }
}
