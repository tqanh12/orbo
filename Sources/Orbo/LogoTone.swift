import UIKit

/// Is a title logo too dark to read on the dark poster fade? (average luminance of its visible pixels)
enum LogoTone {
    private static var cache: [String: Bool] = [:]
    private static let lock = NSLock()

    private static var images: [String: UIImage] = [:]
    private static var missing = Set<String>()          // urls that answered 4xx: never ask again this session
    private static let resolvedKey = "resolvedLogos2"   // v2: drop logos remembered from Cinesense answers in the wrong language (server ignored ?lang= before)
    /// Which logo url worked for a title (+ language), remembered across launches so the next show is instant.
    static func resolved(_ key: String) -> String? { (UserDefaults.standard.dictionary(forKey: resolvedKey) as? [String: String])?[key] }
    static func remember(_ key: String, _ url: String) {
        var d = (UserDefaults.standard.dictionary(forKey: resolvedKey) as? [String: String]) ?? [:]
        if d.count > 400 { d.removeAll() }
        d[key] = url; UserDefaults.standard.set(d, forKey: resolvedKey)
    }
    /// Memory trim (background / memory warning): decoded logos are dropped; they come back from the URL cache on disk.
    static func trim() { lock.lock(); images.removeAll(); lock.unlock() }
    static func cachedImage(_ url: String) -> UIImage? { lock.lock(); defer { lock.unlock() }; return images[url] }

    /// Downloads a logo once (retrying, so a request cancelled by a view rebuild does not leave the title as plain text).
    static func image(_ url: String) async -> UIImage? {
        if let i = cachedImage(url) { return i }
        lock.lock(); let gone = missing.contains(url); lock.unlock()
        if gone { return nil }
        guard let u = URL(string: url) else { return nil }
        var req = URLRequest(url: u); req.cachePolicy = .returnCacheDataElseLoad
        for _ in 0..<3 {
            if let (d, r) = try? await URLSession.shared.data(for: req) {
                if let raw = UIImage(data: d) { let i = trimmed(raw); lock.lock(); if images.count >= 120 { images.removeAll() }; images[url] = i; lock.unlock(); return i }   // bounded (long sessions)
                if let c = (r as? HTTPURLResponse)?.statusCode, (400..<500).contains(c) { lock.lock(); missing.insert(url); lock.unlock(); return nil }   // no such logo: don't retry
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        return nil
    }

    /// TMDB logos come with very different transparent borders, so the same box showed one language's logo bigger than another's:
    /// the empty margin is cut off, the logo then fills its box the same way every time.
    static func trimmed(_ img: UIImage) -> UIImage {
        guard let cg = img.cgImage, cg.width > 0, cg.height > 0 else { return img }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 100 { if x < x0 { x0 = x }; if x > x1 { x1 = x }; if y < y0 { y0 = y }; if y > y1 { y1 = y } } }
        guard x1 >= x0, y1 >= y0, (x1 - x0 + 1 < w || y1 - y0 + 1 < h) else { return img }
        guard let c = cg.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)) else { return img }
        return UIImage(cgImage: c, scale: img.scale, orientation: img.imageOrientation)
    }

    static func cached(_ url: String) -> Bool? { lock.lock(); defer { lock.unlock() }; return cache[url] }

    /// Runs detached from the caller, so a view that is rebuilt (and cancels its task) can't keep the measurement from finishing.
    static func isDark(_ url: String) async -> Bool {
        await Task.detached { await measure(url) }.value
    }

    private static func measure(_ url: String) async -> Bool {
        if let hit = cached(url) { return hit }
        guard let img = await image(url)?.cgImage else { return false }
        let dark = isDark(cg: img)
        lock.lock(); cache[url] = dark; lock.unlock()
        return dark
    }

    /// Same rule for every caller: dark = fewer than 20% of the visible pixels are readable on a dark background.
    static func isDark(cg img: CGImage) -> Bool {
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
        var vis = 0.0, w = 0.0, clear = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            let a = Double(px[i + 3]) / 255
            if a < 0.1 { clear += 1 }
            guard a > 0.8 else { continue }   // only the solid core counts: a soft dark glow around white letters is not the logo
            let r = Double(px[i]) / 255 / a, g = Double(px[i + 1]) / 255 / a, b = Double(px[i + 2]) / 255 / a
            w += 1
            // readable on a dark background: bright or clearly coloured pixel
            let mx = max(r, g, b), mn = min(r, g, b)
            let sat = mx > 0 ? (mx - mn) / mx : 0
            // only black / near-black / grey-dark pixels count as unreadable: any clearly coloured pixel (even deep teal, dark red) stays as it is
            if mx > 0.5 || (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.4 || (sat > 0.35 && mx > 0.15) { vis += 1 }
        }
        // a picture without a transparent margin is not a cut-out logo: tinting it white would draw a solid white box
        return clear >= 8 && w > 0 && vis / w < 0.2
    }
}
