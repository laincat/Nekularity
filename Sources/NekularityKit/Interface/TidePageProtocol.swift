import Foundation

/// A declarative page: what a themed home screen shows and which semantic
/// actions its controls may ask the app to perform.
///
/// This is data, never code. A document can only name the components,
/// data sources, modules and actions listed here; the app validates every
/// document again before it is rendered, saved or imported.
public struct TidePageDocument: Codable, Sendable, Hashable, Identifiable {
    public static let currentVersion = 1
    public static let officialID = "official.tide"
    /// A page is small on purpose. Anything larger is not a theme file.
    public static let maximumBytes = 256 * 1024

    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var author: String?
    public var appearance: TidePageAppearance
    public var motion: TideMotionSpec
    /// Optional presentation hints for the existing detail, reader and player
    /// screens. nil keeps the app's own presentation.
    public var presentation: TidePresentationSpec?
    public var startPage: Int
    public var pages: [TidePageSpec]

    public init(schemaVersion: Int = TidePageDocument.currentVersion,
                id: String,
                name: String,
                author: String? = nil,
                appearance: TidePageAppearance = TidePageAppearance(),
                motion: TideMotionSpec = TideMotionSpec(),
                presentation: TidePresentationSpec? = nil,
                startPage: Int = 0,
                pages: [TidePageSpec]) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.author = author
        self.appearance = appearance
        self.motion = motion
        self.presentation = presentation
        self.startPage = startPage
        self.pages = pages
    }
}

/// Colours and corner geometry. `background` and `surface` fall back to the
/// system's own surfaces; `dark` nil follows the system appearance.
public struct TidePageAppearance: Codable, Sendable, Hashable {
    public var accent: String
    public var background: String?
    public var surface: String?
    public var radius: Double
    public var dark: Bool?

    public init(accent: String = "#0A84FF", background: String? = nil,
                surface: String? = nil, radius: Double = 16, dark: Bool? = nil) {
        self.accent = accent
        self.background = background
        self.surface = surface
        self.radius = radius
        self.dark = dark
    }
}

/// Motion parameters for the five liquid interactions on the home page:
/// press, ribbon, split, morph and mist. Reduce Motion in the system still
/// disables all of them at render time.
public struct TideMotionSpec: Codable, Sendable, Hashable {
    public var enabled: Bool
    public var press: Bool
    public var ribbon: Bool
    public var split: Bool
    public var morph: Bool
    public var mist: Bool
    public var pressDuration: Double
    public var pageDuration: Double

    public init(enabled: Bool = true, press: Bool = true, ribbon: Bool = true,
                split: Bool = true, morph: Bool = true, mist: Bool = true,
                pressDuration: Double = 0.19, pageDuration: Double = 0.21) {
        self.enabled = enabled
        self.press = press
        self.ribbon = ribbon
        self.split = split
        self.morph = morph
        self.mist = mist
        self.pressDuration = pressDuration
        self.pageDuration = pageDuration
    }
}

/// The six existing card-layout fields: total columns, span, cover ratio,
/// text placement, corner radius and gap. Later scripted styles emit these
/// same six values; the validator keeps them in the same ranges.
public struct TideCardStyle: Codable, Sendable, Hashable {
    public var columns: Int
    public var span: Int
    public var ratio: Double
    public var text: Int
    public var radius: Double
    public var gap: Double

    public init(columns: Int = 2, span: Int = 1, ratio: Double = 0.72,
                text: Int = 0, radius: Double = 14, gap: Double = 10) {
        self.columns = columns
        self.span = span
        self.ratio = ratio
        self.text = text
        self.radius = radius
        self.gap = gap
    }
}

/// Where a component reads its real local records from. These are existing
/// app stores, not arbitrary queries or external URLs.
public enum TidePageSource: String, Codable, CaseIterable, Sendable {
    case all
    case continueReading
    case continueWatching
    case favorites
    case history
    case library
    case searches
    case downloads
    case localComics
    case localVideos
    case upcoming
    case sources

    public var title: String {
        switch self {
        case .all: "全部"
        case .continueReading: "继续阅读"
        case .continueWatching: "继续观看"
        case .favorites: "收藏"
        case .history: "历史"
        case .library: "书架"
        case .searches: "最近搜索"
        case .downloads: "下载"
        case .localComics: "本地漫画"
        case .localVideos: "本机视频"
        case .upcoming: "即将播出"
        case .sources: "内容源"
        }
    }
}

