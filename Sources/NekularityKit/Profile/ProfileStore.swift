import CryptoKit
import Foundation
import Observation

/// A signed-in environment: its own sources, cookies, AI sign-ins, shelf and
/// downloads.
///
/// The reference app calls this an 环境 and puts it at the top of 我的. It is the
/// only shape that makes "two accounts" honest: switching has to take the
/// installed sources and their cookies with it, otherwise the second account
/// inherits the first one's sessions — the exact thing a second account exists to
/// avoid.
public struct Profile: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var created: Date
    var legacyCredentialBinding: UUID?

    public init(id: String = UUID().uuidString, name: String, created: Date = Date()) {
        self.id = id
        self.name = name
        self.created = created
    }
}

/// The list of environments, and which one is open.
///
/// Everything an environment owns lives under `Profiles/<id>`: `sources.json`,
/// `cookies.json`, `shelf.json`, `searches.json`, `Magpie/`, `Downloads/`,
/// `Media/`. Themes are app-wide on purpose — a look is not an account.
struct ProfileCredentialMigration: Codable {
    let identity: UUID
    let previousLedger: Data?
    let previousOwnership: Data?
    let nextLedger: Data
    let nextOwnership: Data
    let digest: Data

    static func make(identity: UUID = UUID(), previousLedger: Data?, previousOwnership: Data?, nextLedger: Data, nextOwnership: Data) -> Self {
        var content = Data()
        for part in [previousLedger ?? Data(), previousOwnership ?? Data(), nextLedger, nextOwnership] + [
            Data(identity.uuidString.utf8), Data((previousLedger == nil ? "0" : "1").utf8), Data((previousOwnership == nil ? "0" : "1").utf8)
        ] {
            var length = UInt64(part.count).bigEndian
            withUnsafeBytes(of: &length) { content.append(contentsOf: $0) }
            content.append(part)
        }
        return Self(identity: identity, previousLedger: previousLedger, previousOwnership: previousOwnership,
                    nextLedger: nextLedger, nextOwnership: nextOwnership, digest: Data(SHA256.hash(data: content)))
    }

    func isValid() -> Bool {
        Self.make(identity: identity, previousLedger: previousLedger, previousOwnership: previousOwnership,
                  nextLedger: nextLedger, nextOwnership: nextOwnership).digest == digest
    }
}

@MainActor
@Observable
public final class ProfileStore {
    public private(set) var profiles: [Profile] = []
    public private(set) var activeID: String = ""

