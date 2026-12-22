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
        var holdRead = false
        var refuseRemoval = false
        var removals: [String] = []
        let reading = AsyncStream<Void>.makeStream(), completeRead = AsyncStream<Void>.makeStream()
        let entered = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
        func requestAuthorisation() async throws -> Bool { calls.append("request"); return true }
        func isAuthorised() async -> Bool { calls.append("permission"); return true }
        func pendingIDs() async -> [String] {
            calls.append("pending")
            if holdRead {
                holdRead = false
                reading.continuation.finish()
                for await _ in completeRead.stream { break }
            }
            return Array(pending.keys)
        }
        func remove(_ ids: [String]) {
            calls.append("remove")
            removals += ids
            if !refuseRemoval { for id in ids { pending[id] = nil } }
        }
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

    @Test(arguments: [false, true])
    func acceptedCloseKeepsItsOriginalScopeThroughAnImmediateSwitch(_ inFlight: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = Center(), owner = AiringReminderCoordinator(center: center, preferences: root)
        center.pending["airing.v2:B:tmdb/7"] = "B"
        center.pending["airing.v2:AA:tmdb/7"] = "Similar"
        center.pending["airing.v2:A:unknown/7"] = "Unknown"
        center.pending["airing.v2:A:tmdb/7:other"] = "Not a show"
        let preserved = center.pending
        let first = owner.prepare(directory: root.appending(path: "A"))
        owner.activate(first) { Issue.record("Unexpected plan"); return [] }
        center.hold = inFlight
        let add = first.start(.enable) { plan("A") }
        if inFlight { for await _ in center.entered.stream { break } }
        else { await add.value }
        let before = center.calls
        let close = first.start(.cancelAll) { Issue.record("Close invoked planner"); return [] }
        let second = owner.prepare(directory: root.appending(path: "B"))
        owner.activate(second) { Issue.record("Switch invoked planner"); return [] }
        #expect(center.calls == before && !second.enabled)
        let saved = try Data(contentsOf: root.appending(path: "airing-enabled.json"))
        #expect(try JSONDecoder().decode(Bool.self, from: saved) == false)
        center.release.continuation.finish()
        await add.value
        await close.value
        #expect(center.removals == ["airing.v2:A:tmdb/7"] && center.pending == preserved)
        #expect(second.message == nil && second.pending == 0 && first.message == nil)
    }

    @Test(arguments: [false, true])
    func closeCannotEraseTheNewSelectionForTheSameScope(_ reopen: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = Center(), owner = AiringReminderCoordinator(center: center, preferences: root)
        let a = root.appending(path: "A")
        let first = owner.prepare(directory: a)
        owner.activate(first) { [] }
        await first.start(.enable) { plan("Old") }.value
        center.pending["airing.v2:A:bangumi/9"] = "Old only"
        center.holdRead = true
        let close = first.start(.cancelAll) { [] }
        for await _ in center.reading.stream { break }
        let next = reopen ? owner.prepare(directory: a) : first
        if reopen {
            let other = owner.prepare(directory: root.appending(path: "B"))
            owner.activate(other) { [] }
            owner.activate(next) { [] }
        }
        let enable = next.start(.enable) { plan("New") }
        center.completeRead.continuation.finish()
        await close.value
        await enable.value
        #expect(next.enabled && next.pending == 1 && next.message == "已安排 1 条提醒")
        #expect(center.pending["airing.v2:A:tmdb/7"] == "New")
        #expect(center.pending["airing.v2:A:bangumi/9"] == nil)
        #expect(center.calls.filter { $0 == "remove" || $0 == "add" } == ["add", "remove", "add"])
    }

    @Test func immediateReenableCannotOvertakeAnAcceptedCloseBeforeItsTaskStarts() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = Center(), owner = AiringReminderCoordinator(center: center, preferences: root)
        let session = owner.prepare(directory: root.appending(path: "A"))
        owner.activate(session) { [] }
        center.pending["airing.v2:A:tmdb/8"] = "Old only"
        await session.start(.enable) { plan("Old") }.value
        let close = session.start(.cancelAll) { [] }
        let open = session.start(.enable) { plan("New") }
        await open.value
        await close.value
        #expect(center.removals == ["airing.v2:A:tmdb/7", "airing.v2:A:tmdb/8"])
        #expect(center.pending["airing.v2:A:tmdb/7"] == "New" && session.pending == 1)
        #expect(session.enabled && session.message == "已安排 1 条提醒")
    }

    @Test func cancellationReceiptIsScopedAndReflectsTheReadback() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let center = Center(), owner = AiringReminderCoordinator(center: center, preferences: root)
        let session = owner.prepare(directory: root.appending(path: "A"))
        owner.activate(session) { [] }
        let preserved = center.pending
        await session.start(.enable) { plan("Old") }.value
        center.refuseRemoval = true
        await session.start(.cancelAll) { [] }.value
        #expect(session.pending == 1 && session.message == "本次仍有 1 条追剧提醒未取消，请重试")
        center.refuseRemoval = false
        await session.start(.cancelAll) { [] }.value
        #expect(session.pending == 0 && session.message == "本次已取消 1 条追剧提醒")
        #expect(center.pending == preserved)
        await session.start(.cancelAll) { [] }.value
        #expect(session.message == "本次没有可取消的追剧提醒" && center.pending == preserved)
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
