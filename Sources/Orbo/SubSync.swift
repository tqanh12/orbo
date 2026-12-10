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
