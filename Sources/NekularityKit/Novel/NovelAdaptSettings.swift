import CryptoKit
import Foundation
import Security

/// The non-secret half of the adaptation setup: which text protocol and image
/// provider, their addresses and models. Keys are never part of it; they live in
/// `NovelAdaptKeyStore` (the Keychain), and nothing here is read from the
/// process environment.
public struct NovelAdaptSettings: Codable, Sendable, Hashable {
    public var textProtocol: StandardProtocol
    public var textBaseURL: String
    public var textModel: String
    public var textMaxTokens: Int
    public var textJSONMode: Bool
    public var imageProvider: AdaptImageProvider
    public var imageBaseURL: String
    public var imageModel: String
    public var imageSize: String
    /// Characters per chunk; zero lets Core pick its default.
    public var maxChunkRunes: Int

    public init(
        textProtocol: StandardProtocol = .chat,
        textBaseURL: String = "",
        textModel: String = "",
        textMaxTokens: Int = 0,
        textJSONMode: Bool = true,
        imageProvider: AdaptImageProvider = .openai,
        imageBaseURL: String = "",
        imageModel: String = "",
        imageSize: String = "",
        maxChunkRunes: Int = 0
    ) {
        self.textProtocol = textProtocol
        self.textBaseURL = textBaseURL
        self.textModel = textModel
        self.textMaxTokens = textMaxTokens
        self.textJSONMode = textJSONMode
        self.imageProvider = imageProvider
        self.imageBaseURL = imageBaseURL
        self.imageModel = imageModel
        self.imageSize = imageSize
        self.maxChunkRunes = maxChunkRunes
    }

    enum CodingKeys: String, CodingKey {
        case textProtocol, textBaseURL, textModel, textMaxTokens, textJSONMode
        case imageProvider, imageBaseURL, imageModel, imageSize, maxChunkRunes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = NovelAdaptSettings()
        textProtocol = (try? c.decode(StandardProtocol.self, forKey: .textProtocol)) ?? base.textProtocol
        textBaseURL = (try? c.decode(String.self, forKey: .textBaseURL)) ?? base.textBaseURL
        textModel = (try? c.decode(String.self, forKey: .textModel)) ?? base.textModel
        textMaxTokens = (try? c.decode(Int.self, forKey: .textMaxTokens)) ?? base.textMaxTokens
        textJSONMode = (try? c.decode(Bool.self, forKey: .textJSONMode)) ?? base.textJSONMode
        imageProvider = (try? c.decode(AdaptImageProvider.self, forKey: .imageProvider)) ?? base.imageProvider
        imageBaseURL = (try? c.decode(String.self, forKey: .imageBaseURL)) ?? base.imageBaseURL
        imageModel = (try? c.decode(String.self, forKey: .imageModel)) ?? base.imageModel
        imageSize = (try? c.decode(String.self, forKey: .imageSize)) ?? base.imageSize
        maxChunkRunes = (try? c.decode(Int.self, forKey: .maxChunkRunes)) ?? base.maxChunkRunes
    }

    /// The Core text configuration for one call. The key comes from the caller
    /// (the Keychain) and the result is never written anywhere.
    public func textConfig(apiKey: String) throws -> AdaptTextConfig {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = textModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw NovelAdaptSettingsError("还没有保存文本模型的密钥") }
        guard !model.isEmpty else { throw NovelAdaptSettingsError("还没有填写文本模型名") }
        let base = textBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return AdaptTextConfig(
            protocol: textProtocol,
            baseURL: base.isEmpty ? nil : base,
            apiKey: key,
            model: model,
            maxTokens: textMaxTokens > 0 ? textMaxTokens : nil,
            jsonMode: textJSONMode && textProtocol != .messages ? true : nil
        )
    }

    /// The Core image configuration for one call; same rules as `textConfig`.
    public func imageConfig(apiKey: String) throws -> AdaptImageConfig {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = imageModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw NovelAdaptSettingsError("还没有保存生图模型的密钥") }
        guard !model.isEmpty else { throw NovelAdaptSettingsError("还没有填写生图模型名") }
        let base = imageBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let size = imageSize.trimmingCharacters(in: .whitespacesAndNewlines)
        return AdaptImageConfig(
            provider: imageProvider,
            baseURL: base.isEmpty ? nil : base,
            apiKey: key,
            model: model,
            size: size.isEmpty ? nil : size
        )
    }
}

