import Foundation

/// Settings sync (Cane 19/12, APP_SPEC 9.11): every setting follows the profile through the account to every device and
/// platform, the language included (Cane 21/12: one language per profile on every device).
/// The screens keep reading/writing their usual UserDefaults keys; this copies those keys into `Profile.prefs`
/// (upload rides on the normal 4 s profile save, no extra request) and writes the profile's values back when a
/// profile is picked or the account is pulled. Same key names on Android (SharedPreferences) and web.
/// Left out on purpose: the external player (apps differ per platform), notifications (OS permission per device),
/// download/storage settings and TV-only layout switches.
enum SettingsSync {
    static let bools = ["autoNext", "autoSkipIntro", "downmixStereo", "showTitles", "hideSubStreams", "askDownloadSubs", "sub_autoSync", "sub_stripSDH",
                        "sub_forced", "sub_bold", "sub_outline", "sub_shadow", "sub2_bold", "sub2_italic", "bilingual",
                        "rate_imdb", "rate_tomatoes", "rate_tomatoesaudience", "rate_metacritic", "rate_trakt", "rate_letterboxd", "rate_tmdb"]
    static let nums = ["subSize", "subPos", "sub2_size", "sub_textOp", "sub_bgOp"]
    static let ints = ["sub_syncTol"]
    static let strs = ["audioLang", "sub_font", "sub_color", "sub_bg", "sub2_color", "sub2_pos", "mdblistKey"]
    private static var d: UserDefaults { .standard }

    /// The synced keys this device has a value for.
    static func local() -> [String: PrefVal] {
        var r: [String: PrefVal] = [:]
        for k in bools where d.object(forKey: k) != nil { r[k] = .b(d.bool(forKey: k)) }
        for k in nums + ints where d.object(forKey: k) != nil { r[k] = .n(d.double(forKey: k)) }
        for k in strs { if let s = d.string(forKey: k) { r[k] = .s(s) } }
        return r
    }

    /// Writes the profile's values into this device's store (only the ones that differ, so no change storm).
    static func apply(_ p: [String: PrefVal]) {
        for (k, v) in p {
            switch v {
            case .b(let x) where bools.contains(k): if d.object(forKey: k) == nil || d.bool(forKey: k) != x { d.set(x, forKey: k) }
            case .n(let x) where ints.contains(k): if d.object(forKey: k) == nil || d.integer(forKey: k) != Int(x) { d.set(Int(x), forKey: k) }
            case .n(let x) where nums.contains(k): if d.object(forKey: k) == nil || d.double(forKey: k) != x { d.set(x, forKey: k) }
            case .s(let x) where strs.contains(k): if d.string(forKey: k) != x { d.set(x, forKey: k) }
            default: break
            }
        }
    }

    /// Another profile is opened: what the previous one left in this device's store must not become this one's settings.
    static func clearOthers(_ p: [String: PrefVal]) {
        for k in bools + nums + ints + strs where p[k] == nil && d.object(forKey: k) != nil { d.removeObject(forKey: k) }
    }

    /// The MDBList key belongs to the profile: its own ratings key, else the key of its MDBList login, else none.
    static func applyRatingsKey(_ p: Profile) {
        if case .s? = p.prefs["mdblistKey"] { return }   // `apply` has written it
        let k = p.trackerSecrets["mdblist"]?.token ?? ""
        if k.isEmpty { d.removeObject(forKey: "mdblistKey") } else { d.set(k, forKey: "mdblistKey") }
    }

    /// The profile's prefs with this device's values on top (nil = nothing new to upload).
    static func captured(_ prefs: [String: PrefVal]) -> [String: PrefVal]? {
        let merged = prefs.merging(local()) { _, new in new }
        return merged == prefs ? nil : merged
    }
}

extension Profile {
    /// true once the user has moved a Home row or switched one on or off: from then on the rows are shown exactly in the saved order (APP_SPEC 4.5).
    var rowsCustom: Bool {
        get { prefs["rowsCustom"] == .b(true) }
        set { if newValue { prefs["rowsCustom"] = .b(true) } else { prefs.removeValue(forKey: "rowsCustom") } }
    }
    /// A tracker was linked (secret) or unlinked (nil). The MDBList login is also the key of the extra ratings.
    mutating func setTracker(_ svc: String, _ secret: TrackerSecret?) {
        let old = trackerSecrets[svc]?.token
        trackerSecrets[svc] = secret
        guard svc == "mdblist" else { return }
        if let secret { prefs["mdblistKey"] = .s(secret.token) }
        else if let old, prefs["mdblistKey"] == .s(old) { prefs.removeValue(forKey: "mdblistKey") }
    }
}
