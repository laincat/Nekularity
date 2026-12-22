import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Source prompts during a profile switch")
struct SourcePromptQueueTests {
    private struct Prompt: Sendable {
        let name: String
        let reply: @MainActor (String?) -> Void
    }

    /// A task signals from inside the continuation builder. No timers, UI,
    /// network, cookie jar or real WebView are needed to control ordering.
    @MainActor private final class Fixture {
        var presented: [String] = []
        var cancelled: [String] = []
        var completed: [String] = []
        lazy var queue = SourcePromptQueue<Prompt> { [weak self] prompt in
            self?.presented.append(prompt.name)
        }

        func enqueue(_ name: String) async -> Task<String?, Never> {
            let (stream, ready) = AsyncStream<Void>.makeStream()
            let task = Task { @MainActor in
                defer { self.completed.append(name) }
                let result: String? = await self.queue.request(onCancel: { self.cancelled.append(name) }) { reply in
                    ready.finish()
                    return Prompt(name: name, reply: reply)
                }
                ready.finish()
                return result
            }
            var iterator = stream.makeAsyncIterator()
            _ = await iterator.next()
            return task
        }
    }

    @Test func switchDrainsCurrentAndTwoQueuedRequestsAndRejectsLateWork() async throws {
        let fixture = Fixture()
        let queue = fixture.queue
        let first = await fixture.enqueue("dialog")
        let old = try #require(queue.current)
        let second = await fixture.enqueue("text")
        let third = await fixture.enqueue("choice")
        queue.showMessage("old")
        queue.showLoading(id: 7)
        #expect(queue.toast == "old" && queue.loading == [7])
        queue.suspend()
        queue.suspend()
        old.kind.reply("late")
        queue.cancel(id: old.id)
        #expect(!queue.accepting && queue.current == nil)
        #expect(queue.toast == nil && queue.loading.isEmpty)
        #expect(fixture.presented == ["dialog"])
        #expect(fixture.cancelled == ["dialog", "text", "choice"])
        for task in [first, second, third] {
            let result = await task.value
            #expect(result == nil)
        }
        #expect(fixture.completed.sorted() == ["choice", "dialog", "text"])
        queue.showMessage("too late")
        queue.showLoading(id: 9)
        let blocked: Int? = await queue.request { _ in
            Issue.record("A suspended queue constructed a new prompt")
            return Prompt(name: "blocked", reply: { _ in })
        }
        #expect(blocked == nil && queue.current == nil && queue.toast == nil && queue.loading.isEmpty)
    }

    @Test func verificationCancellationAndOldSheetCannotAdvanceRestoredQueue() async throws {
        let fixture = Fixture()
        let queue = fixture.queue
        let dialog = await fixture.enqueue("dialog")
        let first = try #require(queue.current)
        let verify = await fixture.enqueue("verification")
        let queued = await fixture.enqueue("queued verification")
        #expect(fixture.presented == ["dialog"])
        first.kind.reply("accepted")
        first.kind.reply("duplicate")
        queue.cancel(id: first.id)
        let verifying = try #require(queue.current)
        #expect(verifying.kind.name == "verification")
        #expect(fixture.presented == ["dialog", "verification"])
        queue.suspend()
        queue.resumeAfterFailedSwitch()
        let fresh = await fixture.enqueue("fresh")
        let following = await fixture.enqueue("following")
        let current = try #require(queue.current)
        // An old WebView has returned after cancellation and the old sheet
        // has delivered both its binding setter and onDisappear callback.
        verifying.kind.reply("late clearance")
        queue.cancel(id: verifying.id)
        queue.cancel(id: verifying.id)
        #expect(queue.current?.id == current.id)
        #expect(fixture.cancelled == ["verification", "queued verification"])
        #expect(fixture.presented == ["dialog", "verification", "fresh"])
        current.kind.reply("ok")
        current.kind.reply("twice")
        let next = try #require(queue.current)
        queue.cancel(id: next.id)
        queue.cancel(id: next.id)
        let answers = await [dialog.value, verify.value, queued.value, fresh.value, following.value]
        #expect(answers == ["accepted", nil, nil, "ok", nil])
        #expect(fixture.cancelled == ["verification", "queued verification", "following"])
        #expect(fixture.completed.count == 5 && queue.current == nil)
    }

    @Test(arguments: [false, true])
    func duplicateDismissalsAndLateBindingWritesStayWithTheOriginalSheet(_ callbackFirst: Bool) async throws {
        let fixture = Fixture()
        let queue = fixture.queue
        let choice = await fixture.enqueue("choice")
        let text = await fixture.enqueue("text")
        let follow = await fixture.enqueue("follow")
        let first = try #require(queue.presentation())
        first.item.kind.reply("second")
        first.hide()
        first.didDismiss()
        #expect(first.finish())
        let note = try #require(queue.presentation())
        first.hide()
        #expect(!first.finish())
        #expect(note.isPresented && queue.current?.id == note.item.id)

        // Exercise both callback orders, including duplicates before and
        // after the host for the following request has mounted.
        if callbackFirst { note.didDismiss() } else { note.hide() }
        #expect(!note.finish() && queue.current?.id == note.item.id)
        note.hide()
        note.didDismiss()
        #expect(queue.current?.id == note.item.id && !note.isPresented)
        #expect(note.finish())
        let next = try #require(queue.presentation())
        #expect(next.item.kind.name == "follow" && next.isPresented)
        #expect(!next.finish(), "A visible host has no pending dismissal to acknowledge")
        note.hide()
        note.didDismiss()
        #expect(!note.finish())
        note.item.kind.reply("late")
        queue.cancel(id: note.item.id)
        #expect(next.isPresented && queue.current?.id == next.item.id)
        next.item.kind.reply("continue")
        next.hide()
        next.didDismiss()
        #expect(next.finish())
        let results = await [choice.value, text.value, follow.value]
        #expect(results == ["second", nil, "continue"])
        #expect(fixture.cancelled == ["text"] && fixture.completed.count == 3)
        #expect(queue.current == nil)
    }

