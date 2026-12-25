import SwiftUI

/// "New version" on the profile screen (APP_SPEC 2.5). tvOS lets no app install another, so this only says so; it takes no focus.
/// Asks GitHub for the official release (tag `appletv`), whose text names its build number.
struct TVUpdateNote: View {
    @EnvironmentObject var tv: TVState
    @State private var version: String?
    var body: some View {
        Group {
            if let v = version {
                let vi = tv.profiles.first?.language == "vi"
                Text(vi ? "Có bản Orbo mới (\(v)). Cài từ máy tính như lần đầu." : "New version of Orbo (\(v)). Install it from your computer, as the first time.")
                    .font(.system(size: 24, weight: .medium)).foregroundColor(.white)
                    .padding(.horizontal, 28).padding(.vertical, 14).background(Color.black.opacity(0.6), in: Capsule())
                    .padding(.bottom, 44)
            }
        }
        .allowsHitTesting(false)
        .task { version = await Self.newer() }
    }
    static func newer() async -> String? {
        #if DEBUG
        if TVTest.on { return nil }
        #endif
        let mine = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
        guard mine > 1, let u = URL(string: "https://api.github.com/repos/tqanh12/orbo/releases/tags/appletv"),
              let (d, _) = try? await URLSession.shared.data(from: u), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        let name = o["name"] as? String ?? "", body = o["body"] as? String ?? ""
        guard let b = body.range(of: #"build \d+"#, options: .regularExpression), let n = Int(body[b].dropFirst(6)), n > mine else { return nil }
        return name.range(of: #"\d+\.\d+(\.\d+)?"#, options: .regularExpression).map { String(name[$0]) } ?? "\(n)"
    }
}
