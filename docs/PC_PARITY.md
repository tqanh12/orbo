# App Windows, Mac và Linux so với iOS: từng chức năng, từng cài đặt

Lập ngày 24/12/2026 từ code iOS (`Sources/Orbo`) và `APP_SPEC.md`, không từ trí nhớ. So bằng máy: mọi chữ hiện trên iOS (`app.t`, `app.tr`) được dò trong code bản máy tính, chữ nào không thấy thì xem lại bằng tay.

| Ký hiệu | Nghĩa |
|---|---|
| ✅ | Có, bài thử tự động đạt |
| 🧪 | Có, mới thử với máy chủ hoặc TV giả |
| 👁 | Có, chưa có bài thử riêng |
| ➖ | Không làm, có lý do |

Mac dùng chung code trang với Windows. Cột Mac chỉ ghi ✅ khi bài thử đã chạy trên máy Mac của GitHub, còn lại là 👁.

**Linux** (24/12) dùng chung code trang và phần gốc nên có đủ các mục Windows có. Năm bài thử tự động (player, nguồn ngoài, tải xuống, truyền tới TV, và `linux.mjs`: player khác, link, cửa sổ, đăng nhập còn giữ) đạt trên máy Linux ảo. Khác Windows: trailer mở trong trình duyệt (như Mac), nút cập nhật mở trang tải. Chưa thử với card đồ hoạ thật, loa thật, Wayland, NVIDIA.

## Mở app, tài khoản, hồ sơ

| iOS | Windows | Mac | Ghi chú |
|---|---|---|---|
| Intro logo | ✅ | ✅ | |
| Đăng nhập email | ✅ | ✅ | Tài khoản giả |
| Đăng ký, nhập lại mật khẩu, xác nhận qua email | 👁 | 👁 | Báo khi hai mật khẩu khác nhau: ✅ |
| Đăng nhập Google | 🧪 | 🧪 | Mở trình duyệt của máy |
| Quên mật khẩu | 👁 | 👁 | Link trong email mở trang web, đổi mật khẩu ở đó |
| Mở app khi mất mạng, xem phim đã tải, tự đồng bộ khi có mạng | ✅ | 👁 | Đổi cài đặt lúc mất mạng thì lấy lại theo tài khoản |
| Chọn, tạo, sửa, xoá hồ sơ (tối đa 5) | ✅ | 👁 |  |
| Mã PIN: đặt (gõ hai lần), đổi, bỏ (hỏi PIN cũ), quên PIN | ✅ | 👁 | Quên PIN cần mật khẩu tài khoản, tài khoản chỉ dùng Google thì không có |
| Hồ sơ trẻ em, tuổi 7/12/16 | ✅ | 👁 |  |
| Ngôn ngữ theo hồ sơ (18 thứ tiếng) | ✅ | 👁 | Thử với tiếng Việt và tiếng Anh |
| Thiết bị đã đăng nhập, đăng xuất từng máy hoặc máy khác | ✅ | 👁 | Đăng xuất từng máy: ✅, mọi máy: 👁 |
| Đổi mật khẩu, đăng xuất | ✅ | 👁 |  |
| Đồng bộ cài đặt và lịch sử giữa các máy | ✅ | 👁 | |

## Trang chủ, danh sách, tìm kiếm

| iOS | Windows | Mac | Ghi chú |
|---|---|---|---|
| Hero, các hàng, Top 10 | ✅ | ✅ | |
| Tiếp tục xem, menu: chi tiết, danh sách, đã xem, đánh giá, bỏ khỏi hàng, ẩn | ✅ | 👁 | Bấm chuột phải hoặc nút ⋯ |
| Danh sách của tôi: lọc, sắp xếp | ✅ | 👁 |  |
| Tìm kiếm, gợi ý, tìm gần đây, đề xuất | ✅ | 👁 | Đề xuất: 👁 |
| Xem cả hàng (lưới) | 👁 | 👁 | |
| Chuông thông báo | 👁 | 👁 | |

## Trang phim

