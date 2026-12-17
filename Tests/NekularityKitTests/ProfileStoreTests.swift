import Foundation
import Testing

@testable import NekularityKit

@Suite("ProfileStore")
@MainActor
struct ProfileStoreTests {
    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "profiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "profile-test-\(UUID().uuidString)")!
    }

    @Test("a fresh install gets one environment, and it is the open one")
    func firstLaunch() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProfileStore(support: root, defaults: defaults())
        #expect(store.profiles.count == 1)
        #expect(store.active.name == "默认环境")
        #expect(store.activeID == store.profiles[0].id)
    }

    @Test("each environment has its own directory, and the first keeps the original Keychain service")
    func separation() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProfileStore(support: root, defaults: defaults())
        let first = store.profiles[0]
        let second = try store.create(name: "小号")

        #expect(store.directory(for: first.id) != store.directory(for: second.id))
        // The first environment must keep the name an existing sign-in is stored
        // under, or upgrading would silently sign the user out.
        #expect(store.keychainService(for: first.id) == "com.laincat.nekularity.magpie")
        #expect(store.keychainService(for: second.id) != store.keychainService(for: first.id))
    }

    @Test("opening a profile restores only its own sources and cookies")
    func environmentIsolation() async throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let profiles = ProfileStore(support: root, defaults: defaults())
        let firstID = profiles.activeID
        let first = ProfileEnvironment(profiles: profiles)
        let opened = try await SourceEnvironment(profile: first, ui: nil)
        try await opened.library.install(script: """
        class ProfileProbe extends ComicSource {
            name = "Profile Probe"; key = "profile_probe"; version = "1.0.0"
            search = { load: async () => ({ comics: [], maxPage: 1 }) }
        }
        """, origin: "test")
        let url = try #require(URL(string: "https://profile-fixture.test"))
        let partition = CookiePartition.comic("profile_probe")
        first.cookies.store(partition: partition, url: url, setCookieHeaders: ["sid=first; Max-Age=3600; Path=/"])

        let other = try profiles.create(name: "另一环境")
        profiles.activate(other.id)
        let second = try await SourceEnvironment(profile: ProfileEnvironment(profiles: profiles), ui: nil)
        #expect(second.library.comicSources.isEmpty)
        #expect(second.library.core.host.cookies.header(partition: partition, url: url) == nil)

        profiles.activate(firstID)
        let reopened = try await SourceEnvironment(profile: ProfileEnvironment(profiles: profiles), ui: nil)
        #expect(reopened.library.comicSources.map(\.key) == ["profile_probe"])
        #expect(reopened.library.core.host.cookies.header(partition: partition, url: url) == "sid=first")
    }

    @Test("switching, renaming and reopening survive a relaunch")
    func persistence() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = defaults()
        let store = ProfileStore(support: root, defaults: defaults)
        let second = try store.create(name: "小号")
        store.rename(second.id, to: "工作")
        store.activate(second.id)

        let again = ProfileStore(support: root, defaults: defaults)
        #expect(again.activeID == second.id)
        #expect(again.active.name == "工作")
        #expect(again.profiles.count == 2)
    }

    @Test("active environment deletion requires an explicit switch, and the last one cannot be deleted")
    func removal() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let preferences = defaults()
        let store = ProfileStore(support: root, defaults: preferences)
        let first = store.profiles[0]
        let second = try store.create(name: "小号")
        store.activate(second.id)
        let secondDir = store.directory(for: second.id)
        try Data("x".utf8).write(to: secondDir.appending(path: "cookies.json"))

        #expect(throws: CoreError.self) { try store.remove(second.id) }
        #expect(store.activeID == second.id && store.profiles.count == 2)
        #expect(try Data(contentsOf: secondDir.appending(path: "cookies.json")) == Data("x".utf8))
        let live = ShelfStore(directory: store.activeDirectory)
        let comic = ShelfComic(source: "test", id: "B", title: "B")
        live.record(ShelfHistory(comic: comic, page: 3))
        #expect(live.updateProgress(source: "test", id: "B", page: 5))
        live.flush()
        let restarted = ProfileStore(support: root, defaults: preferences)
        #expect(restarted.activeID == second.id)
        #expect(ShelfStore(directory: restarted.activeDirectory).entry(source: "test", id: "B")?.page == 5)
        store.activate(first.id)
        #expect(ShelfStore(directory: store.activeDirectory).entry(source: "test", id: "B") == nil)
        try store.remove(second.id)
        live.flush()
        let cold = ProfileStore(support: root, defaults: preferences)
        #expect(cold.activeID == first.id && cold.profiles.count == 1)
        #expect(store.profiles.count == 1)
        #expect(store.activeID == first.id)
        #expect(!FileManager.default.fileExists(atPath: secondDir.path), "deleting an environment must delete its files")

        // The survivor stays.
        try store.remove(first.id)
        #expect(store.profiles.count == 1)
    }

    @Test("an install from before environments keeps its data in the first one")
    func migratesLegacyFiles() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        // What the old layout left behind.
        try Data("{}".utf8).write(to: root.appending(path: "sources.json"))
        try Data("{}".utf8).write(to: root.appending(path: "cookies.json"))

        let store = ProfileStore(support: root, defaults: defaults())
        let dir = store.activeDirectory
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "sources.json").path))
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "cookies.json").path))
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "sources.json").path),
                "a migrated file must not stay at the root where nothing reads it")
    }
}
