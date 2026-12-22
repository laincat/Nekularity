import Foundation

/// How an applied page presents the existing detail, reader and player
/// screens. The values are presentation hints only: they never grant a theme
/// access to the screens' data, network or native APIs.
public struct TidePresentationSpec: Codable, Sendable, Hashable {
    public var detail: TideSurfaceSpec
    public var reader: TideSurfaceSpec
    public var player: TideSurfaceSpec
    public var navigation: TideNavigationSpec

    public init(detail: TideSurfaceSpec = TideSurfaceSpec(),
                reader: TideSurfaceSpec = TideSurfaceSpec(),
                player: TideSurfaceSpec = TideSurfaceSpec(),
                navigation: TideNavigationSpec = TideNavigationSpec()) {
        self.detail = detail
        self.reader = reader
        self.player = player
        self.navigation = navigation
    }
}

/// The shared drag threshold for flip and stack selection. A release below
/// the threshold is a cancel and never changes the selected work.
public enum TideGesturePolicy {
    public static func threshold(width: Double, minimum: Double, ratio: Double) -> Double {
        max(minimum, width * ratio)
    }

    public static func advances(translation: Double, threshold: Double) -> Bool {
        abs(translation) > threshold
    }

    public static func direction(_ translation: Double) -> Int {
        translation < 0 ? 1 : -1
    }
}

/// The one place that decides whether a motion switch is effective. The
/// system Reduce Motion setting always wins over a text's decorative choice.
public enum TideMotionPolicy {
    public static func press(_ motion: TideMotionSpec, reduceMotion: Bool) -> Bool {
        motion.enabled && motion.press && !reduceMotion
    }

    public static func morph(_ motion: TideMotionSpec, reduceMotion: Bool) -> Bool {
        motion.enabled && motion.morph && !reduceMotion
    }

    public static func liquid(_ motion: TideMotionSpec, reduceMotion: Bool) -> Bool {
        motion.enabled && !reduceMotion
    }
}

public struct TideSurfaceSpec: Codable, Sendable, Hashable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case system
        case compact
        case immersive

        public var title: String {
            switch self {
            case .system: "跟随应用"
            case .compact: "紧凑"
            case .immersive: "沉浸"
            }
        }
    }

    public var mode: Mode

    public init(mode: Mode = .system) {
        self.mode = mode
    }
}

public struct TideNavigationSpec: Codable, Sendable, Hashable {
    /// Hides the root tab bar while an applied page is on screen.
    public var hidesTabBar: Bool

    public init(hidesTabBar: Bool = false) {
        self.hidesTabBar = hidesTabBar
    }
}

/// A whole page or a selected set of screens, for import/export and sharing.
/// A package carries no source records, cookies or credentials.
public struct TidePagePackage: Codable, Sendable, Hashable {
    public static let currentVersion = 1

    public var schemaVersion: Int
    public var name: String
    public var pages: [TidePageSpec]
    public var appearance: TidePageAppearance?
    public var motion: TideMotionSpec?
    public var presentation: TidePresentationSpec?

    public init(schemaVersion: Int = TidePagePackage.currentVersion,
                name: String,
                pages: [TidePageSpec],
                appearance: TidePageAppearance? = nil,
                motion: TideMotionSpec? = nil,
                presentation: TidePresentationSpec? = nil) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.pages = pages
        self.appearance = appearance
        self.motion = motion
        self.presentation = presentation
    }
}

public enum TidePagePackageCodec {
    public static func encode(_ package: TidePagePackage) throws -> Data {
        guard package.schemaVersion == TidePagePackage.currentVersion else {
            throw TidePageFailure("不支持的界面包版本 \(package.schemaVersion)")
        }
        guard !package.pages.isEmpty, package.pages.count <= 12 else {
            throw TidePageFailure("界面包需要 1–12 屏")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(package)
    }

    public static func decode(_ data: Data) throws -> TidePagePackage {
        guard data.count <= TidePageDocument.maximumBytes else {
            throw TidePageFailure("界面包超过 256 KB 限制")
        }
        let package: TidePagePackage
        do {
            package = try JSONDecoder().decode(TidePagePackage.self, from: data)
        } catch {
            throw TidePageFailure("无法解析界面包：\(TidePageCodec.readable(error))")
        }
        guard package.schemaVersion == TidePagePackage.currentVersion else {
            throw TidePageFailure("不支持的界面包版本 \(package.schemaVersion)")
        }
        guard !package.pages.isEmpty, package.pages.count <= 12 else {
            throw TidePageFailure("界面包需要 1–12 屏")
        }
        return package
    }
}
