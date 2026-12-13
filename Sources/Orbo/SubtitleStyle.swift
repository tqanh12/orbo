import SwiftUI

/// Look of the subtitles drawn by Orbo (text subtitles; picture subtitles keep their own look).
enum SubStyle {
    static let keys = ["sub_font", "sub_bold", "sub_color", "sub_textOp", "sub_bg", "sub_bgOp", "sub_outline", "sub_shadow",
                       "subSize", "subPos", "sub2_pos", "sub2_color", "sub2_italic", "sub2_bold", "sub2_size"]

    static func color(_ hex: String) -> Color {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return .white }
        return Color(.sRGB, red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255, opacity: 1)
    }

    static func hex(_ c: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(r * 255 + 0.5), Int(g * 255 + 0.5), Int(b * 255 + 0.5))
    }

    static func design(_ key: String) -> Font.Design {
        if key == "rounded" { return .rounded }
        if key == "serif" { return .serif }
        if key == "mono" { return .monospaced }
        return .default
    }

    static func reset() { for k in keys { UserDefaults.standard.removeObject(forKey: k) } }
}

/// One subtitle cue with the user's look. `secondary` is the second line of dual subtitles.
struct StyledCue: View {
    let text: String
    let size: CGFloat
    var secondary = false
    @AppStorage("sub_font") private var font = "default"
    @AppStorage("sub_bold") private var bold = false
    @AppStorage("sub_color") private var color = "FFFFFF"
    @AppStorage("sub_textOp") private var textOp = 1.0
    @AppStorage("sub_bg") private var bg = "000000"
    @AppStorage("sub_bgOp") private var bgOp = 0.0
    @AppStorage("sub_outline") private var outline = true
    @AppStorage("sub_shadow") private var shadow = true
    @AppStorage("sub2_color") private var color2 = "FFD60A"
    @AppStorage("sub2_italic") private var italic2 = true
    @AppStorage("sub2_bold") private var bold2 = false

    var body: some View {
        let c = secondary ? SubStyle.color(color2) : SubStyle.color(color).opacity(textOp)
        Text(StyledSub.attributed(text, size: size, color: c, design: SubStyle.design(font), bold: secondary ? bold2 : bold, italic: secondary && italic2))
            .multilineTextAlignment(.center)
            .shadow(color: outline ? .black : .clear, radius: 1).shadow(color: outline ? .black : .clear, radius: 1)
            .shadow(color: shadow ? .black.opacity(0.9) : .clear, radius: 3)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(SubStyle.color(bg).opacity(bgOp), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct SubtitleStyleView: View {
    @EnvironmentObject var app: AppState
    @AppStorage("sub_font") private var font = "default"
    @AppStorage("sub_bold") private var bold = false
    @AppStorage("sub_color") private var color = "FFFFFF"
    @AppStorage("sub_textOp") private var textOp = 1.0
    @AppStorage("sub_bg") private var bg = "000000"
    @AppStorage("sub_bgOp") private var bgOp = 0.0
    @AppStorage("sub_outline") private var outline = true
    @AppStorage("sub_shadow") private var shadow = true
    @AppStorage("subSize") private var size = 20.0
    @AppStorage("subPos") private var pos = 0.04
    @AppStorage("sub2_pos") private var pos2 = "below"
    @AppStorage("sub2_color") private var color2 = "FFD60A"
    @AppStorage("sub2_italic") private var italic2 = true
    @AppStorage("sub2_bold") private var bold2 = false
    @AppStorage("sub2_size") private var size2 = 16.0

    private func cbind(_ b: Binding<String>) -> Binding<Color> {
        Binding(get: { SubStyle.color(b.wrappedValue) }, set: { b.wrappedValue = SubStyle.hex($0) })
    }

    @State private var showDual = false
    private let sample1 = "The name is Sherlock Holmes."
    private let sample2 = "And the address is 221B Baker Street."

    private var preview: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.35), Color(red: 0.1, green: 0.15, blue: 0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 4) {
                if showDual, pos2 == "top" { StyledCue(text: sample2, size: size2, secondary: true).padding(.top, 6) }
                Spacer()
                StyledCue(text: sample1, size: size)
                if showDual, pos2 != "top" { StyledCue(text: sample2, size: size2, secondary: true) }
            }.padding(.vertical, 10).padding(.horizontal, 8)
        }.frame(height: 170).clipShape(RoundedRectangle(cornerRadius: 12))
    }

