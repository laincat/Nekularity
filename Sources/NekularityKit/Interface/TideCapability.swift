import Foundation
import CryptoKit
import Observation

/// A structured explanation for a restriction, downgrade or requested
/// capability. It always names the text, interface, node, field, intent,
/// impact and the choices the reader has.
public struct TideDiagnostic: Codable, Sendable, Hashable, Identifiable {
    public enum Severity: String, Codable, Sendable {
        case info
        case warning
        case blocked
    }

    public var id: String
    public var severity: Severity
    public var textID: String
    public var textName: String
    public var interfaceID: String?
    public var interfaceName: String?
    public var nodeID: String?
    public var nodeKind: String?
    public var fieldPath: String
    public var requested: String
    public var impact: String
    public var options: [String]
    public var code: String
    public var capabilityID: String?

    public init(id: String = UUID().uuidString.lowercased(),
                severity: Severity, textID: String, textName: String,
                interfaceID: String? = nil, interfaceName: String? = nil,
                nodeID: String? = nil, nodeKind: String? = nil,
                fieldPath: String, requested: String, impact: String,
                options: [String], code: String, capabilityID: String? = nil) {
        self.id = id
        self.severity = severity
        self.textID = textID
        self.textName = textName
        self.interfaceID = interfaceID
        self.interfaceName = interfaceName
        self.nodeID = nodeID
        self.nodeKind = nodeKind
        self.fieldPath = fieldPath
        self.requested = requested
        self.impact = impact
        self.options = options
        self.code = code
        self.capabilityID = capabilityID
    }

    public var message: String {
        var parts = ["文本「\(textName)」(\(textID))"]
        if let interfaceID { parts.append("界面 \(interfaceName ?? interfaceID) (\(interfaceID))") }
        if let nodeID { parts.append("节点 \(nodeID)（\(nodeKind ?? "未知类型")）") }
        parts.append("字段 \(fieldPath)")
        parts.append("想做什么：\(requested)")
        parts.append("影响：\(impact)")
        parts.append("可选处理：" + options.joined(separator: " / "))
        return parts.joined(separator: "；")
    }
}

public enum TideAuthorizationDecision: String, Codable, Sendable {
    case once
    case always
    case denied
}

public struct TideAuthorizationRecord: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var textID: String
    public var contentHash: String
    public var capabilityID: String
    public var decision: TideAuthorizationDecision
    public var createdAt: Date
    public var usesRemaining: Int?

    public init(id: String = UUID().uuidString.lowercased(), textID: String,
                contentHash: String, capabilityID: String,
                decision: TideAuthorizationDecision, createdAt: Date,
                usesRemaining: Int? = nil) {
        self.id = id
        self.textID = textID
        self.contentHash = contentHash
        self.capabilityID = capabilityID
        self.decision = decision
        self.createdAt = createdAt
        self.usesRemaining = usesRemaining
    }
}

public struct TideAuthorizationEvent: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var createdAt: Date
    public var textID: String
    public var capabilityID: String
    public var decision: String
    public var detail: String
    /// Absent for legacy events and explicit all-version revocations.
    public var contentHash: String?

    public init(id: String = UUID().uuidString.lowercased(), createdAt: Date,
                textID: String, capabilityID: String, decision: String, detail: String,
                contentHash: String? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.textID = textID
        self.capabilityID = capabilityID
        self.decision = decision
        self.detail = detail
        self.contentHash = contentHash
    }
}

/// Authorization is bound to one text and one content hash. A changed main
/// layer or script invalidates old grants; there is no cross-text or
/// permanent grant.
@MainActor
@Observable
public final class TideAuthorizationStore {
    public private(set) var records: [TideAuthorizationRecord] = []
    public private(set) var events: [TideAuthorizationEvent] = []
    public private(set) var persistenceError: String?
    public private(set) var hasPendingWrites = false

    // A consumed single-use grant is unavailable to new callers but its one
    // in-flight result can still be revoked from the permission center.
    private var runningOnce: [TideAuthorizationRecord] = []
    public var revocableRecords: [TideAuthorizationRecord] { records + runningOnce }
    @ObservationIgnored private var pendingEvents: [TideAuthorizationEvent] = []
    @ObservationIgnored private var unreadable = false
    @ObservationIgnored var writer: ((Data, URL) throws -> Void)?

    private let directory: URL
    private let now: () -> Date

    public init(directory: URL, now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.now = now
        load()
    }

