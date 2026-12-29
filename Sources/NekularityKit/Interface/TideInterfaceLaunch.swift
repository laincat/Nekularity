import Foundation

/// Debug-only launch configuration adapter for `TideInterfaceStore` and
/// `TideInterfaceStudioView`. Keeps `ProcessInfo.environment` and
/// `NK_INTERFACE_*` parsing out of the domain store and UI views.
///
/// In Release builds, both `fromEnvironment` and direct `init(...)` force
/// `directoryName = "Interface"`, `seedText = nil`, and `manifestData = nil`,
/// so no caller can inject seeds or bypass the normal file importer.
public struct TideInterfaceLaunch: Sendable, Hashable {
    /// Package policy only. It neither depends on the installer nor reads test overrides.
    public enum HomeDefault: Sendable, Equatable {
        case original, officialBeta

        /// The release workflow tags beta packages as vX.Y.Z-beta.N. Here we
        /// receive the same version without the tag prefix, from the app bundle.
        public static func forReleaseVersion(_ version: String?) -> Self {
            guard let version else { return .original }
            let parts = version.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2 else { return .original }
            let number = parts[0].split(separator: ".", omittingEmptySubsequences: false)
            let beta = parts[1].split(separator: ".", omittingEmptySubsequences: false)
            func decimal(_ field: Substring) -> Bool {
                !field.isEmpty && field.utf8.allSatisfy { (48...57).contains($0) }
            }
            guard number.count == 3, number.allSatisfy(decimal),
                  beta.count == 2, beta[0] == "beta", decimal(beta[1]) else { return .original }
            return .officialBeta
        }
    }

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
#if DEBUG
        self.init(directoryName: directoryName, seedText: seedText,
                  manifestData: manifestData, allowDebugOverrides: true)
#else
        self.init(directoryName: directoryName, seedText: seedText,
                  manifestData: manifestData, allowDebugOverrides: false)
#endif
    }

    init(directoryName: String, seedText: SeedInput?, manifestData: SeedInput?,
         allowDebugOverrides: Bool) {
        guard allowDebugOverrides else {
            self.directoryName = "Interface"
            self.seedText = nil
            self.manifestData = nil
            return
        }
        let validated = Self.validatedDirectoryName(directoryName)
        self.directoryName = validated
        if let seedText, !validated.hasPrefix("interface-") {
            self.seedText = .invalid("测试种子只能在有效的隔离目录（interface-*）中写入，未写入正式目录")
        } else {
            self.seedText = seedText
        }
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

    static func validatedDirectoryName(_ candidate: String?) -> String {
        guard let name = candidate, name.hasPrefix("interface-"),
              name.count <= 80,
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            return "Interface"
        }
        return name
    }

    /// Pure resolver exposed internally so tests can verify both Debug and
    /// Release behaviour deterministically.
    static func resolve(environment: [String: String],
                        allowDebugOverrides: Bool) -> TideInterfaceLaunch {
        guard allowDebugOverrides else {
            return TideInterfaceLaunch(directoryName: "Interface", seedText: nil,
                                       manifestData: nil, allowDebugOverrides: false)
        }
        let directory = validatedDirectoryName(environment["NK_INTERFACE_DIR"])
        let seed: SeedInput? = environment["NK_INTERFACE_SEED_TEXT"].map { encoded in
            if let data = Data(base64Encoded: encoded) { return .data(data) }
            return .invalid("测试种子不是有效的 Base64 数据")
        }
        let manifest: SeedInput? = environment["NK_INTERFACE_MANIFEST_DATA"].map { encoded in
            if let data = Data(base64Encoded: encoded) { return .data(data) }
            return .invalid("清单测试数据不是有效的 Base64 数据")
        }
        return TideInterfaceLaunch(directoryName: directory, seedText: seed,
                                   manifestData: manifest, allowDebugOverrides: true)
    }
}
