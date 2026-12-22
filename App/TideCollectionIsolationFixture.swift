#if DEBUG && targetEnvironment(simulator)
import Foundation
import SwiftUI
@testable import NekularityKit

/// No AppModel, Core, widget bridge or credential services. Only the controls
/// inside TideCollection can perform a selection, retry or undo.
struct TideCollectionIsolationFixture: App {
    static let requested = ProcessInfo.processInfo.environment["NK_COLLECTION_ISOLATION"] == "1"

    var body: some Scene {
        WindowGroup { CollectionFixtureView() }
    }
}

private struct CollectionFixtureView: View {
    @State private var session: CollectionFixtureData?
    @State private var report = "starting"
    @State private var reads = 0

    var body: some View {
        VStack(spacing: 4) {
            if let session {
                NavigationStack {
                    ScrollView {
                        TideCollection(profile: session.profiles.activeID)
                            .padding(.horizontal, 16)
                    }
                }
                .environment(session.profiles)
                .environment(session.shelf)
                .environment(session.novels)
                .defaultAppStorage(session.defaults)
                Divider()
                HStack {
                    Button("Re-add") { perform("readded") { try session.readdSelection() } }
                        .accessibilityIdentifier("collection.fixture.readd")
                    Button("New comic") { perform("new comic") { try session.insertNewComic() } }
                        .accessibilityIdentifier("collection.fixture.new")
                    Button("Fault") { session.blockNovelWrites(); report = "blocked" }
                        .accessibilityIdentifier("collection.fixture.block")
                    Button("Allow") { session.allowNovelWrites(); report = "allowed" }
                        .accessibilityIdentifier("collection.fixture.allow")
                }
                .buttonStyle(.bordered)
                HStack {
                    Button("Inspect") {
                        reads += 1
                        do { report = "\(reads) " + (try session.inspect()) }
                        catch { report = "storage mismatch" }
                    }.accessibilityIdentifier("collection.fixture.inspect")
                    Button("Clean up") {
                        perform("cleaned") {
                            try session.cleanup()
                            self.session = nil
                        }
                    }.accessibilityIdentifier("collection.fixture.cleanup")
                }
                .buttonStyle(.bordered)
            }
            Text(verbatim: report).font(.caption2).lineLimit(2)
                .accessibilityIdentifier("collection.fixture.report")
        }
        .task {
            guard report == "starting" else { return }
            perform("ready") { session = try CollectionFixtureData.make() }
        }
    }

    private func perform(_ success: String, _ action: () throws -> Void) {
        do { try action(); report = success }
        catch { report = "fixture failed" }
    }
}

@MainActor private final class CollectionFixtureData {
    let defaults: UserDefaults
    let profiles: ProfileStore
    let shelf: ShelfStore
    let novels: NovelShelfStore
    private let root: URL
    private let directory: URL
    private var comicBaseline = 0
    private var novelBaseline = 0
    private var videoWrites = 0
    private var blocked = 0

    // Identical source/id pairs across all domains, and two different folder
    // records for the same comic. Every domain also has an unselected control.
    private let comic = ShelfComic(source: "probe", id: "x", title: "Comic")
    private let second = ShelfComic(source: "probe", id: "x", title: "Other copy")
    private let newer = ShelfComic(source: "probe", id: "x", title: "Revised comic")
    private let comicControl = ShelfComic(source: "probe", id: "keep", title: "Keep comic")
    private let novel = NovelShelfItem(source: "probe", novelID: "x", title: "Novel", addedAt: 10)
    private let novelControl = NovelShelfItem(source: "probe", novelID: "keep", title: "Keep novel", addedAt: 11)
    private let film = #"{"key":"probe","id":"x","title":"Film","extra":9007199254740993}"#
    private let filmControl = #"{"key":"probe","id":"keep","title":"Keep film","extra":9007199254740995}"#
    private var fullList: Data { Data("[\(film),\(filmControl)]".utf8) }
    private var controlList: Data { Data("[\(filmControl)]".utf8) }
    private var history: ShelfHistory { ShelfHistory(comic: comic, chapter: "First", chapterID: "one", page: 7, time: 23) }
    private var progress: NovelReadingProgress {
        NovelReadingProgress(source: "probe", novelID: "x", title: "Novel", chapterID: "part",
                             paragraphIndex: 12, progress: 0.5, updatedAt: 31)
    }

