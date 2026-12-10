import SwiftUI

private struct ScrollKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct HomeView: View {
    @State private var barVisible = true
    @State private var lastY: CGFloat = 0
    private let pills = ["Series", "Films", "New & Hot", "Categories"]

    var body: some View {
        ZStack(alignment: .top) {
            Theme.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    GeometryReader { g in
                        Color.clear.preference(key: ScrollKey.self, value: g.frame(in: .named("scroll")).minY)
                    }.frame(height: 0)
                    hero
                    ForEach(["Trending", "Because you watched", "Continue watching", "New releases"], id: \.self) { row in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(row).font(.headline).foregroundColor(.white).padding(.horizontal)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack { ForEach(0..<10, id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)).frame(width: 110, height: 165)
                                } }.padding(.horizontal)
                            }
                        }
                    }
                }
            }
            .coordinateSpace(name: "scroll")
            .ignoresSafeArea(edges: .top)
            .onPreferenceChange(ScrollKey.self) { y in
                let delta = y - lastY
                if y > -20 { barVisible = true }
                else if delta < -8 { barVisible = false }
                else if delta > 8 { barVisible = true }
                lastY = y
            }
            topBar
                .offset(y: barVisible ? 0 : -140)
                .animation(.easeInOut(duration: 0.25), value: barVisible)
        }
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Theme.accent, Theme.accent2, Theme.bg], startPoint: .topLeading, endPoint: .bottom)
            LinearGradient(colors: [.clear, Theme.bg], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 8) {
                Text("TITLE LOGO").font(.system(size: 30, weight: .heavy)).foregroundColor(.white)
                Text("Tagline · Genre · Year").font(.caption).foregroundColor(.white.opacity(0.8))
                Text("Short description placeholder for the featured title.")
                    .font(.footnote).foregroundColor(.white.opacity(0.8))
                HStack {
                    Label("Play", systemImage: "play.fill").padding(.horizontal, 22).padding(.vertical, 10)
                        .background(Color.white).foregroundColor(.black).cornerRadius(8)
                    Label("My List", systemImage: "plus").padding(.horizontal, 18).padding(.vertical, 10)
                        .background(Color.white.opacity(0.2)).foregroundColor(.white).cornerRadius(8)
                }
            }.padding()
        }
        .frame(height: 520)
    }

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack {
                Circle().fill(Theme.accent).frame(width: 28, height: 28)
                Spacer()
                Image(systemName: "arrow.down.to.line").foregroundColor(.white)
                Image(systemName: "bell").foregroundColor(.white)
            }.padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(pills, id: \.self) { p in
                        Text(p).font(.footnote).foregroundColor(.white)
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .overlay(Capsule().stroke(Color.white.opacity(0.5)))
                    }
                }.padding(.horizontal)
            }
        }
        .padding(.top, 54).padding(.bottom, 8)
        .background(LinearGradient(colors: [Theme.bg.opacity(0.9), .clear], startPoint: .top, endPoint: .bottom))
    }
}
