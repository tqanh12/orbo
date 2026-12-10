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
