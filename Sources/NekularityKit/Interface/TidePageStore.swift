import Foundation
import Observation

/// Installed page documents and which one is applied, kept in one profile's
/// own directory. The store never touches the network, credentials or the
/// legacy `HomeLayout`; a fresh profile has no applied page, so the shipped
/// home screen stays exactly as it was until someone applies a page on purpose.
///
/// Writes are atomic and validated first. When replacing the applied page, the
/// previous bytes are kept as `active.previous.json`; a corrupt `active.json`
/// falls back to that last valid version instead of dropping the reader into a
/// broken interface.
@MainActor
@Observable
public final class TidePageStore {
    public private(set) var userDocuments: [TidePageDocument] = []
    /// nil means the original home board (the released default experience).
    public private(set) var applied: TidePageDocument?
    public private(set) var lastError: String?
    /// Set when launch recovered the previous valid applied page.
    public private(set) var recoveryNote: String?

    private let directory: URL
    private var pagesDirectory: URL { directory.appending(path: "pages", directoryHint: .isDirectory) }
    private var activeURL: URL { directory.appending(path: "active.json") }
    private var previousURL: URL { directory.appending(path: "active.previous.json") }

    public init(directory: URL) {
        self.directory = directory
        load()
    }

    public var official: TidePageDocument { TidePageCodec.official() }

    /// The official 《汐页》 first, then installed user pages by name.
    public var allDocuments: [TidePageDocument] {
        [official] + userDocuments
    }

    public func document(id: String) -> TidePageDocument? {
        if id == TidePageDocument.officialID { return official }
        return userDocuments.first { $0.id == id }
    }

    public var appliedTitle: String { applied?.name ?? "原首页" }

    // MARK: - Applying and saving

    public func applyOfficial() throws {
        let document = TidePageCodec.official()
        try TidePageCodec.validate(document)
        try persistActive(document)
        applied = document
        lastError = nil
        recoveryNote = nil
    }

    /// Applies a user page. The document must have a non-official id; use
    /// `copy`/`saveUser` first when the draft started from the official page.
    @discardableResult
    public func applyUser(_ document: TidePageDocument) throws -> TidePageDocument {
        guard document.id != TidePageDocument.officialID else {
            throw TidePageFailure("官方《汐页》不能被覆盖，请先另存为我的界面")
        }
        try TidePageCodec.validate(document)
        try writeUser(document)
        try persistActive(document)
        refreshUsers()
        applied = document
        lastError = nil
        recoveryNote = nil
        return document
    }

    @discardableResult
    public func apply(_ document: TidePageDocument) throws -> TidePageDocument {
        if document.id == TidePageDocument.officialID {
            guard document == official else {
                throw TidePageFailure("官方《汐页》不能被覆盖，请先另存为我的界面")
            }
            try applyOfficial()
            return official
        }
        return try applyUser(document)
    }

    public func apply(id: String) throws {
        guard id != TidePageDocument.officialID else {
            try applyOfficial()
            return
        }
        guard let document = userDocuments.first(where: { $0.id == id }) else {
            throw TidePageFailure("找不到这个界面")
        }
        try applyUser(document)
    }

    /// Saves a user document without changing which page is applied, unless
    /// the same document is currently applied (then the applied snapshot is
    /// refreshed atomically).
    @discardableResult
    public func saveUser(_ document: TidePageDocument) throws -> TidePageDocument {
        guard document.id != TidePageDocument.officialID else {
            throw TidePageFailure("官方《汐页》不能被覆盖，请另存为我的界面")
        }
        try TidePageCodec.validate(document)
        try writeUser(document)
        if applied?.id == document.id {
            try persistActive(document)
            applied = document
        }
        refreshUsers()
        lastError = nil
        return document
    }

    /// Creates a user copy of any document and persists it. It does not apply
    /// the copy, so the current screen stays put until the reader chooses.
    @discardableResult
    public func copy(_ document: TidePageDocument, name: String? = nil) throws -> TidePageDocument {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = trimmed.isEmpty ? "\(document.name) 副本" : trimmed
        let finalName = String(baseName.prefix(40))
        let copy = TidePageCodec.copy(of: document, id: TidePageCodec.newUserID(), name: finalName)
        // A copy of the official document is validated against the same rules.
        try TidePageCodec.validate(copy)
        try writeUser(copy)
        refreshUsers()
        lastError = nil
        return copy
    }

