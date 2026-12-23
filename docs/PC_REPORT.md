# Báo cáo: app TV làm trên PC (23/12/2026)

| Việc | Trạng thái | Bằng chứng | Giới hạn đã biết |
|---|---|---|---|
| Phần dùng chung cho TV (`tv-common/`) | Xong | PR 389, 393; `check-tv.yml` chạy 12 kịch bản và 5 bài bấm ngẫu nhiên mỗi PR; đạt cả ở 720p và 4K | Key debrid, WeTrakr mới thử với dịch vụ giả và kiểm địa chỉ thật có trả lời |
| Samsung (Tizen) | Xong phần làm được không cần tài khoản | PR 393; release `latest-tizen`; ảnh `docs/tv-shots/tizen/`; cả kịch bản đạt trên giả lập 6.5 | File chưa ký; chưa thử TV thật; giả lập 5.5 không có hình nên chưa thử phát phim ở đó |
| LG (webOS) | Xong phần làm được không cần tài khoản | PR 391, 393; release `latest-webos`; ảnh `docs/tv-shots/webos/`; cả kịch bản đạt trên giả lập 22 và 26 | Chưa thử TV thật; giả lập không có bộ giải mã của TV |
| Giống Android TV | Xong | So từng màn với app Android TV trong giả lập; khác biệt còn lại ghi ở `docs/APP_SPEC.md` 18.3 | Bảng trong player so theo code Android, không chụp được trên giả lập Android |
| TV yếu | Xong | PR 395: chế độ nhẹ, tài khoản tải trong lúc chạy intro; `tv-common/test/perf.mjs` | Đo bằng bộ xử lý giả chậm trên PC, chưa đo trên TV thật |
| Web cho giống iOS | Xong | PR 396 (tracker dùng chung qua tài khoản, gửi đánh giá), 397 (trang diễn viên, hãng phim, bình luận), 398 (thông báo tập mới, chuông); `web/test/run.mjs` chạy trong CI | WeTrakr không làm được trên web vì máy chủ của họ chặn trang web; thông báo chỉ kiểm lúc đang mở Orbo |
| Windows, macOS (`desktop/`) | Xong | PR 392; `build-desktop.yml` build hai hệ mỗi PR và cho app tự chạy trên máy Mac của GitHub; `desktop/test/run.mjs` đạt trên PC này | Chưa thử tài khoản và đăng nhập Google thật; Mac chỉ thử trên máy của GitHub với VLC giả; app chưa có chữ ký trả phí nên Windows và Mac cảnh báo khi mở lần đầu |
| Trình phát trong app (Windows) | Xong | PR 399; `desktop/test/player.mjs` đạt với file MKV nhiều tiếng, nhiều phụ đề | Mac chưa có; chưa thử phim HDR, phụ đề dạng hình và nguồn thật |
| Giao diện máy tính, cài đặt Phát video như iPhone | Xong | `desktop/test/pages.mjs` chụp từng trang ở 900, 1440, 1920 px; `desktop/test/player.mjs` bật cài đặt rồi phát thử | Key debrid mới thử với dịch vụ giả; Mac chưa xem bằng mắt |

## Khác Android TV do TV không cho

- Samsung chỉ có tốc độ 1×, 2×, 4×.
- Nguồn cần HTTP header đặc biệt có thể không phát; app tự chuyển nguồn kế.
- Trailer chỉ có loại MP4, không nhúng YouTube.

## Cane cần làm

1. **Samsung:** tạo tài khoản Samsung, mở Seller Office, tạo chứng chỉ Samsung kèm DUID của TV (`tv-tizen/README.md`), rồi ký file.
2. **LG:** mở tài khoản Seller Lounge.
3. **Cả hai:** tạo tài khoản thử cho người duyệt và chỉ điền vào form của store. Nội dung còn lại có sẵn trong `docs/STORE_TV.md`.
4. **Nếu có TV thật:** thử đổi tiếng, HDR/HEVC, và rời app giữa phim rồi quay lại.
