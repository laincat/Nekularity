import Foundation
import SwiftUI
import UIKit
import NekularityKit

/// Scene facts used to distinguish iPad windows with traffic-light controls.
/// iPadOS may report no windowing-behaviors for a floating window, so the
/// window's reduced top safe area and screen bounds remain part of the check.
@MainActor enum TideWindowProbe {
    private static var scene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        return scenes.first { scene in scene.windows.contains { $0.isKeyWindow } } ?? scenes.first
    }

    private static var window: UIWindow? {
        scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
    }

    static var hasSystemWindowControls: Bool {
        if ProcessInfo.processInfo.isiOSAppOnMac { return true }
        return scene?.windowingBehaviors != nil
    }

    static var isFullScreen: Bool { scene?.isFullScreen ?? true }

    static var windowingControlStyleName: String {
        guard let scene else { return "nil" }
        let style: UIWindowScene.WindowingControlStyle? = scene.windowingControlStyle
        guard let style else { return "nil" }
        if style == .minimal { return "minimal" }
        if style == .unified { return "unified" }
        if style == .automatic { return "automatic" }
        return String(describing: style)
    }

    static var screenSize: CGSize { scene?.screen.bounds.size ?? .zero }
    /// Real UIKit window frame used only for chrome compensation. SwiftUI's
    /// measured size remains the source of layout breakpoints and page geometry.
    static var windowSize: CGSize { window?.frame.size ?? .zero }
    /// Unlike a view's measured inset, the window retains this value when the
    /// SwiftUI root adds clearance of its own.
    static var topSafeArea: CGFloat { window?.safeAreaInsets.top ?? 0 }

    /// Explicitly requested by the simulator test runner, never shown to users.
    static var diagnostic: String {
        let screen = scene?.screen.bounds ?? .zero
        let frame = window?.frame ?? .zero
        let safeTop = window?.safeAreaInsets.top ?? 0
        let behaviors = scene?.windowingBehaviors != nil
        return String(format: "isFullScreen=%@ windowingControlStyle=%@ behaviors=%@ screen=%.1fx%.1f windowFrame=%.1f,%.1f,%.1f,%.1f windowSafeTop=%.1f",
                      isFullScreen ? "true" : "false", windowingControlStyleName,
                      behaviors ? "non-nil" : "nil", screen.width, screen.height,
                      frame.minX, frame.minY, frame.width, frame.height, safeTop)
    }
}

@MainActor @Observable final class TideChrome {
    private var owners = Set<UUID>()
    var immersive: Bool { !owners.isEmpty }

    func enter(_ owner: UUID) { owners.insert(owner) }
    func leave(_ owner: UUID) { owners.remove(owner) }
}

extension EnvironmentValues {
    @Entry var tideLayout = TideLayout(width: 0, height: 0)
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
    @Environment(\.tideLayout) private var layout
    @ViewBuilder let art: () -> Art
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .padding(.horizontal, layout.inset)
            .padding(.bottom, layout.hasRail ? layout.masthead * 0.12 : layout.height < 500 ? 12 : 28)
            .padding(.top, layout.height < 500 ? 54 : 100)
            .frame(maxWidth: .infinity, minHeight: layout.masthead, alignment: .bottomLeading)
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
    @State private var owner = UUID()

    func body(content: Content) -> some View {
        content.toolbar(.hidden, for: .tabBar)
            .onAppear { chrome?.enter(owner) }
            .onDisappear { chrome?.leave(owner) }
    }
}

extension View {
    func tideImmersive() -> some View { modifier(Immersive()) }
}
