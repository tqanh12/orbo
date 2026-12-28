<div align="center">

<img src="docs/icon-rounded.png" width="112" alt="Orbo icon">

# Orbo

**Everything you watch, in orbit.**

A cinematic streaming app for the add-ons you already use. Rows that know your taste, profiles for everyone at home, and a player that stays out of the way.

[![Website](https://img.shields.io/badge/Website-tqanh12.github.io%2Forbo-5B5BF0?style=for-the-badge)](https://tqanh12.github.io/orbo/)
[![Web app](https://img.shields.io/badge/Web%20app-Open-1c1c2e?style=for-the-badge)](https://orbo-tv.pages.dev)

![iOS](https://img.shields.io/badge/iOS%20%2F%20iPadOS-Swift%20%2B%20SwiftUI-5B5BF0?style=flat-square)
![Android](https://img.shields.io/badge/Android%20%2B%20TV-Kotlin-5B5BF0?style=flat-square)
![Web](https://img.shields.io/badge/Web-Vite%20%2B%20TypeScript-5B5BF0?style=flat-square)
![Stremio add-ons](https://img.shields.io/badge/Stremio-add--on%20protocol-5B5BF0?style=flat-square)

<img src="docs/readme/hero.webp" alt="Orbo on iPad and iPhone" width="860">

</div>

## Features

| | |
|---|---|
| **Rows made for you** | Cinesense, Orbo's own engine, builds rows from what you rate, love or skip, plus Top 10 and trending rows. |
| **Profiles for everyone** | Each profile has its own language, add-ons, history, kids mode (max age) and optional PIN. |
| **A player that stays out of the way** | Native AVPlayer for MP4/HLS, mpv for MKV and big high-bitrate files, two subtitle languages with timing offset, audio tracks, skip intro. |
| **Your language, live** | Change the app language and every Cinesense row follows. |
| **One account, every screen** | Sign in once (email or Google). Profiles, add-ons, progress and settings follow you via Supabase. |
| **Trackers in sync** | Trakt, Simkl and MDBList keep Continue Watching and My List up to date. |
| **Made for the living room** | Android TV layout built for the remote, with trailers in the hero and focused card. |
| **Downloads and external players** | Offline downloads with subtitles on iOS; Outplayer, VLC and Infuse on web. |

<p align="center">
  <img src="docs/readme/rows.webp" width="230" alt="Personalised rows">
  <img src="docs/readme/vi.webp" width="230" alt="Orbo in Vietnamese">
  <img src="docs/img/profiles.webp" width="230" alt="Profiles">
</p>

<p align="center">
  <img src="docs/readme/tv-rail.webp" width="420" alt="Orbo TV, side rail">
  <img src="docs/readme/tv-top.webp" width="420" alt="Orbo TV, top bar">
</p>

<p align="center"><sub>Films shown: open movies © Blender Foundation (<a href="https://creativecommons.org/licenses/by/4.0/">CC BY</a>) and Sita Sings the Blues by Nina Paley (<a href="https://creativecommons.org/publicdomain/zero/1.0/">CC0</a>). Pictures cropped, titles set in our own fonts. <a href="docs/readme/CREDITS.md">Picture credits</a></sub></p>

## Get Orbo

| Platform | How |
|---|---|
| **iPhone / iPad** | Sideload the [IPA](https://github.com/tqanh12/orbo/releases/download/stable/Orbo.ipa), or add the source `https://tqanh12.github.io/orbo/source.json` to Feather, SideStore, AltStore or LiveContainer (AltStore: [one tap](altstore://source?url=https://tqanh12.github.io/orbo/source.json)). |
| **Android** | [Download the APK](https://github.com/tqanh12/orbo/releases/download/latest-android/Orbo-android.apk) |
| **Android TV** | [Download the TV APK](https://github.com/tqanh12/orbo/releases/download/latest-androidtv/Orbo-androidtv.apk) |
| **Web** | [orbo-tv.pages.dev](https://orbo-tv.pages.dev), nothing to install. Streams open in an external player. |
| **Apple TV** | [Download the IPA](https://github.com/tqanh12/orbo/releases/download/appletv/OrboTV.ipa), unsigned: sign it with TVSign, then install it on your Apple TV. |

Orbo does not host or provide any content. Install the catalog, stream and subtitle add-ons you already use.

## Repository layout

| Path | What |
|---|---|
| `Sources/Orbo` | iOS / iPadOS app (the reference implementation) |
| `Sources/OrboTV` | tvOS app |
| `android/` | Android and Android TV app |
| `web/` | Web app (Vite + TypeScript, no internal player) |
| `docs/` | Landing page, privacy policy, AltStore source, [`APP_SPEC.md`](docs/APP_SPEC.md) behaviour spec |
| `supabase/` | Database schema for accounts and sync |
| `.github/workflows/` | CI that builds the unsigned IPA, APKs and tvOS app |

Logic is identical on every platform: the iOS app is the reference, and a change on one platform is mirrored on the others and in `APP_SPEC.md`.

## Build and setup

- **iOS:** the project is generated with XcodeGen (`project.yml`), so no Mac is needed locally. GitHub Actions (`macos-latest`) builds an unsigned IPA; re-sign it with Feather or KSign using your own certificate.
- **Accounts and sync (optional):** free Supabase project, see [`SETUP.md`](SETUP.md). Without it the app runs local-only.
- **Web:** `cd web && npm install && npm run dev`, details in [`web/README.md`](web/README.md).
- **Default add-ons:** Cinesense (personalised catalogs, Orbo's own add-on) and OpenSubtitles. Add a stream add-on in Profile > Add-ons.
- **Other platforms:** notes in [`PORTS.md`](PORTS.md) and [`docs/ANDROID_PARITY.md`](docs/ANDROID_PARITY.md).

## Support Orbo

Orbo is free and has no paid plans. If you like it, you can chip in toward server costs through [GitHub Sponsors](https://github.com/sponsors/tqanh12).

## Trakt

Orbo uses Trakt but is not endorsed or certified by Trakt.

Linking Trakt is optional and per profile (OAuth with PKCE, no client secret). Orbo reads your watch history and in-progress titles so they show in Continue Watching, and writes back what you watch, your ratings and your My List. Disconnect any time in Settings > Tracking, or revoke Orbo at [trakt.tv/oauth/authorized_applications](https://trakt.tv/oauth/authorized_applications). [Privacy policy](https://tqanh12.github.io/orbo/privacy) · [Terms](https://tqanh12.github.io/orbo/terms)

## License

Personal project, all rights reserved unless stated otherwise.
