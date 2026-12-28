import SwiftUI

// Edit a profile on the TV (APP_SPEC 16.3): name, avatar, language, PIN, kids + age limit, delete; also from Settings.
struct TVProfileEditor: View {
    @EnvironmentObject var tv: TVState
    let id: UUID
    let onSignOut: (() -> Void)?
    let onDone: () -> Void
    @State private var sub: String?          // name | avatar | lang | pin.old | pin.new | pin.again
    @State private var from = "name"         // the row that opened it
    @State private var after = ""            // what the right PIN allows: pin | rmpin | kid | age | del
    @State private var newPin = ""
    @State private var wrong = false
    @State private var confirmDelete = false
    @State private var name = ""
    @State private var code = ""
    private enum F: Hashable { case item(String), avatar(Int), lang(String), key(String), name }
    @FocusState private var focus: F?
    private var p: Profile? { tv.profiles.first { $0.id == id } }
    private var avatarNow: Int { let a = p?.avatar ?? Mascot.photoBase, n = a < Mascot.photoBase ? a + Mascot.photoBase : a, all = Mascot.groups(email: tv.email, lang: "en").flatMap(\.items); return all.contains(n) ? n : all.first ?? n }   // the old numbers 0-11 show the pictures 12-23

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let p {
                HStack(alignment: .top, spacing: 50 * U) {
                    VStack(spacing: 14 * U) {
                        TVMascot(index: p.avatar, size: 130 * U)
                        Text(p.name).font(.system(size: 24 * U, weight: .bold)).lineLimit(1)
                        Text(tv.tr("Sửa hồ sơ", "Edit profile")).font(.system(size: 15 * U)).opacity(0.6)
                    }.frame(width: 220 * U)
                    content(p).frame(maxWidth: 560 * U, alignment: .leading).focusSection()
                    Spacer()
                }.padding(.horizontal, 70 * U).padding(.vertical, 40 * U)
            }
        }
        .onExitCommand { if sub != nil { sub = nil } else { onDone() } }
        .onAppear { tvFocus($focus, .item("name")) }
        .onChange(of: focus) { _, f in if let f, f != .item("del") { confirmDelete = false } }   // leaving the row takes the first OK back
        .onChange(of: sub) { old, s in
            switch s {
            case "name": name = p?.name ?? ""; tvFocus($focus, .name)
            case "avatar": tvFocus($focus, .avatar(avatarNow))   // on the one in use
            case "lang": tvFocus($focus, .lang(p?.language ?? Langs.all.first?.code ?? "en"))
            case "pin.old", "pin.new", "pin.again": code = ""; wrong = false; tvFocus($focus, .key("1"))
            default: tvFocus($focus, .item(from == "rmpin" ? "pin" : from))   // back from a sub-screen: the row that opened it
            }
        }
    }

    @ViewBuilder private func content(_ p: Profile) -> some View {
        switch sub {
        case "name":
            VStack(spacing: 14 * U) {
                TextField(tv.tr("Tên", "Name"), text: $name).focused($focus, equals: .name).onSubmit { save() }
                Button(tv.tr("Lưu", "Save")) { save() }.buttonStyle(TVRowStyle())
            }
        case "avatar":
            ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 96 * U), spacing: 16 * U)], spacing: 16 * U) {
                ForEach(Mascot.groups(email: tv.email, lang: p.language)) { g in
                    Section {
                        ForEach(g.items, id: \.self) { a in
                            Button { tv.edit(id) { $0.avatar = a }; sub = nil } label: { TVMascot(index: a, size: 96 * U) }.buttonStyle(TVTileStyle(radius: 19 * U)).focused($focus, equals: .avatar(a)).accessibilityIdentifier("avatar.\(a)")
                        }
                    } header: {
                        if let t = g.title { Text(t).font(.system(size: 22 * U, weight: .semibold)).foregroundColor(.white).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                }
            }.padding(10 * U) }
        case "lang":
            ScrollView { VStack(spacing: 8 * U) {
                ForEach(Langs.all) { l in
                    Button { tv.changeLanguage(id, to: l.code); sub = nil } label: { HStack { Text(l.name); Spacer(); if p.language == l.code { Image(systemName: "checkmark") } } }.buttonStyle(TVRowStyle()).focused($focus, equals: .lang(l.code)).accessibilityIdentifier("lang.\(l.code)")
                }
            } }
        case "pin.old", "pin.new", "pin.again":
            VStack(spacing: 14 * U) {
                Text(tv.t(wrong ? "wrongPin" : sub == "pin.old" ? "enterOldPin" : sub == "pin.again" ? "confirmPin" : "enterNewPin")).font(.system(size: 22 * U)).foregroundColor(wrong ? Color(red: 1, green: 0.54, blue: 0.48) : .white)
                HStack(spacing: 14 * U) { ForEach(0..<4, id: \.self) { i in Circle().fill(i < code.count ? Color.white : Color.white.opacity(0.2)).frame(width: 18 * U, height: 18 * U) } }
                ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["", "0", "⌫"]], id: \.self) { row in
                    HStack(spacing: 10 * U) { ForEach(row, id: \.self) { k in
                        if k.isEmpty { Color.clear.frame(width: 60 * U, height: 60 * U) } else {
                            Button { press(k) } label: { Text(k).font(.system(size: 22 * U, weight: .semibold)).frame(width: 60 * U, height: 60 * U) }.buttonStyle(TVTileStyle(radius: 30 * U)).focused($focus, equals: .key(k)).accessibilityIdentifier("key.\(k)")
                        }
                    } }
                }
            }
        default:
            ScrollView { VStack(spacing: 8 * U) {
                row("name", tv.tr("Tên", "Name"), p.name) { sub = "name" }
                row("avatar", tv.tr("Ảnh đại diện", "Avatar"), "") { sub = "avatar" }
                row("lang", tv.t("language"), Langs.name(p.language)) { sub = "lang" }
                row("pin", tv.t(p.pin == nil ? "setPin" : "changePin"), "") { guarded("pin") }
                if p.pin != nil { row("rmpin", tv.t("removePin"), "••••") { guarded("rmpin") } }
                row("kid", tv.t("kidProfile"), p.kid ? tv.tr("Bật", "On") : tv.tr("Tắt", "Off")) { guarded("kid") }
                if p.kid { row("age", tv.tr("Giới hạn tuổi", "Age limit"), "\(p.kidMaxAge)+") { guarded("age") } }
                if tv.profiles.count > 1 { row("del", confirmDelete ? tv.tr("Bấm OK lần nữa để xoá vĩnh viễn", "Press OK again to delete for good") : tv.t("deleteProfile"), "") {
                    if !confirmDelete { confirmDelete = true } else { guarded("del") } } }
                if let onSignOut { row("out", tv.t("signOut"), tv.email ?? "") { onSignOut() } }
                Text(tv.tr("Phụ đề, hàng Home, nguồn tìm kiếm: chỉnh trên điện thoại.", "Subtitles, home rows, search sources: edit on your phone.")).font(.system(size: 14 * U)).opacity(0.6).padding(.top, 8 * U)
            } }
        }
    }
    private func row(_ k: String, _ title: String, _ value: String, _ act: @escaping () -> Void) -> some View {
        Button { from = k; act() } label: { HStack { Text(title).font(.system(size: 19 * U, weight: .semibold)); Spacer(); Text(value).font(.system(size: 17 * U)).opacity(0.7) } }.buttonStyle(TVRowStyle()).focused($focus, equals: .item(k)).accessibilityIdentifier("edit.\(k)")
    }
    private func save() { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { tv.edit(id) { $0.name = n } }; sub = nil }
    /// A profile with a PIN asks for it before its PIN, its kids settings or the profile itself change (like Samsung / LG).
    private func guarded(_ what: String) { after = what; if p?.pin != nil { sub = "pin.old" } else { allowed() } }
    private func allowed() {
        switch after {
        case "pin": sub = "pin.new"; return
        case "rmpin": tv.edit(id) { $0.pin = nil }
        case "kid": tv.edit(id) { $0.kid.toggle() }; tv.saveAge(id); tv.reloadTick += 1
        case "age":
            let n = p?.kidMaxAge == 7 ? 12 : (p?.kidMaxAge == 12 ? 16 : 7)
            tv.edit(id) { $0.kidMaxAge = n }; tv.saveAge(id); tv.reloadTick += 1
        case "del": tv.deleteProfile(id); onDone(); return
        default: break
        }
        sub = nil
    }
    private func press(_ k: String) {
        if k == "⌫" { code = String(code.dropLast()); return }
        guard code.count < 4 else { return }
        code += k; wrong = false
        guard code.count == 4 else { return }
        let c = code
        switch sub {
        case "pin.old": if c == p?.pin { allowed() } else { code = ""; wrong = true }
        case "pin.new": newPin = c; sub = "pin.again"
        default: if c == newPin { tv.edit(id) { $0.pin = c }; sub = nil } else { code = ""; wrong = true }
        }
    }
}

