import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Airing reminder submission receipts", .timeLimit(.minutes(1)))
struct AiringReminderSyncTests {
    @MainActor private final class Opening {
        var active = true
    }

    @MainActor private final class Gate {
        let began = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()

        func hold() async {
            began.continuation.finish()
            for await _ in release.stream { break }
        }
        func waitForStart() async { for await _ in began.stream { break } }
        func resume() { release.continuation.finish() }
    }

    @MainActor private final class Center: AiringReminderCenter {
        var pending = ["other": "unrelated", "airing.v2:standalone:tmdb/99": "obsolete"]
        var rejected = Set<String>()
        var attempted: [String] = []
        var removals: [String] = []
        var permission = true
        var requests = 0
        var reads = 0
        var ask: Gate?
        var reading: Gate?
        var writing: Gate?
        var throwOnRequest = false

        func requestAuthorisation() async throws -> Bool {
            requests += 1
            await ask?.hold()
            if throwOnRequest { throw CocoaError(.fileReadUnknown) }
            return permission
        }
        func isAuthorised() async -> Bool { permission }
        func pendingIDs() async -> [String] {
            reads += 1
            await reading?.hold()
            return Array(pending.keys)
        }
        func remove(_ ids: [String]) {
            removals += ids
            for id in ids { pending[id] = nil }
        }
        func add(_ item: PlannedReminder) async throws {
            attempted.append(item.id)
            let gate = writing
            writing = nil
            await gate?.hold()
            if rejected.contains(item.id) { throw CocoaError(.fileWriteNoPermission) }
            pending[item.id] = item.title
        }
    }

    private func item(_ id: Int, title: String = "Show") -> PlannedReminder {
        PlannedReminder(id: "tmdb/\(id)", title: title, body: "Episode", fireAt: Date(timeIntervalSince1970: 2_000_000_000))
    }

    @Test func partialFailureCountsAcceptedRequestsEvenWhenAnOldRequestRemainsPending() async {
        let center = Center()
        let sync = AiringReminderSync(center: center)
        center.pending["airing.v2:standalone:tmdb/2"] = "Prior"
        center.rejected = ["airing.v2:standalone:tmdb/2"]
        let plan = [item(1), item(2), item(3)]
        await sync.start(.enable, valid: { true }) { plan }.value
        #expect(sync.pending == 4 && sync.message == "已安排 2 条提醒，1 条未能安排，请重试")
        #expect(center.removals.isEmpty && center.pending["airing.v2:standalone:tmdb/99"] == "obsolete")
        #expect(center.pending["airing.v2:standalone:tmdb/2"] == "Prior" && center.pending["other"] == "unrelated")
        center.rejected = []
        for _ in 0..<2 {
            await sync.start(.sync, valid: { true }) { plan }.value
            #expect(sync.pending == 4 && sync.message == "已安排 3 条提醒")
            #expect(center.pending.count == 5 && center.pending["airing.v2:standalone:tmdb/2"] == "Show")
        }
        #expect(center.requests == 1)
    }

    @Test func deniedSkipsPlanningAndAllRejectedNeverClaimsSuccess() async {
        let center = Center()
        let sync = AiringReminderSync(center: center)
        center.permission = false
        await sync.start(.enable, valid: { true }) { Issue.record("Planned after denial"); return [] }.value
        #expect(!sync.authorised && sync.message == "通知权限被拒绝,提醒不会出现")
        await sync.start(.sync, valid: { true }) { Issue.record("Planned without permission"); return [] }.value
        #expect(sync.message == "还没有通知权限")
        #expect(center.reads == 0 && center.attempted.isEmpty && center.removals.isEmpty)
        center.permission = true
        center.rejected = ["airing.v2:standalone:tmdb/1", "airing.v2:standalone:tmdb/2"]
        let plan = [item(1), item(2)]
        await sync.start(.enable, valid: { true }) { plan }.value
        #expect(sync.pending == 1 && sync.message == "2 条提醒均未能安排，请重试")
        await sync.start(.sync, valid: { true }) { [] }.value
        #expect(sync.message == "本次没有新增提醒" && sync.pending == 1)
        #expect(center.pending == ["other": "unrelated", "airing.v2:standalone:tmdb/99": "obsolete"])
    }

