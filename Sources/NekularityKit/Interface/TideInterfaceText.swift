import Foundation

/// The canonical interface text (protocol v2).
///
/// One text owns every interface, its nested references, internal links and
/// controlled data settings. Rendering, import/export, diffing and the future
/// visual editor all parse this text and write it back; there is no second
/// persisted configuration.
public struct TideInterfaceText: Codable, Sendable, Hashable, Identifiable {
    public static let currentVersion = 2
    public static let maximumBytes = 256 * 1024
    public static let maximumInterfaces = 64
    public static let maximumNodes = 512
    public static let maximumDepth = 12
    public static let maximumReferenceDepth = 8

    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var author: String?
    public var appearance: TidePageAppearance
    public var motion: TideMotionSpec
    public var presentation: TidePresentationSpec?
    /// The interface opened first.
    public var root: String
    public var interfaces: [TideInterface]

    public init(schemaVersion: Int = TideInterfaceText.currentVersion,
                id: String, name: String, author: String? = nil,
                appearance: TidePageAppearance = TidePageAppearance(),
                motion: TideMotionSpec = TideMotionSpec(),
                presentation: TidePresentationSpec? = nil,
                root: String, interfaces: [TideInterface]) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.author = author
        self.appearance = appearance
        self.motion = motion
        self.presentation = presentation
        self.root = root
        self.interfaces = interfaces
    }
}

public struct TideInterface: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var nodes: [TideNode]

    public init(id: String, name: String, nodes: [TideNode]) {
        self.id = id
        self.name = name
        self.nodes = nodes
    }
}

public struct TideNode: Codable, Sendable, Hashable, Identifiable {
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
        case reference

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
            case .reference: "嵌套界面"
            }
        }
    }

    public var id: String
    public var kind: Kind
    public var title: String?
    public var subtitle: String?
    public var text: String?
    public var icon: String?
    public var data: TideDataSpec?
    public var action: TideAction?
    public var actions: [TideQuickAction]?
    public var children: [TideNode]?
    public var reference: String?
    public var params: [String: String]?
    public var style: String?
    public var gap: Int?
    public var showFavorite: Bool?
    public var cardScript: String?

    public init(id: String, kind: Kind, title: String? = nil, subtitle: String? = nil,
                text: String? = nil, icon: String? = nil, data: TideDataSpec? = nil,
                action: TideAction? = nil, actions: [TideQuickAction]? = nil,
                children: [TideNode]? = nil, reference: String? = nil,
                params: [String: String]? = nil, style: String? = nil, gap: Int? = nil,
                showFavorite: Bool? = nil, cardScript: String? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.text = text
        self.icon = icon
        self.data = data
        self.action = action
        self.actions = actions
        self.children = children
        self.reference = reference
        self.params = params
        self.style = style
        self.gap = gap
        self.showFavorite = showFavorite
        self.cardScript = cardScript
    }
}

/// Controlled data settings. A theme can say which existing source, filters,
/// sort, fields, count, layout and visibility to use; it cannot query a
/// database, read credentials or run code.
public struct TideDataSpec: Codable, Sendable, Hashable {
    public var source: TidePageSource?
    public var filters: [TidePageModule]
    public var sort: TideSort
    public var fields: [TideField]
    public var limit: Int?
    public var layout: TideCardStyle?
    public var visible: Bool?

    public init(source: TidePageSource? = nil, filters: [TidePageModule] = [],
                sort: TideSort = .recent, fields: [TideField] = TideField.allCases,
                limit: Int? = nil, layout: TideCardStyle? = nil, visible: Bool? = nil) {
        self.source = source
        self.filters = filters
        self.sort = sort
        self.fields = fields
        self.limit = limit
        self.layout = layout
        self.visible = visible
    }
}

public enum TideSort: String, Codable, CaseIterable, Sendable {
    case recent
    case progress
    case title

    public var title: String {
        switch self {
        case .recent: "最近"
        case .progress: "进度"
        case .title: "标题"
        }
    }
}

public enum TideField: String, Codable, CaseIterable, Sendable {
    case title
    case cover
    case progress
    case chapter
    case source
    case kind
    case favorite

