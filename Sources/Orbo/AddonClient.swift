import Foundation

private struct RawResource: Decodable {
    var name: String
    init(from d: Decoder) throws {
        if let s = try? d.singleValueContainer().decode(String.self) { name = s; return }
        struct O: Decodable { var name: String }
        name = try O(from: d).name
    }
}
private struct RawExtra: Decodable { var name: String; var isRequired: Bool? }
private struct RawCat: Decodable {
    var type: String
    var id: String
    var name: String?
    var extra: [RawExtra]?
    var extraRequired: [String]?
}
private struct RawManifest: Decodable {
    var logo: String?
    var id: String
    var name: String?
    var description: String?
    var resources: [Lossy<RawResource>]?
    var catalogs: [Lossy<RawCat>]?
}
private struct MetasResponse: Decodable { var metas: [Lossy<Meta>]? }
private struct MetaResponse: Decodable { var meta: Meta? }
private struct StreamRaw: Decodable {
    var name: String?, title: String?, description: String?, url: String?, infoHash: String?, nzbUrl: String?
    var subtitles: [Lossy<SubRaw>]?
    var filename: String?, videoHash: String?, videoSize: Int64?
    var headers: [String: String]?
    enum K: String, CodingKey { case name, title, description, url, infoHash, nzbUrl, subtitles, behaviorHints }
    enum BH: String, CodingKey { case filename, videoHash, videoSize, proxyHeaders }
    struct PH: Decodable { var request: [String: String]? }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        name = c.lenientString(.name); title = c.lenientString(.title)
        description = c.lenientString(.description); url = c.lenientString(.url); infoHash = c.lenientString(.infoHash); nzbUrl = c.lenientString(.nzbUrl)
        subtitles = try? c.decode([Lossy<SubRaw>].self, forKey: .subtitles)
        if let b = try? c.nestedContainer(keyedBy: BH.self, forKey: .behaviorHints) {
            filename = b.lenientString(.filename); videoHash = b.lenientString(.videoHash)
            videoSize = b.lenientString(.videoSize).flatMap { Int64($0) }
            headers = (try? b.decode(PH.self, forKey: .proxyHeaders))?.request
        }
    }
}
private struct StreamsResponse: Decodable { var streams: [Lossy<StreamRaw>]? }
private struct SubRaw: Decodable {
    var id: String?, url: String?, lang: String?
    enum K: String, CodingKey { case id, url, lang }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = c.lenientString(.id); url = c.lenientString(.url); lang = c.lenientString(.lang)
    }
}
private struct SubsResponse: Decodable { var subtitles: [Lossy<SubRaw>]? }