    @Test(arguments: [false, true])
    func closingWhileRequestingPermissionRejectsLateGrantOrError(_ fail: Bool) async {
        let center = Center(), gate = Gate()
        let sync = AiringReminderSync(center: center)
        center.ask = gate
        center.throwOnRequest = fail
        let first = sync.start(.enable, valid: { true }) { Issue.record("Late permission started planning"); return [] }
        await gate.waitForStart()
        await sync.start(.cancelAll, valid: { true }) { [] }.value
        gate.resume()
        await first.value
        #expect(sync.message == "本次已取消 1 条追剧提醒" && sync.pending == 0)
        #expect(center.pending == ["other": "unrelated"] && center.attempted.isEmpty)
    }

    @Test(arguments: [false, true])
    func laterSyncOrCloseWinsAgainstAnOlderShowList(_ close: Bool) async {
        let center = Center(), gate = Gate()
        let sync = AiringReminderSync(center: center)
        let old = item(1), new = item(2)
        let first = sync.start(.enable, valid: { true }) { await gate.hold(); return [old] }
        await gate.waitForStart()
        await sync.start(close ? .cancelAll : .sync, valid: { true }) { [new] }.value
        gate.resume()
        await first.value
        let expected = close ? [String]() : ["airing.v2:standalone:tmdb/2"]
        #expect(center.attempted == expected && sync.pending == (close ? 0 : 2))
        #expect(sync.message == (close ? "本次已取消 1 条追剧提醒" : "已安排 1 条提醒"))
    }

    @Test func reopenedEnvironmentNeverRevalidatesAnOldInstance() async {
        let center = Center(), gate = Gate()
        let old = AiringReminderSync(center: center)
        let new = AiringReminderSync(center: center)
        let prior = item(1), current = item(2)
        let opening = Opening()
        let first = old.start(.enable, valid: { opening.active }) { await gate.hold(); return [prior] }
        await gate.waitForStart()
        opening.active = false
        await new.start(.enable, valid: { true }) { [current] }.value
        gate.resume()
        await first.value
        #expect(old.message == nil && old.pending == 0)
        #expect(center.attempted == ["airing.v2:standalone:tmdb/2"] && new.pending == 2)
        #expect(center.pending["other"] == "unrelated")
    }

    @Test(arguments: [false, true])
    func oldOpeningCannotPublishAnAuthorisationErrorOrRemovePendingRequests(_ asking: Bool) async {
        let center = Center(), gate = Gate()
        let sync = AiringReminderSync(center: center)
        if asking {
            center.ask = gate
            center.throwOnRequest = true
        } else {
            center.reading = gate
        }
        let opening = Opening()
        let task = sync.start(.enable, valid: { opening.active }) { [] }
        await gate.waitForStart()
        opening.active = false
        gate.resume()
        await task.value
        #expect(center.removals.isEmpty && center.attempted.isEmpty)
        #expect(center.pending["airing.v2:standalone:tmdb/99"] == "obsolete" && sync.message == nil)
    }

    @Test(arguments: [false, true])
    func laterSyncOrCancellationWaitsForAnOutstandingAdd(_ cancel: Bool) async {
        let center = Center(), gate = Gate()
        let sync = AiringReminderSync(center: center)
        let old = [item(1, title: "Old"), item(2)], new = item(1, title: "New")
        center.writing = gate
        let first = sync.start(.enable, valid: { true }) { old }
        await gate.waitForStart()
        let latest = sync.start(cancel ? .cancelAll : .sync, valid: { true }) { [new] }
        gate.resume()
        await first.value
        await latest.value
        #expect(!center.attempted.contains("airing.v2:standalone:tmdb/2"))
        #expect(center.pending["other"] == "unrelated")
        if cancel {
            #expect(center.pending.count == 1 && sync.message == "本次已取消 2 条追剧提醒")
        } else {
            #expect(center.pending.count == 3 && center.pending["airing.v2:standalone:tmdb/1"] == "New")
            #expect(sync.message == "已安排 1 条提醒")
        }
    }
}
