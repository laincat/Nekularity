import Foundation
import Observation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Authoritative watchlist snapshots and mixed undo")
struct WatchlistCatalogTests {
    @MainActor private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let prefs: UserDefaults
        let profiles: ProfileStore
        init() {
            prefs = UserDefaults(suiteName: root.lastPathComponent)!
            profiles = ProfileStore(support: root, defaults: prefs)
        }
        func cleanup() {
            prefs.removePersistentDomain(forName: root.lastPathComponent)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private final class Signal: @unchecked Sendable {
        private let lock = NSLock()
        private var marked = false
        var value: Bool { lock.withLock { marked } }
        func mark() { lock.withLock { marked = true } }
    }

    private func data(_ names: [String]) -> Data {
        let rows = names.map { #"{"key":"src","id":"\#($0.prefix(1))","title":"\#($0)","extra":9007199254740993}"# }
        return Data(("[" + rows.joined(separator: ",") + "]").utf8)
    }

    @Test func equalLengthChangesAreObservedAndFailureDoesNotPublish() throws {
        let f = Fixture()
        defer { f.cleanup() }
        let store = f.profiles
        let a = store.activeID, mirror = "videoWatchlist." + a
        let initial = store.watchlistSnapshot
        #expect(initial.profile == a && initial.data == nil)
        let first = try store.commitWatchlist(data(["x1"]), expecting: initial)
        let signal = Signal()
        withObservationTracking { _ = store.watchlistSnapshot } onChange: { signal.mark() }
        store.watchlistWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try store.commitWatchlist(data(["x2"]), expecting: first) }
        #expect(!signal.value && store.watchlistSnapshot == first && f.prefs.data(forKey: mirror) == first.data)
        let file = store.activeDirectory.appending(path: "video-watchlist.json")
        #expect(try Data(contentsOf: file) == first.data)
        store.watchlistWriter = nil
        try store.commitWatchlist(data(["x2"]), profile: a)
        let second = store.watchlistSnapshot
        #expect(signal.value && first.data?.count == second.data?.count && first != second)
        #expect(throws: CoreError.self) { try store.commitWatchlist(data([]), expecting: first) }
        f.prefs.set(data(["stale"]), forKey: mirror)
        #expect(store.watchlistSnapshot == second)
        let cold = ProfileStore(support: f.root, defaults: f.prefs)
        #expect(cold.watchlistSnapshot.data == second.data && f.prefs.data(forKey: mirror) == second.data)
        #expect(throws: CoreError.self) { try cold.commitWatchlist(data([]), expecting: second) }
    }

    @Test func legacyMirrorIsReadOnlyUntilConfirmedWriteAndUnreadableFileNeverFallsBack() throws {
        let f = Fixture()
        defer { f.cleanup() }
        let id = f.profiles.activeID
        let file = f.profiles.activeDirectory.appending(path: "video-watchlist.json")
        f.prefs.set(data(["old"]), forKey: "videoWatchlist." + id)
        let store = ProfileStore(support: f.root, defaults: f.prefs)
        #expect(store.watchlistSnapshot.data == data(["old"]))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try store.commitWatchlist(data(["old"]), expecting: store.watchlistSnapshot)
        #expect(try Data(contentsOf: file) == data(["old"]))
        let damaged = Data("broken".utf8)
        try damaged.write(to: file, options: .atomic)
        let cold = ProfileStore(support: f.root, defaults: f.prefs)
        #expect(cold.watchlistSnapshot.error != nil && cold.watchlistSnapshot.data == nil)
        #expect(throws: CoreError.self) { try cold.commitWatchlist(data([]), expecting: cold.watchlistSnapshot) }
        #expect(try Data(contentsOf: file) == damaged)
    }

    @Test func switchingBackDoesNotRevalidateOldSelectionsAndFailedSwitchPreservesThem() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let store = f.profiles
        let a = store.activeID, b = try store.create(name: "B").id
        let original = try store.commitWatchlist(data(["x"]), expecting: store.watchlistSnapshot)
        let receipt = try store.removeWatchlist(["src/x"], expecting: original)
        let empty = store.watchlistSnapshot
        do {
            let _: Bool = try await store.prepareSwitch(to: b, flush: {}) { _, _ in
                #expect(throws: CoreError.self) { try store.restoreWatchlist(receipt) }
                throw CocoaError(.fileReadCorruptFile)
            }
        } catch is CocoaError {}
        #expect(store.watchlistSnapshot == empty)
        try store.restoreWatchlist(receipt)
        let after = try store.removeWatchlist(["src/x"], expecting: store.watchlistSnapshot)
        let beforeSwitch = store.watchlistSnapshot
        let openedB = try await store.prepareSwitch(to: b, flush: {}) { root, _ in root }
        #expect(openedB == store.activeDirectory)
        #expect(store.watchlistSnapshot.profile == b && store.watchlistSnapshot.data == nil)
        #expect(throws: CoreError.self) { try store.restoreWatchlist(after) }
        let openedA = try await store.prepareSwitch(to: a, flush: {}) { root, _ in root }
        #expect(openedA == store.activeDirectory)
        #expect(beforeSwitch.data == store.watchlistSnapshot.data && beforeSwitch != store.watchlistSnapshot)
        #expect(throws: CoreError.self) { try store.restoreWatchlist(after) }
        #expect(throws: CoreError.self) { try store.commitWatchlist(data(["late"]), expecting: beforeSwitch) }
        #expect(store.watchlistSnapshot.data == data([]))
    }