    var body: some View {
        Form {
            Section(footer: Text(app.tr("Áp dụng cho phụ đề chữ. Phụ đề dạng hình (PGS) giữ nguyên kiểu gốc.", "Applies to text subtitles. Picture subtitles (PGS) keep their original look."))) {
                preview.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            Section(app.tr("Phụ đề chính", "Main subtitle")) {
                Picker(app.tr("Phông chữ", "Font"), selection: $font) {
                    Text(app.tr("Mặc định", "Default")).tag("default")
                    Text("Rounded").tag("rounded")
                    Text("Serif").tag("serif")
                    Text("Mono").tag("mono")
                }
                .pickerStyle(.navigationLink)
                VStack(alignment: .leading) {
                    HStack { Text(app.tr("Cỡ chữ", "Size")); Spacer(); Text("\(Int(size))").foregroundColor(.secondary) }
                    Slider(value: $size, in: 12...40, step: 1)
                }
                Toggle(app.tr("In đậm", "Bold"), isOn: $bold)
                ColorPicker(app.tr("Màu chữ", "Text color"), selection: cbind($color), supportsOpacity: false)
                Toggle(app.tr("Viền chữ", "Outline"), isOn: $outline)
                DisclosureGroup(app.tr("Thêm tuỳ chọn", "More options")) {
                VStack(alignment: .leading) {
                    HStack { Text(app.tr("Độ đậm màu chữ", "Text opacity")); Spacer(); Text("\(Int(textOp * 100))%").foregroundColor(.secondary) }
                    Slider(value: $textOp, in: 0.2...1)
                }
                ColorPicker(app.tr("Màu nền", "Background color"), selection: cbind($bg), supportsOpacity: false)
                VStack(alignment: .leading) {
                    HStack { Text(app.tr("Độ mờ nền", "Background opacity")); Spacer(); Text("\(Int(bgOp * 100))%").foregroundColor(.secondary) }
                    Slider(value: $bgOp, in: 0...1)
                }
                Toggle(app.tr("Bóng đổ", "Shadow"), isOn: $shadow)
                }
                VStack(alignment: .leading) {
                    HStack { Text(app.tr("Vị trí dọc (từ đáy)", "Vertical position (from bottom)")); Spacer(); Text("\(Int(pos * 100))%").foregroundColor(.secondary) }
                    Slider(value: $pos, in: 0...1)
                }
            }
            Section(app.tr("Phụ đề thứ hai (song ngữ)", "Second subtitle (dual)")) {
                Toggle(app.tr("Hiện phụ đề song ngữ", "Show dual subtitles"), isOn: $showDual)
                if showDual {
                Picker(app.tr("Vị trí", "Placement"), selection: $pos2) {
                    Text(app.tr("Dưới phụ đề chính", "Below main subtitle")).tag("below")
                    Text(app.tr("Trên đầu video", "Top of the video")).tag("top")
                }.pickerStyle(.segmented)
                .pickerStyle(.navigationLink)
                ColorPicker(app.tr("Màu chữ", "Text color"), selection: cbind($color2), supportsOpacity: false)
                Toggle(app.tr("In đậm", "Bold"), isOn: $bold2)
                Toggle(app.tr("In nghiêng", "Italic"), isOn: $italic2)
                VStack(alignment: .leading) {
                    HStack { Text(app.tr("Cỡ chữ", "Size")); Spacer(); Text("\(Int(size2))").foregroundColor(.secondary) }
                    Slider(value: $size2, in: 10...40, step: 1)
                }
                }
            }
            Section { Button(app.tr("Đặt lại về mặc định", "Reset to defaults"), role: .destructive) { SubStyle.reset(); app.showToast(app.tr("Đã đặt lại kiểu phụ đề", "Subtitle style reset")) } }
        }
        .navigationTitle(app.tr("Giao diện phụ đề", "Subtitle appearance"))
    }
}
