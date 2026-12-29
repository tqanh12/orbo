# Orbo: phát hành và cài từng nền tảng (cập nhật 26/12/2026)

Một người làm tất cả (Claude của dự án này), không còn Claude "bên PC". Tất cả bản chính thức đều đặt **1.0.0** (Cane, 26/12, vì chưa ai tải). Link: `https://github.com/tqanh12/orbo/releases/download/<tag>/<file>`. Bản test luôn ở tag `latest*` (mỗi lần gộp vào main tự build); bản chính thức chỉ khi Cane nói.

| Nền tảng | Chính thức (tag/file) | Test (tag) | Cách phát hành | Cài |
|---|---|---|---|---|
| iPhone/iPad | `stable`, AltStore `docs/source.json` | `latest/Orbo.ipa`, `source-test.json` | `release.yml` (version, notes). Cần Mac của GitHub: nếu bị huỷ sau 15 phút chờ thì chạy lại cùng run | Sideload (Feather, SideStore, AltStore, LiveContainer) |
| Apple TV | `appletv/OrboTV.ipa` | `latest-tv` | `build-tvos.yml` input `official=1.0.0` (chép IPA đã thử; số bản trong `project-tv.yml` phải khớp) | IPA chưa ký: ký bằng TVSign |
| Android phone | `android/Orbo-android.apk` | `latest-android` | `release-android.yml` (version); versionCode = số build test + 1 để cài đè bản test | APK |
| Android TV | `androidtv/Orbo-androidtv.apk` (mã Downloader 6484751) | `latest-androidtv` | `release-androidtv.yml` | APK / Downloader |
| Windows | `windows/Orbo-windows-setup.exe` | `latest-desktop` | `release-desktop.yml` (version + số build đã thử; chép file, không build). Số bản nằm ở `package.json`, `package-lock.json`, `tauri.conf.json`, `Cargo.toml`, `Cargo.lock`, `web/src/desk-more.ts` | Trình cài |
| Linux | `linux/Orbo-linux.{AppImage,deb,rpm}` | `latest-desktop` | cùng workflow | deb/rpm/AppImage |
| Mac | `mac/Orbo-mac.dmg` | `latest-desktop` | `release-desktop.yml` (cùng workflow, chép file) | Kéo vào Applications; chưa ký: chuột phải > Open, macOS 15+: Cài đặt > Quyền riêng tư > Open Anyway |
| Samsung (Tizen) | `tizen/Orbo-tizen.wgt` | `latest-tizen` | `release-tv.yml` (chép gói) | Developer Mode, gói chưa ký (ký bằng chứng chỉ Samsung riêng); xem `docs/tv-install.html` |
| LG (webOS) | `webos/Orbo-webos.ipk` | `latest-webos` | `release-tv.yml` | Developer Mode / webOS Dev Manager |
| Quest 3 | chưa có | `latest-quest` | – | Chưa thử lại trên kính sau bản sửa sập lúc mở |
| Web | luôn là main: https://orbo-tv.pages.dev | – | merge `web/**` | Trình duyệt |
| Cinesense | Worker `https://cinesense.cinesense.workers.dev` (D1); Vercel chỉ chuyển tiếp | – | `npx wrangler deploy` từ PC Cane | – |

Trang giới thiệu: `docs/index.html` (GitHub Pages), hướng dẫn cài TV: `docs/tv-install.html`.

## Luật làm việc cần nhớ
- Nguồn test iOS (`source-test.json`) luôn mang số bản ≥ bản chính thức (Cane 28/12): `build-ipa.yml` lấy số bản từ `docs/source.json`, và `release.yml` chép mục chính thức sang `source-test.json` (`scripts/mirror_source.py`, không cần build) để người dùng nguồn test được báo cập nhật.
- Logic đổi ở đâu thì đổi mọi nền tảng và `docs/APP_SPEC.md`; 4 TV (Android TV, Samsung, LG, Apple TV) giống hệt nhau.
- Commit tác giả `tqanh12` (noreply), không dòng Co-Authored-By/Claude. Lịch sử đã viết lại 25/12: luôn clone mới.
- Merge xong tự chạy build test; gộp vào `web/**`, `tv-common/**`, `desktop/**` làm huỷ build desktop đang chạy.
- Trả lời Cane tiếng Việt, ngắn; nói "hồ sơ".

## Còn dở
- iPhone 1.0.0: workflow phát hành chưa chạy được vì GitHub không có Mac rảnh (bị huỷ nhiều lần).
- Samsung/LG nộp store, Quest thử trên kính.
- Lỗi cũ: Android TV 1.0.5 đã gộp (thử trên máy ảo, chờ Cane thử TV thật); Xem tiếp / trailer TV / trang chi tiết kiểu 4 đã gộp, chờ Cane thử.
- Bật đăng nhập hai bước GitHub trước 08/02/2027; trang chính sách bảo mật; Trakt Production.
- KKPhim chặn IP ngoài Việt Nam: lỗi 404 khi phát từ Đức không phải lỗi Orbo.
