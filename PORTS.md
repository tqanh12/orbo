# Orbo on other platforms (plan, nothing here is built yet)

## Android phone/tablet
- Today: the web app (`web/`) is installable from Chrome ("Add to Home screen"). The player option "Android" opens streams with a system VIEW intent, so VLC / MX Player / Just Player can pick them up.
- Decision needed: native app (Kotlin + Compose, ExoPlayer/libmpv, real internal player) vs. a Capacitor wrapper around `web/` (fast, but Google sign-in must go through the system browser + deep link, and there is still no internal player). Recommendation: Compose app later; PWA is enough for now.

## Apple TV (tvOS)
- Reuse the Swift model/addon/Supabase/Cinesense code (`Backend`, `AddonClient`, `Cinesense`, `Models`, `Loc*`) in a new tvOS target in `project.yml`; UI needs a focus-engine redesign (rows + hero, no touch gestures). Playback: AVPlayer for MP4/HLS; MPVKit has tvOS builds for MKV.
- Needs a Mac-less build: GitHub Actions `macos-latest` with the tvOS SDK; sideloading tvOS needs a developer account (Feather/KSign cannot install on Apple TV), so this is blocked on a paid account decision.

## Android TV
- Native Kotlin + Compose for TV (Leanback-style rows), ExoPlayer (+ libmpv for MKV), Supabase REST + Cinesense via the same endpoints as `web/src/*.ts`. Sideload by APK, free.

Shared contract for all ports: `profiles` table rows (schema in `supabase/schema.sql`), Cinesense `/api/app/profiles`, `/api/:token/history`, `/api/:token/metas`, `?lang=`.
