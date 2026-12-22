import Foundation
import Testing

@testable import NekularityKit

@Suite("TidePageProtocol")
struct TidePageProtocolTests {
    @Test("the official page validates and round-trips through the same codec as user pages")
    func officialRoundTrip() throws {
        let official = TidePageCodec.official()
        try TidePageCodec.validate(official)
        let data = try TidePageCodec.encode(official)
        let decoded = try TidePageCodec.decode(data)
        #expect(decoded == official)
        #expect(decoded.id == TidePageDocument.officialID)
        #expect(decoded.pages.count == 3)
        #expect(decoded.pages[0].components.contains { $0.kind == .searchBar })
        #expect(decoded.pages[0].components.contains { $0.kind == .flipDeck })
        #expect(decoded.pages[1].components.contains { $0.kind == .stackDeck })
        #expect(decoded.pages[2].components.contains { $0.kind == .posterGrid })
        #expect(decoded.pages[0].components.contains {
            $0.kind == .flipDeck && $0.action?.kind == .continueSelected && $0.showFavorite == true
        })
        #expect(decoded.motion.enabled)
        #expect(decoded.motion.press && decoded.motion.ribbon && decoded.motion.split
                && decoded.motion.morph && decoded.motion.mist)
    }

    @Test("unsupported versions, unknown actions and unknown components are rejected")
    func rejectsUnknownVocabulary() throws {
        var future = TidePageCodec.official()
        future.schemaVersion = 2
        #expect(throws: TidePageFailure.self) { try TidePageCodec.validate(future) }

        let data = try TidePageCodec.encode(TidePageCodec.official())
        let text = String(decoding: data, as: UTF8.self)
        let unknownAction = text.replacingOccurrences(of: "openSearch", with: "openURL")
        #expect(throws: TidePageFailure.self) {
            try TidePageCodec.decode(Data(unknownAction.utf8))
        }
        let unknownComponent = text.replacingOccurrences(of: "flipDeck", with: "runScript")
        #expect(throws: TidePageFailure.self) {
            try TidePageCodec.decode(Data(unknownComponent.utf8))
        }
    }

    @Test("limits and field ranges reject documents before they can be installed")
    func limitsAndRanges() throws {
        var badColor = TidePageCodec.official()
        badColor.appearance.accent = "red"
        #expect(throws: TidePageFailure.self) { try TidePageCodec.validate(badColor) }

        var badStart = TidePageCodec.official()
        badStart.startPage = 9
        #expect(throws: TidePageFailure.self) { try TidePageCodec.validate(badStart) }

        var duplicatePage = TidePageCodec.official()
        duplicatePage.pages[1].id = duplicatePage.pages[0].id
        #expect(throws: TidePageFailure.self) { try TidePageCodec.validate(duplicatePage) }

        var badJump = TidePageCodec.official()
        badJump.pages[0].components = [
            TideComponent(kind: .actionButton, title: "跳转", action: .goToPage(5))
        ]
        #expect(throws: TidePageFailure.self) { try TidePageCodec.validate(badJump) }

        var badSearch = TidePageCodec.official()
        badSearch.pages[0].components = [
            TideComponent(kind: .searchBar, limit: 9)
        ]
        #expect(throws: TidePageFailure.self) { try TidePageCodec.validate(badSearch) }

        var badCard = TidePageCodec.official()
        badCard.pages[2].components = [
            TideComponent(kind: .posterGrid, source: .history, modules: [], limit: 12,
                          card: TideCardStyle(columns: 2, span: 3, ratio: 0.72,
                                              text: 0, radius: 14, gap: 10))
        ]
        #expect(throws: TidePageFailure.self) { try TidePageCodec.validate(badCard) }

        var deep = TideComponent(kind: .text, text: "底")
        for _ in 0..<9 {
            deep = TideComponent(kind: .vstack, children: [deep], gap: 4)
        }
        var tooDeep = TidePageCodec.official()
        tooDeep.pages[0].components = [deep]
        #expect(throws: TidePageFailure.self) { try TidePageCodec.validate(tooDeep) }

        #expect(throws: TidePageFailure.self) {
            try TidePageCodec.decode(Data(repeating: 0x20, count: TidePageDocument.maximumBytes + 1))
        }
    }

    @Test("the restricted six-field expression accepts the prototype grammar and rejects escapes")
    func styleExpression() throws {
        let sample = """
        // 潮间拼贴
        (i, type, width) => ({
          columns: width < 350 ? 2 : 3,
          span: i % 4 === 0 ? 2 : 1,
          ratio: i % 4 === 0 ? 1.65 : 0.78,
          text: i % 3 === 0 ? 1 : 0,
          radius: type === 1 ? 8 : 18,
          gap: 10
        })
        """
        try TideStyleExpression.validate(sample)
        let narrow = try TideStyleExpression.evaluate(sample, type: 0, width: 320)
        let wide = try TideStyleExpression.evaluate(sample, type: 1, width: 390)
        #expect(narrow.count == 9)
        #expect(narrow[0].columns == 2)
        #expect(narrow[0].span == 2)
        #expect(wide[0].columns == 3)
        #expect(wide[0].radius == 8)

        for rejected in ["fetch('https://example.com')", "while (true) {}",
                         "(i, type, width) => ({columns: 1, span: 1, ratio: 1, text: 0, radius: 1, gap: 4, extra: 1})",
                         "(i, type, width) => ({columns: 5, span: 1, ratio: 1, text: 0, radius: 1, gap: 4})",
                         "(i, type, width) => ({columns: 1, span: 1, ratio: 1 / 0, text: 0, radius: 1, gap: 4})"] {
            #expect(throws: TidePageFailure.self) {
                try TideStyleExpression.evaluate(rejected, type: 0, width: 390)
            }
        }
        #expect(throws: TidePageFailure.self) {
            try TideStyleExpression.validate(String(repeating: "x", count: TideStyleExpression.maximumBytes + 1))
        }
    }

    @MainActor
    @Test("presentation hints and packages are optional, validated and mergeable")
    func presentationAndPackages() throws {
        var document = TidePageCodec.official()
        document.presentation = TidePresentationSpec(detail: TideSurfaceSpec(mode: .immersive),
                                                      reader: TideSurfaceSpec(mode: .compact),
                                                      player: TideSurfaceSpec(mode: .immersive),
                                                      navigation: TideNavigationSpec(hidesTabBar: true))
        let encoded = try TidePageCodec.encode(document)
        #expect(try TidePageCodec.decode(encoded).presentation?.reader.mode == .compact)

        // Older documents without presentation still decode.
        let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        var old = object ?? [:]
        old.removeValue(forKey: "presentation")
        let oldData = try JSONSerialization.data(withJSONObject: old)
        #expect(try TidePageCodec.decode(oldData).presentation == nil)

        let package = try TidePageCodec.package(for: document, pageIDs: ["history"])
        #expect(package.pages.map(\.id) == ["history"])
        let packageData = try TidePagePackageCodec.encode(package)
        #expect(try TidePagePackageCodec.decode(packageData).pages.count == 1)

        let directory = FileManager.default.temporaryDirectory
            .appending(path: "tide-package-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TidePageStore(directory: directory)
        let target = try store.copy(TidePageCodec.official(), name: "目标")
        let merged = try store.importPackage(packageData, into: target.id)
        #expect(merged.pages.contains { $0.id == "history" })
        #expect(merged.pages.count == target.pages.count)
        #expect(store.userDocuments.contains { $0.id == target.id })
        #expect(throws: TidePageFailure.self) {
            try store.importPackage(Data("bad".utf8), into: target.id)
        }
        #expect(store.userDocuments.contains { $0.id == target.id })
    }

    @Test("copies and blank pages get editable user ids without changing the original")
    func copiesAndBlank() throws {
        let official = TidePageCodec.official()
        let copy = TidePageCodec.copy(of: official, id: TidePageCodec.newUserID(), name: "我的汐页")
        #expect(copy.id != official.id)
        #expect(copy.id.hasPrefix("user."))
        #expect(copy.name == "我的汐页")
        #expect(copy.author == nil)
        #expect(official.name == "汐页")
        try TidePageCodec.validate(copy)
        try TidePageCodec.validate(TidePageCodec.blank())
    }

    @Test("catalog filtering uses real progress and favorites and removes completed works from continue")
    func catalogFiltering() {
        let reading = TidePageWork(id: "comic.a/1", kind: .comic, itemID: "1", title: "在读",
                                   sourceKey: "a", progress: 0.4, updatedAt: 100, isFavorite: false)
        let finished = TidePageWork(id: "comic.a/2", kind: .comic, itemID: "2", title: "读完",
                                    sourceKey: "a", progress: 1, updatedAt: 200, isFavorite: true)
        let watching = TidePageWork(id: "video.b/3", kind: .video, itemID: "3", title: "在看",
                                    sourceKey: "b", progress: 0.5, updatedAt: 300, isFavorite: true)
        let shelfOnly = TidePageWork(id: "novel.c/4", kind: .novel, itemID: "4", title: "收藏",
                                     sourceKey: "c", progress: 0, isFavorite: true)
        let catalog = TidePageCatalog(works: [watching, finished, reading, shelfOnly])

        let continueReading = catalog.works(for: .continueReading, modules: [])
        #expect(continueReading.map(\.title) == ["在读"])
        let continueWatching = catalog.works(for: .continueWatching, modules: [])
        #expect(continueWatching.map(\.title) == ["在看"])
        let favorites = catalog.works(for: .favorites, modules: [])
        #expect(favorites.map(\.title) == ["在看", "读完", "收藏"])
        #expect(favorites.contains { $0.kind == .video })
        #expect(favorites.contains { $0.kind == .novel })
        let union = catalog.works(for: .all, modules: [.favorite, .resume], limit: 24)
        #expect(Set(union.map(\.title)) == Set(["在读", "读完", "在看", "收藏"]))
        #expect(union.count == 4)
        let limited = catalog.works(for: .all, modules: [.recommend], limit: 2)
        #expect(limited.map(\.title) == ["在看", "读完"])
        let completedHistory = catalog.works(for: .history, modules: [])
        #expect(completedHistory.contains { $0.title == "读完" })
        #expect(completedHistory.map(\.title) == ["在看", "读完", "在读"])
        let library = catalog.works(for: .library, modules: [])
        #expect(library.contains { $0.title == "读完" })
        // Catching up is not finishing: a followed work with progress stays in
        // favourites and the mixed source until it is actually complete.
        let caughtUp = TidePageWork(id: "comic.a/5", kind: .comic, itemID: "5", title: "追到最新",
                                    sourceKey: "a", progress: 0.8, updatedAt: 400,
                                    isFavorite: true, isFollowing: true)
        let caughtUpCatalog = TidePageCatalog(works: [caughtUp])
        #expect(caughtUpCatalog.works(for: .all, modules: []).map(\.title) == ["追到最新"])
        #expect(caughtUpCatalog.works(for: .continueReading, modules: []).map(\.title) == ["追到最新"])
        #expect(!caughtUp.isCompleted)
        #expect(finished.isCompleted)
        #expect(reading.actionTitle == "继续阅读")
        #expect(finished.actionTitle == "重新阅读")
        #expect(watching.actionTitle == "继续观看")
    }
}

