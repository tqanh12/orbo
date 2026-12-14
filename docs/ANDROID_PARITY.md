# Android parity checklist (iOS = reference)

Each row: iOS source -> Android file, and whether values were ported 1:1.

| Screen | iOS | Android | State |
|---|---|---|---|
| Intro | IntroView.swift | Intro.kt | ported (slot aligned on first text baseline, -2.5) |
| Profile picker | Gate.swift, ProfileBackdrop.swift | Gate.kt | ported; sheet height measured, title block always above sheet; order by `createdAt` (new key in profile JSON) |
| Home top bar | HomeView.swift HomeTopBar | Home.kt | transparent at top, glass = regular material approx. (0.62 + bg 0.35) * opacity(y/120) |
| Top 10 numerals | Top10.swift Top10Row | Home.kt RankNumber | glyph baseline on poster bottom, overlap 0.27w (0.52w for 10) |
| Home rows | HomeView.swift | Home.kt RowMemo | rows keep their items in memory, first frame from disk cache |
| Detail | DetailView.swift (IMG_3474) | Detail.kt | header 360, gradient centre->bg, logo 240x80, meta row, genres in light colour, Play (+Download for films), 3-line overview + show more, cast, My List / Rate, underlined tabs, season menu pill, episode rows 134x76 |
| Profile tab | ProfileSettings.swift profileHome | Settings.kt ProfileTab | grouped rows with circle icons |
| Player | PlayerScreen.swift | Player.kt | iOS layout: lock + back top right, title/episode, slider with scrub bubble, icon row, centre 10s buttons, own subtitle engine (bilingual), panels, gestures (double tap, drag seek/brightness/volume), skip intro/next episode, IntroDB |
| App icon | AppIcon.appiconset | mipmap-anydpi-v26 | iOS orb icon |

Open (not yet ported): parents guide, MDBList extra ratings, Trakt/Simkl linking, notifications scan, Jellyfin/Emby, audio language preference, subtitle auto-sync, SDH strip, subtitle style page.
