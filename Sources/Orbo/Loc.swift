import Foundation

struct Lang: Identifiable, Hashable {
    let code: String
    let name: String
    let iso3: [String]
    var id: String { code }
}

enum Langs {
    static let all: [Lang] = [
        Lang(code: "en", name: "English", iso3: ["eng"]),
        Lang(code: "vi", name: "Tiếng Việt", iso3: ["vie"]),
        Lang(code: "de", name: "Deutsch", iso3: ["ger", "deu"]),
        Lang(code: "fr", name: "Français", iso3: ["fre", "fra"]),
        Lang(code: "es", name: "Español", iso3: ["spa"]),
        Lang(code: "it", name: "Italiano", iso3: ["ita"]),
        Lang(code: "pt", name: "Português", iso3: ["por", "pob"]),
        Lang(code: "nl", name: "Nederlands", iso3: ["dut", "nld"]),
        Lang(code: "pl", name: "Polski", iso3: ["pol"]),
        Lang(code: "tr", name: "Türkçe", iso3: ["tur"]),
        Lang(code: "ru", name: "Русский", iso3: ["rus"]),
        Lang(code: "ja", name: "日本語", iso3: ["jpn"]),
        Lang(code: "ko", name: "한국어", iso3: ["kor"]),
        Lang(code: "zh", name: "中文", iso3: ["chi", "zho", "zht"]),
        Lang(code: "th", name: "ไทย", iso3: ["tha"]),
        Lang(code: "id", name: "Indonesia", iso3: ["ind"]),
        Lang(code: "ar", name: "العربية", iso3: ["ara"]),
        Lang(code: "hi", name: "हिन्दी", iso3: ["hin"]),
    ]

    /// For pickers: alphabetical by display name.
    static let sorted: [Lang] = all.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

    static func name(_ code: String) -> String { all.first { $0.code == code }?.name ?? code }

    static func deviceDefault() -> String {
        let pref = Locale.preferredLanguages.first ?? "en"
        let c = String(pref.prefix(2)).lowercased()
        return all.contains { $0.code == c } ? c : "en"
    }

    /// Does a subtitle language tag (e.g. "eng", "en", "pt-BR") belong to the app language code?
    static func matches(_ tag: String, _ code: String) -> Bool {
        let t = tag.lowercased()
        guard let l = all.first(where: { $0.code == code }) else { return t == code }
        return t == l.code || t.hasPrefix(l.code + "-") || l.iso3.contains(t)
    }
}

