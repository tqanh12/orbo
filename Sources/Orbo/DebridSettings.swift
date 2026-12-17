import SwiftUI

/// Settings > Debrid: the user's own TorBox / Real-Debrid / AllDebrid / Premiumize keys (saved in the current profile, so they follow it to every device;
/// the player reads them from the Keychain).
struct DebridSettingsView: View {
    @EnvironmentObject var app: AppState
    @State private var keys: [String: String] = Dictionary(uniqueKeysWithValues: Debrid.services.map { ($0.id, Keychain.get($0.slot) ?? "") })
    @State private var status: [String: String] = [:]

    var body: some View {
        Form {
            Section {
                Text(app.tr("Mỗi người tự mua gói và dán key của mình ở đây. Khi addon trả nguồn torrent, Orbo đổi nó thành link HTTP qua dịch vụ của bạn; nguồn kèm ⚡ (TorBox, Premiumize) là file đã có sẵn.",
                            "Everyone brings their own plan and pastes their own key here. When an addon returns a torrent source, Orbo turns it into an HTTP link through your service; a source marked ⚡ (TorBox, Premiumize) is already cached."))
                    .font(.footnote).foregroundColor(.secondary)
            }
            ForEach(Debrid.services, id: \.id) { s in
                Section(s.name) {
                    SecureField("API key", text: Binding(get: { keys[s.id] ?? "" }, set: { keys[s.id] = $0 })).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(app.tr("Lưu và kiểm tra", "Save and test")) { check(s.id, slot: s.slot) }
                    if let st = status[s.id], !st.isEmpty { Text(st).font(.caption).foregroundColor(.secondary) }
                }
            }
        }
        .navigationTitle("Debrid")
    }

    private func check(_ svc: String, slot: String) {
        let key = (keys[svc] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.set(key.isEmpty ? nil : key, slot)
        app.shareDebridKey(svc, key)   // into the account: other devices / platforms get it
        Task {
            var st: String
            if key.isEmpty { st = app.tr("Đã xoá key", "Key removed") }
            else if let r = await Debrid.test(service: svc, key: key) { st = "✓ " + r }
            else { st = app.tr("Key không đúng hoặc không kết nối được", "Invalid key or no connection") }
            status[svc] = st
            await StreamMemo.shared.clear()   // streams cached before the key was set have no debrid entries
        }
    }
}