    public var title: String {
        switch self {
        case .title: "标题"
        case .cover: "封面"
        case .progress: "进度"
        case .chapter: "章节"
        case .source: "来源"
        case .kind: "类型"
        case .favorite: "收藏"
        }
    }
}

public enum TideInterfaceCodec {
    private static let safeIDCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
    private static let safeIconCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
    private static let allowedStyles: Set<String> = ["plain", "glass", "accent", "serif", "caption", "title", "subtitle"]
    private static let allowedParams: Set<String> = ["source", "filter", "sort", "limit", "field"]

    public static func validate(_ text: TideInterfaceText) throws {
        guard text.schemaVersion == TideInterfaceText.currentVersion else {
            throw TidePageFailure("不支持的界面文本版本 \(text.schemaVersion)（当前支持 \(TideInterfaceText.currentVersion)）")
        }
        try checkID(text.id, field: "界面 id")
        try checkText(text.name, field: "名称", limit: 40)
        if let author = text.author { try checkOptionalText(author, field: "作者", limit: 40) }
        try checkAppearance(text.appearance)
        try checkMotion(text.motion)
        guard !text.interfaces.isEmpty, text.interfaces.count <= TideInterfaceText.maximumInterfaces else {
            throw TidePageFailure("界面文本需要 1–\(TideInterfaceText.maximumInterfaces) 个界面")
        }
        var interfaceIDs = Set<String>()
        for interface in text.interfaces {
            try checkID(interface.id, field: "界面 id")
            guard interfaceIDs.insert(interface.id).inserted else {
                throw TidePageFailure("界面 id 重复：\(interface.id)")
            }
            try checkText(interface.name, field: "界面名称", limit: 30)
        }
        guard interfaceIDs.contains(text.root) else {
            throw TidePageFailure("入口界面 \(text.root) 不存在")
        }
        var nodes = 0
        var nodeIDs = Set<String>()
        var references: [String: Set<String>] = [:]
        for interface in text.interfaces {
            for node in interface.nodes {
                try check(node, depth: 1, nodes: &nodes, nodeIDs: &nodeIDs,
                          interfaceIDs: interfaceIDs, references: &references,
                          source: interface.id)
            }
        }
        try checkReferenceGraph(references, interfaceIDs: interfaceIDs)
    }

    public static func decode(_ data: Data) throws -> TideInterfaceText {
        guard data.count <= TideInterfaceText.maximumBytes else {
            throw TidePageFailure("界面文本超过 256 KB 限制")
        }
        let text: TideInterfaceText
        do {
            text = try JSONDecoder().decode(TideInterfaceText.self, from: data)
        } catch {
            throw TidePageFailure("无法解析界面文本：\(describe(error))")
        }
        try validate(text)
        return text
    }

    /// The compact canonical form written to disk. Formatting is only for
    /// editing and diffs; saving this form keeps the semantics intact.
    public static func encode(_ text: TideInterfaceText) throws -> Data {
        try validate(text)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(text)
    }

