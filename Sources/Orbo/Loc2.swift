import Foundation

extension Strings {
    static let extra: [String: [String: String]] = [
        "trailers": ["en": "Trailers", "vi": "Trailer", "de": "Trailer"],
        "detailsTab": ["en": "Details", "vi": "Thông tin", "de": "Details"],
        "rate": ["en": "Rate", "vi": "Đánh giá", "de": "Bewerten"],
        "min": ["en": "min", "vi": "phút", "de": "Min."],
        "castTitle": ["en": "Cast", "vi": "Diễn viên", "de": "Besetzung"],
        "crew": ["en": "Crew", "vi": "Đoàn làm phim", "de": "Crew"],
        "production": ["en": "Production", "vi": "Nhà sản xuất", "de": "Produktion"],
        "reviews": ["en": "Reviews", "vi": "Bình luận", "de": "Bewertungen"],
        "recommended": ["en": "Recommended for you", "vi": "Gợi ý cho bạn", "de": "Empfohlen für dich"],
        "all": ["en": "All", "vi": "Tất cả", "de": "Alle"],
        "sortAdded": ["en": "Recently added", "vi": "Mới thêm", "de": "Zuletzt hinzugefügt"],
        "sortOld": ["en": "Oldest first", "vi": "Cũ nhất", "de": "Älteste zuerst"],
        "forgotPin": ["en": "Forgot PIN?", "vi": "Quên PIN?", "de": "PIN vergessen?"],
        "forgotPinDesc": ["en": "Enter your account password to show the PIN.", "vi": "Nhập mật khẩu tài khoản để hiện PIN.", "de": "Gib dein Kontopasswort ein, um die PIN anzuzeigen."],
        "showPin": ["en": "Show PIN", "vi": "Hiện PIN", "de": "PIN anzeigen"],
        "enterPin": ["en": "Enter PIN", "vi": "Nhập PIN", "de": "PIN eingeben"],
        "newPin": ["en": "New 4-digit PIN", "vi": "PIN mới (4 số)", "de": "Neue 4-stellige PIN"],
        "confirmPin": ["en": "Repeat PIN", "vi": "Nhập lại PIN", "de": "PIN wiederholen"],
        "setPin": ["en": "Lock profile with PIN", "vi": "Khóa profile bằng PIN", "de": "Profil mit PIN sperren"],
        "removePin": ["en": "Remove PIN", "vi": "Xóa PIN", "de": "PIN entfernen"],
        "changePin": ["en": "Change PIN", "vi": "Đổi PIN", "de": "PIN ändern"],
        "pinNote": ["en": "If you forget the PIN, enter your account password on the PIN screen to see it.", "vi": "Quên PIN thì nhập mật khẩu tài khoản ở màn hình PIN để xem lại.", "de": "PIN vergessen? Gib am PIN-Bildschirm dein Kontopasswort ein."],
        "notifyNew": ["en": "New episodes & releases", "vi": "Tập mới & phim mới ra", "de": "Neue Folgen & Filme"],
        "notifyNote": ["en": "Only when a playable source exists for titles in My List / history. Checked in the background every few hours (only recent, not yet notified episodes).", "vi": "Chỉ báo khi đã có nguồn phát cho phim trong Danh sách / lịch sử xem. Quét nền vài giờ một lần (chỉ tập mới ra gần đây, chưa báo).", "de": "Nur wenn eine abspielbare Quelle existiert."],
        "scanNow": ["en": "Check now", "vi": "Quét ngay", "de": "Jetzt prüfen"],
        "scanning": ["en": "Checking…", "vi": "Đang quét…", "de": "Prüfe…"],
        "scanDone": ["en": "Done", "vi": "Xong", "de": "Fertig"],
        "notifDenied": ["en": "Notifications are off for Orbo in iOS Settings.", "vi": "Thông báo của Orbo đang tắt trong Cài đặt iOS.", "de": "Mitteilungen sind in den iOS-Einstellungen aus."],
        "testSent": ["en": "Sent – appears in a moment (also in the bell list).", "vi": "Đã gửi – sẽ hiện sau vài giây (và trong chuông thông báo).", "de": "Gesendet."],
        "catalogs": ["en": "Catalogs", "vi": "Catalog", "de": "Kataloge"],
        "catalogsSub": ["en": "Home rows, order, hero", "vi": "Hàng ở trang chủ, thứ tự, poster lớn", "de": "Zeilen, Reihenfolge, Hero"],
        "catalogsHeader": ["en": "Home rows (drag to reorder)", "vi": "Hàng trang chủ (kéo để sắp xếp)", "de": "Startseite (zum Sortieren ziehen)"],
        "heroNote": ["en": "★ = used for the big poster at the top of Home. None selected → the first two catalogs.", "vi": "★ = dùng cho poster lớn đầu trang chủ. Không chọn → lấy 2 catalog đầu.", "de": "★ = für das große Plakat."],
        "contentFilters": ["en": "Filters", "vi": "Bộ lọc", "de": "Filter"],
        "onlyReleased": ["en": "Only released titles", "vi": "Chỉ hiện phim đã ra mắt", "de": "Nur veröffentlichte Titel"],
        "onlyReleasedDesc": ["en": "Hides titles whose release date is in the future (TMDB).", "vi": "Ẩn phim chưa tới ngày phát hành (theo TMDB).", "de": "Blendet unveröffentlichte Titel aus."],
        "onlySourced": ["en": "Only titles with a source", "vi": "Chỉ hiện phim có nguồn phát", "de": "Nur Titel mit Quelle"],
        "onlySourcedDesc": ["en": "Checks the first items of each row against your stream addons (cached). Uses more data.", "vi": "Kiểm tra các phim đầu mỗi hàng với addon nguồn (có cache). Tốn thêm dữ liệu.", "de": "Prüft die ersten Titel jeder Zeile (mehr Datenverbrauch)."],
        "showType": ["en": "Show type after catalog name", "vi": "Hiện loại (phim/series) sau tên catalog", "de": "Typ hinter Katalognamen zeigen"],
        "addonOrderNote": ["en": "Drag to reorder: addons higher up win for metadata. Cinesense can be moved down to use another metadata source.", "vi": "Kéo để sắp xếp: addon ở trên được ưu tiên cho metadata. Có thể kéo Cinesense xuống dưới nếu muốn dùng metadata khác.", "de": "Zum Sortieren ziehen."],
    ]
}

