import Foundation
import Observation

/// Owns the continuations for a single environment. Only the visible item's
/// callback may answer it. A cancellation can also remove an item still waiting.
@MainActor @Observable
public final class SourcePromptQueue<Content: Sendable> {
    public struct Item: Identifiable, Sendable {
        public let id: UUID
        public let kind: Content
        fileprivate let dismiss: @MainActor () -> Void
    }

    public private(set) var accepting = true
    public private(set) var current: Item?
    public private(set) var toast: String?
    public private(set) var loading: Set<Int64> = []
    @ObservationIgnored private var queued: [Item] = []
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    private let present: @MainActor (Content) -> Void

    public init(onPresent: @escaping @MainActor (Content) -> Void = { _ in }) {
        present = onPresent
    }

    public func request<Answer: Sendable>(
        onCancel: @escaping @MainActor () -> Void = {},
        _ make: @MainActor (@escaping @MainActor (Answer?) -> Void) -> Content
    ) async -> Answer? {
        guard accepting, !Task.isCancelled else { return nil }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard accepting, !Task.isCancelled else { continuation.resume(returning: nil); return }
                let content = make { [weak self] answer in
                    guard let self, self.current?.id == id else { return }
                    self.advance()
                    continuation.resume(returning: answer)
                }
                let item = Item(id: id, kind: content, dismiss: {
                    onCancel()
                    continuation.resume(returning: nil)
                })
                queued.append(item)
                if current == nil { advance() }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(id: id) }
        }
    }

    private func advance() {
        current = queued.isEmpty ? nil : queued.removeFirst()
        if let current { present(current.kind) }
    }

    public func cancel(id: UUID) {
        if let item = current, item.id == id {
            advance()
            item.dismiss()
        } else if let index = queued.firstIndex(where: { $0.id == id }) {
            let item = queued.remove(at: index)
            item.dismiss()
        }
    }

    /// Close admission and detach *all* items before calling any cancellation
    /// handler. Draining must never present a queued verification page.
    public func suspend() {
        accepting = false
        let visible = current
        let waiting = queued
        current = nil
        queued.removeAll()
        toastTask?.cancel()
        toastTask = nil
        toast = nil
        loading.removeAll()
        visible?.dismiss()
        for item in waiting { item.dismiss() }
    }

    public func resumeAfterFailedSwitch() { accepting = true }

    public func showMessage(_ message: String) {
        guard accepting else { return }
        toastTask?.cancel()
        toast = message
        toastTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    public func showLoading(id: Int64) {
        if accepting { loading.insert(id) }
    }

    public func hideLoading(id: Int64) { loading.remove(id) }
}
