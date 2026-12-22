# Orbo

Personal iOS/iPadOS streaming app on top of the Stremio addon protocol. Netflix-style UI, personal use only.

## Technical decisions
- **Language/UI:** Swift + SwiftUI, iPhone and iPad. Project generated with XcodeGen (`project.yml`), so no Xcode/Mac is needed locally.
- **Player:** AVPlayer is the primary player; KSPlayer is the fallback for formats AVPlayer can't handle.
- **Default addons:** Cinesense (https://cinesense-eta.vercel.app/, own catalog/recommendations addon) and OpenSubtitles.
- **Build:** GitHub Actions (`macos-latest`) builds an **unsigned IPA** (artifact `Orbo-unsigned-ipa`). Re-sign it yourself with Feather/KSign using your UDID certificate.
- **Branding:** name Orbo, glowing orb logo, dark blue-purple main colour.

## Current milestone
Skeleton only: logo intro, login, profile picker, Home (top bar hides on scroll down, full-bleed hero) and a 4-tab bar (Home, Library, Search, Profile). No player or addon logic yet.

## Setup
- **Supabase (optional sync):** run `supabase/schema.sql` in the SQL editor, then fill `Sources/Orbo/Config.swift` (URL + anon key). Empty = local-only mode.
- **Cinesense:** enter the admin secret in the app (new-profile sheet or Profile settings). It is never stored in the repo.
- **Streams:** add a stream addon (manifest URL) in Profile → Addons; Cinesense/OpenSubtitles don't provide streams.

## Status
Done: intro, poster slideshow, login, profiles (language, subtitles), addon layer, Cinesense link + history + favorites, Home/Detail/Library/Search, downloads (direct HTTP), AVPlayer with dual subtitles. Not done: KSPlayer fallback (not integrated yet), torrent/debrid streams.

## Trakt
Orbo uses Trakt but is not endorsed or certified by Trakt

Linking Trakt is optional and per profile (OAuth with PKCE, no client secret). Orbo reads your Trakt watch history and in-progress titles so they show in Continue Watching, and writes back what you watch, your ratings and your My List (watchlist). Disconnect any time in Settings > Tracking; you can also revoke Orbo at trakt.tv/oauth/authorized_applications. Privacy policy: https://tqanh12.github.io/orbo/privacy
