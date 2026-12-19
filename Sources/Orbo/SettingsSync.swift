import Foundation

/// Settings sync (Cane 19/12, APP_SPEC 9.11): every setting follows the profile through the account to every device and
/// platform, EXCEPT the language, which each device keeps for itself (`devLang.<profileId>`).
/// The screens keep reading/writing their usual UserDefaults keys; this copies those keys into `Profile.prefs`
/// (upload rides on the normal 4 s profile save, no extra request) and writes the profile's values back when a
/// profile is picked or the account is pulled. Same key names on Android (SharedPreferences) and web.
/// Left out on purpose: the external player (apps differ per platform), notifications (OS permission per device),
/// download/storage settings and TV-only layout switches.
enum SettingsSync {
    static let bools = ["autoNext", "autoSkipIntro", "showTitles", "hideSubStreams", "askDownloadSubs", "sub_autoSync", "sub_stripSDH",
                        "sub_forced", "sub_bold", "sub_outline", "sub_shadow", "sub2_bold", "sub2_italic", "bilingual"]
    static let nums = ["subSize", "subPos", "sub2_size", "sub_textOp", "sub_bgOp"]
    static let ints = ["sub_syncTol"]
    static let strs = ["audioLang", "sub_font", "sub_color", "sub_bg", "sub2_color", "sub2_pos"]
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

    /// The profile's prefs with this device's values on top (nil = nothing new to upload).
    static func captured(_ prefs: [String: PrefVal]) -> [String: PrefVal]? {
        let merged = prefs.merging(local()) { _, new in new }
        return merged == prefs ? nil : merged
    }

    // MARK: language per device
    static func langKey(_ id: UUID) -> String { "devLang.\(id.uuidString)" }
}
