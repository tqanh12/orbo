# Orbo – Đặc tả đầy đủ app iOS (để làm bản Android giống hệt)

> Nguồn: code thật trong `Sources/Orbo/*.swift` (repo `tqanh12/orbo`, nhánh `main`), đọc trực tiếp – mọi con số (thời lượng, easing, kích thước, TTL, ngưỡng) lấy từ code, không đoán.
> Mục tiêu: bản Android (Kotlin + Compose, thư mục `android/`) có **cùng chức năng, giao diện, hiệu ứng, cache, cử chỉ** như iOS.
> Trạng thái: **chỉ là tài liệu**. Chưa code Android thêm gì; chờ lệnh của Cane.
> Quy ước đơn vị: iOS "pt" ≈ Android "dp"; chữ "pt" font ≈ "sp". Phần ghi "Android:" là gợi ý ánh xạ.

## Mục lục
1. Nền tảng, theme, dữ liệu, cache
2. Mạng, Supabase, Addon Stremio, Cinesense, Remote config
3. Khởi động, Intro, Đăng nhập, Chọn profile (tạo profile, PIN, avatar)
4. Thanh tab, Home, các hàng, Top 10
5. Trang chi tiết, Người/Công ty, Chọn stream
6. Trình phát (engine, điều khiển, cử chỉ, phụ đề, skip intro)
7. Library & Tìm kiếm
8. Tải xuống, Thông báo, Tracking
9. Tab Profile & Cài đặt
10. Nguồn ngoài: Jellyfin / Emby / Plex / file
11. Ngôn ngữ giao diện
12. Gợi ý kiến trúc Android
13. So sánh Android hiện tại vs iOS (bảng 46 mục)
14. Thứ tự làm đề xuất
15. Ghi chú còn thiếu

---
## 1. Nền tảng, theme, dữ liệu, cache

### 1.1 Cấu hình build (`Config.swift`)
- `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `TMDB_KEY` được CI thay vào lúc build (GitHub secrets). Supabase URL rỗng = chế độ local hoàn toàn (tài khoản + profile chỉ lưu trên máy).
- Google iOS client ID: `139353072678-lkg3e6m82rkbtsjhku9lhhikf7rrltms.apps.googleusercontent.com` (Android cần Web client ID riêng + SHA-1 của keystore). Google **Web** client ID (công khai, dùng cho web qua Google Identity Services + Supabase `signInWithIdToken`; Android cũng dùng ID này làm `serverClientId`): `139353072678-go1nm5i7ipcbjem5kbat5n9jrm46v6hv.apps.googleusercontent.com`.
- Bundle ID iOS: `app.orbo.Orbo`. URL scheme đăng nhập: `orbo://auth`.
- Cinesense base: `https://cinesense-eta.vercel.app`.

### 1.2 Theme (`Util.swift`) – màu cố định (chốt 18/12, mọi nền tảng)
Mọi chỗ có màu đều đọc **token** `Theme.*` (iOS `Theme` trong `Util.swift`, Android `Theme` trong `Theme.kt`, web biến CSS trong `:root` của `style.css`). **Không còn tuỳ chọn "Màu ứng dụng"** (6 preset 17/12 đã bỏ, Cane 18/12); tính năng theme sau này chỉ cần biến các token thành giá trị đổi được.
- **Bên trong app: trắng đen**: bg `#000000`, deep `#0E0E10`, surface `#1C1C20`, accent `#F2F2F2`, light `#D9D9D9`, text `#F5F5F5`, second `#9A9A9A`; chữ/icon trên nền accent (nút chính, viên lọc đang chọn, ✓ tập đã xem) = **đen** (`onAccent`).
- **Giữ tím xanh gốc** ở: **icon app** (iOS AppIcon, Android launcher + `ic_orb`, web icon-180/192/512 = icon gốc trước 17/12), **intro** (3.2), **công tắc bật/tắt** (`brand` `#4658F0`, núm trắng; iOS `SwitchToggleStyle(tint:)` ở gốc + `UISwitch.appearance`, Android `AccentSwitch`/`IosSwitch`, web `.sw.on`), **thanh tiến độ "Xem tiếp"** và thanh tiến độ tập (gradient "di sản" `#4658F0 → #8A4DFF`).
- Link **"Đổi profile"** trong Cài đặt: **trắng**, gạch chân (Cane 18/12).
- Nền cửa sổ Android / theme-color web: đen.
- App luôn **dark mode** (`preferredColorScheme(.dark)`).
- Placeholder khi tải: "thở" – opacity 1 ↔ 0.45, `easeInOut` 0.9 s, lặp vô hạn, autoreverse (`Pulse`).
- Toast: viên thuốc (Capsule) nền `ultraThinMaterial`, viền trắng 15%, chữ footnote semibold, rơi từ trên xuống (`move(edge: .top)` + fade), spring(response 0.35, damping 0.85), tự tắt sau **2.2 s**, kèm haptic success. Không chặn chạm.

### 1.3 Haptics (`Polish.swift`)
- `tap` = impact light (mặc định); `tick` = impact rigid cường độ 1 (generator giữ sống + `prepare()` để bắn tức thì giữa lúc kéo thanh tua); `select` = selection changed; `success` = notification success.
- Android: `HapticFeedbackConstants` (CONFIRM/CLOCK_TICK/CONTEXT_CLICK) hoặc `VibrationEffect.createPredefined(EFFECT_TICK/CLICK)`.

### 1.4 Mô hình dữ liệu (`Models.swift`)
- **Meta**: id, type (`movie`/`series`), name, poster, background, logo, description, releaseInfo, imdbRating, runtime, year, originalName (tên gốc chưa dịch, dùng xếp hạng search), genres[], cast[], videos[] (Video: id `tt:S:E`, season, episode, title, released, thumbnail, overview), `fromCinesense` (text đã được bản địa hóa theo ngôn ngữ profile). `imdbID` = phần trước dấu `:` đầu tiên. Giải mã **lenient** (string/int/double lẫn lộn, `Lossy` để phần tử hỏng không làm hỏng cả list).
- **Meta.merged(with:)**: ghép dữ liệu nhiều addon cho cùng 1 title. Nếu nguồn kia là Cinesense thì logo/description/genres/name của Cinesense **thắng**; còn lại chỉ điền chỗ trống (poster, background, logo, description, releaseInfo, imdbRating, runtime, year, genres, cast); danh sách tập = **hợp** theo id.
- **Addon**: id, name, base URL, catalogs[] (type, id, name, searchable, searchOnly, requiresExtra), provides[] (catalog/meta/stream/subtitles), builtin, disabled, about, logo. Hai addon dựng sẵn: **OpenSubtitles** (`https://opensubtitles-v3.strem.io`, chỉ subtitles) và **Cinemeta** (`https://v3-cinemeta.strem.io`, catalog top movie/series + meta) – Cinemeta luôn được cộng thêm vào danh sách addon hiệu lực và bị ẩn khỏi catalog/tìm kiếm khi user đã có addon riêng.
- **StreamItem**: addon, name, detail, url, infoHash, subs[], filename, videoSize, videoHash, headers. `playable` = URL http/https. (torrent infoHash không hỗ trợ; có toggle P2P mặc định tắt.)
- **SubItem**: id, url, lang, addon, `matched` (sub ngoài trùng tên file stream), headers, `stream` (do chính addon stream gửi → hiển thị "Unknown", luôn đứng đầu), `bitmap` (PGS/VobSub), `forced`.
- **Profile** (đồng bộ lên Supabase): id(UUID), name, language, primarySub, secondarySub, preferredSubs[] (thứ tự ưu tiên; `subPriority` = preferredSubs hoặc [primary, secondary]), cinesenseToken, appKey, cinesenseNote, addons[], stream (StreamPrefs), lastLinks{videoID→url cuối}, seriesPicks{imdb→SeriesPick} (5.6a), watchlist[], favorites[], history[] (tối đa 200), pending[] (sự kiện chưa gửi Cinesense), hue, kid, kidMaxAge(12), homeRows[], subOffsets{}, avatar (index; random 12..<28 khi tạo), pin (4 số), showTypeSuffix, onlyReleased(false – mặc định TẮT trên mọi nền tảng, Cane 15/12), hidden[], heroKeys[], ratings{id→1/2/3}, libSort("added"), posterScale(1.2; sàn 1.05), onlyPreferredSubs, continuePortrait(true), autoSubs(true), preferLooseSubs(true), searchRows[], linkedServices[].
- **HistItem**: videoID (`tt123` hoặc `tt123:1:2`), imdb, type, name, poster, watchedAt (ms), position/duration (giây), completed, favorite?, rating? (1 không thích, 2 thích, 3 yêu, 0 xóa). `progress` = position/duration (≤1).
- **HomeRow**: key + on. Mặc định: `continue` on, `topMovies` on, `topSeries` on, `prov:337/9/1899/350` off (Disney+/Prime/Netflix… theo TMDB provider), `netflixMovies/netflixSeries` off. Key catalog addon: `cat:<addonId>|<type>|<catId>`. `homeRowsV`=3: profile cũ hơn bị reset về mặc định; sau đó `merged` giữ thứ tự user và thêm row mới.
- Mọi thay đổi profile gọi `update(p)` → lưu local ngay (UserDefaults "profiles") + **debounce 4 s** rồi ghi Supabase (gộp nhiều thao tác thành 1 lần ghi). Khi app xuống nền (`scenePhase != active`) flush tất cả ngay.

### 1.5 Cache & giảm request (`Util.swift`, `Polish.swift`) – Android phải làm tương đương
1. **ResponseCache** (RAM + đĩa, thư mục `orbo-responses` trong Application Support, loại khỏi backup, KHÔNG để ở Caches vì hệ thống có thể xóa). Trả dữ liệu còn "tươi" mà không gọi mạng; khi mạng lỗi trả dữ liệu cũ (`stale`). TTL theo URL:
   - `/find/` (imdb→tmdb): 30 ngày; `/external_ids`, `/content_ratings`, `/release_dates`: 30 ngày
   - `/person/`, `/images`, `introdb`: 7 ngày
   - `/meta/series/`, `/season/`: **12 giờ** (phim bộ đang chiếu có tập mới)
   - `mdblist`: 24 giờ
   - `/meta/…`, TMDB movie/tv chi tiết: **7 ngày**
   - `trending`, `discover`: 6 giờ
   - mặc định (catalog…): **3 giờ**
   - RAM giữ ≤400 mục (quá thì bỏ ngẫu nhiên một nửa); ghi đĩa atomic; cứ 60 lần ghi thì `prune`: nếu >**120 MB** xóa file cũ nhất xuống còn 75%.
2. **Inflight**: các GET giống hệt nhau đang chạy cùng lúc dùng chung 1 request.
3. **URLCache** ảnh: 64 MB RAM + 600 MB đĩa. Giới hạn RAM của mọi cache + dọn khi vào nền: xem **6.12**.
4. **ImageLoader**: tải ngoài main thread, downsample theo kích thước hiển thị (`maxPixel`), cache RAM (NSCache, 300 ảnh), đĩa qua URLCache (`returnCacheDataElseLoad` – kể cả server đòi revalidate). `String.hiRes`: Metahub `/medium/`|`/small/` → `/big/`.
5. **Snapshots** (`Snap`): lưu hàng Home & hero trên đĩa để mở app là có hình ngay rồi mới làm tươi nền (key vd `hero-<profileId>-<lang>`).
6. **DetailMemo**: trang chi tiết đã mở trong phiên (theo ngôn ngữ, tối đa 60) mở lại tức thì, dữ liệu làm tươi ngầm.
7. **MetaPrefetch**: sau khi Home hiện, gom id của hero + 10 phim đầu của 4 catalog đầu → **1 request** `POST /api/:token/metas` (tối đa 50 id) tới Cinesense; lưu RAM + đĩa (`metasnap|id|lang`), rồi nạp logo & backdrop (1500 px) từng cái một cho Home mượt. Chỉ chạy lại sau **6 giờ** (mỗi profile+ngôn ngữ), bỏ qua với profile kid; endpoint lỗi → tắt hẳn cho phiên.
8. **Prefetch** lúc chiếu intro: nếu đã có profile (không kid) → nạp trước 3 hero (logo, backdrop có focus point, poster 300 px); chưa có thì làm nóng ảnh nền màn profile.
9. Gửi Cinesense: `saveMaxAge`/`saveFlags` có chữ ký "lần gửi thành công gần nhất" trong UserDefaults – không đổi thì **không gửi**.
10. Quy tắc dự án: luôn thiết kế tối thiểu request (gộp batch, khoảng làm tươi hợp lý, cache) miễn không hại UX.
11. Đổi ngôn ngữ profile = xóa sạch ResponseCache + URLCache, tải lại addon, tăng `reloadTick` để Home tải lại.

### 1.6 Mạng (`Net`)
- GET timeout 15 s (có `fresh` bỏ qua cache), POST/PUT/DELETE JSON timeout 30 s, lỗi HTTP ≥400 → exception.
## 2. Mạng, Supabase, Addon Stremio, Cinesense, Remote config

### 2.1 Supabase backend (`Backend.swift`) – GoTrue + PostgREST qua HTTP thường, không SDK
- Header: `apikey: <anon>`; `Authorization: Bearer <access token>` (key kiểu `sb_publishable_…` KHÔNG phải JWT: chỉ gửi trong `apikey`). Timeout 20 s. Lỗi mạng → `AuthFailure.network`.
- Refresh token lưu **Keychain** (`sb.refresh`) – Android: EncryptedSharedPreferences/Keystore. Access token chỉ giữ RAM.
- Khởi động: `restore()` = `POST /auth/v1/token?grant_type=refresh_token` → có email → `pull()`.
- `signIn`: `POST /auth/v1/token?grant_type=password`. `signUp`: `POST /auth/v1/signup?redirect_to=orbo://auth` (trả session ngay hoặc null = cần xác nhận email). `resetPassword`: `POST /auth/v1/recover?redirect_to=orbo://auth`. Google: `POST /auth/v1/token?grant_type=id_token` body `{provider:"google", id_token}`. `signOut`: `POST /auth/v1/logout`.
- Deep link `orbo://auth#access_token=…&refresh_token=…&type=recovery|signup`: recovery → mở sheet đặt mật khẩu mới (`PUT /auth/v1/user` với token đó); signup → nhận session. Android: intent-filter scheme `orbo` host `auth`.
- Mã lỗi map: `invalid_credentials`, `email_not_confirmed`, `user_already_exists`, `weak_password`, rate-limit/429, network, unavailable, other → thông báo đã dịch (`errInvalid`, `errNotConfirmed`, `errExists`, `errWeak`, `errRate`, `errNetwork`, `errUnavailable`, `errGeneric`).
- Dữ liệu: bảng `profiles` (id uuid lowercase, `data` JSON toàn bộ Profile, `updated_at`). Đọc `GET /rest/v1/profiles?select=data&order=updated_at.asc`; ghi `POST /rest/v1/profiles` với `Prefer: resolution=merge-duplicates,return=minimal`; xóa `DELETE …?id=eq.<uuid>`. Schema ở `supabase/schema.sql` (RLS).
- JSON Profile phải **tương thích chéo iOS/web/Android** (cùng tên khóa, decode lenient, thiếu khóa → mặc định). Khi profile đã tải về mà `lastProfileID` khớp → `lastLang` = ngôn ngữ profile.
- Pull-to-refresh Library: tải lại profile từ tài khoản, **bỏ qua** nếu còn thay đổi local chưa upload (`saveTasks` không rỗng).
- Local mode (không Supabase): email+SHA256 mật khẩu trong UserDefaults.

### 2.2 Addon Stremio (`AddonClient.swift`)
- `normalize(url)`: `stremio://`→`https://`, bỏ `/manifest.json`, bỏ `/` cuối.
- Manifest: `GET <base>/manifest.json`; riêng Cinesense thêm `?lang=<ngôn ngữ profile>&t=<giờ hiện tại>` (tránh cache CDN sai ngôn ngữ). `resources` có thể là string hoặc object. Catalog: `searchable` = có extra `search`; `searchOnly` = search bắt buộc; `requiresExtra` = có extra bắt buộc khác ngoài search (loại khỏi Home).
- Catalog: `<base>/catalog/<type>/<id>[/genre=…&search=…&skip=N].json`; Cinesense thêm `?lang=`. Qua `getCached` (TTL 3 h, Inflight). **Tìm kiếm không bao giờ cache** (`reloadIgnoringLocalCacheData`, timeout 25 s) để kết quả rỗng cũ không dính lại.
- `cachedCatalog`: trả trang đã lưu đĩa dù cũ để Home hiện ngay.
- Meta: hỏi mọi addon có `meta` song song, ghép theo thứ tự addon (`Meta.merged`); riêng series luôn hỏi thêm Cinemeta để không mất mùa mới/special.
- Stream: `<base>/stream/<type>/<id>.json`, song song mọi addon có `stream` (timeout 25 s), kết quả giữ **thứ tự addon**. `behaviorHints`: filename, videoHash, videoSize, `proxyHeaders.request` (header cho player). Stream thực chất là phụ đề (đuôi srt/ass/ssa/vtt/sub hoặc tên chứa `[subtitle`/`[sub]`) bị ẩn khỏi danh sách stream (cài đặt `hideSubStreams`, mặc định bật) và được đổi thành `SubItem` (`lang="und"`, `stream=true`); `matched` = tên file (bỏ đuôi, chỉ chữ+số, lowercase) trùng/là tiền tố tên video; sub khớp xếp trước. Sub nhúng trong stream bị lọc bớt nếu "lang" trông như tên release.
- Subtitles addon: `<base>/subtitles/<type>/<id>[/extra].json` (extra: videoHash, videoSize, filename…), timeout 20 s, song song, giữ thứ tự addon (= thứ tự sub trong UI).
- Thêm addon: nhập URL (hoặc `stremio://`) → tải manifest → thay nếu trùng base → nối cuối danh sách. `refreshAddons()` khi chọn profile: tải lại manifest của mọi addon không builtin + Cinesense, giữ cờ `disabled`.

### 2.3 Cinesense (`Cinesense.swift`) – addon riêng của Orbo
- Tạo link khi **tạo profile**: `POST /api/app/profiles` header `Authorization: Bearer <Supabase access token>`, body `{name, lang}` → `{token, appKey}`. Thử lại 1 lần sau `restore()` nếu token hết hạn. Xong tải manifest `base/<token>` và chèn vào **đầu** danh sách addon (builtin=true). Lỗi → `cinesenseNote` (có nút Thử lại ở Settings). Xóa profile → `DELETE /api/app/profiles/<token>` (best effort).
- `POST /api/:token/metas` Bearer appKey, body `{items:[{type,id}…≤50], lang}` timeout 40 s → batch meta (xem MetaPrefetch).
- `POST /api/:token/save`: `{lang}`, `{releasedOnly, streamableOnly}`, `{maxAge: n|null}` (kid lọc theo chứng nhận TMDB tới tuổi này).
- **Nhật ký thời gian xem** (Cane 18/12: lưu trước để sau làm "Wrapped" cuối năm; chưa có UI). Player đếm **số giây thực sự phát** (đồng hồ thật khi đang phát và ready, mỗi khoảng ≤1,5 s nên tua/pause/treo không tính) và cộng vào sự kiện `pending` của title (`secs`, `day` = ngày địa phương `yyyy-MM-dd`, `hour` 0-23). Mỗi title + ngày 1 sự kiện, giây cộng dồn; sự kiện của tập trước có `secs` thì giữ riêng (để server biết tập nào). Gửi cùng `POST history` sẵn có (không thêm request), thêm `dev` = `ios|ipad|android|tv`. Cinesense cộng vào `apphist:<token>.log` (không thêm khoá mới): `days[YYYY-MM-DD][imdb] = {t: m|s, s: giây, e: ["S:E"...]}` (giữ 400 ngày), `hours[YYYY][0..23]`, `devs[YYYY][dev]` (giây). Đọc: `GET /api/:token/watchlog` (app key). Cộng dồn từ mọi thiết bị. Thể loại/tên phim tra lúc làm Wrapped (TMDB có cache) nên không lưu. Web không có player nên không đếm.
- `POST /api/:token/history` Bearer appKey, body `{events:[{imdb,type,watchedAt(ms),progress,completed,favorite?,rating?,season?,episode?,secs?,day?,hour?,dev?}], sync}` (≤500 sự kiện; `sync`=true khi có completed/favorite/rating). Hàng đợi `pending`: gửi thành công mới xóa; gửi lúc chọn profile, lúc sau khi thích/đánh giá, lúc app xuống nền. Mỗi title chỉ giữ 1 sự kiện pending cùng loại (progress / favorite / rating tách riêng).
- Tracking Trakt/Simkl/MDBList (Orbo tự link, import 1 lần): `GET /api/:token/tracking-keys`, `POST /api/:token/import/<service>/token {accessToken, clientId, sync:true}` (timeout 120 s, server quên token sau import), `GET /api/:token/links`, `DELETE /api/:token/link/<service>`, `GET/PUT /api/:token/seeds` (danh sách yêu thích tối đa 20), `POST import/trakt/start|check`, `import/simkl/start|check` (device code/PIN).
- **Quy tắc tất cả nền tảng**: không bao giờ hiển thị/yêu cầu catalog xếp hạng của Cinesense (id chứa `top10`, `rank`, `netflix`); Orbo tự vẽ hàng Top 10. iOS: `catalogRows` loại hẳn; `syncCatalogRows` tự tắt 1 lần.
- Cinesense là addon **độc quyền Orbo** (cấu hình trang ẩn; xem ghi chú kế hoạch). Mô tả addon tiếng Anh: "Personalized metadata and catalogs, default and exclusive to Orbo."

### 2.4 Remote config (`RemoteConfig.swift`)
- `GET https://tqanh12.github.io/orbo/remote.json?t=<phút>` (timeout 10 s, không cache) khi mở app, và khi quay lại foreground nếu quá **10 phút**. Lưu bản cuối vào UserDefaults (offline vẫn giữ trạng thái "đã tắt").
- Trường: `stable{version,build,url,notes}`, `minBuild`, `disabled`, `message`, `notice{id,title,body,force}`.
- `blocked` = `disabled` hoặc build hiện tại < `minBuild` → phủ **toàn màn hình** (`BlockedView`: icon pause/arrow, thông điệp, nút Download nếu chỉ là quá cũ).
- `notice` có id chưa thấy (hoặc `force`) → hiện sheet `NoticeSheet` (chuông, tiêu đề, nội dung). Cập nhật bản stable chỉ làm **chấm chuông** (không push). Build test (latest) không bao giờ báo update.
- Android: build number = versionCode; URL tải mặc định trỏ APK release.
## 3. Khởi động, Intro, Đăng nhập, Chọn profile

### 3.1 Luồng gốc (`OrboApp.swift`)
Nền `Theme.bg`. Thứ tự màn: **IntroView** (khi `!introDone` hoặc `booting`) → nếu chưa có profile được chọn: **GateView** (đăng nhập hoặc chọn profile) → có profile: **RootTabView**. Chuyển giữa các màn: fade `easeInOut 0.6 s` (intro → tiếp), transition `.opacity`.
- Lúc intro chạy song song: `app.boot()` (restore session Supabase → pull profiles; tải remote config) và `Prefetch.run`.
- Lớp phủ "đang đổi ngôn ngữ": nền bg 92% + spinner trắng scale 1.3 + chữ `applyingLanguage` (+ lỗi cam nếu đồng bộ Cinesense thất bại); fade 0.2 s.
- Lớp phủ `BlockedView` (remote config) phủ toàn bộ; `NoticeSheet`; sheet đặt mật khẩu mới khi có `recoveryToken`.
- Âm thanh: AVAudioSession category `.playback`, mode `.moviePlayback`, hỗ trợ đa kênh (phát cả khi bật chế độ im lặng). Android: AudioAttributes USAGE_MEDIA/CONTENT_TYPE_MOVIE.
- Khi `scenePhase != active`: flush lưu profile + flush history gửi Cinesense + lên lịch thông báo. Khi active lại: làm tươi remote config (nếu >10 phút) và quét thông báo (nếu >3 giờ từ lần quét trước).

### 3.2 Intro logo (`IntroView.swift`) – khớp đúng bản artifact đã duyệt
Canvas thiết kế **600×300**, scale đều để vừa màn: `min(width*0.96/600, height/300, 1.0)`. **Màu tím xanh gốc, cố định** (không theo màu UI; iOS `Theme.Intro`). Nền radial gradient bán kính **0.75×cạnh dài**: `#0B0F35`@0 → `#060820`@0.45 → `#02030D`@0.72 → **đen**@1 (viền màn hình tối hơn bản gốc một chút, Cane 18/12).
Timeline (giây kể từ lúc hiện):
| t | sự kiện |
|---|---|
| 0.3 | quả cầu (orb) phóng từ scale 0.03 → 1: `timingCurve(0.2,0.8,0.2,1)` 1.0 s; opacity 0→1 trong 0.15 s (easeOut) |
| 1.2 | vòng sóng (ripple) viền `light` 3 pt, Ø140 → scale 2.3, opacity 0.7 → 0, easeOut 1.0 s |
| 1.6 | halo quanh orb "thở": opacity 1 ↔ 0.55, easeInOut 1.3 s lặp vô hạn autoreverse |
| 2.0 | orb thu về scale **0.514** và trượt vào ô đầu của chữ "ORBO" (vị trí đo bằng layout, không đoán): `timingCurve(0.6,0,0.2,1)` 0.9 s |
| 2.5 / 2.68 / 2.86 | chữ **R, B, O** lần lượt hiện: easeOut 0.55 s, opacity 0→1 và trượt từ x=-14 → 0 |
| 4.3 | cả màn fade out easeIn 0.4 s |
| 4.7 | gọi `done` → vào app |
Orb: Ø140; fill radial gradient (center, 0→70 pt): `#05061A`@0, `#10165A`@0.55, `#4658F0`@0.86, `#CFE0FF`@1; viền `#CFE0FF` 60% 2 pt (Ø138); halo Ø260 radial `#6A7BFF` 70% → 0 bán kính 130; ripple `#8FA6FF`. Chữ: system **ultraLight 96 pt**, màu `#DFE6FF`, 3 chữ cái R-B-O, ô trống 72×72 cách chữ 8 pt (baseline căn).
- **Nút play trong orb (17/12: thử làm intro chính trên web 2 lần, Cane thấy thô → BỎ; chỉ còn trên /intro-lab.html; KHÔNG có ở app)**: lớp riêng ở tâm orb, tam giác vector trắng 46 px, không scale > 1; một lần bấm: hiện dần 0.7–1.15 s, nảy 1.35 s, ripple 1.49 s, mờ hết 1.8 s. Intro chính: ripple 1.2 s, không có nút.
Android: Compose `Canvas`/`Animatable`, dùng cùng timing & `CubicBezierEasing(0.2f,0.8f,0.2f,1f)` và `(0.6f,0f,0.2f,1f)`; font ultraLight (Roboto Thin/Light) 96 sp.

