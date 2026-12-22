import Foundation
import Observation

public struct TideInterfaceVersion: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var createdAt: Date
    public var text: TideInterfaceText

    public init(id: String, createdAt: Date, text: TideInterfaceText) {
        self.id = id
        self.createdAt = createdAt
        self.text = text
    }
}

public struct TideInterfaceHistoryRecord: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var createdAt: Date
    public var fromID: String?
    public var toID: String
    public var diff: TideInterfaceDiff

    public init(id: String, createdAt: Date, fromID: String?, toID: String,
                diff: TideInterfaceDiff) {
        self.id = id
        self.createdAt = createdAt
        self.fromID = fromID
        self.toID = toID
        self.diff = diff
    }
}

public struct TideInterfacePackage: Codable, Sendable, Hashable {
    public static let currentVersion = 1
    public var schemaVersion: Int
    public var texts: [TideInterfaceText]

    public init(schemaVersion: Int = TideInterfacePackage.currentVersion,
                texts: [TideInterfaceText]) {
        self.schemaVersion = schemaVersion
        self.texts = texts
    }
}

/// The canonical text store. It keeps the active text, an isolated draft,
/// versions and seven days of diff history. A draft never changes what the
/// running interface renders.
@MainActor
@Observable
public final class TideInterfaceStore {
    public private(set) var active: TideInterfaceText?
    public private(set) var draft: TideInterfaceText?
    public private(set) var userTexts: [TideInterfaceText] = []
    public private(set) var versions: [TideInterfaceVersion] = []
    public private(set) var history: [TideInterfaceHistoryRecord] = []
    public private(set) var lastError: String?
    public private(set) var recoveryNote: String?
    /// Capability grants and their audit events, bound to text content hashes.
    public let authorization: TideAuthorizationStore

    public static let historyRetention: TimeInterval = 7 * 24 * 60 * 60