/// The module filters a page can request. Modules combine as a union, so a
/// work appears once even when several selected modules match it.
public enum TidePageModule: String, Codable, CaseIterable, Sendable {
    case recommend
    case updated
    case following
    case favorite
    case history
    case resume

    public var title: String {
        switch self {
        case .recommend: "推荐"
        case .updated: "最近更新"
        case .following: "追更"
        case .favorite: "我的收藏"
        case .history: "历史"
        case .resume: "继续"
        }
    }
}

/// Semantic actions only. There is deliberately no openURL, webhook, script,
/// credential or native-call action: the renderer maps each case to an
/// existing app screen or operation.
public struct TideAction: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case openSelected
        case continueSelected
        case openSearch
        case openLibrary
        case openHistory
        case openStudio
        case openDownloads
        case openLocalComics
        case openLocalVideos
        case openSources
        case goToPage
        case openInterface
        case none
    }

    public var kind: Kind
    /// Only meaningful for `goToPage`; validated against the page count.
    public var page: Int?
    /// Stable interface id for `openInterface`.
    public var target: String?
    /// Controlled parameter overrides for an internal link.
    public var params: [String: String]?

    public init(kind: Kind, page: Int? = nil, target: String? = nil,
                params: [String: String]? = nil) {
        self.kind = kind
        self.page = page
        self.target = target
        self.params = params
    }

    public static let openSelected = TideAction(kind: .openSelected)
    public static let continueSelected = TideAction(kind: .continueSelected)
    public static let openSearch = TideAction(kind: .openSearch)
    public static let openLibrary = TideAction(kind: .openLibrary)
    public static let openHistory = TideAction(kind: .openHistory)
    public static let openStudio = TideAction(kind: .openStudio)
    public static let none = TideAction(kind: .none)

    public static func openInterface(_ target: String,
                                     params: [String: String]? = nil) -> TideAction {
        TideAction(kind: .openInterface, target: target, params: params)
    }

    public static func goToPage(_ index: Int) -> TideAction {
        TideAction(kind: .goToPage, page: index)
    }
}

public struct TideQuickAction: Codable, Sendable, Hashable {
    public var title: String
    public var icon: String?
    public var action: TideAction

    public init(title: String, icon: String? = nil, action: TideAction) {
        self.title = title
        self.icon = icon
        self.action = action
    }
}

/// The whitelisted component vocabulary. One flat shape keeps the JSON source
/// readable and lets the validator enforce per-kind required fields.
public struct TideComponent: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case header
        case searchBar
        case flipDeck
        case stackDeck
        case posterGrid
        case quickActions
        case actionButton
        case text
        case spacer
        case divider
        case vstack
        case hstack
        case list
        case tagGroup
        case progress
        case toggle
        case imagePlaceholder
        case chart
        case splitPane
        case scriptValue

        public var title: String {
            switch self {
            case .header: "页眉"
            case .searchBar: "搜索栏"
            case .flipDeck: "翻选海报"
            case .stackDeck: "立体叠片"
            case .posterGrid: "海报网格"
            case .quickActions: "快捷入口"
            case .actionButton: "动作按钮"
            case .text: "文本"
            case .spacer: "留白"
            case .divider: "分隔线"
            case .vstack: "纵向容器"
            case .hstack: "横向容器"
            case .list: "列表"
            case .tagGroup: "标签组"
            case .progress: "进度"
            case .toggle: "开关"
            case .imagePlaceholder: "图片占位"
            case .chart: "图表"
            case .splitPane: "分割面板"
            case .scriptValue: "脚本取值"
            }
        }
    }

    public var kind: Kind
    public var id: String?
    public var title: String?
    public var subtitle: String?
    public var text: String?
    public var icon: String?
    public var source: TidePageSource?
    public var modules: [TidePageModule]?
    public var filter: TidePageModule?
    public var limit: Int?
    public var action: TideAction?
    public var actions: [TideQuickAction]?
    public var children: [TideComponent]?
    public var gap: Int?
    public var style: String?
    public var card: TideCardStyle?
    /// Controlled data settings carried by a legacy component.
    public var sort: TideSort?
    public var fields: [TideField]?
    public var visible: Bool?
    /// Whether a deck or grid offers a favourite toggle on each work.
    public var showFavorite: Bool?
    /// A restricted six-field layout expression. It is parsed by the kit's
    /// whitelist interpreter and is never handed to a JavaScript runtime.
    public var cardScript: String?
    public var script: String?
    public var scriptBridges: [String]?
    /// Per-node appearance carried from the look layer. It never changes
    /// behaviour and never grants a capability.
    public var look: TideNodeLook?

    public init(kind: Kind, id: String? = nil, title: String? = nil,
                subtitle: String? = nil, text: String? = nil, icon: String? = nil,
                source: TidePageSource? = nil, modules: [TidePageModule]? = nil,
                filter: TidePageModule? = nil, limit: Int? = nil,
                action: TideAction? = nil, actions: [TideQuickAction]? = nil,
                children: [TideComponent]? = nil, gap: Int? = nil,
                style: String? = nil, card: TideCardStyle? = nil,
                sort: TideSort? = nil, fields: [TideField]? = nil,
                visible: Bool? = nil, showFavorite: Bool? = nil,
                cardScript: String? = nil, script: String? = nil,
                scriptBridges: [String]? = nil, look: TideNodeLook? = nil) {
        self.kind = kind
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.text = text
        self.icon = icon
        self.source = source
        self.modules = modules
        self.filter = filter
        self.limit = limit
        self.action = action
        self.actions = actions
        self.children = children
        self.gap = gap
        self.style = style
        self.card = card
        self.sort = sort
        self.fields = fields
        self.visible = visible
        self.showFavorite = showFavorite
        self.cardScript = cardScript
        self.script = script
        self.scriptBridges = scriptBridges
        self.look = look
    }
}