    private let support: URL
    private let defaults: UserDefaults
    private let manifest: URL
    private var ownershipURL: URL { support.appending(path: "credential-ownership.json") }
    private struct Ownership: Codable {
        var signInNotice: Bool?
        var owner: String?
        var binding: UUID?
        var replacements: [String: UUID] = [:]
        var revoked: Set<String>?
    }
    private struct Deletion: Codable {
        let id: String
        let stage: UUID
        let previous: Ownership
        let originalManifest: Data?
        let candidateManifest: Data?
    }
    private var journal: URL { support.appending(path: "profile-deletion.json") }
    private func isolated(_ id: String) -> String {
        let digest = SHA256.hash(data: Data((support.path + "\0" + id).utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
    private var invalidList = false
    private var unresolvedDeletion: String?
    public private(set) var recoveryRequired = false
    public private(set) var listProtected = false
    @ObservationIgnored var beforeDeletionStep: ((String) throws -> Void)?
    private var ownership = Ownership()
    private struct Ledger: Codable {
        var confirmed: Set<String> = []
        var currentScopes: [String: UUID]?
        var committedDeletion: UUID?
        var pendingDigest: Data?
        var committedDigest: Data?
        var revoked: Set<String> = []
    }
    private var ledger = Ledger()
    private var ledgerURL: URL { support.appending(path: "credential-revocations.json") }
    private func saveLedger(_ value: Ledger) throws {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: ledgerURL, options: .atomic)
        ledger = value
    }
    private func confirmNewID(_ id: String) throws {
        guard ownershipReadable else { return }
        var next = ledger
        next.confirmed.insert(id)
        try saveLedger(next)
    }
    private var ownershipReadable = true
    public private(set) var mayNeedSignIn = false

    /// Files that used to live directly under the support directory, before
    /// there were environments. They belong to the first one.
    /// `plugins.json` is the one that matters: `SourceStore` writes the records
    /// there, so a migration list without it moves everything *except* the
    /// sources — which looks exactly like "the upgrade deleted my sources".
    private static let legacyItems = ["plugins.json", "sources.json", "cookies.json", "shelf.json",
                                      "searches.json", "Magpie", "Downloads", "Media"]

    public init(support: URL, defaults: UserDefaults = .standard) {
        self.support = support
        self.defaults = defaults
        manifest = support.appending(path: "profiles.json")
        do { try recoverCredentialMigration() } catch { invalidList = true; ownershipReadable = false }
        if FileManager.default.fileExists(atPath: ledgerURL.path) {
            do { ledger = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: ledgerURL)) }
            catch { ownershipReadable = false }
        }
        do { try recoverDeletion() } catch {
            listProtected = true
            if let data = try? Data(contentsOf: journal) {
                struct Target: Decodable { let id: String }
                unresolvedDeletion = (try? JSONDecoder().decode(Target.self, from: data))?.id
            }
            if ledger.confirmed.isEmpty && ledger.currentScopes == nil { ownershipReadable = false }
        }
        let knownInstallation = FileManager.default.fileExists(atPath: ownershipURL.path)
        if knownInstallation {
            do { ownership = try JSONDecoder().decode(Ownership.self, from: Data(contentsOf: ownershipURL)) }
            catch { ownershipReadable = false }
        }
        let existingManifest = FileManager.default.fileExists(atPath: manifest.path)
        let existingProfiles = FileManager.default.fileExists(atPath: support.appending(path: "Profiles").path)
        load()
        let stagedDirectories = ((try? FileManager.default.contentsOfDirectory(at: support, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .contains { $0.lastPathComponent.hasPrefix("retired-") && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        if stagedDirectories { listProtected = true }
        if !listProtected && !invalidList { migrateLegacyIfNeeded() }
        let counts = Dictionary(grouping: profiles, by: { $0.id.lowercased() }).mapValues { $0.count }
        let safe = profiles.filter { item in
            guard Self.validID(item.id), counts[item.id.lowercased()] == 1, !ledger.revoked.contains(item.id),
                  stagedDirectories || item.id.lowercased() != unresolvedDeletion?.lowercased() else { return false }
            // An unreadable journal cannot identify the staged environment.
            // Open only intact directories so startup cannot recreate it.
            return !stagedDirectories || ((try? directory(for: item.id).resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true)
        }
        if knownInstallation && !mappingIsValid { ownershipReadable = false }
        if invalidList || safe.count != profiles.count || listProtected {
            listProtected = true
            mayNeedSignIn = true
            recoveryRequired = safe.isEmpty
            profiles = safe.isEmpty ? [Profile(id: "recovery", name: "环境清单需要恢复")] : safe
            if !profiles.contains(where: { $0.id == activeID }) { activeID = profiles[0].id }
            if !knownInstallation { ownershipReadable = false }
            if !recoveryRequired { refreshWatchlist() }
            return
        }
        if knownInstallation && ownershipReadable && ledger.currentScopes == nil
            && ownership.replacements.values.isEmpty == false {
            do { try migrateLegacyReplacements() }
            catch { ownershipReadable = false }
        }
        if !knownInstallation && ownershipReadable {
            mayNeedSignIn = existingManifest || existingProfiles || !profiles.isEmpty
            ownership.signInNotice = mayNeedSignIn
            // Missing receipts cannot distinguish a pre-upgrade list from a
            // restored list containing a deleted account. Allocate fresh scopes.
            // Scopes are allocated below and bound to a ledger generation.
            do { try persist(ownership) } catch { ownershipReadable = false }
        }
        if ownershipReadable {
            var next = ownership
            var evidence = ledger
            var scopes = ledger.currentScopes ?? [:]
            for item in profiles {
                let id = item.id
                if let scope = next.replacements[id], scopes[id] == scope,
                   !evidence.revoked.contains(scope.uuidString) { continue }
                if scopes[id] == nil, next.replacements[id] == nil, !ledger.revoked.contains(id),
                   ledger.confirmed.contains(id) || ownsLegacy(item) { continue }
                if next.owner == id { next.owner = nil; next.binding = nil }
                if let prior = scopes[id] { evidence.revoked.insert(prior.uuidString) }
                let fresh = UUID()
                scopes[id] = fresh
                evidence.confirmed.remove(id)
                next.replacements[id] = fresh
            }
            if next.replacements != ownership.replacements {
                evidence.currentScopes = scopes
                do {
                    try saveLedger(evidence)
                    try persist(next)
                } catch { ownershipReadable = false }
            }
        }
        if profiles.contains(where: { ownership.replacements[$0.id] != nil || ownership.revoked?.contains($0.id) == true }) { mayNeedSignIn = true }
        if ownership.signInNotice == true || !ownershipReadable || (ownership.owner != nil && !profiles.contains(where: { ownsLegacy($0) })) {
            mayNeedSignIn = true
        }
        if profiles.isEmpty {
            let first = Profile(name: "默认环境")
            profiles = [first]
            activeID = first.id
            do { try confirmNewID(first.id) } catch { ownershipReadable = false; mayNeedSignIn = true }
            save()
        }
        if !profiles.contains(where: { $0.id == activeID }) {
            activeID = profiles[0].id
            save()
        }
        refreshWatchlist()
    }

    // MARK: - Watchlist

    /// A read-only projection of the active profile's committed file. The
    /// opening and revision never enter either the file or its defaults mirror.
    public struct WatchlistSnapshot: Hashable, Sendable {
        public let profile: String
        public let data: Data?
        public let error: String?
        fileprivate let opening: UUID
        fileprivate let revision = UUID()
    }

    public struct WatchlistRemoval: Sendable {
        public let removedKeys: [String]
        fileprivate let original: [String]
        fileprivate let rows: [JSONValue]
        fileprivate let opening: UUID
        fileprivate let ticket: ShelfUndo.Ticket
    }

    public private(set) var watchlistSnapshot = WatchlistSnapshot(profile: "", data: nil, error: nil, opening: UUID())
    @ObservationIgnored weak var arrivals: ShelfArrivals?
    // Back-to-back openings of the same library must join accepted file writes.
    @ObservationIgnored let arrivalFiles = ShelfArrivalFiles()
    @ObservationIgnored private var watchlistOnDisk = false
    @ObservationIgnored private var watchlistRemovals = ShelfUndo.Tickets()
    @ObservationIgnored var watchlistWriter: ((Data, URL) throws -> Void)?

    private var watchlistFile: URL { activeDirectory.appending(path: "video-watchlist.json") }
    private var watchlistKey: String { "videoWatchlist." + activeID }

    private func watchlistBytes() throws -> Data? {
        do { return try Data(contentsOf: watchlistFile) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return nil }
    }

    private func watchlistRows(_ data: Data?) throws -> [JSONValue] {
        guard let data else { return [] }
        guard let text = String(data: data, encoding: .utf8), let rows = try JSONValue.parse(text).array else {
            throw CoreError("待看列表格式无效，未覆盖原文件。")
        }
        return rows
    }

    private func refreshWatchlist() {
        arrivals?.retire()
        arrivals = nil
        watchlistRemovals = ShelfUndo.Tickets()
        watchlistOnDisk = false
        do {
            let file = try watchlistBytes()
            let data = file ?? defaults.data(forKey: watchlistKey)
            _ = try watchlistRows(data)
            watchlistOnDisk = file != nil
            watchlistSnapshot = WatchlistSnapshot(profile: activeID, data: data, error: nil, opening: UUID())
            if let file { defaults.set(file, forKey: watchlistKey) }
        } catch {
            watchlistSnapshot = WatchlistSnapshot(profile: activeID, data: nil,
                error: "待看列表无法读取，已保留原文件，请恢复后重新打开环境。", opening: UUID())
        }
    }

    private func checkWatchlist(_ expected: WatchlistSnapshot) throws {
        guard !switching, !invalidList, !recoveryRequired, expected.profile == activeID,
              expected == watchlistSnapshot else { throw CoreError("待看列表或环境已变更，请刷新后重试。") }
        if let reason = expected.error { throw CoreError(reason) }
    }

    /// Compatibility for current profile-scoped writers. A delayed editor
    /// must pass its captured snapshot to the checked overload instead.
    public func commitWatchlist(_ data: Data, profile: String) throws {
        guard profile == activeID else { throw CoreError("环境已切换，待看列表未更改。") }
        try commitWatchlist(data, expecting: watchlistSnapshot)
    }

    @discardableResult
    public func commitWatchlist(_ data: Data, expecting expected: WatchlistSnapshot) throws -> WatchlistSnapshot {
        try checkWatchlist(expected)
        let existing = try watchlistBytes()
        guard existing == (watchlistOnDisk ? expected.data : nil),
              watchlistOnDisk || defaults.data(forKey: watchlistKey) == expected.data else {
            throw CoreError("待看列表文件已变更，未覆盖，请重新打开环境。")
        }
        if existing == data { return expected }
        let rows = try watchlistRows(data)
        let file = watchlistFile
        try FileManager.default.createDirectory(at: activeDirectory, withIntermediateDirectories: true)
        if let watchlistWriter { try watchlistWriter(data, file) }
        else { try data.write(to: file, options: .atomic) }
        watchlistOnDisk = true
        for row in rows {
            if let key = Self.watchKey(row) { watchlistRemovals.invalidate(key) }
        }
        watchlistSnapshot = WatchlistSnapshot(profile: activeID, data: data, error: nil, opening: expected.opening)
        defaults.set(data, forKey: watchlistKey)
        arrivals?.videos(watchlistSnapshot)
        return watchlistSnapshot
    }

    private static func watchKey(_ row: JSONValue) -> String? {
        guard case .string(let key)? = row["key"], !key.isEmpty,
              case .string(let id)? = row["id"], !id.isEmpty else { return nil }
        return key + "/" + id
    }

    private func watchlistSelection() throws -> [(key: String, row: JSONValue)] {
        var seen = Set<String>()
        return try watchlistRows(watchlistSnapshot.data).map { row in
            guard let key = Self.watchKey(row), seen.insert(key).inserted else {
                throw CoreError("待看条目标识缺失或重复，列表未更改。")
            }
            return (key, row)
        }
    }

    /// Keys are the source key followed by '/' and the item ID. Preserve the
    /// original JSON fields and numeric tokens, including unknown metadata.
    public func removeWatchlist(_ keys: Set<String>, expecting expected: WatchlistSnapshot) throws -> WatchlistRemoval {
        try checkWatchlist(expected)
        let rows = try watchlistSelection()
        let removed = rows.filter { keys.contains($0.key) }
        let receipt = WatchlistRemoval(removedKeys: removed.map { $0.key }, original: rows.map { $0.key },
                                       rows: removed.map { $0.row }, opening: expected.opening, ticket: ShelfUndo.Ticket())
        guard !removed.isEmpty else { return receipt }
        let remaining = rows.filter { !keys.contains($0.key) }.map { $0.row }
        try commitWatchlist(Data(JSONValue.array(remaining).jsonText.utf8), expecting: expected)
        watchlistRemovals.record(receipt.removedKeys, ticket: receipt.ticket)
        return receipt
    }

    @discardableResult
    public func restoreWatchlist(_ receipt: WatchlistRemoval) throws -> WatchlistSnapshot {
        let current = watchlistSnapshot
        try checkWatchlist(current)
        guard receipt.opening == current.opening else { throw CoreError("不能跨环境或重新打开后撤销待看移除。") }
        let rows = try watchlistSelection()
        let present = Set(rows.map { $0.key })
        for key in receipt.removedKeys where !present.contains(key) {
            guard watchlistRemovals.accepts(key, ticket: receipt.ticket) else {
                throw CoreError("待看条目已再次变更，不能撤销旧操作。")
            }
        }
        let items = rows.map { $0.row }
        let restored = ShelfUndo.restore(original: receipt.original, removed: receipt.rows, current: items,
                                         additionsAtFront: true, key: { Self.watchKey($0) ?? "" })
        guard restored != items else { return current }
        return try commitWatchlist(Data(JSONValue.array(restored).jsonText.utf8), expecting: current)
    }

    public var active: Profile {
        profiles.first { $0.id == activeID } ?? profiles[0]
    }

    /// Where one environment keeps everything.
    public func directory(for id: String) -> URL {
        support.appending(path: "Profiles/\(id)", directoryHint: .isDirectory)
    }

    public var activeDirectory: URL { directory(for: activeID) }

    /// The Keychain service for an environment's AI sign-ins.
    ///
    /// A legacy service requires matching migration receipts in both files.
    public func keychainService(for id: String) -> String {
        credentialNamespace(for: id, base: "com.laincat.nekularity.magpie")
    }

    private var mappingIsValid: Bool { mappingIsValid(for: profiles, ownership: ownership, ledger: ledger) }

    private func mappingIsValid(for list: [Profile], ownership ownershipValue: Ownership, ledger ledgerValue: Ledger) -> Bool {
        if ownershipValue.owner.map({ !ledgerValue.confirmed.contains($0) || ledgerValue.revoked.contains($0) }) == true { return false }
        let replacements = ownershipValue.replacements.values.map { $0.uuidString.lowercased() }
        let reserved = Set((list.map(\.id) + Array(ownershipValue.replacements.keys) + Array(ownershipValue.revoked ?? [])).map { $0.lowercased() })
        return Set(replacements).count == replacements.count && reserved.isDisjoint(with: replacements)
            && (ownershipValue.owner == nil) == (ownershipValue.binding == nil)
            && ownershipValue.owner.map({ ownershipValue.replacements[$0] != nil }) != true
    }

    private func ownsLegacy(_ profile: Profile) -> Bool {
        ownershipReadable && ownership.owner == profile.id && ledger.confirmed.contains(profile.id)
            && !ledger.revoked.contains(profile.id) && ownership.owner == profile.id && ownership.binding != nil
            && ownership.binding == profile.legacyCredentialBinding
    }

    func credentialNamespace(for id: String, base: String) -> String {
        guard ownershipReadable, Self.validID(id), profiles.contains(where: { $0.id == id }) else {
            return base + ".isolated.untagged." + isolated(id)
        }
        if let replacement = ledger.currentScopes?[id] {
            guard ownership.replacements[id] == replacement, !ledger.revoked.contains(replacement.uuidString) else {
                return base + ".isolated.untagged." + isolated(id)
            }
            return base + ".isolated." + replacement.uuidString
        }
        if profiles.contains(where: { $0.id == id && ownsLegacy($0) }) { return base }
        guard ledger.confirmed.contains(id), !ledger.revoked.contains(id), ownership.revoked?.contains(id) != true else {
            return base + ".isolated.untagged." + isolated(id)
        }
        return base + "." + id
    }

    private static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    private func recoverDeletion() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: journal.path) else { return }
        let bytes = try Data(contentsOf: journal)
        let digest = Data(SHA256.hash(data: bytes))
        let transaction = try JSONDecoder().decode(Deletion.self, from: bytes)
        guard Self.validID(transaction.id) else { throw CocoaError(.fileReadCorruptFile) }
        guard ownershipReadable, let original = transaction.originalManifest, let candidate = transaction.candidateManifest else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let current = try Data(contentsOf: manifest)
        let staged = support.appending(path: "retired-" + transaction.stage.uuidString)
        if ledger.pendingDigest == digest, current == original || current == candidate {
            if current != original { try original.write(to: manifest, options: .atomic) }
            if fm.fileExists(atPath: staged.path) { try fm.moveItem(at: staged, to: directory(for: transaction.id)) }
            try persist(transaction.previous)
            var restored = ledger
            restored.pendingDigest = nil
            try saveLedger(restored)
        } else if ledger.committedDeletion == transaction.stage, ledger.committedDigest == digest,
                  ledger.revoked.contains(transaction.id), current == candidate {
            defaults.removeObject(forKey: "videoWatchlist." + transaction.id)
            if fm.fileExists(atPath: staged.path) { try fm.removeItem(at: staged) }
        } else { throw CocoaError(.fileReadCorruptFile) }
        try fm.removeItem(at: journal)
    }

    private func writeRaw(_ data: Data?, to url: URL) throws {
        if let data {
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } else if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func readSnapshot(_ url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    private func recoveryIsProtected() -> Bool {
        // Fail closed: every read/decode/directory problem leaves journal and files untouched.
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: support.appending(path: "profile-deletion.json").path) { return true }
            let dirs = try fm.contentsOfDirectory(at: support, includingPropertiesForKeys: [.isDirectoryKey])
            for url in dirs {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey])
                guard let isDirectory = values.isDirectory else { return true }
                if url.lastPathComponent.hasPrefix("retired-") && isDirectory { return true }
            }
            guard fm.fileExists(atPath: manifest.path) else { return true }
            let bytes = try Data(contentsOf: manifest)
            guard let list = try? JSONDecoder().decode([Profile].self, from: bytes) else { return true }
            let counts = Dictionary(grouping: list, by: { $0.id.lowercased() }).mapValues { $0.count }
            if list.contains(where: { !Self.validID($0.id) || counts[$0.id.lowercased()] != 1 }) { return true }
            let storedLedger: Ledger
            if fm.fileExists(atPath: ledgerURL.path) {
                let data = try Data(contentsOf: ledgerURL)
                guard let decoded = try? JSONDecoder().decode(Ledger.self, from: data) else { return true }
                storedLedger = decoded
            } else { storedLedger = Ledger() }
            // Match the init protection filter, which compares revoked IDs exactly.
            if list.contains(where: { storedLedger.revoked.contains($0.id) }) { return true }
            let storedOwnership: Ownership
            if fm.fileExists(atPath: ownershipURL.path) {
                let data = try Data(contentsOf: ownershipURL)
                guard let decoded = try? JSONDecoder().decode(Ownership.self, from: data) else { return true }
                storedOwnership = decoded
            } else { storedOwnership = Ownership() }
            return !mappingIsValid(for: list, ownership: storedOwnership, ledger: storedLedger)
        } catch { return true }
    }

    private func recoverCredentialMigration() throws {
        let journal = support.appending(path: "credential-migration.json")
        guard FileManager.default.fileExists(atPath: journal.path) else { return }
        if recoveryIsProtected() { throw CocoaError(.fileReadCorruptFile) }
        let transaction = try JSONDecoder().decode(ProfileCredentialMigration.self, from: Data(contentsOf: journal))
        guard transaction.isValid() else { throw CocoaError(.fileReadCorruptFile) }
        let ledger = try readSnapshot(ledgerURL)
        let ownership = try readSnapshot(ownershipURL)
        let isPrevious = ledger == transaction.previousLedger && ownership == transaction.previousOwnership
        let isNext = ledger == transaction.nextLedger && ownership == transaction.nextOwnership
        if !isPrevious && !isNext {
            let mixedPreviousLedger = ledger == transaction.previousLedger && ownership == transaction.nextOwnership
            let mixedNextLedger = ledger == transaction.nextLedger && ownership == transaction.previousOwnership
            guard mixedPreviousLedger || mixedNextLedger else { throw CocoaError(.fileReadCorruptFile) }
            try writeRaw(transaction.previousLedger, to: ledgerURL)
            try writeRaw(transaction.previousOwnership, to: ownershipURL)
        }
        try FileManager.default.removeItem(at: journal)
    }

    private func migrateLegacyReplacements() throws {
        var scopes: [String: UUID] = [:]
        var evidence = ledger
        var next = ownership
        for item in profiles {
            guard let prior = ownership.replacements[item.id] else { continue }
            guard ledger.confirmed.contains(item.id), !ledger.revoked.contains(item.id),
                  !ledger.revoked.contains(prior.uuidString), prior.uuidString.lowercased() != item.id.lowercased() else {
                ownershipReadable = false
                return
            }
            let fresh = UUID()
            evidence.revoked.insert(prior.uuidString)
            evidence.confirmed.remove(item.id)
            scopes[item.id] = fresh
            next.replacements[item.id] = fresh
        }
        evidence.currentScopes = scopes
        let previousLedger = try readSnapshot(ledgerURL)
        let previousOwnership = try readSnapshot(ownershipURL)
        let nextLedger = try JSONEncoder().encode(evidence)
        let nextOwnership = try JSONEncoder().encode(next)
        let journal = support.appending(path: "credential-migration.json")
        let transaction = ProfileCredentialMigration.make(previousLedger: previousLedger, previousOwnership: previousOwnership,
                                                          nextLedger: nextLedger, nextOwnership: nextOwnership)
        do {
            try JSONEncoder().encode(transaction).write(to: journal, options: .atomic)
            try writeRaw(nextLedger, to: ledgerURL)
            try writeRaw(nextOwnership, to: ownershipURL)
            try FileManager.default.removeItem(at: journal)
            ledger = evidence
            ownership = next
        } catch {
            do { try recoverCredentialMigration() }
            catch { /* The journal preserves both old versions for the next launch. */ }
            ownershipReadable = false
        }
    }

    private func persist(_ value: Ownership) throws {
        guard ownershipReadable else { throw CoreError("登录归属记录损坏，无法安全删除环境。") }
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: ownershipURL, options: .atomic)
        ownership = value
    }

