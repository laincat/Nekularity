import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Active profile reminders", .timeLimit(.minutes(1)))
struct AiringProfileTests {
    @MainActor private final class Center: AiringReminderCenter {
        var pending = ["other": "Other", "airing:tmdb/7": "Legacy", "airing.v2:unknown": "Unrelated"]
        var asks = 0
        var granted = true
        var hold = false
        let entered = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
        func requestAuthorisation() async throws -> Bool { asks += 1; return granted }
        func isAuthorised() async -> Bool { granted }
        func pendingIDs() async -> [String] { Array(pending.keys) }
        func remove(_ ids: [String]) { for id in ids { pending[id] = nil } }
        func add(_ item: PlannedReminder) async throws {
            if hold {
                hold = false
                entered.continuation.finish()
                for await _ in release.stream { break }
            }
            pending[item.id] = item.title
        }
    }

    private func plan(_ name: String) -> [PlannedReminder] {
        [.init(id: "tmdb/7", title: name, body: "Episode", fireAt: Date().addingTimeInterval(86400))]
    }

    @Test func candidatesDoNothingUntilCommitAndOnlyCurrentChoiceRestoresWithoutPrompting() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
        defer { prefs.removePersistentDomain(forName: root.lastPathComponent); try? FileManager.default.removeItem(at: root) }
        let profiles = ProfileStore(support: root, defaults: prefs)
        let a = profiles.activeID, b = try profiles.create(name: "B").id
        let center = Center(), legacy = center.pending
        let owner = AiringReminderCoordinator(center: center)
        let original = owner.prepare(directory: profiles.activeDirectory)
        await owner.activate(original) { Issue.record("Disabled profile planned"); return [] }.value
        await original.start(.enable) { plan("A") }.value
        let key = "airing.v2:\(a):tmdb/7"
        #expect(original.enabled && center.pending[key] == "A")
        let before = center.pending
        do {
            let _: Bool = try await profiles.prepareSwitch(to: b, flush: {}) { root, _ in
                let candidate = owner.prepare(directory: root)
                await candidate.start(.enable) { plan("Wrong") }.value
                throw CancellationError()
            }
        } catch is CancellationError {}
        #expect(profiles.activeID == a && center.pending == before && center.asks == 1)
        let second = try await profiles.prepareSwitch(to: b, flush: {}) { root, _ in owner.prepare(directory: root) }
        #expect(center.pending == before)
        await owner.activate(second) { Issue.record("Unexpected plan"); return [] }.value
        #expect(!second.enabled && center.pending == legacy)
        await original.start(.sync) { plan("Late") }.value
        #expect(center.pending == legacy)
        await second.start(.enable) { plan("B") }.value
        #expect(center.pending["airing.v2:\(b):tmdb/7"] == "B")
        let back = try await profiles.prepareSwitch(to: a, flush: {}) { root, _ in owner.prepare(directory: root) }
        await owner.activate(back) { plan("A2") }.value
        #expect(back.enabled && center.asks == 2 && center.pending[key] == "A2")
        #expect(center.pending.count == legacy.count + 1)
        await original.start(.cancelAll) { [] }.value
        #expect(center.pending[key] == "A2" && back.pending == 1)
        await back.start(.cancelAll) { [] }.value
        let cold = AiringReminderCoordinator(center: center)
        let off = cold.prepare(directory: profiles.activeDirectory)
        await cold.activate(off) { Issue.record("Unexpected plan"); return [] }.value
        #expect(!off.enabled && center.pending == legacy)
        center.granted = false
        profiles.activate(b)
        let denied = cold.prepare(directory: profiles.activeDirectory)
        await cold.activate(denied) { Issue.record("Missing permission"); return [] }.value
        #expect(denied.enabled && !denied.authorised && center.asks == 2 && center.pending == legacy)
    }

    @Test func stalePlannerAndOldSettingsPageCannotOverrideAReopenedProfile() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = Center(), owner = AiringReminderCoordinator(center: center)
        let a = root.appending(path: "A")
        let first = owner.prepare(directory: a)
        await owner.activate(first) { [] }.value
        let entered = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
        let old = first.start(.enable) {
            entered.continuation.finish()
            for await _ in release.stream { break }
            return plan("Late")
        }
        for await _ in entered.stream { break }
        let second = owner.prepare(directory: root.appending(path: "B"))
        await owner.activate(second) { [] }.value
        let back = owner.prepare(directory: a)
        await owner.activate(back) { plan("Current") }.value
        first.update(.cancelAll)
        release.continuation.finish()
        await old.value
        #expect(center.pending["airing.v2:A:tmdb/7"] == "Current")
        #expect(back.enabled && back.pending == 1 && center.asks == 1)
        #expect(first.message == nil)
    }

    @Test func switchingDuringAddDrainsThenRemovesOnlyOwnedRequests() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = Center(), legacy = center.pending
        let owner = AiringReminderCoordinator(center: center)
        let first = owner.prepare(directory: root.appending(path: "A"))
        await owner.activate(first) { [] }.value
        center.hold = true
        let old = first.start(.enable) { plan("Old") }
        for await _ in center.entered.stream { break }
        let next = owner.prepare(directory: root.appending(path: "B"))
        let switched = owner.activate(next) { [] }
        center.release.continuation.finish()
        await old.value
        await switched.value
        #expect(center.pending == legacy && next.pending == 0 && !next.enabled)
        #expect(first.message == nil && center.asks == 1)
    }
}