    @Test func oldPresentationCannotDismissANewRequestAfterRollback() async throws {
        let fixture = Fixture()
        let queue = fixture.queue
        let verify = await fixture.enqueue("verify")
        let old = try #require(queue.presentation())
        queue.suspend()
        queue.resumeAfterFailedSwitch()
        let retry = await fixture.enqueue("retry")
        old.hide()
        old.didDismiss()
        #expect(old.finish())
        let fresh = try #require(queue.presentation())
        #expect(!old.finish() && fresh.isPresented)
        old.item.kind.reply("late")
        fresh.item.kind.reply("verified")
        let results = await [verify.value, retry.value]
        #expect(results == [nil, "verified"] && fixture.cancelled == ["verify"])
        #expect(fixture.completed.count == 2 && queue.current == nil)
    }

    @Test func cancellationBeforeVerificationStartsNeverPresentsIt() async throws {
        let fixture = Fixture()
        let active = await fixture.enqueue("choice")
        let queued = await fixture.enqueue("verification")
        queued.cancel()
        let cancelled = await queued.value
        #expect(cancelled == nil)
        let first = try #require(fixture.queue.current)
        first.kind.reply("answer")
        let answer = await active.value
        #expect(answer == "answer")
        #expect(fixture.presented == ["choice"])
        #expect(fixture.cancelled == ["verification"])
        #expect(fixture.queue.current == nil)
    }

    @Test func verificationCancelledDuringPreparationNeverLoadsOrWaitsAgain() async {
        let verification = VerificationWait()
        var stops = 0
        verification.finish(nil) { stops += 1 }
        let result = await verification.wait { Issue.record("cancelled verification started loading") }
        verification.finish(VerificationOutcome(userAgent: "late")) { stops += 1 }
        #expect(verification.finished && result == nil && stops == 1)
    }

    @Test func switchingEndsBothTheVerificationAndHostWaitExactlyOnce() async throws {
        let verification = VerificationWait()
        let (signal, started) = AsyncStream<Void>.makeStream()
        var stops = 0
        let queue = SourcePromptQueue<Prompt> { prompt in
            Task { @MainActor in
                let result = await verification.wait { started.finish() }
                prompt.reply(result?.userAgent)
            }
        }
        let host = Task { @MainActor () -> String? in
            await queue.request(onCancel: { verification.finish(nil) { stops += 1 } }) {
                Prompt(name: "verify", reply: $0)
            }
        }
        var iterator = signal.makeAsyncIterator()
        _ = await iterator.next()
        let presented = try #require(queue.current)
        queue.suspend()
        verification.finish(VerificationOutcome(userAgent: "late")) { stops += 1 }
        queue.cancel(id: presented.id)
        let result = await host.value
        #expect(result == nil && verification.finished && stops == 1)
        #expect(queue.current == nil && !queue.accepting)
    }

    @Test func successfulVerificationIgnoresDuplicateCompletion() async {
        let verification = VerificationWait()
        var stops = 0
        let value = await verification.wait {
            verification.finish(VerificationOutcome(userAgent: "fixture")) { stops += 1 }
            verification.finish(nil) { stops += 1 }
        }
        #expect(value?.userAgent == "fixture" && stops == 1)
    }

    @Test func successfulSwitchKeepsOldCenterClosedAndNewCenterIndependent() async throws {
        let old = Fixture(), next = Fixture()
        let pending = await old.enqueue("old")
        let stale = try #require(old.queue.current)
        old.queue.suspend()
        let active = await next.enqueue("new")
        let fresh = try #require(next.queue.current)
        next.queue.showMessage("new message")
        next.queue.showLoading(id: 42)
        old.queue.hideLoading(id: 42)
        old.queue.showMessage("stale")
        old.queue.showLoading(id: 1)
        stale.kind.reply("old response")
        next.queue.cancel(id: stale.id)
        #expect(!old.queue.accepting && old.queue.loading.isEmpty && old.queue.toast == nil)
        #expect(next.queue.current?.id == fresh.id && next.queue.toast == "new message" && next.queue.loading == [42])
        fresh.kind.reply("new response")
        next.queue.hideLoading(id: 42)
        #expect(next.queue.loading.isEmpty)
        next.queue.suspend()
        let results = await [pending.value, active.value]
        #expect(results == [nil, "new response"])
    }
}