extension Strings {
    static let extra2: [String: [String: String]] = [
        "continueStyle": ["en": "Continue watching cards", "vi": "Kiểu thẻ Xem tiếp", "de": "Weiterschauen-Karten"],
        "portraitCard": ["en": "Portrait", "vi": "Dọc", "de": "Hochkant"],
        "landscapeCard": ["en": "Landscape", "vi": "Ngang", "de": "Quer"],
        "subsOffNote": ["en": "Subtitles are off.", "vi": "Phụ đề đang tắt.", "de": "Untertitel sind aus."],
        "subPosition": ["en": "Subtitle position", "vi": "Vị trí phụ đề", "de": "Untertitelposition"],
        "bilingual": ["en": "Bilingual subtitles", "vi": "Phụ đề song ngữ", "de": "Zweisprachige Untertitel"],
        "autoSubs": ["en": "Turn subtitles on automatically", "vi": "Tự bật phụ đề", "de": "Untertitel automatisch aktivieren"],
        "autoSubsDesc": ["en": "Picks the highest-priority language that has a subtitle.", "vi": "Chọn ngôn ngữ ưu tiên cao nhất có phụ đề.", "de": "Wählt die Sprache mit der höchsten Priorität."],
        "subPriority": ["en": "Subtitle language priority", "vi": "Ngôn ngữ phụ đề ưu tiên (trên cùng = cao nhất)", "de": "Prioritäten der Untertitelsprachen"],
        "addLanguage": ["en": "Add language", "vi": "Thêm ngôn ngữ", "de": "Sprache hinzufügen"],
        "applyingLanguage": ["en": "Applying language…", "vi": "Đang áp dụng ngôn ngữ…", "de": "Sprache wird angewendet…"],
        "langSyncFailed": ["en": "Cinesense could not be updated – content may stay in the old language.", "vi": "Không cập nhật được Cinesense – nội dung có thể vẫn ở ngôn ngữ cũ.", "de": "Cinesense konnte nicht aktualisiert werden."],
        "chooseAvatar": ["en": "Choose a picture", "vi": "Chọn hình đại diện", "de": "Bild wählen"],
        "dlFailed": ["en": "Failed – tap play to retry", "vi": "Lỗi – bấm phát để thử lại", "de": "Fehler – Wiedergabe zum Wiederholen"],
        "dlPaused": ["en": "Paused", "vi": "Đã tạm dừng", "de": "Pausiert"],
        "dlCancel": ["en": "Cancel download", "vi": "Hủy tải xuống", "de": "Download abbrechen"],
        "dlCancelTitle": ["en": "Cancel this download?", "vi": "Hủy bản đang tải?", "de": "Download abbrechen?"],
        "dlCancelMsg": ["en": "The partly downloaded file will be deleted.", "vi": "Phần phim đã tải dở sẽ bị xóa.", "de": "Die teilweise geladene Datei wird gelöscht."],
        "dlDeleteTitle": ["en": "Delete this download?", "vi": "Xóa bản đã tải?", "de": "Download löschen?"],
        "dlDeleteMsg": ["en": "The downloaded file will be removed from this device.", "vi": "File đã tải sẽ bị xóa khỏi máy.", "de": "Die Datei wird vom Gerät entfernt."],
        "details": ["en": "Details", "vi": "Chi tiết", "de": "Details"],
        "removeRow": ["en": "Remove from row", "vi": "Xóa khỏi hàng này", "de": "Aus Zeile entfernen"],
        "dislike": ["en": "Not for me", "vi": "Không thích", "de": "Nicht für mich"],
        "like": ["en": "I like this", "vi": "Thích", "de": "Gefällt mir"],
        "love": ["en": "Love this!", "vi": "Rất thích", "de": "Liebe ich!"],
        "posterSize": ["en": "Poster size", "vi": "Cỡ poster", "de": "Postergröße"],
        "onlyPreferredSubs": ["en": "Only show preferred languages", "vi": "Chỉ hiện ngôn ngữ phụ đề ưu tiên", "de": "Nur bevorzugte Sprachen"],
        "onlyPreferredSubsDesc": ["en": "Subtitle list shows only the main and second language.", "vi": "Danh sách phụ đề chỉ có các ngôn ngữ ưu tiên (và phụ đề kèm theo nguồn).", "de": "Nur Haupt- und Zweitsprache."],
        "continueGoogle": ["en": "Continue with Google", "vi": "Tiếp tục với Google", "de": "Weiter mit Google"],
        "subtitles2": ["en": "Subtitles", "vi": "Phụ đề", "de": "Untertitel"],
        "secondSub": ["en": "Second subtitle", "vi": "Phụ đề thứ hai", "de": "Zweiter Untertitel"],
    ]
}