### 3.3 Màn đăng nhập (`GateView` khi `email == nil`)
- Nền **PosterWall** (xem 3.5). Ở giữa màn hình một thẻ đăng nhập, nằm trong ScrollView cố định giữa màn (bàn phím không che, nền không re-layout; `ignoresSafeArea(.keyboard)`), kéo thả để ẩn bàn phím (`scrollDismissesKeyboard interactively`), chạm nền cũng ẩn bàn phím; bấm "Done" trên bàn phím cũng ẩn.
- **LoginCard**: rộng tối đa 380 (khung 420), padding 24, nền `ultraThinMaterial`, bo góc 18. Tiêu đề chữ "ORBO" 34 pt ultraLight, tracking 6, màu `text`. 3 chế độ: **signIn / signUp / forgot**.
  - Email (không auto-capitalize, keyboard email, textContentType email), Password (có **nút mắt** hiện/ẩn mật khẩu), Confirm password (chỉ signUp). Ô nhập nền trắng 10%, bo 10.
  - Nút chính nền `accent`, chữ trắng đậm, bo 10; spinner khi `busy`. `valid`: email có `@` và `.`; mật khẩu ≥ 6 ký tự; signUp cần confirm.
  - Thông báo dưới ô: lỗi đỏ, thông tin màu `light`. Sai khớp mật khẩu → `passwordsDiffer`. signUp mà cần xác nhận email → hiện `confirmSent` và quay về signIn.
  - Nút **Continue with Google** (chỉ khi dùng Supabase): logo "G" 20×20 + chữ, nền trắng 14%. Google đăng nhập kiểu OAuth code + **PKCE** với client iOS (`ASWebAuthenticationSession`, redirect `com.googleusercontent.apps.<id>:/oauth2redirect`, `scope=openid email profile`, `prompt=select_account` để luôn chọn/thêm tài khoản); đổi code lấy `id_token` rồi `signInWithIdToken` của Supabase. User hủy (code 1) thì không báo lỗi. Không có Apple Sign-In (cần tài khoản dev trả phí). Android: dùng Credential Manager.
  - Liên kết nhỏ màu `light`: signIn → "Quên mật khẩu" + "Chưa có tài khoản"; signUp → "Đã có tài khoản"; forgot → "Quay lại". Đổi chế độ xóa mật khẩu + thông báo.
- Đặt lại mật khẩu: mở link email → deep link → `NewPasswordSheet` (SecureField, nút `setPassword`, ≥6 ký tự).

### 3.4 Màn chọn profile kiểu Netflix (`GateView` khi đã đăng nhập, `ProfileBackdrop`)
- Nền: **một tấm key-art lớn**, đổi liên tục (xem `ProfileBackdrop` 3.6), logo tiêu đề ở giữa-dưới; **hàng profile ở đáy** trong một tấm bo tròn trên (`UnevenRoundedRectangle` radius 44 trên) nền `ultraThinMaterial` + gradient đen 15%→55%, tràn xuống đáy.
- **(17/12, mọi nền tảng)** Không còn khung kính: các profile **nổi trực tiếp** trên phần đen (tiêu đề + tên profile có bóng đen 80% r8). iPad/tablet: cụm profile thấp hơn (lề đáy 4 thay vì 30).
- Tiêu đề "Chọn profile" (headline, màu **trắng**). Ô avatar bo vuông **radius = 20% cạnh**, viền trắng 20% 1 pt; tên profile footnote 1 dòng bên dưới.
- Điện thoại: lưới **3 cột**, cỡ ô = `min(90, (width-40-36)/3) - 10`, khoảng cách 18. Màn rộng (>700 pt, iPad): 1 hàng ngang, ô 74, cách 22.
- Các ô: các profile → ô **"+ Thêm profile"** (nền trắng 12%; chỉ khi < **5** profile) → ô **"Sửa"** (nền **trắng 12%** giống ô "+", icon bút chì; khi bật chế độ sửa đổi thành dấu ✓ + chữ "Xong"). Tối đa 6 ô = 3+3 trên điện thoại.
- **Thứ tự profile = thứ tự tạo** (Cane 18/12, mọi nền tảng + mọi màn: chọn profile, Profile, TV, web). Profile lưu `createdAt` (ms, trong JSON `profiles.data`; iOS/Android/web đặt khi tạo). Supabase vẫn trả theo `updated_at` nên client **tự sắp** theo khoá `createdAt`; profile cũ không có trường này dùng **lần xem sớm nhất** trong `history` (`watchedAt` nhỏ nhất), không có lịch sử thì hằng `1797000000000` (13/12/2026); bằng nhau giữ thứ tự cũ. Lần tải đầu, client ghi `createdAt` đã suy ra vào profile cũ một lần để mọi máy cùng thứ tự.
- Chạm profile: chế độ sửa → mở sheet cài đặt profile (`ProfileSettingsView`, trong NavigationStack); có PIN → sheet `PinGate`; không → `app.select(id)`. Profile có PIN hiện icon khóa nhỏ góc dưới-phải; chế độ sửa hiện icon bút chì trắng.
- Nút nhỏ "Đăng xuất" (footnote, trắng 60%) dưới cùng.
- `app.select(id)`: lưu `lastProfileID`, đổi `lastLang`/`cineLang`; sau đó nền: refresh addons, đồng bộ catalog rows, flush history, và gửi cờ Cinesense (`releasedOnly` = onlyReleased, `maxAge` = kidMaxAge hoặc null) – chỉ khi giá trị thay đổi.

### 3.5 PosterWall (nền đăng nhập, và dự phòng cho profile)
Các cột poster nghiêng trôi ngược chiều nhau dưới lớp phủ tối: **4 cột** nếu rộng <640 pt, ngược lại 6; tổng bề ngang 1.4× màn; khoảng cách 14; poster tỉ lệ 1:1.5, bo 14; mỗi cột 8 poster lặp lại 2 lần; cột lẻ (index chẵn) chu kỳ **80 s**, cột chẵn (index lẻ) **95 s** chạy ngược; `saturation 1.1`, `blur 3`, xoay **-8°**, scale 1.15, opacity 0.85 (fade in 1.2 s sau khi có ảnh). Lớp phủ: radial `accent` 28% (góc trên-trái), radial tím `#8A4DFF` 22% (góc dưới-phải), gradient dọc `bg` 45%→62%→80%. Nguồn poster: TMDB `/trending/all/week` 2 trang (w342), thiếu (<24) thì bổ sung từ 2 catalog đầu của Cinemeta; xáo trộn.

### 3.6 ProfileBackdrop – key-art cho màn profile
- **Ngôn ngữ dữ liệu theo profile** (Cane 18/12, mọi nền tảng): mỗi máy nhớ ngôn ngữ đã tải dữ liệu cho từng profile (`dataLang.<id>`; web `orbo.dataLang:<id>`). Chọn profile mà ngôn ngữ của profile khác lần trước (ví dụ đã đổi trên máy khác) thì xoá cache dữ liệu (catalog, meta, logo; TV xoá thêm cache trong bộ nhớ: hero, hàng, thông tin, ảnh màn chọn) rồi tải lại. Ảnh màn chọn profile của một profile luôn theo **ngôn ngữ của chính profile đó**.
- **Bộ ảnh riêng từng profile** (Cane 18/12, mọi nền tảng): lấy tối đa 6 title gần đây nhất của profile (lịch sử xem mới nhất trước, rồi Danh sách của tôi; chỉ id `tt…`, bỏ title profile đó đã ẩn), đổi sang TMDB bằng `/find/<tt>?external_source=imdb_id`, thêm **phim liên quan** = `/{kind}/{id}/recommendations` của 2 title mới nhất (tối đa 4 mỗi title, bỏ kinh dị genre 27). Bộ = tối đa 4 title đã xem + 4 liên quan, xáo; **dưới 3 title thì dùng bộ chung**. Chỉ gọi TMDB (không gọi server Orbo), lưu riêng theo profile 12 h (iOS `Application Support/orbo-backdrop-<id>`, Android `orbo-backdrop-<id>.json`, web IndexedDB `art:p:<id>:<lang>`). Điện thoại / iPad / web: dùng bộ của **profile dùng lần trước trên máy đó**; TV: bộ của **profile đang được focus**, đổi khi focus dừng ~0,35 s trên profile (nhớ trong bộ nhớ nên quay lại hiện ngay); nút + dùng bộ chung. **Bộ chung (trending) không bao giờ có phim kinh dị** (genre 27).
- Lấy `trending/all/week?language=<lang>`, lọc movie/tv, lấy 12 đầu, xáo, chọn **6** title (1 dự phòng cho title bị ẩn). Mỗi title gọi **một** request `/{kind}/{id}?append_to_response=images,external_ids&include_image_language=<lang>,en,null` (ảnh + IMDb id; slide lưu `ids` = `tmdb:<id>`, `tmdb:<kind>:<id>`, `tt…`). **Title bị ẩn ở bất kỳ profile nào của tài khoản không bao giờ hiện ở đây** (6.6 / mục "Ẩn title"). Web key cache `art:v4`, bộ lưu cũ thiếu `ids` thì dựng lại. ưu tiên ảnh **không chữ** (iso null) có điểm cao nhất, nếu không thì ảnh điểm cao nhất; **điện thoại dùng poster dọc (w780), iPad (màn ngang) dùng backdrop (w1280)**; logo ưu tiên ngôn ngữ profile → en → null (w500). Mỗi slide được tải + giải mã + tìm tiêu điểm trước khi vào vòng lặp (chuyển cảnh không bao giờ gặp ảnh chưa tải). Phụ đề dưới logo: "<Phim|Phim bộ>  •  <năm>".
- **Tìm chủ thể (Apple Vision)** `Focus.point`: thu nhỏ ảnh còn 480 px; ưu tiên khuôn mặt (2 mặt lớn nhất, lấy khung hợp nhất), nếu không có thì saliency attention; mặc định (0.5, 0.4). Hàng đợi tuần tự 1 job/lần (tránh hết RAM). Android: ML Kit Face Detection / mặc định (0.5,0.4); đặt chủ thể vào (giữa, `targetY`) rồi cắt (`FocusLayout`: scale = max(W/iw, H/ih); offset kẹp trong biên).
- Hoạt ảnh: mỗi slide hiện **9 s** (`period`), cross-fade **1.4 s** (slide mới fade-in nằm trên slide cũ vẫn opaque nên không có khung tối), zoom chậm `1 → 1.16` tuyến tính trong (period+fade), neo tại (0.5, targetY) với `targetY` = 0.34 (dọc) / 0.38 (ngang). Khung ảnh cao **82% (điện thoại) / 80% (iPad, tablet)** màn hình, căn trên. **Không blur, không bản sao lật ngược** (Cane 18/12, mọi nền tảng): chính ảnh được mask mờ dần về **đen 100%** (đặc tới 62% khung ảnh, trong suốt ở 97%) nên không bao giờ thấy mép ảnh; bên dưới ảnh là **đen tuyền**. Android: nếu lần đầu không tải được ảnh (mạng chậm, từng gặp trên tablet) thì thử lại sau 3/8/20/60 s thay vì để màn đen mãi; khởi động mà chưa làm mới được phiên đăng nhập thì thử lại 2/5/15/45 s rồi tải lại danh sách profile. Slide cũ vẫn zoom tiếp trong lúc fade (không giật về scale 1). **Logo + phụ đề chạy cùng đồng hồ với ảnh** (Cane 18/12): logo mới fade-in đúng lúc ảnh của nó fade-in (cùng 1.4 s), logo cũ fade-out trong cùng khoảng đó; logo được tải sẵn cùng ảnh của slide (Android `logoBmp`, iOS `logoImage`), web chỉ chuyển slide khi ảnh + logo đã tải xong, lớp tiêu đề cross-fade 1.6 s như ảnh; kích thước logo tối đa 260×84; vị trí: `padding bottom = 30% chiều cao`.
- Nền **đen tuyền** (17/12; trước là `#0E0B24`). Gradient phủ (một lớp): điện thoại đen 45% → 0 ở 18%, trong suốt đến **62%**, đen 80% ở 86%, đen ở 97%; iPad/tablet đen 40% → 0 ở 14%, trong suốt đến **56%**, đen 80% ở 84%, đen ở 96%; web PC (rộng ≥ 8:5) trong suốt đến 52%, 78% ở 82%, đen 95%.
- Lưu bộ ảnh vào `Application Support/orbo-backdrop` (jpg 0.85 + logo png + manifest.json: lang, wide, focal x/y, subtitle). Lần mở sau hiện bộ đã lưu **ngay** và nền xây bộ mới cho lần kế. Nếu không tải được gì → rơi về PosterWall.
- **LogoTone**: tải logo (thử lại 3 lần, 400 ms; lỗi 4xx đánh dấu `missing` không hỏi lại); `isDark` = lấy mẫu 32×32, logo bị coi là tối nếu <20% pixel (alpha>0.4) "đọc được trên nền tối" (sáng >0.5, hoặc độ sáng >0.4, hoặc **bão hòa >0.35 & mx>0.15** — chỉ đen/gần đen/xám tối mới bị coi là tối; mọi logo có màu rõ như teal đậm, đỏ sẫm **giữ nguyên màu gốc**, chốt 14/12, mọi nền tảng dùng cùng ngưỡng) → khi đó UI đổi logo sang bản sáng/viền. URL logo đã phân giải thành công được nhớ (UserDefaults `resolvedLogos`, ≤400).

### 3.7 Avatar (Mascot)
- 16 mascot minh họa ("Orbi") ở asset `mascot0…15`; chỉ số avatar ≥12 = mascot (index−12). Avatar cũ <12 map vào mascot bằng `index % 16`. Tạo profile mới: avatar ngẫu nhiên trong 12..<28 hoặc chọn từ lưới.
- **Avatar chỉ admin**: index 28 (asset `mascot16`, web `m16.jpg`) chỉ xuất hiện trong lưới chọn khi email tài khoản đăng nhập có SHA-256("orbo-admin:"+email viết thường) = hằng `adminHash` (Mascot.swift / ui.ts); người khác không thấy. Android làm tương tự (không random vào 28, random vẫn 12..<28).
- `MascotView` tròn có viền trắng 25%; `MascotTile` vuông bo 20%.

### 3.8 Tạo profile (`NewProfileSheet`)
Sheet cuộn, nền `bg`; tiêu đề "Thêm profile"; nút Hủy. Thứ tự:
1. Avatar tròn 104 + nút bút chì → sheet lưới avatar **4 cột** (74, viền trắng 3 pt khi đã chọn).
2. Tên (title3 semibold, giữa, nền trắng 10%, bo 14).
3. Thẻ **Ngôn ngữ**: menu chọn (mặc định = ngôn ngữ thiết bị).
4. Thẻ **Ngôn ngữ phụ đề**: danh sách đánh số theo thứ tự ưu tiên (chấm tròn trắng số 1,2,…, nút ✕), nút "+" mở danh sách chọn. **Để trống = không ưu tiên ngôn ngữ nào** (Cane 18/12, mọi nền tảng): profile mới có `preferredSubs=[]`, `primarySub=""`, `secondarySub=null` (trước đây mặc định [ngôn ngữ profile, en]); vào phim thì danh sách phụ đề hiện **tất cả ngôn ngữ** (giữ thứ tự addon), "chỉ ngôn ngữ ưu tiên" không lọc gì khi danh sách trống, và không tự chọn sub theo ngôn ngữ. Xóa hết ngôn ngữ trong Cài đặt cũng về trạng thái này (khi lưu `preferredSubs` thì đồng bộ `primarySub`=mục 1 hoặc "", `secondarySub`=mục 2); `subPriority` bỏ chuỗi rỗng.
5. Thẻ **Profile trẻ em**: toggle; bật → segmented tuổi **7 / 12 / 16**.
6. Thẻ **PIN**: nút đặt PIN → `PinFlowSheet` (nhập PIN 4 số mới → xác nhận; đổi PIN cần PIN cũ hoặc "quên" → nhập mật khẩu tài khoản); đã có thì "Đã đặt PIN" + nút Đổi.
6b. (Cane 17/12, mọi nền tảng) Khi đã có ít nhất 1 profile: ô tích **"Sao chép add-on từ <tên profile đầu tiên>"** (mặc định bỏ tích). Tích → profile mới nhận danh sách addon của profile đầu (cùng thứ tự, bật/tắt), **trừ Cinesense** (profile mới vẫn tạo link Cinesense riêng, chèn đầu danh sách).
7. Nút **Tạo** (viên thuốc trắng, chữ đen; mờ 40% khi tên rỗng/busy). Tạo: `createProfile` (tối đa 5) → tạo link Cinesense → nếu kid thì gửi `maxAge` → lưu. Nếu `subs` có → `preferredSubs=subs`, `primarySub=subs[0]`, `secondarySub=subs[1]`, `onlyPreferredSubs=true`.
Thẻ: tiêu đề footnote semibold viết HOA, màu `text` 60%, nền trắng 7%, bo 18.

### 3.9 PIN
- **PinPad**: tiêu đề (tên profile), phụ đề, 4 chấm (14 pt, đầy = trắng, rỗng = trắng 20%), bàn phím số 3×4 (nút Ø72 nền `ultraThinMaterial`, chữ title medium, giữa hàng cuối là 0, bên phải xóa), nút ✕. Nhập đủ 4 số: đợi 0.12 s rồi kiểm tra; **sai** → rung ngang (offset 10, easeInOut 0.08 s lặp 5 lần autoreverse) rồi xóa sau 0.45 s.
- **PinGate** (sheet cỡ large): avatar 64; "Quên PIN" → nhập mật khẩu tài khoản (`verifyPassword` = đăng nhập lại bằng email hiện tại) → hiện PIN dạng monospaced 44 pt tracking 8.
## 4. Thanh tab, Home, các hàng, Top 10