    public static func contentHash(_ text: TideInterfaceText) -> String {
        guard let data = try? TideInterfaceCodec.encode(text) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public func records(for text: TideInterfaceText) -> [TideAuthorizationRecord] {
        let hash = Self.contentHash(text)
        return records.filter { $0.textID == text.id && $0.contentHash == hash }
    }

    public func decision(textID: String, contentHash: String,
                         capabilityID: String) -> TideAuthorizationDecision? {
        records.first { $0.textID == textID && $0.contentHash == contentHash
            && $0.capabilityID == capabilityID }?.decision
    }

    public func isAuthorized(textID: String, contentHash: String,
                             capabilityID: String) -> Bool {
        guard !contentHash.isEmpty, let record = records.first(where: {
            $0.textID == textID && $0.contentHash == contentHash && $0.capabilityID == capabilityID
        }) else { return false }
        switch record.decision {
        case .always: return true
        case .once: return (record.usesRemaining ?? 0) > 0
        case .denied: return false
        }
    }

    public func record(textID: String, contentHash: String, capabilityID: String,
                       decision: TideAuthorizationDecision, detail: String) {
        _ = recordBatch(textID: textID, contentHash: contentHash,
                        decisions: [capabilityID: decision], details: [capabilityID: detail])
    }

    /// A prompt is one write. Never leave a subset of its new allows active.
    func recordBatch(textID: String, contentHash: String, decisions: [String: TideAuthorizationDecision],
                     details: [String: String]) -> Bool {
        guard !decisions.isEmpty, !contentHash.isEmpty, !unreadable else { return false }
        let additions = decisions.sorted { $0.key < $1.key }.map { id, decision in
            TideAuthorizationRecord(textID: textID, contentHash: contentHash, capabilityID: id,
                                    decision: decision, createdAt: now(), usesRemaining: decision == .once ? 1 : nil)
        }
        let changes = additions.map { row in
            TideAuthorizationEvent(createdAt: row.createdAt, textID: textID, capabilityID: row.capabilityID,
                                   decision: row.decision.rawValue, detail: details[row.capabilityID] ?? "",
                                   contentHash: contentHash)
        }
        func replaced(_ row: TideAuthorizationRecord) -> Bool {
            row.textID == textID && row.contentHash == contentHash && decisions[row.capabilityID] != nil
        }
        let retained = records.filter { !replaced($0) }
        runningOnce.removeAll { replaced($0) }
        // Resubmitting a failed prompt retries the same denial. Keep its
        // audit event once, even if several attempts fail before recovery.
        pendingEvents.removeAll {
            $0.textID == textID && $0.contentHash == contentHash && $0.decision == "denied"
                && decisions[$0.capabilityID] == .denied
        }
        if persist(retained + additions, adding: changes) { return true }

        // Retry can only make restrictions durable. A failed allow requires
        // another explicit confirmation, never an automatic replay on flush.
        let denials = additions.filter { $0.decision == .denied }
        let priorDenials = records.filter { replaced($0) && $0.decision == .denied && decisions[$0.capabilityID] != .denied }
        let blockedPriorGrant = records.contains { replaced($0) && $0.decision != .denied }
        if !denials.isEmpty || blockedPriorGrant {
            records = retained + priorDenials + denials
            pendingEvents += changes.filter { $0.decision == TideAuthorizationDecision.denied.rawValue }
            hasPendingWrites = true
        }
        return false
    }

    public func consumeOnce(textID: String, contentHash: String, capabilityID: String) {
        guard let index = records.firstIndex(where: {
            $0.textID == textID && $0.contentHash == contentHash
                && $0.capabilityID == capabilityID && $0.decision == .once
        }) else { return }
        let remaining = (records[index].usesRemaining ?? 0) - 1
        if remaining <= 0 { records.remove(at: index) }
        else { records[index].usesRemaining = remaining }
        // `.once` was excluded from disk when the decision was committed.
    }

    /// Atomically checks whether `capabilityID` is authorized for runtime
    /// execution and immediately consumes a `.once` grant before any async work
    /// starts, so concurrent or retried calls cannot reuse a single-use grant.
    public func claimForExecution(textID: String, contentHash: String,
                                  capabilityID: String) -> Bool {
        guard !contentHash.isEmpty, let index = records.firstIndex(where: {
            $0.textID == textID && $0.contentHash == contentHash && $0.capabilityID == capabilityID
        }) else { return false }
        switch records[index].decision {
        case .always:
            return true
        case .denied:
            return false
        case .once:
            let remaining = records[index].usesRemaining ?? 0
            guard remaining > 0 else {
                records.remove(at: index)
                return false
            }
            if remaining <= 1 {
                records.remove(at: index)
            } else {
                records[index].usesRemaining = remaining - 1
            }
            return true
        }
    }

    /// A new decision always has a new record ID, even for the same content.
    /// Keep the consumed ticket separate from reusable authorization.
    func beginExecution(textID: String, contentHash: String, capabilityID: String) -> TideAuthorizationRecord? {
        guard var row = records.first(where: {
            $0.textID == textID && $0.contentHash == contentHash && $0.capabilityID == capabilityID
        }), claimForExecution(textID: textID, contentHash: contentHash, capabilityID: capabilityID) else { return nil }
        if row.decision == .once {
            row.usesRemaining = 0
            runningOnce.append(row)
        }
        return row
    }

    func isCurrent(_ execution: TideAuthorizationRecord) -> Bool {
        switch execution.decision {
        case .always: records.contains(execution)
        case .once: runningOnce.contains(execution)
        case .denied: false
        }
    }

    func finishExecution(_ execution: TideAuthorizationRecord) {
        if execution.decision == .once { runningOnce.removeAll { $0 == execution } }
    }

    /// Compare the exact row, including the grant revision seen by the user.
    @discardableResult
    public func revoke(_ expected: TideAuthorizationRecord) -> Bool {
        revokeMatching(textID: expected.textID, capabilityID: expected.capabilityID, expected: expected)
    }

    /// Compatibility API: revoke this capability across ALL versions of this text.
    public func revoke(textID: String, capabilityID: String) {
        _ = revokeMatching(textID: textID, capabilityID: capabilityID, expected: nil)
    }

    private func revokeMatching(textID: String, capabilityID: String, expected: TideAuthorizationRecord?) -> Bool {
        func matches(_ row: TideAuthorizationRecord) -> Bool {
            guard row.textID == textID, row.capabilityID == capabilityID else { return false }
            guard let expected else { return true }
            return row.contentHash == expected.contentHash && row.id == expected.id
        }
        guard revocableRecords.contains(where: { matches($0) }) else { return false }
        let next = records.filter { !matches($0) }
        runningOnce.removeAll { matches($0) }
        let scope = expected.map { "内容 " + String($0.contentHash.prefix(12)) } ?? "全部版本"
        let event = TideAuthorizationEvent(createdAt: now(), textID: textID, capabilityID: capabilityID,
                                           decision: "revoked", detail: "用户在设置中撤销（\(scope)）",
                                           contentHash: expected?.contentHash)
        if persist(next, adding: [event]) { return true }
        records = next
        pendingEvents.append(event)
        hasPendingWrites = true
        return false
    }

    /// Every node of the text, in document order.
    static func nodes(in text: TideInterfaceText) -> [TideNode] {
        var result: [TideNode] = []
        for interface in text.main.interfaces {
            func walk(_ nodes: [TideNode]) {
                for node in nodes {
                    result.append(node)
                    walk(node.children ?? [])
                }
            }
            walk(interface.nodes)
        }
        return result
    }

    public static func topLevelCapabilityID(_ id: String) -> String { id }

    public static func manifestCapabilityID(manifestID: String, capabilityID: String) -> String {
        "manifest:\(manifestID):\(capabilityID)"
    }

    public static func scriptCapabilityID(scriptID: String, bridge: String) -> String {
        "script:\(scriptID):\(bridge)"
    }

    public static func nodeScriptCapabilityID(nodeID: String, bridge: String) -> String {
        "node-script:\(nodeID):\(bridge)"
    }

    public static func networkCapabilityID(domain: String) -> String {
        "network:\(domain)"
    }

    public static func capabilityRequests(for text: TideInterfaceText) -> [TideCapabilityRequest] {
        var requests = text.main.capabilities.map { request in
            TideCapabilityRequest(id: topLevelCapabilityID(request.id),
                                  kind: request.kind, target: request.target,
                                  purpose: request.purpose)
        }
        for manifest in text.main.manifests {
            for capability in manifest.capabilities {
                requests.append(TideCapabilityRequest(
                    id: manifestCapabilityID(manifestID: manifest.id, capabilityID: capability.id),
                    kind: capability.kind, target: capability.target,
                    purpose: "清单 \(manifest.name)：\(capability.purpose)"))
            }
        }
        for script in text.main.scripts {
            for bridge in script.bridges {
                requests.append(TideCapabilityRequest(
                    id: scriptCapabilityID(scriptID: script.id, bridge: bridge),
                    kind: .scriptBridge, target: bridge,
                    purpose: script.purpose))
            }
        }
        for node in Self.nodes(in: text) {
            for bridge in node.scriptBridges ?? [] {
                requests.append(TideCapabilityRequest(
                    id: nodeScriptCapabilityID(nodeID: node.id, bridge: bridge),
                    kind: .scriptBridge, target: bridge,
                    purpose: "节点 \(node.id) 的脚本需要桥接 \(bridge)"))
            }
        }
        for grant in text.network {
            requests.append(TideCapabilityRequest(
                id: networkCapabilityID(domain: grant.domain),
                kind: .network, target: grant.domain,
                purpose: grant.purpose))
        }
        return requests
    }

    public static func capabilityIDs(for text: TideInterfaceText) -> [String] {
        capabilityRequests(for: text).map(\.id)
    }

    /// Declarative capability IDs that are validated at apply time and have no
    /// separate runtime execution gate (unlike per-domain network grants or
    /// script bridges, which are consumed atomically when actually executed).
    public static func applyTimeCapabilityIDs(for text: TideInterfaceText) -> [String] {
        var ids = text.main.capabilities.map { topLevelCapabilityID($0.id) }
        for manifest in text.main.manifests {
            for capability in manifest.capabilities {
                ids.append(manifestCapabilityID(manifestID: manifest.id, capabilityID: capability.id))
            }
        }
        return ids
    }

    public func diagnostics(text: TideInterfaceText) -> [TideDiagnostic] {
        let hash = Self.contentHash(text)
        let requests = Self.capabilityRequests(for: text)
        return requests.compactMap { request in
            guard !isAuthorized(textID: text.id, contentHash: hash, capabilityID: request.id) else {
                return nil
            }
            return TideDiagnostic(
                severity: .blocked, textID: text.id, textName: text.name,
                fieldPath: "main.capabilities.\(request.id)",
                requested: request.purpose,
                impact: request.kind == .network
                    ? "可能向 \(request.target ?? "未声明域名") 发送请求；不会发送书架、历史或凭据"
                    : "该能力未获授权，相关节点会降级显示",
                options: ["允许这一次", "对这份文本始终允许", "拒绝", "全部拒绝"],
                code: "capability.unauthorized", capabilityID: request.id)
        }
    }

    /// Replace the legacy record array in place, so an older reader fails
    /// closed rather than seeing an obsolete grant after a successful revoke.
    private struct Snapshot: Codable {
        let version: Int
        let records: [TideAuthorizationRecord]
        let events: [TideAuthorizationEvent]
    }

    @discardableResult
    public func retryPersistence() -> Bool {
        guard hasPendingWrites else { return persistenceError == nil }
        return persist(records, adding: [])
    }

    private func persist(_ next: [TideAuthorizationRecord], adding changes: [TideAuthorizationEvent]) -> Bool {
        guard !unreadable else { return false }
        let snapshot = Snapshot(version: 1, records: next.filter { $0.decision != .once },
                                events: events + pendingEvents + changes)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(snapshot)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appending(path: "records.json")
            if let writer { try writer(data, url) }
            else { try data.write(to: url, options: .atomic) }
        } catch {
            let restricted = hasPendingWrites || changes.contains { $0.decision == "denied" || $0.decision == "revoked" }
                || records.contains { prior in prior.decision != .denied && !next.contains(prior) }
            persistenceError = restricted
                ? "权限变更未保存。本次未新增授权，相关操作在当前会话已被阻止。请重试，重新打开环境后可能仍使用旧权限。"
                : "未能保存授权，本次允许未生效。请重新确认或重试。"
            return false
        }
        records = next
        events = snapshot.events
        pendingEvents.removeAll()
        hasPendingWrites = false
        persistenceError = nil
        return true
    }

