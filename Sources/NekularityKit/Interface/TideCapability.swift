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

    public func diagnostics(text: TideInterfaceText) -> [TideDiagnostic] {
        let hash = Self.contentHash(text)
        var requests = text.main.capabilities + text.main.manifests.flatMap(\.capabilities)
        for script in text.main.scripts {
            for bridge in script.bridges {
                requests.append(TideCapabilityRequest(id: "\(script.id).\(bridge)",
                                                    kind: .scriptBridge, target: bridge,
                                                    purpose: script.purpose))
            }
        }
        // A node's own script needs the same treatment: its bridges are named
        // per node, so a grant belongs to that node and that content.
        for node in Self.nodes(in: text) {
            for bridge in node.scriptBridges ?? [] {
                requests.append(TideCapabilityRequest(id: "script.\(node.id).\(bridge)",
                                                    kind: .scriptBridge, target: bridge,
                                                    purpose: "节点 \(node.id) 的脚本需要桥接 \(bridge)"))
            }
        }
        for grant in text.network {
            requests.append(TideCapabilityRequest(id: "network.\(grant.domain)",
                                                kind: .network, target: grant.domain,
                                                purpose: grant.purpose))
        }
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
        try? encoder.encode(records).write(to: directory.appending(path: "records.json"), options: .atomic)
        try? encoder.encode(events).write(to: directory.appending(path: "events.json"), options: .atomic)
    }

    private func load() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: directory.appending(path: "records.json")) {
            records = (try? decoder.decode([TideAuthorizationRecord].self, from: data)) ?? []
        }
        if let data = try? Data(contentsOf: directory.appending(path: "events.json")) {
            events = (try? decoder.decode([TideAuthorizationEvent].self, from: data)) ?? []
        }
    }
}
