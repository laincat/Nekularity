import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Profile home layouts")
struct HomeProfileLayoutTests {
    private func source(_ title: String) -> HomeBlock.SourceRef {
        .init(key: "same", sourceName: "Source \(title)", index: 2, title: title)
    }

    @Test func switchingAndReopeningKeepIndependentCardsAndNeverClaimLegacyBlocks() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let defaults = try #require(UserDefaults(suiteName: root.lastPathComponent))
        defer { defaults.removePersistentDomain(forName: root.lastPathComponent); try? FileManager.default.removeItem(at: root) }
        let legacy = HomeLayout(defaults: defaults)
        legacy.add(source("Legacy"))
        let original = try #require(defaults.data(forKey: "homeBlocksV2"))
        let profiles = ProfileStore(support: root, defaults: defaults)
        let a = profiles.activeID, b = try profiles.create(name: "B").id
        let first = HomeLayout(directory: profiles.activeDirectory, profiles: profiles, legacy: defaults)
        first.activate()
        let initial = first.blocks
        #expect(initial.count == HomeBlock.Template.allCases.count)
        first.add(source("A"))
        first.add(source("Duplicate"))
        first.setEnabled(.history, false)
        let block = try #require(first.blocks.last)
        first.setColumns(block, 1)
        first.moveBlock(block.id, before: initial[0].id)
        let saved = first.blocks
        #expect(saved.first?.title == "A" && saved.first?.span == 1 && saved.count == initial.count + 1)
        let second = try await profiles.prepareSwitch(to: b, flush: {}) { directory, _ in
            let candidate = HomeLayout(directory: directory, profiles: profiles)
            #expect(profiles.activeID == a && candidate.blocks == initial)
            candidate.add(source("Before commit"))
            #expect(candidate.blocks == initial)
            return candidate
        }
        second.activate()
        first.reset()
        #expect(first.blocks == saved)
        second.add(source("B"))
        second.setEnabled(.favorites, false)
        let other = second.blocks
        #expect(other.last?.title == "B" && other.last?.subtitle == "Source B")
        let reopened = try await profiles.prepareSwitch(to: a, flush: {}) { directory, _ in
            HomeLayout(directory: directory, profiles: profiles)
        }
        reopened.activate()
        #expect(reopened.blocks == saved)
        reopened.setColumns(block, 2)
        first.reset()
        #expect(first.blocks == saved && reopened.blocks.first?.span == 2)
        let cold = ProfileStore(support: root, defaults: defaults)
        let afterRestart = HomeLayout(directory: cold.activeDirectory, profiles: cold)
        afterRestart.activate()
        #expect(afterRestart.blocks == reopened.blocks)
        reopened.activate()
        reopened.reset()
        #expect(reopened.blocks == afterRestart.blocks)
        afterRestart.reset()
        #expect(afterRestart.blocks == initial)
        cold.activate(b)
        let restoredB = HomeLayout(directory: cold.activeDirectory, profiles: cold)
        restoredB.activate()
        #expect(restoredB.blocks == other)
        try cold.remove(a)
        afterRestart.add(source("Deleted"))
        #expect(!FileManager.default.fileExists(atPath: cold.directory(for: a).path))
        #expect(restoredB.blocks == other && defaults.data(forKey: "homeBlocksV2") == original)
    }

    @Test func sameDirectoryReadersCannotStealTheWriterEvenWhenReleased() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
        defer { prefs.removePersistentDomain(forName: root.lastPathComponent); try? FileManager.default.removeItem(at: root) }
        let profiles = ProfileStore(support: root, defaults: prefs)
        func read() -> HomeLayout { HomeLayout(directory: profiles.activeDirectory, profiles: profiles) }
        let home = read()
        home.activate()
        home.add(source("Mine"))
        var reader: HomeLayout? = read()
        #expect(reader?.blocks == home.blocks)
        reader?.reset()
        home.setEnabled(.history, false)
        #expect(read().visible.allSatisfy { $0.kind != .template(.history) })
        #expect(reader?.blocks.last?.title == "Mine")
        reader = nil
        home.setColumns(home.blocks[0], 1)
        #expect(read().blocks.first?.columns == 1)
        let fresh = read()
        fresh.activate()
        fresh.setColumns(fresh.blocks[0], 2)
        home.activate()
        home.reset()
        #expect(read().blocks.first?.columns == 2 && read().blocks.last?.title == "Mine")
    }

    @Test func malformedLayoutIsPreservedAndDuplicateCardsKeepTheirFirstPosition() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let defaults = try #require(UserDefaults(suiteName: root.lastPathComponent))
        defer { defaults.removePersistentDomain(forName: root.lastPathComponent); try? FileManager.default.removeItem(at: root) }
        let profiles = ProfileStore(support: root, defaults: defaults)
        let dir = profiles.activeDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "home-layout.json")
        let invalid = Data("broken".utf8)
        try invalid.write(to: file)
        let damaged = HomeLayout(directory: dir, profiles: profiles)
        damaged.activate()
        damaged.reset()
        #expect(damaged.lastError != nil)
        #expect(try Data(contentsOf: file) == invalid)
        let first = HomeBlock(source: source("First"), enabled: false, columns: 1)
        let list = [first, HomeBlock(template: .downloads), HomeBlock(source: source("Other"))]
        try JSONEncoder().encode(list).write(to: file)
        let home = HomeLayout(directory: dir, profiles: profiles)
        #expect(Array(home.blocks.prefix(2)) == Array(list.prefix(2)))
        #expect(home.blocks.count == HomeBlock.Template.allCases.count + 1)
    }

    @Test(arguments: [false, true])
    func failedOrCancelledCandidateCannotDisplaceOriginalWriter(_ cancel: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let defaults = try #require(UserDefaults(suiteName: root.lastPathComponent))
        defer { defaults.removePersistentDomain(forName: root.lastPathComponent); try? FileManager.default.removeItem(at: root) }
        let profiles = ProfileStore(support: root, defaults: defaults)
        let a = profiles.activeID, b = try profiles.create(name: "B").id
        let home = HomeLayout(directory: profiles.activeDirectory, profiles: profiles)
        home.activate()
        home.add(source("A"))
        let task = Task { @MainActor in
            try await profiles.prepareSwitch(to: b, flush: {}) { directory, _ in
                let candidate = HomeLayout(directory: directory, profiles: profiles)
                candidate.add(source("B"))
                if cancel { withUnsafeCurrentTask { $0?.cancel() } }
                else { throw CocoaError(.fileReadCorruptFile) }
                return candidate
            }
        }
        do { _ = try await task.value; Issue.record("Failed candidate committed") }
        catch { #expect(cancel ? error is CancellationError : error is CocoaError) }
        #expect(profiles.activeID == a)
        home.setEnabled(.favorites, false)
        let read = HomeLayout(directory: profiles.activeDirectory, profiles: profiles)
        #expect(read.blocks == home.blocks && read.blocks.last?.title == "A")
        #expect(!read.visible.contains { $0.kind == .template(.favorites) })
        #expect(!FileManager.default.fileExists(atPath: profiles.directory(for: b).appending(path: "home-layout.json").path))
    }
}