public struct TidePageSpec: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var components: [TideComponent]

    public init(id: String, name: String, components: [TideComponent]) {
        self.id = id
        self.name = name
        self.components = components
    }
}

/// Validation failure with a readable message. The UI shows the message and
/// keeps the previously valid document untouched.
public struct TidePageFailure: LocalizedError, Sendable, Equatable {
    public let message: String
    public let diagnostic: TideDiagnostic?

    public init(_ message: String) {
        self.message = message
        self.diagnostic = nil
    }

    public init(_ diagnostic: TideDiagnostic) {
        self.message = diagnostic.message
        self.diagnostic = diagnostic
    }

    public var errorDescription: String? { message }
}

public enum TidePageCodec {
    private static let safeIDCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
    private static let safeIconCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
    private static let allowedStyles: Set<String> = ["plain", "glass", "accent", "serif", "caption", "title", "subtitle"]
    private static let maximumPages = 12
    private static let maximumComponentsPerPage = 64
    private static let maximumTotalNodes = 256
    private static let maximumDepth = 8

    public static func validate(_ document: TidePageDocument) throws {
        guard document.schemaVersion == TidePageDocument.currentVersion else {
            throw TidePageFailure("不支持的界面协议版本 \(document.schemaVersion)（当前支持 \(TidePageDocument.currentVersion)）")
        }
        guard isSafeID(document.id), (1...64).contains(document.id.count) else {
            throw TidePageFailure("界面 id 只能由文字、数字、点、下划线和短横线组成，最长 64 字符")
        }
        try checkText(document.name, field: "名称", limit: 40)
        if let author = document.author { try checkOptionalText(author, field: "作者", limit: 40) }
        try checkAppearance(document.appearance)
        try checkMotion(document.motion)
        guard !document.pages.isEmpty, document.pages.count <= maximumPages else {
            throw TidePageFailure("界面需要 1–\(maximumPages) 屏，当前为 \(document.pages.count)")
        }
        guard (0..<document.pages.count).contains(document.startPage) else {
            throw TidePageFailure("默认屏 \(document.startPage) 超出范围")
        }
        var seenPageIDs = Set<String>()
        var nodes = 0
        for page in document.pages {
            guard isSafeID(page.id), (1...64).contains(page.id.count) else {
                throw TidePageFailure("屏 id 只能由文字、数字、点、下划线和短横线组成")
            }
            guard seenPageIDs.insert(page.id).inserted else {
                throw TidePageFailure("屏 id 重复：\(page.id)")
            }
            try checkText(page.name, field: "屏名称", limit: 20)
            guard !page.components.isEmpty, page.components.count <= maximumComponentsPerPage else {
                throw TidePageFailure("每屏需要 1–\(maximumComponentsPerPage) 个组件")
            }
            for component in page.components {
                try check(component, depth: 1, nodes: &nodes, pageCount: document.pages.count)
            }
        }
    }

