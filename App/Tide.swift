import SwiftUI

@MainActor @Observable final class TideChrome {
    var immersive = false
}

extension EnvironmentValues {
    @Entry var tideWindow: CGSize = .zero
}

enum Tide {
    static let coral = Color(red: 0.895, green: 0.408, blue: 0.267)
    static let teal = Color(red: 0.078, green: 0.62, blue: 0.604)
    static let paper = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.045, green: 0.091, blue: 0.113, alpha: 1)
            : UIColor(red: 0.985, green: 0.98, blue: 0.961, alpha: 1)
    })
    static let shade = LinearGradient(colors: [.clear, .black.opacity(0.18), Color(red: 0.01, green: 0.10, blue: 0.14).opacity(0.97)], startPoint: .top, endPoint: .bottom)
}

struct TideMasthead<Art: View, Content: View>: View {
    @Environment(\.tideWindow) private var window
    private var height: CGFloat {
        if window.width >= 1100 { return min(640, max(410, window.width * 0.36)) }
        if window.width >= 620 { return min(550, max(380, window.width * 0.47)) }
        return min(550, max(410, window.height * 0.55))
    }
    @ViewBuilder let art: () -> Art
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .padding(.horizontal, window.width >= 620 ? window.width * 0.04 : 20)
            .padding(.bottom, window.width >= 620 ? height * 0.12 : 28)
            .padding(.top, 90)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .bottomLeading)
            .foregroundStyle(.white)
            .background {
                GeometryReader { proxy in
                    ZStack {
                        Color(red: 0.04, green: 0.22, blue: 0.28)
                        art().frame(width: proxy.size.width, height: proxy.size.height).clipped()
                        Tide.shade
                    }
                }
            }
    }
}

private struct Immersive: ViewModifier {
    @Environment(TideChrome.self) private var chrome: TideChrome?
    func body(content: Content) -> some View {
        content.toolbar(.hidden, for: .tabBar)
            .onAppear { chrome?.immersive = true }
            .onDisappear { chrome?.immersive = false }
    }
}

extension View {
    func tideImmersive() -> some View { modifier(Immersive()) }
}
