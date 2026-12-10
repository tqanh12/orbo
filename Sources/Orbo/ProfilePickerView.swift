import SwiftUI

struct ProfilePickerView: View {
    var pick: (String) -> Void
    private let profiles = ["Cane", "Guest"]

    var body: some View {
        ZStack(alignment: .bottom) {
            // Placeholder for slow-zoom poster slideshow
            LinearGradient(colors: [Theme.accent2.opacity(0.6), Theme.bg], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                Text("Who's watching?").foregroundColor(.white).font(.headline)
                HStack(spacing: 24) {
                    ForEach(profiles, id: \.self) { p in
                        Button { pick(p) } label: {
                            VStack {
                                Circle().fill(Theme.accent).frame(width: 64, height: 64)
                                    .overlay(Text(String(p.prefix(1))).font(.title.bold()).foregroundColor(.white))
                                Text(p).foregroundColor(.white).font(.caption)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 40)
        }
    }
}