| iOS | Windows | Mac | Ghi chú |
|---|---|---|---|
| Thông tin, điểm, đánh giá, thêm vào danh sách | ✅ | 👁 |  |
| Phát, xem tiếp, tập kế đúng theo lịch sử | ✅ | ✅ | Mac: mới thử Phát |
| Mùa, tập, đánh dấu đã xem | ✅ | 👁 |  |
| Diễn viên, đội ngũ, hãng, bình luận, tương tự | 👁 | 👁 | |
| Trailer | 👁 | 👁 | Mac mở trong trình duyệt vì YouTube chặn |
| Bảng nguồn, tự chọn nguồn, chép link | ✅ | 👁 | Chép link: bấm chuột phải vào nguồn |
| Tải phim, tải tập | ✅ | 👁 | |
| Nút truyền tới TV | 🧪 | 👁 | |

## Trình phát

| iOS | Windows | Mac | Ghi chú |
|---|---|---|---|
| Phát trong app mọi định dạng | ✅ | ✅ | Mac thử trên máy của GitHub |
| Tua, dừng, tốc độ 0.25–4×, vừa khung / đầy khung | ✅ | 👁 | Đầy khung: 👁 |
| Tự sang nguồn khác khi hỏng, hộp lỗi | ✅ | 👁 | |
| Đổi nguồn, tập, tiếng trong lúc xem | 👁 | 👁 | Tập tiếp theo, danh sách tiếng: ✅ |
| Phụ đề: tự chọn, đổi, trễ, cỡ, vị trí, song ngữ | ✅ | 👁 | Tự hiện: ✅ trên cả hai. Trễ: 👁 |
| Phụ đề khớp bản phát hành, tự đồng bộ, forced, SDH | 👁 | 👁 | Cùng code với app TV, đã thử ở đó |
| Phụ đề ASS giữ kiểu gốc | ✅ | 👁 | File rời; ASS nằm trong phim dùng cùng cách vẽ |
| Phụ đề hình (PGS) | 👁 | 👁 | Không chỉnh được cỡ, như iOS |
| Bỏ qua intro, tập tiếp theo, hướng dẫn phụ huynh | 👁 | 👁 | Tập tiếp theo: ✅ |
| Nhớ chỗ đang xem | ✅ | 👁 | |
| Thử tốc độ debrid, tải nhiều kết nối | 🧪 | 👁 | |
| HDR, Dolby Vision | 👁 | ➖ | Mac đổi về SDR |
| Khoá màn hình, cử chỉ kéo và chụm, rung | ➖ | ➖ | Dành cho màn cảm ứng, thay bằng chuột và phím |
| AirPlay, nhân đôi màn hình | ➖ | ➖ | Của Apple cho AVPlayer, trình phát của Orbo không gửi được |
| Mở bằng app khác, hỏi khi quay lại | ✅ | ✅ | VLC, mpv, PotPlayer / IINA |

## Truyền tới TV

| iOS | Windows | Mac | Ghi chú |
|---|---|---|---|
| Orbo trên Android TV cùng tài khoản | 🧪 | 👁 | Chưa thử TV thật |
| Chromecast | 🧪 | 👁 | Chưa thử thiết bị thật; phim trong máy không truyền được |

## Tải xuống

| iOS | Windows | Mac | Ghi chú |
|---|---|---|---|
| Tải, tạm dừng, tiếp tục, xoá, trang Tải xuống | ✅ | 👁 | Lưu ở Videos/Orbo (Mac: Movies/Orbo) |
| Tải kèm phụ đề, hỏi phụ đề khi tải | ✅ | 👁 | |
| Tải thông minh | ✅ | 👁 | Không cần Wi-Fi |
| Tiến độ ngoài app (Live Activity) | 👁 | 👁 | Thanh tác vụ / Dock |

## Nguồn ngoài

| iOS | Windows | Mac | Ghi chú |
|---|---|---|---|
| Jellyfin, Emby | 🧪 | 👁 | |
| Plex | 🧪 | 👁 | |
| File và thư mục trong máy | ✅ | 👁 | |
| Chọn video từ Ảnh | ➖ | ➖ | Máy tính chọn thẳng file |

## Theo dõi, thông báo

