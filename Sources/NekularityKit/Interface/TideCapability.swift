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

    public init(id: String = UUID().uuidString.lowercased(), createdAt: Date,
                textID: String, capabilityID: String, decision: String, detail: String) {
        self.id = id
        self.createdAt = createdAt
        self.textID = textID
        self.capabilityID = capabilityID
        self.decision = decision
        self.detail = detail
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

    private let directory: URL
    private let now: () -> Date

    public init(directory: URL, now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.now = now
        load()
    }

    public static func contentHash(_ text: TideInterfaceText) -> String {
        let data = (try? TideInterfaceCodec.encode(text)) ?? Data()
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
        guard let record = records.first(where: {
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
        records.removeAll { $0.textID == textID && $0.contentHash == contentHash
            && $0.capabilityID == capabilityID }
        let record = TideAuthorizationRecord(
            textID: textID, contentHash: contentHash, capabilityID: capabilityID,
            decision: decision, createdAt: now(),
            usesRemaining: decision == .once ? 1 : nil)
        records.append(record)
        events.append(TideAuthorizationEvent(createdAt: now(), textID: textID,
                                             capabilityID: capabilityID,
                                             decision: decision.rawValue, detail: detail))
        persist()
    }

    public func consumeOnce(textID: String, contentHash: String, capabilityID: String) {
        guard let index = records.firstIndex(where: {
            $0.textID == textID && $0.contentHash == contentHash
                && $0.capabilityID == capabilityID && $0.decision == .once
        }) else { return }
        let remaining = (records[index].usesRemaining ?? 0) - 1
        if remaining <= 0 { records.remove(at: index) }
        else { records[index].usesRemaining = remaining }
        persist()
    }

    /// Atomically checks whether `capabilityID` is authorized for runtime
    /// execution and immediately consumes a `.once` grant before any async work
    /// starts, so concurrent or retried calls cannot reuse a single-use grant.
    public func claimForExecution(textID: String, contentHash: String,
                                  capabilityID: String) -> Bool {
        guard let index = records.firstIndex(where: {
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

    public func revoke(textID: String, capabilityID: String) {
        records.removeAll { $0.textID == textID && $0.capabilityID == capabilityID }
        events.append(TideAuthorizationEvent(createdAt: now(), textID: textID,
                                             capabilityID: capabilityID,
                                             decision: "revoked", detail: "用户在设置中撤销"))
        persist()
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

    private func persist() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Single-use `.once` grants stay in memory for the current process only
        // so an unused `.once` decision can never survive a relaunch.
        let durable = records.filter { $0.decision != .once }
        try? encoder.encode(durable).write(to: directory.appending(path: "records.json"), options: .atomic)
        try? encoder.encode(events).write(to: directory.appending(path: "events.json"), options: .atomic)
    }

    private func load() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: directory.appending(path: "records.json")) {
            let loaded = (try? decoder.decode([TideAuthorizationRecord].self, from: data)) ?? []
            records = loaded.filter { $0.decision != .once }
        }
        if let data = try? Data(contentsOf: directory.appending(path: "events.json")) {
            events = (try? decoder.decode([TideAuthorizationEvent].self, from: data)) ?? []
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
        _ = try Self.canRequest(url, grants: grants, authorizedDomains: authorizedDomains)
        let (data, response) = try await fetch(url)
        if let http = response as? HTTPURLResponse, (300...399).contains(http.statusCode) {
            throw TidePageFailure("按域联网已禁用自动重定向，未跟随跳转")
        }
        return data
    }
}
