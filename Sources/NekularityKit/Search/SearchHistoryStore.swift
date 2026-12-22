import Foundation
import Observation

/// What the reader searched for, newest first.
///
/// The file is `searches.json` in the profile, the same shape the desktop
/// client writes, and an official `.venera` backup's `searchHistory` merges
/// into it.
@MainActor
@Observable
public final class SearchHistoryStore {
    /// How many keywords are kept.
    public static let limit = 30

    public private(set) var queries: [String] = []
    public private(set) var lastError: String?

    private let url: URL
    private var inMemory = false
    @ObservationIgnored var backupWriter: ((Data, URL) throws -> Void)?

    public init(directory: URL, filename: String = "searches.json") {
        self.url = directory.appendingPathComponent(filename)
        load()
    }

    /// A store that keeps its keywords in memory, for previews and tests.
    public init() {
        self.url = URL(fileURLWithPath: "/dev/null")
        self.inMemory = true
    }

    /// Puts a keyword at the front. Case-insensitive repeats replace the old
    /// entry, so "One Piece" after "one piece" keeps one.
    public func add(_ query: String) {
        guard let trimmed = SearchKeyword(query)?.value else { return }
        queries.removeAll { $0.compare(trimmed, options: .caseInsensitive) == .orderedSame }
        queries.insert(trimmed, at: 0)
        if queries.count > Self.limit {
            queries.removeLast(queries.count - Self.limit)
        }
        save()
    }

    /// Adds keywords from an import, keeping local ones ahead of them.
    @discardableResult
    public func merge(_ imported: [String]) -> Int {
        let additions = importable(imported)
        if !additions.isEmpty {
            queries.append(contentsOf: additions)
            save()
        }
        return additions.count
    }

    /// A failed backup write must not put the proposed entries in memory:
    /// that would make the next attempt incorrectly treat them as duplicates.
    func mergeForBackup(_ imported: [String]) -> (saved: Int, retry: [String]) {
        let additions = importable(imported)
        guard !additions.isEmpty else { return (0, []) }
        let candidate = queries + additions
        guard persist(candidate, writer: backupWriter) else { return (0, additions) }
        queries = candidate
        return (additions.count, [])
    }

    private func importable(_ imported: [String]) -> [String] {
        var additions: [String] = []
        for raw in imported {
            guard queries.count + additions.count < Self.limit else { break }
            guard let word = SearchKeyword(raw)?.value,
                  !queries.contains(where: { $0.compare(word, options: .caseInsensitive) == .orderedSame }),
                  !additions.contains(where: { $0.compare(word, options: .caseInsensitive) == .orderedSame }) else { continue }
            additions.append(word)
        }
        return additions
    }

    public func remove(_ query: String) {
        queries.removeAll { $0.compare(query, options: .caseInsensitive) == .orderedSame }
        save()
    }

    public func clear() {
        queries.removeAll()
        save()
    }

    // MARK: Storage

    private struct File: Codable {
        var queries: [String]
    }

    private func load() {
        guard let data = try? Data(contentsOf: url) else { return }
        do {
            // Old local files and restores may contain links. Keep the original
            // file intact until a real mutation, and expose only safe keywords.
            var seen: [String] = []
            for raw in try JSONDecoder().decode(File.self, from: data).queries {
                guard let query = SearchKeyword(raw)?.value,
                      !seen.contains(where: { $0.compare(query, options: .caseInsensitive) == .orderedSame }) else { continue }
                seen.append(query)
                if seen.count == Self.limit { break }
            }
            queries = seen
        } catch {
            // Before the next search saves an empty list over it.
            _ = StoreRescue.keepCopy(of: url)
            lastError = "reading searches.json: \(error.localizedDescription)"
        }
    }

    private func save() { _ = persist(queries, writer: nil) }

    private func persist(_ candidate: [String], writer: ((Data, URL) throws -> Void)?) -> Bool {
        guard !inMemory else { return true }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(File(queries: candidate))
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let writer { try writer(data, url) }
            else { try data.write(to: url, options: .atomic) }
            lastError = nil
            return true
        } catch {
            lastError = "writing searches.json: \(error.localizedDescription)"
            return false
        }
    }
}