enum Strings {
    // key -> [lang: text]; missing languages fall back to English.
    static let table: [String: [String: String]] = [
        "signIn": ["en": "Sign in", "vi": "Đăng nhập", "de": "Anmelden"],
        "email": ["en": "Email", "vi": "Email", "de": "E-Mail"],
        "password": ["en": "Password", "vi": "Mật khẩu", "de": "Passwort"],
        "wrongPassword": ["en": "Wrong email or password", "vi": "Sai email hoặc mật khẩu", "de": "E-Mail oder Passwort falsch"],
        "whoIsWatching": ["en": "Who's watching?", "vi": "Ai đang xem?", "de": "Wer schaut?"],
        "addProfile": ["en": "Add profile", "vi": "Thêm profile", "de": "Profil hinzufügen"],
        "name": ["en": "Name", "vi": "Tên", "de": "Name"],
        "language": ["en": "Language", "vi": "Ngôn ngữ", "de": "Sprache"],
        "home": ["en": "Home", "vi": "Trang chủ", "de": "Start"],
        "library": ["en": "Library", "vi": "Thư viện", "de": "Bibliothek"],
        "search": ["en": "Search", "vi": "Tìm kiếm", "de": "Suche"],
        "profile": ["en": "Profile", "vi": "Hồ sơ", "de": "Profil"],
        "play": ["en": "Play", "vi": "Phát", "de": "Abspielen"],
        "myList": ["en": "My List", "vi": "Danh sách", "de": "Meine Liste"],
        "series": ["en": "Series", "vi": "Phim bộ", "de": "Serien"],
        "films": ["en": "Films", "vi": "Phim lẻ", "de": "Filme"],
        "watchlist": ["en": "My List", "vi": "Danh sách của tôi", "de": "Meine Liste"],
        "history": ["en": "Continue watching", "vi": "Xem tiếp", "de": "Weiterschauen"],
        "favorites": ["en": "Favorites", "vi": "Yêu thích", "de": "Favoriten"],
        "top10Movies": ["en": "Top 10 Films Worldwide This Week", "vi": "Top 10 phim toàn cầu tuần này", "de": "Top 10 Filme weltweit diese Woche"],
        "top10Series": ["en": "Top 10 Series Worldwide This Week", "vi": "Top 10 series toàn cầu tuần này", "de": "Top 10 Serien weltweit diese Woche"],
        "trending": ["en": "Trending Worldwide Today", "vi": "Thịnh hành toàn cầu hôm nay", "de": "Weltweit angesagt heute"],
        "topOn": ["en": "Top 10 on %@", "vi": "Top 10 trên %@", "de": "Top 10 auf %@"],
        "streamSelection": ["en": "Stream selection", "vi": "Chọn nguồn phát", "de": "Stream-Auswahl"],
        "autoSelect": ["en": "Auto Stream Selection", "vi": "Tự chọn nguồn", "de": "Automatische Auswahl"],
        "modeManual": ["en": "Manual (choose stream)", "vi": "Thủ công (hiện danh sách)", "de": "Manuell (Liste anzeigen)"],
        "modeFirst": ["en": "Auto-play first source", "vi": "Phát nguồn đầu tiên", "de": "Erste Quelle abspielen"],
        "modeHighest": ["en": "Auto-play highest quality", "vi": "Phát chất lượng cao nhất", "de": "Höchste Qualität abspielen"],
        "modeRegex": ["en": "Auto-play regex match", "vi": "Phát nguồn khớp regex", "de": "Regex-Treffer abspielen"],
        "regexPattern": ["en": "Regex pattern", "vi": "Mẫu regex", "de": "Regex-Muster"],
        "fallbackOpt": ["en": "Fallback to next source on failure", "vi": "Lỗi thì tự chuyển nguồn kế", "de": "Bei Fehler nächste Quelle"],
        "selTimeout": ["en": "Stream selection timeout", "vi": "Thời gian chờ addon", "de": "Auswahl-Timeout"],
        "scopeOpt": ["en": "Auto-play scope", "vi": "Phạm vi tự phát", "de": "Auto-Play-Bereich"],
        "scopeAll": ["en": "All titles", "vi": "Tất cả", "de": "Alle"],
        "scopeMovies": ["en": "Movies only", "vi": "Chỉ phim lẻ", "de": "Nur Filme"],
        "scopeSeries": ["en": "Series only", "vi": "Chỉ series", "de": "Nur Serien"],
        "allowedAddons": ["en": "Allowed addons", "vi": "Addon được dùng", "de": "Erlaubte Addons"],
        "allAddons": ["en": "All installed addons", "vi": "Tất cả addon đã cài", "de": "Alle installierten Addons"],
        "reuseLast": ["en": "Reuse last link", "vi": "Dùng lại link lần trước", "de": "Letzten Link wiederverwenden"],
        "reuseLastDesc": ["en": "Auto-play your last working stream for the same movie/episode", "vi": "Tự phát lại nguồn chạy được lần trước của cùng phim/tập", "de": "Letzten funktionierenden Stream für denselben Titel abspielen"],
        "source": ["en": "Source / quality", "vi": "Nguồn / chất lượng", "de": "Quelle / Qualität"],
        "findingSources": ["en": "Finding sources…", "vi": "Đang tìm nguồn…", "de": "Suche Quellen…"],
        "p2p": ["en": "Allow P2P sources", "vi": "Cho phép nguồn P2P", "de": "P2P-Quellen erlauben"],
        "p2pDesc": ["en": "Off: no torrent/P2P source is shown or contacted. Orbo plays HTTP streams only.", "vi": "Tắt: không hiện và không kết nối nguồn torrent/P2P. Orbo chỉ phát stream HTTP.", "de": "Aus: Keine Torrent-/P2P-Quellen. Orbo spielt nur HTTP-Streams."],
        "signUp": ["en": "Create account", "vi": "Tạo tài khoản", "de": "Konto erstellen"],
        "haveAccount": ["en": "Already have an account? Sign in", "vi": "Đã có tài khoản? Đăng nhập", "de": "Schon ein Konto? Anmelden"],
        "noAccount": ["en": "No account? Create one", "vi": "Chưa có tài khoản? Đăng ký", "de": "Noch kein Konto? Registrieren"],
        "forgotPassword": ["en": "Forgot password?", "vi": "Quên mật khẩu?", "de": "Passwort vergessen?"],
        "sendReset": ["en": "Send reset link", "vi": "Gửi link đặt lại mật khẩu", "de": "Link zum Zurücksetzen senden"],
        "resetSent": ["en": "Check your email for the reset link.", "vi": "Hãy kiểm tra email để lấy link đặt lại mật khẩu.", "de": "Prüfe deine E-Mails für den Link."],
        "confirmSent": ["en": "Account created. Confirm your email, then sign in.", "vi": "Đã tạo tài khoản. Hãy xác nhận email rồi đăng nhập.", "de": "Konto erstellt. Bestätige deine E-Mail und melde dich an."],
        "confirmPassword": ["en": "Confirm password", "vi": "Nhập lại mật khẩu", "de": "Passwort bestätigen"],
        "passwordsDiffer": ["en": "Passwords don't match", "vi": "Mật khẩu nhập lại không khớp", "de": "Passwörter stimmen nicht überein"],
        "newPassword": ["en": "New password", "vi": "Mật khẩu mới", "de": "Neues Passwort"],
        "setPassword": ["en": "Set new password", "vi": "Đặt mật khẩu mới", "de": "Neues Passwort setzen"],
        "back": ["en": "Back", "vi": "Quay lại", "de": "Zurück"],
        "errInvalid": ["en": "Wrong email or password.", "vi": "Sai email hoặc mật khẩu.", "de": "E-Mail oder Passwort falsch."],
        "errNotConfirmed": ["en": "Email not confirmed yet. Check your inbox.", "vi": "Email chưa được xác nhận. Hãy kiểm tra hộp thư.", "de": "E-Mail noch nicht bestätigt."],
        "errExists": ["en": "This email already has an account.", "vi": "Email này đã có tài khoản.", "de": "Für diese E-Mail gibt es schon ein Konto."],
        "errWeak": ["en": "Password too weak (min 6 characters).", "vi": "Mật khẩu quá yếu (tối thiểu 6 ký tự).", "de": "Passwort zu schwach (mind. 6 Zeichen)."],
        "errRate": ["en": "Too many attempts. Try again later.", "vi": "Thử quá nhiều lần. Hãy đợi một lúc rồi thử lại.", "de": "Zu viele Versuche. Später erneut versuchen."],
        "errNetwork": ["en": "No connection to the server.", "vi": "Không kết nối được máy chủ.", "de": "Keine Verbindung zum Server."],
        "errUnavailable": ["en": "Not available without a server (local mode).", "vi": "Không dùng được khi chưa nối máy chủ (chế độ cục bộ).", "de": "Ohne Server nicht verfügbar (lokaler Modus)."],
        "errGeneric": ["en": "Something went wrong.", "vi": "Có lỗi xảy ra.", "de": "Etwas ist schiefgelaufen."],
        "cast": ["en": "Starring", "vi": "Diễn viên", "de": "Besetzung"],
        "moreLikeThis": ["en": "More like this", "vi": "Phim tương tự", "de": "Ähnliche Titel"],
        "configure": ["en": "Open Cinesense config", "vi": "Mở trang config Cinesense", "de": "Cinesense-Konfiguration öffnen"],
        "kidProfile": ["en": "Kid profile", "vi": "Profile trẻ em", "de": "Kinderprofil"],
        "kidAge": ["en": "Age limit", "vi": "Giới hạn độ tuổi", "de": "Altersgrenze"],
        "age7": ["en": "Little kids (up to 7)", "vi": "Trẻ nhỏ (đến 7 tuổi)", "de": "Kleine Kinder (bis 7)"],
        "age12": ["en": "Older kids (up to 12)", "vi": "Trẻ lớn (đến 12 tuổi)", "de": "Ältere Kinder (bis 12)"],
        "age16": ["en": "Teens (up to 16)", "vi": "Thiếu niên (đến 16 tuổi)", "de": "Teenager (bis 16)"],
        "blockedKid": ["en": "Not available on this profile.", "vi": "Nội dung này không có trên profile này.", "de": "Auf diesem Profil nicht verfügbar."],
        "homeRows": ["en": "Home rows", "vi": "Các hàng ở trang chủ", "de": "Startseiten-Reihen"],
        "rowAddons": ["en": "Addon catalogs", "vi": "Catalog từ addon", "de": "Addon-Kataloge"],
        "top10MoviesToday": ["en": "Top 10 Films Today", "vi": "Top 10 phim hôm nay", "de": "Top 10 Filme heute"],
        "top10SeriesToday": ["en": "Top 10 Series Today", "vi": "Top 10 series hôm nay", "de": "Top 10 Serien heute"],
        "settings": ["en": "Settings", "vi": "Cài đặt", "de": "Einstellungen"],
        "account": ["en": "Account", "vi": "Tài khoản", "de": "Konto"],
        "accountSub": ["en": "Account and sync status", "vi": "Tài khoản và trạng thái đồng bộ", "de": "Konto und Sync-Status"],
        "profileSub": ["en": "Name, language, kid mode", "vi": "Tên, ngôn ngữ, chế độ trẻ em", "de": "Name, Sprache, Kindermodus"],
        "layout": ["en": "Layout", "vi": "Bố cục", "de": "Layout"],
        "contentDiscovery": ["en": "Content & Discovery", "vi": "Nội dung & khám phá", "de": "Inhalte & Entdecken"],
        "contentSub": ["en": "Addons and Cinesense", "vi": "Addon và Cinesense", "de": "Addons und Cinesense"],
        "playback": ["en": "Playback", "vi": "Phát video", "de": "Wiedergabe"],
        "playbackSub": ["en": "Subtitles, stream selection", "vi": "Phụ đề, chọn nguồn", "de": "Untertitel, Streamwahl"],
        "integrations": ["en": "Integrations", "vi": "Tích hợp", "de": "Integrationen"],
        "integrationsSub": ["en": "Connected services", "vi": "Các dịch vụ đã kết nối", "de": "Verbundene Dienste"],
        "tracking": ["en": "Tracking", "vi": "Theo dõi", "de": "Tracking"],
        "trackingSub": ["en": "Trakt and Simkl", "vi": "Trakt và Simkl", "de": "Trakt und Simkl"],
        "trackingNote": ["en": "Linked accounts feed your Cinesense recommendations.", "vi": "Tài khoản liên kết sẽ nuôi gợi ý của Cinesense.", "de": "Verknüpfte Konten speisen deine Cinesense-Empfehlungen."],
        "notificationsSub": ["en": "Test notification", "vi": "Gửi thử thông báo", "de": "Testbenachrichtigung"],
        "advanced": ["en": "Advanced", "vi": "Nâng cao", "de": "Erweitert"],
        "advancedSub": ["en": "Cache, downloads, reset", "vi": "Bộ nhớ đệm, tải xuống, đặt lại", "de": "Cache, Downloads, Zurücksetzen"],
        "about": ["en": "About", "vi": "Giới thiệu", "de": "Info"],
        "localOnly": ["en": "Local only", "vi": "Chỉ trên máy", "de": "Nur lokal"],
        "off": ["en": "Off", "vi": "Tắt", "de": "Aus"],
        "testNotification": ["en": "Send test notification", "vi": "Gửi thông báo thử", "de": "Testbenachrichtigung senden"],
        "testNotificationBody": ["en": "Notifications work.", "vi": "Thông báo hoạt động.", "de": "Benachrichtigungen funktionieren."],
        "clearCache": ["en": "Clear cache", "vi": "Xóa bộ nhớ đệm", "de": "Cache leeren"],
        "resetHomeRows": ["en": "Reset home rows", "vi": "Đặt lại các hàng trang chủ", "de": "Reihen zurücksetzen"],
        "deleteProfile": ["en": "Delete profile", "vi": "Xóa profile", "de": "Profil löschen"],
        "deleteProfileNote": ["en": "Its history, lists and Cinesense link will be removed.", "vi": "Lịch sử, danh sách và link Cinesense của profile sẽ bị xóa.", "de": "Verlauf, Listen und Cinesense-Link werden entfernt."],
        "player": ["en": "Player", "vi": "Trình phát", "de": "Player"],
        "reset": ["en": "Reset", "vi": "Đặt lại", "de": "Zurücksetzen"],
        "downloads": ["en": "Downloads", "vi": "Tải xuống", "de": "Downloads"],
        "notifications": ["en": "Notifications", "vi": "Thông báo", "de": "Mitteilungen"],
        "noNotifications": ["en": "Nothing new", "vi": "Chưa có gì mới", "de": "Nichts Neues"],
        "noStreams": ["en": "No playable streams. Add a stream addon in Profile.", "vi": "Không có luồng phát được. Hãy thêm addon stream trong Profile.", "de": "Keine abspielbaren Streams. Füge ein Stream-Addon im Profil hinzu."],
        "noSource": ["en": "Your addons have no source for this title yet. Try adding another addon.", "vi": "Addon của bạn chưa có nguồn cho phim này. Thử thêm addon khác.", "de": "Deine Addons haben noch keine Quelle für diesen Titel. Versuche es mit einem weiteren Addon."],
        "subtitles": ["en": "Subtitles", "vi": "Phụ đề", "de": "Untertitel"],
        "primarySub": ["en": "Primary subtitle", "vi": "Phụ đề chính", "de": "Haupt-Untertitel"],
        "secondarySub": ["en": "Secondary subtitle", "vi": "Phụ đề phụ", "de": "Zweiter Untertitel"],
        "preferredSubs": ["en": "Preferred subtitle languages", "vi": "Danh sách phụ đề ưu tiên", "de": "Bevorzugte Untertitelsprachen"],
        "none": ["en": "None", "vi": "Không", "de": "Keine"],
        "addons": ["en": "Addons", "vi": "Addon", "de": "Addons"],
        "addAddon": ["en": "Add addon (manifest URL)", "vi": "Thêm addon (link manifest)", "de": "Addon hinzufügen (Manifest-URL)"],
        "add": ["en": "Add", "vi": "Thêm", "de": "Hinzufügen"],
        "linkTrakt": ["en": "Link Trakt", "vi": "Liên kết Trakt", "de": "Trakt verbinden"],
        "linkSimkl": ["en": "Link Simkl", "vi": "Liên kết Simkl", "de": "Simkl verbinden"],
        "cinesenseLinked": ["en": "Cinesense linked", "vi": "Đã liên kết Cinesense", "de": "Cinesense verbunden"],
        "cinesenseMissing": ["en": "Cinesense not linked", "vi": "Chưa liên kết Cinesense", "de": "Cinesense nicht verbunden"],
        "retryLink": ["en": "Link now", "vi": "Liên kết ngay", "de": "Jetzt verbinden"],
        "switchProfile": ["en": "Switch profile", "vi": "Đổi profile", "de": "Profil wechseln"],
        "signOut": ["en": "Sign out", "vi": "Đăng xuất", "de": "Abmelden"],
        "adminSecret": ["en": "Cinesense admin secret", "vi": "Admin secret của Cinesense", "de": "Cinesense Admin-Secret"],
        "save": ["en": "Save", "vi": "Lưu", "de": "Speichern"],
        "cancel": ["en": "Cancel", "vi": "Hủy", "de": "Abbrechen"],
        "create": ["en": "Create", "vi": "Tạo", "de": "Erstellen"],
        "delete": ["en": "Delete", "vi": "Xóa", "de": "Löschen"],
        "episodes": ["en": "Episodes", "vi": "Tập", "de": "Folgen"],
        "season": ["en": "Season", "vi": "Mùa", "de": "Staffel"],
        "searchPlaceholder": ["en": "Movies, series…", "vi": "Phim, series…", "de": "Filme, Serien…"],
        "noResults": ["en": "No results", "vi": "Không có kết quả", "de": "Keine Ergebnisse"],
        "edit": ["en": "Edit", "vi": "Sửa", "de": "Bearbeiten"],
        "done": ["en": "Done", "vi": "Xong", "de": "Fertig"],
        "streams": ["en": "Streams", "vi": "Nguồn phát", "de": "Streams"],
        "download": ["en": "Download", "vi": "Tải xuống", "de": "Herunterladen"],
        "waiting": ["en": "Waiting for authorization…", "vi": "Đang chờ xác nhận…", "de": "Warte auf Bestätigung…"],
        "linked": ["en": "Linked", "vi": "Đã liên kết", "de": "Verbunden"],
        "playerFailed": ["en": "This stream can't be played by the system player.", "vi": "Player hệ thống không phát được luồng này.", "de": "Dieser Stream lässt sich nicht abspielen."],
        "tryAlt": ["en": "Try alternative player", "vi": "Thử player dự phòng", "de": "Alternativen Player versuchen"],
        "empty": ["en": "Nothing here yet", "vi": "Chưa có gì", "de": "Noch nichts da"],
    ]

    static func t(_ key: String, _ lang: String) -> String {
        // one table at a time: a single long ?? chain is too slow to type-check on an Intel Mac
        let tables: [[String: [String: String]]] = [table, extra, extra2, extra3, extra4]
        for x in tables { if let v = x[key]?[lang] { return v } }
        if let v = uiMore[lang]?[key] { return v }
        for x in tables { if let v = x[key]?["en"] { return v } }
        return key
    }
}