    public static func formatted(_ text: TideInterfaceText) throws -> String {
        try validate(text)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(text), as: UTF8.self)
    }

    public static func newUserID() -> String {
        "user." + UUID().uuidString.lowercased()
    }

    public static func safeID(_ id: String) -> String {
        id.map { safeIDCharacters.contains($0) ? $0 : "_" }.reduce(into: "") { $0.append($1) }
    }

    public static func readable(_ error: Error) -> String {
        if let failure = error as? TidePageFailure { return failure.message }
        return error.localizedDescription
    }

    /// Migrates the first-generation page document into canonical text.
    public static func migrate(_ document: TidePageDocument) throws -> TideInterfaceText {
        var used = Set<String>()
        var interfaces: [TideInterface] = []
        for (pageIndex, page) in document.pages.enumerated() {
            let pageID = unique(page.id.isEmpty ? "interface-\(pageIndex + 1)" : page.id, used: &used)
            var nodes: [TideNode] = []
            for (nodeIndex, component) in page.components.enumerated() {
                nodes.append(try node(from: component, path: "\(pageIndex + 1).\(nodeIndex + 1)",
                                      used: &used))
            }
            interfaces.append(TideInterface(id: pageID, name: page.name, nodes: nodes))
        }
        let root = interfaces.indices.contains(document.startPage)
            ? interfaces[document.startPage].id : interfaces[0].id
        let linked = interfaces.map { interface in
            TideInterface(id: interface.id, name: interface.name,
                          nodes: replacePageLinks(interface.nodes, interfaces: interfaces))
        }
        let text = TideInterfaceText(id: document.id, name: document.name, author: document.author,
                                     appearance: document.appearance, motion: document.motion,
                                     presentation: document.presentation, root: root,
                                     interfaces: linked)
        try validate(text)
        return text
    }

    private static func replacePageLinks(_ nodes: [TideNode],
                                         interfaces: [TideInterface]) -> [TideNode] {
        nodes.map { node in
            var copy = node
            if let action = node.action, action.kind == .goToPage, let page = action.page,
               interfaces.indices.contains(page) {
                copy.action = .openInterface(interfaces[page].id)
            }
            if let actions = node.actions {
                copy.actions = actions.map { item in
                    var next = item
                    if item.action.kind == .goToPage, let page = item.action.page,
                       interfaces.indices.contains(page) {
                        next.action = .openInterface(interfaces[page].id)
                    }
                    return next
                }
            }
            if let children = node.children {
                copy.children = replacePageLinks(children, interfaces: interfaces)
            }
            return copy
        }
    }

    private static func unique(_ value: String, used: inout Set<String>) -> String {
        var candidate = safeID(value)
        if candidate.isEmpty { candidate = "id" }
        var suffix = 2
        while !used.insert(candidate).inserted {
            candidate = safeID(value) + "-\(suffix)"
            suffix += 1
        }
        return candidate
    }

    private static func node(from component: TideComponent, path: String,
                             used: inout Set<String>) throws -> TideNode {
        let data: TideDataSpec?
        if component.source != nil || component.modules != nil || component.limit != nil
            || component.card != nil || component.sort != nil || component.fields != nil
            || component.visible != nil {
            data = TideDataSpec(source: component.source,
                                filters: component.modules ?? [],
                                sort: component.sort ?? .recent,
                                fields: component.fields ?? TideField.allCases,
                                limit: component.limit,
                                layout: component.card,
                                visible: component.visible)
        } else {
            data = nil
        }
        var action = component.action
        if action?.kind == .goToPage, let page = action?.page {
            // Page indices are not stable text. The migration caller replaces
            // this with an interface link once page ids are known.
            action = TideAction(kind: .goToPage, page: page)
        }
        let children = try component.children?.map {
            try node(from: $0, path: path + ".child", used: &used)
        }
        return TideNode(id: unique(component.id ?? "node-\(path)", used: &used),
                        kind: TideNode.Kind(rawValue: component.kind.rawValue) ?? .text,
                        title: component.title, subtitle: component.subtitle,
                        text: component.text, icon: component.icon, data: data,
                        action: action, actions: component.actions, children: children,
                        style: component.style, gap: component.gap,
                        showFavorite: component.showFavorite, cardScript: component.cardScript)
    }

    // MARK: - Validation

    private static func check(_ node: TideNode, depth: Int, nodes: inout Int,
                              nodeIDs: inout Set<String>, interfaceIDs: Set<String>,
                              references: inout [String: Set<String>],
                              source: String) throws {
        guard depth <= TideInterfaceText.maximumDepth else {
            throw TidePageFailure("节点嵌套超过 \(TideInterfaceText.maximumDepth) 层")
        }
        nodes += 1
        guard nodes <= TideInterfaceText.maximumNodes else {
            throw TidePageFailure("节点总数超过 \(TideInterfaceText.maximumNodes) 个")
        }
        try checkID(node.id, field: "节点 id")
        guard nodeIDs.insert(node.id).inserted else {
            throw TidePageFailure("节点 id 重复：\(node.id)")
        }
        if let style = node.style, !allowedStyles.contains(style) {
            throw TidePageFailure("未知样式 \(style)")
        }
        if let icon = node.icon { try checkIcon(icon) }
        if let script = node.cardScript { try TideStyleExpression.validate(script) }
        if let params = node.params { try checkParams(params) }
        if let action = node.action { try check(action, interfaceIDs: interfaceIDs) }
        if let actions = node.actions {
            guard (1...6).contains(actions.count) else { throw TidePageFailure("快捷入口需为 1–6 个") }
            for item in actions {
                try checkText(item.title, field: "快捷入口标题", limit: 12)
                if let icon = item.icon { try checkIcon(icon) }
                try check(item.action, interfaceIDs: interfaceIDs)
            }
        }
        if let data = node.data { try check(data) }
        switch node.kind {
        case .header:
            try checkText(node.title ?? "", field: "页眉标题", limit: 30)
            if let subtitle = node.subtitle { try checkOptionalText(subtitle, field: "副标题", limit: 60) }
        case .searchBar:
            if let title = node.title { try checkOptionalText(title, field: "搜索栏提示", limit: 30) }
            if let limit = node.data?.limit, !(0...6).contains(limit) {
                throw TidePageFailure("搜索栏最近记录数需在 0–6 之间")
            }
        case .flipDeck, .stackDeck, .posterGrid:
            guard node.data?.source != nil else { throw TidePageFailure("\(node.kind.title)缺少数据来源") }
            if let limit = node.data?.limit, !(1...24).contains(limit) {
                throw TidePageFailure("\(node.kind.title)的数量需在 1–24 之间")
            }
        case .quickActions:
            guard node.actions != nil else { throw TidePageFailure("快捷入口缺少动作列表") }
        case .actionButton:
            try checkText(node.title ?? "", field: "按钮标题", limit: 24)
            guard let action = node.action, action.kind != .none else {
                throw TidePageFailure("动作按钮缺少有效动作")
            }
        case .text:
            try checkText(node.text ?? "", field: "文本", limit: 280)
        case .spacer:
            if let gap = node.gap, !(0...48).contains(gap) { throw TidePageFailure("留白高度需在 0–48 之间") }
        case .divider:
            break
        case .vstack, .hstack:
            guard let children = node.children, (1...32).contains(children.count) else {
                throw TidePageFailure("容器需要 1–32 个子节点")
            }
            if let gap = node.gap, !(0...32).contains(gap) { throw TidePageFailure("容器间隔需在 0–32 之间") }
            for child in children {
                try check(child, depth: depth + 1, nodes: &nodes, nodeIDs: &nodeIDs,
                          interfaceIDs: interfaceIDs, references: &references,
                          source: source)
            }
        case .reference:
            guard let reference = node.reference, interfaceIDs.contains(reference) else {
                throw TidePageFailure("嵌套界面引用不存在")
            }
            references[source, default: []].insert(reference)
        }
    }

    private static func check(_ data: TideDataSpec) throws {
        if let limit = data.limit, !(0...24).contains(limit) {
            throw TidePageFailure("数据数量需在 0–24 之间")
        }
        guard Set(data.filters).count == data.filters.count else {
            throw TidePageFailure("数据筛选重复")
        }
        guard Set(data.fields).count == data.fields.count else {
            throw TidePageFailure("数据字段重复")
        }
        if let layout = data.layout {
            guard (1...4).contains(layout.columns), (1...layout.columns).contains(layout.span),
                  (0.6...2.6).contains(layout.ratio), (0...2).contains(layout.text),
                  (0...26).contains(layout.radius), (4...20).contains(layout.gap) else {
                throw TidePageFailure("数据布局的六个字段超出范围")
            }
        }
    }

    private static func check(_ action: TideAction, interfaceIDs: Set<String>) throws {
        switch action.kind {
        case .openInterface:
            guard let target = action.target, interfaceIDs.contains(target) else {
                throw TidePageFailure("内部链接目标不存在")
            }
            if let params = action.params { try checkParams(params) }
        case .goToPage:
            throw TidePageFailure("v2 文本不使用页码跳转，请使用 openInterface")
        default:
            guard action.target == nil, action.params == nil else {
                throw TidePageFailure("\(action.kind.rawValue) 不接受目标或参数")
            }
        }
    }

    private static func checkParams(_ params: [String: String]) throws {
        guard params.count <= 5 else { throw TidePageFailure("参数最多 5 个") }
        for (key, value) in params {
            guard allowedParams.contains(key) else { throw TidePageFailure("未知参数 \(key)") }
            guard (1...64).contains(value.count), !value.contains("\0") else {
                throw TidePageFailure("参数 \(key) 不合法")
            }
            switch key {
            case "source": guard TidePageSource(rawValue: value) != nil else { throw TidePageFailure("参数 source 不合法") }
            case "filter": guard TidePageModule(rawValue: value) != nil else { throw TidePageFailure("参数 filter 不合法") }
            case "sort": guard TideSort(rawValue: value) != nil else { throw TidePageFailure("参数 sort 不合法") }
            case "field": guard TideField(rawValue: value) != nil else { throw TidePageFailure("参数 field 不合法") }
            case "limit": guard (1...24).contains(Int(value) ?? 0) else { throw TidePageFailure("参数 limit 不合法") }
            default: break
            }
        }
    }

    private static func checkReferenceGraph(_ references: [String: Set<String>],
                                            interfaceIDs: Set<String>) throws {
        func walk(_ id: String, visiting: inout Set<String>, depth: Int) throws {
            guard depth <= TideInterfaceText.maximumReferenceDepth else {
                throw TidePageFailure("嵌套引用超过 \(TideInterfaceText.maximumReferenceDepth) 层")
            }
            guard visiting.insert(id).inserted else {
                throw TidePageFailure("嵌套界面引用形成循环：\(id)")
            }
            for target in references[id] ?? [] {
                guard interfaceIDs.contains(target) else {
                    throw TidePageFailure("嵌套界面引用不存在：\(target)")
                }
                try walk(target, visiting: &visiting, depth: depth + 1)
            }
            visiting.remove(id)
        }
        for id in interfaceIDs {
            var visiting = Set<String>()
            try walk(id, visiting: &visiting, depth: 0)
        }
    }

    private static func checkAppearance(_ appearance: TidePageAppearance) throws {
        try checkColor(appearance.accent, field: "强调色")
        if let background = appearance.background { try checkColor(background, field: "背景色") }
        if let surface = appearance.surface { try checkColor(surface, field: "卡片色") }
        guard appearance.radius.isFinite, (0...40).contains(appearance.radius) else {
            throw TidePageFailure("圆角需在 0–40 之间")
        }
    }

    private static func checkMotion(_ motion: TideMotionSpec) throws {
        guard (0.05...0.8).contains(motion.pressDuration), (0.05...0.8).contains(motion.pageDuration) else {
            throw TidePageFailure("动效时长需在 0.05–0.8 秒之间")
        }
    }

    private static func checkColor(_ value: String, field: String) throws {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8, text.allSatisfy({ $0.isHexDigit }) else {
            throw TidePageFailure("\(field)需为 #RRGGBB 或 #RRGGBBAA")
        }
    }

    private static func checkID(_ value: String, field: String) throws {
        guard !value.isEmpty, value.count <= 64,
              value.allSatisfy({ safeIDCharacters.contains($0) }) else {
            throw TidePageFailure("\(field)只能由文字、数字、点、下划线和短横线组成，最长 64 字符")
        }
    }

    private static func checkIcon(_ value: String) throws {
        guard (1...40).contains(value.count), value.allSatisfy({ safeIconCharacters.contains($0) }) else {
            throw TidePageFailure("图标名不合法")
        }
    }

    private static func checkText(_ value: String, field: String, limit: Int) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, value.count <= limit else {
            throw TidePageFailure("\(field)需为 1–\(limit) 个字符")
        }
    }

    private static func checkOptionalText(_ value: String, field: String, limit: Int) throws {
        guard value.count <= limit else { throw TidePageFailure("\(field)最多 \(limit) 个字符") }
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
