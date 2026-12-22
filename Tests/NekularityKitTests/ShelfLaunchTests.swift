import Foundation
import Testing
@testable import NekularityKit

@Suite("Shelf filename at launch")
struct ShelfLaunchTests {
    private let prefixes = ["search-", "tide-", "discover-", "uitest-resume-", "uitest-hls30-", "interface-"]

    @Test func onlyTheKnownDebugFixturesSelectAnAlternateFile() {
        let id = UUID()
        for prefix in prefixes {
            for name in ["\(prefix)\(id).json", prefix + id.uuidString.lowercased() + ".json"] {
                var reads = 0
                let selected = ShelfLaunch.filename {
                    reads += 1
                    return ["NK_SHELF_FILE": name]
                }
                #if DEBUG
                #expect(selected == name && reads == 1)
                #else
                #expect(selected == "shelf.json" && reads == 0)
                #endif
            }
        }
    }

    @Test func foreignFilesAndMalformedPathsFallBackBeforeOpeningTheShelf() {
        let id = UUID().uuidString
        let valid = "search-\(id).json"
        #expect(ShelfLaunch.filename(environment: { [:] }) == "shelf.json")
        for name in ["", "shelf.json", "cookies.json", "searches.json", "video-watchlist.json", "../cookies.json",
                     "../" + valid, "/" + valid, "dir\\" + valid, "search-../" + valid, " " + valid, valid + "\n",
                     valid + ".json", valid + "\0", "search-\(id).JSON", "search-\(id.dropLast()).json",
                     "tide-\(id)/searches.json", "interface-\(id).json/..", "other-\(id).json", "privacy-\(id).json",
                     "discover-\(id.replacingOccurrences(of: "-", with: "")).json", "uitest-resume-not-a-uuid.json"] {
            #expect(ShelfLaunch.filename(environment: { ["NK_SHELF_FILE": name] }) == "shelf.json")
        }
    }

    @MainActor @Test func existingShelfAndUnrelatedProfileFilesSurviveLaunchOverrides() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = ShelfComic(source: "fixture", id: "old", title: "Original")
        let other = ShelfComic(source: "fixture", id: "added", title: "New")
        ShelfStore(directory: root).add(original)
        let foreign = root.appending(path: "cookies.json")
        let sentinel = Data("not a shelf".utf8)
        try sentinel.write(to: foreign)
        func open(_ value: String) -> ShelfStore {
            ShelfStore(directory: root, filename: ShelfLaunch.filename { ["NK_SHELF_FILE": value] })
        }
        let normal = open("../cookies.json")
        #expect(normal.folders.first?.items == [original])
        normal.add(other)
        #expect(try Data(contentsOf: foreign) == sentinel)
        let baseline = try Data(contentsOf: root.appending(path: "shelf.json"))
        let name = "uitest-resume-\(UUID()).json"
        let selected = open(name)
        #if DEBUG
        #expect(selected.folders.allSatisfy { $0.items.isEmpty })
        selected.add(other)
        #expect(open(name).folders.first?.items == [other])
        #expect(FileManager.default.fileExists(atPath: root.appending(path: name).path))
        #else
        #expect(selected.folders == normal.folders)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: name).path))
        #endif
        #expect(try Data(contentsOf: root.appending(path: "shelf.json")) == baseline)
        #expect(ShelfStore(directory: root).folders == normal.folders)
    }
}
