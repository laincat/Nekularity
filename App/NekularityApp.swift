import Foundation
import NekularityKit
import Observation
import SwiftUI

@main
struct NekularityApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                switch app.state {
                case .starting:
                    ProgressView("正在启动…")
                case .failed(let message):
                    ContentUnavailableView {
                        Label("启动失败", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("重试") { Task { await app.start() } }
                    }
                case .ready(let env):
                    readyView(env)
                        .environment(env.sources.library)
                        .environment(env.prompts)
                        .environment(env.profile.shelf)
                        .environment(env.profile.novelShelf)
                        .environment(env.profile.searches)
                        .environment(env.profile.downloads)
                        .environment(env.profile.media)
                        .environment(env.profile.servers)
                        .environment(env.sources.metadata)
                        .environment(env.profile.intros)
                        .environment(env.profile.local)
                        .environment(env.profile.glossary)
                        .environment(env.profile.home)
                        .environment(env.profiles)
                        .environment(env.sources.bangumi)
                        .environment(env.sources.services)
                        .environment(\.switchProfile, env.switchProfile)
                        .environment(\.imageLoader, env.sources.images)
                        .environment(\.novelAdapt, env.profile.novelAdapt)
                        .sourcePrompts(env.prompts)
                }
            }
            .environment(app.themes)
            .preferredColorScheme(app.themes.appearance.colorScheme)
            .task { await app.start() }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { app.flushShelf() }
            }
        }
    }

    @ViewBuilder
    private func readyView(_ env: AppModel.Environment) -> some View {
        #if DEBUG
        if let screen = LegacyBaselineRoot.requestedScreen {
            LegacyBaselineRoot(screen: screen, env: env)
        } else {
            RootView(magpie: env.sources.magpie)
        }
        #else
        RootView(magpie: env.sources.magpie)
        #endif
    }
}

/// Builds the Core environment once at launch.
@MainActor @Observable
final class AppModel {
    enum State {
        case starting
        case failed(String)
        case ready(Environment)
    }

    struct Environment {
        let profiles: ProfileStore
        let profile: ProfileEnvironment
        let sources: SourceEnvironment
        let prompts: PromptCenter
        let switchProfile: @MainActor (String) async -> Void
    }

    private static let support = ProfileEnvironment.defaultSupport
    let themes: ThemeStore

    init() {
        themes = ThemeStore(directory: Self.support.appending(path: "Themes", directoryHint: .isDirectory))
    }

    var state: State = .starting
    private var started = false
    @ObservationIgnored private var profileStore: ProfileStore?

    func start() async {
        guard !started else { return }
        started = true
        state = .starting
        do {
            let profiles = ProfileStore(support: Self.support)
            profileStore = profiles
            try FileManager.default.createDirectory(at: profiles.activeDirectory, withIntermediateDirectories: true)
            let profile = ProfileEnvironment(profiles: profiles,
                shelfFilename: ProcessInfo.processInfo.environment["NK_SHELF_FILE"] ?? "shelf.json")
            let prompts = PromptCenter(cookies: profile.cookies, userAgent: SourceEnvironment.userAgent)
            let sources = try await SourceEnvironment(profile: profile, ui: prompts)
            SourceProbe.observeDecodes(sources.images)
            state = .ready(Environment(profiles: profiles, profile: profile, sources: sources, prompts: prompts,
                                       switchProfile: { [weak self] id in await self?.switchProfile(to: id) }))
        } catch {
            started = false
            state = .failed(error.localizedDescription)
        }
    }

    func flushShelf() {
        if case .ready(let env) = state {
            env.profile.shelf.flush()
            env.profile.novelShelf.flush()
            env.profile.novelAdapt.store.flush()
        }
    }

    func switchProfile(to id: String) async {
        guard let profiles = profileStore, profiles.activeID != id else { return }
        flushShelf()
        profiles.activate(id)
        state = .starting
        started = false
        await start()
    }
}

extension EnvironmentValues {
    @Entry var imageLoader: ImageLoader? = nil
}
