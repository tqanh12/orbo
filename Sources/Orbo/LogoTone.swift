import UIKit

/// Is a title logo too dark to read on the dark poster fade? (average luminance of its visible pixels)
enum LogoTone {
    private static var cache: [String: Bool] = [:]
    private static let lock = NSLock()

    private static var images: [String: UIImage] = [:]
    static func cachedImage(_ url: String) -> UIImage? { lock.lock(); defer { lock.unlock() }; return images[url] }

    /// Downloads a logo once (retrying, so a request cancelled by a view rebuild does not leave the title as plain text).
    static func image(_ url: String) async -> UIImage? {
        if let i = cachedImage(url) { return i }
        guard let u = URL(string: url) else { return nil }
        for _ in 0..<3 {
            if let (d, r) = try? await URLSession.shared.data(from: u) {
                if let i = UIImage(data: d) { lock.lock(); images[url] = i; lock.unlock(); return i }
                if let c = (r as? HTTPURLResponse)?.statusCode, (400..<500).contains(c) { return nil }   // no such logo: don't retry
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        return nil
    }

    static func cached(_ url: String) -> Bool? { lock.lock(); defer { lock.unlock() }; return cache[url] }

    /// Runs detached from the caller, so a view that is rebuilt (and cancels its task) can't keep the measurement from finishing.
    static func isDark(_ url: String) async -> Bool {
        await Task.detached { await measure(url) }.value
    }

    private static func measure(_ url: String) async -> Bool {
        if let hit = cached(url) { return hit }
        guard let img = await image(url)?.cgImage else { return false }
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
        var vis = 0.0, w = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let a = Double(px[i + 3]) / 255
            guard a > 0.4 else { continue }
            let r = Double(px[i]) / 255 / a, g = Double(px[i + 1]) / 255 / a, b = Double(px[i + 2]) / 255 / a
            w += 1
            // readable on a dark background: bright or clearly coloured pixel
            let mx = max(r, g, b), mn = min(r, g, b)
            let sat = mx > 0 ? (mx - mn) / mx : 0
            if mx > 0.5 || (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.4 || (sat > 0.45 && mx > 0.3) { vis += 1 }   // coloured (e.g. dark red) logos stay as they are
        }
        let dark = w > 0 && vis / w < 0.2
        lock.lock(); cache[url] = dark; lock.unlock()
        return dark
    }
}
