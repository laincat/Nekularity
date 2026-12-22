import Foundation
import Testing
@testable import NekularityKit

/// Only the delta closure owns this signal. Even a main-actor job queued by
/// a retained emitter must release that closure before the test can finish.
private final class DeltaLifetime: Sendable {
    let end: AsyncStream<Void>.Continuation
    init(_ end: AsyncStream<Void>.Continuation) { self.end = end }
    deinit { end.finish() }
}

@MainActor private final class SavedEmitter {
    private var emit: (@Sendable (String) -> Void)?

    func keep(_ callback: @escaping @Sendable (String) -> Void) { emit = callback }

    func send(_ piece: String) {
        guard let emit else { Issue.record("missing stream callback"); return }
        emit(piece)
    }

    func release() { emit = nil }
}

private struct NoStreamCredentials: StandardAICredentials {
    func load(vendor: String) throws -> String? { throw StandardAIError("unexpected credential read") }
    func save(vendor: String, key: String) throws { throw StandardAIError("unexpected credential write") }
    func remove(vendor: String) throws { throw StandardAIError("unexpected credential removal") }
}

@MainActor private func streamProfile() -> StandardAIProfile {
    StandardAIProfile(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString),
                      service: "stream-test", opening: UUID()) { _ in NoStreamCredentials() }
}

/// Keep the same request, profile and revision alive after completion. Starting
/// another request here would hide the bug by advancing the generation.
@MainActor
@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func terminalStreamRejectsRetainedEmitter(throwing: Bool) async {
    let runner = StandardAIRequest()
    let profile = streamProfile()
    let revision = profile.revision
    let saved = SavedEmitter()
    let released = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    var events: [String] = []
    var partial = ""
    let task = runner.startStream(in: profile, operation: { emit -> String in
        await saved.keep(emit)
        emit("before")
        if throwing { throw StandardAIError("denied") }
        return "answer"
    }, receive: { answer in
        events.append(answer)
        partial = ""
        saved.send("during-receive")
    }, delta: { [lifetime = DeltaLifetime(released.continuation)] piece in
        withExtendedLifetime(lifetime) {
            events.append(piece)
            partial += piece
        }
    }, failure: { error in
        events.append(error.localizedDescription)
        partial = ""
        saved.send("during-failure")
    })
    await task.value
    let expected = ["before", throwing ? "denied" : "answer"]
    #expect(events == expected)
    #expect(!runner.isRunning)
    saved.send("after-task")
    saved.release()
    for await _ in released.stream {}
    #expect(profile.isActive && profile.revision == revision)
    #expect(events == expected)
    #expect(partial.isEmpty)
    #expect(!runner.isRunning)

    // The screen also uses this busy flag when loading the model catalog.
    let catalog = runner.start(in: profile, operation: { ["model"] },
                               receive: { events.append(contentsOf: $0) },
                               failure: { _ in Issue.record("the catalog failed") })
    #expect(runner.isRunning && partial.isEmpty)
    await catalog.value
    #expect(events == expected + ["model"])
    #expect(!runner.isRunning)
}

/// Hold the operation open until the first real delta reaches the consumer.
/// A burst at the end must still precede the terminal callback, exactly once.
@MainActor
@Test(.timeLimit(.minutes(1)))
func streamPiecesArriveInOrder() async {
    let runner = StandardAIRequest()
    let first = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    var seen: [String] = []
    let burst = (0..<128).map { String($0) }
    let task = runner.startStream(operation: { emit in
        emit("Hel")
        for await _ in first.stream {}
        for piece in burst { emit(piece) }
        return "done"
    }, receive: { seen.append($0) }, delta: { piece in
        seen.append(piece)
        if piece == "Hel" { first.continuation.finish() }
    }, failure: { _ in Issue.record("the stream failed") })
    await task.value
    #expect(seen == ["Hel"] + burst + ["done"])
    #expect(!runner.isRunning)
}

/// Occupy the main actor until unrelated work on the same serial queue runs.
/// The deadline only breaks the old main.sync cycle so a failure can unwind.
@MainActor private final class DelegateTurn {
    private let queue = DispatchQueue(label: "standard-ai-test.delegate")
    private let entered = DispatchSemaphore(value: 0)
    private let advanced = DispatchSemaphore(value: 0)

    func exercise(_ emit: @escaping @Sendable (String) -> Void) -> Bool {
        queue.async { [entered] in
            entered.signal()
            emit("piece")
        }
        guard entered.wait(timeout: .now() + 2) == .success else {
            Issue.record("the serial delegate never started")
            return false
        }
        queue.async { [advanced] in advanced.signal() }
        return advanced.wait(timeout: .now() + 2) == .success
    }

    func cancelBurst(_ emit: @escaping @Sendable (String) -> Void, runner: StandardAIRequest) {
        queue.async { [entered] in
            for n in 0..<64 { emit(String(n)) }
            entered.signal()
            emit("overflow")
        }
        queue.async { [advanced] in advanced.signal() }
        let filled = entered.wait(timeout: .now() + 2) == .success
        runner.cancel()
        let released = advanced.wait(timeout: .now() + 2) == .success
        #expect(filled, "producer stalled before reaching capacity")
        #expect(released, "cancel did not let the delegate leave a full stream")
    }
}

