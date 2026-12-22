import Foundation

/// A manifest file: the unified list for sources, plugins, extensions and
/// themes. Each entry carries its main layer (behaviour and required
/// capabilities) and its look layer, and the reader sees both before deciding.
public struct TideManifestPackage: Codable, Sendable, Hashable {
    public static let currentVersion = 1
    public static let maximumBytes = 256 * 1024

    public var schemaVersion: Int
    public var name: String
    public var manifests: [TideManifest]

    public init(schemaVersion: Int = TideManifestPackage.currentVersion,
                name: String, manifests: [TideManifest]) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.manifests = manifests
    }
}

public enum TideManifestPackageCodec {
    public static func encode(_ package: TideManifestPackage) throws -> Data {
        guard package.schemaVersion == TideManifestPackage.currentVersion else {
            throw TidePageFailure("不支持的清单版本 \(package.schemaVersion)")
        }
        guard !package.manifests.isEmpty else { throw TidePageFailure("清单文件里没有任何条目") }
        let trimmedName = package.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, package.name.count <= 60 else {
            throw TidePageFailure("清单名称需为 1–60 个字符")
        }
        try TideInterfaceCodec.validate(manifests: package.manifests)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(package)
    }

    public static func decode(_ data: Data) throws -> TideManifestPackage {
        guard data.count <= TideManifestPackage.maximumBytes else {
            throw TidePageFailure("清单文件超过 256 KB 限制")
        }
        let package: TideManifestPackage
        do {
            package = try JSONDecoder().decode(TideManifestPackage.self, from: data)
        } catch {
            // A single manifest is also accepted, so a file exported by one
            // tool can be imported without wrapping it first.
            if let single = try? JSONDecoder().decode(TideManifest.self, from: data) {
                package = TideManifestPackage(name: single.name, manifests: [single])
            } else {
                throw TidePageFailure("无法解析清单文件：\(TideInterfaceCodec.readable(error))")
            }
        }
        guard package.schemaVersion == TideManifestPackage.currentVersion else {
            throw TidePageFailure("不支持的清单版本 \(package.schemaVersion)")
        }
        let trimmedName = package.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, package.name.count <= 60 else {
            throw TidePageFailure("清单名称需为 1–60 个字符")
        }
        guard !package.manifests.isEmpty else { throw TidePageFailure("清单文件里没有任何条目") }
        try TideInterfaceCodec.validate(manifests: package.manifests)
        return package
    }
}
