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
            speedSection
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

    @State private var tune = DebridTune.saved
    @State private var tuneOn = DebridTune.enabled
    @State private var testing = false
    @State private var testStatus = ""

    /// Speed test (APP_SPEC 6.14): finds the best parallel connections x chunk size for this device and network.
    @ViewBuilder private var speedSection: some View {
        Section(app.tr("Tốc độ phát", "Playback speed")) {
            Text(app.tr("Thử vài cấu hình (số kết nối song song × kích thước đoạn) trên link debrid gần nhất bạn đã phát (hết hạn sau 3 giờ) rồi nhớ cấu hình nhanh nhất cho máy này, giúp file 10-15 GB đỡ đứng hình. Mất khoảng 30 giây.",
                        "Tries a few settings (parallel connections × chunk size) on the debrid link you played last (expires after 3 hours) and remembers the fastest for this device, so 10-15 GB files buffer less. Takes about 30 seconds.")).font(.footnote).foregroundColor(.secondary)
            Button(testing ? app.tr("Đang thử…", "Testing…") : app.tr("Chạy thử tốc độ", "Run speed test")) { runTest() }.disabled(testing)
            if !testStatus.isEmpty { Text(testStatus).font(.caption).foregroundColor(.secondary) }
            if let t = tune {
                Text(String(format: app.tr("Nhanh nhất: %d kết nối × %d MB · %.1f MB/s (gấp %.1f lần 1 kết nối)", "Fastest: %d connections × %d MB · %.1f MB/s (%.1f× one connection)"), t.conns, t.chunkMB, t.mbps, t.gain)).font(.caption)
                Toggle(app.tr("Dùng khi phát debrid", "Use when playing debrid"), isOn: Binding(get: { tuneOn }, set: { tuneOn = $0; DebridTune.enabled = $0 }))
                if t.gain < 1.25 { Text(app.tr("Mạng này chưa nhanh hơn rõ rệt nên Orbo vẫn dùng 1 kết nối.", "Not clearly faster on this network, so Orbo keeps using one connection.")).font(.caption).foregroundColor(.secondary) }
            }
        }
    }

    private func runTest() {
        guard let u = Debrid.latestResolved() else { testStatus = app.tr("Hãy phát một nguồn debrid trước rồi quay lại đây.", "Play a debrid source first, then come back."); return }
        testing = true; testStatus = ""
        Task {
            let r = await DebridTune.benchmark(u) { s in Task { @MainActor in testStatus = s } }
            testing = false; tune = DebridTune.saved
            testStatus = r == nil ? app.tr("Không thử được: link không hỗ trợ tải theo đoạn hoặc file nhỏ hơn 512 MB.", "Could not test: the link does not support ranged downloads or the file is under 512 MB.") : app.tr("Xong.", "Done.")
        }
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