struct TVNewProfile: View {
    @EnvironmentObject var tv: TVState
    let onDone: (_ made: Bool) -> Void
    @State private var name = ""
    @State private var busy = false
    private enum F: Hashable { case name, create }
    @FocusState private var focus: F?
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16 * U) {
                Text(tv.tr("Hồ sơ mới", "New profile")).font(.system(size: 30 * U, weight: .bold))
                TextField(tv.tr("Tên", "Name"), text: $name).focused($focus, equals: .name).onSubmit { go() }.accessibilityIdentifier("new.name")
                Text(tv.tr("Add-on được chép từ hồ sơ đầu tiên. Avatar, PIN, trẻ em: chỉnh sau.", "Add-ons are copied from the first profile. Avatar, PIN, kids: edit later.")).font(.system(size: 14 * U)).opacity(0.6)
                Button(busy ? "…" : tv.tr("Tạo", "Create")) { go() }.focused($focus, equals: .create).accessibilityIdentifier("new.create")
            }.frame(width: 460 * U)
        }
        .onAppear { tvFocus($focus, .name) }
        .onExitCommand { onDone(false) }
    }
    private func go() {
        guard !busy, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let n = tv.profiles.count; busy = true
        Task { await tv.createProfile(name: name.trimmingCharacters(in: .whitespaces)); busy = false; onDone(tv.profiles.count > n) }
    }
}
