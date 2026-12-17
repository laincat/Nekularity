import Foundation
import Observation

/// What the adaptation screen drives for one novel.
///
/// It joins the pieces the screen would otherwise wire itself: chapter text from
/// the novel source (`NovelProviderClient`), keys from the Keychain
/// (`NovelAdaptKeyStore`), non-secret settings from `NovelAdaptSettingsStore`, and
/// Core's three adaptation calls through `NovelAdaptCoordinator`, which resumes from
/// a saved checkpoint and writes rendered panels into `NovelAdaptStore`.
///
/// Keys are read at the moment of a call and go straight into the request; the
/// workbench keeps no copy, and neither store it writes to ever sees one.
@MainActor
@Observable
public final class NovelAdaptWorkbench {
    public let sourceKey: String
    public let novelID: String
    public let title: String
    public let coordinator: NovelAdaptCoordinator

    public var settings: NovelAdaptSettings
    public private(set) var busy = false
    /// The last failure in words, or nil.
    public private(set) var message: String?
    /// Bumped whenever keys change, so a view can re-read `hasKey`.
    public private(set) var keyRevision = 0

    @ObservationIgnored private let provider: any NovelProviderClient
    @ObservationIgnored private let store: NovelAdaptStore
    @ObservationIgnored private let settingsStore: NovelAdaptSettingsStore
    @ObservationIgnored private let keys: any NovelAdaptKeyStore

    public init(
        sourceKey: String,
        novelID: String,
        title: String,
        provider: any NovelProviderClient,
        client: any NovelAdaptClient,
        store: NovelAdaptStore,
        settingsStore: NovelAdaptSettingsStore,
        keys: any NovelAdaptKeyStore
    ) {
        self.sourceKey = sourceKey
        self.novelID = novelID
        self.title = title
        self.provider = provider
        self.store = store
        self.settingsStore = settingsStore
        self.keys = keys
        self.settings = settingsStore.load()
        let projectID = NovelAdaptStore.projectID(sourceKey: sourceKey, novelID: novelID)
        self.coordinator = NovelAdaptCoordinator(projectID: projectID, client: client, store: store)
        coordinator.ensureProject(title: title, novelSourceKey: sourceKey, novelID: novelID)
    }

    public var projectID: String { coordinator.projectID }

    // MARK: Settings and keys

    public func saveSettings() {
        do {
            try store.requireWritable()
            try settingsStore.save(settings)
        } catch {
            message = "设置没有保存:\(error.localizedDescription)"
        }
    }

    public func hasKey(_ kind: NovelAdaptKeyKind) -> Bool {
        _ = keyRevision
        return (try? keys.load(kind))?.isEmpty == false
    }

    public func saveKey(_ kind: NovelAdaptKeyKind, key: String) {
        do {
            try store.requireWritable()
            try keys.save(kind, key: key)
            message = nil
        } catch {
            message = error.localizedDescription
        }
        keyRevision += 1
    }

    public func removeKey(_ kind: NovelAdaptKeyKind) {
        do {
            try store.requireWritable()
            try keys.remove(kind)
        } catch {
            message = error.localizedDescription
        }
        keyRevision += 1
    }

    // MARK: Adaptation

    /// Adapts one chapter, continuing from its checkpoint when there is one.
    ///
    /// `callLimit` is the project's text-call cap (zero for none). It is written
    /// into the project before the call, so raising it after a stop and pressing
    /// again is how a paused chapter continues.
    @discardableResult
    public func adapt(chapter: NovelChapter, callLimit: Int64 = 0) async -> AdaptChapterResponse? {
        await perform {
            let config = try self.settings.textConfig(apiKey: try self.keys.load(.text) ?? "")
            self.saveSettings()
            var budget = self.coordinator.project?.budget ?? AdaptBudget()
            budget.maxCalls = max(0, callLimit)
            self.store.updateBudget(projectID: self.projectID, budget: budget)
            let content = try await self.provider.novelChapter(key: self.sourceKey, novelID: self.novelID,
                                                               chapterID: chapter.id)
            let checkpoint = self.coordinator.checkpoint(for: chapter.id)
            // A checkpoint remembers its chunk size; asking for another would make
            // Core refuse to continue it.
            let runes: Int? = (checkpoint == nil && self.settings.maxChunkRunes > 0) ? self.settings.maxChunkRunes : nil
            let response = try await self.coordinator.adaptChapter(chapter, content: content, textConfig: config,
                                                                   maxChunkRunes: runes)
            if !response.completed { self.message = self.coordinator.lastError }
            return response
        }
    }

    /// Renders every panel of a chapter that has no image yet.
    @discardableResult
    public func renderAll(chapterID: String) async -> RenderStoryboardResponse? {
        await perform {
            let config = try self.settings.imageConfig(apiKey: try self.keys.load(.image) ?? "")
            self.saveSettings()
            let response = try await self.coordinator.renderStoryboard(
                chapterID: chapterID, imageConfig: config,
                options: AdaptRenderOptions(continueOnError: true))
            if !response.completed { self.message = self.coordinator.lastError }
            return response
        }
    }

    /// Renders one panel; `force` draws it again even when it already has an image.
    @discardableResult
    public func renderPanel(chapterID: String, sceneID: String, panelID: String, force: Bool) async -> RenderPanelResponse? {
        await perform {
            let config = try self.settings.imageConfig(apiKey: try self.keys.load(.image) ?? "")
            self.saveSettings()
            return try await self.coordinator.renderPanel(chapterID: chapterID, sceneID: sceneID, panelID: panelID,
                                                          imageConfig: config, forceRerender: force)
        }
    }

    /// Deletes this novel's storyboards, checkpoints and rendered images, and
    /// starts an empty project in their place.
    public func reset() {
        store.removeWorkspace(id: projectID)
        coordinator.ensureProject(title: title, novelSourceKey: sourceKey, novelID: novelID)
        message = nil
    }

    private func perform<T>(_ work: () async throws -> T) async -> T? {
        guard !busy else { return nil }
        busy = true
        message = nil
        defer { busy = false }
        do {
            return try await work()
        } catch let error as CoreError where error.isCancelled {
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            message = (error as? CoreError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }
}
