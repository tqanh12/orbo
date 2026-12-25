import SwiftUI

/// The section that was open and its row, kept while another tab is shown.
final class TVSettingsPlace { var sec = 0, row = "" }

// Settings (APP_SPEC 16.5): section column on the left, the open section on the right. Same sections as Android TV.
struct TVSettingsPage: View {
    @EnvironmentObject var tv: TVState
    /// The remote is in here (the rest of the main screen uses `TVNav`; Settings, with its many different rows, uses the normal tvOS focus).
    let active: Bool
    let covered: Bool
    let keep: TVSettingsPlace
    let cine: Bool
    let onLeave: () -> Void
    init(active: Bool, covered: Bool, keep: TVSettingsPlace, cine: Bool, onLeave: @escaping () -> Void) {
        self.active = active; self.covered = covered; self.keep = keep; self.cine = cine; self.onLeave = onLeave
        _sec = State(initialValue: keep.sec); _lastRow = State(initialValue: keep.row)
    }
    @FocusState private var focus: TVFocus?
    @State private var here = ""         // the row that has or last had the focus
    @State private var sec: Int
    @State private var editing: UUID?
    @State private var sub: String?      // an open sub-screen inside the section (QR, picker...)
    @State private var msg: String?
    @State private var lastRow: String        // the row that opened the sub-screen: Back / closing it returns focus there
    @State private var tick = 0          // forces a redraw after UserDefaults-backed switches