    public static func decode(_ data: Data) throws -> TidePageDocument {
        guard data.count <= TidePageDocument.maximumBytes else {
            throw TidePageFailure("界面文件超过 256 KB 限制")
        }
        let document: TidePageDocument
        do {
            document = try JSONDecoder().decode(TidePageDocument.self, from: data)
        } catch {
            throw TidePageFailure("无法解析界面文件：\(describe(error))")
        }
        try validate(document)
        return document
    }

    public static func encode(_ document: TidePageDocument) throws -> Data {
        try validate(document)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(document)
    }

    /// The shipped 《汐页》 home. It is built from the same protocol and goes
    /// through the same validator and SwiftUI renderer as any user page.
    public static func official() -> TidePageDocument {
        let home = TidePageSpec(id: "home", name: "首页", components: [
            TideComponent(kind: .header, title: "汐页", subtitle: "我的阅读"),
            TideComponent(kind: .searchBar, title: "搜索作品、小说、视频", limit: 3),
            TideComponent(kind: .flipDeck, source: .all,
                          modules: [.resume, .favorite, .history, .recommend],
                          limit: 8, action: .continueSelected, showFavorite: true),
            TideComponent(kind: .quickActions, actions: [
                TideQuickAction(title: "搜索", icon: "magnifyingglass", action: .openSearch),
                TideQuickAction(title: "书架", icon: "books.vertical", action: .openLibrary),
                TideQuickAction(title: "足迹", icon: "clock.arrow.circlepath", action: .openHistory)
            ])
        ])
        let shelf = TidePageSpec(id: "pages", name: "书页", components: [
            TideComponent(kind: .header, title: "书页", subtitle: "收藏与继续"),
            TideComponent(kind: .stackDeck, source: .all,
                          modules: [.favorite, .resume],
                          limit: 9, action: .continueSelected, showFavorite: true)
        ])
        let history = TidePageSpec(id: "history", name: "足迹", components: [
            TideComponent(kind: .header, title: "全部记录", subtitle: "最近打开"),
            TideComponent(kind: .posterGrid, source: .history, modules: [],
                          limit: 9, action: .openSelected,
                          card: TideCardStyle(columns: 3, span: 1, ratio: 0.72,
                                              text: 0, radius: 12, gap: 8),
                          showFavorite: true)
        ])
        return TidePageDocument(id: TidePageDocument.officialID, name: "汐页",
                                author: "Nekularity",
                                appearance: TidePageAppearance(accent: "#1466AD", radius: 16),
                                startPage: 0, pages: [home, shelf, history])
    }

    /// A blank editable document. It has a fresh user id and still validates.
    public static func blank(id: String = "user." + UUID().uuidString.lowercased(),
                             name: String = "我的界面") -> TidePageDocument {
        let home = TidePageSpec(id: "home", name: "首页", components: [
            TideComponent(kind: .header, title: name, subtitle: "我的阅读"),
            TideComponent(kind: .searchBar, limit: 3),
            TideComponent(kind: .flipDeck, source: .all,
                          modules: [.resume, .favorite, .history],
                          limit: 8, action: .continueSelected, showFavorite: true),
            TideComponent(kind: .quickActions, actions: [
                TideQuickAction(title: "搜索", icon: "magnifyingglass", action: .openSearch),
                TideQuickAction(title: "书架", icon: "books.vertical", action: .openLibrary),
                TideQuickAction(title: "足迹", icon: "clock.arrow.circlepath", action: .openHistory)
            ])
        ])
        return TidePageDocument(id: id, name: name, author: nil, pages: [home])
    }

    /// Makes an editable user copy of any document, keeping the original's
    /// name hint while giving it a fresh id so saving never overwrites it.
    public static func copy(of document: TidePageDocument, id: String, name: String) -> TidePageDocument {
        var copy = document
        copy.id = id
        copy.name = name
        copy.author = nil
        return copy
    }

    public static func newUserID() -> String {
        "user." + UUID().uuidString.lowercased()
    }

