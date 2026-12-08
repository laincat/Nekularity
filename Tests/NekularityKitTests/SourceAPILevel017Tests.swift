import Foundation
import Testing
@testable import NekularityKit

/// The level this client reports is a claim about sources it can actually run,
/// so each rule the 1.17.0 sources rely on is held here rather than assumed.
///
/// `1.17.0` adds no source interface — the shared engine's runtime is identical
/// at v1.16.0 and v1.17.0 — so what is left to prove is the behaviour the same
/// release writes down: chapter key order is reading order, chapter ids stay
/// stable, and a comic without chapters reads through a null episode id.
@MainActor
@Suite("Source API 1.17.0")
struct SourceAPILevel017Tests {
    private func library(_ version: String = SourceAPI.level) throws -> SourceLibrary {
        let jars = CookieJars(file: nil)
        let transport = URLSessionTransport(cookies: jars, defaultUserAgent: "nk-test/1")
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let host = CoreHost(store: try SourceStore(root: root), cookies: jars, transport: transport)
        let core = try CoreClient(config: CoreConfig(appVersion: version, locale: "zh_CN",
                                                    defaultUserAgent: "nk-test/1"), host: host)
        return SourceLibrary(core: core, fetch: { _ in Data() })
    }

    /// Ordered chapters: a source returns an object whose key order is reading
    /// order, and the engine must not re-sort it — numerically in particular.
    private let ordered = """
    class Ordered extends ComicSource {
        name = "Ordered"; key = "ordered"; version = "1.0.0"
        minAppVersion = "1.17.0"
        search = { load: async (keyword, options, page) => ({ comics: [], maxPage: 1 }) }
        comic = {
            loadInfo: async id => ({ title: id, cover: "", tags: {},
                                     chapters: { "ep_1": "第一话", "ep_2": "第二话", "ep_10": "第十话" } }),
            loadEp: async (id, ep) => ({ images: ["https://example.invalid/" + id + "/" + ep + "/1.png"] })
        }
    }
    """

    /// A gallery: `chapters: null`, read through a null episode id. Two of the
    /// three 1.17.0 sources are written this way.
    private let gallery = """
    class Gallery extends ComicSource {
        name = "Gallery"; key = "gallery"; version = "1.0.0"
        minAppVersion = "1.17.0"
        search = { load: async (keyword, options, page) => ({ comics: [], maxPage: 1 }) }
        comic = {
            loadInfo: async id => ({ title: id, cover: "", tags: {}, chapters: null }),
            loadEp: async (id, ep) => ({ images: ["https://example.invalid/" + id + "/" + (ep === null ? "null" : String(ep)) + "/1.png"] })
        }
    }
    """

    /// The number is the one the three gated sources declare, so a later edit
    /// cannot quietly move it back.
    @Test func theLevelIsTheSourcesFloor() {
        #expect(SourceAPI.level == "1.17.0")
    }

    /// A source gated exactly on the level installs; one patch above it does not.
    @Test func aSourceAtTheLevelInstalls() async throws {
        let lib = try library()
        _ = try await lib.install(script: ordered, origin: "test")
        await lib.refresh()
        #expect(lib.comicSources.map(\.key) == ["ordered"])

        let older = try library("1.16.0")
        await #expect(throws: (any Error).self) {
            _ = try await older.install(script: ordered, origin: "test")
        }
    }

    /// Reading order survives the engine, ids and all.
    @Test func chapterOrderSurvivesTheEngine() async throws {
        let lib = try library()
        _ = try await lib.install(script: ordered, origin: "test")
        await lib.refresh()
        let details = try await lib.core.details(key: "ordered", comicID: "probe")
        #expect(details.chapters.map(\.id) == ["ep_1", "ep_2", "ep_10"])
    }

    /// A gallery has no chapters, and asking for the whole volume passes a null
    /// episode id rather than an empty string.
    @Test func aGalleryReadsThroughANullEpisode() async throws {
        let lib = try library()
        _ = try await lib.install(script: gallery, origin: "test")
        await lib.refresh()
        let details = try await lib.core.details(key: "gallery", comicID: "album")
        #expect(details.chapters.isEmpty)
        let images = try await lib.core.chapterImages(key: "gallery", comicID: "album", chapterID: nil)
        #expect(images == ["https://example.invalid/album/null/1.png"])
    }
}
