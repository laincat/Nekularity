#if DEBUG && targetEnvironment(simulator)
import Foundation
import NekularityKit
import SwiftUI

/// Mount the normal renderer twice against the same isolated stores. The test
/// runner owns the loopback listener. Never accept a host or a path from it.
struct TidePreviewIsolationFixture: App {
    static let requested = ProcessInfo.processInfo.environment["NK_TIDE_PREVIEW_ISOLATION"] == "1"

    var body: some Scene {
        WindowGroup { PreviewIsolationRoot() }
    }
}

private struct PreviewIsolationRoot: View {
    @State private var data: PreviewIsolationData?
    @State private var failed = false
    @State private var cleaned = false

    var body: some View {
        ZStack {
            if cleaned {
                Text("Cleaned").accessibilityIdentifier("isolation.cleaned")
            } else if failed {
                Text("Fixture setup failed").accessibilityIdentifier("isolation.error")
            } else if let data {
                PreviewIsolationPanel(data: data) {
                    do {
                        try data.cleanup()
                        cleaned = true
                    } catch { failed = true }
                }
            } else { ProgressView() }
        }
        .task {
            guard data == nil else { return }
            do { data = try await PreviewIsolationData.make() }
            catch { failed = true }
        }
    }
}

private struct PreviewIsolationPanel: View {
    let data: PreviewIsolationData
    let cleanup: () -> Void
    private enum Phase { case ready, preview, paused, live }
    @State private var phase = Phase.ready
    @State private var receipt = "baseline"
    @State private var revision = 0
    @State private var checks = 0

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { proxy in
                NavigationStack {
                    if phase == .preview || phase == .live {
                        TideInterfaceRenderer(text: data.text, interactive: phase == .live)
                            .dynamicTypeSize(revision.isMultiple(of: 2) ? .medium : .large)
                            .environment(data.store)
                            .environment(data.profiles)
                            .environment(data.shelf)
                            .environment(data.novels)
                            .environment(data.searches)
                            .environment(data.downloads)
                            .environment(data.local)
                            .environment(data.media)
                            .environment(data.library)
                            .environment(data.servers)
                            .environment(\.imageLoader, data.loader)
                    } else {
                        Text(phase == .ready ? "Ready" : "Unmounted")
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(proxy.size.width > proxy.size.height ? "wide" : "tall")
                        .font(.caption2).accessibilityIdentifier("isolation.geometry")
                        .allowsHitTesting(false)
                }
            }
            Text(verbatim: receipt).font(.caption.monospaced())
                .accessibilityIdentifier("isolation.receipt")
                .accessibilityValue(Text(verbatim: data.evidence()))
            HStack {
                switch phase {
                case .ready:
                    Button("Preview") { phase = .preview }.accessibilityIdentifier("isolation.preview")
                case .preview:
                    Button("Check") { check() }.accessibilityIdentifier("isolation.check")
                    Button("Redraw") { revision += 1; receipt = "redraw \(revision)" }
                        .accessibilityIdentifier("isolation.redraw")
                    Button("Pause") { phase = .paused }.accessibilityIdentifier("isolation.pause")
                case .paused:
                    Button("Check") { check() }.accessibilityIdentifier("isolation.check")
                    Button("Live") { phase = .live }.accessibilityIdentifier("isolation.live")
                case .live:
                    Button("Grant B") { mutate(sameID: false) }.accessibilityIdentifier("isolation.other")
                    Button("Grant A2") { mutate(sameID: true) }.accessibilityIdentifier("isolation.version")
                    Button("End", action: cleanup).accessibilityIdentifier("isolation.cleanup")
                }
            }
            .buttonStyle(.bordered)
        }
    }

    private func check() {
        checks += 1
        do {
            try data.checkPreview()
            receipt = "unchanged \(checks)"
        } catch { receipt = "changed \(checks)" }
    }

    private func mutate(sameID: Bool) {
        do {
            try data.grantOther(sameID: sameID)
            receipt = sameID ? "A2 granted" : "B granted"
        } catch { receipt = "grant failed" }
    }
}

@MainActor
private final class PreviewIsolationData {
    private let root: URL
    private let defaults: UserDefaults
    let profiles: ProfileStore
    let store: TideInterfaceStore
    let text: TideInterfaceText
    let library: SourceLibrary
    let loader: ImageLoader
    let servers: MediaServerStore
    let shelf: ShelfStore
    let novels: NovelShelfStore
    let searches: SearchHistoryStore
    let downloads: DownloadStore
    let local: LocalComicStore
    let media: VideoLibraryStore
    private let original: TideAuthorizationRecord
    private let audit: [TideAuthorizationEvent]
    private let files: [String: Stamp]
    private let preferences: NSDictionary