    /// Exports a whole document or only the named screens as a package.
    public static func package(for document: TidePageDocument,
                               pageIDs: [String]? = nil) throws -> TidePagePackage {
        let wanted = pageIDs.map(Set.init)
        let pages = document.pages.filter { page in
            wanted.map { $0.contains(page.id) } ?? true
        }
        guard !pages.isEmpty else { throw TidePageFailure("没有可导出的屏") }
        return TidePagePackage(name: document.name, pages: pages,
                               appearance: document.appearance,
                               motion: document.motion,
                               presentation: document.presentation)
    }

    /// Builds a document from a package. A package never carries the official
    /// id; the caller decides whether it is a new page or a merge target.
    public static func document(from package: TidePagePackage, id: String,
                                name: String? = nil) throws -> TidePageDocument {
        let document = TidePageDocument(
            id: id,
            name: name ?? package.name,
            appearance: package.appearance ?? TidePageAppearance(),
            motion: package.motion ?? TideMotionSpec(),
            presentation: package.presentation,
            startPage: 0,
            pages: package.pages)
        try validate(document)
        return document
    }

    public static func safeID(_ id: String) -> String {
        id.map { safeIDCharacters.contains($0) ? $0 : "_" }.reduce(into: "") { $0.append($1) }
    }

    /// Short error text safe to show next to an editor field.
    public static func readable(_ error: Error) -> String {
        if let failure = error as? TidePageFailure { return failure.message }
        return error.localizedDescription
    }

    // MARK: - Validation

    private static func checkAppearance(_ appearance: TidePageAppearance) throws {
        try checkColor(appearance.accent, field: "强调色")
        if let background = appearance.background { try checkColor(background, field: "背景色") }
        if let surface = appearance.surface { try checkColor(surface, field: "卡片色") }
        guard appearance.radius.isFinite, (0...40).contains(appearance.radius) else {
            throw TidePageFailure("圆角需在 0–40 之间")
        }
    }

    private static func checkMotion(_ motion: TideMotionSpec) throws {
        guard motion.pressDuration.isFinite, (0.05...0.8).contains(motion.pressDuration) else {
            throw TidePageFailure("按压动效时长需在 0.05–0.8 秒之间")
        }
        guard motion.pageDuration.isFinite, (0.05...0.8).contains(motion.pageDuration) else {
            throw TidePageFailure("翻页动效时长需在 0.05–0.8 秒之间")
        }
    }

    private static func checkColor(_ value: String, field: String) throws {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8,
              text.allSatisfy({ $0.isHexDigit }) else {
            throw TidePageFailure("\(field)需为 #RRGGBB 或 #RRGGBBAA")
        }
    }

