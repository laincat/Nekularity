import CryptoKit
import Foundation
import Observation
import Security

protocol StandardAICredentials {
    @MainActor func load(vendor: String) throws -> String?
    @MainActor func save(vendor: String, key: String) throws
    @MainActor func remove(vendor: String) throws
}

/// Where a standard protocol's own API key lives.
///
/// It is a separate Keychain account from any Magpie sign-in: an OpenAI key and
/// a provider package's refresh token are different secrets with different
/// lifetimes, and mixing them would make a leak hard to reason about.
///
/// The account is the vendor ("openai", "anthropic"), so switching protocol
/// inside one vendor keeps the same key, which is what a user expects.
public final class StandardAIKeyStore: StandardAICredentials, @unchecked Sendable {
    private let service: String

    public init(service: String) {
        self.service = service
    }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// The stored key for a vendor, or nil.
    public func load(vendor: String) throws -> String? {
        var q = query(vendor.lowercased())
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        switch SecItemCopyMatching(q as CFDictionary, &item) {
        case errSecSuccess:
            guard let data = item as? Data, let text = String(data: data, encoding: .utf8) else {
                throw StandardAIError("这个账号存的密钥不是文本")
            }
            return text
        case errSecItemNotFound:
            return nil
        default:
            throw StandardAIError("钥匙串拒绝读取密钥")
        }
    }

    public func save(vendor: String, key: String) throws {
        let account = vendor.lowercased()
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StandardAIError("密钥是空的") }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(trimmed.utf8),
            // ThisDeviceOnly: a vendor key restored onto another device from a
            // backup is a working credential in someone else's hands.
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let update = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw StandardAIError("钥匙串拒绝更新密钥") }
        var add = query(account)
        add.merge(attributes) { _, new in new }
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else {
            throw StandardAIError("钥匙串拒绝保存密钥")
        }
    }

    public func remove(vendor: String) throws {
        let status = SecItemDelete(query(vendor.lowercased()) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw StandardAIError("钥匙串拒绝删除密钥")
        }
    }
}

/// Where the non-secret part of the configuration is kept: protocol, address,
/// model and token limit. A key never goes here.
public struct StandardAISettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults, key: String = "standardAI") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> StandardAIConfig {
        guard let data = defaults.data(forKey: key),
              let config = try? JSONDecoder().decode(StandardAIConfig.self, from: data) else {
            return StandardAIConfig()
        }
        return config
    }

    public func save(_ config: StandardAIConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        defaults.set(data, forKey: key)
    }
}

/// One instance per opening, shared by the standard screen and interface studio.
/// Only the profile's verified service and directory identify persistent storage.
/// Opening IDs expire in memory and never enter either store.
@MainActor @Observable
public final class StandardAIProfile {
    public let opening: UUID
    public private(set) var isActive = true
    public private(set) var revision = 0
    public private(set) var keyRevision = 0
    public private(set) var config: StandardAIConfig
    public private(set) var settingsError: String?

    private struct Settings: Codable {
        let selected: StandardProtocol
        let vendors: [String: StandardAIConfig]
    }

    private let file: URL
    private let keys: any StandardAICredentials
    @ObservationIgnored private var vendors: [String: StandardAIConfig] = [:]
    @ObservationIgnored private var requests: [ObjectIdentifier: StandardAIRequest] = [:]

    public convenience init(root: URL, service: String, opening: UUID) {
        self.init(root: root, service: service, opening: opening) { StandardAIKeyStore(service: $0) }
    }

    init(root: URL, service: String, opening: UUID, credentials: (String) -> any StandardAICredentials) {
        self.opening = opening
        // A credential rotation must not pair a new key with an old endpoint.
        // Use the stable profile ID, never the installation's absolute container path.
        let identity = Data((service + "\0" + root.lastPathComponent).utf8)
        let scope = SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
        keys = credentials("com.laincat.nekularity.standardai.profile." + scope)
        let url = root.appending(path: "StandardAI", directoryHint: .isDirectory).appending(path: scope + ".json")
        file = url
        do {
            let stored = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: url))
            guard let current = stored.vendors[stored.selected.vendor], current.protocol == stored.selected,
                  stored.vendors.allSatisfy({ $0.key == $0.value.protocol.vendor }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            config = current
            vendors = stored.vendors
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            config = StandardAIConfig()
        } catch {
            config = StandardAIConfig()
            settingsError = "当前环境的标准接口配置无法读取，原文件已保留。请检查后重新配置。"
        }
    }

    private func requireActive() throws {
        guard isActive else { throw CancellationError() }
    }

    public func select(_ standard: StandardProtocol) throws {
        var next = vendors[standard.vendor] ?? StandardAIConfig(protocol: standard)
        next.protocol = standard
        try save(next)
    }

    public func save(_ next: StandardAIConfig) throws {
        try requireActive()
        guard config != next || settingsError != nil else { return }
        var updated = vendors
        updated[next.protocol.vendor] = next
        do {
            let data = try JSONEncoder().encode(Settings(selected: next.protocol, vendors: updated))
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            throw StandardAIError("当前环境的标准接口配置未保存，请重试。")
        }
        invalidateRequests()
        vendors = updated
        config = next
        if settingsError != nil { keyRevision += 1 }
        settingsError = nil
    }

    private func requireCredentials() throws {
        try requireActive()
        guard settingsError == nil else { throw StandardAIError("请先修复当前环境的标准接口配置。") }
    }

    public func loadKey() throws -> String? {
        try requireCredentials()
        return try keys.load(vendor: config.protocol.vendor)
    }

    public func saveKey(_ key: String) throws {
        try requireCredentials()
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StandardAIError("密钥是空的") }
        try keys.save(vendor: config.protocol.vendor, key: trimmed)
        keyRevision += 1
        invalidateRequests()
    }

    public func removeKey() throws {
        try requireCredentials()
        try keys.remove(vendor: config.protocol.vendor)
        keyRevision += 1
        invalidateRequests()
    }

    func register(_ request: StandardAIRequest) { requests[ObjectIdentifier(request)] = request }
    func unregister(_ request: StandardAIRequest) { requests.removeValue(forKey: ObjectIdentifier(request)) }

    private func invalidateRequests() {
        revision += 1
        let pending = Array(requests.values)
        requests.removeAll()
        for request in pending { request.cancel() }
    }

    public func retire() {
        guard isActive else { return }
        isActive = false
        invalidateRequests()
    }
}
