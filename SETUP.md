# Orbo setup (Supabase accounts + sync)

Free tier is enough. Without Supabase the app still works in local-only mode.

1. **Create a project** at https://supabase.com → New project (any region, note the database password).
2. **Run the schema:** SQL Editor → paste `supabase/schema.sql` → Run.
3. **Auth settings** (Authentication → Providers → Email): keep Email enabled. "Confirm email" is optional:
   on = users must click the email link before signing in, off = instant sign-in.
4. **Redirect URL:** Authentication → URL Configuration → Redirect URLs → add `orbo://auth`
   (needed for the confirmation and password-reset links to open the app).
5. **Keys:** Project Settings → API → copy the Project URL and the `anon` public key.
6. **Give them to the build:** GitHub repo → Settings → Secrets and variables → Actions → New secret:
   - `SUPABASE_URL` = Project URL
   - `SUPABASE_ANON_KEY` = anon public key
   - `TMDB_KEY` = TMDB API key (optional, for trending/platform rows)

   The workflow injects them into `Config.swift` at build time. Never use the `service_role` key.
7. Push to `main` (or run the workflow manually); the IPA is published at
   https://github.com/tqanh12/orbo/releases/download/latest/Orbo.ipa

## Notes
- Row-level security: every user only sees their own profiles (profile, language, subtitles, addons, Cinesense token, watchlist, favorites, history).
- The session refresh token is kept in the iOS Keychain; the Cinesense admin secret too.
- The anon key and URL end up inside the IPA. That is normal for Supabase; RLS is what protects the data.
