import Foundation
import Observation

/// One bounded FIFO and at most one scheduled drain per stream. Ordinary
/// transport callbacks can return while the main actor is busy.
@MainActor
private final class StreamDelivery {
    // The condition protects all mutable fields. No client code runs under it.
    private final class Buffer: @unchecked Sendable {
        static let capacity = 64
        private let condition = NSCondition()
        private var pieces: [String] = []
        private var scheduled = false
        private var closed = false

        func append(_ piece: String) -> (wake: Bool, inline: String?) {
            condition.lock()
            defer { condition.unlock() }
            // The synchronous emit API cannot suspend. Apply backpressure only
            // at capacity. A main-thread producer must make room itself.
            while !closed && pieces.count == Self.capacity && !Thread.isMainThread {
                condition.wait()
            }
            guard !closed else { return (false, nil) }
            let oldest = pieces.count == Self.capacity ? pieces.removeFirst() : nil
            pieces.append(piece)
            let wake = !scheduled
            scheduled = true
            return (wake, oldest)
        }

        func pop() -> (piece: String, more: Bool)? {
            condition.lock()
            defer { condition.unlock() }
            guard !pieces.isEmpty else { return nil }
            let piece = pieces.removeFirst()
            scheduled = !pieces.isEmpty
            condition.signal()
            return (piece, scheduled)
        }

        func seal() -> [String] {
            condition.lock()
            defer { condition.unlock() }
            closed = true
            let tail = pieces
            pieces = []
            condition.broadcast()
            return tail
        }
    }

    private nonisolated let buffer = Buffer()
    private var publish: (@MainActor (String) -> Void)?

    init(_ publish: @escaping @MainActor (String) -> Void) { self.publish = publish }

    nonisolated func send(_ piece: String) {
        let (wake, oldest) = buffer.append(piece)
        if wake { scheduleDrain() }
        if let oldest {
            MainActor.assumeIsolated { self.publish?(oldest) }
        }
    }

    private nonisolated func scheduleDrain() {
        DispatchQueue.main.async { [weak self] in self?.drain() }
    }

    private func drain() {
        // Yield the main queue between batches, even under a continuous burst.
        for _ in 0..<Buffer.capacity {
            guard let (piece, more) = buffer.pop() else { return }
            publish?(piece)
            if !more { return }
        }
        scheduleDrain()
    }

    nonisolated func cancel() { _ = buffer.seal() }

    func close() {
        // Refuse reentrant emits before publishing any remaining pieces. The
        // request checks ownership again for each callback, including this tail.
        for piece in buffer.seal() { publish?(piece) }
        publish = nil
    }
}

/// Owns the standard AI screen's current catalog or conversation request.
///
/// The operation runs in the task that is cancelled, so cancellation reaches
/// Core/URLSession. A cancelled or superseded operation cannot publish a late
/// answer, error, or busy-state change into the next request.
@MainActor
@Observable
public final class StandardAIRequest {
    public private(set) var isRunning = false

    @ObservationIgnored private var task: Task<Void, Never>?
    private let generation = SearchGeneration()
    @ObservationIgnored private weak var owner: StandardAIProfile?

    public init() {}

    private func begin(in profile: StandardAIProfile?) -> Int? {
        guard profile?.isActive != false else { return nil }
        cancel()
        owner = profile
        profile?.register(self)
        isRunning = true
        return generation.currentToken
    }

    private func finish(_ token: Int) {
        generation.commit(token) {
            self.owner?.unregister(self)
            self.owner = nil
            self.task = nil
            self.isRunning = false
        }
    }

    @discardableResult
    public func start<Value: Sendable>(
        in profile: StandardAIProfile? = nil,
        operation: @escaping @Sendable () async throws -> Value,
        receive: @escaping @MainActor (Value) -> Void,
        failure: @escaping @MainActor (any Error) -> Void
    ) -> Task<Void, Never> {
        guard let token = begin(in: profile) else { return Task {} }
        let current = Task { @MainActor in
            defer { finish(token) }
            do {
                try Task.checkCancellation()
                let value = try await operation()
                guard !Task.isCancelled else { return }
                generation.commit(token) { receive(value) }
            } catch {
                guard !Task.isCancelled else { return }
                generation.commit(token) { failure(error) }
            }
        }
        task = current
        return current
    }

    /// Starts a request that reports text as it arrives.
    ///
    /// Deliver accepted pieces in order before either terminal callback, even
    /// if the producer kept its emitter. Cancellation revokes pending handoffs.
    @discardableResult
    public func startStream<Value: Sendable>(
        in profile: StandardAIProfile? = nil,
        operation: @escaping @Sendable (@escaping @Sendable (String) -> Void) async throws -> Value,
        receive: @escaping @MainActor (Value) -> Void,
        delta: @escaping @MainActor (String) -> Void,
        failure: @escaping @MainActor (any Error) -> Void
    ) -> Task<Void, Never> {
        guard let token = begin(in: profile) else { return Task {} }
        let revision = profile?.revision
        let delivery = StreamDelivery { [weak self] piece in
            guard let self, self.task?.isCancelled == false,
                  profile?.isActive != false, profile?.revision == revision else { return }
            self.generation.commit(token) { delta(piece) }
        }
        let emit: @Sendable (String) -> Void = { [weak delivery] piece in delivery?.send(piece) }
        let current = Task { @MainActor in
            defer { finish(token) }
            do {
                try Task.checkCancellation()
                let value = try await withTaskCancellationHandler {
                    try await operation(emit)
                } onCancel: {
                    delivery.cancel()
                }
                delivery.close()
                guard !Task.isCancelled else { return }
                generation.commit(token) { receive(value) }
            } catch {
                delivery.close()
                guard !Task.isCancelled else { return }
                generation.commit(token) { failure(error) }
            }
        }
        task = current
        return current
    }

    public func cancel() {
        _ = generation.begin()
        owner?.unregister(self)
        owner = nil
        let current = task
        task = nil
        isRunning = false
        current?.cancel()
    }
}
