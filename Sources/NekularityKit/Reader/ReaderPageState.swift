import Foundation

/// One visible page owns the right to publish its image. A reopened page
/// can request the same URL, chapter and size without reviving the old load.
public struct ReaderPageState: Sendable {
    public struct Request: Hashable, Sendable {
        public let key: ImageLoader.Key
        public let maxWidth: Int
        private let attempt: Int

        public init(key: ImageLoader.Key, maxWidth: Int, attempt: Int) {
            self.key = key
            self.maxWidth = maxWidth
            self.attempt = attempt
        }
    }

    private var request: Request?
    private var pending: UUID?
    private var pixels: CGImageBox?

    public init() {}

    public mutating func begin(_ request: Request) -> UUID {
        let id = UUID()
        self.request = request
        pending = id
        pixels = nil
        return id
    }

    public mutating func finish(_ id: UUID, image: CGImageBox?) {
        guard pending == id, !Task.isCancelled else { return }
        pending = nil
        pixels = image
    }

    public mutating func close() { self = Self() }
    public func image(for request: Request) -> CGImageBox? { self.request == request ? pixels : nil }
    public func failed(for request: Request) -> Bool { self.request == request && pending == nil && pixels == nil }
}