    static func make() throws -> CollectionFixtureData {
        let root = FileManager.default.temporaryDirectory.appending(path: "collection-" + UUID().uuidString, directoryHint: .isDirectory)
        guard let suite = UserDefaults(suiteName: root.lastPathComponent) else { throw CocoaError(.fileReadUnknown) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        do {
            return try CollectionFixtureData(root: root, suite: suite)
        } catch {
            suite.removePersistentDomain(forName: root.lastPathComponent)
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    private init(root: URL, suite: UserDefaults) throws {
        self.root = root
        defaults = suite
        profiles = ProfileStore(support: root, defaults: suite)
        directory = profiles.activeDirectory
        shelf = ShelfStore(directory: directory)
        novels = NovelShelfStore(directory: directory)
        guard !profiles.recoveryRequired, shelf.add(comic, to: "A"), shelf.add(comicControl, to: "A"),
              shelf.add(second, to: "B") else { throw CocoaError(.fileWriteUnknown) }
        shelf.record(history)
        try novels.replaceSelection(with: [novel, novelControl])
        novels.recordProgress(progress)
        try profiles.commitWatchlist(fullList, expecting: profiles.watchlistSnapshot)
        comicBaseline = shelf.diskWriteCount
        novelBaseline = novels.diskWriteCount
        profiles.watchlistWriter = { [weak self] data, file in
            try data.write(to: file, options: .atomic)
            self?.videoWrites += 1
        }
    }

    /// Recreate the exact original data, including titles, order and timestamps.
    /// Only revisions distinguish these rows from the user's old selection.
    func readdSelection() throws {
        shelf.remove(comic, from: "A")
        shelf.remove(second, from: "B")
        guard shelf.add(comic, to: "A", at: 0), shelf.add(second, to: "B"),
              novels.remove(source: novel.source, novelID: novel.novelID), novels.add(novel) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try profiles.commitWatchlist(controlList, expecting: profiles.watchlistSnapshot)
        try profiles.commitWatchlist(fullList, expecting: profiles.watchlistSnapshot)
    }

    func insertNewComic() throws {
        guard shelf.add(newer, to: "A", at: 0) else { throw CocoaError(.fileWriteUnknown) }
    }

    private struct WriteFailure: LocalizedError {
        var errorDescription: String? { "小说测试写入失败" }
    }

    func blockNovelWrites() {
        novels.fileWriter = { [weak self] _, _ in
            self?.blocked += 1
            throw WriteFailure()
        }
    }

    func allowNovelWrites() { novels.fileWriter = nil }

    /// Read the files using fresh stores without flushing or repairing the live
    /// writers. Report actual membership and counts; expectations live in XCTest.
    func inspect() throws -> String {
        let coldShelf = ShelfStore(directory: directory)
        let coldNovels = NovelShelfStore(directory: directory)
        let file = try Data(contentsOf: directory.appending(path: "video-watchlist.json"))
        guard profiles.activeDirectory == directory, !shelf.hasPendingWrites, !novels.hasPendingWrites,
              coldShelf.lastError == nil, coldNovels.lastError == nil,
              coldShelf.history == [history], shelf.history == coldShelf.history,
              coldShelf.chapterPage(source: "probe", comicID: "x", chapterID: "one") == 7,
              shelf.downloadPages == coldShelf.downloadPages,
              coldNovels.progress == [progress], novels.progress == coldNovels.progress,
              shelf.folders == coldShelf.folders, novels.items == coldNovels.items,
              coldShelf.folders.map(\.name) == ["A", "B"],
              profiles.watchlistSnapshot.data == file,
              defaults.data(forKey: "videoWatchlist." + profiles.activeID) == file else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let a = coldShelf.folders[0].items
        let b = coldShelf.folders[1].items
        let books = coldNovels.items
        guard a == [comic, comicControl] || a == [newer, comicControl] || a == [comicControl],
              b == [second] || b.isEmpty,
              books == [novel, novelControl] || books == [novelControl],
              file == fullList || file == controlList else { throw CocoaError(.fileReadCorruptFile) }
        let first = a.first == comic ? "original" : (a.first == newer ? "revised" : "absent")
        let writes = "\(shelf.diskWriteCount - comicBaseline)/\(novels.diskWriteCount - novelBaseline)/\(videoWrites)"
        return "A=\(first) B=\(b.count) N=\(books.count) V=\(file == fullList ? 2 : 1) writes=\(writes) failed=\(blocked)"
    }

    func cleanup() throws {
        novels.fileWriter = nil
        profiles.watchlistWriter = nil
        defaults.removePersistentDomain(forName: root.lastPathComponent)
        try FileManager.default.removeItem(at: root)
        guard !FileManager.default.fileExists(atPath: root.path),
              defaults.persistentDomain(forName: root.lastPathComponent)?.isEmpty != false else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
#endif
