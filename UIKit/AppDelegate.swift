import UIKit

/// Entry point of the UIKit shell.
///
/// This app is a *second* app on purpose. The SwiftUI one keeps shipping while
/// screens move over one at a time, so a half-migrated interface can never be what
/// a user is running; installing this one is a deliberate act.
///
/// There is no work in here. The object graph is built per scene
/// (`SceneDelegate`), because a scene is what owns a window and the stores are
/// handed to the first screen from there.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        true
    }
}