@Suite("TidePageStore")
@MainActor
struct TidePageStoreTests {
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "tide-page-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private func cleanup(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    @Test("a fresh store keeps the legacy home and still offers the official page")
    func freshStore() {
        let directory = temporaryDirectory()
        defer { cleanup(directory) }
        let store = TidePageStore(directory: directory)
        #expect(store.applied == nil)
        #expect(store.appliedTitle == "原首页")
        #expect(store.allDocuments.first?.id == TidePageDocument.officialID)
        #expect(store.userDocuments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "active.json").path))
    }

    @Test("applying the official page survives a relaunch")
    func applyOfficialPersists() throws {
        let directory = temporaryDirectory()
        defer { cleanup(directory) }
        let store = TidePageStore(directory: directory)
        try store.applyOfficial()
        #expect(store.applied == TidePageCodec.official())
        let reopened = TidePageStore(directory: directory)
        #expect(reopened.applied == TidePageCodec.official())
        #expect(reopened.recoveryNote == nil)
        #expect(reopened.lastError == nil)
    }

    @Test("copy, edit, save and apply keep the official page untouched and persist")
    func copyEditApply() throws {
        let directory = temporaryDirectory()
        defer { cleanup(directory) }
        let store = TidePageStore(directory: directory)
        let copy = try store.copy(TidePageCodec.official(), name: "我的首页")
        #expect(copy.id != TidePageDocument.officialID)
        #expect(store.userDocuments.map(\.id) == [copy.id])
        #expect(store.applied == nil)

        var edited = copy
        edited.name = "我的首页 2"
        edited.pages[0].components[0].title = "新页眉"
        let applied = try store.applyUser(edited)
        #expect(applied == edited)
        #expect(store.applied == edited)
        #expect(store.official.pages[0].components[0].title == "汐页")

        let reopened = TidePageStore(directory: directory)
        #expect(reopened.applied == edited)
        #expect(reopened.userDocuments.first?.name == "我的首页 2")
        #expect(reopened.userDocuments.first?.pages[0].components[0].title == "新页眉")
    }