    /// A Debug-only directory override used by interface tests so one case
    /// cannot leave an applied page behind for the next one.
    public static func directoryName(environment: [String: String]) -> String {
#if DEBUG
        if let name = environment["NK_INTERFACE_DIR"], name.hasPrefix("interface-"),
           name.count <= 80, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) {
            return name
        }
#endif
        return "Interface"
    }

    private let directory: URL
    private let now: () -> Date
    private var textsDirectory: URL { directory.appending(path: "texts", directoryHint: .isDirectory) }
    private var versionsDirectory: URL { directory.appending(path: "versions", directoryHint: .isDirectory) }
    private var historyDirectory: URL { directory.appending(path: "history", directoryHint: .isDirectory) }
    private var activeURL: URL { directory.appending(path: "active.json") }
    private var previousURL: URL { directory.appending(path: "active.previous.json") }
    private var draftURL: URL { directory.appending(path: "draft.json") }

    public init(directory: URL, now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.now = now
        authorization = TideAuthorizationStore(
            directory: directory.appending(path: "authorizations", directoryHint: .isDirectory),
            now: now)
        load()
        seedFromEnvironment()
    }

    /// Writes a text supplied through the environment, used by interface
    /// tests to install a text with a capability request without a UI flow.
    /// It is Debug-only and never applies the text.
    private func seedFromEnvironment() {
#if DEBUG
        guard let encoded = ProcessInfo.processInfo.environment["NK_INTERFACE_SEED_TEXT"],
              let data = Data(base64Encoded: encoded),
              let text = try? TideInterfaceCodec.decode(data) else { return }
        try? writeUser(text)
        refreshUsers()
#endif
    }

    public var official: TideInterfaceText {
        (try? TideInterfaceCodec.migrate(TidePageCodec.official()))
            ?? TideInterfaceText(id: TidePageDocument.officialID, name: "汐页",
                                 root: "home", interfaces: [])
    }

    public var allTexts: [TideInterfaceText] {
        [official] + userTexts
    }

    public var appliedTitle: String { active?.name ?? "原首页" }

    public func text(id: String) -> TideInterfaceText? {
        if id == official.id { return official }
        return userTexts.first { $0.id == id }
    }

    // MARK: - Active text and drafts

    public func applyOfficial() {
        do { try apply(official) } catch { lastError = TideInterfaceCodec.readable(error) }
    }

    @discardableResult
    public func apply(_ text: TideInterfaceText) throws -> TideInterfaceText {
        try TideInterfaceCodec.validate(text)
        let diagnostics = authorization.diagnostics(text: text)
        guard diagnostics.isEmpty else {
            lastError = diagnostics.map(\.message).joined(separator: "\n")
            throw TidePageFailure(diagnostics[0])
        }
        let old = active
        if text.id != official.id { try writeUser(text) }
        try persistActive(text)
        try recordVersion(text)
        recordHistory(from: old, to: text)
        active = text
        draft = nil
        try? FileManager.default.removeItem(at: draftURL)
        lastError = nil
        recoveryNote = nil
        refreshUsers()
        return text
    }

    public func apply(id: String) throws {
        guard let text = text(id: id) else { throw TidePageFailure("找不到这个界面文本") }
        try apply(text)
    }

    public func restoreLegacyHome() {
        active = nil
        try? FileManager.default.removeItem(at: activeURL)
        try? FileManager.default.removeItem(at: previousURL)
        lastError = nil
        recoveryNote = nil
    }

    @discardableResult
    public func copy(_ text: TideInterfaceText, name: String? = nil) throws -> TideInterfaceText {
        var copy = text
        copy.id = TideInterfaceCodec.newUserID()
        copy.author = nil
        let requested = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        copy.name = String((requested.isEmpty ? text.name + " 副本" : requested).prefix(40))
        try TideInterfaceCodec.validate(copy)
        // A copy is a draft candidate: it is not written until the editor
        // saves a draft or the reader confirms a commit.
        return copy
    }

    public func saveDraft(_ text: TideInterfaceText) throws {
        try TideInterfaceCodec.validate(text)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try TideInterfaceCodec.encode(text).write(to: draftURL, options: .atomic)
        draft = text
        lastError = nil
    }

    /// Discards the draft. An editor may pass its text id so cancelling one
    /// editor cannot delete an unrelated draft that is waiting in the studio.
    public func discardDraft(ifID id: String? = nil) {
        if let id, draft?.id != id { return }
        draft = nil
        try? FileManager.default.removeItem(at: draftURL)
    }

    @discardableResult
    public func commitDraft() throws -> TideInterfaceText {
        guard let draft else { throw TidePageFailure("没有草稿可保存") }
        return try apply(draft)
    }

    public func pendingDiagnostics(_ text: TideInterfaceText) -> [TideDiagnostic] {
        authorization.diagnostics(text: text)
    }

    /// The bridge names a script may call for this content, based on the
    /// grants the reader approved.
    public func authorizedBridges(for text: TideInterfaceText) -> Set<String> {
        let hash = TideAuthorizationStore.contentHash(text)
        var result = Set<String>()
        for request in text.main.scripts {
            for bridge in request.bridges where authorization.isAuthorized(
                textID: text.id, contentHash: hash, capabilityID: "\(request.id).\(bridge)") {
                result.insert(bridge)
            }
        }
        // A node's own script names its bridges per node.
        for node in TideAuthorizationStore.nodes(in: text) {
            for bridge in node.scriptBridges ?? [] where authorization.isAuthorized(
                textID: text.id, contentHash: hash, capabilityID: "script.\(node.id).\(bridge)") {
                result.insert(bridge)
            }
        }
        return result
    }

    /// Grants that apply to one node's script bridges.
    public func authorizedBridges(for text: TideInterfaceText, nodeID: String) -> Set<String> {
        let hash = TideAuthorizationStore.contentHash(text)
        var result = Set<String>()
        for node in TideAuthorizationStore.nodes(in: text) where node.id == nodeID {
            for bridge in node.scriptBridges ?? [] where authorization.isAuthorized(
                textID: text.id, contentHash: hash, capabilityID: "script.\(node.id).\(bridge)") {
                result.insert(bridge)
            }
        }
        return result
    }

    /// Domains this content may reach, only when a matching grant was given.
    public func authorizedDomains(for text: TideInterfaceText) -> Set<String> {
        let hash = TideAuthorizationStore.contentHash(text)
        var result = Set<String>()
        for grant in text.network where authorization.isAuthorized(
            textID: text.id, contentHash: hash, capabilityID: "network.\(grant.domain)") {
            result.insert(grant.domain)
        }
        return result
    }

    /// Grants every capability a text asks for with one decision. This is the
    /// "允许这份文本" button; it never grants across texts.
    public func authorizeAll(_ text: TideInterfaceText,
                              decision: TideAuthorizationDecision, detail: String) {
        let hash = TideAuthorizationStore.contentHash(text)
        var ids = text.main.capabilities.map(\.id)
        ids += text.main.manifests.flatMap { $0.capabilities.map(\.id) }
        for script in text.main.scripts {
            for bridge in script.bridges { ids.append("\(script.id).\(bridge)") }
        }
        ids += text.network.map { "network.\($0.domain)" }
        for node in TideAuthorizationStore.nodes(in: text) {
            for bridge in node.scriptBridges ?? [] { ids.append("script.\(node.id).\(bridge)") }
        }
        for id in ids {
            authorization.record(textID: text.id, contentHash: hash, capabilityID: id,
                                decision: decision, detail: detail)
        }
    }

    public func authorize(_ text: TideInterfaceText, capabilityID: String,
                          decision: TideAuthorizationDecision, detail: String) {
        authorization.record(textID: text.id,
                             contentHash: TideAuthorizationStore.contentHash(text),
                             capabilityID: capabilityID, decision: decision, detail: detail)
    }

    public func revoke(textID: String, capabilityID: String) {
        authorization.revoke(textID: textID, capabilityID: capabilityID)
    }

    public func diff(_ text: TideInterfaceText, base: TideInterfaceText? = nil) -> TideInterfaceDiff {
        TideInterfaceDiffEngine.diff(from: base ?? active ?? official, to: text)
    }

    // MARK: - Import, export and versions

    @discardableResult
    public func importText(_ data: Data, apply applyNow: Bool = false) throws -> TideInterfaceText {
        var text: TideInterfaceText
        do {
            text = try TideInterfaceCodec.decode(data)
        } catch {
            // First-generation page files are migrated into canonical text.
            text = try TideInterfaceCodec.migrate(TidePageCodec.decode(data))
        }
        if text.id == official.id || userTexts.contains(where: { $0.id == text.id }) {
            text.id = TideInterfaceCodec.newUserID()
        }
        try TideInterfaceCodec.validate(text)
        try writeUser(text)
        refreshUsers()
        if applyNow { try apply(text) }
        return text
    }

    public func exportText(_ text: TideInterfaceText) throws -> Data {
        try TideInterfaceCodec.encode(text)
    }

    /// Exports the named interfaces plus every interface they reference, so
    /// a per-interface share stays valid when imported elsewhere.
    public func exportInterfaces(_ text: TideInterfaceText, ids: [String]) throws -> Data {
        var selected = Set(ids)
        var changed = true
        while changed {
            changed = false
            for interface in text.interfaces where selected.contains(interface.id) {
                for reference in Self.references(in: interface.nodes) where !selected.contains(reference) {
                    selected.insert(reference)
                    changed = true
                }
            }
        }
        let interfaces = text.interfaces.filter { selected.contains($0.id) }
        guard let root = ids.first(where: { selected.contains($0) }) ?? interfaces.first?.id else {
            throw TidePageFailure("没有可导出的界面")
        }
        let subset = TideInterfaceText(id: text.id, name: text.name, author: text.author,
                                       appearance: text.appearance, motion: text.motion,
                                       presentation: text.presentation, root: root,
                                       interfaces: interfaces)
        return try exportText(subset)
    }

    /// Merges the interfaces from an exported text into an existing user text.
    @discardableResult
    public func importInterfaces(_ data: Data, into documentID: String) throws -> TideInterfaceText {
        let incoming = try importText(data)
        guard var target = userTexts.first(where: { $0.id == documentID }) else {
            throw TidePageFailure("找不到要合并的界面文本")
        }
        for interface in incoming.interfaces {
            if let index = target.interfaces.firstIndex(where: { $0.id == interface.id }) {
                target.interfaces[index] = interface
            } else {
                target.interfaces.append(interface)
            }
        }
        try TideInterfaceCodec.validate(target)
        try writeUser(target)
        refreshUsers()
        return target
    }

    private static func references(in nodes: [TideNode]) -> Set<String> {
        var result = Set<String>()
        for node in nodes {
            if let reference = node.reference { result.insert(reference) }
            result.formUnion(references(in: node.children ?? []))
        }
        return result
    }

    /// Reads a manifest list without installing anything. The studio shows the
    /// entries and their required capabilities before the reader decides.
    public func readManifestPackage(_ data: Data) throws -> TideManifestPackage {
        try TideManifestPackageCodec.decode(data)
    }

    /// Stores a manifest list as a draft interface text. The manifest becomes
    /// an interface whose nodes describe each entry, so the reader can review
    /// and edit it like any other text before applying it.
    @discardableResult
    public func importManifestPackage(_ data: Data) throws -> TideInterfaceText {
        let package = try readManifestPackage(data)
        var interfaces: [TideInterface] = []
        var used = Set<String>()
        for manifest in package.manifests {
            let interfaceID = TideInterfaceCodec.safeID(manifest.id)
            var nodes: [TideNode] = [
                TideNode(id: "header-\(interfaceID)", kind: .header,
                         title: manifest.name,
                         subtitle: "\(manifest.kind.rawValue) · \(manifest.version)")
            ]
            for capability in manifest.capabilities {
                nodes.append(TideNode(id: "cap-\(interfaceID)-\(capability.id)", kind: .text,
                                      text: "需要能力：\(capability.purpose)",
                                      data: TideDataSpec(visible: true)))
            }
            if !manifest.main.isEmpty {
                nodes.append(TideNode(id: "main-\(interfaceID)", kind: .text,
                                      text: manifest.main))
            }
            if !manifest.look.isEmpty {
                nodes.append(TideNode(id: "look-\(interfaceID)", kind: .text,
                                      text: manifest.look))
            }
            interfaces.append(TideInterface(id: interfaceID, name: manifest.name, nodes: nodes))
            used.insert(interfaceID)
        }
        let capabilities = package.manifests.flatMap(\.capabilities)
        let text = TideInterfaceText(id: TideInterfaceCodec.newUserID(),
                                     name: package.name,
                                     main: TideMain(root: interfaces.first?.id ?? "manifest",
                                                    interfaces: interfaces,
                                                    capabilities: capabilities),
                                     look: TideLook())
        try TideInterfaceCodec.validate(text)
        try writeUser(text)
        refreshUsers()
        return text
    }

    public func exportPackage(_ texts: [TideInterfaceText]) throws -> Data {
        guard !texts.isEmpty, texts.count <= TideInterfaceText.maximumInterfaces else {
            throw TidePageFailure("界面包需要 1–\(TideInterfaceText.maximumInterfaces) 个文本")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(TideInterfacePackage(texts: texts))
    }

    @discardableResult
    public func importPackage(_ data: Data, apply applyNow: Bool = false) throws -> [TideInterfaceText] {
        guard data.count <= TideInterfaceText.maximumBytes else {
            throw TidePageFailure("界面包超过 256 KB 限制")
        }
        let package: TideInterfacePackage
        do { package = try JSONDecoder().decode(TideInterfacePackage.self, from: data) }
        catch { throw TidePageFailure("无法解析界面包：\(TideInterfaceCodec.readable(error))") }
        guard package.schemaVersion == TideInterfacePackage.currentVersion,
              !package.texts.isEmpty else { throw TidePageFailure("界面包为空或版本不支持") }
        var imported: [TideInterfaceText] = []
        for var text in package.texts {
            if text.id == official.id || userTexts.contains(where: { $0.id == text.id }) {
                text.id = TideInterfaceCodec.newUserID()
            }
            try TideInterfaceCodec.validate(text)
            try writeUser(text)
            imported.append(text)
        }
        refreshUsers()
        if applyNow, let first = imported.first { try apply(first) }
        return imported
    }

    public func remove(_ text: TideInterfaceText) {
        guard text.id != official.id else { return }
        try? FileManager.default.removeItem(at: userFile(text.id))
        if active?.id == text.id {
            active = nil
            try? FileManager.default.removeItem(at: activeURL)
            try? FileManager.default.removeItem(at: previousURL)
        }
        refreshUsers()
    }

    public func rollback(to versionID: String) throws {
        guard let version = versions.first(where: { $0.id == versionID }) else {
            throw TidePageFailure("找不到这个版本")
        }
        try apply(version.text)
    }

    public func cleanupHistory(reference: Date? = nil) {
        let cutoff = (reference ?? now()).addingTimeInterval(-Self.historyRetention)
        let urls = (try? FileManager.default.contentsOfDirectory(at: historyDirectory,
                                                               includingPropertiesForKeys: nil)) ?? []
        for url in urls {
            guard let data = try? Data(contentsOf: url),
                  let record = try? JSONDecoder().decode(TideInterfaceHistoryRecord.self, from: data)
            else { continue }
            if record.createdAt < cutoff { try? FileManager.default.removeItem(at: url) }
        }
        refreshHistory()
    }

    // MARK: - Disk

    private func userFile(_ id: String) -> URL {
        textsDirectory.appending(path: TideInterfaceCodec.safeID(id) + ".json")
    }

    private func writeUser(_ text: TideInterfaceText) throws {
        try FileManager.default.createDirectory(at: textsDirectory, withIntermediateDirectories: true)
        try TideInterfaceCodec.encode(text).write(to: userFile(text.id), options: .atomic)
    }

    private func persistActive(_ text: TideInterfaceText) throws {
        let data = try TideInterfaceCodec.encode(text)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: activeURL.path),
           let current = try? Data(contentsOf: activeURL),
           (try? decodeAny(current)) != nil {
            try? current.write(to: previousURL, options: .atomic)
        }
        try data.write(to: activeURL, options: .atomic)
    }

    private func recordVersion(_ text: TideInterfaceText) throws {
        try FileManager.default.createDirectory(at: versionsDirectory, withIntermediateDirectories: true)
        let version = TideInterfaceVersion(id: fileID(), createdAt: now(), text: text)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(version).write(to: versionsDirectory.appending(path: version.id + ".json"),
                                           options: .atomic)
        refreshVersions()
    }

    private func recordHistory(from old: TideInterfaceText?, to new: TideInterfaceText) {
        try? FileManager.default.createDirectory(at: historyDirectory, withIntermediateDirectories: true)
        let record = TideInterfaceHistoryRecord(id: fileID(), createdAt: now(), fromID: old?.id,
                                                toID: new.id,
                                                diff: TideInterfaceDiffEngine.diff(from: old, to: new))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try? encoder.encode(record).write(to: historyDirectory.appending(path: record.id + ".json"),
                                          options: .atomic)
        cleanupHistory()
    }

    private func fileID() -> String {
        String(Int(now().timeIntervalSince1970 * 1000)) + "-" + UUID().uuidString.lowercased()
    }

    private func decodeAny(_ data: Data) throws -> TideInterfaceText {
        // The decoder itself upgrades a v2 document, so one path covers every
        // stored generation.
        do { return try TideInterfaceCodec.decode(data) }
        catch { return try TideInterfaceCodec.migrate(TidePageCodec.decode(data)) }
    }

    /// Reads a stored text of any known generation and returns the current
    /// shape. A v2 file migrates once and is written back in v3 form.
    public func loadMigrated(_ data: Data) throws -> TideInterfaceText {
        let text = try decodeAny(data)
        guard text.schemaVersion < TideInterfaceText.currentVersion else { return text }
        return try TideInterfaceCodec.migrate(fromV2: text)
    }

    private func refreshUsers() {
        var found: [TideInterfaceText] = []
        let urls = (try? FileManager.default.contentsOfDirectory(at: textsDirectory,
                                                               includingPropertiesForKeys: nil)) ?? []
        for url in urls where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url), let text = try? decodeAny(data),
                  text.id != official.id else { continue }
            found.append(text)
        }
        // Keep first-generation user pages readable while they are migrated.
        let legacy = directory.appending(path: "pages", directoryHint: .isDirectory)
        let legacyURLs = (try? FileManager.default.contentsOfDirectory(at: legacy,
                                                                      includingPropertiesForKeys: nil)) ?? []
        for url in legacyURLs where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let document = try? TidePageCodec.decode(data),
                  let text = try? TideInterfaceCodec.migrate(document),
                  text.id != official.id, !found.contains(where: { $0.id == text.id }) else { continue }
            found.append(text)
        }
        userTexts = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func refreshVersions() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: versionsDirectory,
                                                               includingPropertiesForKeys: nil)) ?? []
        versions = urls.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(TideInterfaceVersion.self, from: data)
        }.sorted { $0.createdAt > $1.createdAt }
    }

    private func refreshHistory() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: historyDirectory,
                                                               includingPropertiesForKeys: nil)) ?? []
        history = urls.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(TideInterfaceHistoryRecord.self, from: data)
        }.sorted { $0.createdAt > $1.createdAt }
    }

    private func load() {
        lastError = nil
        recoveryNote = nil
        refreshUsers()
        refreshVersions()
        refreshHistory()
        cleanupHistory()

        if FileManager.default.fileExists(atPath: draftURL.path),
           let data = try? Data(contentsOf: draftURL), let saved = try? decodeAny(data) {
            draft = saved
        }

        guard FileManager.default.fileExists(atPath: activeURL.path) else {
            active = nil
            return
        }
        do {
            let data = try Data(contentsOf: activeURL)
            if let canonical = try? TideInterfaceCodec.decode(data) {
                active = canonical
                if canonical.schemaVersion < TideInterfaceText.currentVersion {
                    try? persistActive(canonical)
                }
            } else {
                // A first-generation active file is migrated once, so the
                // canonical text becomes the only persisted source afterwards.
                let migrated = try TideInterfaceCodec.migrate(TidePageCodec.decode(data))
                active = migrated
                try? persistActive(migrated)
            }
        } catch {
            let reason = TideInterfaceCodec.readable(error)
            if let previous = try? Data(contentsOf: previousURL),
               let recovered = try? decodeAny(previous) {
                active = recovered
                recoveryNote = "上次应用的界面文本无法读取，已保留上一个有效版本（\(reason)）"
            } else {
                active = nil
                lastError = "上次应用的界面文本无法读取，已回到原首页（\(reason)）"
            }
        }
    }
}