    /// Imports a JSON document. A colliding id (or the official id) gets a new
    /// user id so importing can never overwrite an installed page or the
    /// official one. Invalid bytes change nothing.
    @discardableResult
    public func importDocument(_ data: Data, apply: Bool = false) throws -> TidePageDocument {
        let decoded = try TidePageCodec.decode(data)
        var document = decoded
        let collision = document.id == TidePageDocument.officialID
            || userDocuments.contains { $0.id == document.id }
            || FileManager.default.fileExists(atPath: userFile(document.id).path)
        if collision {
            document.id = TidePageCodec.newUserID()
        }
        try TidePageCodec.validate(document)
        try writeUser(document)
        refreshUsers()
        if apply { try applyUser(document) }
        lastError = nil
        return document
    }

    public func export(_ document: TidePageDocument) throws -> Data {
        try TidePageCodec.encode(document)
    }

    /// Exports a whole page or only the named screens as a package file.
    public func exportPackage(_ document: TidePageDocument,
                              pageIDs: [String]? = nil) throws -> Data {
        try TidePagePackageCodec.encode(try TidePageCodec.package(for: document, pageIDs: pageIDs))
    }

    /// Imports a package as a new user page, or merges its screens into an
    /// existing user page. The official page is never overwritten.
    @discardableResult
    public func importPackage(_ data: Data, into documentID: String? = nil,
                              apply: Bool = false) throws -> TidePageDocument {
        let package = try TidePagePackageCodec.decode(data)
        let document: TidePageDocument
        if let documentID {
            guard var target = userDocuments.first(where: { $0.id == documentID }) else {
                throw TidePageFailure("找不到要合并的界面")
            }
            var pages = target.pages
            for page in package.pages {
                if let index = pages.firstIndex(where: { $0.id == page.id }) {
                    pages[index] = page
                } else {
                    pages.append(page)
                }
            }
            target.pages = pages
            target.startPage = min(target.startPage, max(0, pages.count - 1))
            try TidePageCodec.validate(target)
            document = target
        } else {
            document = try TidePageCodec.document(from: package, id: TidePageCodec.newUserID())
        }
        try writeUser(document)
        refreshUsers()
        if apply { try applyUser(document) }
        lastError = nil
        return document
    }

    public func remove(_ document: TidePageDocument) {
        guard document.id != TidePageDocument.officialID else { return }
        let url = userFile(document.id)
        try? FileManager.default.removeItem(at: url)
        if applied?.id == document.id {
            applied = nil
            try? FileManager.default.removeItem(at: activeURL)
            try? FileManager.default.removeItem(at: previousURL)
        }
        refreshUsers()
    }

    /// One-click recovery: put the official 《汐页》 back as the applied page.
    public func resetToOfficial() {
        do {
            try applyOfficial()
        } catch {
            lastError = TidePageCodec.readable(error)
        }
    }

    /// Return to the released home board without deleting installed pages.
    public func restoreLegacyHome() {
        applied = nil
        try? FileManager.default.removeItem(at: activeURL)
        try? FileManager.default.removeItem(at: previousURL)
        lastError = nil
        recoveryNote = nil
    }

    public func clearError() {
        lastError = nil
    }

    // MARK: - Disk

    private func userFile(_ id: String) -> URL {
        pagesDirectory.appending(path: TidePageCodec.safeID(id) + ".json")
    }

    private func writeUser(_ document: TidePageDocument) throws {
        let data = try TidePageCodec.encode(document)
        try FileManager.default.createDirectory(at: pagesDirectory, withIntermediateDirectories: true)
        try data.write(to: userFile(document.id), options: .atomic)
    }

    private func persistActive(_ document: TidePageDocument) throws {
        let data = try TidePageCodec.encode(document)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: activeURL.path),
           let current = try? Data(contentsOf: activeURL),
           (try? TidePageCodec.decode(current)) != nil {
            try? current.write(to: previousURL, options: .atomic)
        }
        try data.write(to: activeURL, options: .atomic)
    }

    private func refreshUsers() {
        var found: [TidePageDocument] = []
        let urls = (try? FileManager.default.contentsOfDirectory(at: pagesDirectory, includingPropertiesForKeys: nil)) ?? []
        for url in urls where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let document = try? TidePageCodec.decode(data),
                  document.id != TidePageDocument.officialID else { continue }
            found.append(document)
        }
        userDocuments = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func load() {
        lastError = nil
        recoveryNote = nil
        refreshUsers()

        guard FileManager.default.fileExists(atPath: activeURL.path) else {
            applied = nil
            return
        }
        do {
            let data = try Data(contentsOf: activeURL)
            applied = try TidePageCodec.decode(data)
        } catch {
            let reason = TidePageCodec.readable(error)
            if let previous = try? Data(contentsOf: previousURL),
               let recovered = try? TidePageCodec.decode(previous) {
                applied = recovered
                recoveryNote = "上次应用的界面无法读取，已保留上一个有效版本（\(reason)）"
            } else {
                applied = nil
                lastError = "上次应用的界面无法读取，已回到原首页（\(reason)）"
            }
        }
    }
}
