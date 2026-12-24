import SwiftUI

// Edit a profile on the TV (APP_SPEC 16.3): name, avatar, language, PIN, kids + age limit, delete; also from Settings.
struct TVProfileEditor: View {
    @EnvironmentObject var tv: TVState
    let id: UUID
    let onSignOut: (() -> Void)?
    let onDone: () -> Void
    @State private var sub: String?          // name | avatar | lang | pin
    @State private var confirmDelete = false
    @State private var name = ""
    @State private var code = ""
    private enum F: Hashable { case item(String), avatar(Int), lang(String), key(String), name }
    @FocusState private var focus: F?
    private var p: Profile? { tv.profiles.first { $0.id == id } }

    var body: some View {
        ZStack {
            Color.black.opacity(0.95).ignoresSafeArea()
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
        .onExitCommand { if sub != nil { sub = nil; focus = nil } else { onDone() } }
        .onAppear { focus = .item("name") }
        .onChange(of: sub) { old, s in
            switch s {
            case "name": name = p?.name ?? ""; focus = .name
            case "avatar": focus = .avatar(Mascot.picker(email: tv.email).first ?? 0)
            case "lang": focus = .lang(Langs.all.first?.code ?? "en")
            case "pin": code = ""; focus = .key("1")
            default: focus = .item(old ?? "name")   // back from a sub-screen: the row that opened it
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
                ForEach(Mascot.picker(email: tv.email), id: \.self) { a in
                    Button { tv.edit(id) { $0.avatar = a }; sub = nil } label: { TVMascot(index: a, size: 96 * U) }.buttonStyle(TVTileStyle(radius: 19 * U)).focused($focus, equals: .avatar(a))
                }
            }.padding(10 * U) }
        case "lang":
            ScrollView { VStack(spacing: 8 * U) {
                ForEach(Langs.all) { l in
                    Button { tv.changeLanguage(id, to: l.code); sub = nil } label: { HStack { Text(l.name); Spacer(); if p.language == l.code { Image(systemName: "checkmark") } } }.buttonStyle(TVRowStyle()).focused($focus, equals: .lang(l.code))
                }
            } }
        case "pin":
            VStack(spacing: 14 * U) {
                Text(tv.tr("Nhập PIN mới (4 số)", "Enter a new 4-digit PIN")).font(.system(size: 22 * U))
                HStack(spacing: 14 * U) { ForEach(0..<4, id: \.self) { i in Circle().fill(i < code.count ? Color.white : Color.white.opacity(0.2)).frame(width: 18 * U, height: 18 * U) } }
                ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["", "0", "⌫"]], id: \.self) { row in
                    HStack(spacing: 10 * U) { ForEach(row, id: \.self) { k in
                        if k.isEmpty { Color.clear.frame(width: 60 * U, height: 60 * U) } else {
                            Button { press(k) } label: { Text(k).font(.system(size: 22 * U, weight: .semibold)).frame(width: 60 * U, height: 60 * U) }.buttonStyle(TVTileStyle(radius: 30 * U)).focused($focus, equals: .key(k))
                        }
                    } }
                }
            }
        default:
            ScrollView { VStack(spacing: 8 * U) {
                row("name", tv.tr("Tên", "Name"), p.name) { sub = "name" }
                row("avatar", tv.tr("Ảnh đại diện", "Avatar"), "") { sub = "avatar" }
                row("lang", tv.t("language"), Langs.name(p.language)) { sub = "lang" }
                if p.pin == nil { row("pin", tv.tr("Đặt PIN", "Set a PIN"), "") { sub = "pin" } } else { row("pin", tv.tr("Xoá PIN", "Remove PIN"), "••••") { tv.edit(id) { $0.pin = nil } } }
                row("kid", tv.tr("Hồ sơ trẻ em", "Kids profile"), p.kid ? tv.tr("Bật", "On") : tv.tr("Tắt", "Off")) { tv.edit(id) { $0.kid.toggle() }; tv.saveAge(id); tv.reloadTick += 1 }
                if p.kid { row("age", tv.tr("Giới hạn tuổi", "Age limit"), "\(p.kidMaxAge)+") {
                    let n = p.kidMaxAge == 7 ? 12 : (p.kidMaxAge == 12 ? 16 : 7); tv.edit(id) { $0.kidMaxAge = n }; tv.saveAge(id); tv.reloadTick += 1 } }
                if tv.profiles.count > 1 { row("del", confirmDelete ? tv.tr("Bấm OK lần nữa để xoá vĩnh viễn", "Press OK again to delete for good") : tv.tr("Xoá hồ sơ", "Delete profile"), "") {
                    if !confirmDelete { confirmDelete = true } else { tv.deleteProfile(id); onDone() } } }
                if let onSignOut { row("out", tv.t("signOut"), tv.email ?? "") { onSignOut() } }
                Text(tv.tr("Phụ đề, hàng Home, nguồn tìm kiếm: chỉnh trên điện thoại.", "Subtitles, home rows, search sources: edit on your phone.")).font(.system(size: 14 * U)).opacity(0.6).padding(.top, 8 * U)
            } }
        }
    }
    private func row(_ k: String, _ title: String, _ value: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { HStack { Text(title).font(.system(size: 19 * U, weight: .semibold)); Spacer(); Text(value).font(.system(size: 17 * U)).opacity(0.7) } }.buttonStyle(TVRowStyle()).focused($focus, equals: .item(k))
    }
    private func save() { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { tv.edit(id) { $0.name = n } }; sub = nil }
    private func press(_ k: String) {
        if k == "⌫" { code = String(code.dropLast()); return }
        guard code.count < 4 else { return }
        code += k
        if code.count == 4 { let c = code; tv.edit(id) { $0.pin = c }; sub = nil }
    }
}

struct TVNewProfile: View {
    @EnvironmentObject var tv: TVState
    let onDone: () -> Void
    @State private var name = ""
    @State private var busy = false
    private enum F: Hashable { case name, create }
    @FocusState private var focus: F?
    var body: some View {
        ZStack {
            Color.black.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 16 * U) {
                Text(tv.tr("Hồ sơ mới", "New profile")).font(.system(size: 30 * U, weight: .bold))
                TextField(tv.tr("Tên", "Name"), text: $name).focused($focus, equals: .name).onSubmit { go() }
                Text(tv.tr("Add-on được chép từ hồ sơ đầu tiên. Avatar, PIN, trẻ em: chỉnh sau.", "Add-ons are copied from the first profile. Avatar, PIN, kids: edit later.")).font(.system(size: 14 * U)).opacity(0.6)
                Button(busy ? "…" : tv.tr("Tạo", "Create")) { go() }.focused($focus, equals: .create)
            }.frame(width: 460 * U)
        }
        .onAppear { focus = .name }
        .onExitCommand { onDone() }
    }
    private func go() {
        guard !busy, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        busy = true; Task { await tv.createProfile(name: name.trimmingCharacters(in: .whitespaces)); busy = false; onDone() }
    }
}