    private static func checkText(_ value: String, field: String, limit: Int) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, value.count <= limit else {
            throw TidePageFailure("\(field)需为 1–\(limit) 个字符")
        }
    }

    private static func checkOptionalText(_ value: String, field: String, limit: Int) throws {
        guard value.count <= limit else {
            throw TidePageFailure("\(field)最多 \(limit) 个字符")
        }
    }

    private static func check(_ component: TideComponent, depth: Int, nodes: inout Int, pageCount: Int) throws {
        guard depth <= maximumDepth else {
            throw TidePageFailure("组件嵌套超过 \(maximumDepth) 层")
        }
        nodes += 1
        guard nodes <= maximumTotalNodes else {
            throw TidePageFailure("组件总数超过 \(maximumTotalNodes) 个")
        }
        if let id = component.id {
            guard isSafeID(id), (1...64).contains(id.count) else {
                throw TidePageFailure("组件 id 不合法")
            }
        }
        if let style = component.style, !allowedStyles.contains(style) {
            throw TidePageFailure("未知样式 \(style)")
        }
        if let script = component.cardScript {
            try TideStyleExpression.validate(script)
        }
        if let icon = component.icon {
            guard (1...40).contains(icon.count), icon.allSatisfy({ safeIconCharacters.contains($0) }) else {
                throw TidePageFailure("图标名不合法")
            }
        }
        if let action = component.action { try check(action, pageCount: pageCount) }
        if let actions = component.actions {
            guard (1...6).contains(actions.count) else {
                throw TidePageFailure("快捷入口需为 1–6 个")
            }
            for item in actions {
                try checkText(item.title, field: "快捷入口标题", limit: 12)
                if let icon = item.icon {
                    guard (1...40).contains(icon.count), icon.allSatisfy({ safeIconCharacters.contains($0) }) else {
                        throw TidePageFailure("图标名不合法")
                    }
                }
                try check(item.action, pageCount: pageCount)
            }
        }
        switch component.kind {
        case .header:
            try checkText(component.title ?? "", field: "页眉标题", limit: 30)
            if let subtitle = component.subtitle { try checkOptionalText(subtitle, field: "副标题", limit: 60) }
        case .searchBar:
            if let title = component.title { try checkOptionalText(title, field: "搜索栏提示", limit: 30) }
            if let limit = component.limit, !(0...6).contains(limit) {
                throw TidePageFailure("搜索栏最近记录数需在 0–6 之间")
            }
        case .flipDeck, .stackDeck, .posterGrid:
            guard component.source != nil else {
                throw TidePageFailure("\(component.kind.title)缺少数据来源")
            }
            let limit = component.limit ?? 8
            guard (1...24).contains(limit) else {
                throw TidePageFailure("\(component.kind.title)的数量需在 1–24 之间")
            }
            if let style = component.style, !["plain", "glass", "accent", "serif", "title"].contains(style) {
                throw TidePageFailure("\(component.kind.title)不支持样式 \(style)")
            }
            if let card = component.card {
                guard (1...4).contains(card.columns), (1...card.columns).contains(card.span),
                      card.ratio.isFinite, (0.6...2.6).contains(card.ratio),
                      (0...2).contains(card.text),
                      card.radius.isFinite, (0...26).contains(card.radius),
                      card.gap.isFinite, (4...20).contains(card.gap) else {
                    throw TidePageFailure("卡片布局的六个字段超出范围（列 1–4，跨列 1–列数，比例 0.6–2.6，文字 0–2，圆角 0–26，间隔 4–20）")
                }
            }
        case .quickActions:
            guard component.actions != nil else {
                throw TidePageFailure("快捷入口缺少动作列表")
            }
        case .actionButton:
            try checkText(component.title ?? "", field: "按钮标题", limit: 24)
            guard let action = component.action, action.kind != .none else {
                throw TidePageFailure("动作按钮缺少有效动作")
            }
        case .text:
            try checkText(component.text ?? "", field: "文本", limit: 280)
        case .spacer:
            if let gap = component.gap, !(0...48).contains(gap) {
                throw TidePageFailure("留白高度需在 0–48 之间")
            }
        case .divider:
            break
        case .list, .tagGroup, .progress, .toggle, .imagePlaceholder, .chart:
            if let data = component.card { _ = data }
        case .scriptValue:
            guard let script = component.script, !script.isEmpty else {
                throw TidePageFailure("脚本取值节点缺少脚本内容")
            }
            guard script.utf8.count <= 32 * 1024 else {
                throw TidePageFailure("脚本超过 32 KB 限制")
            }
        case .splitPane:
            guard let children = component.children, children.count == 2 else {
                throw TidePageFailure("分割面板需要两个子组件")
            }
            for child in children {
                try check(child, depth: depth + 1, nodes: &nodes, pageCount: pageCount)
            }
        case .vstack, .hstack:
            guard let children = component.children, (1...32).contains(children.count) else {
                throw TidePageFailure("容器需要 1–32 个子组件")
            }
            if let gap = component.gap, !(0...32).contains(gap) {
                throw TidePageFailure("容器间隔需在 0–32 之间")
            }
            for child in children {
                try check(child, depth: depth + 1, nodes: &nodes, pageCount: pageCount)
            }
        }
    }

    private static func check(_ action: TideAction, pageCount: Int) throws {
        switch action.kind {
        case .goToPage:
            guard let page = action.page, (0..<pageCount).contains(page) else {
                throw TidePageFailure("goToPage 的页码超出范围")
            }
        default:
            guard action.page == nil else {
                throw TidePageFailure("\(action.kind.rawValue) 不接受页码参数")
            }
        }
    }

    private static func isSafeID(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy { safeIDCharacters.contains($0) }
    }

    private static func describe(_ error: Error) -> String {
        guard let decoding = error as? DecodingError else { return error.localizedDescription }
        switch decoding {
        case .keyNotFound(let key, _): return "缺少字段 \(key.stringValue)"
        case .typeMismatch(_, let context): return "字段类型不正确（\(context.codingPath.map(\.stringValue).joined(separator: "."))）"
        case .valueNotFound(_, let context): return "字段缺少值（\(context.codingPath.map(\.stringValue).joined(separator: "."))）"
        case .dataCorrupted(let context): return context.debugDescription
        @unknown default: return error.localizedDescription
        }
    }
}
