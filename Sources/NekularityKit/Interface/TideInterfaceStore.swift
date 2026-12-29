import CryptoKit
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
    public private(set) var draftRevision: DraftRevision?
    @ObservationIgnored private var draftBytes: Data?
    @ObservationIgnored var beforeStorageStep: ((String) throws -> Void)?

    /// An editor can only replace the exact draft it opened or last saved.
    /// Reopening the store issues a fresh handle, even for identical text.
    public struct DraftRevision: Sendable, Hashable {
        public let textID: String
        fileprivate let generation = UUID()
    }

    /// Keep the canonical top-level fields readable by older clients. The extra
    /// generation lets another open store detect a delete-and-recreate cycle.
    private struct DraftFile: Encodable {
        let text: TideInterfaceText
        let generation: UUID
        private enum Metadata: String, CodingKey { case draftGeneration }
        func encode(to encoder: Encoder) throws {
            try text.encode(to: encoder)
            var metadata = encoder.container(keyedBy: Metadata.self)
            try metadata.encode(generation, forKey: .draftGeneration)
        }
    }

    public private(set) var userTexts: [TideInterfaceText] = []
    public private(set) var versions: [TideInterfaceVersion] = []
    public private(set) var history: [TideInterfaceHistoryRecord] = []
    public private(set) var lastError: String?
    public private(set) var recoveryNote: String?
    public private(set) var recoveryRequired = false
    /// Capability grants and their audit events, bound to text content hashes.
    public let authorization: TideAuthorizationStore
    /// Debug-only manifest preview input injected at launch assembly; always
    /// `nil` in Release or when constructed without a launch adapter.
    public let debugManifestInput: TideInterfaceLaunch.SeedInput?

    public static let historyRetention: TimeInterval = 7 * 24 * 60 * 60

    /// Compatibility forwarder to `TideInterfaceLaunch`.
    public static func directoryName(environment: [String: String]) -> String {
        TideInterfaceLaunch.fromEnvironment(environment).directoryName
    }

    private let directory: URL
    private let now: () -> Date
    private var textsDirectory: URL { directory.appending(path: "texts", directoryHint: .isDirectory) }
    private var versionsDirectory: URL { directory.appending(path: "versions", directoryHint: .isDirectory) }
    private var historyDirectory: URL { directory.appending(path: "history", directoryHint: .isDirectory) }
    private var activeURL: URL { directory.appending(path: "active.json") }
    private var previousURL: URL { directory.appending(path: "active.previous.json") }
    private var draftURL: URL { directory.appending(path: "draft.json") }
    private var homeSelectionURL: URL { directory.appending(path: "home-selection-v1") }

    private enum HomeSelection: String {
        case betaDefault = "beta-official", original
        var bytes: Data { Data(rawValue.utf8) }
    }

    public init(directory: URL, now: @escaping () -> Date = Date.init,
                launch: TideInterfaceLaunch = TideInterfaceLaunch(),
                homeDefault: TideInterfaceLaunch.HomeDefault = .original) {
        self.directory = directory
        self.now = now
#if DEBUG
        self.debugManifestInput = launch.manifestData
#else
        self.debugManifestInput = nil
#endif
        authorization = TideAuthorizationStore(
            directory: directory.appending(path: "authorizations", directoryHint: .isDirectory),
            now: now)
        load()
        if homeDefault == .officialBeta { openBetaDefault() }
#if DEBUG
        if !recoveryRequired, let seed = launch.seedText {
            applyLaunchSeed(seed)
        }
#endif
    }

    /// Installs a launch-injected test text through the formal codec without
    /// applying it. Refuses to write into the production `"Interface"` directory;
    /// invalid Base64 or invalid JSON reports `lastError` and writes nothing.
    private func applyLaunchSeed(_ seed: TideInterfaceLaunch.SeedInput) {
        guard directory.lastPathComponent.hasPrefix("interface-") else {
            lastError = "测试种子只能在隔离目录（interface-*）中写入，未写入正式目录"
            return
        }
        switch seed {
        case .invalid(let reason):
            lastError = reason
        case .data(let data):
            do {
                let text = try TideInterfaceCodec.decode(data)
                try writeUser(text)
                refreshUsers()
            } catch {
                lastError = "测试种子解码失败：\(TideInterfaceCodec.readable(error))"
            }
        }
    }

    public var official: TideInterfaceText {
        (try? TideInterfaceCodec.migrate(TidePageCodec.official()))
            ?? TideInterfaceText(id: TidePageDocument.officialID, name: "汐页",
                                 root: "home", interfaces: [])
    }

    /// A default is not an application: no active snapshot, publication history,
    /// draft change or authorization. Only the library's default marker is persisted.
    private func openBetaDefault() {
        guard active == nil, !recoveryRequired, lastError == nil, authorization.persistenceError == nil else { return }
        do {
            let selection = try readIfPresent(homeSelectionURL)
            if let selection {
                // A downgrade can apply and restore without updating this marker.
                // Keep any evidence of that prior application ahead of the default.
                if selection == HomeSelection.original.bytes { return }
                guard selection == HomeSelection.betaDefault.bytes else { throw CocoaError(.fileReadCorruptFile) }
                guard try isMissing(previousURL),
                      try hasNoRecords(in: versionsDirectory), try hasNoRecords(in: historyDirectory) else { return }
            } else {
                // Before the marker, restoring Original did not record intent but
                // did leave the Interface directory, even before the first apply.
                // A preexisting directory without an active text is ambiguous.
                guard try isMissing(directory) else { return }
            }
            let builtIn = official
            try Self.validateBetaDefault(builtIn)
            if selection == nil { try transact([Change(.homeSelection, HomeSelection.betaDefault.bytes)]) }
            active = builtIn
        } catch {
            if !recoveryRequired { lastError = "未启用测试版默认首页，已保留原首页。\(TideInterfaceCodec.readable(error))" }
        }
    }

    /// Even an already authorized built-in must not silently start a script or
    /// use/consume a grant here. Future official editions pass the same guard.
    static func validateBetaDefault(_ text: TideInterfaceText) throws {
        try TideInterfaceCodec.validate(text)
        guard text.id == TidePageDocument.officialID,
              TideAuthorizationStore.capabilityRequests(for: text).isEmpty,
              text.main.scripts.isEmpty,
              TideAuthorizationStore.nodes(in: text).allSatisfy({ $0.script == nil }) else {
            throw TidePageFailure("官方默认首页必须是不请求权限或运行脚本的内置界面。")
        }
    }

    private func isMissing(_ url: URL) throws -> Bool {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return false
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return true
        }
    }

    private func hasNoRecords(in directory: URL) throws -> Bool {
        if try isMissing(directory) { return true }
        // Count damaged records too; a rolled-back transaction can leave an empty directory.
        return try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .allSatisfy { !$0.hasSuffix(".json") }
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
        try publish(text)
    }

    @discardableResult
    private func publish(_ text: TideInterfaceText, clearing expected: DraftRevision? = nil,
                         additional: [TideInterfaceText] = []) throws -> TideInterfaceText {
        try requireWritable()
        if let expected { try checkDraft(expected, textID: text.id) }
        let data = try storageData(text)
        let diagnostics = authorization.diagnostics(text: text)
        guard diagnostics.isEmpty else {
            lastError = diagnostics.map(\.message).joined(separator: "\n")
            throw TidePageFailure(diagnostics[0])
        }
        let version = TideInterfaceVersion(id: fileID(), createdAt: now(), text: text)
        let record = TideInterfaceHistoryRecord(id: fileID(), createdAt: now(), fromID: active?.id,
                                                toID: text.id, diff: TideInterfaceDiffEngine.diff(from: active, to: text))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var changes = try additional.map { Change(.user($0.id), try storageData($0)) }
        if text.id != official.id { changes.append(Change(.user(text.id), data)) }
        if let current = try readIfPresent(activeURL), (try? decodeAny(current)) != nil {
            changes.append(Change(.previous, current))
        }
        changes.append(Change(.version(version.id), try encoder.encode(version)))
        changes.append(Change(.history(record.id), try encoder.encode(record)))
        if expected != nil { changes.append(Change(.draft, nil)) }
        if try readIfPresent(homeSelectionURL) != nil { changes.append(Change(.homeSelection, nil)) }
        changes.append(Change(.active, data))
        try transact(changes)

        // Only a committed application can consume its once permission or
        // publish any new observable state, including the draft's removal.
        if expected != nil { clearDraftState() }
        let hash = TideAuthorizationStore.contentHash(text)
        // Consume apply-time `.once` grants on apply; runtime-executed grants
        // (network domains and script bridges) stay armed for their single
        // runtime execution and are never persisted across relaunches.
        for capabilityID in TideAuthorizationStore.applyTimeCapabilityIDs(for: text) {
            authorization.consumeOnce(textID: text.id, contentHash: hash, capabilityID: capabilityID)
        }
        active = text
        lastError = nil
        recoveryNote = nil
        refreshUsers()
        refreshVersions()
        cleanupHistory()
        return text
    }

    /// Compatibility for content-based callers. An unmatched expectation still
    /// applies the selected version but cannot take ownership of another draft.
    @discardableResult
    public func commit(_ text: TideInterfaceText,
                       replacingDraft expectedDraft: TideInterfaceText? = nil) throws -> TideInterfaceText {
        guard let expectedDraft, expectedDraft.id == text.id, draft == expectedDraft else { return try apply(text) }
        return try commit(text, expectingDraft: draftRevision)
    }

    /// A nil handle is an independent editor. It never consumes a stored draft.
    @discardableResult
    public func commit(_ text: TideInterfaceText, expectingDraft expected: DraftRevision?) throws -> TideInterfaceText {
        try publish(text, clearing: expected)
    }

    public func apply(id: String) throws {
        guard let text = text(id: id) else { throw TidePageFailure("找不到这个界面文本") }
        try apply(text)
    }

    public func restoreLegacyHome() {
        do {
            try transact(originalHomeChanges)
            active = nil
            lastError = nil
            recoveryNote = nil
        } catch { lastError = TideInterfaceCodec.readable(error) }
    }

    private var originalHomeChanges: [Change] {
        [Change(.previous, nil), Change(.active, nil), Change(.homeSelection, HomeSelection.original.bytes)]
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

    private func readIfPresent(_ file: URL) throws -> Data? {
        do { return try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return nil }
    }

    private func checkDraft(_ expected: DraftRevision?, textID: String) throws {
        try requireWritable()
        guard expected == draftRevision, expected == nil || expected?.textID == textID,
              try readIfPresent(draftURL) == draftBytes else {
            throw TidePageFailure("草稿已更新、被丢弃或属于其他文本，未更改。请重新打开当前草稿。")
        }
    }

    /// Without a revision the caller may only create a draft in an empty slot.
    public func saveDraft(_ text: TideInterfaceText) throws {
        try saveDraft(text, expecting: nil)
    }

    @discardableResult
    public func saveDraft(_ text: TideInterfaceText, expecting expected: DraftRevision?) throws -> DraftRevision {
        try checkDraft(expected, textID: text.id)
        return try writeDraft(text)
    }

    private func writeDraft(_ text: TideInterfaceText) throws -> DraftRevision {
        try TideInterfaceCodec.validate(text)
        let revision = DraftRevision(textID: text.id)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(DraftFile(text: text, generation: revision.generation))
        guard data.count <= TideInterfaceText.maximumBytes else { throw TidePageFailure("草稿过大，未保存。") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try beforeStorageStep?("draft.save")
        try data.write(to: draftURL, options: .atomic)
        draftBytes = data
        draftRevision = revision
        draft = text
        lastError = nil
        return revision
    }

    public func discardDraft(expecting expected: DraftRevision) throws {
        try checkDraft(expected, textID: expected.textID)
        try beforeStorageStep?("draft.delete")
        try FileManager.default.removeItem(at: draftURL)
        clearDraftState()
        lastError = nil
    }

    private func clearDraftState() {
        draftBytes = nil
        draftRevision = nil
        draft = nil
    }

    /// Legacy commands operate on the current slot. Editors must use the
    /// revision overload rather than resolving a captured ID again at tap time.
    public func discardDraft(ifID id: String? = nil) {
        guard let current = draftRevision, id == nil || current.textID == id else { return }
        do { try discardDraft(expecting: current) }
        catch { lastError = "未能丢弃草稿：\(TideInterfaceCodec.readable(error))" }
    }

    public func discardDraft(ifMatching expected: TideInterfaceText) {
        guard draft == expected else { return }
        discardDraft(ifID: expected.id)
    }

    @discardableResult
    public func commitDraft() throws -> TideInterfaceText {
        guard let current = draft, let revision = draftRevision else { throw TidePageFailure("没有草稿可保存") }
        return try commit(current, expectingDraft: revision)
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
                textID: text.id, contentHash: hash,
                capabilityID: TideAuthorizationStore.scriptCapabilityID(scriptID: request.id, bridge: bridge)) {
                result.insert(bridge)
            }
        }
        // A node's own script names its bridges per node.
        for node in TideAuthorizationStore.nodes(in: text) {
            for bridge in node.scriptBridges ?? [] where authorization.isAuthorized(
                textID: text.id, contentHash: hash,
                capabilityID: TideAuthorizationStore.nodeScriptCapabilityID(nodeID: node.id, bridge: bridge)) {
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
                textID: text.id, contentHash: hash,
                capabilityID: TideAuthorizationStore.nodeScriptCapabilityID(nodeID: node.id, bridge: bridge)) {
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
            textID: text.id, contentHash: hash,
            capabilityID: TideAuthorizationStore.networkCapabilityID(domain: grant.domain)) {
            result.insert(grant.domain)
        }
        return result
    }

    /// Executes a per-domain network request for `text` through `TideNetworkGate`.
    /// Validates domain, path, and credential rules and atomically claims any
    /// `.once` grant BEFORE suspending on the transport, so concurrent or failed
    /// requests can never reuse a single-use grant and denied/revoked domains
    /// produce zero network sends.
    public func fetchNetwork(_ url: URL, for text: TideInterfaceText,
                             gate: TideNetworkGate = TideNetworkGate()) async throws -> Data {
        let domain = try TideNetworkGate.canRequest(url, grants: text.network,
                                                    authorizedDomains: authorizedDomains(for: text))
        let hash = TideAuthorizationStore.contentHash(text)
        let capID = TideAuthorizationStore.networkCapabilityID(domain: domain)
        try Task.checkCancellation()
        guard let execution = authorization.beginExecution(textID: text.id, contentHash: hash, capabilityID: capID) else {
            throw TidePageFailure("域名 \(domain) 未获联网授权，未发出请求")
        }
        defer { authorization.finishExecution(execution) }
        let result: Result<Data, Error>
        do {
            result = .success(try await gate.request(url, grants: text.network, authorizedDomains: [domain]) {
                self.authorization.isCurrent(execution)
            })
        } catch { result = .failure(error) }
        try Task.checkCancellation()
        guard authorization.isCurrent(execution) else { throw CancellationError() }
        return try result.get()
    }

    /// Grants every capability a text asks for with one decision. This is the
    /// "允许这份文本" button; it never grants across texts.
    public func authorizeAll(_ text: TideInterfaceText,
                              decision: TideAuthorizationDecision, detail: String) {
        let ids = Set(TideAuthorizationStore.capabilityIDs(for: text))
        _ = authorization.recordBatch(textID: text.id, contentHash: TideAuthorizationStore.contentHash(text),
                                      decisions: Dictionary(uniqueKeysWithValues: ids.map { ($0, decision) }),
                                      details: Dictionary(uniqueKeysWithValues: ids.map { ($0, detail) }))
    }

    /// Commit only the decisions shown in this prompt, in a single snapshot.
    @discardableResult
    public func authorize(_ text: TideInterfaceText, decisions: [String: TideAuthorizationDecision],
                          detailPrefix: String) -> Bool {
        let declared = Set(TideAuthorizationStore.capabilityIDs(for: text))
        guard !decisions.isEmpty, Set(decisions.keys).isSubset(of: declared) else { return false }
        var details: [String: String] = [:]
        for diagnostic in pendingDiagnostics(text) {
            if let id = diagnostic.capabilityID { details[id] = detailPrefix + diagnostic.message }
        }
        return authorization.recordBatch(textID: text.id, contentHash: TideAuthorizationStore.contentHash(text),
                                         decisions: decisions, details: details)
    }

    public func authorize(_ text: TideInterfaceText, capabilityID: String,
                          decision: TideAuthorizationDecision, detail: String) {
        authorization.record(textID: text.id,
                             contentHash: TideAuthorizationStore.contentHash(text),
                             capabilityID: capabilityID, decision: decision, detail: detail)
    }

    /// Revoke the displayed version only if this grant has not been replaced.
    @discardableResult
    public func revoke(_ expected: TideAuthorizationRecord) -> Bool {
        authorization.revoke(expected)
    }

    /// Legacy callers intentionally revoke across all content versions.
    public func revoke(textID: String, capabilityID: String) {
        authorization.revoke(textID: textID, capabilityID: capabilityID)
    }

    public func diff(_ text: TideInterfaceText, base: TideInterfaceText? = nil) -> TideInterfaceDiff {
        TideInterfaceDiffEngine.diff(from: base ?? active ?? official, to: text)
    }

    // MARK: - Import, export and versions

    /// Studio can reject a file from its metadata before reading any bytes.
    public static func importSizeFailure(package: Bool, alreadyRead: Bool) -> TidePageFailure {
        let kind = package ? "界面包" : "界面文本"
        let limit = TideInterfaceText.maximumBytes / (1024 * 1024)
        let outcome = alreadyRead ? "已读取但未导入" : "未读取"
        return TidePageFailure("\(kind)超过 \(limit) MiB 上限，\(outcome)")
    }

    // Decoding upgrades the v2 shape in memory, even when a v1 page also
    // supplies those fields. Keep the wire version from the same decoder.
    private struct ImportCandidate: Decodable {
        private enum Key: String, CodingKey { case schemaVersion }
        let version: Int
        let text: TideInterfaceText

        init(from decoder: Decoder) throws {
            version = try decoder.container(keyedBy: Key.self).decode(Int.self, forKey: .schemaVersion)
            text = try TideInterfaceText(from: decoder)
        }
    }

    private static func decodeImport(_ data: Data) throws -> TideInterfaceText {
        if let candidate = try? JSONDecoder().decode(ImportCandidate.self, from: data) {
            do {
                try TideInterfaceCodec.validate(candidate.text)
                return candidate.text
            } catch {
                // The v1 codec cannot accept a v2 or v3 document. Preserve
                // the original failure, including any structured diagnostic.
                if candidate.version == 2 || candidate.version == 3 { throw error }
            }
        }
        return try TideInterfaceCodec.migrate(TidePageCodec.decode(data))
    }

    @discardableResult
    public func importText(_ data: Data, apply applyNow: Bool = false) throws -> TideInterfaceText {
        // A legacy decode would mask this failure with its smaller page limit.
        guard data.count <= TideInterfaceText.maximumBytes else {
            throw Self.importSizeFailure(package: false, alreadyRead: true)
        }
        var text = try Self.decodeImport(data)
        if text.id == official.id || userTexts.contains(where: { $0.id == text.id }) {
            text.id = TideInterfaceCodec.newUserID()
        }
        if applyNow { return try apply(text) }
        try writeUser(text)
        refreshUsers()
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
        guard var target = userTexts.first(where: { $0.id == documentID }) else {
            throw TidePageFailure("找不到要合并的界面文本")
        }
        // A fragment is never an independent user document. Decode in memory
        // and validate the full graph before replacing the target's single file.
        let incoming = try decodeAny(data)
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
    /// an interface whose nodes describe each entry, while the structured
    /// `manifests` array stays intact in `main.manifests`. Importing never
    /// applies the draft, grants any capability, or silently overwrites an
    /// existing unrelated draft unless `replaceExistingDraft` is explicitly true.
    @discardableResult
    public func importManifestPackage(_ data: Data, replaceExistingDraft: Bool = false) throws -> TideInterfaceText {
        let package = try readManifestPackage(data)
        if let existing = draft, !replaceExistingDraft {
            throw TidePageFailure("已有未保存的草稿「\(existing.name)」，请先处理或丢弃后再导入清单")
        }
        var interfaces: [TideInterface] = []
        var usedInterfaces = Set<String>()
        var usedNodes = Set<String>()
        for manifest in package.manifests {
            let interfaceID = uniqueID(TideInterfaceCodec.safeID(manifest.id), limit: 48, used: &usedInterfaces)
            let displayName = clipped(manifest.name, limit: 30)
            let subtitle = clipped("\(manifest.kind.rawValue) · \(manifest.version)", limit: 60)
            var nodes: [TideNode] = [
                TideNode(id: uniqueID("header-\(interfaceID)", limit: 64, used: &usedNodes),
                         kind: .header, title: displayName, subtitle: subtitle)
            ]
            for capability in manifest.capabilities {
                nodes.append(TideNode(
                    id: uniqueID("cap-\(interfaceID)-\(TideInterfaceCodec.safeID(capability.id))",
                                 limit: 64, used: &usedNodes),
                    kind: .text,
                    text: clipped("需要能力：\(capability.purpose)", limit: 280),
                    data: TideDataSpec(visible: true)))
            }
            let mainSummary = clipped(manifest.main, limit: 280)
            if !mainSummary.isEmpty {
                nodes.append(TideNode(id: uniqueID("main-\(interfaceID)", limit: 64, used: &usedNodes),
                                      kind: .text, text: mainSummary))
            }
            let lookSummary = clipped(manifest.look, limit: 280)
            if !lookSummary.isEmpty {
                nodes.append(TideNode(id: uniqueID("look-\(interfaceID)", limit: 64, used: &usedNodes),
                                      kind: .text, text: lookSummary))
            }
            interfaces.append(TideInterface(id: interfaceID, name: displayName, nodes: nodes))
        }
        let text = TideInterfaceText(id: TideInterfaceCodec.newUserID(),
                                     name: clipped(package.name, limit: 40),
                                     main: TideMain(root: interfaces.first?.id ?? "manifest",
                                                    interfaces: interfaces,
                                                    capabilities: [],
                                                    scripts: [],
                                                    manifests: package.manifests),
                                     look: TideLook())
        if replaceExistingDraft, let current = draftRevision {
            try checkDraft(current, textID: current.textID)
            _ = try writeDraft(text)
        } else {
            try saveDraft(text)
        }
        return text
    }

    private func uniqueID(_ raw: String, limit: Int, used: inout Set<String>) -> String {
        let cleaned = raw.isEmpty ? "id" : String(raw.prefix(limit))
        if used.insert(cleaned).inserted { return cleaned }
        var suffix = 2
        while true {
            let tail = "-\(suffix)"
            let base = String(cleaned.prefix(max(1, limit - tail.count)))
            let candidate = base + tail
            if used.insert(candidate).inserted { return candidate }
            suffix += 1
        }
    }

    private func clipped(_ raw: String, limit: Int) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(limit))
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
            throw Self.importSizeFailure(package: true, alreadyRead: true)
        }
        let package: TideInterfacePackage
        do { package = try JSONDecoder().decode(TideInterfacePackage.self, from: data) }
        catch { throw TidePageFailure("无法解析界面包：\(TideInterfaceCodec.readable(error))") }
        guard package.schemaVersion == TideInterfacePackage.currentVersion,
              !package.texts.isEmpty else { throw TidePageFailure("界面包为空或版本不支持") }
        var imported: [TideInterfaceText] = []
        var used = Set(allTexts.map { $0.id.lowercased() })
        for var text in package.texts {
            if used.contains(text.id.lowercased()) { text.id = TideInterfaceCodec.newUserID() }
            used.insert(text.id.lowercased())
            try TideInterfaceCodec.validate(text)
            imported.append(text)
        }
        if applyNow, let first = imported.first {
            try publish(first, additional: Array(imported.dropFirst()))
        } else {
            try transact(imported.map { Change(.user($0.id), try storageData($0)) })
            refreshUsers()
        }
        return imported
    }

    public func remove(_ text: TideInterfaceText) {
        guard text.id != official.id else { return }
        do {
            var changes = [Change(.user(text.id), nil)]
            let wasActive = active?.id == text.id
            if wasActive { changes += originalHomeChanges }
            try transact(changes)
            if wasActive { active = nil }
            refreshUsers()
            lastError = userTexts.contains { $0.id == text.id } ? "仍有同名旧版文本，请检查原文件。" : nil
        } catch { lastError = TideInterfaceCodec.readable(error) }
    }

    public func rollback(to versionID: String) throws {
        guard let version = versions.first(where: { $0.id == versionID }) else {
            throw TidePageFailure("找不到这个版本")
        }
        try apply(version.text)
    }

    public func cleanupHistory(reference: Date? = nil) {
        do { try requireWritable() }
        catch { return }
        let cutoff = (reference ?? now()).addingTimeInterval(-Self.historyRetention)
        let urls = (try? FileManager.default.contentsOfDirectory(at: historyDirectory,
                                                               includingPropertiesForKeys: nil)) ?? []
        for url in urls {
            guard let data = try? Data(contentsOf: url),
                  let record = try? JSONDecoder().decode(TideInterfaceHistoryRecord.self, from: data)
            else { continue }
            if record.createdAt < cutoff {
                do { try FileManager.default.removeItem(at: url) }
                catch { recoveryNote = "部分过期差异记录未能清理，下次打开时将重试。" }
            }
        }
        refreshHistory()
    }

    // MARK: - Disk

    private func userFile(_ id: String) -> URL {
        textsDirectory.appending(path: TideInterfaceCodec.safeID(id) + ".json")
    }

    private func storageData(_ text: TideInterfaceText) throws -> Data {
        let data = try TideInterfaceCodec.encode(text)
        guard data.count <= TideInterfaceText.maximumBytes else {
            throw TidePageFailure("界面文本过大，无法重新读取，未保存。")
        }
        return data
    }

    private func writeUser(_ text: TideInterfaceText) throws {
        try requireWritable()
        let data = try storageData(text)
        try FileManager.default.createDirectory(at: textsDirectory, withIntermediateDirectories: true)
        try data.write(to: userFile(text.id), options: .atomic)
    }

    // MARK: - Application transaction

    /// Journal entries can address only the files owned by this store. No
    /// caller-supplied paths, authorization files or other profiles are valid.
    private enum Slot: Codable, Hashable {
        case user(String), previous, version(String), history(String), draft, active, homeSelection

        var step: String {
            switch self {
            case .user: "user"
            case .previous: "previous"
            case .version: "version"
            case .history: "history"
            case .draft: "draft.delete"
            case .active: "active"
            case .homeSelection: "home.selection"
            }
        }
    }

    private struct Change {
        let slot: Slot
        let data: Data?
        init(_ slot: Slot, _ data: Data?) { self.slot = slot; self.data = data }
    }

    private struct Undo: Codable {
        let slot: Slot
        let original: Data?
        let replacementDigest: Data?
    }

    private var journalURL: URL { directory.appending(path: "application-v1.undo") }

    private func requireWritable() throws {
        guard !recoveryRequired, try readIfPresent(journalURL) == nil else {
            throw TidePageFailure("上次界面保存尚未恢复，已暂停写入。请重新打开环境。")
        }
    }

    private func destination(_ slot: Slot) throws -> URL {
        switch slot {
        case .active: return activeURL
        case .previous: return previousURL
        case .draft: return draftURL
        case .homeSelection: return homeSelectionURL
        case .user(let id), .version(let id), .history(let id):
            guard !id.isEmpty, id == TideInterfaceCodec.safeID(id), id.utf8.count <= 64 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if case .user = slot { return userFile(id) }
            let parent = slot == .version(id) ? versionsDirectory : historyDirectory
            return parent.appending(path: id + ".json")
        }
    }

    private func replace(_ data: Data?, at url: URL) throws {
        if let data {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } else if try readIfPresent(url) != nil {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// All writes are synchronous on the owning actor. The only commit point
    /// is unlinking the undo file after every replacement (including deletion).
    private func transact(_ changes: [Change]) throws {
        try requireWritable()
        var prepared = false
        do {
            guard !changes.isEmpty, Set(changes.map(\.slot)).count == changes.count else {
                throw TidePageFailure("同一批更改中出现重复的文件目标。")
            }
            let undo = try changes.map { change in
                let current = try readIfPresent(destination(change.slot))
                guard change.slot != .draft || current == draftBytes else {
                    throw TidePageFailure("草稿已变更，请重新打开。")
                }
                return Undo(slot: change.slot, original: current,
                            replacementDigest: change.data.map { Data(SHA256.hash(data: $0)) })
            }
            let body = try JSONEncoder().encode(undo)
            try beforeStorageStep?("journal")
            try replace(Data(SHA256.hash(data: body)) + body, at: journalURL)
            prepared = true
            for (change, prior) in zip(changes, undo) {
                try beforeStorageStep?(change.slot.step)
                let url = try destination(change.slot)
                guard try readIfPresent(url) == prior.original else {
                    throw TidePageFailure("界面文件已被其他操作更新。")
                }
                try replace(change.data, at: url)
            }
            try beforeStorageStep?("commit")
            try FileManager.default.removeItem(at: journalURL)
            lastError = nil
        } catch {
            let reason = TideInterfaceCodec.readable(error)
            if prepared {
                do {
                    try beforeStorageStep?("rollback")
                    guard try recoverApplication() else { throw CocoaError(.fileReadCorruptFile) }
                } catch {
                    throw protectRecovery()
                }
            }
            let failure = TidePageFailure("界面更改未提交，已保留原状态。\(reason)")
            lastError = failure.message
            throw failure
        }
    }

    private func protectRecovery() -> TidePageFailure {
        recoveryRequired = true
        let failure = TidePageFailure("界面保存中断且未能安全恢复，已保留原文件和恢复记录。请检查存储后重新打开环境。")
        lastError = failure.message
        return failure
    }

    /// Check the entire set before touching a file. Repeating a partial undo
    /// is safe, but an unrelated replacement must never be rolled back.
    @discardableResult
    private func recoverApplication() throws -> Bool {
        guard let journal = try readIfPresent(journalURL) else { return false }
        let body = Data(journal.dropFirst(32))
        guard journal.prefix(32) == Data(SHA256.hash(data: body)) else { throw CocoaError(.fileReadCorruptFile) }
        let undo = try JSONDecoder().decode([Undo].self, from: body)
        guard !undo.isEmpty, Set(undo.map(\.slot)).count == undo.count else { throw CocoaError(.fileReadCorruptFile) }
        var restores: [(URL, Data?)] = []
        for entry in undo.reversed() {
            let url = try destination(entry.slot)
            let current = try readIfPresent(url)
            if current == entry.original { continue }
            let digest = current.map { Data(SHA256.hash(data: $0)) }
            guard digest == entry.replacementDigest else { throw CocoaError(.fileReadCorruptFile) }
            restores.append((url, entry.original))
        }
        for (url, original) in restores {
            try beforeStorageStep?("rollback.file")
            try replace(original, at: url)
        }
        try FileManager.default.removeItem(at: journalURL)
        return true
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
        do {
            if try recoverApplication() { recoveryNote = "上次界面更改未提交，已恢复保存前的内容。" }
        } catch {
            _ = protectRecovery()
            return
        }
        refreshUsers()
        refreshVersions()
        cleanupHistory()

        do {
            if let data = try readIfPresent(draftURL) {
                let saved = try decodeAny(data)
                draft = saved
                draftRevision = DraftRevision(textID: saved.id)
                draftBytes = data
            }
        } catch {
            lastError = "草稿无法读取，原文件已保留。请恢复后重新打开。"
        }

        guard FileManager.default.fileExists(atPath: activeURL.path) else {
            active = nil
            return
        }
        do {
            let data = try Data(contentsOf: activeURL)
            if let canonical = try? TideInterfaceCodec.decode(data) {
                active = canonical
            } else {
                let migrated = try TideInterfaceCodec.migrate(TidePageCodec.decode(data))
                active = migrated
                // Keep legacy bytes intact if the optional on-open upgrade fails.
                do { try storageData(migrated).write(to: activeURL, options: .atomic) }
                catch { recoveryNote = "已读取旧版界面，格式升级未能写入，原文件已保留。" }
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