extension Strings {
    static let extra3: [String: [String: String]] = [
        "buildingPlayer": ["en": "Building player…", "vi": "Đang dựng player…", "de": "Player wird aufgebaut…"],
        "audio": ["en": "Audio", "vi": "Âm thanh", "de": "Audio"],
        "languages": ["en": "Languages", "vi": "Ngôn ngữ", "de": "Sprachen"],
        "style": ["en": "Style", "vi": "Kiểu", "de": "Stil"],
        "subDelay": ["en": "Subtitle delay", "vi": "Độ trễ phụ đề", "de": "Untertitelverzögerung"],
        "subSize": ["en": "Subtitle size", "vi": "Cỡ phụ đề", "de": "Untertitelgröße"],
        "gNudity": ["en": "Nudity", "vi": "Khỏa thân", "de": "Nacktheit"],
        "gViolence": ["en": "Violence", "vi": "Bạo lực", "de": "Gewalt"],
        "gProfanity": ["en": "Profanity", "vi": "Ngôn từ tục", "de": "Vulgärsprache"],
        "gAlcohol": ["en": "Alcohol/Drugs", "vi": "Rượu/Ma túy", "de": "Alkohol/Drogen"],
        "gFrightening": ["en": "Frightening", "vi": "Đáng sợ", "de": "Beängstigend"],
        "gSevere": ["en": "Severe", "vi": "Nặng", "de": "Stark"],
        "gModerate": ["en": "Moderate", "vi": "Vừa", "de": "Mittel"],
        "gMild": ["en": "Mild", "vi": "Nhẹ", "de": "Leicht"],
    ]
}

extension Strings {
    static let extra4: [String: [String: String]] = [
        "unknown": ["en": "Unknown", "vi": "Không rõ (từ addon)", "de": "Unbekannt"],
        "openingStream": ["en": "Opening stream…", "vi": "Đang mở luồng phát…", "de": "Stream wird geöffnet…"],
    ]
}