@MainActor
@Test(.timeLimit(.minutes(1)))
func streamAllowsUnrelatedDelegateWorkWhileMainIsBusy() async {
    let runner = StandardAIRequest()
    let turn = DelegateTurn()
    var events: [String] = []
    let job = runner.startStream(operation: { emit in
        let advanced = await turn.exercise(emit)
        #expect(advanced, "one delta blocked the shared delegate queue on the main actor")
        return "answer"
    }, receive: { events.append($0) }, delta: { events.append($0) },
       failure: { _ in Issue.record("unexpected stream failure") })
    await job.value
    #expect(events == ["piece", "answer"])
    #expect(!runner.isRunning)
}

@MainActor
@Test(.timeLimit(.minutes(1)))
func cancellingAFullStreamReleasesTheDelegate() async {
    let runner = StandardAIRequest()
    let turn = DelegateTurn()
    var events: [String] = []
    let job = runner.startStream(operation: { emit in
        await turn.cancelBurst(emit, runner: runner)
        return "late"
    }, receive: { events.append($0) }, delta: { events.append($0) },
       failure: { _ in Issue.record("unexpected cancellation error") })
    await job.value
    #expect(job.isCancelled)
    #expect(events.isEmpty)
    #expect(!runner.isRunning)
}

/// This one-shot suspension deliberately ignores cancellation.
private actor StreamGate {
    private var pending: CheckedContinuation<Void, Never>?
    private let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))

    func hold() async {
        await withCheckedContinuation { continuation in
            pending = continuation
            started.continuation.finish()
        }
    }

    func waitForStart() async { for await _ in started.stream {} }
    func release() { pending?.resume(); pending = nil }
}

/// No scheduled drain can run during this synchronous main-actor burst.
/// Overflow must deliver the oldest piece without waiting on the main actor.
@MainActor
@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func streamMainBurstHandlesReentrantReplacement(replace: Bool) async {
    let runner = StandardAIRequest()
    let saved = SavedEmitter()
    let gate = StreamGate()
    let pieces = (0..<129).map { String($0) }
    var seen: [String] = []
    var replacement: Task<Void, Never>?
    let job = runner.startStream(operation: { emit in
        await saved.keep(emit)
        await gate.hold()
        return "answer"
    }, receive: { seen.append($0) }, delta: { piece in
        seen.append(piece)
        if replace && piece == "0" {
            replacement = runner.start(operation: { "catalog" }, receive: { seen.append($0) },
                                       failure: { _ in Issue.record("replacement failed") })
        }
    }, failure: { _ in Issue.record("the stream failed") })
    await gate.waitForStart()
    for piece in pieces { saved.send(piece) }
    #expect(seen == (replace ? ["0"] : Array(pieces.prefix(65))))
    saved.release()
    await gate.release()
    await job.value
    await replacement?.value
    #expect(seen == (replace ? ["0", "catalog"] : pieces + ["answer"]))
    #expect(!runner.isRunning)
}

/// A cancellation-insensitive producer can still invoke its callback while
/// the replacement is busy. Neither its pieces nor its finish own that state.
@MainActor
@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func aSupersededStreamIsDropped(throwing: Bool) async {
    let runner = StandardAIRequest()
    let old = SavedEmitter()
    let previous = StreamGate(), replacement = StreamGate()
    let delivered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    var seen: [String] = []
    let first = runner.startStream(operation: { emit -> String in
        await old.keep(emit)
        await old.send("old")
        for await _ in delivered.stream {}
        await previous.hold()
        emit("older")
        if throwing { throw StandardAIError("old error") }
        return "old answer"
    }, receive: { seen.append($0) }, delta: { piece in
        seen.append(piece)
        delivered.continuation.finish()
    }, failure: { _ in Issue.record("the replaced stream failed into its replacement") })
    await previous.waitForStart()
    let second = runner.startStream(operation: { emit in
        emit("new")
        await replacement.hold()
        return "answer"
    }, receive: { seen.append($0) }, delta: { seen.append($0) },
       failure: { _ in Issue.record("the replacement failed") })
    await replacement.waitForStart()
    await previous.release()
    await first.value
    #expect(first.isCancelled)
    #expect(runner.isRunning)
    old.send("after-old-task")
    old.release()
    await replacement.release()
    await second.value
    #expect(seen == ["old", "new", "answer"])
    #expect(!runner.isRunning)
}

@MainActor
@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func streamStopsAtCancellationOrRetirement(retire: Bool) async {
    let runner = StandardAIRequest()
    let profile = streamProfile()
    let gate = StreamGate()
    var events: [String] = []
    let job = runner.startStream(in: profile, operation: { emit in
        await gate.hold()
        emit("late")
        return "late answer"
    }, receive: { events.append($0) }, delta: { events.append($0) },
       failure: { _ in Issue.record("unexpected cancellation error") })
    await gate.waitForStart()
    if retire { profile.retire() } else { runner.cancel() }
    #expect(!runner.isRunning)
    #expect(job.isCancelled)
    await gate.release()
    await job.value
    #expect(events.isEmpty)
    #expect(!runner.isRunning)
}
