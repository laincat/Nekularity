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

    /// A presentation owns one immutable item for its entire lifetime. A
    /// delayed binding write can only hide that item. A dismissal can only
    /// complete it once, even if a reply has already advanced the queue.
    @MainActor @Observable
    public final class Presentation {
        public let item: Item
        public private(set) var isPresented = true
        private var dismissed = false
        private var finished = false
        public var readyToFinish: Bool { !isPresented && dismissed && !finished }
        @ObservationIgnored private weak var queue: SourcePromptQueue<Content>?

        fileprivate init(item: Item, queue: SourcePromptQueue<Content>) {
            self.item = item
            self.queue = queue
        }

        public func hide() {
            if isPresented { isPresented = false }
        }

        /// A swipe can deliver its binding write and completion in either
        /// order. Neither signal alone may acknowledge a visible sheet.
        public func didDismiss() { dismissed = true }

        @discardableResult
        public func finish() -> Bool {
            guard readyToFinish else { return false }
            finished = true
            if queue?.current?.id == item.id { queue?.cancel(id: item.id) }
            return true
        }
    }

    public func presentation() -> Presentation? {
        guard let current else { return nil }
        return Presentation(item: current, queue: self)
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