enum AddonClient {
    static func normalize(_ url: String) -> String {
        var s = Cinesense.host(url.trimmingCharacters(in: .whitespacesAndNewlines))
        if s.hasPrefix("stremio://") { s = "https://" + s.dropFirst("stremio://".count) }
        if s.hasSuffix("/manifest.json") { s = String(s.dropLast("/manifest.json".count)) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    private static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? s
    }

    static func loadAddon(url: String, builtin: Bool = false) async throws -> Addon {
        let base = normalize(url)
        // Cinesense localizes catalog names: ask for the profile language explicitly (also sidesteps CDN/URLCache copies).
        let data = try await Net.data(base + "/manifest.json" + (base.hasPrefix(Cinesense.base) ? "?lang=\(cineLang)&t=\(Int(Date().timeIntervalSince1970 / 3600))" : ""))
        let m = try JSONDecoder().decode(RawManifest.self, from: data)
        let cats: [CatalogDef] = (m.catalogs ?? []).compactMap { $0.value }.map { c in
            let extras = c.extra ?? []
            let search = extras.first { $0.name == "search" }
            let reqOther = extras.contains { $0.isRequired == true && $0.name != "search" } || (c.extraRequired ?? []).contains { $0 != "search" }
            return CatalogDef(type: c.type, id: c.id, name: c.name, searchable: search != nil,
                              searchOnly: search?.isRequired == true || (c.extraRequired ?? []).contains("search"),
                              requiresExtra: reqOther)
        }
        let res = (m.resources ?? []).compactMap { $0.value?.name }
        return Addon(id: m.id, name: m.name ?? m.id, base: base, catalogs: cats, provides: res, builtin: builtin, disabled: nil, about: m.description, logo: m.logo)
    }

    /// Language the Cinesense addon should answer in (also keeps stale CDN/cache entries of another language apart).
    static var cineLang = "en"

    private static func getCached(_ raw: String) async -> Data? {
        let url = raw.hasPrefix(Cinesense.base) ? raw + (raw.contains("?") ? "&" : "?") + "lang=" + cineLang : raw
        if let d = await ResponseCache.shared.get(url) { return d }
        guard let d = await Inflight.shared.data(url, { try? await Net.data(url) }) else { return await ResponseCache.shared.stale(url) }
        // Cinesense marks a meta whose text is still English while its translation is made: never keep that one
        if !(url.hasPrefix(Cinesense.base) && d.range(of: Data("\"pending\":true".utf8)) != nil) { await ResponseCache.shared.set(url, d) }
        return d
    }

    static func catalog(_ a: Addon, _ c: CatalogDef, search: String? = nil, skip: Int = 0, genre: String? = nil) async -> [Meta] {
        var extra: [String] = []
        if let g = genre { extra.append("genre=" + enc(g)) }
        if let s = search { extra.append("search=" + enc(s)) }
        if skip > 0 { extra.append("skip=\(skip)") }
        let path = "\(a.base)/catalog/\(c.type)/\(enc(c.id))" + (extra.isEmpty ? "" : "/" + extra.joined(separator: "&")) + ".json"
        // searches are never served from the HTTP cache (an older empty answer must not stick)
        if search != nil { return await searchCatalog(path).metas }
        guard let d = await getCached(path),
              let r = try? JSONDecoder().decode(MetasResponse.self, from: d) else { return [] }
        return (r.metas ?? []).compactMap { $0.value }
    }

    /// Whatever catalog page is on disk, however old (no network): lets Home show the last list at once while a fresh one loads.
    static func cachedCatalog(_ a: Addon, _ c: CatalogDef) async -> [Meta] {
        let raw = "\(a.base)/catalog/\(c.type)/\(enc(c.id)).json"
        let url = raw.hasPrefix(Cinesense.base) ? raw + (raw.contains("?") ? "&" : "?") + "lang=" + cineLang : raw
        guard let d = await ResponseCache.shared.stale(url), let r = try? JSONDecoder().decode(MetasResponse.self, from: d) else { return [] }
        return (r.metas ?? []).compactMap { $0.value }
    }

    /// Plain search request (never cached, no shared state so concurrent searches cannot race): results plus a short status note.
    static func searchCatalog(_ path: String) async -> (metas: [Meta], note: String) {
        var req = URLRequest(url: URL(string: path) ?? URL(string: "https://invalid.local")!)
        req.timeoutInterval = 25; req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (d, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code < 400, let r = try? JSONDecoder().decode(MetasResponse.self, from: d) else { return ([], "HTTP \(code), \(d.count) B") }
            let m = (r.metas ?? []).compactMap { $0.value }
            return (m, "\(m.count)")
        } catch { return ([], "error \((error as NSError).code)") }
    }

    static func searchPath(_ a: Addon, _ c: CatalogDef, term: String, lang: String? = nil) -> String {
        let path = "\(a.base)/catalog/\(c.type)/\(enc(c.id))/search=\(enc(term)).json"
        return a.base.hasPrefix(Cinesense.base) ? path + "?lang=" + (lang ?? cineLang) : path
    }

    /// Metadata from every addon that offers it, merged in addon order.
    static func meta(_ addons: [Addon], type: String, id: String) async -> Meta? {
        let list = addons.filter { $0.has("meta") }
        let results: [Meta?] = await withTaskGroup(of: (Int, Meta?).self) { g in
            for (i, a) in list.enumerated() {
                g.addTask {
                    let url = "\(a.base)/meta/\(type)/\(enc(id)).json"
                    guard let d = await getCached(url), let r = try? JSONDecoder().decode(MetaResponse.self, from: d) else { return (i, nil) }
                    return (i, r.meta)
                }
            }
            var out = [Meta?](repeating: nil, count: list.count)
            for await (i, m) in g { out[i] = m }
            return out
        }
        var found: [Meta] = []
        for (i, r) in results.enumerated() { if var x = r { x.fromCinesense = list[i].base.hasPrefix(Cinesense.base); found.append(x) } }
        // Series: always ask Cinemeta for the episode list too, so new seasons and specials are never lost.
        if type == "series", id.hasPrefix("tt"), !list.contains(where: { $0.base == Addon.cinemeta.base }),
           let d = await getCached("\(Addon.cinemeta.base)/meta/series/\(enc(id)).json"), let r = try? JSONDecoder().decode(MetaResponse.self, from: d), let cm = r.meta {
            found.append(cm)
        }
        guard var m = found.first else { return nil }
        for o in found.dropFirst() { m = m.merged(with: o) }
        return m
    }

    private static let vidExt = ["mkv", "mp4", "m4v", "avi", "mov", "ts", "webm", "m3u8"]
    private static let subExt = ["srt", "ass", "ssa", "vtt", "sub"]
    private static func ext(_ s: String) -> String { (s.lowercased() as NSString).pathExtension }
    private static func urlName(_ u: String?) -> String { (URL(string: u ?? "")?.lastPathComponent ?? "").removingPercentEncoding ?? "" }
    private static func lines(_ s: StreamRaw) -> [String] {
        [s.name, s.title, s.description].compactMap { $0 }.flatMap { $0.components(separatedBy: "\n") }.map { $0.trimmingCharacters(in: .whitespaces) }
    }
    private static func isSubtitleStream(_ s: StreamRaw) -> Bool {
        if subExt.contains(ext(urlName(s.url))) || subExt.contains(ext(s.filename ?? "")) { return true }
        let t = [s.name, s.title, s.description].compactMap { $0 }.joined(separator: " ").lowercased()
        return t.contains("[subtitle") || t.contains("[sub]")
    }
    private static func streamFile(_ s: StreamRaw) -> String {
        if let f = s.filename, !f.isEmpty { return f }
        if let l = lines(s).first(where: { vidExt.contains(ext($0.replacingOccurrences(of: "...", with: ""))) }) { return l }
        let u = urlName(s.url); return vidExt.contains(ext(u)) ? u : ""
    }
    private static func subFile(_ s: StreamRaw) -> String {
        if let f = s.filename, !f.isEmpty { return f }
        if let l = lines(s).first(where: { subExt.contains(ext($0)) }) { return l }
        let u = urlName(s.url); if subExt.contains(ext(u)) { return u }
        return lines(s).map { $0.replacingOccurrences(of: "[Subtitle]", with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? u
    }
    /// file name without extension, lower-cased, letters+digits only
    private static func fileKey(_ f: String) -> String {
        var n = f.replacingOccurrences(of: "[Subtitle]", with: "", options: .caseInsensitive).replacingOccurrences(of: "...", with: "")
        let e = ext(n); if vidExt.contains(e) || subExt.contains(e) { n = (n as NSString).deletingPathExtension }
        return String(n.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    static func streams(_ addons: [Addon], type: String, id: String) async -> [StreamItem] {
        let list = addons.filter { $0.has("stream") }
        return await withTaskGroup(of: (Int, [StreamItem]).self) { g in
            for (i, a) in list.enumerated() {
                g.addTask {
                    let url = "\(a.base)/stream/\(type)/\(enc(id)).json"
                    guard let d = try? await Net.data(url, timeout: 25), let r = try? JSONDecoder().decode(StreamsResponse.self, from: d) else { return (i, []) }
                    let rawAll = (r.streams ?? []).compactMap { $0.value }
                    let rawSubs = rawAll.filter { isSubtitleStream($0) }
                    let hideSubs = UserDefaults.standard.object(forKey: "hideSubStreams") as? Bool ?? true
                    let items = rawAll.filter { !hideSubs || !isSubtitleStream($0) }.map { s in
                        var it = StreamItem(addon: a.name, name: (s.name ?? a.name).replacingOccurrences(of: "\n", with: " "),
                                   detail: s.title ?? s.description ?? "", url: s.url.flatMap { URL(string: $0) }, infoHash: s.infoHash)
                        it.nzbUrl = s.nzbUrl; it.headers = s.headers; it.filename = s.filename; it.videoHash = s.videoHash; it.videoSize = s.videoSize
                        it.subs = (s.subtitles ?? []).compactMap { $0.value }.compactMap { x in
                            guard let u = x.url, let l = x.lang else { return nil }
                            var si = SubItem(id: x.id ?? u, url: u, lang: l, addon: a.name); si.headers = s.headers; return si
                        }
                        let vkey = fileKey(streamFile(s))
                        var extra: [SubItem] = rawSubs.compactMap { x in
                            guard let u = x.url else { return nil }
                            let f = subFile(x)
                            var si = SubItem(id: f.isEmpty ? u : f, url: u, lang: "und", addon: a.name); si.headers = x.headers
                            si.stream = true
                            let k = fileKey(f)
                            si.matched = !vkey.isEmpty && !k.isEmpty && (k == vkey || k.hasPrefix(vkey) || vkey.hasPrefix(k))
                            return si
                        }
                        extra.sort { $0.matched && !$1.matched }
                        // the addon often lists the same file again inside the stream (with a release name as "language"): keep one
                        if !extra.isEmpty { it.subs = it.subs.filter { $0.lang.count <= 8 && !$0.lang.contains { !$0.isLetter && $0 != "-" && $0 != "_" } } }
                        it.subs += extra
                        return it
                    }
                    return (i, items)
                }
            }
            var out: [(Int, [StreamItem])] = []
            for await x in g { out.append(x) }
            return out.sorted { $0.0 < $1.0 }.flatMap { $0.1 }
        }
    }

    static func subtitles(_ addons: [Addon], type: String, id: String, extra: [String: String] = [:]) async -> [SubItem] {
        let extraPath = extra.isEmpty ? "" : "/" + extra.sorted { $0.key < $1.key }.map { "\($0.key)=\(enc($0.value))" }.joined(separator: "&")
        let list = addons.filter { $0.has("subtitles") }
        return await withTaskGroup(of: (Int, [SubItem]).self) { g in
            for (ai, a) in list.enumerated() {
                g.addTask {
                    let url = "\(a.base)/subtitles/\(type)/\(enc(id))\(extraPath).json"
                    guard let d = try? await Net.data(url, timeout: 20), let r = try? JSONDecoder().decode(SubsResponse.self, from: d) else { return (ai, []) }
                    return (ai, (r.subtitles ?? []).compactMap { $0.value }.compactMap { s in
                        guard let u = s.url, let l = s.lang else { return nil }
                        return SubItem(id: s.id ?? u, url: u, lang: l, addon: a.name)
                    })
                }
            }
            var res: [(Int, [SubItem])] = []
            for await x in g { res.append(x) }
            return res.sorted { $0.0 < $1.0 }.flatMap { $0.1 }
        }
    }
}