### 4.1 Thanh tab dưới (`RootTabView.swift`)
- **4 tab**: Home (`house.fill`), Library (`books.vertical.fill`), Search (`magnifyingglass`), Profile (`person.crop.circle`), tint `light` (#8FA6FF). Đổi tab → haptic `select`. Mỗi tab giữ trạng thái riêng (không dựng lại).
- Tab Profile = Cài đặt profile (xem mục 9). **Profile kid**: tab Profile chỉ hiện nút "Đổi profile" (kid không vào được Settings).
- iPad: thanh tab **nổi ở đáy** dạng viên thuốc (không phải thanh trên cùng của iPadOS): padding 4, mỗi mục rộng 66, icon 16 + chữ 9.5 pt, mục đang chọn nền đen 35% bo capsule, chữ `light`; iOS 26+ dùng Liquid Glass (UIGlassEffect) còn lại `ultraThinMaterial` + viền trắng 12%. Toàn bộ vùng mục đều bấm được. Android: bottom `NavigationBar` Material 3 là đủ cho điện thoại.
- Toast overlay phủ lên mọi tab (xem 1.2).

### 4.2 Mở chi tiết & chuyển cảnh poster
- iPhone: `NavigationLink(value: Meta)` → push DetailView. iOS 18+: **zoom transition kiểu Netflix** – poster phóng từ đúng vị trí nó nằm ra trang chi tiết và thu về đúng chỗ cũ khi quay lại (`matchedTransitionSource` / `.navigationTransition(.zoom)`). Android: Shared-element transition (Compose `SharedTransitionLayout`/`AnimatedContent`) tương đương.
- iPad: bấm poster → **panel chi tiết ở giữa** (rộng `min(640, W-40)`, cao hết màn hình, bo 22) phủ trên app đang bị làm mờ (blur 14, anim 0.3 s), nền tối 40%. Panel **bay ra từ vị trí poster vừa chạm** (kích thước 110×165 quanh điểm chạm) với spring(response 0.45, damping 0.86) và thu về chỗ đó khi đóng (spring 0.4/0.9, 0.36 s); chạm ngoài hoặc nút ✕ (34×34 tròn đen 55%, góc trên-phải) để đóng. Trong panel thì push bình thường. (Android phone không cần nhánh iPad.)

### 4.3 PosterCard (thẻ poster dùng khắp nơi)
- Rộng mặc định `100 × posterScale` (posterScale = cài đặt kích thước poster 1.2 mặc định; iPad +0.2), cao ×1.5, bo **8**; ảnh qua `CachedImage` (maxPixel = rộng×3); khi chưa có ảnh: nền `surface` + tên phim caption2.
- Tên dưới poster chỉ hiện khi bật "Hiện tên" (AppStorage `showTitles`, mặc định tắt): footnote, `text` 85%, 1 dòng.
- **Bấm giữ (context menu)**: Thêm/Xóa khỏi danh sách (`plus.circle`/`minus.circle`), Đánh dấu đã xem (chỉ khi chưa xem), Ẩn title (đỏ, `eye.slash`). Hiệu ứng nâng/làm mờ nền mặc định của hệ thống; Android: long-press mở DropdownMenu/BottomSheet kèm haptic LongPress.

### 4.4 Home (`HomeView.swift`) – bố cục
Cuộn dọc. Từ trên xuống: **Hero** (full-bleed) → các hàng (LazyVStack, padding top 8) → đệm đáy 110. Phần dưới hero nền đặc `bg`, cao tối thiểu bằng màn hình.
**Hero pager**: chiều cao 78% màn (màn ngang 80%). Mỗi trang:
- Ảnh nền = `bgURL` (background addon → metahub background → poster), hiển thị bằng `FocusImage` (đặt chủ thể tại targetY 0.38; fade-in 0.3 s easeIn).
- 2 gradient: (1) từ trong suốt ở y=45% → `bg` 65% → `bg` đặc ở đáy; (2) từ trên: `bg` đặc → 60% ở 10% → trong suốt ở 32% (để thanh trên đọc được).
- Nội dung góc dưới-trái (padding 16/18): **Logo title (ảnh)** → dòng `năm · runtime · badge IMDb` (IMDb: nhãn đen trên nền vàng `#F5C518` bo 3, chữ "IMDb" 10 pt black + số) → thể loại (3 đầu, nối bằng " · ", màu `light`) → mô tả **3 dòng** tối đa (rộng ≤520, trắng 80%) → 2 nút: **Phát** (viên thuốc trắng, chữ đen, icon play, mở chi tiết) và **Danh sách của tôi** (viên thuốc trắng 20%, icon `plus`/`checkmark`, toggle watchlist). Bấm vào bất cứ chỗ nào trên hero cũng mở chi tiết.
- Nút viên thuốc (`capsuleStyle`): subheadline bold, padding ngang 22, dọc 11.
- **Chỉ báo trang**: các thanh nhỏ ở đáy hero (cao 3): hiện tại rộng 26 trắng, còn lại 12 trắng 30%; animation easeInOut 0.25 s.
- **Vòng lặp vô tận**: danh sách có 2 bản nhân bản ở 2 đầu; khi lướt tới bản nhân bản thì sau 0.35 s nhảy không animation sang trang thật. **Tự chuyển** mỗi **7 s** (easeInOut 0.4 s); vuốt tay được.
- **Nguồn hero** (Cane chốt 15/12, mọi nền tảng): các hàng đánh dấu ★ (Settings → Catalogs `heroKeys`; ★ hiện cho cả catalog `cat:…` lẫn hai hàng **Top 10 Films Today (`topMovies`) và Top 10 Series Today (`topSeries`)**). **Mặc định (chưa chọn ★ nào) = cả hai hàng Top 10**, dùng đúng danh sách của hàng đó (snapshot chung `SharedTop10.load`: profile kid dùng danh sách kids, công tắc "Chỉ phim đã ra" quyết định lọc ngày — mặc định tắt = không lọc). Mỗi nguồn lấy 10 đầu, gộp, bỏ trùng, xáo ngẫu nhiên, lấy **8**. Nếu rỗng (chưa đăng nhập/offline) → 2 catalog đang bật đầu tiên → TMDB trending → Cinemeta top. Lọc kid/đã phát hành/ẩn, loại trùng, xáo, lấy **8**; mỗi cái được hỏi meta đầy đủ (hỏi mọi addon, ghép) song song. Lưu snapshot với khoá `hero-<profileId>-<lang>-<onlyReleased 0/1>-<heroKeys sắp xếp, nối bằng ,>` (đổi công tắc "Chỉ phim đã ra" hoặc danh sách ★ thì hero cũ không còn dùng, hero được tải lại ngay) để lần sau mở app có hero **ngay** (kèm Prefetch logo/backdrop lúc intro), danh sách mới thay khi kéo-để-làm-mới.

**Thanh trên (`HomeTopBar`)** – trong suốt trên hero, **dần thành kính mờ** khi cuộn: độ mờ = `clamp(scrollY/120)` (`regularMaterial` + `bg` 35%). Hàng 1: chữ "ORBO" (22 pt ultraLight tracking 4; iPad 32/6) trái; phải: nút **Tải xuống** (`arrow.down.to.line`) và **chuông** (`bell`, hoặc `bell.badge` đa màu khi có bản cập nhật). Hàng 2: các **pill lọc** "Phim bộ" / "Phim" (nền `ultraThinMaterial`, viền trắng 35%, chữ 16/7; đang chọn nền `accent`; bấm lần nữa để bỏ lọc). **Ẩn pill khi cuộn xuống, hiện lại khi cuộn lên** (delta >6 pt; luôn hiện khi y≤10); animation easeInOut 0.25 s với transition fade + scale 0.85 (neo trên-trái) + move từ trên. (Netflix thật: cả header ẩn; ở Orbo thì hàng logo luôn có, pill ẩn.)
**Kéo để làm mới kiểu Safari**: ngưỡng **80 pt**; indicator 44 pt kiểu UIRefreshControl: 12 nan (capsule 2.6×8, bán kính 11) sáng lần lượt theo tiến độ kéo (nan chưa sáng 25%), đủ ngưỡng → haptic light + xoay (đuôi mờ dần, 0.083 s/nan). Rơi từ trên màn hình xuống theo ngón tay tới y = safeTop+74. Khi đang làm mới, trang bị đẩy xuống (`RefreshGap` cao safeTop+126, easeInOut 0.25 s). Làm mới = xóa ResponseCache + `reloadTick++` + tải lại hero.
Mở Home: sau **4 s** chạy `MetaPrefetch` (nền, thấp ưu tiên).

### 4.5 Các hàng (thứ tự = `homeRows` đang bật, đã `arrangedKeys`)
`arrangedKeys`: nếu catalog chia 2 nhóm phim/phim bộ liền nhau thì **xen kẽ** (phim, bộ, phim, bộ…); 2 hàng Top 10 (phim + bộ) kề nhau bị tách: hàng khớp thể loại xem nhiều nhất (60 lượt gần đây) đứng vị trí ~4 (sau `continue` nếu có), hàng kia ~10.
Loại hàng:
1. **`continue` – Tiếp tục xem** (xem 4.6).
2. **`topMovies` / `topSeries` – Top 10 hôm nay**: nguồn **TMDB `/trending/{movie|tv}/day`** (2 trang, `language`), phân giải IMDb id qua `/external_ids` (lấy 20 dự phòng để sau lọc còn đủ 10); nếu không có TMDB key → Netflix TSV. Profile **kid** → "Top 10 cho bé" từ `/discover` (animation|family 16|10751|10762, phim: `certification_country=US`, `certification.lte` G (≤7) / PG (≤12) / PG-13; `popularity.desc`, `vote_count.gte=50`). Kid không thấy hàng trending/Netflix/platform. Hàng bị ẩn khi lọc ngược loại.
3. **`netflixMovies` / `netflixSeries`** (mặc định tắt): Netflix Top 10 tuần toàn cầu (TSV `tudum/top10/data/all-weeks-global.tsv`, tuần mới nhất, điểm = views → giờ xem → 1000-rank, tên làm sạch rồi tìm trong Cinemeta).
4. **`prov:<id>`** (mặc định tắt): "Top trên Disney+/Prime Video/Max/Apple TV+" (TMDB provider 337/9/1899/350, `watch_region` = vùng thiết bị, flatrate, 10 phim + 10 phim bộ trộn theo popularity).
5. **`cat:…`** – catalog addon (xem 4.7). Nhãn `catalogLabel`: tên catalog (+ " – Phim/Phim bộ" nếu bật `showTypeSuffix`). Hàng kid bị bỏ nếu nhãn có top/rank/hạng/netflix/trending/popular/thịnh hành/phổ biến.
**Lọc chung mỗi hàng**: kid → `Kids.filter` (tối đa 40 title; chứng nhận Mỹ TMDB ≤ maxAge; không biết = ẩn); `onlyReleased` → `Released.filter` (năm < năm nay giữ; > năm nay bỏ; còn lại tra TMDB `/find` lấy ngày phát hành, lưu UserDefaults `releaseDates`; ngày > hôm nay thì bỏ) – **Cinesense catalog lọc phía server** nên bỏ qua bước này; ẩn title người dùng đã "ẩn".

### 4.6 Tiếp tục xem (`ContinueRow`/`ContinueCard`)
- Dữ liệu: `history` lọc `!completed`, `progress` ∈ (0.02, 0.95), mỗi title 1 mục (mới nhất), tối đa 15. Ẩn hàng nếu rỗng. Tiêu đề hàng = `history` (headline). History gồm cả mục kéo về từ Trakt/Simkl (xem dở ở app khác, 8.3).
- 2 kiểu (cài đặt `continuePortrait`, mặc định **dọc**):
  - **Dọc**: poster (rộng 100×scale) + nút play tròn Ø46 giữa (nền đen 45%, viền trắng 1.5, icon play) + **thanh tiến độ 3 pt** dưới poster (gradient `accent`→`#8A4DFF` trên nền trắng 25%). Poster đã có logo nên KHÔNG vẽ logo đè lên (tránh logo kép).
  - **Ngang** 270×(16:9): ảnh nền (thumbnail tập nếu có, không thì bgURL), gradient đen 75% từ giữa xuống; góc dưới-trái "S1 E2" (11 bold), tên phim (17 bold), tên tập (12), thanh tiến độ; góc trên-phải nhãn "Xh Ym còn lại" (chỉ phim lẻ).
- **Bấm thẻ = phát ngay**: spinner trong nút play; lấy meta đầy đủ (danh sách tập cho nút "tập kế"); nếu `lastLinks[videoID]` có → phát bằng link đó (fallback bật); không thì thu thập stream từ addon được phép (timeout theo cài đặt), xếp hạng `StreamPicker` và phát stream đầu; không có stream → mở trang chi tiết. Bắt đầu từ vị trí đã lưu (nếu progress < 0.95).
- **Bấm giữ**: Chi tiết, Thêm/Bỏ danh sách, Đánh dấu đã xem, Đánh giá ▸ (Không thích / Thích / Yêu), Xóa khỏi hàng (đánh dấu completed), Ẩn.

### 4.7 CatalogRow (hàng catalog addon)
- Tiêu đề headline `text`. Cuộn ngang, poster cách 10, padding ngang 16 (`LazyHStack`).
- **Stale-while-revalidate**: hiện ngay bản đã lưu đĩa (không với profile kid), tải mới nền, **không vẽ lại nếu danh sách y hệt**. Rỗng thì thử lại 1 lần sau 1.5 s (addon server khởi động nguội). Hàng **<5 title thì ẩn**.
- Skeleton: 3 ô bo 8, trắng 7%, "thở" (Pulse).
- **Cuộn vô hạn**: khi poster cuối hiện → tải trang kế bằng `skip=<rawCount>` (tối đa **5 trang**, dừng khi trang rỗng); ép "đầy hàng" ≥ **24 title** (tối đa 5 vòng) để phủ hết bề ngang iPad.
- Làm ấm 16 poster đầu (background, 1 cái/lần) để vuốt thấy tức thì.
- Task reload khi đổi: addon/type/id, onlyReleased, profile, reloadTick, ngôn ngữ.

### 4.8 Top 10 (`Top10Row`) – Orbo tự vẽ số hạng
- (14/12) Mọi hàng Top 10 lấy **dư titles dự phòng** rồi lọc (kid/đã ra mắt/đã ẩn) và **cắt về đúng 10**: TMDB trending/kids/topOn lấy 20 sau `external_ids`, Netflix TSV lấy 14; để không bao giờ hiện thiếu 10 sau khi lọc. Cinesense rank/Top10 catalogs không bao giờ được hiện hay yêu cầu.
- **(14/12) Snapshot dùng chung – `GET {cinesense}/api/app/top10?lang=vi-VN`** (header `Authorization: Bearer <Supabase access token>`; không cần token profile). Mọi nền tảng (iOS, web, Android, TV) **bắt buộc** lấy 2 hàng Top 10 (phim, bộ) và hàng Top 10 cho bé từ đây, **không** tự gọi TMDB trending/discover nữa → mở app/web ở máy nào, lúc nào cũng cùng thứ tự. Server giải quyết sẵn (TMDB trending/day 2 trang, 24 title có poster → `external_ids` → giữ 20 có IMDb id) và cache trong Supabase kv **1 lần/ngày/ngôn ngữ** (cron 04:17 UTC làm nóng en-US, vi-VN, de-DE; ngôn ngữ khác tạo lười, có khóa để chỉ 1 request đi gọi TMDB; snapshot cũ vẫn được trả trong lúc làm mới). `lang` dạng `vi-VN` / `vi` (sai định dạng → en-US).
  - Phản hồi: `{ v:1, lang, generatedAt (ms), movie:[Item], tv:[Item], kids:{ movieG:[Item], moviePG:[Item], moviePG13:[Item], tv:[Item] } }`.
  - `Item`: `{ tmdb:int, imdb:"tt…", type:"movie"|"series", title, originalTitle, poster:"/xxx.jpg" (đường dẫn TMDB, ghép `https://image.tmdb.org/t/p/w342`), backdrop:"/yyy.jpg"|null, date:"YYYY-MM-DD"|null (ngày ra mắt/phát sóng đầu), age:int|null (tuổi tối thiểu DE→US, null = chưa xếp hạng), adult:bool }`.
  - Client **giữ nguyên thứ tự**, rồi lọc cục bộ theo profile (đã ra mắt: **chỉ khi công tắc "Chỉ phim đã ra" của profile bật** thì `date` phải ≤ hôm nay và không null, tắt thì không lọc ngày; đã ẩn; profile giới hạn tuổi: `adult` hoặc `age`=null hoặc `age`>maxAge thì bỏ) và **cắt 10 đầu**. Kid profile dùng `kids.*`: phim chọn `movieG` nếu maxAge ≤7, `moviePG` nếu ≤12, còn lại `moviePG13`; bộ dùng `kids.tv`.
  - Cache phía client: giữ theo `generatedAt` (chỉ gọi lại khi quá ~6 giờ); khi lỗi dùng bản cache cũ. Đổi tiền tố cache hàng Home khi chuyển sang logic này (xem quy tắc row3).
- (14/12 tối) Bấm giữ hàng Top 10: chỉ poster phản hồi (menu), **chữ số không sáng/mờ** khi nhấn (iOS `MetaLink(noPressFX:)`). Hàng catalog đã tải rồi mà trống/ít hơn 5 title thì **ẩn hẳn**; khi cuộn đi rồi quay lại **không** hiện lại khung chờ nhấp nháy (iOS giữ `CatalogMemo` theo addon+catalog, xóa khi đổi profile). Web/Android làm tương tự.
- Thẻ Xem tiếp **dạng dọc** giữ hàng 2 nút (info | …) dưới poster và menu bấm giữ đầy đủ như dạng ngang (Details, thêm/bỏ danh sách, đã xem, Rate ▸ 3, bỏ khỏi hàng, ẩn); chỉ thẻ **ngang** không có hàng nút.
- Màn chọn profile: logo tựa phim vẽ **trắng** nếu bị coi là tối (Android/TV: tính trên ảnh logo của slide, `LogoTone.isDark(bitmap)`) (cùng luật `isDark` của LogoTone); không có logo TMDB thì hiện **tên phim dạng chữ** đậm; tra logo theo mã ngôn ngữ 2 ký tự (`vi`, không phải `vi-VN`).
- Số xếp hạng khổng lồ cạnh poster: cỡ chữ = `rộng poster × 1.45`; font **SFProDisplay-Bold** (cùng bộ chữ với `cinesence.otf` trong Resources cho số hạng; Android dùng đúng file `cinesence.otf`), **viền trắng** (vẽ 8 bản chữ trắng lệch ±2/±1.5 rồi chữ màu `bg` đè lên → số rỗng viền trắng). Số 10 chữ ép (tracking -0.09×size). Số **chui dưới poster** 27% bề rộng poster (số 10: 52%); chiều cao chữ ≈66% poster; khoảng cách giữa các cụm = 10% rộng poster; số hạ xuống `size×0.17` để căn đáy (khi không hiện tên phim thì lệch xuống). **Android TV** (hàng Top 10 kiểu Netflix, Cane 18/12): số rỗng viền trắng nằm sau poster nhưng chỉ chui **14 %** bề rộng poster (số 10: **20 %**), để số lộ ra nhiều. Tối đa **10** title. Snapshot lưu theo `top-<profile>-<lang>-<title>`; hiện ngay bản cũ rồi cập nhật.
## 5. Trang chi tiết, Người/Công ty, Chọn stream

### 5.1 DetailView – bố cục (cuộn dọc, full-bleed, `ignoresSafeArea(top)`)
1. **Header ảnh** cao **360**, nền `deep`: ảnh `background ?? poster` (hiRes, maxPixel 1500) phủ kín từ **sát mép trên** (như bản gốc; Cane 18/12 bỏ việc hạ ảnh 44 pt + dải phía trên vì trông không tự nhiên, không zoom); **không cho kéo xuống quá đỉnh** trang (không còn khoảng đen phía trên; iOS kẹp contentOffset, Android tắt overscroll, web `overscroll-behavior-y:none`); gradient từ giữa → `bg` ở đáy; **logo title (ảnh)** góc dưới-trái (tối đa 240×80, padding 16/8). Fallback chữ title.bold khi không có logo.
2. Hàng meta (layout **tự xuống dòng**, `MetaFlow`: không bao giờ cắt giữa 1 badge): năm, runtime, badge **IMDb** (nhãn vàng `#F5C518` đen, 11 black; ẩn nếu tắt cài đặt `rate_imdb`), rating phụ từ MDBList (🍅 RT, 🍿, MC, Trakt, LB, TMDB; chỉ những cái bật `rate_*` và có `mdblistKey`; API `https://api.mdblist.com/imdb/{movie|show}/{imdb}?apikey=` cache 24 h; RT/audience/trakt/metacritic hiện kèm %, letterboxd/tmdb 1 số lẻ).
3. Thể loại (nối " · ", `light`): ưu tiên Cinesense (đã dịch) → TMDB → addon.
4. **Nút Phát** (viên thuốc trắng, rộng full, **một nút một hàng**, Tải xuống nằm **dưới** Phát, cách 8; iPad / tablet Android (>700 dp): 2 nút nằm ngang. Android điện thoại theo đúng iOS từ 18/12). Nhãn: "Phát", hoặc "Tiếp tục từ 43:40" / "Tiếp tục S1 E2 · 43:40" khi lịch sử có mục dở dang (position>30 s, progress<0.95). **Chạm** = phát (tự chọn stream); **Bấm giữ 0.5 s** = chọn stream thủ công. Phim lẻ có thêm nút **Tải xuống** (nền trắng 20%) kèm `DownloadRing` 20 pt (vòng tiến độ; chạm khi đang tải = tạm dừng/tiếp tục; chưa có thì bắt đầu chọn nguồn tải).
5. Mô tả: 3 dòng, nút "Xem thêm/Thu gọn" (chỉ khi >150 ký tự; animation mặc định); ưu tiên text Cinesense > TMDB > addon. Diễn viên (6 đầu) 1 dòng footnote.
6. Hàng nút: **Danh sách của tôi** (icon plus/checkmark + nhãn caption2) và **Đánh giá** (Menu: Không thích / Thích / Yêu; icon đổi theo trạng thái: `hand.thumbsup`, `.fill`, `hand.thumbsdown.fill`, `heart.fill` màu hồng khi Yêu). Chọn lại giá trị đang chọn = xóa.
7. **Thanh tab ngang** (cuộn): Tập (chỉ series có tập), Chi tiết, Trailer (nếu có), Tương tự (nếu có). Tab chọn: chữ trắng + gạch chân trắng 3 pt bo; không chọn: trắng 55%.
8. Đệm đáy 100.

- (17/12) Từng thử hạ ảnh 44 pt + dải mờ/phản chiếu phía trên; **18/12 Cane bỏ, về như ban đầu** (vẫn giữ khoá kéo xuống).
### 5.2 Nạp dữ liệu (thứ tự & cache)
- Khởi tạo: nếu `DetailMemo` có (cùng ngôn ngữ) → hiện **toàn bộ tức thì** rồi làm tươi ngầm; else nếu `MetaPrefetch` có → merge ngay; không thì chỉ có Meta từ thẻ.
- `.task`: (1) profile kid: kiểm tra tuổi, nếu không biết/vượt → phủ màn "bị chặn" (`blockedKid`). (2) nạp `metasnap` từ đĩa. (3) `AddonClient.meta` (mọi addon + Cinemeta cho series) ghép. (4) Chọn mùa đầu. (5) **Làm ấm danh sách stream** (movie / tập sẽ phát, timeout 20 s, ưu tiên thấp) để bấm Phát là có ngay (`StreamMemo` giữ 10 phút). (6) Nếu `pendingDownload == id` thì mở luôn luồng tải. (7) Song song: **similar** (TMDB `/recommendations`, 16 title; kid thì lọc; rỗng thì Cinemeta cùng thể loại đầu) và **TMDB info**. (8) Lưu `DetailMemo`.
- **TMDB info** (`/find` → id; `/{tv|movie}/{id}?language&append_to_response=credits,videos,reviews&include_video_language=<lang>,en,null`): overview, tagline, genres, cast 24 (ảnh w185), crew 8 (Director/Writer/Screenplay/Creator), production companies (logo w185), trailers YouTube ≤10 (ưu tiên type Trailer), reviews ≤8 (author, text, rating). Series: mỗi mùa (≤16) `/tv/{id}/season/{n}` → still w300, overview, runtime, tên/ngày tập; **tập TMDB biết mà addon không có thì được thêm** (id `imdb:S:E`); trùng thì lấy ngày phát sóng sớm hơn (addon đôi khi ghi ngày tương lai giả), điền tên tập nếu thiếu.
- Logo title (`LogoView`) thứ tự thử: URL đã nhớ lần trước → logo Cinesense (nếu meta từ Cinesense) → TMDB logos (ngôn ngữ profile, en, null; tối đa 6 ứng viên; lấy logo đầu tiên **tải được và đọc được trên nền tối**, logo tối chỉ làm dự phòng) → metahub `logo/medium/<imdb>/img` → logo addon → cuối cùng mới là chữ. Logo "tối" được vẽ dạng template trắng. Bóng đen 45% bán kính 4.

### 5.3 Tab Tập
- **Picker mùa** (menu, viên thuốc `ultraThinMaterial`): "Mùa N" hoặc "Specials" (mùa 0 xếp cuối). Với `onlyReleased` bật: ẩn **từng tập** chưa phát sóng (so `released` ≤ hôm nay), không ẩn cả mùa đang chiếu.
- Mỗi tập: ảnh 134×76 bo 8 (still TMDB hoặc thumbnail addon, placeholder `surface`) + icon play mờ ở giữa; **thanh tiến độ 4 pt** dưới ảnh (đen 55% / `accent`) nếu đã xem dở (>1%); **dấu ✓** tròn `accent` góc trên-phải nếu đã xem xong; tiêu đề "N. Tên tập" (subheadline semibold, 2 dòng); thời lượng "xx phút" (caption); `DownloadRing` 26 pt bên phải; mô tả footnote 4 dòng bên dưới.
- **Chạm** tập = phát; **bấm giữ 0.5 s** = chọn stream thủ công; vòng tải = tải tập đó.

### 5.4 Tab Chi tiết
Tagline (italic callout), spinner khi đang tải; hàng ngang **Diễn viên** (ảnh tròn 72, tên caption2 semibold 2 dòng, vai caption 10 pt, cột rộng 82), **Đội ngũ**, **Sản xuất** (thẻ trắng 92% bo 10 với logo 64×26 hoặc tên chữ đen; chạm → PersonView kiểu công ty), **Đánh giá** (thẻ 260 rộng, nền `surface` 35%, bo 12, 4 dòng; chạm mở sheet đầy đủ medium/large; "Xem tất cả" mở sheet danh sách). Tab Trailer: hàng (thumbnail YouTube `hqdefault` 140×79 bo 8 + icon play + tên) → mở link YouTube ngoài. Tab Tương tự: lưới adaptive min 100 (poster 100).

### 5.5 PersonView (diễn viên / đội ngũ / công ty)
Nền đen. Ảnh 118×160 bo 14 + tên (largeTitle bold, co 0.6, 2 dòng) + bộ phận + số phim/series. Thẻ thông tin (nền trắng 7%, bo 16): Sinh (ngày dài theo ngôn ngữ + tuổi), Nơi sinh, Số tác phẩm · từ năm. **Tiểu sử** 4 dòng + nút "Xem thêm/Thu gọn" (>220 ký tự, có chevron). **Nổi tiếng với**: 10 poster 130 (kèm tên, vai, năm, ★ rating) rồi **Tất cả tác phẩm** lưới 100. Kid: lọc theo tuổi. Dữ liệu qua `TmdbDetail.person/known` (cache `/person/` 7 ngày). (Ghi chú dự án: bộ lọc trong trang diễn viên và gập mô tả đã được đưa vào yêu cầu.)

### 5.6 Chọn stream & tự động phát (`startPick`)
Quy trình khi bấm Phát/tập:
1. Nếu **không phải thủ công** và `reuseLast` bật và có `lastLinks[videoID]` → phát luôn bằng link cũ (fallback theo cài đặt), không gọi addon.
2. `addons` = addon bật, giới hạn theo `allowedAddons` (rỗng = tất cả).
3. **Tự động** nếu: không thủ công, `mode != manual`, và `scope` khớp (all / movies / series): hiện overlay "Đang tìm nguồn…" (nền đen 60% + spinner) → `collectStreams` → `StreamPicker.order` → phát stream đầu; nếu không có stream phát được → mở danh sách chọn.
4. **Tải xuống**: thu thập (25 s); đúng 1 nguồn phát được → tải luôn; nhiều → mở danh sách chọn.
5. **Thủ công**: mở sheet danh sách stream ngay (spinner trong lúc tải), timeout 25 s.
- `collectStreams`: chạy song song mọi addon stream; trả về khi (a) tất cả xong, hoặc (b) đã qua `timeout` giây (mặc định **3 s**) và đã có ≥1 stream, hoặc (c) quá **25 s**. Thăm dò mỗi 150 ms. Kết quả nhớ 10 phút (`StreamMemo`).
- **StreamPrefs** (mỗi profile): `mode` = `manual | first | highest | regex` (mặc định **highest**), `regex`, `fallback`(true; tự thử stream kế khi lỗi), `timeout`(3.0), `scope`(all), `allowedAddons`[], `reuseLast`(false), `allowP2P`(false: torrent/infoHash luôn ẩn), `onlyDebrid`(false, xem 5.6c). Giải mã thiếu khoá nào thì giữ mặc định khoá đó (không reset cả StreamPrefs).
- **Điểm stream** (`highest`): +1,000,000 nếu "likely playable" (**không** phải mkv/avi/wmv/flv/webm/ts hay AV1 với trình phát gốc – nhưng Orbo có mpv nên mkv vẫn chạy, chỉ bị hạ ưu tiên); +100×độ phân giải (2160/1440/1080/720/480 từ regex `2160p|4k|uhd`, …); +30 Dolby Vision, +20 HDR; +5 HEVC; +3 Atmos; +0.01×GB (≤99). **Âm thanh** (17/12, cùng regex mọi nền tảng, không phân biệt hoa thường): `truehd`→TrueHD, ngược lại `dts.?x\b`→DTS:X, `dts.?hd|dts.?ma`→DTS-HD, `\bddp|dd\+|e-?ac-?3|dolby digital plus`→DD+; có `atmos` thì thêm "Atmos" (vd `TrueHD Atmos`, `DD+ Atmos`, hoặc chỉ `Atmos`). Nhãn hiển thị: `4K · Dolby Vision · HEVC · TrueHD Atmos · 12.3 GB`. `regex`: stream khớp lên đầu. `first`: giữ thứ tự addon.
- **Danh sách stream** (sheet có NavigationStack, tiêu đề "Nguồn"): mỗi dòng: tên (bold), nhãn chất lượng (chữ `accent` caption bold), chi tiết (caption xám 3 dòng); chỉ hiện stream `playable` (http/https). **Bấm giữ** → "Sao chép link luồng" (toast). Nút Hủy trên thanh.
- Phát: `PlayRequest(meta, videoID, title, url, start (giây; nếu progress ≥0.95 thì 0), streams (danh sách đã xếp để fallback), fallback, extraSubs (sub kèm stream), chosen)` → `fullScreenCover(PlayerScreen)`.

### 5.6a Cùng nguồn cho tập sau (Cane chốt 18/12; iOS, Android + TV, web)
- Mỗi profile có `seriesPicks{imdb series → SeriesPick}` (đồng bộ qua Supabase như mọi khoá profile; giữ **100** series mới nhất theo `at`). `SeriesPick = {addon (tên addon), group (nhóm phát hành, chữ thường, "" nếu không đọc được), res, hdr, dv, codec, debrid (bool), sub? (ngôn ngữ phụ đề chọn tay; "off" = tắt phụ đề; "unknown"), at (ms)}`. Chỉ ghi khi có thay đổi (so sánh bỏ qua `at`).
- **Ghi**: app: mỗi lần lưu tiến độ (~20 s, khi ready) và lúc thoát/đổi tập, nếu là series: lấy stream đang phát (mục trong danh sách, trước khi resolve debrid) → `addon/group/res/hdr/dv/codec/debrid`; `sub` chỉ ghi khi người dùng **tự chọn** phụ đề trong player (tắt = "off"; mã lấy theo `subPriority` khớp, không có thì `lang` thô). Web: khi bấm phát một nguồn của series (chỉ phần stream, không ghi sub).
- **Nhóm phát hành** (`releaseGroup`, cùng regex mọi nền tảng, không phân biệt hoa thường), xét lần lượt `filename`, từng dòng `detail`, `name`: `(?:s\d{1,2}e\d{1,3}|\d{3,4}p|x26[45]|h\.?26[45]|hevc|web|bluray|hdtv)\S*-([a-z0-9]{2,15})(?:\.(?:mkv|mp4|avi|m4v|ts))?(?![a-z0-9.])`; bỏ các từ không phải nhóm: dl, rip, hd, sdr, hdr, x264, x265, h264, h265, hevc, web, ma, audio, dts, uhd, mkv, mp4. Ví dụ `Show.S01E02.1080p.WEB-DL.DDP5.1.H.264-NTb.mkv` → `ntb`.
- **Điểm giống** (`pickScore`): cùng group +8, cùng res +4, cùng addon +2, cùng hdr+dv +1, cùng debrid +1, cùng codec +1. Stream có điểm **≥ 6** (cùng nhóm, hoặc cùng chất lượng + cùng addon) được đưa **lên đầu** (điểm cao trước, cùng điểm giữ thứ tự cũ); phần còn lại giữ thứ tự theo `mode` (5.6). `StreamPicker.order(all, prefs, pick)` = xếp theo mode rồi `pickFirst`.
- **Áp dụng**: tự phát từ trang chi tiết, Tiếp tục xem (Home), tập kế/chọn tập trong player, TV; danh sách chọn tay (sheet nguồn, panel TV) cũng đưa nguồn giống lên đầu. Phim lẻ không dùng. `reuseLast` (link cũ của đúng tập) vẫn đi trước.
- **Phụ đề**: `sub` của series đứng **đầu** thứ tự ưu tiên phụ đề (`prio` = [sub] + subPriority) cho cả sub addon và sub nhúng; `sub == "off"` = coi như tắt tự bật phụ đề cho series đó. Chọn tay trong player vẫn thắng.

### 5.6b Debrid (TorBox, Real-Debrid, AllDebrid, Premiumize) – **chỉ iOS + Android, web KHÔNG làm** (Cane chốt 15/12; AllDebrid + Premiumize thêm 17/12)
Mục đích: nguồn torrent (stream của addon chỉ có `infoHash`, không có `url`) vốn bị ẩn nay phát được qua dịch vụ debrid **của chính người dùng** (mỗi người tự mua gói và nhập key; app không trả phí, không dùng key chung). Code iOS: `Debrid.swift`, `DebridSettings.swift`, nối vào `StreamSelect.swift` (collectStreams), `PlayerScreen.swift` (`load`), `DetailView.swift` (tải xuống).
- **Key**: 4 ô (TorBox, Real-Debrid, AllDebrid, Premiumize; id `torbox|rd|ad|pm`, slot `debrid.<id>`, cùng id trong `profiles.data.debridKeys`) trong Cài đặt → **Nội dung & Khám phá** → mục "Debrid" (ngay dưới "Nguồn ngoài", cạnh Addon; KHÔNG nằm trong Tải xuống & Lưu trữ; Cane chốt 15/12), lưu ở Keychain/EncryptedSharedPreferences, **chung cho mọi profile của máy** (`debrid.torbox`, `debrid.rd`). Nút "Lưu và kiểm tra": TorBox `GET https://api.torbox.app/v1/api/user/me` (đọc `data.email`); Real-Debrid `GET https://api.real-debrid.com/rest/1.0/user` (đọc `username`, `type`=premium); AllDebrid `GET https://api.alldebrid.com/v4/user` (đọc `data.user.username`, `isPremium`); Premiumize `GET https://www.premiumize.me/api/account/info?apikey=<key>` (`status=success`, `premium_until`). Auth: TorBox/RD/AllDebrid header `Authorization: Bearer <key>`; Premiumize query `apikey=` (không gửi header Bearer). Key rỗng = xoá. Sau khi đổi key xoá `StreamMemo` (bộ nhớ stream 10 phút).
- **Danh sách stream** (`expand`, chạy ngay trước khi lưu `StreamMemo`, chỉ khi có ít nhất 1 key): lấy các stream có `infoHash` và không có `url`, xếp theo `score`, khử trùng theo hash (chữ thường), giữ tối đa **16** hash.
  - TorBox (nếu có key): **1 request** `GET /torrents/checkcached?format=list&hash=h1,h2,...` (chấp nhận `data` là mảng chuỗi, mảng object có `hash`, hoặc object theo hash) → chỉ hash đã **có sẵn (cached)** mới thành mục phát được.
  - Premiumize (nếu có key): **1 request** `GET /api/cache/check?apikey=<key>&items[]=h1&items[]=h2...` → `response` là mảng bool theo thứ tự hash → hash `true` là có sẵn. Chạy **song song** với kiểm tra TorBox.
  - Real-Debrid / AllDebrid (nếu có key): API không còn kiểm tra cache, nên mỗi dịch vụ đưa **tối đa 5** ứng viên đầu (3 nếu đã có TorBox hoặc Premiumize; AllDebrid cũng 3 nếu đã có RD) cho các hash KHÔNG có sẵn ở TorBox/Premiumize, và thử khi phát.
  - Một hash có sẵn ở cả TorBox và Premiumize thì có 2 mục (mỗi dịch vụ một mục).
  - Mỗi mục debrid là bản sao của stream gốc với `url = orbo-debrid://<torbox|rd|ad|pm>/<hash>` (chỗ giữ chỗ, chưa phải link thật), `name` = `⚡ TorBox · <tên>`, `⚡ Premiumize · <tên>`, `RD · <tên>` hoặc `AD · <tên>` (⚡ = đã có sẵn). `playable` = URL http/https **hoặc** scheme `orbo-debrid`. Stream torrent gốc vẫn ẩn. Mục debrid cùng bảng xếp hạng với stream HTTP khác (`StreamPicker`).
- **Khi phát** (iOS: `PlayerModel.load`; mọi nơi bắt đầu phát đều đi qua đây: chọn tay, tự phát, tập kế, đổi nguồn, nguồn dự phòng): nếu URL là `orbo-debrid://` thì `resolve` ra link https thật rồi mới phát; thất bại = ghi lỗi "Debrid: file not available" và đi sang nguồn dự phòng như mọi lỗi phát khác (đã `tried` chỗ giữ chỗ để không lặp). Player ngoài (VLC/Infuse) **không** dùng cho mục debrid ở bản đầu (phát bằng player trong app). Kết quả `resolve` nhớ **3 giờ** theo `service|hash|videoID` (mục hết hạn bị xoá mỗi lần ghi, để phiên dài không giữ mãi).
  - TorBox: `POST /torrents/createtorrent` (form `magnet=magnet:?xt=urn:btih:<hash>`, `seed=3`) → `data.torrent_id` (đã cached thì tức thì, không tính vào hạn mức 60 torrent chưa cache/giờ) → `GET /torrents/mylist?bypass_cache=true&id=<id>` → `data.files[{id,name,size}]` → chọn file (xem dưới) → `GET /torrents/requestdl?token=<key>&torrent_id=<id>&file_id=<fid>&zip_link=false&redirect=false` → `data` là link https.
  - Real-Debrid: `POST /torrents/addMagnet` (form `magnet`) → `id` → `GET /torrents/info/<id>` (lấy `files[{id,path,bytes}]`) → chọn file → `POST /torrents/selectFiles/<id>` (form `files=<fid>`) → hỏi `GET /torrents/info/<id>` mỗi **1,2 s**, tối đa **10 lần**: `status=="downloaded"` thì lấy `links[0]` → `POST /unrestrict/link` (form `link`) → `download` là link https. Lỗi (`magnet_error`/`error`/`virus`/`dead`) hoặc hết 10 lần: `DELETE /torrents/delete/<id>` (không để torrent treo trong tài khoản) và coi là không khả dụng. Giới hạn của RD: 250 request/phút.
  - AllDebrid: `POST /v4/magnet/upload` (form `magnets[]=<hash>`) → `data.magnets[0].id`, `ready`. Chưa `ready` thì hỏi `POST /v4.1/magnet/status` (form `id`) mỗi **1,2 s** tối đa **10 lần**: `statusCode==4` = sẵn sàng, `>=5` = lỗi. Không sẵn sàng → `POST /v4/magnet/delete` (form `id`) và coi là không khả dụng. Sẵn sàng → `POST /v4/magnet/files` (form `id[]`) → cây file (`n` tên, `e` con, `s` cỡ, `l` link) duỗi phẳng (tên = đường dẫn) → chọn file → `POST /v4/link/unlock` (form `link`) → `data.link` là link https (link `delayed` = không khả dụng).
  - Premiumize: `POST /api/transfer/directdl?apikey=<key>` (form `src=magnet:?xt=urn:btih:<hash>`) → `content[{path,size,link,stream_link}]` → chọn file (tên = `path`) → dùng `link` (không dùng `stream_link` vì là bản transcode).
  - **Chọn file**: chỉ xét file video (mkv, mp4, avi, m4v, mov, ts, webm, wmv, mpg, mpeg; không có thì xét tất cả). Với series (`videoID` dạng `tt123:S:E`): file có tên khớp regex (không phân biệt hoa thường) `s0*S[ ._-]*e0*E(?!\d)` hoặc `(?<!\d)Sx0*E(?!\d)`, nhiều file thì lấy file lớn nhất; không khớp thì chỉ chấp nhận nếu torrent chỉ có 1 file video, còn lại coi là không khả dụng. Phim: file video lớn nhất.
  - Form gửi `application/x-www-form-urlencoded`; mã khác 2xx hoặc không có trường cần thiết = không khả dụng.
- **Tải xuống**: bấm tải một mục debrid thì `resolve` trước rồi tải link thật; lỗi hiện toast "Nguồn debrid không khả dụng".
- **Usenet (stream Stremio có `nzbUrl`, Cane chốt 15/12; chỉ qua TorBox)**: đọc thêm trường `nzbUrl` (và bỏ qua `servers`, `rarUrls`, `zipUrls`, `7zipUrls`, `tgzUrls`, `tarUrls`). Stream chỉ có `nzbUrl` (không `url`, không `infoHash`) và người dùng **có key TorBox** thì thêm mục `orbo-debrid://tbnzb/<base64url(nzbUrl)>` tên "📰 TorBox Usenet · …", tối đa 8 mục/title, không kiểm tra cache được nên thử khi phát. Khi phát: `POST /usenet/createusenetdownload` (form `link`=NZB URL, `post_processing=-1`) → `data.usenetdownload_id` → hỏi `GET /usenet/mylist?bypass_cache=true&id=<id>` mỗi 2 s tối đa 45 lần (~90 s) đến khi `download_finished` hoặc `download_present` = true → chọn file như torrent (cùng `pick`) → `GET /usenet/requestdl?token=<key>&usenet_id=<id>&file_id=<fid>&zip_link=false&redirect=false` → `data` là link https. Quá 90 s hoặc lỗi = nguồn không khả dụng, sang nguồn dự phòng. TorBox Usenet cần gói TorBox có Usenet của chính người dùng. **Không làm**: tải NZB trực tiếp từ nhà cung cấp NNTP (cần client NNTP + giải yEnc + repair/unrar, Stremio làm việc đó bằng streaming server riêng chạy trên máy, không có trên iOS). Chưa kiểm chứng với tài khoản thật, nhất là tham số `usenet_id` của requestdl.
- **Chưa làm (ghi để sau)**: NNTP trực tiếp, Debrid-Link/Offcloud/EasyDebrid, mở player ngoài cho mục debrid. Stream Usenet mà addon trả sẵn **link HTTP** thì đã phát được như mọi stream HTTP.
- Chưa thử với tài khoản thật (viết theo tài liệu API); lỗi nào gặp khi Cane test thì sửa chung cho cả hai nền tảng.

### 5.6c Chỉ hiện link debrid (Cane chốt 17/12; **mọi nền tảng**: iOS, Android, web)
- Toggle theo profile `stream.onlyDebrid`, **mặc định TẮT** (người dùng P2P / link HTTP thường vẫn thấy mọi nguồn). Vị trí: Cài đặt → Phát → Chọn nguồn, ngay dưới "Cho phép nguồn P2P" (iOS/Android); web: Cài đặt → Phát → mục "Nguồn" dưới Trình phát ngoài. Chữ: "Chỉ hiện link debrid" / "Only debrid links"; mô tả "Bật: danh sách nguồn chỉ giữ link qua dịch vụ debrid (TorBox, Real-Debrid...). Tắt: hiện mọi nguồn."
- Bật: sau `collectStreams` (sau `Debrid.expand`, **sau** StreamMemo nên đổi toggle có hiệu lực ngay) chỉ giữ stream `isDebrid`. Áp cho mọi nơi dùng `collectStreams`: danh sách nguồn, tự phát, đổi nguồn trong player, tải xuống (quét thông báo không đổi). Web áp trong sheet chọn nguồn.
- `isDebrid`: có `url` và (scheme `orbo-debrid` **hoặc** `name` (chữ thường) khớp `\[(rd|tb|ad|pm|dl|ed|oc|pio|pkp)[+⚡ ]|\b(rd|tb|ad|pm|dl|ed|oc)\s?(\+|⚡)|debrid|torbox|premiumize|offcloud` **hoặc** URL (chữ thường) khớp `real-?debrid|torbox|alldebrid|premiumize|debrid-?link|offcloud|easydebrid|/resolve/|/playback/|/streaming_provider/`). Bắt được: Torrentio/StremThru `[RD+]`, `[TB download]`; Comet `[RD⚡]`; MediaFusion `RD ⚡`; mục ⚡ TorBox / RD / 📰 TorBox Usenet của Orbo. Code: iOS `StreamItem.isDebrid` (StreamSelect.swift), Android `StreamItem.isDebrid` (Models.kt), web `isDebrid` (addons.ts). Đổi regex thì đổi cả ba.

### 5.7 Tải xuống từ chi tiết
- Cài đặt `askDownloadSubs` bật: sau khi chọn nguồn (đợi 0.7 s) mở **DownloadSubsSheet**: nhóm "Phụ đề rời" (từ addon phụ đề, chỉ ngôn ngữ trong danh sách ưu tiên, xếp theo thứ tự ưu tiên) và "Phụ đề từ addon của luồng"; checkbox (haptic select); mặc định tick **một** phụ đề cho mỗi ngôn ngữ ưu tiên; nút "Tải xuống (N phụ đề)" và "Tải xuống không kèm phụ đề".
- Tắt: tự gom `s.subs` + (cho 2 ngôn ngữ ưu tiên đầu) sub đầu khớp từ addon phụ đề.
- Bấm "Tải" → toast "Đã thêm vào tải xuống" → `DownloadManager.start(...)` (mục 8).
## 6. Trình phát (PlayerScreen + PlayerModel + mpv)

### 6.1 Chọn engine & khởi chạy
- **Hai engine**: AVPlayer (MP4/M4V/MOV/M3U8 – giữ Atmos EAC3/HDR/Dolby Vision, AirPlay) và **mpv/MPVKit** (mọi định dạng khác: mkv, avi, wmv, flv, webm, ts, m2ts, ogm và mọi đuôi lạ). Quy tắc: đuôi `mp4|m4v|mov|m3u8` → AVPlayer, còn lại → mpv **ngay**, không thăm dò container (tránh trễ). **Android**: ExoPlayer/Media3 là engine chính (hỗ trợ MKV, HLS, DASH, HDR, Dolby bằng decoder máy); libmpv chỉ làm dự phòng nếu cần codec Exo không có.
- Cài đặt **trình phát ngoài** (`playerChoice`): `internal | outplayer | vlc | infuse`. Nếu chọn app ngoài và link là http(s), không phải bản tải offline, và app đó đã cài (`canOpenURL`) thì đóng player và mở app đó: VLC `vlc-x-callback://x-callback-url/stream?url=<enc>`, Infuse `infuse://x-callback-url/play?url=<enc>`, Outplayer `outplayer://<url>`. Android: `Intent.ACTION_VIEW` + setDataAndType(video/*) (có `package` cụ thể nếu chọn VLC `org.videolan.vlc`, Outplayer…); thiếu app → quay lại player nội bộ.
- Watchdog khởi động: AVPlayer **7 s** không `readyToPlay` → coi là lỗi; mpv **20 s** không ra khung hình → lỗi. Lỗi → (1) nếu đang AVPlayer thì thử mpv cùng vị trí (`max(time, pendingSeek)`) → (2) nếu `fallback` bật thì thử stream kế tiếp chưa thử (giữ vị trí) → (3) hiện hộp lỗi.
- AVPlayer **có tiếng + đồng hồ chạy nhưng `presentationSize == 0` sau 2.5 s** (HEVC10/DV/AV1 không giải mã được) → chuyển mpv tại vị trí hiện tại.
- Header HTTP riêng của stream (`behaviorHints.proxyHeaders.request`) áp dụng cho cả AVURLAsset (`AVURLAssetHTTPHeaderFieldsKey`) và mpv (`http-header-fields`) và khi tải phụ đề.
- Mở video khi có `start`: AVPlayer seek sau `readyToPlay` nếu start>5 s; mpv dùng option `start`.
- Màn luôn sáng khi phát (`isIdleTimerDisabled`), thanh trạng thái ẩn, **khóa landscape** khi vào (`Orient.set(.landscape)`) và trả lại portrait (iPad: tự do) khi thoát; trả lại độ sáng gốc nếu người dùng vuốt đổi độ sáng. Android: `FLAG_KEEP_SCREEN_ON`, sensor-landscape, immersive sticky, trả brightness `-1`.
- **Cấu hình mpv** (chất lượng): `vo=gpu-next`, `gpu-api=vulkan`, `hwdec=videotoolbox` (+ `hwdec-software-fallback=300`), `ao=audiounit`, `audio-channels=auto`, `target-colorspace-hint=yes`, `tone-mapping=auto`, `hdr-compute-peak=yes`, `keep-open=yes`, `network-timeout=20`, `demuxer-lavf-probesize=2000000`, `analyzeduration=1`; bộ đệm mạng xem **6.10**. **Phụ đề do Orbo tự vẽ**: `sid=no`, `sub-visibility=no`, `sub-auto=no`; track nhúng được đọc qua `sub-text` (và `secondary-sub-text`); chỉ phụ đề dạng ảnh (PGS/VobSub) để mpv tự vẽ (`sub-visibility=yes`). Android Exo: bật `DefaultRenderersFactory.EXTENSION_RENDERER_MODE_PREFER` không bắt buộc; tắt vẽ sub của Exo (`setTextRendererDisabled`/dùng overlay Compose) để thống nhất kiểu.
- Tiến độ: mỗi ~**20 s** (khi ready) và khi dừng/thoát → `onProgress(position,duration)` → `app.record` (history + thời gian xem, 2.3 "Nhật ký thời gian xem") + `rememberLink(videoID, currentURL)` + `rememberPick` (5.6a). Nguồn `ext:` không vào history. Khi thoát gọi `flushHistory` (gửi Cinesense). `record` đặt `completed` khi progress ≥ **0.9**.
- Khi nguồn trống (mở từ Continue) sau 4 s nền thu thập thêm danh sách nguồn (6 s) để panel "Nguồn" và fallback có dữ liệu.

### 6.10 Tốc độ stream / giảm buffering (17/12, iOS + Android; web không có player)
Lý do buffer liên tục với file lớn (vd remux 4K 60-80 Mbit/s = 8-10 MB/s) trên mạng chậm hơn bitrate: bộ đệm cũ quá nhỏ (mpv 64 MiB ≈ 7 s của file như vậy, ExoPlayer mặc định 50 s nhưng giới hạn ~13 MB/track) và sau mỗi lần cạn chỉ chờ ~1 s dữ liệu rồi phát tiếp → phát/dừng mỗi 2 s. Sửa:
- **iOS mpv** (`MPVCache.options()`): `cache=yes`, `cache-pause-initial=no` (vào phim nhanh), `cache-pause-wait=4` (sau khi cạn chờ đủ 4 s mới phát lại), `demuxer-readahead-secs=300`, `cache-secs=300`, `demuxer-seekable-cache=yes` (tua trong phần đã tải không tải lại), `stream-buffer-size=4MiB` (mặc định 128 KiB), `stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=8,multiple_requests=1` (rớt kết nối thì nối lại, giữ kết nối keep-alive). Máy còn trống > 4 GB: `cache-on-disk=yes`, `demuxer-cache-dir=<tmp>/mpv-cache`, `demuxer-max-bytes=1024MiB`, `demuxer-max-back-bytes=128MiB` (đệm trên đĩa, không tốn RAM, mpv tự xoá khi đóng). Còn ít chỗ: đệm RAM `demuxer-max-bytes` 256 MiB (máy ≥ 6 GB RAM) hoặc 128 MiB, back 32 MiB.
- **iOS AVPlayer**: `preferredForwardBufferDuration = 120` cho link mạng (file offline không đặt).
- **Android ExoPlayer** (`StreamTuning`): `DefaultLoadControl` min 20 s, max 300 s, bắt đầu phát sau 2 s, sau khi cạn chờ **6 s**; `targetBufferBytes` = 40 % heap (48-320 MB), `prioritizeTimeOverSizeThresholds=false`, back buffer 20 s; manifest `android:largeHeap="true"`. Dữ liệu qua `OkHttpDataSource` dùng chung 1 `OkHttpClient` (connection pool keep-alive, HTTP/2, **không** cache đĩa cho video, đọc timeout 30 s) bọc trong `DefaultDataSource` (file:// và content:// vẫn chạy); `DefaultLoadErrorHandlingPolicy(8)` (thử lại 8 lần trước khi coi là lỗi nguồn). `DefaultRenderersFactory.setEnableDecoderFallback(true)`: decoder đầu từ chối track 4K HDR/DV thì thử decoder kế (DV rơi về lớp nền HDR10/HEVC).
- Giới hạn: mạng chậm hơn bitrate trung bình của file thì không cách nào hết buffer hẳn; bộ đệm lớn chỉ giúp đệm trước lâu hơn và không phát/dừng liên tục. Chọn bản nhỏ hơn (1080p/ít GB) vẫn là cách chắc nhất.

### 6.11 HDR / Dolby Vision / Atmos (17/12)
- iOS: AVPlayer (MP4/MOV/HLS) phát HDR10/HLG/Dolby Vision và **Dolby Atmos (E-AC-3 JOC)** gốc, có spatial audio (`allowedAudioSpatializationFormats = .monoStereoAndMultichannel`, `setSupportsMultichannelContent(true)`). mpv (MKV): HDR/DV qua `gpu-next` + EDR (`target-colorspace-hint`), TrueHD/DTS-HD được giải mã thành PCM đa kênh (không giữ object Atmos – giới hạn của iOS với mpv).
- Android: ExoPlayer phát HDR/DV bằng decoder máy (SurfaceView), passthrough AC3/E-AC3 (Atmos)/DTS/TrueHD tự bật khi đầu ra (TV/soundbar HDMI) hỗ trợ. Điện thoại không có decoder TrueHD/DTS → nguồn lỗi và tự sang nguồn dự phòng (cần ffmpeg extension, chưa làm vì phải nâng Media3 ≥ 1.5).
- Nhãn chất lượng ở danh sách nguồn xem 5.6.

### 6.12 Bộ nhớ (memory leak, 17/12)
- App vào nền khi player đang mở: **tạm dừng** (iOS `didEnterBackground`, trừ khi đang AirPlay; Android `ON_STOP`). Player bị bỏ chạy hàng giờ ở nền vẫn tải và giữ bộ đệm.
- App vào nền / cảnh báo bộ nhớ: xoá cache RAM (iOS `MemoryTrim.run()`: ImageLoader, LogoTone, DetailMemo, MetaPrefetch, RAM của URLCache và ResponseCache; Android `onTrimMemory(UI_HIDDEN)`: Coil memory cache, LogoTone, MetaPrefetch, DetailMemo, `Net.ram`). Bản trên đĩa giữ nguyên nên không tải lại.
- Giới hạn cứng: ImageLoader NSCache 300 ảnh **và 160 MB** (cost = byte bitmap); LogoTone ≤ 120 ảnh; `StreamMemo` xoá mục quá 10 phút mỗi lần ghi; `Debrid.resolved` xoá link quá 3 giờ; MetaPrefetch ≤ 500; HomeView `epCache` ≤ 200; ResponseCache RAM ≤ 400 mục và ≤ 48 MB; `releaseDates2` (UserDefaults) ≤ 3000; Android SharedPreferences `orbo-prefetch` ≤ 600, `orbo-snap` ≤ 120, `orbo-released3` ≤ 3000 (SharedPreferences giữ cả file trong RAM).
- iOS `SpokeSpinner` (kéo làm mới) chỉ chạy đồng hồ khi đang quay (trước đây 12 lần/giây suốt phiên).

### 6.2 Màn tải (trước khi ready)
Nền đen + backdrop (opacity 35%) + gradient đen 70% xuống đáy; ở giữa **logo title** (tối đa 320×130) + dòng trạng thái: "Đang dựng trình phát" (AVPlayer) / "Đang mở luồng" (mpv) / "Đang tìm nguồn" (đổi tập). Nút ← ở góc phải-trên **đúng chỗ** với lúc đang phát.

### 6.3 Điều khiển (hiện khi chạm; tự ẩn sau **4 s** nếu không pause/panel)
- Gradient đen 55% trên → trong → 65% dưới. Hàng trên (phải): 🔒 khóa (haptic medium), ← thoát.
- Giữa: **⏪10** (34 pt) · **Play/Pause** (48 pt) · **⏩10**, cách nhau 64.
- Dưới-trái: **tên phim** (title2 bold), dòng tập "S2 E3 • Tên tập"; **thanh tiến độ** (Slider trắng) — khi kéo hiện bong bóng giờ (headline monospaced, nền đen 55%, nằm trên đầu núm); hàng icon: ⏭ Tập kế (nếu có), 💬 Phụ đề, 🔊 Âm thanh, ☁ Nguồn, ⏲ **Tốc độ** (Cane 18/12: icon đồng hồ khi 1x, khác 1x thì hiện chữ "1.5x"; mở panel Tốc độ), AirPlay (AVPlayer) hoặc "nhân đôi màn hình" (mpv: hiện gợi ý dùng Screen Mirroring), ⤢ Fill/Fit (đổi icon), ⧉ Tập (series); phải: `thời gian / tổng`.
- **Khóa**: chặn mọi cử chỉ; chạm màn hình chỉ hiện nút 🔓 (haptic medium để mở).
- Hiệu ứng điều khiển: fade 0.2 s (`easeInOut`).

### 6.4 Cử chỉ (kiểu Netflix)
- **Chạm 1 lần**: hiện/ẩn điều khiển. **Chạm đúp trái/phải** (theo nửa màn hình): tua −10/+10 s; liên tiếp trong 0.7 s thì **cộng dồn** (+10, +20, +30…); hiệu ứng `SeekFlash`: "+N ›" sát mép (padding 44) – chevron trượt ra ngoài 34 pt và mờ dần (easeOut 0.45 s, phát lại mỗi lần chạm); tắt sau 0.7 s.
- **Kéo ngang** (ngưỡng 14 pt): tua theo kéo, **180 s trên cả bề rộng màn**; hiển thị giữa màn "+1:25" (title2 heavy) và giờ đích bên dưới; commit khi nhả tay; **haptic `tick` (rigid, mạnh) mỗi khi độ chênh vượt qua một phút tròn**.
- **Kéo dọc**: nửa **trái = độ sáng**, nửa **phải = âm lượng** hệ thống (`MPVolumeView`); đổi 1.0 trên 60% chiều cao màn; HUD thanh dọc 150 pt (capsule trắng 25% + trắng) cùng icon (☀ / 🔈 / 🔇) ở mép tương ứng (padding 76), tự tắt sau 0.9 s.
- **Pinch**: zoom >1.08 → Fill (cắt tràn màn), <0.92 → Fit; animation mặc định.
- Panel mở hoặc đang khóa → cử chỉ nền bị chặn.

### 6.5 Panels (bên phải, rộng 340, nền `ultraThinMaterial` + đen 40%, nền ngoài đen 45%; chạm ngoài đóng)
- **Nguồn**: tối đa 60 stream phát được; dòng "Addon · 4K · HEVC · 12 GB" + chi tiết; đang phát = nền trắng chữ đen + ✓; chọn → `switchTo` (giữ vị trí, load lại, KHÔNG tính là lỗi).
- **Âm thanh**: danh sách track (AVMediaSelection hoặc mpv `track-list`), đang chọn tô trắng. **Tự chọn theo cài đặt `audioLang`** (mặc định `original` = ngôn ngữ gốc của phim lấy từ TMDB `original_language`, `cn`→`zh`): 0.6 s sau khi ready, chỉ khi có >1 track và track hiện tại chưa khớp.
- **Tập** (series): picker mùa + danh sách tập; chọn → `playEpisode`: lưu tiến độ, thu thập stream theo `StreamPrefs` (wait ≥4 s), phát stream xếp đầu, reset phụ đề/offset, nạp lại phụ đề + `matchRelease`; không có nguồn → hiện lỗi "No playable source for the next episode".
- **Phụ đề** – panel toàn màn nền đen 88%, **3 cột**:
  1. *Ngôn ngữ* (rộng 210): nhóm theo tên ngôn ngữ + số lượng "(n)"; mục "Unknown" (sub không có nhãn ngôn ngữ thật) xếp đầu theo vị trí trong ưu tiên.
  2. *Phụ đề*: danh sách trong nhóm; mỗi dòng: tên addon (+ " · Khớp bản" nếu `matched`), dòng phụ = id/tên file; đang chọn = nền trắng, ✓ (hoặc số 1/2 khi song ngữ).
  3. *Kiểu* (rộng 240): **Độ trễ phụ đề** bước ±0.1 s (hiện `+0.000s`, nút Reset vàng), **Cỡ chữ** 12–40 bước 2 (mặc định 20), **Vị trí** 0–100% bước 5 (mặc định **5%** từ đáy), công tắc **Song ngữ**.
  Công tắc lớn bật/tắt toàn bộ phụ đề (tắt → hiện chú thích `subsOffNote`).
- **Tốc độ** (Cane 18/12, iOS + Android + Android TV; kiểu YouTube): thẻ dưới đáy (nền xám 13%, bo 24, rộng ≤720): vạch kéo, số lớn "1.00x", hàng **− [slider] +** (0.25x–4x, bước 0.05, nút tròn 56–60 trắng 12%), hàng chip **0.25 · 0.5 · 0.75 · 1.0 · 1.25 · 1.5 · 2.0 · 3.0 · 4.0** (đang chọn = trắng chữ đen), chú thích "1.0 = Bình thường". Tốc độ giữ suốt phiên player (đổi nguồn, tập kế), mở player mới = 1x. iOS: AVPlayer `defaultRate` + `rate`, `audioTimePitchAlgorithm = .spectral` (giữ cao độ giọng tới 4x); mpv property `speed`. Android: `ExoPlayer.setPlaybackSpeed`. tvOS (AVPlayerViewController): menu tốc độ hệ thống với cùng 9 mức. Web không có player.
- Thứ tự sub trong UI: Unknown trước, rồi theo `subPriority`, rồi còn lại **giữ thứ tự addon** (sắp ổn định bằng chỉ số gốc); "chỉ ngôn ngữ ưu tiên" (`onlyPreferredSubs`) ẩn phần còn lại.

### 6.6 Phụ đề – nạp, chọn tự động, vẽ
- **Nguồn phụ đề** (hợp nhất, loại trùng theo URL / id dài / tên file): (a) phụ đề kèm stream (`stream=true`, "Unknown"), (b) mọi addon `subtitles` (OpenSubtitles… timeout 20 s), (c) track nhúng trong file (mpv): `embedded:<id>`, tên "Built-in", đánh dấu bitmap (PGS)/forced.
- **Danh sách phụ đề rời (14/12)**: gộp trùng theo URL, `id` dài, và **tên file ở cuối URL** (không dấu hỏi, không phân biệt hoa thường) với sub rời/không rõ ngôn ngữ; nếu một addon đã liệt kê sub rời **có tên file**, bỏ các mục id-only của chính addon đó có "ngôn ngữ" là nhãn release (dài >8 ký tự hoặc chứa ký tự không phải chữ cái, ví dụ `[V1E] WEBRip SRT · <id>`) vì không đọc được. Không có mục có tên nào thì giữ nguyên.
- **Tự chọn** (khi `autoSubs` bật & người dùng chưa chọn tay): ưu tiên (1) sub `matched` (trùng tên file), (2) nếu `preferLooseSubs`: sub "loose" của addon stream, (3) lần lượt từng ngôn ngữ trong `subPriority` (mục "unknown" nghĩa là sub nhãn lạ), không bao giờ tự bật song ngữ. Track nhúng sẽ thay sub addon nếu xếp hạng **bằng hoặc tốt hơn** (trừ khi sub addon đã `matched`/loose được ưu tiên). **Chế độ forced** (`sub_forced`, chỉ mpv): nếu âm thanh đang phát bằng ngôn ngữ chính của profile → chỉ bật track *forced* ngôn ngữ đó, không có thì tắt hẳn.
- **Khớp bản phát hành** (`matchRelease`): chờ player ready + 2 s, tính **OpenSubtitles hash** (size + checksum 64 KiB đầu/cuối bằng 2 Range request; hoặc `videoHash/videoSize` từ stream), gọi lại addon phụ đề với `videoHash`, `videoSize`, `filename` (như Stremio) rồi **hợp** với danh sách cũ (không thu hẹp).
- **Độ trễ**: `subOffsets[videoID]` lưu theo từng tập/phim trong profile (xóa khi = 0); áp vào cue (`t - offset`) và `sub-delay` của mpv cho track nhúng.
- **Tự đồng bộ** (`sub_autoSync` mặc định bật, ngưỡng `sub_syncTol` 300 ms; chỉ mpv + có track nhúng chữ): lắng nghe track nhúng (ưu tiên tiếng Anh) tối đa 300 s hoặc đủ 25 mốc, so với thời điểm bắt đầu cue của sub addon, tìm offset tốt nhất (quét ±120 s bước 0.1 rồi tinh chỉnh ±0.1 bước 0.02; chỉ nhận khi ≥60% khớp trong 0.3 s và hơn offset 0 ít nhất 3 cue; bỏ qua mốc ngay sau khi tua). Áp dụng → toast đen "Đã đồng bộ phụ đề +1.4s" 3.5 s.
- **Làm sạch SDH** (`sub_stripSDH`): bỏ `[tiếng động]`, `(thở dài)`, dòng nốt nhạc ♪♫, nhãn người nói "NAME:".
- **Parser**: SRT/VTT/ASS-chuyển; chuẩn hóa EOL; thời gian `hh:mm:ss,mmm` hoặc `.`; mã hóa: UTF-16 BOM, UTF-8, Windows-1252, Latin-1; bỏ BOM. Thẻ `<b> <i> <u>` và `{\b1}`/`{\i1}` được **giữ** (đậm/nghiêng/gạch chân), mọi tag/override khác bị loại, `\N` → xuống dòng.
- **Vẽ** (`StyledCue`): nền **trong suốt** mặc định (không hộp đen: `sub_bgOp = 0`), chữ semibold (heavy nếu đậm), căn giữa, viền đen (2 lớp shadow radius 1) + bóng (radius 3, đen 90%). Cài đặt: font (default/rounded/serif/mono), đậm, màu chữ (#FFFFFF), độ đục chữ 0.2–1 (mặc định **0.99**), màu nền (#000000), độ đục nền 0–1, viền (bật), bóng (bật). **Phụ đề thứ hai** (song ngữ): **bật theo mặc định** (mọi nền tảng, 2026-12), màu mặc định #FFD60A, nghiêng (bật), đậm (tắt), cỡ **18** (10–40), vị trí `below` (dưới phụ đề chính) hoặc `top` (trên cùng video, cách 24). Phụ đề chính căn đáy với padding `12 + subPos×(cạnh ngắn − 120)`; khi điều khiển đang hiện thì đẩy lên tối thiểu 130 pt (animation 0.2 s). Padding ngang 60.
- Trang cài đặt "Giao diện phụ đề" có **khung xem trước** (170 cao, gradient xám-xanh, câu mẫu "The name is Sherlock Holmes." / "And the address is 221B Baker Street.") và nút "Đặt lại mặc định" (xóa các khóa `sub_*`, `subSize`, `subPos`, `sub2_*`; toast).

### 6.7 Bỏ qua intro / Tập kế / Tự phát
- **IntroDB** (`https://api.introdb.app/segments?imdb_id=&season=&episode=`, cache 7 ngày): `recap`, `intro`, `outro` `{start_sec,end_sec}`; chỉ cho series có id `tt:S:E`, không offline. Segment đang "active" khi `start-1 ≤ time < end-1`.
- Nút **Bỏ qua intro/recap/credits** (viên thuốc `ultraThinMaterial` viền trắng 50%, góc dưới-phải, trên điều khiển 110 pt / khi ẩn 60 pt): bấm → seek tới `end`. Cài đặt **`autoSkipIntro`**: tự seek 1 lần/segment (trừ outro).
- **Tập kế**: nút trắng "Tập kế ⏭" xuất hiện khi còn ≤40 s (hoặc đang trong outro), video >300 s, có tập sau. Cài đặt **`autoNext`**: còn ≤10 s hiện hộp đếm ngược "Tập kế sau Ns" + nút Hủy / Phát ngay; hết giờ (≤0.4 s) tự chuyển. Hủy 1 lần thì không hỏi lại ở tập đó.
- **Hướng dẫn cho phụ huynh**: `GET https://api.tiffara.com/titles/<imdb>/parentsGuide` (cache 3 h): lấy tối đa 5 mục (Nudity/Violence/Profanity/Alcohol/Frightening) mức cao nhất trội hơn "none"; hiện 1 lần khi video ready, **7 s** ở góc trên-trái (vạch trắng 3 pt bên trái, tên đậm + mức xám).

### 6.8 Hộp lỗi
Hộp đen 80% bo 12: "Không phát được" + chi tiết (host · đuôi file, addon · tên stream, 4 dòng lỗi gần nhất, chọn/copy được) + nút Quay lại.
### 6.9 Offline
`PlayRequest.offline` (phát bản tải): bỏ qua trình phát ngoài, IntroDB, matchRelease và hash; phụ đề lấy từ file đã tải.
## 7. Library (Danh sách của tôi) & Tìm kiếm

### 7.1 Library
- Tiêu đề lớn "Danh sách của tôi" (largeTitle bold); phải: nút **Nguồn** (`externaldrive.connected.to.line.below` → sheet SourcesView) và **Tải xuống** (`arrow.down.to.line` → sheet DownloadsView có drag indicator).
- Hàng chip: **Tất cả / Phim / Phim bộ** (viên thuốc, đang chọn nền `accent`, chưa chọn `ultraThinMaterial`) + nút sắp xếp (menu tròn): "Mới thêm" (`added`), "Cũ nhất" (`old`, đảo ngược), "A→Z", "Z→A"; lưu vào `libSort` của profile (✓ ở mục đang chọn).
- Lưới poster **adaptive min 105**, cách 10×12, đệm đáy 100. Rỗng → "Trống" giữa màn.
- **Kéo để làm mới** (cùng indicator Safari như Home; khoảng đẩy 50): `refreshFromAccount()` – tải lại profile từ Supabase (bỏ qua khi đang có thay đổi chưa upload).
- Chạm poster → chi tiết (zoom transition); bấm giữ → menu poster như 4.3.
- Dữ liệu = `watchlist` (Saved: id,type,name,poster); thêm mới chèn **đầu**.

### 7.2 Tìm kiếm
- Tiêu đề lớn "Tìm kiếm" + ô tìm viên thuốc `ultraThinMaterial` (icon kính lúp, nút ✕ xóa; submit label "Search"; không auto-capitalize/correct).
- **3 trạng thái giao diện**:
  1. *Focus + ô trống + chưa tìm* và có lịch sử: **Tìm gần đây** (tối đa 8, icon đồng hồ; nút "Xóa"; cả dòng ngang màn hình đều bấm được; chạm chỗ trống bên dưới danh sách thì đóng bàn phím; lưu **theo profile**: iOS/Android `recentSearches.<profile id>`, web `orbo.recent.<profile id>`; danh sách chung cũ bị xoá khi mở Tìm).
  2. *Đang gõ (≥2 ký tự, đang focus)*: **gợi ý tức thì** (debounce **220 ms**) từ TMDB `/search/multi` (tối đa 8, loại trùng tên; poster w92 34×50, tên semibold, "năm · Phim/Phim bộ", mũi tên ↖). Chạm gợi ý → phân giải IMDb id qua `/external_ids` rồi mở chi tiết (iPad: panel); không phân giải được thì điền ô. Dòng cuối "Hiện tất cả kết quả cho "…"" = commit.
  3. *Đã commit (Enter/Search/chọn từ lịch sử)*: kết quả đầy đủ.
- Chưa commit & không gõ: tiêu đề **"Đề xuất"** + danh sách `SearchRow` (ảnh nền 138×78 bo 6 + tên 2 dòng + năm + icon play) từ **TMDB trending day** (rỗng thì Cinemeta top). Tải 1 lần, giữ khi đổi tab. Mỗi mục TMDB (cả hàng trending/top khác dùng `Tmdb.resolve`): IMDb id lấy từ `/external_ids` **phải dẫn ngược về đúng title đó** qua `/find/<imdb>` (cùng loại, cùng TMDB id), không thì bỏ mục (Cane 18/12: bấm một phim lại mở phim khác); ảnh nền dòng lấy `backdrop_path` của TMDB (w780) vì title mới chưa có ảnh metahub; năm lấy từ ngày phát hành.
- **Kết quả** — **iPhone** (sau commit, đợi 300 ms chống giật): chip lọc **Tất cả / Phim / Phim bộ**; lưới **3 cột** (cách 10×12), kèm **nhãn loại** nhỏ (capsule đen 60%, chữ 10 pt) trên góc trái mỗi poster. **iPad** (kết quả hiện ngay khi gõ, đợi 50 ms, không cần commit): **3 hàng ngang vuốt được**, mỗi hàng có tiêu đề lớn (title2 bold) và liên kết "Xem tất cả" mở trang danh sách đầy đủ của nhóm đó: **Kết quả hàng đầu** (12 mục xếp theo độ khớp tên, phim và phim bộ xen kẽ), **Phim**, **Phim bộ**; poster cùng cỡ với Home (100 × `posterScale`); không có lưới. Spinner khi đang tải; "Không có kết quả" khi rỗng.
- **Cách tìm**: danh mục tìm kiếm (`searchCats`) = catalog `searchable` của addon đang bật, theo thứ tự user (`searchRows`, bật/tắt từng cái trong Settings). **Quy tắc tìm kiếm (Cane chốt 14/12, mọi nền tảng):** từ khoá chỉ gồm ký tự ASCII (không dấu, Latin cơ bản) → CHỈ hỏi Cinemeta (nhanh, không tốn request Cinesense). Từ khoá có dấu hoặc chữ không phải Latin (Việt, Đức, Hàn, Nhật…) → CHỈ hỏi Cinesense (nó tìm qua TMDB nên hiểu nhiều ngôn ngữ); không cài Cinesense thì vẫn dùng Cinemeta. Từ khoá có chữ riêng của tiếng Việt (ă â ê ô ơ ư đ và các dấu hỏi/ngã/nặng/mũ…, KHÔNG tính é è ü ç… dùng chung với ngôn ngữ khác) → gọi Cinesense với `lang=vi` bất kể ngôn ngữ profile. Addon tìm kiếm khác người dùng tự thêm vẫn chạy ở cả hai trường hợp (nhóm "ẩn"). Gợi ý khi đang gõ (điện thoại) theo cùng quy tắc. Sau khi bấm một kết quả, trang chi tiết lấy metadata từ Cinesense theo cùng id IMDb (`meta` gộp: tên/mô tả/thể loại/logo theo ngôn ngữ profile từ Cinesense, thiếu thì lấy Cinemeta; cache meta 7 ngày). **Nhóm chính** = catalog của nguồn được chọn theo quy tắc trên (Cinemeta hoặc Cinesense; movie + series), chạy song song; **nhóm "ẩn"** = addon tìm kiếm khác (không builtin, không phải Cinesense) hiện sau 1 liên kết nhỏ gạch chân (`searchHiddenAddons`) → trang danh sách. Gọi `…/catalog/<type>/<id>/search=<q>.json` KHÔNG cache. Gộp theo thứ tự catalog, **bỏ trùng theo id**, chỉ giữ có poster (nhóm chính). Kid: lọc tuổi.
- **Xếp hạng** (chạy trên máy): xen kẽ phim/phim bộ rồi sắp theo `Relevance.score` của tên (cả `originalName`): bằng nhau 100, tiền tố 80, đủ mọi từ 60, chứa chuỗi 40, mọi từ là tiền tố 30, có ≥1 từ 15 (so khớp bỏ dấu/hoa thường, `đ`→`d`); cùng điểm → **IMDb rating cao hơn** → thứ tự addon.
- Không chạy lại nếu cùng `(term, profile, reloadTick, lang)` khi quay lại tab (giữ kết quả + vị trí cuộn).
- Bàn phím: kéo cuộn ẩn bàn phím ngay ở kết quả; không ẩn ở danh sách gợi ý.
- **Kết quả hiện dần (14/12, mọi nền tảng)**: mỗi catalog trả về là hiện ngay (gộp theo thứ tự catalog, bỏ trùng id); spinner/ô xám chỉ khi chưa có kết quả nào. Gõ tiếp thì request cũ bị hủy, kết quả từ khoá cũ không đè lên từ khoá mới.
- **iPad / màn rộng – tìm trực tiếp (14/12)**: không có danh sách gợi ý; gõ ≥2 ký tự, debounce **250 ms**, tìm ngay theo từng chữ (không cần Enter; Enter chỉ thêm vào "Tìm gần đây"). Kết quả = **3 hàng ngang** vuốt được: **Kết quả hàng đầu** (12 mục xếp hạng đầu của danh sách trộn), **Phim**, **Phim bộ**; mỗi hàng có tiêu đề cỡ title2 bold, nút **Xem tất cả ›** (mở danh sách dọc toàn màn hình, như `SearchResultsList`), poster cỡ bằng Home (`100×posterScale`) + công tắc "hiện tên phim" theo `showTitles`; poster đầu hàng thẳng với mép trái ô tìm, hàng vuốt tràn mép; khoảng cách giữa các hàng ~26 pt. Đang chờ kết quả (chưa có gì) → **3 hàng ô xám nhấp nháy** cùng bố cục. Nút ✕ trong ô tìm xóa chữ **và giữ bàn phím**. "Tìm gần đây" và "Đề xuất" căn **lề trái**. Thanh tab nổi không dịch lên khi bàn phím mở.

### 7.3 SourcesView
Sheet cấu hình các nguồn ngoài Stremio (xem file `MediaSources.swift` – mục 9.9).
## 8. Tải xuống, Thông báo, Tracking

### 8.1 Tải xuống (`Downloads.swift`)
- **Lưu**: thư mục `Documents/Downloads`; metadata `downloads` trong UserDefaults (JSON). `DownloadItem`: id, title, remote url, file, progress (cập nhật theo bước ≥1% để không render lại liên tục), done, failed, paused, resumeFile, bytes, metaID/type, videoID, poster, subs[{lang,file}], metaName, season/episode/epName.
- **Bắt đầu** `start(title,url,meta,videoID,subs)`: tạo mục (chèn đầu), tải phụ đề **song song** (tối đa 8, lưu `<itemId>.<i>.<lang>.srt`, timeout 25 s), rồi `URLSessionDownloadTask`. Tên file kết quả `UUID.<ext>` (ext rỗng hoặc >5 ký tự → `mp4`).
- **Tạm dừng/Tiếp tục** = hủy task giữ `resumeData` (ghi `<id>.resume`), tiếp tục bằng `downloadTask(withResumeData:)`. Khởi động lại app: mọi mục chưa xong trở lại **trạng thái tạm dừng**. Hủy do người dùng không tính là lỗi.
- **Xóa/Hủy**: xóa file, resume, phụ đề; có hộp xác nhận (`dlDeleteTitle/Msg` nếu đã xong, `dlCancelTitle/Msg` nếu chưa).
- **Phát bản tải** (`DownloadsView.open`): `PlayRequest(offline: true, url = file local, extraSubs = phụ đề đã lưu, addon "offline")`.
- UI `DownloadsView`: gom **mỗi phim/series 1 thẻ** (thứ tự theo bản mới nhất). Thẻ rộng: poster 78×117 bo 8 + tên (headline 2 dòng) + loại + (series: "N tập đã tải", "M đang tải"; phim: "Phát" nếu xong, hoặc thanh tiến độ + % / "Tạm dừng" / "Lỗi" đỏ) + nút ⏸/▶ và ✕ đỏ (đang tải) hoặc 🗑 đỏ (đã xong). Nền `surface` bo 16. Series → trang `DownloadEpisodesView` (List nền `bg`; nhãn "S1 E2 · Tên tập", thanh tiến độ, nút điều khiển từng tập, sắp theo mùa/tập).
- **DownloadRing** (nút tròn dùng trên chi tiết/tập): mũi tên ↓ khi chưa tải → vòng viền trắng 25% + cung tiến độ màu `light` (tối thiểu 3%) + icon pause/play khi đang tải → dấu ✓ khi xong; chạm = bắt đầu / tạm dừng / tiếp tục.
- Android: DownloadManager hoặc WorkManager foreground service + OkHttp Range resume; lưu vào `filesDir/Downloads`; thông báo tiến độ.

### 8.2 Thông báo (`Notifier.swift`)
- **Hai công tắc** trong Cài đặt: *Tập mới / phim mới có nguồn* (`notifEnabled`, mặc định **bật**) và *Phim hot* (`notifHot`, mặc định **tắt**). Chỉ báo khi **có nguồn phát được thực sự** (stream http/https từ addon stream).
- Quét (`scan`): khi app active nếu quá **3 giờ** từ lần trước, và nền (BGAppRefresh `app.orbo.Orbo.refresh`, ≥3 giờ, đăng ký khi mở app, xếp lịch lại mỗi lần chạy / khi xuống nền). Cần quyền thông báo (xin lúc bật công tắc). Android: WorkManager `PeriodicWorkRequest` 3–6 giờ (tối thiểu 15 phút) + kênh thông báo + quyền `POST_NOTIFICATIONS`.
- Đối tượng: **watchlist + history** (loại trùng), tối đa **25** title. *Series*: lấy meta, tập đã phát sóng trong **14 ngày** gần nhất và chưa báo (`notified:<profileId>`), tối đa 2 tập mới nhất/title; có stream → báo "Tên series — S1E2 · Tên tập". *Phim*: ngày phát hành TMDB trong **60 ngày** gần đây & chưa báo → có stream → báo "Tên phim — ▶". *Phim hot* (nếu bật): 8 phim trending → tối đa **2** phim có nguồn: "🔥 ▶". Danh sách đã báo giữ 400 mục.
- Mỗi thông báo cũng ghi vào **nhật ký** (≤60, `notifLog`) hiện trong sheet 🔔 (chuông trên Home): tiêu đề, nội dung, "x phút trước". Thông báo hiện cả khi app đang mở (banner + list + sound).
- **Cập nhật app**: chỉ làm chấm trên chuông + dòng trong sheet (icon tải, "Có bản cập nhật", `v<ver> · Cập nhật ngay` + ghi chú) mở link tải; không push.

### 8.3 Tracking Trakt / Simkl / MDBList / WeTrakr (`Trackers.swift`) – theo từng profile
- **Thẻ dịch vụ dùng logo gốc** (Cane 18/12, mọi nền tảng): Trakt, Simkl, MDBList = mark chính thức 40 pt (iOS asset `tracker<Svc>`, Android `tracker_<svc>`, web `/trackers/<svc>.png`) + tên chữ đậm 28; WeTrakr = wordmark gốc của wetrakr.com cao 36. Màu thẻ: Trakt tím→đỏ, Simkl xám đen, **WeTrakr chàm `#4533E6→#6666FF`** (màu icon WeTrakr), MDBList xanh. Mark Trakt/Simkl lấy từ Simple Icons (nguồn: trang branding của dịch vụ), MDBList/WeTrakr lấy thẳng từ site.
- Token lưu **Keychain** theo khóa `trk.<service>.<profileId>.token/refresh`; username & cờ `reauth` trong UserDefaults. Client ID (Trakt/Simkl) lấy từ Cinesense `tracking-keys` (public) và nhớ lại.
- **Trakt**: OAuth **PKCE** (không secret): `https://auth.trakt.tv/oauth/authorize` với `redirect_uri=orbo://trakt`, `state`, `code_challenge` S256 (verifier 48 byte base64url) qua `ASWebAuthenticationSession`; đổi code ở `https://api.trakt.tv/oauth/token`; lấy username từ `/users/settings`; refresh token khi 401. Headers `trakt-api-version: 2`, `trakt-api-key`. Android: Custom Tabs + intent-filter `orbo://trakt`.
- **Simkl**: device flow (`/oauth2/device` → hiện mã/URL; thăm dò `/oauth2/token` theo `interval`), dự phòng PIN (`/oauth/pin`). Header `User-Agent: orbo/1.0`, `simkl-api-key`, query `client_id&app-name=orbo&app-version=1.0`.
- **WeTrakr** (17/12, iOS + Android; web chưa): device flow. `POST https://api.wetrakr.com/oauth/device/code` (JSON `client_id`) → hiện `user_code` + nút mở `verification_url` (cùng sheet với Simkl) → thăm dò `POST /oauth/device/token` (JSON `code`, `client_id`) theo `interval`: 400/429 = chờ tiếp, 200 = token, 410 hết hạn, 418 bị từ chối. Mọi request có header `wetrakr-api-version: 1`, `wetrakr-api-key: <client id>`, token ở `Authorization: Bearer`. Username từ `GET /account/settings`. Access token 7 ngày, refresh 180 ngày **xoay vòng** (`POST /oauth/token/refresh` JSON `refresh_token` → lưu cả token + refresh mới, đẩy lên account). Client id = app key WeTrakr (Settings > API của tài khoản WeTrakr), chèn lúc build từ GitHub secret **`WETRAKR_CLIENT_ID`** (iOS `Config.wetrakrClientID`, Android `BuildConfig.WETRAKR_CLIENT_ID`); trống = báo lỗi khi kết nối. Import 1 lần: `GET /sync/tracking/watched/history/{movies|episodes}?compact=true&limit=5000`, theo con trỏ header `X-Pagination-Next` (`after=`), ≤40 trang, đọc `ids.imdb` / `show_ids.imdb` + `season_number` + `number`, gửi Cinesense chunk 500. Đẩy ra: đã xem → `POST /sync/tracking` (movie `{ids:{imdb}, status:"watched", tracked_at}`, show `{ids, seasons:[{number, episodes:[{number, status:"watched", tracked_at}]}]}`); đánh giá → `/sync/ratings` / `/sync/ratings/remove` (cùng thang 1/8/10). 401 → refresh rồi thử lại.
- **MDBList**: dán API key (kiểm `GET /user?apikey`); key cũng dùng cho badge rating ở chi tiết (`mdblistKey`).
- **Import 1 lần**: khi link xong → đọc lịch sử một lần gửi Cinesense (Trakt/Simkl: `POST import/<svc>/token`; MDBList: `/sync/watched` theo movie/episode, phân trang cursor ≤40 trang × 1000, gửi chunk 500) rồi **Cinesense quên token**. Về sau Orbo **chỉ đẩy ra**: mỗi `flushHistory` thành công → `Trackers.scrobble`: đã xem (completed, chưa đẩy) → `/sync/history`; đánh giá → `/sync/ratings` (không thích=1, thích=8, yêu=10), xóa đánh giá → `/sync/ratings/remove`. Series chỉ đẩy khi có số mùa/tập. Danh sách đã đẩy giữ 1500 mục. 401/403 → thử refresh (Trakt) → không được thì đặt `needsReauth` để UI báo "Liên kết lại".
- **Kéo về từ Trakt/Simkl (Cane 17/12, mọi nền tảng; iOS `TrackerPull.swift`, Android `TrackerPull.kt`, web `trackerpull.ts`)**: phim/tập xem dở hoặc đã xem ở **app khác** có link cùng tài khoản Trakt/Simkl hiện trong lịch sử + **Tiếp tục xem** của Orbo. Chạy khi mở app/quay lại app (foreground, web `visibilitychange`), khi chọn profile và ngay sau khi liên kết (ép). **Ít request**: mỗi dịch vụ tối đa 1 lần/**15 phút**/profile/máy, mỗi lần chỉ 1 request kiểm tra; chỉ khi có thay đổi mới gọi thêm.
  - Trakt: `GET /sync/last_activities`; `movies|episodes.paused_at` đổi → `GET /sync/playback?extended=full` (progress %, runtime phút); `movies|episodes.watched_at` đổi → `GET /sync/history?start_at=<mốc>&limit=100` (lần đầu: 14 ngày gần nhất; mốc = `watched_at` mới nhất đã thấy). 401 → refresh token 1 lần, không được thì `needsReauth`.
  - Simkl: `POST /sync/activities`; `all` không đổi → dừng. `playback` của movies/tv_shows/anime đổi → `GET /sync/playback`; `all` của từng nhóm đổi → `GET /sync/all-items/{movies|shows|anime}?date_from=<all lần trước>` (shows/anime thêm `extended=full&episode_watched_at=yes`; lần đầu 14 ngày); phim `status=completed` dùng `last_watched_at`, tập dùng `watched_at` của từng tập.
  - Khoá lưu cục bộ: `trkPull.<svc>.<profileId>.{at,paused,watched,since,all,playback,lists}` (iOS UserDefaults, Android SharedPreferences `orbo-trkpull`, web localStorage tiền tố `orbo.`). Web lấy token từ link của trình duyệt, không có thì từ `trackerSecrets` của profile.
  - Gộp: chỉ mục có IMDb id; mỗi `videoID` (phim `tt…`, tập `tt…:s:e`) lấy bản mới nhất; chỉ nhận khi **mới hơn mục cùng videoID trong history ít nhất 60 s**. Tên/poster/runtime lấy bằng **1 lệnh** `POST /api/:token/metas` (≤50) của Cinesense; poster dự phòng metahub. `duration` = runtime của dịch vụ → runtime meta → mặc định 100 phút (phim) / 45 phút (tập); `position = progress × duration` (để Resume tua đúng chỗ); progress ≥ 0.9 hoặc mục từ lịch sử đã xem = `completed`. Chèn vào history theo thứ tự `watchedAt` (giữ 200; web 300), đưa vào `pending` gửi Cinesense, và **ghi vào danh sách đã đẩy (`trkDone`) để không bao giờ đẩy ngược lên Trakt/Simkl** (tránh nhân đôi lượt xem). History đi theo profile nên máy khác cũng thấy.
- **Yêu thích tối đa 20** (seeds `GET/PUT /api/:token/seeds`) cho gợi ý Cinesense; vote Yêu = favorite.
## 9. Tab Profile & Cài đặt (`ProfileSettings.swift`)

Phong cách chung: `List`/`Form` **nền trong suốt trên nền `bg`**, hàng điều hướng có **icon tròn 34 pt** (nền `surface` 70%, icon `light` 16 semibold) + tiêu đề (`text`) + phụ đề caption (`text` 55%). Quy tắc dự án: UI cài đặt **ngắn gọn, đơn giản**, không sao chép chữ của Nuvio.

### 9.1 Tab Profile (`profileHome`)
Avatar 100 + tên (title2 bold) + email (subheadline mờ) + liên kết gạch chân "Đổi profile" (`light`; đặt `currentID = nil` → về màn chọn profile). Danh sách:
1. **Cài đặt** → hub (9.2).
2. **Addon** (đếm "n addon · nguồn phim, phụ đề, danh mục") → AddonsView (9.4).
3. **Theo dõi và đồng bộ** ("Đã kết nối n/3 · Trakt, Simkl, MDBList") → TrackingView (9.6).
4. **Lịch sử xem** (đếm) → danh sách mới nhất trước: poster 40×60, tên, "S1 E2 · 45% · ngày giờ" / "Đã xem xong"; **vuốt xóa** (xóa khỏi lịch sử và khỏi Tiếp tục xem).
5. **Tựa đã ẩn** (đếm) → danh sách + nút "Bỏ ẩn".
6. **Đăng xuất** (đỏ, kèm email; hộp xác nhận).

### 9.2 Hub cài đặt (các nhóm)
- **Tài khoản** (email, kiểu đồng bộ "Supabase"/"Chỉ trên máy", số profile n/5, nút đăng xuất) · **Profile** (9.3).
- **Nội dung & khám phá**: Addon; **Nguồn ngoài** (Jellyfin/Emby/file – 10); **Danh mục** (`HomeRowsView` 9.5); **Nguồn tìm kiếm** (`SearchRowsView` 9.5); bộ lọc: công tắc **Chỉ hiện phim đã phát hành** (`onlyReleased`, mặc định TẮT; đổi → gửi cờ `releasedOnly` sang Cinesense); Tựa đã ẩn; Lịch sử xem.
- **Giao diện**: *Cỡ poster* segmented **S 1.05 / M 1.2 / L 1.4** (iPad +0.2); *Kiểu thẻ Tiếp tục xem* segmented Dọc/Ngang; công tắc *Hiện tên phim dưới poster* (`showTitles`, tắt); công tắc *Hiện loại (Phim/Phim bộ) ở nhãn hàng* (`showTypeSuffix`); **Điểm đánh giá**: IMDb (bật mặc định, không cần key); ô **MDBList API key** (SecureField, kiểm tra sau 700 ms bằng `GET /imdb/movie/tt0111161`; ✓ xanh / ✗ đỏ / spinner) mở khóa RT critics, RT audience, Metacritic, Trakt, Letterboxd, TMDB (khóa `rate_<id>`; mờ 40% khi key chưa hợp lệ).
- **Phát video**: *Trình phát* (Orbo / Outplayer / VLC / Infuse); *Tự phát tập kế* (`autoNext`), *Tự bỏ qua intro* (`autoSkipIntro`), *Ngôn ngữ âm thanh* (`audioLang`: "Gốc" hoặc 1 ngôn ngữ); **Chọn nguồn**: `reuseLast` ("dùng lại link lần trước"), chế độ (Thủ công / Đầu tiên / Chất lượng cao nhất / Regex + ô regex), `fallback`, thời gian chờ chọn **1–15 s** (mặc định 3), công tắc "Ẩn file phụ đề trong danh sách nguồn" (`hideSubStreams`, bật), P2P (tắt; mô tả: chỉ phát HTTP), phạm vi tự chọn (Tất cả/Phim/Phim bộ), **addon được phép** (danh sách tick; rỗng = tất cả); **Phụ đề**: danh sách **ưu tiên ngôn ngữ** kéo-thả sắp thứ tự + vuốt xóa + menu "Thêm ngôn ngữ" (có mục "unknown" ẩn trong thứ tự); công tắc: Tự chọn (`autoSubs`), Ưu tiên sub của addon stream (`preferLooseSubs`), Chỉ ngôn ngữ ưu tiên (`onlyPreferredSubs`), Tự đồng bộ (`sub_autoSync`), Ẩn SDH (`sub_stripSDH`), Forced (`sub_forced`); "Nâng cao": dung sai đồng bộ 100–1000 ms bước 100; liên kết **Giao diện phụ đề** (6.6). Mỗi công tắc có mô tả caption bên dưới.
- **Theo dõi & đồng bộ** · **Thông báo**: 2 công tắc (`notifEnabled` mặc định bật, `notifHot` tắt; bật → xin quyền + lên lịch) + chú thích; nút *Quét ngay*, *Gửi thông báo thử*, dòng trạng thái ("đang quét…", "đã quét", "chưa cấp quyền").
- **Tải xuống & bộ nhớ**: mở Tải xuống; công tắc *Hỏi chọn phụ đề khi tải* (`askDownloadSubs`, tắt); *Xóa bộ nhớ đệm* (URLCache + ResponseCache + toast); *Đặt lại các hàng trang chủ* (`homeRows = defaults`).
- **Giới thiệu**: phiên bản (version + build), engine, link GitHub. (Bản test: build tăng dần "Orbo-bNN".)

### 9.3 Trang Profile (sửa)
Avatar 86 + nút "Sửa" (sheet lưới avatar 4 cột, medium/large). **PIN**: Đặt/Xóa/Đổi (PinPad: nhập PIN cũ → mới → xác nhận; ghi chú quên PIN → nhập mật khẩu tài khoản). Tên (TextField); **Ngôn ngữ** (picker; đổi = `changeLanguage` → màn "đang áp dụng ngôn ngữ", mục 1.5/#11); **Profile trẻ em** (toggle + tuổi 7/12/16; đổi → gửi `maxAge` Cinesense). Nút **Xóa profile** (đỏ; hộp xác nhận "lịch sử, danh sách và link Cinesense sẽ bị xóa"; xóa link Cinesense + hàng Supabase). Màn chọn-profile ở chế độ sửa dùng chính trang này (standalone, nút Xong).

### 9.4 Addon (`AddonsView`)
Ô thêm addon (URL/`stremio://`) + nút Thêm; lỗi đỏ. Danh sách **kéo-thả đổi thứ tự** (thứ tự = ưu tiên metadata/stream/sub; có thể hạ Cinesense để dùng nguồn khác). Mỗi addon: logo 54 (bo 12; fallback chữ cái đầu) + tên (headline) + mô tả (4 dòng; fallback danh sách `provides`) + `provides` nhỏ + **công tắc bật/tắt** + **bánh răng**: addon thường → mở `<base>/configure` bằng trình duyệt; **Cinesense → trang "Phim yêu thích"** (seeds ≤20, tìm TMDB, lưu 1 request khi đóng nếu đổi). **Nút thùng rác** (đỏ, dưới bánh răng; hỏi xác nhận "Gỡ addon này khỏi profile?") để gỡ addon; **không** hiện với addon mặc định: Cinesense và OpenSubtitles (builtin, hoặc theo base URL). Cane 18/12: vuốt xóa không dùng được vì danh sách luôn ở chế độ sửa (iOS). Chú thích thứ tự. Cinesense độc quyền Orbo (ẩn trang configure; admin vẫn lấy được link riêng).

### 9.5 Danh mục & Nguồn tìm kiếm
- **Danh mục (`HomeRowsView`)**: danh sách kéo-thả mọi hàng Home (continue, Top 10 phim/bộ, Netflix, nền tảng, catalog addon "Tên · Addon"); công tắc bật/tắt; **ngôi sao ★** ở catalog addon = đưa vào nguồn **hero**. Mở màn = `syncCatalogRows` (thêm hàng mới xuất hiện, bỏ hàng biến mất, tự tắt catalog rank Cinesense, sắp xếp lần đầu theo `arrangedKeys`: hàng bật trước, tắt sau).
- **Nguồn tìm kiếm (`SearchRowsView`)**: catalog tìm kiếm được, kéo-thả thứ tự + bật/tắt (mặc định bật; kết quả trùng thì mục cao thắng).

### 9.6 Theo dõi (`TrackingView`)
3 thẻ gradient bo 24 (Trakt tím→đỏ, chữ "trakt" 40 rounded heavy; Simkl xám đậm, "SIMKL" 36 black; MDBList xanh, "MDBList" 26 bold): trạng thái (Chưa kết nối / Đã kết nối "tên" / Cần liên kết lại), mô tả, thông báo kết quả ("Đã gửi N mục cho Cinesense"), nút trắng capsule: **Kết nối / Ngắt / Liên kết lại** (spinner "Đang xử lý…"). Trakt: ASWebAuthenticationSession; Simkl: sheet hiện **mã** monospaced 34 + nút "Mở Simkl" + thăm dò; MDBList: sheet dán API key. Nối xong chạy **import một lần** (8.3).

### 9.7 Màn chặn / Thông báo remote
Xem 2.4.

### 9.8 Gate khi kid
Profile kid không vào được Settings; tab Profile chỉ có nút đổi profile; Home không có hàng trending/Netflix/nền tảng, chỉ Top 10 cho bé; mọi danh sách lọc theo chứng nhận tuổi.

### 9.9 Ghi chú
Thứ tự và vị trí các mục có thể đổi theo yêu cầu mới của Cane (vd Addon tab layout mới); khi code Android hãy đối chiếu bản iOS mới nhất.

### 9.10 Thiết bị đã đăng nhập + Đổi mật khẩu (Cane 18/12; iOS, Android, web; TV chỉ đăng ký tên máy)
Trong **Cài đặt → Tài khoản** (chỉ khi có Supabase), dưới khối email/sync/profile: hai hàng **Thiết bị đã đăng nhập** và **Đổi mật khẩu**.
- **Máy chủ**: không dùng Cinesense/Vercel. Ba hàm SQL trong `supabase/devices.sql` (chạy một lần ở SQL editor), gọi thẳng `POST /rest/v1/rpc/<fn>` bằng token người dùng: `orbo_device_hello(p_device, p_name, p_platform, p_app)`, `orbo_devices()`, `orbo_device_logout(p_session)`. Bảng `public.devices (user_id, device_id, session_id, name, platform, app, updated_at)` RLS không policy (chỉ hàm security definer chạm vào). Danh sách = các phiên còn sống trong `auth.sessions` của tài khoản, nối tên máy; phiên không máy nào đăng ký (app cũ) chỉ hiện nếu dùng trong 30 ngày, tên đoán từ user agent (`Devices.guess`, cùng luật 3 nền tảng). RPC trả 404 = chưa chạy SQL → hiện "Danh sách thiết bị chưa được bật trên máy chủ."
- **Đăng ký máy** (`Devices.hello`): `device_id` cố định mỗi bản cài (iOS Keychain `orbo.deviceID`, Android secure prefs, web localStorage `orbo.deviceID`); `session_id` lấy từ claim JWT. Gọi sau mỗi lần tải profile từ tài khoản (đăng nhập, mở app) nhưng **tối đa 1 lần/6 giờ cho cùng phiên** (nhớ `deviceHello.s/t`), gọi ngay khi phiên đổi (đăng nhập lại, xác nhận mật khẩu quên PIN). Một máy chỉ giữ một phiên: hello với phiên mới xoá phiên cũ của chính máy đó. Tên: iOS "iPhone"/"iPad", tvOS "Apple TV", Android `Hãng Model`, web "Trình duyệt · OS"; `app` = "Orbo bNN · iOS x" / "Orbo ver (build) · Android x" / "Orbo web" ("(app)" nếu PWA). platform: `ios|ipados|tvos|android|androidtv|web`.
- **Trang danh sách**: tải khi mở (+ kéo làm mới trên iOS), **không polling**. Máy này đứng đầu, ghi "Thiết bị này"; máy khác: icon theo platform, tên, dòng `app`, "Hoạt động <thời gian tương đối>", nút đỏ **Đăng xuất** (hộp xác nhận) → `orbo_device_logout` xoá phiên + refresh token; máy đó bị thoát khi token hết hạn (≤ 1 giờ, ghi chú dưới danh sách). Nút **Đăng xuất mọi thiết bị** (xác nhận "kể cả thiết bị này") → `POST /auth/v1/logout?scope=global` rồi đăng xuất local.
- **Đổi mật khẩu**: mật khẩu mới + nhập lại (≥ 6 ký tự, báo khi không khớp), công tắc **Đăng xuất các thiết bị khác** (mặc định BẬT) → `PUT /auth/v1/user {password}` rồi `POST /auth/v1/logout?scope=others`; xong: toast "Đã đổi mật khẩu" và quay lại. Tài khoản Google cũng dùng được (đặt mật khẩu để đăng nhập thêm bằng email). Không hỏi mật khẩu cũ (đăng nhập lại để kiểm tra sẽ tạo phiên mới).
- **TV** (tvOS, Android TV): chỉ gọi hello để hiện trong danh sách của điện thoại; không có trang quản lý trên TV (16.5).
## 10. Nguồn ngoài: Jellyfin / Emby / Plex / file trên máy (`MediaSources.swift`, `Plex.swift`)

Đã có trên iOS (ngoài Stremio addon). Màn **Nguồn ngoài** (sheet, mở từ icon `externaldrive` ở Library hoặc Cài đặt → Nội dung):
- **Jellyfin / Emby**: nút "Thêm máy chủ Jellyfin/Emby" → `AddServerSheet` (URL, user, password). URL chuẩn hóa (`http://` nếu là IP/`.local`/có port, ngược lại `https://`; bỏ `/` cuối); đăng nhập `POST /Users/AuthenticateByName {Username,Pw}` → lưu `AccessToken` ở **Keychain** (`ext_<id>`), `userID`, tên server từ `/System/Info/Public`. Header `Authorization: MediaBrowser Client="Orbo", Device=…, DeviceId=<UUID lưu>, Version, Token` (Emby dùng `X-Emby-Authorization` và tiền tố `/emby`). Duyệt: `/Users/{id}/Views`, `/Users/{id}/Items?ParentId&SortBy=SortName&Limit=1000&Fields=Overview,MediaSources,ProductionYear,RunTimeTicks`, series → `/Shows/{id}/Episodes`; danh sách có ô tìm trong thư mục, series chia theo mùa. Phát **file gốc không chuyển mã**: `/Videos/{id}/stream.<container>?static=true&MediaSourceId&api_key&DeviceId`; phụ đề rời: `/Videos/{id}/{src}/Subtitles/{idx}/0/Stream.srt`. `PlayRequest.offline = true`, id meta `ext:jf:…` (không vào history Cinesense).
- **Plex** (2026-12-17, iOS + Android; web không có vì web không có player nội bộ): nút "Thêm máy chủ Plex" → đăng nhập kiểu **PIN của plex.tv** (không gõ mật khẩu trong Orbo): `POST https://plex.tv/api/v2/pins?strong=true` → mở `https://app.plex.tv/auth#?clientID=<DeviceId>&code=<code>&context[device][product]=Orbo` (iOS: SFSafariViewController trong app; Android: trình duyệt) → hỏi `GET /api/v2/pins/{id}` mỗi 2 s, tối đa 5 phút (iOS: đóng trang Plex thì hỏi thêm 1 lần rồi thôi; Android: hàng đang chờ có nút ✕ huỷ). Có token tài khoản → `GET https://plex.tv/api/v2/resources?includeHttps=1&includeRelay=1`, **thêm mọi máy chủ** (`provides` có `server`, cả máy chủ được chia sẻ); token lưu Keychain/Keystore (`ext_<id>`) là `accessToken` riêng của server, `userID` = `clientIdentifier`, `alts` = mọi connection xếp **local → remote → relay**. Chọn connection: thử tất cả cùng lúc `GET {uri}/identity` (timeout 5 s), lấy cái xếp hạng tốt nhất trả lời. Đăng nhập lại thì server trùng `clientIdentifier` được thay (không nhân đôi). Gọi server mà connection đã lưu lỗi mạng (không phải 401) → thử lại các `alts` một lần, nhớ connection mới trong RAM (`PX.live`). Header: `X-Plex-Client-Identifier` (= DeviceId dùng chung với Jellyfin), `X-Plex-Product=Orbo`, `X-Plex-Version`, `X-Plex-Platform`, `X-Plex-Token`, `Accept: application/json`. Duyệt: `/library/sections` (chỉ thư viện `movie`/`show`) → `/library/sections/{key}/all?sort=titleSort` → show: `/library/metadata/{id}/allLeaves` (mọi tập, chia theo mùa như Jellyfin). Ảnh: `/photo/:/transcode?width=240&height=360&minSize=1&upscale=1&url=<thumb>&X-Plex-Token`. Phát **file gốc**: `{server}{Media[0].Part[0].key}?X-Plex-Token=…`; trước khi phát đọc lại `/library/metadata/{id}` (1 request) để lấy phụ đề rời (`streamType=3` có `key`, codec srt/vtt) → `{server}{key}?X-Plex-Token`. Id meta `ext:plex:<server>:<ratingKey>`, `offline = true` (không vào history Cinesense). Danh sách server hiển thị "Plex · <url>". Code dùng chung các màn Jellyfin (`ExtServer.list` / `ExtServer.play` rẽ nhánh theo `kind`).
- **File trên máy**: mở file từ Files/iCloud Drive/USB, chọn video từ Ảnh, thêm **thư mục** (security-scoped bookmark) và duyệt; định dạng hợp lệ: mkv mp4 m4v mov avi wmv flv webm ts m2ts ogm mpg mpeg m3u8 + nhạc mp3 m4a aac flac wav ogg opus. Phụ đề `.srt/.vtt` cùng tên (tiền tố) được nạp tự động ("Unknown"). Android: Storage Access Framework (`ACTION_OPEN_DOCUMENT`/`OPEN_DOCUMENT_TREE`, persistable URI permission).
## 11. Ngôn ngữ giao diện & Chuỗi chữ

- **18 ngôn ngữ**: en, vi, de, fr, es, it, pt, nl, pl, tr, ru, ja, ko, zh, th, id, ar, hi (mỗi cái có `code`, tên tự gọi, các mã ISO-639-2 như `eng`, `ger/deu`, `por/pob`, `chi/zho/zht`…). Danh sách chọn **sắp A-Z theo tên hiển thị**; `Langs.matches(tag, code)` = `tag == code`, hoặc bắt đầu bằng `code-`, hoặc nằm trong iso3 (dùng để khớp nhãn ngôn ngữ phụ đề/âm thanh).
- **Ngôn ngữ mặc định = ngôn ngữ thiết bị** (2 ký tự đầu của `preferredLanguages`, nếu không hỗ trợ → en). `lastLang` (lưu máy) dùng cho màn trước khi chọn profile (intro/đăng nhập/chọn profile); khi đã chọn profile thì dùng `profile.language` (mỗi profile độc lập).
- Chuỗi: bảng `Strings.table` (khóa → {en, vi, de}) + các bảng `extra…` + 15 file `LocL<xx>.swift` (≈390 khóa mỗi file) + `trMore`. Thiếu bản dịch → rơi về **en**. Hàm tiện `tr(vi, en)` dành cho màn mới (chỉ có vi/en; ngôn ngữ khác tra `trMore[lang][en]`, không có thì en) và `trf` (định dạng `%@`).
- **Android**: sinh `res/values-<xx>/strings.xml` từ các bảng này bằng 1 script (parse các file Loc*.swift → JSON → XML) để dùng **cùng khóa & cùng bản dịch**; không tự dịch lại. Chuỗi inline `tr("vi","en")` cũng gom thành khóa. Đổi ngôn ngữ trong app (không theo locale hệ thống) bằng `AppCompatDelegate.setApplicationLocales` hoặc context wrapper theo `profile.language`.
- Số/ngày: ngày sinh dùng `DateFormatter` theo locale của ngôn ngữ profile; thời lượng "1h 20m còn lại"/"xx phút".
## 12. Gợi ý kiến trúc & phụ thuộc cho Android (khi bắt đầu code)

- **Ngôn ngữ/UI**: Kotlin + Jetpack Compose (Material3 chỉ làm nền, mọi component tự vẽ theo mục 1–11; **không dùng màu/ripple mặc định Material**: dark cố định theo `Theme`). `minSdk 24`, `targetSdk 34+`.
- **Mạng**: OkHttp (+ cache đĩa 600 MB cho ảnh qua Coil `DiskCache`), kotlinx-serialization (decode **lenient** + `Lossy` cho danh sách), coroutines; tự viết `ResponseCache` (RAM LRU + đĩa trong `filesDir` — không dùng `cacheDir` vì hệ thống có thể xóa) với bảng TTL ở 1.5 và `Inflight` (map key→Deferred).
- **Ảnh**: Coil (decode off-main, `size` theo ô hiển thị, crossfade). **Tiêu điểm khuôn mặt/chủ thể**: ML Kit Face Detection (+ saliency đơn giản/mặc định 0.5,0.4).
- **Lưu trữ**: DataStore (cài đặt, `lastLang`, `showTitles`…), file JSON cho profiles; **EncryptedSharedPreferences** (Keystore) cho refresh token/Trakt/Simkl/Jellyfin; Room hoặc JSON cho downloads.
- **Player**: Media3 ExoPlayer (+ `DefaultHttpDataSource` headers từ `proxyHeaders`) – vẽ phụ đề bằng **Compose overlay** (tắt text renderer của Exo) để đúng kiểu/2 dòng/offset; track nhúng đọc qua `Tracks`/`TextOutput`; PGS: dùng renderer ảnh hoặc libmpv dự phòng. Cân nhắc **libmpv-android** làm engine thứ hai cho container/codec Exo không phát.
- **Đăng nhập Google**: Credential Manager + Google ID token (Web client ID) → `grant_type=id_token` của Supabase; email/password giữ nguyên.
- **Deep link**: `orbo://auth` (Supabase), `orbo://trakt` (OAuth Trakt) qua intent-filter; Custom Tabs cho OAuth.
- **Background**: WorkManager cho quét thông báo/flush history/tải xuống; quyền `POST_NOTIFICATIONS` (Android 13+), `FOREGROUND_SERVICE_DATA_SYNC`.
- **Haptics**: `HapticFeedbackConstants` / `VibrationEffect` — ánh xạ ở 1.3.
- **Orientation**: app chính portrait (tablet: tự do), player **sensor-landscape**, immersive sticky.
- **CI**: `.github/workflows/build-android.yml` đã build APK debug → release tag `latest-android`; về sau thêm ký release keystore.
- **Cùng JSON profile với iOS/web** (cùng khóa) — đây là điều kiện để đồng bộ chéo thiết bị.
## 13. So sánh: Android hiện tại vs iOS (đầy đủ)

Android hiện (`android/`, ~650 dòng Kotlin, 3 file) = **phase 1 chỉ đọc**: đăng nhập email/mật khẩu, chọn profile (chữ cái đầu), Home đơn giản, chi tiết cơ bản, player Exo tối thiểu + chọn trình phát ngoài, tab Library/Search/Settings sơ sài. Ký hiệu: ✅ có đủ · 🟡 có một phần · ❌ chưa có.

| # | Hạng mục (mục spec) | iOS | Android hiện tại | Việc cần làm |
|---|---|---|---|---|
| 1 | Theme/dark/typography (1.2) | ✅ | 🟡 (có màu Txt/Deep/Light, chưa đủ token) | Làm `OrboTheme` đủ 6 màu + shape/spacing |
| 2 | Haptics (1.3) | ✅ | ❌ | Thêm helper + gắn vào tab/tick/menu |
| 3 | Cache ResponseCache/Inflight/Snapshot/DetailMemo/MetaPrefetch (1.5) | ✅ | ❌ (không cache, gọi mạng mỗi lần) | Làm lớp cache + TTL + stale-fallback |
| 4 | Profile JSON đầy đủ trường (1.4) | ✅ | 🟡 (đọc JSONObject thô, vài trường) | Model Kotlin đủ trường, ghi lại được, debounce 4 s |
| 5 | Supabase: email login (2.1) | ✅ | ✅ (signIn) | Thêm signUp/quên mật khẩu/đặt lại/deep link |
| 6 | Google login (2.1/3.3) | ✅ | ❌ | Credential Manager → id_token |
| 7 | Refresh-token an toàn (Keychain) | ✅ | 🟡 (SharedPreferences thường) | EncryptedSharedPreferences |
| 8 | Addon client: manifest/catalog/meta/stream/subtitles (2.2) | ✅ | 🟡 (có cơ bản, không ghép meta, không batch, không `Lossy`, không Inflight) | Port đầy đủ (merge meta, Cinemeta series, sub-as-stream, header proxy) |
| 9 | Cinesense: tạo link, save flags/lang/maxAge, history queue, metas batch (2.3) | ✅ | 🟡 (chỉ gửi "watched") | Port hàng đợi `pending`, cờ, batch metas, seeds |
| 10 | Remote config / kill-switch / notice (2.4) | ✅ | ❌ | Port |
| 11 | Intro logo animation (3.2) | ✅ | ❌ (có màn Boot trống) | Port đúng timeline/easing |
| 12 | Đăng nhập UI: poster wall, thẻ kính, 3 chế độ, mắt mật khẩu (3.3/3.5) | ✅ | ❌ (form Material thường) | Port |
| 13 | Chọn profile kiểu Netflix + key-art + logo + saliency (3.4/3.6) | ✅ | ❌ (LazyRow chữ cái) | Port, mascot, sửa/PIN |
| 14 | Mascot 16 ảnh + tạo/sửa profile + PIN + kid (3.7–3.9, 9.3) | ✅ | ❌ ("tạo profile ở web/iOS") | Port đầy đủ |
| 15 | Thanh tab 4 mục + haptic (4.1) | ✅ | 🟡 (có MainTabs, chưa theo mẫu) | Làm lại theo mẫu |
| 16 | Home: hero loop, header mờ dần, pill lọc, kéo làm mới Safari (4.4) | ✅ | ❌ (title + LazyColumn) | Port |
| 17 | Hàng Tiếp tục xem 2 kiểu + menu giữ (4.6) | 🟡→✅ | 🟡 (poster thường) | Port |
| 18 | Catalog row: SWR, infinite scroll, ≥24, ẩn <5 (4.7) | ✅ | 🟡 (không phân trang/không SWR) | Port |
| 19 | Top 10 TMDB tự vẽ số hạng (4.8) | ✅ | ❌ (đang chỉ lọc rank Cinesense) | Port + font `cinesence.otf` |
| 20 | Netflix Top10 / provider rows (4.5) | ✅ | ❌ | Port |
| 21 | Lọc kid/đã phát hành/ẩn (4.5) | ✅ | 🟡 (chỉ ẩn) | Port Kids+Released |
| 22 | PosterCard + menu giữ + zoom transition (4.2/4.3) | ✅ | 🟡 (không menu giữ, không transition) | Port |
| 23 | Chi tiết đủ: logo, rating phụ, tabs, tập, trailer, tương tự, diễn viên, reviews (5) | ✅ | 🟡 (meta + tập + nguồn đơn giản) | Port đầy đủ + TMDB info |
| 24 | PersonView (5.5) | ✅ | ❌ | Port |
| 25 | Logo title (LogoView, tone detect) (5.2) | ✅ | ❌ (không logo) | Port |
| 26 | Chọn stream tự động/StreamPrefs/StreamPicker/warm (5.6) | ✅ | 🟡 (điểm chất lượng đơn giản) | Port đủ chế độ + collect timeout + memo |
| 27 | Trình phát nội bộ đầy đủ: điều khiển, cử chỉ, khóa, fill, panel (6) | ✅ | 🟡 (PlayerView mặc định Exo) | Làm UI player riêng theo mẫu |
| 28 | **Phụ đề**: nhiều nguồn, auto chọn, song ngữ, offset, style, sync, SDH, forced, hash (6.5–6.6) | ✅ | ❌ (chỉ 1 sub đầu tiên) | **Thiếu lớn** |
| 29 | Track âm thanh + ngôn ngữ ưu tiên (6.5) | ✅ | ❌ | Port |
| 30 | Skip intro (IntroDB) / Tập kế / auto next (6.7) | ✅ | ❌ | Port |
| 31 | Parents guide (6.7) | ✅ | ❌ | Port |
| 32 | Engine thứ 2 (mpv) / chuyển engine khi lỗi (6.1) | ✅ | ❌ | Cân nhắc libmpv |
| 33 | Trình phát ngoài VLC/Outplayer/Infuse (6.1) | 🟡 | 🟡 (internal/external 1 intent) | Tách từng app, picker |
| 34 | Tải xuống + phụ đề + tạm dừng/tiếp tục + offline play (8.1) | ✅ | ❌ | **Thiếu lớn** |
| 35 | Thông báo tập mới/phim hot + log + chuông (8.2) | ✅ | ❌ | Port + WorkManager |
| 36 | Tracking Trakt/Simkl/MDBList + import + scrobble (8.3, 9.6) | ✅ | ❌ | Port |
| 37 | Library: sắp xếp/lọc/kéo làm mới (7.1) | ✅ | 🟡 (lưới đơn giản) | Port |
| 38 | Search: gợi ý, lịch sử, xếp hạng, nhóm ẩn (7.2) | ✅ | 🟡 (ô tìm + lưới) | Port |
| 39 | Settings đầy đủ (9) | ✅ | ❌ (2 nút + chọn player) | **Thiếu lớn** |
| 40 | Addon manager (thêm/xóa/đổi thứ tự/bật tắt/seeds) (9.4) | ✅ | ❌ | Port |
| 41 | Danh mục Home/Search sắp xếp (9.5) | ✅ | ❌ | Port |
| 42 | Lịch sử xem / Tựa ẩn (9.1) | ✅ | ❌ | Port |
| 43 | Nguồn ngoài Jellyfin/Emby/Plex/file (10) | ✅ | ✅ | Plex thêm 17/12 |
| 44 | 18 ngôn ngữ UI (11) | ✅ | ❌ (chữ Anh cứng) | Sinh strings.xml từ bảng iOS |
| 45 | Release channel/kill-switch/update (2.4) | ✅ | ❌ | Port |
| 46 | Android TV (leanback, D-pad focus) | n/a | 🟡 (manifest leanback + focus border) | Để sau (ưu tiên sau phone) |

## 14. Gợi ý thứ tự làm Android (khi Cane ra lệnh)
1. **Nền tảng**: Theme, haptics, cache, Profile model đầy đủ, Addon client port, Supabase đầy đủ, strings 18 ngôn ngữ.
2. **Vào app**: Intro, đăng nhập (kèm Google), chọn profile Netflix + tạo/sửa/PIN/kid.
3. **Home** (hero, hàng, Top 10, Tiếp tục xem) + Library + Search.
4. **Chi tiết** + chọn stream + **player nội bộ** (điều khiển, cử chỉ, phụ đề đủ bộ, âm thanh, skip intro, tập kế).
5. Tải xuống, thông báo, tracking, settings đầy đủ, addon manager.
6. Nguồn ngoài, remote config/cập nhật, đánh bóng haptic/animation, Android TV sau cùng.
Mỗi bước nên build thành APK (`latest-android`) để Cane test song song với iOS.

## 15. Ghi chú còn thiếu / cần hỏi Cane khi code
- Asset cần xuất từ iOS: 16 mascot (`Assets.xcassets/mascot0…15`), icon app (`orbo-icon-1024.png`), logo Google "G", font `cinesence.otf`.
- Android cần OAuth Web client ID + SHA-1 keystore cho Google; client Trakt hiện ở chế độ Development (giới hạn user) – xem ghi chú dự án.
- Quy tắc dự án phải giữ: Cinesense không bao giờ hiển thị/yêu cầu catalog rank; Orbo tự vẽ Top 10; vote Yêu = yêu thích; không PiP; Cinesense là addon độc quyền của Orbo (ẩn trang cấu hình, không chia sẻ link).
- Nội dung spec dựa trên code `main` tại thời điểm viết (build iOS ~b105). Nếu iOS đổi tiếp, cập nhật file này.

**Poster dự phòng (mọi nền tảng, Cane 15/12)**: ô poster (PosterCard) thử `poster` của addon trước; nếu rỗng hoặc tải lỗi và id là IMDb (`tt…`) thì thử `https://images.metahub.space/poster/medium/<imdbID>/img`; cả hai lỗi mới hiện ô tên phim. Lý do: Cinemeta không trả poster (hoặc link chết) cho nhiều kết quả tìm kiếm (ví dụ "signal").
**Kết quả tìm kiếm không có poster (Cane 15/12)**: các mục Cinemeta/Cinesense trả `poster` rỗng gần như luôn là mục thiếu metadata (bấm vào cũng không tải được chi tiết) nên **ẩn khỏi kết quả** chính (Phim/Phim bộ/Hàng đầu). Poster có nhưng link chết thì vẫn hiện, dùng poster dự phòng metahub ở trên. Giả định: không có poster = không phải title thật; nếu hay ẩn nhầm thì báo để nới lại.
**Hàng catalog trống không nhấp nháy (Cane 15/12)**: nhớ số title của từng hàng lần tải trước (khoá `rowCount|<addon>|<type>|<id>`); nếu < 5 thì hàng ẩn hẳn ngay khung đầu, không vẽ ô đang tải. Khung đang tải chỉ hiện cho hàng chưa từng tải hoặc lần trước đủ ≥ 5. Nếu hàng bị huỷ giữa chừng (cuộn đi) thì không ghi nhớ kết quả rỗng.

**Đăng nhập Trakt / Simkl / MDBList đồng bộ qua tài khoản (Cane 15/12, mọi nền tảng)**: trước đây iOS giữ token ở Keychain của máy (theo từng profile) và chỉ đồng bộ tên dịch vụ trong `linkedServices`, nên Android/web không nhận được key. Nay mỗi profile có thêm trường **`trackerSecrets`** trong `data` của bảng Supabase `profiles`: `{ "trakt": {"token","refresh","user"}, "simkl": {...}, "mdblist": {"token": <API key>,"user"} }` (bỏ khoá = chưa liên kết). Quy tắc: (1) liên kết/huỷ/làm mới token xong thì ghi `trackerSecrets` ngay (đi chung đợt lưu 4 giây của profile); (2) sau mỗi lần kéo profile từ tài khoản: dịch vụ nào có trong `trackerSecrets` mà máy chưa có hoặc khác thì **cài vào máy** (tài khoản thắng) và thêm vào `linkedServices`; dịch vụ máy có mà tài khoản chưa có thì **tải lên**; (3) MDBList: cùng key dùng cho huy hiệu điểm. **Xoá/huỷ liên kết lan sang máy khác** (không cần dấu thời gian): mỗi máy nhớ cục bộ "giá trị đã khớp với tài khoản lần cuối" (iOS: UserDefaults `sync.trk.<svc>.<profileId>.token`, `sync.debrid.<svc>`; đặt khi lưu/liên kết hoặc khi cài từ tài khoản, xoá khi huỷ ở máy này). Sau mỗi lần kéo profile, với dịch vụ **tài khoản không còn** mà máy vẫn giữ: nếu giá trị máy == giá trị "đã khớp" thì nghĩa là máy khác đã xoá → **xoá ở máy này** (cả khỏi `linkedServices`) và không tải lại; nếu khác/chưa từng khớp thì đó là liên kết mới làm ở máy này → tải lên. Áp dụng y hệt cho `trackerSecrets` và `debridKeys`. **Key Debrid (TorBox/Real-Debrid) CŨNG đồng bộ (Cane chốt 15/12)** qua trường **`debridKeys`** `{ "torbox": "<key>", "rd": "<key>" }` của `data` profile; vì key là của cả tài khoản nên **ghi giống hệt vào mọi profile** khi người dùng lưu/xoá key; sau mỗi lần kéo profile: lấy key đầu tiên không rỗng trong các profile, khác key trên máy thì cài vào máy (tài khoản thắng) và xoá bộ nhớ stream; tài khoản chưa có mà máy có thì tải lên mọi profile. Xoá key cũng lan sang máy khác theo quy tắc "đã khớp" ở trên. Bảo mật: token nằm dạng rõ trong JSON của dòng profile, chỉ chủ tài khoản đọc được nhờ RLS của Supabase (Cane cần xác nhận RLS `profiles` giới hạn theo `auth.uid()`).

**Nguồn ngày phát hành thống nhất (Cane 15/12, mọi nền tảng + Cinesense)**: cả Top 10 lẫn bộ lọc "Chỉ phim đã ra" ở **mọi catalog** dùng cùng một ngày: **ngày ra rạp (TMDB release type 3) ở Mỹ, không có thì ở Đức**; không có cả hai thì dùng `release_date` thường của TMDB. (`release_date` thường của TMDB là ngày chiếu sớm nhất ở bất kỳ nước nào nên để lọt phim chưa ra như Dune: Part Three.) iOS: `Released.date(imdb:)` — `/find/<imdb>` lấy id TMDB rồi (chỉ phim lẻ) `GET /movie/<id>/release_dates`; kết quả nhớ theo khoá `releaseDates2` (đổi khoá để bỏ ngày cũ); phim bộ vẫn dùng `first_air_date`. Chỉ tra khi năm của title = năm nay (năm khác thì quyết bằng năm, không tốn request). Cinesense lọc phía server cho catalog của nó phải dùng cùng quy tắc.

**Key debrid theo PROFILE (Cane 15/12, thay quy tắc "ghi vào mọi profile")**: `debridKeys` chỉ nằm trong profile đang dùng (không chép sang profile khác); khi chọn profile, app nạp key của profile đó vào chỗ player đọc (Keychain) và xoá key của profile trước; nhập một lần trong profile thì mở máy nào vào đúng profile đó là dùng được; xoá key trong profile thì tự mất ở mọi máy (không cần dấu "đã khớp"). Lần đầu sau khi cập nhật, key cũ trên máy được chép vào profile đầu tiên được chọn. Token Trakt/Simkl/MDBList vẫn theo từng profile như đã ghi.

**Màn chọn profile (Cane 15/12)**: khung kính (`ultraThinMaterial` + gradient tối) chỉ bọc quanh phần chọn profile (bo 30, lề ngang 24, nổi cách đáy 30), không dài hết chiều ngang màn hình; logo/tên phim nằm trên khung đo thực tế.

**Zoom từ poster (Cane 15/12)**: cùng một phim có thể nằm ở hai hàng; mỗi poster có mã riêng (`zoomID`) và trang chi tiết zoom ra từ **đúng poster đã bấm** rồi thu về đúng chỗ đó (không phải poster đầu tiên có cùng id).

**Mặc định kiểu phụ đề (Cane 15/12, mọi nền tảng)**: phụ đề chính: font mặc định, không đậm, chữ trắng, **độ đục 100%**, outline bật, bóng bật, nền đen 0%, **vị trí 5% từ đáy**; phụ đề thứ hai (song ngữ): công tắc "Hiện phụ đề song ngữ" trong Cài đặt **mặc định TẮT** (Cane 15/12), khi bật thì vị trí *below* (dưới phụ đề chính), **màu vàng #FFD60A, không đậm, nghiêng, cỡ 18**. Đổi default => các key `sub_*` chưa từng set sẽ lấy giá trị mới (đã set thì giữ giá trị user).

**Khoá xoay màn hình (Android, Cane 15/12)**: toàn app khoá **portrait**; chỉ player tự xoay ngang (sensor landscape) và về portrait khi thoát. (iOS không có vấn đề này.)

**Profile tab Android = hub như iOS (Cane 15/12)**: tab profile hiện hub (avatar + tên + email + Switch profile; các dòng Settings → SettingsHub, Addons, Tracking & sync, Watch history, Hidden titles, Sign out) thay vì ra thẳng Settings; danh mục settings đầy đủ nằm sau dòng "Settings".

**Key MDBList phải hợp lệ (Android 15/12, như iOS)**: ô nhập key gọi thử `GET https://api.mdblist.com/imdb/movie/tt0111161?apikey=` (debounce 0.5 s); chỉ khi hợp lệ mới hiện "✓ Key MDBList hợp lệ" và cho bật các toggle điểm Rotten Tomatoes/Metacritic/Trakt/Letterboxd/TMDB (không hợp lệ thì mờ + khoá). Không được hiện "key set" khi key sai.

**Bo góc khung Android (Cane 15/12, y hệt iOS)**: khung settings **1 dòng = viên thuốc (CapsuleShape)**, nhiều dòng bo **20 dp**; đường kẻ phân mục thụt **cả đầu và đuôi** (16 dp hai bên). Menu rate (Detail/Continue) có icon: dislike = thumb down, like = thumb up, love = heart (như iOS).

**Tên catalog (Android 15/12)**: fallback khi key catalog không khớp `catalogRows` (chờ refresh manifest) phải dùng `App.rowLabel` (lấy tên theo id), **không bao giờ** hiện key thô dạng `type · id`.

**Kéo addon (Android 15/12)**: thêm `DisposableEffect` theo base addon + theo profile để huỷ `dragBase` khi hàng bị dispose giữa chừng / đổi profile, tránh highlight bị kẹt (lỗi tester 15/12).


**Cane 17/12 (mọi nền tảng + Cinesense)**:
- **Ngôn ngữ của Cinesense theo `?lang=`**: app gửi `?lang=<ngôn ngữ profile>` ở mọi request Cinesense. Server (`askedLang`) dùng ngôn ngữ đó cho **meta** và **catalog công khai** khi nó khác ngôn ngữ đã lưu (lưu ngôn ngữ đang chạy hoặc bị lỗi) → profile tiếng Anh không bao giờ nhận logo/mô tả tiếng Việt nữa. `POST /metas` vốn đã theo `lang` trong body.
- **Mô tả chưa dịch không được giữ**: khi tựa thiếu mô tả ở ngôn ngữ profile, server đợi bản dịch Google tối đa ~2,5 s; chậm hơn thì trả tiếng Anh kèm `pending:true` (meta và `/metas`), chỉ cache 120 s ở server và `max-age=60`. Client **không lưu** phản hồi Cinesense có `"pending":true` (iOS `ResponseCache`, Android `Net`, web không lưu hero vào IndexedDB). Trước đây `metl1` (meta nhẹ cho hero) bị cache 6 giờ bằng tiếng Anh → hero tiếng Anh trên profile tiếng Việt.
- **Đổi ngôn ngữ profile**: sau khi lưu ngôn ngữ + xoá mọi cache, iOS tăng `langTick` và Home tải lại hero từ đầu (trước đây hero tải trong lúc đổi, dùng cache cũ, rồi không tải lại). iOS bỏ bộ nhớ logo đã chọn cũ (`resolvedLogos2`). Web xoá đúng các khoá IndexedDB có phiên bản (`row7:`, `hero3…`, `top…`), không chỉ `row:`/`hero:`. Android vốn tải lại hero theo `reloadTick`.
- **Hero từ Top 10**: mục của snapshot Top 10 mang `background = https://image.tmdb.org/t/p/w1280<backdrop>` (cùng ảnh, cùng cỡ catalog Cinesense trả), không còn lấy ảnh gốc `original` từ meta → hero Top 10 giống hệt khi phim đó đến từ catalog Cinesense.
- **Hàng có bộ chọn (web)**: cả hàng mở bộ chọn (ngôn ngữ, tuổi kid, thêm ngôn ngữ phụ đề, ngôn ngữ ở màn tạo/sửa profile): `select` không nhận chạm (`pointer-events:none`), hàng có `cursor:pointer` để iOS gửi chạm. iOS/Android: hàng Ngôn ngữ ở màn tạo profile cũng bấm được cả hàng.

## Ẩn title ở mọi nơi (Cane chốt 17/12, mọi nền tảng)
Title đã "Ẩn" (`profile.hidden`) không được hiện ở **bất kỳ đâu**: nền chọn profile (ẩn ở profile nào của tài khoản cũng tính, vì lúc đó chưa chọn profile), hero, mọi hàng catalog, Top 10, Xem tiếp, My List (Library), tìm kiếm (kết quả, gợi ý mặc định, kết quả từ addon ẩn), "Tương tự", trang diễn viên/công ty. Chỉ còn thấy ở Cài đặt → Title đã ẩn (để bỏ ẩn). So khớp theo `id` **và** phần IMDb của id (`tt1:1:2` → `tt1`). Hàm: iOS `AppState.unhidden/hiddenIDs/hiddenAnyProfile`, Android `App.unhidden/hiddenIds/hiddenAnyProfile`, web `store.hiddenIds/isHidden`.

## 16. Android TV (Cane 18/12) – `android/app/src/tv`, package `app.orbo.tv`

### 16.1 Build
- Một code base, hai flavor Gradle: `phone` (`app.orbo.android`, như cũ) và `tv` (`app.orbo.tv`, cài song song). Toàn bộ logic (tài khoản, profile, add-on, Cinesense, lịch sử, tracker, debrid, player) ở `src/main`; `src/tv` chỉ có giao diện 10-foot (`TvCore/TvGate/TvHome/TvDetail/TvSettings/TvPair.kt`). `Flavor.tv` cho code chung biết đang chạy trên TV (player nhận phím remote, khoá xoay tắt).
- Workflow `build-android-tv.yml`: **`assembleTvRelease`** (Cane 18/12: bản debug lag khi lướt Home; release không debuggable nên ART biên dịch + dùng baseline profile của Compose; cùng key `orbo-fixed.jks` nên cài đè bản cũ được; lint không chặn build release) -> release **`latest-androidtv`** / `Orbo-androidtv.apk` (push lên main hoặc nhánh `claude/**`). APK điện thoại: `build-android.yml` giờ chạy `assemblePhoneDebug` (đường dẫn `apk/phone/debug/app-phone-debug.apk`), tag `latest-android` giữ nguyên. Build cục bộ: `gradle compilePhoneDebugKotlin` / `compileTvDebugKotlin`.
- Manifest TV: leanback required, banner 320x180 (`tv_banner.xml`: quả cầu trên nền xanh đêm của intro), tên "Orbo" (Cane 18/12: bỏ chữ TV; package vẫn app.orbo.tv).

### 16.2 Đăng nhập & chuyển giá trị bằng QR (giống Netflix)
- Màn đăng nhập mặc định hiện **QR** + 3 bước; nút "Đăng nhập bằng email và mật khẩu" ở dưới (form 2 ô + nút "Dùng mã QR" để quay lại).
- Cơ chế: TV gọi Cinesense `POST /api/tv/start {kind}` -> `{code (8 ký tự), secret, url}` (sống 15 phút, kv `tvpair:<code>`), hiện QR tới `https://orbo-tv.pages.dev/tv.html?c=CODE` + mã dạng `ABCD-1234`, poll `POST /api/tv/:code/poll {secret}` mỗi 3 s; hết hạn thì tự tạo mã mới. Trả lời chỉ giao **một lần** rồi xoá.
- `kind=login`: trang web dùng phiên Orbo web đang có (hoặc form email/mật khẩu) -> `POST /approve` với Bearer; server kiểm tra token với GoTrue, tạo magic-link (`admin/generate_link`) và chỉ trả `token_hash`; TV gọi `/auth/v1/verify {type:magiclink, token_hash}` để có **phiên riêng** (không dùng chung refresh token với điện thoại). `App.signInWithHash`.
- `kind=trakt`: web chạy PKCE Trakt với redirect đã đăng ký (gốc site); `index.html` chuyển `?code=` về lại `tv.html` (sessionStorage `orbo.tvtrakt`), web đổi token rồi gửi `{access, refresh, user}`. `kind=mdblist` `{key}`, `kind=addon` `{url}`, `kind=debrid` `{service, key}` (TV kiểm tra key bằng `Debrid.verify`).
- Simkl / WeTrakr dùng device code sẵn có: QR tới trang kích hoạt của dịch vụ + mã to.
- Tracker/debrid đã kết nối trên điện thoại tự có trên TV (cùng profile, `trackerSecrets` / `debridKeys`).

### 16.3 Chọn profile (kiểu Netflix TV, Cane 18/12)
- Chữ thương hiệu trên TV (màn chọn profile, bar, đăng nhập, bảo vệ màn hình) giống bản iOS: "ORBO" chữ hoa, nét siêu mảnh (ultraLight), giãn chữ.
- Trái: chữ "Orbo" + "Ai đang xem?" rồi **cột dọc** các profile (avatar vuông bo góc, thứ tự **theo ngày tạo** như mọi nền tảng), cả khối căn giữa theo chiều dọc. Profile đang focus to hơn (56 -> 88 dp), tên hiện bên phải, **icon bút chì** bên trái (◀ rồi OK = sửa: đổi tên, Đăng xuất; avatar/PIN/trẻ em chỉnh trên điện thoại). Ô "+" Thêm profile ở cuối (chỉ tên; add-on chép từ profile đầu).
- Phải (~66 % màn hình): key-art thịnh hành (cùng dữ liệu `Backdrop` với điện thoại, ảnh HQ, mặt người đặt ở ~60 % chiều ngang) + logo title và dòng phụ góc dưới-phải; ảnh **mờ dần về đen sang trái**, không blur, không ảnh lật. Đổi ảnh mỗi 9 s (crossfade 1,4 s). Title bị ẩn ở bất kỳ profile nào không hiện.
- Profile có PIN: bàn phím số trên màn hình hoặc phím số của remote.
- **Sửa profile** (bút chì ở màn chọn, hoặc Cài đặt > Profile & ngôn ngữ > Sửa profile): tên, avatar (lưới mascot), ngôn ngữ, đặt/xoá PIN (bàn phím số), trẻ em + giới hạn tuổi (7/12/16), xoá profile (OK hai lần; không xoá được profile cuối), Đăng xuất (chỉ ở màn chọn). Ảnh bên phải chiếm ~80 % màn hình, phần tối bên trái ít hơn. Logo intro trên TV nhỏ hơn (0,62x).

### 16.4 Giao diện chính (kiểu Netflix TV, Cane 18/12)
- **Thanh bar ở TRÊN** (không còn menu trái): avatar ▾ góc trên-trái, giữa là 🔍 · Trang chủ · Series · Phim · Danh sách · ⚙ (Cài đặt), chữ "Orbo" bên phải. Tab đang mở có nền xám, tab đang focus nền trắng. **Đi ngang qua tab không mở gì** (không tự mở bàn phím/Danh sách); chỉ OK mới mở.
- **Lướt trên bar/menu là xem trước trang** (Cane 18/12, cả Orbo và Lite): dừng ~0,3 s trên một tab thì trang đó hiện ngay phía sau nhưng focus vẫn ở bar để lướt tiếp; trang xem trước không lấy focus, không mở bàn phím/danh sách con; OK mới vào trang.
- Lên bar: đi lên quá hàng trên cùng, hoặc **Back** ở bất kỳ đâu trong trang -> focus về đúng tab đang mở. **Back không bao giờ thoát app** (kể cả màn đăng nhập/chọn profile); thoát bằng nút Home của remote hoặc avatar ▾ -> "Thoát Orbo". Menu avatar: profile hiện tại "Đổi profile", "Thoát Orbo". Khi menu avatar đang mở, ◀/▶ đóng menu và focus về tab đang mở (không lọt sang tab phía sau); ▲/▼ chỉ đi trong menu.
- **Home/Series/Phim – hero**: thẻ lớn bo góc chiếm gần hết màn hình (hàng đầu tiên ló tiêu đề ở đáy). Ảnh nền TMDB **original** (HQ), phóng nhẹ (1.08x, tối đa 1.6x) và dịch sao cho **mặt người (FaceDetector, không có thì tâm ảnh) nằm ở ~68 % chiều ngang**, không bao giờ lộ mép ảnh, nên logo/chữ bên trái không che mặt. Trái: logo, dòng "Series · Thể loại · Năm · Thời lượng · IMDb", mô tả 3 dòng, nút **Phát** (trắng) + **Thông tin** (xám); focus mặc định ở Phát. Title giữ nguyên trong phiên: **Home = cá nhân hoá** (1 title ngẫu nhiên từ các hàng đề xuất Cinesense của profile đang bật trên Home, lấy từ cache, bỏ title đã có trong lịch sử xem hoặc đã ẩn; chưa có thì Top 10 phim + series); **tab Phim / Series = Top 10 phim / series** (Cane 18/12). Giữ OK chỉ tính 1 lần (lặp phím OK bị bỏ trên toàn app TV, không mở player liên tục). Phía sau thẻ hero (vùng trên, cả sau thanh bar): nền nhuốm **màu chủ đạo của ảnh** (trung bình màu, giới hạn độ sáng 45 %) + bản ảnh blur (Android 12+), mờ dần về đen xuống dưới; tắt khi cuộn xuống hàng. Phát = tiếp tục nếu đang xem dở, không thì mở trang chi tiết và tự chọn nguồn như nút Phát ở đó. Trailer phát trong thẻ hero khi focus ở hero; **mô tả mờ đi sau 5 s trailer phát**, logo trượt xuống mượt (thu gọn 0,8 s, ease in-out), không giật.
- **Hàng** (thứ tự/nguồn/lọc như điện thoại, APP_SPEC 4.5): hàng đang focus cuộn lên sát dưới bar; dưới hàng hiện dòng thông tin + mô tả của title đang focus (dòng này chỉ chuyển sang hàng mới **sau khi cuộn xong**, nên không bị cuộn quá rồi giật lại). Hàng Tiếp tục xem chỉ ở Trang chủ, không ở tab Phim/Series. Poster 150 dp; **thẻ đang focus nở ngang 16:9 cùng chiều cao ngay lập tức** (không animation độ rộng, ô bên cạnh không nhảy 2 lần) và to thêm 11 % về bên phải (Cane 18/12) (ảnh nền + **chỉ logo ở góc dưới-trái**, không chữ trong thẻ), dừng ~3 s thì **trailer phát trong chính thẻ đó** (không còn khu trailer phía trên).
- **Focus cố định kiểu Netflix**: sang phải/trái thì **hàng trượt**, ô focus đứng yên ở mép trái (cuối hàng thì ô đi tiếp vì hết chỗ cuộn). Xuống/lên hàng khác luôn vào ô ở vị trí cố định đó (ô đầu đang thấy của hàng mới), không theo toạ độ x của hàng trước.
- **Top 10**: số hạng font Cinesense, **rỗng ruột, viền trắng**, cỡ và vị trí dọc như cũ, nằm **sau** poster. Mỗi số được đo như RankNumber của điện thoại: poster che phần số rộng 23 % bề rộng poster (số 10: chữ số sát nhau -0,09 em, che 30 % để thấy phần lớn số 0; Cane 18/12 bớt che), nên số mảnh như 1 nằm sát poster. Ô focus của hàng này lùi vào ~56 dp so với hàng khác.
- Danh sách: lưới poster như cũ (không nở thẻ, không trailer).
- Quay lại từ trang chi tiết/player: focus về đúng ô trước đó.
- Chi tiết: backdrop lớn, logo, thông tin, nút Phát/Tiếp tục, Xem từ đầu, Nguồn (chọn stream tay), Danh sách, Không thích/Thích/Yêu; series có chọn mùa + hàng tập (ảnh 16:9, tiến độ); "Tương tự". Logic phát = phone (`startPick`, debrid, `reuseLast`, fallback).
- **Tìm kiếm (y như Netflix TV)**: tiêu đề 🔍 + chữ đang gõ; **bàn phím một hàng trên màn hình**: 🎤 (giọng nói) · 123/abc · CÁCH · a–z (hoặc 0–9) · ⌫; **không bao giờ tự mở bàn phím hệ thống**; remote/bàn phím có phím chữ vẫn gõ được. Dưới: cột **thể loại** bên trái (Hành động, Hài, Chính kịch, Giật gân, Kinh dị, Lãng mạn, Khoa học viễn tưởng, Giả tưởng, Hình sự, Bí ẩn, Phiêu lưu, Hoạt hình, Gia đình, Tài liệu = thể loại Cinemeta, phim + series xen kẽ), **lưới poster 5 cột** bên phải: khi trống = "Đề xuất cho bạn" (hai Top 10 dùng chung xen kẽ, không request thêm), khi gõ >= 2 ký tự = kết quả (cùng định tuyến như điện thoại: ASCII -> Cinemeta, có dấu -> Cinesense, `lang=vi`).

### 16.5 Cài đặt TV (rút gọn)
Cột mục bên trái: từ danh sách bên phải bấm ◀ luôn về **mục đang mở** (không về mục ngang hàng); cùng quy tắc cho cột thể loại ở Tìm kiếm và menu trái của Orbo Lite. Tài khoản (email, đổi profile, đồng bộ lại, đăng xuất, mở thẳng profile lần trước, bảo vệ màn hình) · Hồ sơ & ngôn ngữ (ngôn ngữ UI, chỉ phim đã ra, **Phim đã ẩn** (OK = bỏ ẩn), **Lịch sử xem** (OK = mở trang phim)) · Phát (tự động/tự chọn nguồn, chỉ debrid, dùng lại link, **tự phát trailer** `tvTrailers`, **mở thẻ ngang khi chọn** `tvExpand` (cả hai mặc định bật), tự phát tập kế, tự bỏ intro) · **Phụ đề** (Cane 18/12, cùng các trường của hồ sơ như điện thoại, đồng bộ qua tài khoản): danh sách **ngôn ngữ phụ đề ưu tiên** (1, 2, 3…; OK trên một dòng = đưa lên đầu / lên / xuống một bậc / xoá; "+ Thêm ngôn ngữ"; trống = mọi ngôn ngữ), chỉ hiện ngôn ngữ ưu tiên (`onlyPreferredSubs`), tự bật phụ đề, ưu tiên phụ đề rời, phụ đề song ngữ, cỡ phụ đề, tự đồng bộ, ẩn SDH, phụ đề forced. Tiếng Việt: luôn gọi là **hồ sơ** (không viết "profile") trong Cài đặt TV · Theo dõi (Trakt/Simkl/MDBList/WeTrakr qua QR, OK để ngắt) · Add-on (bật/tắt, thêm qua QR) · Debrid (thêm key qua QR, xoá) · Giới thiệu. **Không có trên TV** (chỉnh trên điện thoại, đồng bộ qua tài khoản): hàng Home/hero, nguồn tìm kiếm, kiểu chữ phụ đề (font, màu), avatar/PIN/tuổi kid, xoá/sắp xếp add-on, thông báo, tải xuống, nguồn ngoài Plex/Jellyfin (chưa có UI TV).

- **Thông tin dưới hàng (Cane 18/12)**: dòng thông tin + mô tả của title đang chọn chiếm **chiều cao cố định = 1 dòng info + đúng 3 dòng mô tả** (mô tả ngắn vẫn chừa dòng trống, dài hơn 3 dòng thì "…"), nên tên + poster hàng dưới không bao giờ nhảy lên xuống khi lướt giữa các title.
- **Mượt (Cane 18/12)**: chỉ hàng đang focus đọc title đang chọn (các hàng khác không vẽ lại mỗi lần bấm D-pad); cài đặt "mở thẻ ngang" là state, không đọc prefs ở mỗi thẻ.
- **Focus (Cane 18/12, áp dụng mọi trang TV)**: mỗi hàng phim nhớ **vị trí riêng của nó**: đi lên/xuống vào một hàng thì focus ở poster đầu tiên đang thấy của chính hàng đó (hàng chưa cuộn = poster đầu), không bao giờ theo cột của hàng trước; đổi tab rồi quay lại thì mỗi hàng ở đúng chỗ cũ (Orbo và Lite). Màn chọn profile và trang sửa profile khoá focus ở mép (▲ ở profile đầu / ▼ ở cuối không làm gì); khung focus ô avatar ôm sát ô. mở một danh sách con (ngôn ngữ, phim đã ẩn, lịch sử, avatar...) thì focus luôn ở **mục đầu tiên** của nó; quay lại thì focus về danh sách trước; trang chỉ có mã QR thì focus nằm ở mục đang mở bên trái. Không bao giờ rơi về avatar/thanh bar. Cột mục trái (Cài đặt, thể loại ở Tìm, menu Lite, thanh bar) là một nhóm focus: đi vào từ bên phải luôn tới mục đang mở, không phải mục cùng độ cao.

### 16.6 Player trên TV
Dùng chung `PlayerScreen`. Remote: OK = dừng/tiếp (hoặc bấm "Bỏ qua intro"/"Tập kế" khi đang hiện), ◀ ▶ = lùi/tới 10 s; **giữ ◀/▶ = tua liên tục, giữ càng lâu càng nhanh** (thanh tiến độ + thời gian đích hiện ở dưới, nhả tay mới tua thật); ▲ = nút trượt lên từ dưới, focus vào hàng tuỳ chọn (phụ đề, âm thanh, nguồn...); ▼ = nút trượt xuống từ trên, focus nút phát; player luôn giữ focus (màn phía sau không lấy được, Cane 18/12); khi nút đang hiện, D-pad đi được giữa mọi nút (phụ đề, âm thanh, nguồn...); **Back 1 lần là ẩn hết thanh tiến độ + nút** dù đang chọn nút nào; khi nút hiện thì D-pad di chuyển giữa các nút (focus = đĩa trắng mờ), Back đóng panel -> ẩn nút -> thoát; **trong panel (phụ đề, âm thanh…) Back 1 lần đóng hẳn panel** về hàng nút, focus ở nút đã mở panel (không chỉ bỏ chọn rồi vẫn để panel, Cane 18/12). Phím media (play/pause, tua) luôn chạy. Ẩn nút khoá màn hình, Cast, **nút quay lại** (dùng nút Back của remote) và **cụm ±10 s / play giữa màn hình** (Cane 18/12); **nút play/pause đứng đầu hàng nút dưới** và nút hiện lên (▲ hay ▼) luôn focus ở **play/pause**; chỉ khi Back đóng một panel thì focus về nút đã mở panel. Viền focus (bảng phụ đề, âm thanh, nguồn…) vẽ **bên ngoài ô, cách một khe 4 dp**, nên ô đang được chọn (nền trắng) vẫn thấy rõ viền focus. Công tắc (bật/tắt phụ đề, song ngữ) cũng có viền focus như vậy. **Thanh tiến độ nhận focus** (to lên khi được chọn): ◀ ▶ bấm 1 lần = lùi/tới 10 s, giữ = tua nhanh dần (hiện thời gian đích, nhả tay mới tua). Bảng phụ đề tôn trọng "Chỉ hiện ngôn ngữ ưu tiên" của hồ sơ (giống iOS; phụ đề kèm theo nguồn luôn hiện).

### 16.7 Cast sang Orbo TV qua Wi-Fi (Cane 18/12, thay bản poll Cinesense)
- **Không qua server, không poll**: app TV quảng bá dịch vụ Bonjour/NSD `_orbo._tcp` (tên "Orbo <tên TV>", TXT `a` = 16 hex đầu của SHA-256("orbo-tv:" + email viết thường), `n` = tên TV, `v=1`) kèm một HTTP server nhỏ (cổng ngẫu nhiên). Điện thoại chỉ tìm khi danh sách Cast đang mở, rồi gửi lệnh thẳng tới TV. Chỉ hiện TV cùng tài khoản; TV từ chối body có `a` khác (403).
- Giao thức (JSON, HTTP/1.0, mọi body có `a`): `POST /play {item:{id,type,name,poster,videoID,title,url,position,duration}}` -> 200, hoặc 409 `{"error":"open"}` khi TV không tự mở được app; `POST /cmd {do:"toggle"|"seek", by}`; `POST /stop` -> `{position}` (TV thoát player); `GET /state` -> `{playing, position, title}`. Code: Android `Lan.kt` (`OrboLan`, `LanRemote`) + `src/tv/.../TvLan.kt`; iOS `LanCast.swift`.
- TV nhận `/play`: mở trang chi tiết rồi phát **đúng link điện thoại đang phát** từ vị trí đó bằng player của TV (giữ DTS/TrueHD, phụ đề, tập tiếp của TV); không có link thì như "Tiếp tục xem" (`launchContinue`). Player TV đăng ký `LanRemote.hook` để nhận phát/dừng, tua, dừng.
- **TV chỉ nhận khi app Orbo đang mở trên màn hình** (Cane 18/12: bỏ dịch vụ nền, bỏ hỏi quyền "Hiển thị trên ứng dụng khác", bỏ tự mở app; app không còn quyền `SYSTEM_ALERT_WINDOW`/boot). App rời màn hình thì ngừng quảng bá; TV đóng app hoặc đang ở nền -> `/play` trả 409 và điện thoại báo "Mở app Orbo trên TV rồi thử lại."
- Cinesense `/api/cast` không còn được app dùng (TV không poll nữa).
- tvOS (Apple TV): chưa nhận (việc sau).

### 16.8 Thêm cho TV (Cane 18/12)
- **Đánh giá** ở trang chi tiết: một nút ngón cái (hiện đánh giá hiện tại); OK mở 3 lựa chọn ngay tại chỗ, có icon + chữ: "Không hợp" (1) / "Thích" (2) / "Rất thích" (3), focus ở lựa chọn hiện tại (chưa có thì Thích), ◀▶ không ra ngoài, OK lưu, Back đóng; dữ liệu giống điện thoại (`App.rate`).
- **Tải trước trong lúc intro**: ảnh màn chọn profile của profile dùng lần trước trên TV (kèm ảnh) + 2 danh sách Top 10 và poster của chúng, nên màn sau intro hiện ngay.
- **Thẻ ngang khi focus**: xem 16.4 (chỉ logo trong thẻ, thông tin + mô tả dưới hàng; tắt được bằng `tvExpand`).
- **Trailer**: dừng 0,35 s trên một title thì trailer bắt đầu tải ngầm (chỉ 1 trailer một lúc, rời title là huỷ), **hiện ra khi video thật sự chạy** (~1 s sau khi chọn, Cane 18/12); với **hero ở Home**, key YouTube được tra **ngay khi hero có phim** (trước khi focus) để hero cũng ~1 s như thẻ. **Cách phát (Cane 18/12, thử trên TV thật)**: WebView mở thẳng **trang embed của YouTube** (youtube-nocookie, `controls=0`, `start=4`, gửi Referer là trang Orbo vì YouTube từ chối embed không có referrer), rồi chèn CSS/JS vào chính trang đó: **chỉ còn thẻ `<video>`**, phủ kín khung bằng `object-fit: cover` (căn giữa, không phóng thêm; khung đổi kích thước thì tự theo), **ẩn mọi lớp của YouTube** (thanh tiêu đề, logo kênh, icon play/pause, phụ đề, "video khác", màn kết thúc, vòng tải, watermark). JS báo "đang phát" chỉ khi hình thật sự chạy, YouTube tự dừng thì cho chạy tiếp, 10 s chưa phát được thì bỏ (về ảnh). (Bản trước dùng iframe: không chạm được vào giao diện YouTube bên trong nên vẫn lộ tiêu đề, logo, icon pause, phụ đề.) **Dừng ~2 s trước khi hết** rồi mờ về ảnh ngang (không màn kết thúc / logo kênh); chọn lại title thì phát lại. Nguồn: TMDB videos qua cache TmdbDetail, ngôn ngữ profile rồi tiếng Anh; không request server Orbo. Phát có tiếng **trong thẻ đang focus / thẻ hero** (WebView, không nhận focus). Tắt khi rời title, đổi tab, mở chi tiết/player hoặc app ra nền. Cài đặt > Phát > "Tự phát trailer" (mặc định bật, key `tvTrailers`).
- **Kênh "Tiếp tục xem" trên màn hình chính Android TV** (Watch Next, `androidx.tvprovider`): 10 title đang xem dở của profile, viết lại khi app rời màn hình; mở `orbo://open?id&type&vid` -> chi tiết + phát tiếp. (Google TV chỉ hiện Watch Next của một số app đối tác; launcher Android TV thường thì hiện.)
- **Tìm bằng giọng nói**: nút mic ở trang Tìm (RecognizerIntent, ngôn ngữ profile), phím Search của remote mở trang Tìm, intent `ACTION_SEARCH` điền sẵn từ khoá.
- **Chọn profile mỗi lần mở app** (Cane 18/12): TV luôn hiện màn chọn profile khi mở app (kể cả khi Android còn giữ app sau "Thoát Orbo" / nút Home); đã bỏ tuỳ chọn "Mở thẳng profile lần trước" (`tvAutoProfile`). Avatar ▾ ở góc trên-trái để đổi profile.
- **QR của TV mở app điện thoại**: app Android điện thoại khai App Link `https://orbo-tv.pages.dev/tv.html` (xác minh bằng `web/public/.well-known/assetlinks.json`, SHA-256 của `orbo-fixed.jks`). Quét bằng camera -> app mở hộp xác nhận: đăng nhập (phiên riêng cho TV), hoặc gửi Trakt/MDBList/debrid key mà profile đang dùng có sẵn; không có thì "Mở bằng trình duyệt" (Custom Tab tới trang web). iPhone: camera mở trang web như trước (Universal Link cần tài khoản dev trả phí).

### 16.9 Bảo vệ màn hình + chuyển tập (Cane 18/12)
- **Bảo vệ màn hình Orbo** (`OrboDream`, DreamService): slideshow ảnh nền (đổi mỗi 10 s, crossfade 1.6 s, phóng chậm 1.0 -> 1.08) + logo title góc dưới-trái + nhãn nguồn ("Top 10" / "Danh sách của tôi"), đồng hồ góc trên-phải. Nguồn: Top 10 phim + series (xen kẽ) và Danh sách của profile dùng lần trước trên TV đó (ảnh nền metahub), trộn ngẫu nhiên, tối đa 40. Profile trẻ em: chỉ Top 10 trẻ em, không Danh sách; profile có PIN: không Danh sách. Title bị ẩn không bao giờ hiện. Chọn ở Cài đặt Android TV > Bảo vệ màn hình > "Orbo"; Cài đặt > Tài khoản > "Bảo vệ màn hình Orbo" mở thẳng trang đó.
- **Chuyển tập**: không có phím riêng trên remote; player TV giống app điện thoại: nút Skip intro / Tập tiếp hiện như thường, OK bấm nút đang hiện; bật "Tự phát tập tiếp" thì đếm ngược 10 s rồi tự sang tập (OK = xem ngay, Back = huỷ đếm ngược).


### 16.10 Chọn giao diện: Orbo / Orbo Lite (Cane 18/12)
- Lần đầu mở app TV (sau intro, trước đăng nhập) hiện bảng **"Chọn giao diện cho TV"**: hai thẻ có hình minh hoạ + 3 dòng mô tả. **Orbo** (Khuyên dùng, focus sẵn): hình hero to + một hàng có thẻ ngang đầu. **Orbo Lite**: hình lưới poster dọc nhỏ. Không nhắc tên app khác. Lưu theo thiết bị (key `tvUi` = `full`/`lite`); đổi ở Cài đặt > Tài khoản > "Giao diện".
- **Orbo** = 16.3/16.4 ở trên.
- **Orbo Lite** = giao diện TV đầu tiên: menu icon bên trái (nở kèm chữ khi focus), nửa trên là ảnh nền + logo + thông tin + mô tả của title đang focus (không trailer), hàng poster dọc thường (focus phóng 1.1 + viền trắng, không nở ngang); ảnh nền phía trên **tự mờ về trong suốt 100 % ở mép trái và mép dưới của chính ảnh** (mặt nạ alpha trên ảnh, không chỉ phủ lớp tối), nên không bao giờ thấy đường mép ảnh (Cane 18/12); hàng chỉ cuộn khi poster đang chọn sắp ra khỏi màn hình (không dùng kiểu "pivot" mặc định của Android TV làm hàng rung khi đi qua lại, Cane 18/12); hàng đang chọn luôn nằm ngay dưới phần thông tin (tên hàng trên cùng, poster đủ, không lộ hàng phía trên), Top 10 số đặc. Sửa so với bản cũ: lướt qua menu không mở trang (OK mới mở), Back về menu đúng mục đang mở, không bao giờ thoát app; avatar mở menu Đổi profile / Thoát Orbo; quay lại từ chi tiết/player thì focus về ô cũ; Tiếp tục xem chỉ ở Trang chủ. Tìm kiếm, Danh sách, Cài đặt, chi tiết, player dùng chung với Orbo.

## 17. Widget, lối tắt icon, Live Activity, tải thông minh, Cast (Cane 18/12, iOS + Android)
Web không có (không có player). Code: iOS `Sources/OrboWidgets/`, `Sources/Shared/SharedStore.swift`, `AppLinks.swift`, `SmartDownloads.swift`, `Cast.swift`; Android `Extras.kt`, `Cast.kt`, `res/layout/widget_*.xml`.

### 17.1 Widget màn hình chính
- Hai widget: **Xem tiếp** (iOS nhỏ/vừa/lớn = 1/4/8 mục; Android 4 mục) và **Top 10** (vừa = 5 phim; lớn = 5 phim + 5 series; Android 5 mục, phim trước, không có thì series). Nền đen, chấm tím Orbo, thanh tiến độ tím.
- Dữ liệu do app ghi (không tự gọi mạng ngoài ảnh poster): Xem tiếp = cùng bộ lọc hàng Xem tiếp (chưa xong, 2–95 %, bỏ title ẩn, mỗi title 1 lần), nhãn "S1 E3 · còn 23 phút"; Top 10 = đúng danh sách hai hàng Top 10 dùng chung đang hiện (đã lọc chưa ra, tuổi kid, title ẩn). Tiêu đề theo ngôn ngữ profile.
- Ghi khi: đổi profile, đổi ngôn ngữ, app xuống nền, hàng Top 10 tải xong; gộp 1,5 s rồi vẽ lại widget. Đăng xuất = widget trống "Mở Orbo để cập nhật".
- Bấm: mục Xem tiếp = phát tiếp ngay (link lần trước, không có thì chọn nguồn như thẻ Xem tiếp; không có nguồn thì mở chi tiết), poster Top 10 = trang chi tiết.
- iOS chia sẻ dữ liệu: App Group `group.app.orbo.Orbo` (ký bằng Xcode/AltStore/SideStore); Feather/KSign thường ký bằng profile wildcard không có App Group, khi đó dùng nhóm Keychain `<TEAM>.app.orbo.shared`. Không cái nào dùng được thì widget chỉ hiện "Mở Orbo để cập nhật". IPA vẫn không ký, CI thêm chữ ký ad-hoc mang entitlements.

### 17.2 Lối tắt (bấm giữ icon app) + deep link
- Tìm kiếm (mở tab Tìm kiếm, iOS bật bàn phím), Xem tiếp (phát tiếp mục đầu hàng Xem tiếp), Tải xuống (mở bảng tải xuống). Tên theo ngôn ngữ profile; chưa chọn profile thì không có lối tắt (Android TV không có).
- Link chung: `orbo://open/search|continue|downloads|home`, `orbo://title/<type>/<id>`, `orbo://resume/<videoID>`; link đến khi chưa vào profile thì chờ đến khi vào.

### 17.3 Tải xuống chạy nền + Live Activity / thông báo
- iOS: tải bằng background URLSession (tải tiếp khi app ở nền hoặc bị đóng; mở lại app thì nhận lại các tải đang chạy). Một Live Activity cho mọi lượt tải (màn khoá + Dynamic Island): tên phim/tập đang tải, %, "Đang tải N mục", tạm dừng; xong thì hiện "Đã tải xong" 15 phút. Chỉ cập nhật tại máy (không push), tối đa mỗi 2 s; bấm = mở bảng tải xuống.
- Android: dịch vụ foreground (dataSync) giữ tải chạy khi app ở nền, thông báo tiến độ (cập nhật tối đa mỗi 1 s), xong thì thông báo "Đã tải xong".

### 17.4 Tải thông minh (setting "Tải thông minh", mặc định TẮT, theo máy)
- Chỉ với series đã có tải xuống trên máy: xem một tập ≥ 90 % thì tự tải tập kế (đã ra) khi có Wi-Fi/không tính phí; không có Wi-Fi thì xếp hàng, có Wi-Fi lại thì tải. Nguồn: thứ tự nguồn theo cài đặt chọn nguồn của profile; phụ đề như tải tay (của nguồn + 2 ngôn ngữ ưu tiên đầu).
- Tập đã tải mà xem xong thì file bị xoá khi đóng trình phát (không bao giờ xoá lúc đang phát). Phim lẻ không bị ảnh hưởng.

### 17.5 Cast (Chromecast / Android TV / Google TV)
- **Một nút Cast, một danh sách** (Cane 18/12, kiểu Netflix): nút ở **góc trên bên phải, sát nút đóng/quay lại** trên trang chi tiết (iOS: nút trên thanh điều hướng; iPad sheet: cạnh nút X; Android: góc trên phải) và trên player (cạnh nút thoát). Bấm mới tìm TV trên Wi-Fi (Chromecast + Orbo TV), đóng danh sách là dừng tìm; app không tìm lúc khởi động. Danh sách: Orbo TV (16.7) trước, rồi Chromecast/Google TV, cuối cùng (iOS) dòng **AirPlay** mở bảng AirPlay của Apple (khi đang dùng player MKV riêng: dòng này giải thích Phản chiếu màn hình). Nút AirPlay riêng trong player bỏ. Đang nối thì danh sách hiện "Đang kết nối: <TV>" + "Ngắt kết nối".
- Chọn TV ở trang chi tiết = nối trước; bấm Phát thì player mở và gửi ngay sang TV. Chọn TV khi player đang mở (hoặc đã nối từ trước) = TV phát link hiện tại từ vị trí hiện tại, player trên máy tạm dừng dưới màn "Đang phát trên <TV>" (tua ±10 s, phát/dừng, "Dừng truyền, xem tiếp trên máy này" = tiếp ở vị trí của TV). Với Orbo TV, trạng thái phát/dừng hỏi TV mỗi 5 s qua mạng nội bộ (không qua server). File đã tải (offline) không cast được.
- Receiver mặc định của Google (CC1AD845). Phụ đề chính gửi kèm dạng WebVTT qua hàm Cloudflare của web `https://orbo-tv.pages.dev/api/vtt?u=&lang=` (`web/functions/api/vtt.ts`, đổi SRT, cache 1 ngày; không dùng Cinesense/Vercel để khỏi tốn tải, Cane 18/12). Giới hạn: TV tự tải link nên link cần header riêng sẽ lỗi; MKV với HEVC/DTS/TrueHD có thể không phát được trên Chromecast đời cũ.