public struct NovelAdaptSettingsError: LocalizedError, Sendable, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Where the adaptation settings are kept: one JSON file in the environment's
/// directory, beside the adaptation manifest. The file holds no key.
public struct NovelAdaptSettingsStore: Sendable {
    public let url: URL

    public init(directory: URL, filename: String = "novel_adapt_settings.json") {
        url = directory.appendingPathComponent(filename)
    }

    public func load() -> NovelAdaptSettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(NovelAdaptSettings.self, from: data) else {
            return NovelAdaptSettings()
        }
        return settings
    }

    public func save(_ settings: NovelAdaptSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}

/// The two adaptation keys: one for the text model, one for the image model.
public enum NovelAdaptKeyKind: String, Sendable, CaseIterable {
    case text
    case image
}

/// Keys for the adaptation models. The app uses the Keychain; tests use the
/// in-memory store.
public protocol NovelAdaptKeyStore: Sendable {
    func load(_ kind: NovelAdaptKeyKind) throws -> String?
    func save(_ kind: NovelAdaptKeyKind, key: String) throws
    func remove(_ kind: NovelAdaptKeyKind) throws
}

public final class MemoryNovelAdaptKeyStore: NovelAdaptKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [NovelAdaptKeyKind: String]

    public init(keys: [NovelAdaptKeyKind: String] = [:]) { self.keys = keys }

    public func load(_ kind: NovelAdaptKeyKind) throws -> String? { lock.withLock { keys[kind] } }

    public func save(_ kind: NovelAdaptKeyKind, key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw NovelAdaptSettingsError("密钥是空的") }
        lock.withLock { keys[kind] = trimmed }
    }

    public func remove(_ kind: NovelAdaptKeyKind) throws { _ = lock.withLock { keys.removeValue(forKey: kind) } }
}

/// The Keychain store. Its service is per environment (the app passes the
/// profile's own service), so switching environment does not share a key.
public final class KeychainNovelAdaptKeyStore: NovelAdaptKeyStore, @unchecked Sendable {
    private let service: String

    public init(service: String = "com.laincat.nekularity.adapt") {
        self.service = service
    }

    private func query(_ kind: NovelAdaptKeyKind) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: kind.rawValue,
        ]
    }

    public func load(_ kind: NovelAdaptKeyKind) throws -> String? {
        var q = query(kind)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        switch SecItemCopyMatching(q as CFDictionary, &item) {
        case errSecSuccess:
            guard let data = item as? Data, let text = String(data: data, encoding: .utf8) else {
                throw NovelAdaptSettingsError("钥匙串里的密钥不是文本")
            }
            return text
        case errSecItemNotFound:
            return nil
        case let status:
            throw NovelAdaptSettingsError("钥匙串拒绝读取密钥(\(status))")
        }
    }

    public func save(_ kind: NovelAdaptKeyKind, key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw NovelAdaptSettingsError("密钥是空的") }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(trimmed.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let update = SecItemUpdate(query(kind) as CFDictionary, attributes as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else {
            throw NovelAdaptSettingsError("钥匙串拒绝更新密钥(\(update))")
        }
        var add = query(kind)
        add.merge(attributes) { _, new in new }
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NovelAdaptSettingsError("钥匙串拒绝保存密钥(\(status))")
        }
    }

    public func remove(_ kind: NovelAdaptKeyKind) throws {
        let status = SecItemDelete(query(kind) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NovelAdaptSettingsError("钥匙串拒绝删除密钥(\(status))")
        }
    }
}

extension NovelAdaptStore {
    /// The project id for one novel of one source, the same shape the desktop
    /// client uses (`proj_<ascii>_<sha256 prefix>`), so the id never carries a
    /// path separator and two novels with similar names cannot collide.
    public nonisolated static func projectID(sourceKey: String, novelID: String) -> String {
        let src = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let nid = novelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let sum = SHA256.hash(data: Data((src + "\u{0}" + nid).utf8))
        let hex = sum.prefix(8).map { String(format: "%02x", $0) }.joined()
        var prefix = ""
        var lastSeparator = true
        for scalar in (src + "_" + nid).unicodeScalars where prefix.count < 24 {
            let text = String(scalar)
            let isAlnum = scalar.isASCII && text.rangeOfCharacter(from: .alphanumerics) != nil
            if isAlnum {
                prefix += text
                lastSeparator = false
            } else if (text == "-" || text == "_") && !lastSeparator {
                prefix += text
                lastSeparator = true
            }
        }
        prefix = prefix.trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        if prefix.isEmpty { prefix = "novel" }
        return "proj_" + prefix + "_" + hex
    }
}