    @Test("invalid imports and saves leave the last applied page and installed files alone")
    func invalidInputKeepsLastValid() throws {
        let directory = temporaryDirectory()
        defer { cleanup(directory) }
        let store = TidePageStore(directory: directory)
        try store.applyOfficial()
        let before = store.userDocuments

        #expect(throws: TidePageFailure.self) {
            try store.importDocument(Data("not json".utf8), apply: true)
        }
        #expect(store.applied == TidePageCodec.official())
        #expect(store.userDocuments == before)

        var invalid = TidePageCodec.official()
        invalid.id = TidePageCodec.newUserID()
        invalid.name = ""
        #expect(throws: TidePageFailure.self) { try store.applyUser(invalid) }
        #expect(store.applied == TidePageCodec.official())
        #expect(store.userDocuments == before)
    }

    @Test("importing the same file twice creates two user copies instead of overwriting")
    func importCollisions() throws {
        let directory = temporaryDirectory()
        defer { cleanup(directory) }
        let store = TidePageStore(directory: directory)
        let data = try store.export(TidePageCodec.official())
        let first = try store.importDocument(data)
        let second = try store.importDocument(data, apply: true)
        #expect(first.id != TidePageDocument.officialID)
        #expect(second.id != TidePageDocument.officialID)
        #expect(first.id != second.id)
        #expect(store.userDocuments.count == 2)
        #expect(store.applied?.id == second.id)
        let roundTrip = try store.export(first)
        #expect(try TidePageCodec.decode(roundTrip) == first)
    }

    @Test("a corrupt active page falls back to the previous valid version")
    func corruptActiveFallsBack() throws {
        let directory = temporaryDirectory()
        defer { cleanup(directory) }
        let store = TidePageStore(directory: directory)
        try store.applyOfficial()
        let copy = try store.copy(TidePageCodec.official(), name: "第二版")
        try store.applyUser(copy)
        let active = directory.appending(path: "active.json")
        try Data("corrupt".utf8).write(to: active, options: .atomic)

        let recovered = TidePageStore(directory: directory)
        #expect(recovered.applied == TidePageCodec.official())
        #expect(recovered.recoveryNote != nil)

        let previous = directory.appending(path: "active.previous.json")
        try Data("also corrupt".utf8).write(to: previous, options: .atomic)
        let broken = TidePageStore(directory: directory)
        #expect(broken.applied == nil)
        #expect(broken.lastError != nil)
        #expect(broken.allDocuments.first?.id == TidePageDocument.officialID)

        broken.resetToOfficial()
        #expect(broken.applied == TidePageCodec.official())
        #expect(broken.lastError == nil)
    }

    @Test("deleting an applied user page returns to the legacy home and removes its file")
    func removeAppliedUser() throws {
        let directory = temporaryDirectory()
        defer { cleanup(directory) }
        let store = TidePageStore(directory: directory)
        let copy = try store.copy(TidePageCodec.official(), name: "临时")
        try store.applyUser(copy)
        store.remove(copy)
        #expect(store.applied == nil)
        #expect(store.userDocuments.isEmpty)
        #expect(TidePageStore(directory: directory).applied == nil)
        // The official page cannot be removed.
        store.remove(store.official)
        #expect(store.allDocuments.first?.id == TidePageDocument.officialID)
    }

    @Test("one-click recovery restores the official page and legacy home can be restored")
    func recovery() throws {
        let directory = temporaryDirectory()
        defer { cleanup(directory) }
        let store = TidePageStore(directory: directory)
        try store.applyOfficial()
        store.restoreLegacyHome()
        #expect(store.applied == nil)
        #expect(TidePageStore(directory: directory).applied == nil)
        store.resetToOfficial()
        #expect(store.applied?.id == TidePageDocument.officialID)
        #expect(TidePageStore(directory: directory).applied?.id == TidePageDocument.officialID)
    }

    @Test("two profile directories stay isolated")
    func profileIsolation() throws {
        let a = temporaryDirectory()
        let b = temporaryDirectory()
        defer { cleanup(a); cleanup(b) }
        let first = TidePageStore(directory: a)
        let second = TidePageStore(directory: b)
        let copy = try first.copy(TidePageCodec.official(), name: "A 的界面")
        try first.applyUser(copy)
        #expect(first.applied?.name == "A 的界面")
        #expect(second.applied == nil)
        #expect(second.userDocuments.isEmpty)
        #expect(TidePageStore(directory: a).applied?.id == copy.id)
        #expect(TidePageStore(directory: b).applied == nil)
    }

    @Test("a broken file in the pages directory is skipped instead of hiding good pages")
    func skipsBrokenInstalledFile() throws {
        let directory = temporaryDirectory()
        defer { cleanup(directory) }
        let store = TidePageStore(directory: directory)
        let copy = try store.copy(TidePageCodec.official(), name: "有效")
        let pages = directory.appending(path: "pages", directoryHint: .isDirectory)
        try Data("broken".utf8).write(to: pages.appending(path: "broken.json"), options: .atomic)
        let reopened = TidePageStore(directory: directory)
        #expect(reopened.userDocuments.map(\.id) == [copy.id])
    }
}