    private var names: [String] { [tv.tr("Tài khoản", "Account"), tv.tr("Hồ sơ & ngôn ngữ", "Profile & language"), tv.t("playback"), tv.tr("Phụ đề", "Subtitles"), tv.t("tracking"), tv.t("addons"), "Debrid", tv.tr("Giao diện", "Appearance"), tv.t("about")] }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: cine ? 12 : 4) {
                    Text(tv.t("settings")).font(.system(size: 60, weight: .bold)).padding(.bottom, cine ? 30 : 12)
                    ForEach(Array(names.enumerated()), id: \.offset) { i, n in
                        Button { focus = .item(sec == i ? entry : "c\(i)first") } label: { Text(n).font(.system(size: 36, weight: sec == i ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.8) }
                            .buttonStyle(TVCatStyle(selected: sec == i)).focused($focus, equals: .item("sec\(i)")).accessibilityIdentifier("sec\(i)")
                            .onMoveCommand { d in if d == (cine ? .left : .up), cine || i == 0 { onLeave() } }
                    }
                }
                .frame(width: 440, alignment: .leading).focusSection().defaultFocus($focus, .item("sec\(sec)"), priority: .userInitiated)   // ◀ from any row goes to the OPEN section
                .offset(x: cine ? 232 : 96, y: 26)
                ScrollView(.vertical, showsIndicators: false) { content.padding(.horizontal, 28).padding(.top, 104).padding(.bottom, 80) }
                    .frame(width: cine ? 1128 : 1264, height: cine ? 1080 : 952).focusSection().defaultFocus($focus, .item(entry), priority: .userInitiated)
                    .offset(x: cine ? 712 : 576)
            }
            .frame(width: 1920, height: cine ? 1080 : 952, alignment: .topLeading).clipped().offset(y: cine ? 0 : 128).disabled(editing != nil)   // nothing underneath the profile editor can take focus
            if let e = editing { TVProfileEditor(id: e, onSignOut: nil) { editing = nil; refocus(lastRow.isEmpty ? "sec1" : lastRow) } }
        }
        .onAppear {
            var to: String?
            if let k = tv.keepSettings { sec = 7; lastRow = k; here = k; tv.keepSettings = nil; to = k }
            if active { refocus(to ?? "sec\(sec)") }
        }
        .onChange(of: sec) { _, s in keep.sec = s }.onChange(of: lastRow) { _, r in keep.row = r }
        .onChange(of: covered) { _, on in if on { back = here } }
        .onChange(of: active) { _, on in if on { refocus(back ?? "sec\(sec)"); back = nil } else { focusTask?.cancel(); wanted = nil; focus = nil } }
        .onChange(of: sec) { _, _ in sub = nil; msg = nil; lastRow = "" }
        .onChange(of: focus) { _, f in
            guard case .item(let id)? = f else { return }
            if let w = wanted { if id == w { wanted = nil } else { return } }   // tvOS's own pick while the page comes back must not close the open list
            settle(id)
        }
        .onChange(of: sub) { old, new in
            guard active, !here.hasPrefix("sec") else { return }
            if new != nil { refocus(first) }                                   // a sub-list opens on its first item
            else if old != nil { refocus(entry) }                              // closing it returns to the row that opened it
        }
        .onExitCommand { if sub != nil { sub = nil } else if editing == nil { onLeave() } }
        // no .id(tick): rebuilding the page reset the open section and dropped the focus to the profile cell (Cane 24/12); the state change alone redraws it
    }
    /// The remote rests on `id`.
    private func settle(_ id: String) {
        here = id
        if id.hasPrefix("sec"), let i = Int(id.dropFirst(3)) { if i != sec { sec = i } else if sub != nil { sub = nil } }   // resting on a section opens it
        else if sub == nil, editing == nil { lastRow = id }
    }
    @State private var back: String?
    @State private var focusTask: Task<Void, Never>?
    @State private var wanted: String?   // the row the page is sending the remote to
    /// The row ▶ goes to: where the open section was left, else its first row.
    private var entry: String { sub == nil && lastRow.hasPrefix("c\(sec)") ? lastRow : first }

    /// Sets focus after the rows of the new state exist (setting it in the same update as the state change can be dropped).
    private func refocus(_ id: String) {
        focusTask?.cancel(); wanted = id
        focusTask = Task {
            for i in 0..<10 {
                try? await Task.sleep(nanoseconds: i == 0 ? 60_000_000 : 120_000_000)
                guard !Task.isCancelled, active else { return }
                if i > 0 {
                    if focus == .item(id) { wanted = nil }
                    if wanted == nil, focus != nil, !TVRemoteView.hasFocus { return }   // it arrived
                    if i > 3, case .item(let other)? = focus, !TVRemoteView.hasFocus { wanted = nil; settle(other); return }   // that row is gone: stay where tvOS put it
                    focus = nil; await Task.yield()
                }
                focus = .item(id)
            }
            wanted = nil
        }
    }

    // MARK: building blocks
    private func row(_ id: String, _ title: String, _ value: String = "", _ hint: String? = nil, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 3 * U) {
                HStack(spacing: 30) { Text(title).font(.system(size: 36, weight: .medium)).multilineTextAlignment(.leading); Spacer(); Text(value).font(.system(size: 32)).opacity(0.65).lineLimit(1) }.frame(minHeight: hint == nil ? 68 : 44)
                if let hint { Text(hint).font(.system(size: 28)).opacity(0.55).lineLimit(2) }
            }.padding(.horizontal, 12)
        }.buttonStyle(TVRowStyle()).focused($focus, equals: .item(id)).accessibilityIdentifier(id)
    }
    private func toggle(_ id: String, _ title: String, _ on: Bool, _ hint: String? = nil, _ set: @escaping (Bool) -> Void) -> some View {
        row(id, title, on ? tv.tr("Bật", "On") : tv.tr("Tắt", "Off"), hint) { set(!on); tick += 1 }
    }
    private func note(_ s: String) -> some View { Text(s).font(.system(size: 14 * U)).foregroundColor(.white.opacity(0.6)).padding(.top, 10 * U).padding(.horizontal, 6 * U) }
    private func flag(_ k: String, def: Bool = false) -> Bool { UserDefaults.standard.object(forKey: k) as? Bool ?? def }
    private func setFlag(_ k: String, _ v: Bool) { UserDefaults.standard.set(v, forKey: k); tv.capturePrefs() }
    private func num(_ k: String, _ def: Double) -> Double { UserDefaults.standard.object(forKey: k) as? Double ?? def }
    private func str(_ k: String, _ def: String) -> String { UserDefaults.standard.string(forKey: k) ?? def }
    private func cycleNum(_ k: String, _ vals: [Double], _ def: Double) { let c = num(k, def); let i = vals.firstIndex { abs($0 - c) < 0.001 } ?? -1; UserDefaults.standard.set(vals[(i + 1) % vals.count], forKey: k); tv.capturePrefs(); tick += 1 }
    private func cycleStr(_ k: String, _ vals: [String], _ def: String) { let i = vals.firstIndex(of: str(k, def)) ?? -1; UserDefaults.standard.set(vals[(i + 1) % vals.count], forKey: k); tv.capturePrefs(); tick += 1 }
    private var styleFont: String { switch str("sub_font", "default") { case "rounded": return "Rounded"; case "serif": return "Serif"; case "mono": return "Mono"; default: return tv.tr("Mặc định", "Default") } }
    private func colourName(_ h: String) -> String { switch h { case "FFD60A": return tv.tr("Vàng", "Yellow"); case "64D2FF": return tv.tr("Xanh dương", "Cyan"); case "30D158": return tv.tr("Xanh lá", "Green"); default: return tv.tr("Trắng", "White") } }
    private var first: String { "c\(sec)first" }

    @ViewBuilder private var content: some View {
        if let p = tv.current {
            VStack(alignment: .leading, spacing: 8 * U) {
                switch sec {
                case 0: account(p)
                case 1: profile(p)
                case 2: playback(p)
                case 3: subtitles(p)
                case 4: tracking(p)
                case 5: addons(p)
                case 6: debrid(p)
                case 7: appearance(p)
                default: about
                }
                if let msg { note(msg) }
            }
        }
    }

    // MARK: sections
    @ViewBuilder private func account(_ p: Profile) -> some View {
        row(first, "Email", tv.email ?? "") {}
        row("c0b", tv.tr("Đổi hồ sơ", "Switch profile"), p.name) { tv.switchProfile() }
        row("c0c", tv.tr("Đồng bộ lại từ tài khoản", "Sync from account now")) { Task { await tv.loadProfiles(); tv.phase = .home; await tv.pullTrackers(); msg = "✓" } }
        row("c0d", tv.t("signOut")) { Task { await tv.signOut() } }
        note(tv.tr("Hồ sơ, danh sách, lịch sử, add-on và key được đồng bộ với điện thoại qua tài khoản Orbo.", "Profiles, lists, history, add-ons and keys sync with your phone through your Orbo account."))
    }

    @ViewBuilder private func appearance(_ p: Profile) -> some View {
        // the same two cards as the first-launch "Choose your TV layout" screen, the one in use marked (◀▶ move, OK picks)
        TVUIPicker(focus: $focus, ids: (TVFocus.item(first), TVFocus.item("c7b")), current: tv.ui, names: (first, "c7b")) { m in if m != tv.ui { tv.keepSettings = m == "cine" ? first : "c7b"; tv.setUI(m) } }
        note(tv.tr("Đổi giao diện sẽ áp dụng ngay.", "The new layout applies right away."))
        toggle("c7imdb", tv.tr("Hiện điểm IMDb", "Show IMDb rating"), flag("rate_imdb", def: true), tv.tr("Theo hồ sơ này, đồng bộ với điện thoại", "Belongs to this profile, synced with your phone")) { setFlag("rate_imdb", $0) }
    }

    @ViewBuilder private func profile(_ p: Profile) -> some View {
        if sub == "__hidden" {
            Text(tv.t("hiddenTitles")).font(.system(size: 52, weight: .bold)).padding(.bottom, 12)
            if p.hidden.isEmpty { row(first, tv.t("noHidden")) { sub = nil } }
            ForEach(Array(p.hidden.enumerated()), id: \.element.id) { i, x in
                row(i == 0 ? first : "c1h\(i)", x.name, tv.t("unhide")) { tv.edit(p.id) { $0.hidden.removeAll { $0.id == x.id } }; refocus(i == 0 || i == p.hidden.count - 1 ? first : "c1h\(i)") }
            }
        } else if sub == "__hist" {
            Text(tv.tr("Lịch sử xem", "Watch history")).font(.system(size: 52, weight: .bold)).padding(.bottom, 12)
            if p.history.isEmpty { row(first, tv.t("empty")) { sub = nil } }
            ForEach(Array(p.history.sorted { $0.watchedAt > $1.watchedAt }.prefix(100).enumerated()), id: \.element.videoID) { i, x in
                let e = x.videoID.split(separator: ":")
                row(i == 0 ? first : "c1w\(i)", x.name + (e.count >= 3 ? " · S\(e[e.count - 2]) E\(e[e.count - 1])" : ""), x.completed ? "✓" : "\(Int((x.progress * 100).rounded()))%") { tv.open(Meta(id: x.imdb, type: x.type, name: x.name, poster: x.poster)) }
            }
        } else if sub == "__ui" {
            Text(tv.t("language")).font(.system(size: 24 * U, weight: .bold)).padding(.bottom, 6 * U)
            ForEach(Array(Langs.all.enumerated()), id: \.element.code) { i, l in
                row(i == 0 ? first : "c1l\(i)", l.name, l.code == p.language ? "✓" : "") { tv.changeLanguage(p.id, to: l.code); sub = nil }
            }
        } else {
            row(first, tv.tr("Sửa hồ sơ", "Edit profile"), p.name + (p.kid ? "  ·  " + tv.t("kidProfile") : ""), tv.tr("Tên, ảnh đại diện, ngôn ngữ, mã PIN, trẻ em, xoá", "Name, avatar, language, PIN, kids, delete")) { editing = p.id }
            row("c1b", tv.t("language"), Langs.name(p.language), tv.tr("Ngôn ngữ giao diện của hồ sơ này, đồng bộ với điện thoại", "UI language of this profile, synced with your phone")) { sub = "__ui" }
            row("c1h", tv.t("hiddenTitles"), "\(p.hidden.count)") { sub = "__hidden" }
            row("c1c", tv.tr("Lịch sử xem", "Watch history"), "\(p.history.count)") { sub = "__hist" }
            toggle("c1d", tv.tr("Chỉ hiện phim đã ra", "Released titles only"), p.onlyReleased) { v in
                tv.edit(p.id) { $0.onlyReleased = v }
                if let t = p.cinesenseToken { Task { await Cinesense.saveFlags(token: t, releasedOnly: v, streamableOnly: false); TVMemo.reset(); tv.reloadTick += 1 } }
            }
            note(tv.tr("Hàng trang chủ và nguồn tìm kiếm: chỉnh trên điện thoại.", "Home rows and search sources: edit them on your phone."))
        }
    }

    @ViewBuilder private func playback(_ p: Profile) -> some View {
        let sp = p.stream
        toggle(first, tv.tr("Tự chọn nguồn chất lượng cao nhất", "Pick the best quality source"), sp.mode != "manual", tv.tr("Tắt: bấm Phát sẽ mở danh sách nguồn để chọn", "Off: Play opens the source list")) { on in tv.edit(p.id) { $0.stream.mode = on ? "highest" : "manual" } }
        toggle("c2b", tv.tr("Chỉ link debrid", "Only debrid links"), sp.onlyDebrid) { on in tv.edit(p.id) { $0.stream.onlyDebrid = on }; Debrid.onlyDebrid = on; Task { await StreamMemo.shared.clear() } }
        toggle("c2c", tv.tr("Dùng lại link lần trước", "Reuse last link"), sp.reuseLast) { on in tv.edit(p.id) { $0.stream.reuseLast = on } }
        toggle("c2d", tv.tr("Phát trailer khi chọn poster", "Play trailers on focus"), TVTrailers.on, tv.tr("Tắt: không phát trailer ở đâu cả", "Off: no trailers anywhere")) { on in UserDefaults.standard.set(on, forKey: "tvTrailers"); if !on { TVTrailers.shared.stop() } }
        toggle("c2e", tv.tr("Tự phát tập tiếp theo", "Autoplay next episode"), flag("autoNext")) { setFlag("autoNext", $0) }
        toggle("c2f", tv.tr("Tự bỏ qua intro", "Auto skip intro"), flag("autoSkipIntro")) { setFlag("autoSkipIntro", $0) }
        note(tv.tr("Âm thanh đa kênh 5.1/7.1 và khớp tốc độ khung hình luôn bật tự động (MP4/HLS: Dolby Digital/Digital Plus/Atmos do Apple TV gửi theo Cài đặt hệ thống). Trong lúc xem: OK = dừng/tiếp, ◀ ▶ = lùi/tới 10 giây, ▲ = hiện nút (âm thanh, phụ đề, tốc độ).", "While playing: OK = pause/resume, ◀ ▶ = back/forward 10 s, ▲ = buttons (audio, subtitles, speed)."))
    }

    @ViewBuilder private func subtitles(_ p: Profile) -> some View {
        let list = p.preferredSubs
        if sub == "__style" {
            Text(tv.tr("Kiểu chữ phụ đề", "Subtitle style")).font(.system(size: 24 * U, weight: .bold)).padding(.bottom, 6 * U)
            row(first, tv.tr("Cỡ chữ", "Size"), "\(Int(num("subSize", 20)))", tv.tr("OK: 12 → 16 → 20 → 24 → 28 → 32 → 40", "OK cycles 12 → 16 → 20 → 24 → 28 → 32 → 40")) { cycleNum("subSize", [12, 16, 20, 24, 28, 32, 40], 20) }
            row("c3s2", tv.tr("Phông chữ", "Font"), styleFont) { cycleStr("sub_font", ["default", "rounded", "serif", "mono"], "default") }
            row("c3s3", tv.tr("Màu chữ", "Text colour"), colourName(str("sub_color", "FFFFFF"))) { cycleStr("sub_color", ["FFFFFF", "FFD60A", "64D2FF", "30D158"], "FFFFFF") }
            toggle("c3s4", tv.tr("In đậm", "Bold"), flag("sub_bold")) { setFlag("sub_bold", $0) }
            toggle("c3s5", tv.tr("Viền chữ", "Outline"), flag("sub_outline", def: true)) { setFlag("sub_outline", $0) }
            toggle("c3s6", tv.tr("Bóng đổ", "Shadow"), flag("sub_shadow", def: true)) { setFlag("sub_shadow", $0) }
            row("c3s7", tv.tr("Độ mờ nền", "Background opacity"), "\(Int(num("sub_bgOp", 0) * 100))%") { cycleNum("sub_bgOp", [0, 0.4, 0.7, 1], 0) }
            row("c3s8", tv.tr("Vị trí (từ đáy)", "Position (from bottom)"), "\(Int(num("subPos", 0.05) * 100))%") { cycleNum("subPos", [0.05, 0.1, 0.15, 0.2, 0.3], 0.05) }
            note(tv.tr("Áp dụng cho phụ đề chữ lúc xem. Phụ đề dạng hình (PGS) giữ kiểu gốc.", "Applies to text subtitles while playing. Picture subtitles (PGS) keep their own look."))
        } else if sub == "__add" {
            Text(tv.tr("Chọn ngôn ngữ", "Pick a language")).font(.system(size: 24 * U, weight: .bold)).padding(.bottom, 6 * U)
            ForEach(Array((Langs.all.map { $0.code } + ["unknown"]).filter { !list.contains($0) }.enumerated()), id: \.element) { i, c in
                row(i == 0 ? first : "c3p\(i)", c == "unknown" ? tv.tr("Không rõ", "Unknown") : Langs.name(c)) { saveSubs(list + [c]); sub = nil }
            }
        } else if let c = sub {
            let i = list.firstIndex(of: c) ?? -1
            Text(c == "unknown" ? tv.tr("Không rõ", "Unknown") : Langs.name(c)).font(.system(size: 24 * U, weight: .bold)).padding(.bottom, 6 * U)
            if i > 0 { row(first, tv.tr("Đưa lên đầu", "Move to the top")) { saveSubs([c] + list.filter { $0 != c }); sub = nil } }
            if i > 0 { row("c3up", tv.tr("Lên một bậc", "Move up one")) { var l = list; l.insert(l.remove(at: i), at: i - 1); saveSubs(l); sub = nil } }
            if i >= 0, i < list.count - 1 { row(i > 0 ? "c3dn" : first, tv.tr("Xuống một bậc", "Move down one")) { var l = list; l.insert(l.remove(at: i), at: i + 1); saveSubs(l); sub = nil } }
            row("c3rm", tv.tr("Xoá khỏi danh sách", "Remove from the list")) { saveSubs(list.filter { $0 != c }); sub = nil }
        } else {
            Text(tv.tr("Ngôn ngữ phụ đề ưu tiên (trên cùng = cao nhất)", "Preferred subtitle languages (top = highest)")).font(.system(size: 15 * U)).opacity(0.7).padding(.horizontal, 6 * U)
            if list.isEmpty { note(tv.tr("Chưa chọn ngôn ngữ nào: trình phát hiện mọi ngôn ngữ.", "No language picked: the player lists every language.")) }
            ForEach(Array(list.enumerated()), id: \.element) { i, c in
                row(i == 0 ? first : "c3l\(i)", "\(i + 1).  " + (c == "unknown" ? tv.tr("Không rõ", "Unknown") : Langs.name(c)), "", tv.tr("OK: sắp xếp / xoá", "OK: reorder / remove")) { sub = c }
            }
            row(list.isEmpty ? first : "c3add", "+ " + tv.tr("Thêm ngôn ngữ", "Add a language")) { sub = "__add" }
            toggle("c3a", tv.tr("Chỉ hiện ngôn ngữ ưu tiên", "Only preferred languages"), p.onlyPreferredSubs) { on in tv.edit(p.id) { $0.onlyPreferredSubs = on } }
            toggle("c3b", tv.tr("Tự chọn phụ đề", "Auto-pick subtitles"), p.autoSubs) { on in tv.edit(p.id) { $0.autoSubs = on } }
            toggle("c3c", tv.tr("Ưu tiên phụ đề kèm nguồn", "Prefer subtitles from the stream"), p.preferLooseSubs) { on in tv.edit(p.id) { $0.preferLooseSubs = on } }
            toggle("c3f", tv.tr("Phụ đề forced", "Forced subtitles"), flag("sub_forced"), tv.tr("Khi tiếng trùng ngôn ngữ phụ đề: chỉ dùng track forced, không có thì tắt.", "When audio matches the subtitle language: forced track only, else off.")) { on in setFlag("sub_forced", on) }
            row("c3style", tv.tr("Kiểu chữ phụ đề", "Subtitle style"), tv.tr("Cỡ \(Int(num("subSize", 20))), màu, nền, vị trí", "Size \(Int(num("subSize", 20))), colour, background, position")) { sub = "__style" }
            note(tv.tr("Các lựa chọn này thuộc hồ sơ, đồng bộ với điện thoại.", "These belong to the profile and sync with your phone."))
        }
    }
    private func saveSubs(_ l: [String]) { tv.mutateCurrent { $0.preferredSubs = l; $0.primarySub = l.first ?? ""; $0.secondarySub = l.count > 1 ? l[1] : nil } }

    @ViewBuilder private func tracking(_ p: Profile) -> some View {
        let nm = ["trakt": "Trakt", "simkl": "Simkl", "mdblist": "MDBList", "wetrakr": "WeTrakr"]
        if let svc = sub { TVTrackerLink(svc: svc, name: nm[svc] ?? svc, profile: p) { sub = nil } }
        else {
            ForEach(Array(Trackers.services.enumerated()), id: \.element) { i, svc in
                let linked = Trackers.isLinked(svc, p.id)
                row(i == 0 ? first : "c4\(svc)", nm[svc] ?? svc, linked ? (Trackers.username(svc, p.id) ?? "✓") : tv.tr("Kết nối", "Connect"),
                    linked ? (Trackers.needsReauth(svc, p.id) ? tv.tr("Cần đăng nhập lại", "Sign in again") : tv.tr("OK để ngắt kết nối", "OK to disconnect")) : nil) {
                    if linked { Trackers.disconnect(svc, p.id); tick += 1 } else { sub = svc }
                }
            }
            note(tv.tr("Kết nối bằng mã QR: quét bằng điện thoại, đăng nhập dịch vụ ở đó. Dịch vụ đã nối trên điện thoại cũng tự có trên TV (cùng hồ sơ).", "Connect with a QR code: scan with your phone and sign in there. Services linked on your phone show up here too (same profile)."))
        }
    }

    @ViewBuilder private func addons(_ p: Profile) -> some View {
        if sub == "add" {
            Text(tv.tr("Thêm add-on", "Add an add-on")).font(.system(size: 24 * U, weight: .bold))
            Text(tv.tr("Quét mã, dán link manifest trên điện thoại.", "Scan and paste the manifest link on your phone.")).font(.system(size: 15 * U)).opacity(0.7)
            TVPairQR(kind: "addon", meta: ["profile": p.name]) { r in
                if let u = r["url"] as? String, (try? await tv.addAddon(url: u)) != nil { await tv.refreshAddons(); TVMemo.reset(); tv.reloadTick += 1; msg = "✓"; sub = nil } else { msg = tv.tr("Không đọc được add-on này", "Couldn't load this add-on") }
            }
        } else {
            row(first, "+ " + tv.tr("Thêm add-on (QR)", "Add add-on (QR)")) { msg = nil; sub = "add" }
            ForEach(Array(p.addons.enumerated()), id: \.element.base) { i, a in
                row("c5\(i)", a.name, a.disabled == true ? tv.tr("Tắt", "Off") : tv.tr("Bật", "On"), a.base.hasPrefix(Cinesense.base) ? tv.tr("Add-on cá nhân của hồ sơ", "This profile's personal add-on") : String(a.base.replacingOccurrences(of: "https://", with: "").prefix(60))) {
                    tv.edit(p.id) { pr in pr.addons = pr.addons.map { var x = $0; if x.base == a.base { x.disabled = !(x.disabled ?? false) }; return x } }
                    Task { await tv.refreshAddons(); TVMemo.reset(); tv.reloadTick += 1 }
                }
            }
            note(tv.tr("Xoá và sắp xếp add-on: làm trên điện thoại.", "Remove and reorder add-ons on your phone."))
        }
    }

    @ViewBuilder private func debrid(_ p: Profile) -> some View {
        if let svc = sub {
            let name = Debrid.services.first { $0.id == svc }?.name ?? svc
            Text(name).font(.system(size: 24 * U, weight: .bold))
            Text(tv.tr("Quét mã, dán API key trên điện thoại.", "Scan and paste the API key on your phone.")).font(.system(size: 15 * U)).opacity(0.7)
            TVPairQR(kind: "debrid", meta: ["service": svc, "profile": p.name]) { r in
                let s = (r["service"] as? String) ?? svc; let k = ((r["key"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if let who = await Debrid.test(service: s, key: k) { tv.setDebridKey(s, k); msg = "✓ \(who)"; sub = nil } else { msg = tv.tr("Key không hợp lệ, thử lại", "Invalid key, try again") }
            }
        } else {
            ForEach(Array(Debrid.services.enumerated()), id: \.element.id) { i, s in
                let k = p.debridKeys[s.id]
                row(i == 0 ? first : "c6\(s.id)", s.name, k != nil ? "✓" : tv.tr("Thêm key", "Add key"), k != nil ? tv.tr("OK để xoá key", "OK to remove the key") : nil) {
                    if k != nil { tv.setDebridKey(s.id, ""); tick += 1 } else { msg = nil; sub = s.id }
                }
            }
            note(tv.tr("Key theo từng hồ sơ và đồng bộ với điện thoại.", "Keys belong to the profile and sync with your phone."))
        }
    }

    @ViewBuilder private var about: some View {
        row(first, "Orbo tvOS", Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") {}
        row("c7b", tv.tr("Giao diện", "Interface"), tv.ui == "cine" ? "Orbo Spotlight" : "Orbo Cinema") {}
        note(tv.tr("Bản cập nhật: github.com/tqanh12/orbo/releases (tag latest-tv).", "Updates: github.com/tqanh12/orbo/releases (tag latest-tv)."))
    }
}

/// Section names: plain text, white plate under the remote.
struct TVCatStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, selected: selected) }
    struct Body<L: View>: View {
        let label: L; let selected: Bool
        @Environment(\.isFocused) private var f
        var body: some View {
            label.foregroundColor(f ? .black : .white.opacity(selected ? 1 : 0.6)).padding(.horizontal, 28).padding(.vertical, 18).frame(width: 440, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(f ? 1 : 0))).scaleEffect(f ? 1.02 : 1).animation(.easeOut(duration: 0.1), value: f)
        }
    }
}