    @Test func undoPreservesFrontAdditionsAndRejectsReplayedRemoval() throws {
        let f = Fixture()
        defer { f.cleanup() }
        let store = f.profiles
        let full = try store.commitWatchlist(data(["x", "y", "z"]), expecting: store.watchlistSnapshot)
        let removal = try store.removeWatchlist(["src/x", "src/y"], expecting: full)
        #expect(removal.removedKeys == ["src/x", "src/y"])
        let newer = try store.commitWatchlist(data(["x2", "z"]), expecting: store.watchlistSnapshot)
        store.watchlistWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try store.restoreWatchlist(removal) }
        #expect(store.watchlistSnapshot == newer)
        store.watchlistWriter = nil
        let restored = try store.restoreWatchlist(removal)
        #expect(restored.data == data(["x2", "y", "z"]))
        let recent = try store.removeWatchlist(["src/x"], expecting: restored)
        #expect(throws: CoreError.self) { try store.restoreWatchlist(removal) }
        #expect(store.watchlistSnapshot.data == data(["y", "z"]))
        try store.restoreWatchlist(recent)
        #expect(ProfileStore(support: f.root, defaults: f.prefs).watchlistSnapshot.data == restored.data)
    }

    @Test func unobservedDiskReplacementCannotBeOverwrittenEvenAtEqualLength() throws {
        let f = Fixture()
        defer { f.cleanup() }
        let old = try f.profiles.commitWatchlist(data(["A"]), expecting: f.profiles.watchlistSnapshot)
        let other = ProfileStore(support: f.root, defaults: f.prefs)
        let new = try other.commitWatchlist(data(["B"]), expecting: other.watchlistSnapshot)
        #expect(old.data?.count == new.data?.count)
        #expect(throws: CoreError.self) { try f.profiles.commitWatchlist(data(["C"]), expecting: old) }
        let cold = ProfileStore(support: f.root, defaults: f.prefs)
        #expect(cold.watchlistSnapshot.data == new.data)
    }

    @Test func independentReceiptsRetryOnlyTheFailedDomain() throws {
        let f = Fixture()
        defer { f.cleanup() }
        let store = f.profiles, dir = store.activeDirectory
        let comics = ShelfStore(directory: dir), novels = NovelShelfStore(directory: dir)
        let book = ShelfComic(source: "src", id: "x", title: "X")
        let novel = NovelShelfItem(source: "src", novelID: "x", title: "X")
        try comics.setFavorite(book, kept: true, expecting: comics.catalogSnapshot)
        try novels.setFavorite(novel, kept: true, expecting: novels.catalogSnapshot)
        try store.commitWatchlist(data(["x"]), expecting: store.watchlistSnapshot)
        let c = try comics.removeFromAllFolders([book], expecting: comics.catalogSnapshot)
        let n = try novels.removeSelection([novel], expecting: novels.catalogSnapshot)
        let v = try store.removeWatchlist(["src/x"], expecting: store.watchlistSnapshot)
        novels.fileWriter = { _, _ in throw CocoaError(.fileWriteNoPermission) }
        var order = ShelfUndo.RetryOrder()
        let comicError = order.attempt(.comics) { try comics.restoreFavorites(c) }
        let novelError = order.attempt(.novels) { try novels.restoreSelection(n) }
        let videoError = order.attempt(.videos) { try store.restoreWatchlist(v) }
        #expect(comicError == nil && novelError != nil && videoError == nil)
        #expect(NovelShelfStore(directory: dir).items.isEmpty)
        let before = comics.catalogSnapshot, films = store.watchlistSnapshot
        novels.fileWriter = nil
        try novels.restoreSelection(n)
        #expect(comics.catalogSnapshot == before && store.watchlistSnapshot == films)
        #expect(ShelfStore(directory: dir).folders.first?.items == [book])
        #expect(NovelShelfStore(directory: dir).items == [novel])
        #expect(ProfileStore(support: f.root, defaults: f.prefs).watchlistSnapshot.data == data(["x"]))
    }
}
