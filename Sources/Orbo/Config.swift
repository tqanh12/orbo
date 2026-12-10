import Foundation

/// Backend configuration lives here only. Leave `supabaseURL` empty to run fully local
/// (account + profiles stored on the device). Fill both values to enable sync.
/// The anon key is public by design; data is protected by row-level security (supabase/schema.sql).
enum Config {
    static let supabaseURL = ""      // e.g. "https://xxxx.supabase.co"
    static let supabaseAnonKey = ""  // anon / publishable key
    /// Injected by CI from the GitHub secret TMDB_KEY (placeholder is replaced at build time).
    static let tmdbKeyRaw = "__TMDB_KEY__"
    static var tmdbKey: String { tmdbKeyRaw.hasPrefix("__") ? "" : tmdbKeyRaw }
}
