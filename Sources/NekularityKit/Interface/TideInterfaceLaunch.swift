import Foundation

/// Debug-only launch configuration adapter for `TideInterfaceStore` and
/// `TideInterfaceStudioView`. Keeps `ProcessInfo.environment` and
/// `NK_INTERFACE_*` parsing out of the domain store and UI views.
///
/// In Release builds, all environment overrides are ignored: `directoryName`
/// is always `"Interface"`, and seed/manifest inputs are always `nil`.
public struct TideInterfaceLaunch: Sendable, Hashable {
    public enum SeedInput: Sendable, Hashable {
        case data(Data)
        case invalid(String)
    }

    public let directoryName: String
    public let seedText: SeedInput?
    public let manifestData: SeedInput?

    public init(directoryName: String = "Interface",
                seedText: SeedInput? = nil,
                manifestData: SeedInput? = nil) {
        self.directoryName = directoryName
        self.seedText = seedText
        self.manifestData = manifestData
    }

    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> TideInterfaceLaunch {
#if DEBUG
        return resolve(environment: environment, allowDebugOverrides: true)
#else
        return resolve(environment: environment, allowDebugOverrides: false)
#endif
    }

    /// Pure resolver exposed internally so tests can verify both Debug and
    /// Release behaviour deterministically.
    static func resolve(environment: [String: String],
                        allowDebugOverrides: Bool) -> TideInterfaceLaunch {
        guard allowDebugOverrides else { return TideInterfaceLaunch() }
        let directory: String
        if let name = environment["NK_INTERFACE_DIR"], name.hasPrefix("interface-"),
           name.count <= 80,
           name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) {
            directory = name
        } else {
            directory = "Interface"
        }
        let seed: SeedInput? = environment["NK_INTERFACE_SEED_TEXT"].map { encoded in
            if let data = Data(base64Encoded: encoded) { return .data(data) }
            return .invalid("测试种子不是有效的 Base64 数据")
        }
        let manifest: SeedInput? = environment["NK_INTERFACE_MANIFEST_DATA"].map { encoded in
            if let data = Data(base64Encoded: encoded) { return .data(data) }
            return .invalid("清单测试数据不是有效的 Base64 数据")
        }
        return TideInterfaceLaunch(directoryName: directory, seedText: seed, manifestData: manifest)
    }
}
