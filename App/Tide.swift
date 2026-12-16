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

    static var hasSystemWindowControls: Bool { ProcessInfo.processInfo.isiOSAppOnMac }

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
        return String(format: "isFullScreen=%@ behaviors=%@ screen=%.1fx%.1f windowFrame=%.1f,%.1f,%.1f,%.1f windowSafeTop=%.1f",
                      scene.map { $0.isFullScreen ? "true" : "false" } ?? "unavailable",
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
    /// Applied by each tab's own navigation root, never around a NavigationStack.
    @Entry var tideTabVisibility: Visibility = .automatic
}

enum Tide {
    // Use only installed faces. System serif can fall back to sans-serif for Han glyphs.
    @MainActor private static let songFace: String? = {
        let installed = UIFont.fontNames(forFamilyName: "Songti SC")
        return installed.first { $0.hasSuffix("-Bold") }
            ?? installed.first { $0.hasSuffix("-Black") }
            ?? installed.first { $0.hasSuffix("-Regular") }
    }()

    @MainActor static func displayFont(for text: String, size: CGFloat) -> Font {
        if let songFace, text.unicodeScalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }) {
            // Callers have applied Dynamic Type already.
            return .custom(songFace, fixedSize: size)
        }
        return .system(size: size, weight: .bold, design: .serif)
    }

    static let coral = Color(red: 0.895, green: 0.408, blue: 0.267)
    static let teal = Color(red: 0.078, green: 0.62, blue: 0.604)
    static let paper = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.045, green: 0.091, blue: 0.113, alpha: 1)
            : UIColor(red: 0.985, green: 0.98, blue: 0.961, alpha: 1)
    })
    static let shade = LinearGradient(colors: [.clear, .black.opacity(0.18), Color(red: 0.01, green: 0.10, blue: 0.14).opacity(0.97)], startPoint: .top, endPoint: .bottom)
}

/// Measure the actual scaled artwork, including the part outside its viewport.
/// The enclosing DiscoverArtwork clips at the viewport after placement.
struct TideHeroCrop: Layout {
    let window: TideLayout

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let viewport = ProposedViewSize(bounds.size)
        for view in subviews {
            let image = view.sizeThatFits(viewport)
            let shift = window.heroOffset(imageWidth: image.width, imageHeight: image.height, viewportWidth: bounds.width)
            view.place(at: CGPoint(x: bounds.midX + shift, y: bounds.midY), anchor: .center, proposal: viewport)
        }
    }
}

struct TideMasthead<Art: View, Content: View>: View {
    @Environment(\.tideLayout) private var layout
    @ViewBuilder let art: () -> Art
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .padding(.horizontal, layout.inset)
            .padding(.bottom, layout.heroBottomInset)
            .padding(.top, layout.height < 500 ? 54 : 100)
            .frame(maxWidth: .infinity, minHeight: layout.masthead, alignment: .bottomLeading)
            .foregroundStyle(.white)
            .background {
                GeometryReader { proxy in
                    ZStack {
                        Color(red: 0.04, green: 0.22, blue: 0.28)
                        art().frame(width: proxy.size.width, height: proxy.size.height).clipped()
                        if layout.hasRail {
                            let ink = Color(red: 0.02, green: 0.115, blue: 0.17)
                            LinearGradient(colors: [ink.opacity(0.85), .clear], startPoint: .leading,
                                           endPoint: UnitPoint(x: 0.73, y: 0.5))
                            LinearGradient(colors: [ink.opacity(0.5), .clear], startPoint: .bottom,
                                           endPoint: UnitPoint(x: 0.5, y: 0.45))
                        } else {
                            Tide.shade
                        }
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
