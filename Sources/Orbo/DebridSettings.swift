import SwiftUI

/// Settings > Debrid: the user's own TorBox / Real-Debrid keys (saved in the current profile, so they follow it to every device; the player reads them from the Keychain).
struct DebridSettingsView: View {
    @EnvironmentObject var app: AppState
    @State private var tb = Keychain.get("debrid.torbox") ?? ""
    @State private var rd = Keychain.get("debrid.rd") ?? ""
    @State private var tbStatus = ""
    @State private var rdStatus = ""

    var body: some View {
        Form {
            Section {
                Text(app.tr("Mỗi người tự mua gói và dán key của mình ở đây. Khi addon trả nguồn torrent, Orbo đổi nó thành link HTTP qua dịch vụ của bạn; nguồn TorBox hiện kèm ⚡ là file đã có sẵn.",
                            "Everyone brings their own plan and pastes their own key here. When an addon returns a torrent source, Orbo turns it into an HTTP link through your service; a TorBox source marked ⚡ is already cached."))
                    .font(.footnote).foregroundColor(.secondary)
            }
            keySection("TorBox", text: $tb, status: tbStatus) { check("torbox") }
            keySection("Real-Debrid", text: $rd, status: rdStatus) { check("rd") }
        }
        .navigationTitle("Debrid")
    }

    private func keySection(_ title: String, text: Binding<String>, status: String, save: @escaping () -> Void) -> some View {
        Section(title) {
            SecureField("API key", text: text).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(app.tr("Lưu và kiểm tra", "Save and test"), action: save)
            if !status.isEmpty { Text(status).font(.caption).foregroundColor(.secondary) }
        }
    }

    private func check(_ svc: String) {
        let key = (svc == "torbox" ? tb : rd).trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.set(key.isEmpty ? nil : key, svc == "torbox" ? "debrid.torbox" : "debrid.rd")
        app.shareDebridKey(svc, key)   // into the account: other devices / platforms get it
        Task {
            var st: String
            if key.isEmpty { st = app.tr("Đã xoá key", "Key removed") }
            else if let r = await Debrid.test(service: svc, key: key) { st = "✓ " + r }
            else { st = app.tr("Key không đúng hoặc không kết nối được", "Invalid key or no connection") }
            if svc == "torbox" { tbStatus = st } else { rdStatus = st }
            await StreamMemo.shared.clear()   // streams cached before the key was set have no debrid entries
        }
    }
}
