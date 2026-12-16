import UIKit
import NekularityKit
import OSLog

/// Builds the window, the graph and the navigation root for one scene.
///
/// The shape is deliberately the plainest one UIKit offers: a
/// `UINavigationController` over a home screen, with every other screen pushed onto
/// it. A tab bar arrives in P1, when there are sections to put in it; inventing the
/// tab structure now would mean guessing which SwiftUI tabs survive.
@MainActor
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    /// Kept for the scene's lifetime: it holds the stores, and a screen must never
    /// outlive what it reads from.
    private var context: AppContext?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let context = AppContext()
        self.context = context

        let window = UIWindow(windowScene: windowScene)
        // A theme can force light or dark, which the SwiftUI shell does with
        // `preferredColorScheme`; `.system` leaves the choice to the device.
        window.overrideUserInterfaceStyle = Self.interfaceStyle(for: context.themes.appearance)
        let navigation = UINavigationController(rootViewController: HomeViewController(context: context))
        navigation.navigationBar.prefersLargeTitles = true
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        self.window = window

        Task {
            do {
                _ = try await context.openSources()
            } catch {
                Logger(subsystem: "com.laincat.nekularityu", category: "Core")
                    .error("Could not open profile sources: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    /// The light/dark answer a theme asks for, in UIKit's terms.
    static func interfaceStyle(for appearance: ThemeAppearance) -> UIUserInterfaceStyle {
        switch appearance {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}