    private func load() {
        let decoder = JSONDecoder()
        func read(_ name: String) throws -> Data? {
            do { return try Data(contentsOf: directory.appending(path: name)) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return nil }
        }
        do {
            let rows: [TideAuthorizationRecord]
            let data = try read("records.json")
            if let data, let snapshot = try? decoder.decode(Snapshot.self, from: data) {
                guard snapshot.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
                rows = snapshot.records
                events = snapshot.events
            } else {
                rows = try data.map { try decoder.decode([TideAuthorizationRecord].self, from: $0) } ?? []
                if let log = try read("events.json") { events = try decoder.decode([TideAuthorizationEvent].self, from: log) }
            }
            records = rows.filter { $0.decision != .once }
        } catch {
            unreadable = true
            persistenceError = "权限记录无法读取，相关能力已关闭。原文件已保留，请恢复后重新打开环境。"
        }
    }
}

/// Pure decision-batching rules shared by `TideCapabilityPrompt` and unit tests.
/// Decisions are staged per prompt so cancelling writes nothing, `denyAll`
/// denies every pending item in the prompt (never leaving an earlier staged
/// allow active), and `allowAll` never silently upgrades a staged `.once`
/// decision to `.always`.
public struct TideCapabilityDecisionBatch: Sendable, Hashable {
    public let pendingIDs: [String]
    public private(set) var staged: [String: TideAuthorizationDecision]

