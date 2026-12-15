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

## Trạng thái 2026-12-14 (tạm dừng, chờ lệnh Cane)
Đã merge: #136-#146 (tab bar zIndex, Search OOM, detail/Home/Profile tweaks, density scaling, switch xanh). Nhánh có thêm: LogoTone ngưỡng spec.
Còn lại: player (parental guide, safe margin ~8.6%, thanh seek mảnh thumb oval, nút cast, panel phụ đề 3 cột + toggle Bilingual cuộn được + lọc orderedSubs + mặc định Built-in), bilingual position đo từ đáy video (size 17, trắng/vàng nghiêng), Profile tab spacing, Search placeholder, blur thật, MDBList/Trakt/Simkl, notifications, Android TV.
Build: gradle compileDebugKotlin với ANDROID_HOME=/home/user/asdk --max-workers=2; keystore cố định android/app/orbo-fixed.jks.


## Trạng thái 2026-12-15 (build acef0af → mới nhất)
Đã khớp iOS: hero Top 10 (★, mặc định topMovies+topSeries), Debrid trong Content & Discovery, Usenet qua TorBox, lọc "Chỉ phim đã ra" (TMDB release_dates US type 3 → DE → release_date; cache 30 ngày), hàng <5 phim ẩn, poster dự phòng metahub, đồng bộ trackerSecrets/debridKeys theo profile, khung kính chọn profile, menu bấm giữ neo theo poster, slider/Settings kiểu iOS, Addons kéo ≡.
Số rank Top 10: đáy viền ngoài cao hơn đáy poster 0,092 × bề rộng poster (đo trên ảnh iOS), không khớp đáy.
LocalConfiguration.screenWidthDp/HeightDp đã được scale cùng LocalDensity (MainActivity) để mọi phép tính bề rộng đúng.
Chưa làm: Jellyfin/Emby/file, blur tab bar + thanh trên, tự đồng bộ phụ đề, Forced, chọn màu tự do, zoom từ poster, kiểm Next/Aspect/Cast.
