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
| Account: devices + password (APP_SPEC 9.10) | Devices.swift DevicesView/ChangePasswordView | Devices.kt, Settings.kt DevicesPage/PasswordPage | ported 18/12 (TV: hello only) |
| Player | PlayerScreen.swift | Player.kt | iOS layout: lock + back top right, title/episode, slider with scrub bubble, icon row, centre 10s buttons, own subtitle engine (bilingual), panels, gestures (double tap, drag seek/brightness/volume), skip intro/next episode, IntroDB |
| App icon | AppIcon.appiconset | mipmap-anydpi-v26 | iOS orb icon |

Open (not yet ported): parents guide, MDBList extra ratings, Trakt/Simkl linking, notifications scan, Jellyfin/Emby, audio language preference, subtitle auto-sync, SDH strip, subtitle style page.

## Trạng thái 2026-12-14 (tạm dừng, chờ lệnh Cane)
Đã merge: #136-#146 (tab bar zIndex, Search OOM, detail/Home/Profile tweaks, density scaling, switch xanh). Nhánh có thêm: LogoTone ngưỡng spec.
Còn lại: player (parental guide, safe margin ~8.6%, thanh seek mảnh thumb oval, nút cast, panel phụ đề 3 cột + toggle Bilingual cuộn được + lọc orderedSubs + mặc định Built-in), bilingual position đo từ đáy video (size 17, trắng/vàng nghiêng), Profile tab spacing, Search placeholder, blur thật, MDBList/Trakt/Simkl, notifications, Android TV.
Build: gradle compileDebugKotlin với ANDROID_HOME=/home/user/asdk --max-workers=2; khoá ký lấy từ biến môi trường ORBO_KEYSTORE_* (CI: GitHub Secrets), không còn keystore trong repo.


## Trạng thái 2026-12-15 (build acef0af → mới nhất)
Đã khớp iOS: hero Top 10 (★, mặc định topMovies+topSeries), Debrid trong Content & Discovery, Usenet qua TorBox, lọc "Chỉ phim đã ra" (TMDB release_dates US type 3 → DE → release_date; cache 30 ngày), hàng <5 phim ẩn, poster dự phòng metahub, đồng bộ trackerSecrets/debridKeys theo profile, khung kính chọn profile, menu bấm giữ neo theo poster, slider/Settings kiểu iOS, Addons kéo ≡.
Số rank Top 10: đáy viền ngoài cao hơn đáy poster 0,092 × bề rộng poster (đo trên ảnh iOS), không khớp đáy.
LocalConfiguration.screenWidthDp/HeightDp đã được scale cùng LocalDensity (MainActivity) để mọi phép tính bề rộng đúng.
Chưa làm: Jellyfin/Emby/file, blur tab bar + thanh trên, tự đồng bộ phụ đề, Forced, chọn màu tự do, zoom từ poster, kiểm Next/Aspect/Cast.
## Trạng thái 2026-12-15 (loại Cane báo trên máy thật, sau build 8ad1beb)
Đã sửa (nhánh handoff, đợi build mới):
- Khoá xoay: app khoá portrait, chỉ player tự xoay ngang (SENSOR_LANDSCAPE), thoát về portrait.
- Profile tab = hub như iOS (avatar+tên+email+Switch; Settings→SettingsHubPage, Addons, Tracking, Watch history, Hidden, Sign out).
- Bo góc: khung 1 dòng = viên thuốc (CapsuleShape), nhiều dòng 20 dp; divider thụt cả đầu+đuôi.
- Menu rate (Detail/Continue): thêm icon thumbs down/up/heart như iOS (MenuItem.icon).
- MDBList: verify key qua API (đúng như iOS), key sai thì không hiện "key set", khoá các toggle điểm.
- Mặc định phụ đề = giá trị Cane đang dùng: song ngữ BẬT, chính 20/99% outline+bóng nền 0 vị trí 5%, phụ 2: below, vàng, nghiêng, không đậm, cỡ 18 (mirror iOS SubtitleStyle/PlayerScreen).
- Kéo addon: DisposableEffect huỷ dragBase khi hàng dispose / đổi profile (lỗi "kẹt tô xanh").
- Tên catalog: fallback `App.rowLabel`, không hiện key thô `type · id`.
Chưa đụng (đã chốt chờ lệnh khác): blur thật, auto-sync phụ đề, forced subs, zoomID, external sources, kiểm Next/Aspect/Cast.


## 2026-12-15 tối
Android thêm: Nguồn ngoài (Jellyfin/Emby đăng nhập + duyệt + phát file gốc + phụ đề ngoài; file/thư mục cục bộ qua SAF, phụ đề .srt/.vtt cùng tên), DetailMemo (mở lại chi tiết tức thì, tối đa 60) + dùng MetaPrefetch khi mở chi tiết, Toggle/Segmented giữ state, hàng Top 10 không bị đẩy khi bật tiêu đề, phụ đề phụ có thể là track nhúng (đổi 2 1).
Chưa: blur tab bar/thanh trên, tự đồng bộ phụ đề, Forced, màu tự do, chọn video từ Ảnh.

## 2026-12-15 khuya
Thêm: blur thật cho tab bar (thư viện haze, API 31+; thấp hơn thì mờ nhẹ), tab bar phone = viên thuốc đầy đủ, mỏng hơn, mục chọn dạng viên thuốc, cùng màu tablet; kính chọn profile trên tablet ôm các profile; khung xem trước phụ đề = chữ nhật bo góc; tự đồng bộ phụ đề (SubAlign.bestOffset, nghe track nhúng, dấu offset Android ngược iOS); Forced subtitles; chọn màu tự do (ô cầu vồng trong Giao diện phụ đề → Màu chữ/Màu nền, trên iOS là ColorPicker ở cùng chỗ).
Chưa: blur thanh trên cùng, chọn video từ Ảnh.

## 2026-12-17
Android thêm: Plex trong Nguồn ngoài (đăng nhập PIN plex.tv qua trình duyệt, tự thêm mọi máy chủ, chọn connection local → remote → relay, duyệt thư viện phim/series, phát file gốc + phụ đề rời srt/vtt), giống iOS `Plex.swift` (APP_SPEC mục 10).

## Android TV (18/12)
Flavor `tv` (package `app.orbo.tv`, release `latest-androidtv`), đặc tả APP_SPEC 16. Đã có: bảo vệ màn hình Orbo (16.9), kênh Tiếp tục xem, QR/nhập tay đăng nhập, chọn profile + PIN, Home kiểu Netflix TV (bar trên cùng, hero lớn, thẻ ngang + trailer trong thẻ, focus cố định trái, Top 10 số viền rỗng sau poster), chi tiết + tập + chọn stream, tìm kiếm kiểu Netflix (bàn phím một hàng, thể loại), Danh sách, cài đặt rút gọn, link Trakt/Simkl/MDBList/WeTrakr + add-on + debrid qua QR, player điều khiển bằng remote. Chưa có trên TV: trang người/công ty, nguồn ngoài (Plex/Jellyfin), tải xuống (cố ý bỏ), thông báo.