    public init(pendingIDs: [String], staged: [String: TideAuthorizationDecision] = [:]) {
        self.pendingIDs = pendingIDs
        self.staged = staged
    }

    public mutating func set(_ decision: TideAuthorizationDecision, for capabilityID: String) {
        guard pendingIDs.contains(capabilityID) else { return }
        staged[capabilityID] = decision
    }

    public var isComplete: Bool {
        !pendingIDs.isEmpty && pendingIDs.allSatisfy { staged[$0] != nil }
    }

    public var allApproved: Bool {
        isComplete && pendingIDs.allSatisfy { staged[$0] == .once || staged[$0] == .always }
    }

    /// Resolves `allowAll`: keeps any staged `.once` decision as `.once` and
    /// sets all other pending items to `.always`.
    public func resolvedAllowAll() -> [String: TideAuthorizationDecision] {
        var result: [String: TideAuthorizationDecision] = [:]
        for id in pendingIDs {
            result[id] = staged[id] == .once ? .once : .always
        }
        return result
    }

    /// Resolves `denyAll`: denies every pending item in this prompt, overriding
    /// any staged allow in the same prompt without touching pre-existing grants
    /// outside `pendingIDs`.
    public func resolvedDenyAll() -> [String: TideAuthorizationDecision] {
        var result: [String: TideAuthorizationDecision] = [:]
        for id in pendingIDs {
            result[id] = .denied
        }
        return result
    }
}