    private struct Stamp: Equatable {
        let bytes: Data
        let modified: Date
        let number: UInt64
    }

    static func make() async throws -> PreviewIsolationData {
        let env = ProcessInfo.processInfo.environment
        guard let port = UInt16(env["NK_PREVIEW_PORT"] ?? ""), port > 1024,
              let route = UUID(uuidString: env["NK_PREVIEW_ROUTE"] ?? "") else { throw CocoaError(.fileReadUnknown) }
        let base = "http://127.0.0.1:\(port)/\(route.uuidString)"
        let root = FileManager.default.temporaryDirectory.appending(path: "preview-" + UUID().uuidString)
        guard let defaults = UserDefaults(suiteName: root.lastPathComponent) else { throw CocoaError(.fileReadUnknown) }
        do {
            let profiles = ProfileStore(support: root, defaults: defaults)
            let directory = profiles.activeDirectory
            let cookies = CookieJars(file: nil)
            let host = CoreHost(store: try SourceStore(root: directory), cookies: cookies,
                                transport: URLSessionTransport(cookies: cookies, defaultUserAgent: "preview-test"))
            let core = try await Task.detached {
                try CoreClient(config: CoreConfig(appVersion: "1.0", locale: "zh_CN", defaultUserAgent: "preview-test"), host: host)
            }.value
            let library = SourceLibrary(core: core, cookieJars: cookies)
            let source = try await library.install(script: """
                class PreviewProbe extends ComicSource {
                  name = "Preview fixture"; key = "preview_probe"; version = "1.0.0"
                  search = { load: async () => ({ comics: [], maxPage: 1 }) }
                }
                """, origin: "test")
            guard library.comicSources.contains(where: { $0.key == source.key && $0.enabled }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return try PreviewIsolationData(root: root, defaults: defaults, profiles: profiles,
                                            library: library, source: source.key, base: base)
        } catch {
            defaults.removePersistentDomain(forName: root.lastPathComponent)
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    private init(root: URL, defaults: UserDefaults, profiles: ProfileStore,
                 library: SourceLibrary, source: String, base: String) throws {
        self.root = root
        self.defaults = defaults
        self.profiles = profiles
        self.library = library
        let directory = profiles.activeDirectory
        let server = MediaServer(id: "preview-nas", kind: .jellyfin, name: "Fixture",
                                 baseURL: base, userID: "viewer")
        try JSONEncoder().encode([server]).write(to: directory.appending(path: "media-servers.json"), options: .atomic)
        let tokens = MemoryMediaTokenStore()
        try tokens.save(id: server.id, token: "preview-test-only")
        servers = MediaServerStore(directory: directory, tokens: tokens)
        shelf = ShelfStore(directory: directory)
        novels = NovelShelfStore(directory: directory)
        searches = SearchHistoryStore(directory: directory)
        downloads = DownloadStore(root: directory.appending(path: "Downloads"))
        local = LocalComicStore(directory: directory)
        media = VideoLibraryStore(directory: directory.appending(path: "Media"))
        loader = ImageLoader.forDownloads(core: library.core, downloads: downloads)
        let book = ShelfComic(source: source, id: "book", title: "Live comic", cover: base + "/comic.png")
        guard shelf.add(book) else { throw CocoaError(.fileWriteUnknown) }
        shelf.recordVideo(provider: server.name, videoID: "episode", title: "Live video",
                          serverID: server.id, seconds: 30, duration: 90)
        shelf.flush()
        guard !shelf.hasPendingWrites, servers.artworkSession(for: server.id) != nil else { throw CocoaError(.fileWriteUnknown) }
        try profiles.commitWatchlist(Data("[]".utf8), expecting: profiles.watchlistSnapshot)
        let home = TideInterface(id: "home", name: "Home", nodes: [
            TideNode(id: "probe", kind: .scriptValue, script: "return {text:'Live script'};"),
            TideNode(id: "covers", kind: .list, data: TideDataSpec(source: .all, fields: [.cover, .title], limit: 3)),
            TideNode(id: "to-second", kind: .actionButton, title: "Enter second", action: .openInterface("second"))
        ])
        // Identical top insets keep both title anchors clear of window chrome
        // and make their settled positions comparable across real page turns.
        let second = TideInterface(id: "second", name: "Second", nodes: [
            TideNode(id: "second-inset", kind: .spacer),
            TideNode(id: "second-title", kind: .text, text: "Second page"),
            TideNode(id: "to-anchor", kind: .actionButton, title: "Next anchor", action: .openInterface("anchor"))
        ])
        let anchor = TideInterface(id: "anchor", name: "Anchor", nodes: [
            TideNode(id: "anchor-inset", kind: .spacer),
            TideNode(id: "anchor-title", kind: .text, text: "Third page anchor"),
            TideNode(id: "trace", kind: .scriptValue, script: "return {text:'Anchor script'};"),
            TideNode(id: "return", kind: .actionButton, title: "Back to first", action: .openInterface("home"))
        ])
        let document = TideInterfaceText(id: "user.isolation", name: "Isolation A", main: TideMain(
            root: home.id, interfaces: [home, second, anchor],
            capabilities: [TideCapabilityRequest(id: "fixture-data", kind: .data, purpose: "展示临时数据")]),
            look: TideLook(nodes: ["second-inset": TideNodeLook(gap: 24), "anchor-inset": TideNodeLook(gap: 24)]))
        text = document
        let interfaces = TideInterfaceStore(directory: directory.appending(path: "Interface"))
        store = interfaces
        try TideInterfaceCodec.validate(document)
        guard document.resolvedDocument().pages.count == 3,
              interfaces.authorize(document, decisions: ["fixture-data": .always], detailPrefix: "setup") else {
            throw CocoaError(.fileWriteUnknown)
        }
        try interfaces.apply(document)
        try interfaces.saveDraft(document)
        guard interfaces.authorize(document, decisions: ["fixture-data": .once], detailPrefix: "preview"),
              let row = interfaces.authorization.records(for: document).first, row.decision == .once,
              row.usesRemaining == 1, interfaces.authorization.records.count == 1,
              interfaces.authorization.events.last?.contentHash == row.contentHash else { throw CocoaError(.fileWriteUnknown) }
        original = row
        audit = interfaces.authorization.events
        files = try Self.snapshot(root)
        preferences = NSDictionary(dictionary: defaults.persistentDomain(forName: root.lastPathComponent) ?? [:])
        for name in ["authorizations/records.json", "active.json", "draft.json", "shelf.json", "media-servers.json", "video-watchlist.json"] {
            guard files.keys.contains(where: { $0.hasSuffix("/" + name) }) else { throw CocoaError(.fileReadCorruptFile) }
        }
        try checkPreview()
    }

    private static func snapshot(_ directory: URL) throws -> [String: Stamp] {
        var files: [String: Stamp] = [:]
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            if attributes[.type] as? FileAttributeType == .typeDirectory {
                files.merge(try snapshot(url)) { _, new in new }
            } else {
                guard attributes[.type] as? FileAttributeType == .typeRegular,
                      let date = attributes[.modificationDate] as? Date,
                      let number = attributes[.systemFileNumber] as? NSNumber else { throw CocoaError(.fileReadUnknown) }
                files[url.path] = Stamp(bytes: try Data(contentsOf: url), modified: date, number: number.uint64Value)
            }
        }
        return files
    }

    func evidence() -> String {
        let auth = store.authorization
        guard let grant = auth.records(for: text).first,
              let event = auth.events.first(where: { $0.contentHash == grant.contentHash && $0.decision == "once" }) else {
            return "missing"
        }
        return [grant.id, String(grant.usesRemaining ?? -1), event.id, String(auth.events.count), String(files.count)].joined(separator: "|")
    }

    func checkPreview() throws {
        let auth = store.authorization
        guard auth.records == [original], auth.revocableRecords == [original], auth.events == audit,
              !auth.hasPendingWrites, auth.persistenceError == nil,
              store.active == text, store.draft == text, try Self.snapshot(root) == files,
              preferences.isEqual(to: defaults.persistentDomain(forName: root.lastPathComponent) ?? [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func grantOther(sameID: Bool) throws {
        var other = text
        if !sameID { other.id = "user.isolation-b" }
        other.main.interfaces[0].nodes[0].script = sameID ? "return 'A2';" : "return 'B';"
        try TideInterfaceCodec.validate(other)
        let auth = store.authorization
        let hash = TideAuthorizationStore.contentHash(other)
        let previous = auth.events
        let records = auth.records
        guard (other.id == text.id) == sameID, !hash.isEmpty, hash != original.contentHash,
              auth.records(for: other).isEmpty,
              store.authorize(other, decisions: ["fixture-data": .always], detailPrefix: "other"),
              let grant = auth.records(for: other).first, grant.contentHash == hash, grant.decision == .always,
              grant.id != original.id, auth.records == records + [grant], auth.events.count == previous.count + 1,
              auth.events.starts(with: previous), auth.events.last?.textID == other.id,
              auth.events.last?.contentHash == hash, auth.events.last?.decision == "always",
              auth.records(for: text) == [original], store.active == text, store.draft == text else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func cleanup() throws {
        defaults.removePersistentDomain(forName: root.lastPathComponent)
        try FileManager.default.removeItem(at: root)
    }
}
#endif