/// Connect Trakt / MDBList by QR (answer typed on the phone) or Simkl / WeTrakr by device code. Imports the history once, like Android.
struct TVTrackerLink: View {
    @EnvironmentObject var tv: TVState
    let svc: String
    let name: String
    let profile: Profile
    let done: () -> Void
    @State private var cid: String?
    @State private var status: String?
    @State private var pin: Trackers.SimklPin?
    @State private var img: UIImage?
    var body: some View {
        VStack(alignment: .leading, spacing: 14 * U) {
            Text(tv.tr("Kết nối \(name)", "Connect \(name)")).font(.system(size: 24 * U, weight: .bold))
            switch svc {
            case "simkl", "wetrakr":
                Text(tv.tr("Quét mã hoặc mở link rồi nhập mã. TV tự nhận khi \(name) xác nhận.", "Scan or open the link and enter the code. The TV continues once \(name) confirms.")).font(.system(size: 15 * U)).opacity(0.7)
                if let pin { HStack(spacing: 20 * U) {
                    if let img { Image(uiImage: img).interpolation(.none).resizable().frame(width: 220 * U, height: 220 * U).background(Color.white).cornerRadius(12 * U) }
                    VStack(alignment: .leading, spacing: 6 * U) { Text(pin.url.absoluteString).font(.system(size: 14 * U)).opacity(0.7); Text(pin.userCode).font(.system(size: 34 * U, weight: .bold, design: .monospaced)) }
                } }
            case "trakt":
                Text(tv.tr("Quét mã, đăng nhập Trakt trên điện thoại. TV tự nhận kết nối.", "Scan, sign in to Trakt on your phone. The TV picks it up by itself.")).font(.system(size: 15 * U)).opacity(0.7)
                if let c = cid { TVPairQR(kind: "trakt", meta: ["service": c, "profile": profile.name]) { r in
                    if let a = r["access"] as? String {
                        let rf = (r["refresh"] as? String).flatMap { $0.isEmpty || $0 == "null" ? nil : $0 }; let u = (r["user"] as? String).flatMap { $0.isEmpty || $0 == "null" ? nil : $0 }
                        Trackers.install("trakt", profile.id, access: a, refresh: rf, user: u); await finish()
                    }
                } }
            default:
                Text(tv.tr("Quét mã, dán API key MDBList trên điện thoại.", "Scan and paste your MDBList API key on the phone.")).font(.system(size: 15 * U)).opacity(0.7)
                TVPairQR(kind: "mdblist", meta: ["profile": profile.name]) { r in
                    if let k = r["key"] as? String { do { try await Trackers.connectMDB(profile, key: k); await finish() } catch { status = (error as? TrackerError)?.message ?? "?" } }
                }
            }
            if let status { Text(status).font(.system(size: 15 * U)).opacity(0.85) }
        }
        .task {
            if svc == "trakt" { cid = await Trackers.clientID("trakt", profile: profile); if cid == nil { status = "Trakt client ID?" } }
            if svc == "simkl" || svc == "wetrakr" { await device() }
        }
    }
    private func device() async {
        do {
            let p = svc == "simkl" ? try await Trackers.simklStart(profile) : try await Trackers.wetrakrStart(profile)
            pin = p; img = tvQR(p.url.absoluteString)
            let until = Date().addingTimeInterval(14 * 60)
            while Date() < until, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(max(3, p.interval)) * 1_000_000_000)
                let ok = svc == "simkl" ? try await Trackers.simklCheck(profile, p) : try await Trackers.wetrakrCheck(profile, p)
                if ok { await finish(); return }
            }
            status = tv.tr("Mã hết hạn, mở lại để lấy mã mới.", "Code expired, reopen for a new one.")
        } catch { status = (error as? TrackerError)?.message ?? error.localizedDescription }
    }
    private func finish() async {
        status = tv.tr("Đã kết nối, đang nhập lịch sử…", "Linked, importing history…")
        _ = try? await Trackers.importOnce(svc, profile)
        await tv.pullTrackers()
        done()
    }
}
