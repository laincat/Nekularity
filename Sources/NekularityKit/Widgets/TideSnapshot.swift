import Foundation

public enum TideShortcut: String, Codable, CaseIterable, Sendable, Identifiable {
    case read, watch, shelf, downloads, home
    public var id: String { rawValue }
    public func url(token: UUID? = nil) -> URL {
        URL(string: "nekularity://widget/" + rawValue + (token.map { "/" + $0.uuidString } ?? ""))!
    }
    public static func parse(_ url: URL) -> (action: Self, token: UUID?)? {
        let parts = url.pathComponents
        guard parts.count == 2 || parts.count == 3, let action = Self(rawValue: parts[1]) else { return nil }
        let token = parts.count == 3 ? UUID(uuidString: parts[2]) : nil
        guard url.absoluteString == action.url(token: token).absoluteString,
              (action == .home) == (token == nil) else { return nil }
        return (action, token)
    }
}

/// Shared files never contain a profile ID, work ID, title, URL or cookie.
public struct TideSnapshot: Codable, Equatable, Sendable {
    public let token: UUID
    public let reading: Int?
    public let watching: Int?
    public let shelf: Int
    public let count: Int
    public let created: Date

    public init(token: UUID, reading: Int?, watching: Int?, shelf: Int, count: Int, created: Date = Date()) {
        self.token = token
        self.reading = reading.map { min(100, max(0, $0)) }
        self.watching = watching.map { min(100, max(0, $0)) }
        self.shelf = min(100, max(0, shelf))
        self.count = max(0, count)
        self.created = created
    }
    public static var location: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "TideGroup") as? String,
              group.hasPrefix("group."), !group.contains("$") else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appending(path: "tide-v1.json")
    }
    public static func load(at file: URL?, now: Date = Date()) -> Self? {
        guard let file, let bytes = try? Data(contentsOf: file), bytes.count < 1024,
              let value = try? JSONDecoder().decode(Self.self, from: bytes),
              (0..<86400).contains(now.timeIntervalSince(value.created)), value.count >= 0,
              [value.reading, value.watching, value.shelf].compactMap({ $0 }).allSatisfy({ (0...100).contains($0) }) else { return nil }
        return value
    }
}

public enum TideDownloadStatus: String, Codable, Sendable { case running, complete, failed, cancelled }

#if os(iOS)
import ActivityKit
public struct TideDownloadAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public let done: Int
        public let total: Int
        public let status: Status
        public typealias Status = TideDownloadStatus
        public init(done: Int, total: Int, status: Status) {
            self.total = max(1, total)
            self.done = min(max(0, done), self.total)
            self.status = status
        }
    }
    public let token: UUID
    public init(token: UUID) { self.token = token }
}
#endif
