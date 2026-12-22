import NekularityKit
import SwiftUI

/// The second argument reports only the cancellable wait before a switch.
typealias SwitchProfileAction = @MainActor (String, @MainActor (Bool) -> Void) async throws -> Void

struct SwitchProfileKey: EnvironmentKey {
    static let defaultValue: SwitchProfileAction = { _, _ in throw CancellationError() }
}

extension EnvironmentValues {
    var switchProfile: SwitchProfileAction {
        get { self[SwitchProfileKey.self] }
        set { self[SwitchProfileKey.self] = newValue }
    }
}
