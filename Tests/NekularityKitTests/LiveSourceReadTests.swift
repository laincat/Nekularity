import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import NekularityKit

/// The source API level this client reports is a claim about sources it can read,
/// and this is where the claim is paid: an installed source, run through the kit
/// the app uses, from search to a decoded page.
///
/// It is a live test, so it runs only when `NK_LIVE_JS` names a source script and
/// `NK_LIVE_QUERY` gives a keyword; the macOS kit workflow passes both when it is
/// asked to check the sources that declare the level. Without them it is skipped,
/// which keeps the ordinary CI run offline.
@MainActor
@Suite("Live source read")
struct LiveSourceReadTests {
    private func library() throws -> SourceLibrary {
        let jars = CookieJars(file: nil)
        let transport = URLSessionTransport(cookies: jars, defaultUserAgent: "nk-live/1")
        let root = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let host = CoreHost(store: try SourceStore(root: root), cookies: jars, transport: transport)
        let core = try CoreClient(config: CoreConfig(appVersion: SourceAPI.level, locale: "zh_CN",
                                                    defaultUserAgent: "nk-live/1"), host: host)
        return SourceLibrary(core: core, fetch: { _ in Data() })
    }

    /// Search, details, chapters, first image and a decode — the four segments a
    /// reader walks, with the chapter rule the level writes down: a comic without
    /// chapters is one unit read through a nil episode id.
    @Test func readsALiveSourceEndToEnd() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let scriptPath = env["NK_LIVE_JS"], !scriptPath.isEmpty else {
            return
        }
        let query = env["NK_LIVE_QUERY"] ?? "test"
        let script = try String(contentsOfFile: scriptPath, encoding: .utf8)
        let lib = try library()

        let record = try await lib.install(script: script, origin: scriptPath)
        let key = record.key
        print("level: \(key) install ok (v\(record.version), level \(SourceAPI.level))")
        await lib.refresh()

        // The same defaults the search screen starts from.
        let groups = (try? await lib.core.searchOptions(key: key)) ?? []
        let options = groups.map(\.defaultSearchValue)
        let page = try await lib.core.search(key: key, keyword: query, page: 1, options: options)
        print("level: \(key) search ok (\(page.comics.count) results for \(query))")
        let sample = env["NK_LIVE_COMIC_ID"].flatMap { $0.isEmpty ? nil : $0 }
        guard let comicID = sample ?? page.comics.first?.id else {
            Issue.record("\(key): search matched nothing and no sample id was given")
            return
        }
        if page.comics.isEmpty {
            print("level: \(key) search note: the keyword matched nothing, continuing from the sample id")
        }

        let details = try await lib.core.details(key: key, comicID: comicID)
        print("level: \(key) details ok (\(details.chapters.count) chapters, \(details.tags.count) tag groups)")

        var chapterID: String?
        var images: [String] = []
        for chapter in details.chapters.prefix(10) {
            if let got = try? await lib.core.chapterImages(key: key, comicID: comicID, chapterID: chapter.id),
               !got.isEmpty {
                chapterID = chapter.id
                images = got
                break
            }
        }
        if images.isEmpty {
            // No chapter list: the comic is the one reading unit.
            images = try await lib.core.chapterImages(key: key, comicID: comicID, chapterID: nil)
        }
        guard let first = images.first else {
            Issue.record("\(key): the chapter has no pages")
            return
        }
        print("level: \(key) chapters ok (\(images.count) pages, chapter \(chapterID ?? "null"))")

        let loader = ImageLoader(core: lib.core)
        let data = try await loader.raw(ImageLoader.Key(source: key, url: first,
                                                      comicID: comicID, chapterID: chapterID,
                                                      isThumbnail: false))
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            Issue.record("\(key): \(data.count) bytes did not decode")
            return
        }
        print("level: \(key) image ok (\(width)x\(height), \(data.count) bytes)")
        print("level: \(key) complete")
    }
}
