import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Display changes leave reminders alone", .timeLimit(.minutes(1)))
struct AiringProfileTests {
    @MainActor private final class Center: AiringReminderCenter {
        var pending = ["other": "Other", "airing:tmdb/7": "Legacy", "airing.v2:foreign:tmdb/8": "Foreign"]
        var calls: [String] = []
        var hold = false
        let entered = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
        func requestAuthorisation() async throws -> Bool { calls.append("request"); return true }
        func isAuthorised() async -> Bool { calls.append("permission"); return true }
        func pendingIDs() async -> [String] { calls.append("pending"); return Array(pending.keys) }
        func remove(_ ids: [String]) { calls.append("remove"); for id in ids { pending[id] = nil } }
        func add(_ item: PlannedReminder) async throws {
            calls.append("add")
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

    @Test func openingSwitchingAndReopeningNeverMutateSchedulesOrTheExplicitChoice() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
        defer { prefs.removePersistentDomain(forName: root.lastPathComponent); try? FileManager.default.removeItem(at: root) }
        let profiles = ProfileStore(support: root, defaults: prefs)
        let a = profiles.activeID, b = try profiles.create(name: "B").id
        let center = Center(), original = center.pending
        let owner = AiringReminderCoordinator(center: center, preferences: root)
        let first = owner.prepare(directory: profiles.activeDirectory)
        owner.activate(first) { Issue.record("Unrequested plan"); return [] }
        #expect(!first.enabled && center.calls.isEmpty && center.pending == original)
        await first.start(.enable) { plan("Chosen") }.value
        let choice = root.appending(path: "airing-enabled.json")
        let saved = try Data(contentsOf: choice)
        let snapshot = center.pending, calls = center.calls
        #expect(first.enabled && snapshot["airing.v2:\(a):tmdb/7"] == "Chosen")
        do {
            let _: Bool = try await profiles.prepareSwitch(to: b, flush: {}) { directory, _ in
                let candidate = owner.prepare(directory: directory)
                await candidate.start(.cancelAll) { [] }.value
                throw CancellationError()
            }
        } catch is CancellationError {}
        #expect(first.enabled && center.calls == calls && center.pending == snapshot)
        let next = try await profiles.prepareSwitch(to: b, flush: {}) { directory, _ in owner.prepare(directory: directory) }
        owner.activate(next) { Issue.record("Display change planned"); return [] }
        #expect(next.enabled && center.calls == calls && center.pending == snapshot)
        let back = try await profiles.prepareSwitch(to: a, flush: {}) { directory, _ in owner.prepare(directory: directory) }
        owner.activate(back) { Issue.record("Return planned"); return [] }
        await first.start(.cancelAll) { [] }.value
        #expect(back.enabled && center.calls == calls && center.pending == snapshot)
        let cold = AiringReminderCoordinator(center: center, preferences: root)
        let reopened = cold.prepare(directory: profiles.activeDirectory)
        cold.activate(reopened) { Issue.record("Restart planned"); return [] }
        #expect(reopened.enabled && center.calls == calls && center.pending == snapshot)
        #expect(try Data(contentsOf: choice) == saved)
        await reopened.start(.cancelAll) { [] }.value
        #expect(!reopened.enabled && center.pending == original)
    }

    @Test func explicitSyncDoesNotInferCancellationFromAnIncompletePlan() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = Center(), owner = AiringReminderCoordinator(center: center, preferences: root)
        let session = owner.prepare(directory: root.appending(path: "A"))
        owner.activate(session) { [] }
        await session.start(.enable) { plan("Existing") }.value
        let before = center.pending
        await session.start(.sync) { [] }.value
        #expect(center.pending == before && !center.calls.contains("remove"))
        #expect(session.pending == 1 && session.enabled)
    }

    @Test func alreadySubmittedAddIsNotUndoneWhenDisplayChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = Center(), owner = AiringReminderCoordinator(center: center, preferences: root)
        let first = owner.prepare(directory: root.appending(path: "A"))
        owner.activate(first) { [] }
        center.hold = true
        let old = first.start(.enable) { plan("Waiting") }
        for await _ in center.entered.stream { break }
        let calls = center.calls
        let next = owner.prepare(directory: root.appending(path: "B"))
        owner.activate(next) { Issue.record("Display change planned"); return [] }
        #expect(center.calls == calls && next.enabled)
        center.release.continuation.finish()
        await old.value
        #expect(center.pending["airing.v2:A:tmdb/7"] == "Waiting")
        #expect(!center.calls.contains("remove") && next.message == nil && next.pending == 0)
    }

    @Test func partialPlanAtCapacityCanRefreshButCannotEvictUnseenShows() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = Center(), owner = AiringReminderCoordinator(center: center, preferences: root)
        for id in 1...20 { center.pending["airing.v2:A:tmdb/\(id)"] = "Kept" }
        let session = owner.prepare(directory: root.appending(path: "A"))
        owner.activate(session) { [] }
        var extra = plan("Extra")[0]
        extra.id = "tmdb/21"
        let items = [extra] + plan("Updated")
        await session.start(.enable) { items }.value
        #expect(session.pending == 20 && session.message == "已安排 1 条提醒，1 条未能安排，请重试")
        #expect(center.pending["airing.v2:A:tmdb/7"] == "Updated")
        #expect(center.pending["airing.v2:A:tmdb/21"] == nil && !center.calls.contains("remove"))
    }

    @Test func failedPreferenceWriteCannotChangeChoiceOrTouchTheCenter() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = Center(), owner = AiringReminderCoordinator(center: center, preferences: root)
        let session = owner.prepare(directory: root.appending(path: "A"))
        owner.activate(session) { [] }
        await session.start(.enable) { plan("Existing") }.value
        let calls = center.calls, before = center.pending
        let file = root.appending(path: "airing-enabled.json")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        await session.start(.cancelAll) { [] }.value
        #expect(session.enabled && session.message != nil && center.calls == calls && center.pending == before)
    }
}