| iOS | Windows | Mac | Ghi chú |
|---|---|---|---|
| Trakt, Simkl, MDBList | 👁 | 👁 | Simkl: 🧪. Dùng chung code với web, chưa thử tài khoản thật |
| WeTrakr | 🧪 | 👁 | |
| Phim yêu thích cho Cinesense | 👁 | 👁 | Ở trang Theo dõi và đồng bộ |
| Báo tập mới, phim hot, quét ngay, gửi thử | 👁 | 👁 | Chỉ quét khi app đang mở. Gửi thử: ✅ |
| Bấm thông báo mở đúng phim | 👁 | 👁 | Chưa bấm thử thông báo thật |
| Tạm ngừng từ xa, thông báo, có bản mới | ✅ | 👁 | |

## Từng mục cài đặt

✅ ở bảng này: bài thử bấm vào mục đó và giá trị mới đã vào tài khoản. Bài thử so với danh sách khoá mà iOS lưu, thiếu khoá nào là báo lỗi (`node desktop/test/pages.mjs --settings`). Thao tác với phim, addon, tài khoản: `--actions`.

| iOS | Windows | Mac | Ghi chú |
|---|---|---|---|
| Tài khoản: email, đồng bộ, số hồ sơ | 👁 | 👁 | |
| Hồ sơ: ảnh, tên, PIN, ngôn ngữ, trẻ em, xoá | ✅ | 👁 |  |
| Addon: thêm, xoá, tắt, sắp xếp, cấu hình | ✅ | 👁 | Cấu hình (mở trang của addon): 👁 |
| Danh mục trang chủ: bật, sắp xếp, ★ hero | ✅ | 👁 |  |
| Nguồn tìm kiếm: bật, sắp xếp | ✅ | 👁 |  |
| Chỉ hiện phim đã phát hành | ✅ | 👁 |  |
| Tựa đã ẩn | ✅ | 👁 |  |
| Lịch sử xem, xoá từng mục | ✅ | 👁 |  |
| Debrid: 4 dịch vụ, lưu và thử key | 🧪 | 👁 | |
| Cỡ poster, hiện tên, hiện loại | ✅ | 👁 |  |
| Điểm IMDb và 6 nguồn MDBList | ✅ | 👁 |  |
| Trình phát | ✅ | ✅ | |
| Tự phát tập kế | ✅ | 👁 |  |
| Tự bỏ qua intro | ✅ | 👁 |  |
| Trộn âm thanh về stereo | ✅ | 👁 |  |
| Tiếng ưu tiên | ✅ | 👁 |  |
| Dùng lại link cũ | ✅ | 👁 |  |
| Tự chọn nguồn: tay, đầu tiên, cao nhất, regex | ✅ | 👁 |  |
| Phạm vi, thời gian chờ, tự sang nguồn khác | ✅ | 👁 |  |
| Ẩn file phụ đề, chỉ link debrid, addon được dùng | ✅ | 👁 | Addon được dùng: 👁 |
| Cho phép P2P | ➖ | ➖ | Cane quyết định bỏ P2P trên mọi nền tảng (24/12): không có công tắc. Nguồn torrent chỉ xem được qua debrid, không có debrid thì ẩn |
| Thứ tự ngôn ngữ phụ đề | ✅ | 👁 |  |
| Tự bật, ưu tiên phụ đề của luồng, chỉ ngôn ngữ ưu tiên | ✅ | 👁 |  |
| Tự đồng bộ, dung sai, SDH, forced | ✅ | 👁 |  |
| Kiểu phụ đề: phông, cỡ, đậm, màu, độ trong, viền, bóng, nền, vị trí | ✅ | 👁 |  |
| Phụ đề thứ hai: vị trí, màu, nghiêng, đậm, cỡ | ✅ | 👁 |  |
| Thông báo: tập mới, phim hot | ✅ | 👁 |  |
| Hỏi phụ đề khi tải, tải thông minh | ✅ | 👁 |  |
| Xoá bộ nhớ đệm, đặt lại trang chủ | ✅ | 👁 |  |
| Giới thiệu, phiên bản | ✅ | 👁 | Thêm nút Kiểm tra bản mới |

## Ngoài app

| iOS | Windows | Mac | Ghi chú |
|---|---|---|---|
| Lối tắt khi giữ icon: Tìm kiếm, Tiếp tục, Tải xuống | 👁 | 👁 | Chuột phải vào icon ở thanh tác vụ (Mac: Dock), chưa bấm thử |
| Link `orbo://` | ✅ | 👁 | |
| Widget màn hình chính | ➖ | ➖ | Không có chỗ tương đương cho app loại này |
