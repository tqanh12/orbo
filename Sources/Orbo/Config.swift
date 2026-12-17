import Foundation

/// Build-time configuration. CI replaces the placeholders from GitHub secrets
/// (SUPABASE_URL, SUPABASE_ANON_KEY, TMDB_KEY). You can also type the values here for a local build.
/// Empty Supabase URL = fully local mode (account + profiles stay on the device).
/// The anon key is public by design; data is protected by row-level security (supabase/schema.sql).
enum Config {
    private static func clean(_ s: String) -> String { s.hasPrefix("__") ? "" : s.trimmingCharacters(in: .whitespacesAndNewlines) }
    static var supabaseURL: String { clean("__SUPABASE_URL__") }
    static var supabaseAnonKey: String { clean("__SUPABASE_ANON_KEY__") }
    /// iOS OAuth client ID from Google Cloud (public identifier). Empty = Google button falls back to the Supabase web flow.
    static var googleIOSClientID: String { let c = clean("__GOOGLE_IOS_CLIENT_ID__"); return c.isEmpty ? "139353072678-lkg3e6m82rkbtsjhku9lhhikf7rrltms.apps.googleusercontent.com" : c }
    static var tmdbKey: String { clean("__TMDB_KEY__") }
    /// WeTrakr app key (public client id, made in WeTrakr Settings > API). CI fills it from the WETRAKR_CLIENT_ID secret.
    static var wetrakrClientID: String { clean("__WETRAKR_CLIENT_ID__") }
}
