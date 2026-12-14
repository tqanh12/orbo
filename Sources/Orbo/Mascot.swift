import SwiftUI
import CryptoKit

/// Orbo's mascot ("Orbi"): a round little creature. The colour variant (0..<12) makes the different avatars.
enum Mascot {
    /// Indices 12... are the 16 illustrated mascots (asset "mascot0"…"mascot15").
    static let photoBase = 12
    static let photoCount = 16
    static let total = photoBase + photoCount
    /// Admin-only avatar (asset "mascot16"): only offered to the admin account.
    static let adminAvatar = photoBase + photoCount
    static let adminHash = "9ba09a036cafbb9ea3bf52e21ae2f70087344249a94b33419ebc72e15bb1d825"
    static func isAdmin(_ email: String?) -> Bool {
        guard let e = email?.lowercased() else { return false }
        return SHA256.hash(data: Data(("orbo-admin:" + e).utf8)).map { String(format: "%02x", $0) }.joined() == adminHash
    }
    static let pickerOrder: [Int] = Array(photoBase..<total)
    static func picker(email: String?) -> [Int] { isAdmin(email) ? pickerOrder + [adminAvatar] : pickerOrder }
    static let hues: [Double] = [0.62, 0.72, 0.80, 0.90, 0.97, 0.05, 0.10, 0.15, 0.33, 0.45, 0.52, 0.58]
    static func body(_ i: Int) -> Color { Color(hue: hues[abs(i) % hues.count], saturation: 0.62, brightness: 0.92) }
    static func shade(_ i: Int) -> Color { Color(hue: hues[abs(i) % hues.count], saturation: 0.8, brightness: 0.45) }
}

struct MascotView: View {
    let index: Int
    var size: CGFloat = 66

    var body: some View {
        // the first, drawn mascots are retired: old avatar numbers map onto the illustrated ones
        let n = index == Mascot.adminAvatar ? Mascot.photoCount : (index >= Mascot.photoBase ? index - Mascot.photoBase : index % Mascot.photoCount)
        return Image("mascot\(min(n, Mascot.photoCount))").resizable().scaledToFill()
            .frame(width: size, height: size).clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
    }

    private var drawn: some View {
        let u = size / 100
        return ZStack {
            Circle().fill(LinearGradient(colors: [Mascot.shade(index).opacity(0.9), Theme.bg], startPoint: .top, endPoint: .bottom))
            // ears
            Circle().fill(Mascot.body(index)).frame(width: 24 * u, height: 24 * u).offset(x: -26 * u, y: -30 * u)
            Circle().fill(Mascot.body(index)).frame(width: 24 * u, height: 24 * u).offset(x: 26 * u, y: -30 * u)
            Circle().fill(Mascot.shade(index).opacity(0.6)).frame(width: 12 * u, height: 12 * u).offset(x: -26 * u, y: -30 * u)
            Circle().fill(Mascot.shade(index).opacity(0.6)).frame(width: 12 * u, height: 12 * u).offset(x: 26 * u, y: -30 * u)
            // body (orb)
            Circle().fill(RadialGradient(colors: [Mascot.body(index).opacity(0.75), Mascot.body(index), Mascot.shade(index)],
                                         center: UnitPoint(x: 0.35, y: 0.3), startRadius: 2, endRadius: 60 * u))
                .frame(width: 70 * u, height: 70 * u).offset(y: 6 * u)
            // eyes
            ForEach([-1.0, 1.0], id: \.self) { s in
                ZStack {
                    Circle().fill(.white).frame(width: 17 * u, height: 17 * u)
                    Circle().fill(Color(hex: 0x10143A)).frame(width: 9 * u, height: 9 * u).offset(x: 1.5 * u, y: 1 * u)
                    Circle().fill(.white).frame(width: 3 * u, height: 3 * u).offset(x: 3 * u, y: -1 * u)
                }.offset(x: CGFloat(s) * 14 * u, y: 0)
            }
            // smile + cheeks
            Path { p in
                p.addArc(center: CGPoint(x: 50 * u, y: 55 * u), radius: 9 * u, startAngle: .degrees(20), endAngle: .degrees(160), clockwise: false)
            }.stroke(Color(hex: 0x10143A), style: StrokeStyle(lineWidth: 2.4 * u, lineCap: .round)).frame(width: 100 * u, height: 100 * u)
            ForEach([-1.0, 1.0], id: \.self) { s in
                Circle().fill(Color.white.opacity(0.28)).frame(width: 9 * u, height: 6 * u).offset(x: CGFloat(s) * 25 * u, y: 14 * u)
            }
            // highlight
            Ellipse().fill(Color.white.opacity(0.35)).frame(width: 18 * u, height: 9 * u).rotationEffect(.degrees(-35)).offset(x: -18 * u, y: -22 * u)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
    }
}

/// Numeric 4-digit pad. onDone gets the code; return false from it to shake/clear.
struct PinPad: View {
    let title: String
    var subtitle: String?
    var onDone: (String) -> Bool
    var onCancel: (() -> Void)?
    var extra: AnyView?
    @State private var code = ""
    @State private var shake = 0.0

    var body: some View {
        VStack(spacing: 22) {
            Text(title).font(.title3.bold()).foregroundColor(Theme.text)
            if let s = subtitle { Text(s).font(.footnote).foregroundColor(Theme.text.opacity(0.7)).multilineTextAlignment(.center) }
            HStack(spacing: 16) {
                ForEach(0..<4, id: \.self) { i in
                    Circle().fill(i < code.count ? Color.white : Color.white.opacity(0.2)).frame(width: 14, height: 14)
                }
            }.offset(x: shake)
            VStack(spacing: 14) {
                ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                    HStack(spacing: 22) { ForEach(row, id: \.self) { n in key("\(n)") } }
                }
                HStack(spacing: 22) {
                    Color.clear.frame(width: 72, height: 72)
                    key("0")
                    Button { if !code.isEmpty { code.removeLast() } } label: {
                        Image(systemName: "delete.left").font(.title2).foregroundColor(.white).frame(width: 72, height: 72)
                    }
                }
            }
            if let e = extra { e }
            if let c = onCancel { Button("✕", action: c).foregroundColor(Theme.light) }
        }
        .padding(24)
    }

    private func key(_ d: String) -> some View {
        Button {
            guard code.count < 4 else { return }
            code += d
            if code.count == 4 {
                let c = code
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    if !onDone(c) {
                        withAnimation(.easeInOut(duration: 0.08).repeatCount(5, autoreverses: true)) { shake = 10 }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { shake = 0; code = "" }
                    } else { code = "" }
                }
            }
        } label: {
            Text(d).font(.title.weight(.medium)).foregroundColor(.white).frame(width: 72, height: 72).background(.ultraThinMaterial, in: Circle())
        }
    }
}
