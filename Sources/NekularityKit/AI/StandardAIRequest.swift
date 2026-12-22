import Foundation
import Observation

/// The transport calls emit synchronously in order. Complete each handoff
/// before returning to it, so the final result cannot overtake a queued piece.
@MainActor
private final class StreamDelivery {
    private var publish: (@MainActor (String) -> Void)?

    init(_ publish: @escaping @MainActor (String) -> Void) { self.publish = publish }

    func close() { publish = nil }

    nonisolated func send(_ piece: String) {
        // An emitter may also be called from a main-actor callback. Never
        // dispatch synchronously back to the queue that is already running it.
        let deliver: @MainActor @Sendable () -> Void = { self.publish?(piece) }
        if Thread.isMainThread {
            MainActor.assumeIsolated { deliver() }
        } else {
            DispatchQueue.main.sync { MainActor.assumeIsolated { deliver() } }
        }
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
    /// Each accepted piece reaches the main actor before the producer continues.
    /// Close delivery before either terminal callback, even if the producer kept
    /// its emitter. Cancellation and replacement also revoke pending handoffs.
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
                let value = try await operation(emit)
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
