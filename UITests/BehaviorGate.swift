import XCTest

/// The screen whose behavior the case verifies. Navigation to it is part of the test.
enum BehaviorScreen: String, Sendable {
    case discover, browse, search, detail, comments, reader, category, shelf, library, mine
    case settings, profiles, downloads, novel
    case sourceSearch = "source.search"
    case sourceFavorites = "source.favorites"
    case sources = "settings.sources"
    case sourceSettings = "source.settings"
    case login = "webview.login"
    case continueWatching = "rex.watching"
    case continueReading = "rex.reading"
    case player = "video.player"
    case novelAdapt = "novel.adapt"
    case standardAI = "standard.ai"
}

/// Add a screen here in the same change that implements it. CI can exercise a
/// candidate before promotion by passing TEST_RUNNER_NK_UIKIT_SCREENS to xcodebuild.
private let migratedUIKitScreens: Set<BehaviorScreen> = []

struct BehaviorFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func requireBehavior(_ first: BehaviorScreen, _ others: BehaviorScreen...) throws {
    #if NEKULARITY_UIKIT_TESTS
    let env = ProcessInfo.processInfo.environment
    let requested = env["NK_UIKIT_SCREENS"] ?? env["TEST_RUNNER_NK_UIKIT_SCREENS"] ?? ""
    var enabled = migratedUIKitScreens
    for token in requested.split(separator: ",") {
        let id = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let candidate = BehaviorScreen(rawValue: id) else {
            throw BehaviorFailure("Unknown NK_UIKIT_SCREENS screen '\(id)'")
        }
        enabled.insert(candidate)
    }
    let missing = ([first] + others).filter { !enabled.contains($0) }
    if !missing.isEmpty {
        throw XCTSkip("UIKit migration pending [\(missing.map(\.rawValue).joined(separator: ", "))]")
    }
    #endif
}