    @discardableResult
    public func create(name: String) throws -> Profile {
        guard !invalidList, !listProtected else { throw CoreError("环境清单需要修复") }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = Profile(name: trimmed.isEmpty ? "新环境" : trimmed)
        try FileManager.default.createDirectory(at: directory(for: profile.id), withIntermediateDirectories: true)
        try confirmNewID(profile.id)
        let candidate = profiles + [profile]
        try JSONEncoder().encode(candidate).write(to: manifest, options: .atomic)
        profiles = candidate
        return profile
    }

    public func rename(_ id: String, to name: String) {
        guard !invalidList, !listProtected else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = trimmed
        save()
    }

    /// Deletes an environment and everything it owned.
    ///
    /// Only the app can switch environments and rebuild every live store.
    public func remove(_ id: String) throws {
        guard profiles.count > 1, profiles.contains(where: { $0.id == id }) else { return }
        guard activeID != id else { throw CoreError("请先切换到其他环境再删除当前环境。") }
        guard !switching, ownershipReadable, !invalidList, !listProtected, !FileManager.default.fileExists(atPath: journal.path) else {
            throw CoreError("登录归属记录或环境清单需要修复，未删除环境。")
        }
        var next = ownership
        if next.owner == id { next.owner = nil; next.binding = nil }
        var revoked = next.revoked ?? []
        revoked.insert(id)
        if let prior = next.replacements[id] { revoked.insert(prior.uuidString) }
        next.revoked = revoked
        next.replacements[id] = UUID()
        let remaining = profiles.filter { $0.id != id }
        let candidate = try JSONEncoder().encode(remaining)
        let transaction = Deletion(id: id, stage: UUID(), previous: ownership,
                                   originalManifest: try Data(contentsOf: manifest), candidateManifest: candidate)
        let bytes = try JSONEncoder().encode(transaction)
        var pending = ledger
        pending.pendingDigest = Data(SHA256.hash(data: bytes))
        try saveLedger(pending)
        try bytes.write(to: journal, options: .atomic)
        do {
            let directory = directory(for: id)
            try beforeDeletionStep?("directory")
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.moveItem(at: directory, to: support.appending(path: "retired-" + transaction.stage.uuidString))
            }
            try beforeDeletionStep?("ownership")
            try persist(next)
            try beforeDeletionStep?("manifest")
            try candidate.write(to: manifest, options: .atomic)
            var decision = ledger
            decision.committedDigest = decision.pendingDigest
            decision.pendingDigest = nil
            decision.committedDeletion = transaction.stage
            decision.confirmed.remove(id)
            decision.revoked.insert(id)
            if let scope = decision.currentScopes?.removeValue(forKey: id) { decision.revoked.insert(scope.uuidString) }
            try beforeDeletionStep?("ledger")
            try saveLedger(decision)
        } catch {
            ownership = transaction.previous
            do { try recoverDeletion() } catch { invalidList = true }
            throw error
        }
        profiles = remaining
        defaults.removeObject(forKey: "videoWatchlist." + id)
        do { try recoverDeletion() } catch { mayNeedSignIn = true } // Commit is durable. Retry only cleanup at launch.
    }

    private var switching = false

    public func prepareSwitch<Value>(to id: String, flush: @MainActor () throws -> Void,
                                     build: @MainActor (URL, String) async throws -> Value) async throws -> Value {
        guard !switching, !invalidList, !recoveryRequired, activeID != id, profiles.contains(where: { $0.id == id }) else {
            throw CoreError("无法切换环境，请稍后重试。")
        }
        switching = true
        defer { switching = false }
        let original = activeID
        let service = keychainService(for: id)
        try flush()
        let ready = try await build(directory(for: id), service)
        try Task.checkCancellation()
        guard activeID == original, profiles.contains(where: { $0.id == id }),
              keychainService(for: id) == service else { throw CancellationError() }
        try flush()
        if !listProtected { try JSONEncoder().encode(profiles).write(to: manifest, options: .atomic) }
        defaults.set(id, forKey: "activeProfile")
        activeID = id
        refreshWatchlist()
        return ready
    }

    public func activate(_ id: String) {
        guard !switching, profiles.contains(where: { $0.id == id }) else { return }
        activeID = id
        refreshWatchlist()
        save()
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: manifest),
              let saved = try? JSONDecoder().decode([Profile].self, from: data) else {
            if FileManager.default.fileExists(atPath: manifest.path) { invalidList = true }
            return
        }
        profiles = saved
        activeID = defaults.string(forKey: "activeProfile") ?? saved.first?.id ?? ""
    }

    private func save() {
        guard !invalidList, !listProtected else { return }
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(profiles) {
            try? data.write(to: manifest, options: .atomic)
        }
        defaults.set(activeID, forKey: "activeProfile")
    }

    /// An install from before environments existed keeps its data: the files move
    /// into the first environment instead of being orphaned at the root, where
    /// nothing would read them again.
    private func migrateLegacyIfNeeded() {
        guard !FileManager.default.fileExists(atPath: manifest.path) else { return }

        // A environment directory with no manifest means a migration was
        // interrupted between moving the files and recording that it had run.
        // Creating a *new* first environment there would leave the moved data in a
        // directory nothing points at, which is the same as deleting it.
        if let adopted = adoptedExistingDirectory() {
            profiles = [adopted]
            activeID = adopted.id
            save()
            moveLegacyItems(into: directory(for: adopted.id))
            return
        }

        let present = Self.legacyItems.filter {
            FileManager.default.fileExists(atPath: support.appending(path: $0).path)
        }
        guard !present.isEmpty else { return }
        // Legacy files prove that there is local data to move. They do not
        // identify the owner of credentials left on this device.
        let first = Profile(name: "默认环境")
        let root = directory(for: first.id)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Recorded before the files are moved, so an interruption leaves a manifest
        // that points at the directory instead of a directory nothing points at.
        profiles = [first]
        activeID = first.id
        save()
        moveLegacyItems(into: root)
    }

    /// A directory under `Profiles/` that already holds something, if any.
    private func adoptedExistingDirectory() -> Profile? {
        let parent = support.appending(path: "Profiles", directoryHint: .isDirectory)
        guard let entries = try? FileManager.default.contentsOfDirectory(at: parent,
                                                                        includingPropertiesForKeys: nil) else {
            return nil
        }
        let directories = entries.filter {(try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        // Newest first: if more than one survived an interruption, the most recent
        // is the one that was being migrated.
        let newest = directories.sorted {
            let left = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let right = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return left > right
        }.first
        guard let newest else { return nil }
        return Profile(id: newest.lastPathComponent, name: "默认环境")
    }

    /// Moves anything still at the support root into an environment.
    private func moveLegacyItems(into root: URL) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for item in Self.legacyItems where FileManager.default.fileExists(atPath: support.appending(path: item).path) {
            let destination = root.appending(path: item)
            guard !FileManager.default.fileExists(atPath: destination.path) else { continue }
            try? FileManager.default.moveItem(at: support.appending(path: item), to: destination)
        }
    }
}