/// Credential-free, per-domain network gate for interface texts.
/// Only domains explicitly declared in `text.network` and authorized for this
/// exact content hash may be requested. Denied or unauthorized domains,
/// embedded credentials, and redirects are refused so a granted domain cannot
/// pivot to another host.
public struct TideNetworkGate: Sendable {
    public typealias Fetch = @Sendable (URL) async throws -> (Data, URLResponse)

    private let fetch: Fetch

    public init(fetch: @escaping Fetch = TideNetworkGate.defaultFetch) {
        self.fetch = fetch
    }

    private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    public static func defaultFetch(_ url: URL) async throws -> (Data, URLResponse) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        let delegate = NoRedirectDelegate()
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, (300...399).contains(http.statusCode) {
            throw TidePageFailure("按域联网已禁用自动重定向，未跟随跳转")
        }
        return (data, response)
    }

    public static func canRequest(_ url: URL, grants: [TideNetworkGrant],
                                  authorizedDomains: Set<String>) throws -> String {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(), !host.isEmpty else {
            throw TidePageFailure("联网请求必须使用合法的域名地址")
        }
        guard url.user == nil, url.password == nil else {
            throw TidePageFailure("联网请求不得包含内嵌凭据，未发出请求")
        }
        guard let grant = grants.first(where: { $0.domain.lowercased() == host }) else {
            throw TidePageFailure("域名 \(host) 未在文本的联网声明中，未发出请求")
        }
        guard authorizedDomains.contains(grant.domain) else {
            throw TidePageFailure("域名 \(grant.domain) 未获联网授权，未发出请求")
        }
        if !grant.paths.isEmpty {
            let path = url.path.isEmpty ? "/" : url.path
            guard grant.paths.contains(where: { path.hasPrefix($0) }) else {
                throw TidePageFailure("路径 \(path) 不在域名 \(grant.domain) 的授权范围内，未发出请求")
            }
        }
        return grant.domain
    }

    public func request(_ url: URL, grants: [TideNetworkGrant],
                        authorizedDomains: Set<String>) async throws -> Data {
        try await request(url, grants: grants, authorizedDomains: authorizedDomains, isCurrent: { true })
    }

    @MainActor
    func request(_ url: URL, grants: [TideNetworkGrant], authorizedDomains: Set<String>,
                 isCurrent: @MainActor () -> Bool) async throws -> Data {
        _ = try Self.canRequest(url, grants: grants, authorizedDomains: authorizedDomains)
        try Task.checkCancellation()
        guard isCurrent() else { throw CancellationError() }
        let (data, response) = try await fetch(url)
        if let http = response as? HTTPURLResponse, (300...399).contains(http.statusCode) {
            throw TidePageFailure("按域联网已禁用自动重定向，未跟随跳转")
        }
        return data
    }
}
