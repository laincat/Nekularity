import Foundation

/// The canonical interface text (protocol v2).
///
/// One text owns every interface, its nested references, internal links and
/// controlled data settings. Rendering, import/export, diffing and the future
/// visual editor all parse this text and write it back; there is no second
/// persisted configuration.
/// The wire shape of a first-generation (v2) document. It exists so a v2 file
/// can be written and read again; the decoder upgrades it to v3 in memory.
struct TideLegacyWire: Codable {
    var schemaVersion: Int
    var id: String
    var name: String
    var author: String?
    var appearance: TidePageAppearance
    var motion: TideMotionSpec
    var presentation: TidePresentationSpec?
    var root: String
    var interfaces: [TideInterface]
}

public struct TideInterfaceText: Codable, Sendable, Hashable, Identifiable {
    public static let currentVersion = 3
    public static let maximumBytes = 1 << 20
    public static let maximumInterfaces = 128
    public static let maximumNodes = 2048
    public static let maximumDepth = 24
    public static let maximumReferenceDepth = 16

    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var author: String?
    /// Main: structure, behaviour, data, scripts, capabilities and manifests.
    public var main: TideMain
    /// Look: appearance, motion, presentation and per-node overrides.
    public var look: TideLook
    /// Network grants are per domain and never share credentials.
    public var network: [TideNetworkGrant]

    public init(schemaVersion: Int = TideInterfaceText.currentVersion,
                id: String, name: String, author: String? = nil,
                main: TideMain, look: TideLook = TideLook(),
                network: [TideNetworkGrant] = []) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.author = author
        self.main = main
        self.look = look
        self.network = network
    }

    /// Compatibility initializer for v2-shaped callers. The resulting text is
    /// already v3 and moves legacy node appearance into `look`.
    public init(schemaVersion: Int = TideInterfaceText.currentVersion,
                id: String, name: String, author: String? = nil,
                appearance: TidePageAppearance = TidePageAppearance(),
                motion: TideMotionSpec = TideMotionSpec(),
                presentation: TidePresentationSpec? = nil,
                root: String, interfaces: [TideInterface]) {
        var look = TideLook(appearance: appearance, motion: motion, presentation: presentation)
        let moved = interfaces.map { interface in
            TideInterface(id: interface.id, name: interface.name,
                          nodes: Self.moveLegacyLook(interface.nodes, into: &look))
        }
        self.init(schemaVersion: schemaVersion, id: id, name: name, author: author,
                  main: TideMain(root: root, interfaces: moved), look: look)
    }

    public var root: String {
        get { main.root }
        set { main.root = newValue }
    }

    public var interfaces: [TideInterface] {
        get { main.interfaces }
        set { main.interfaces = newValue }
    }

    public var appearance: TidePageAppearance {
        get { look.appearance }
        set { look.appearance = newValue }
    }

    public var motion: TideMotionSpec {
        get { look.motion }
        set { look.motion = newValue }
    }

    public var presentation: TidePresentationSpec? {
        get { look.presentation }
        set { look.presentation = newValue }
    }

    static func moveLegacyLook(_ nodes: [TideNode], into look: inout TideLook) -> [TideNode] {
        nodes.map { node in
            var copy = node
            if node.style != nil || node.gap != nil {
                var override = look.nodes[node.id] ?? TideNodeLook()
                override.style = node.style ?? override.style
                override.gap = node.gap ?? override.gap
                look.nodes[node.id] = override
                copy.style = nil
                copy.gap = nil
            }
            if let children = node.children {
                copy.children = moveLegacyLook(children, into: &look)
            }
            return copy
        }
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, author, main, look, network
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 2
        if version >= 3 {
            schemaVersion = version
            id = try container.decode(String.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            author = try container.decodeIfPresent(String.self, forKey: .author)
            main = try container.decode(TideMain.self, forKey: .main)
            look = try container.decodeIfPresent(TideLook.self, forKey: .look) ?? TideLook()
            network = try container.decodeIfPresent([TideNetworkGrant].self, forKey: .network) ?? []
        } else {
            let legacy = try TideLegacyWire(from: decoder)
            var look = TideLook(appearance: legacy.appearance, motion: legacy.motion,
                                presentation: legacy.presentation)
            let interfaces = legacy.interfaces.map { interface in
                TideInterface(id: interface.id, name: interface.name,
                              nodes: Self.moveLegacyLook(interface.nodes, into: &look))
            }
            schemaVersion = TideInterfaceText.currentVersion
            id = legacy.id
            name = legacy.name
            author = legacy.author
            main = TideMain(root: legacy.root, interfaces: interfaces)
            self.look = look
            network = []
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(TideInterfaceText.currentVersion, forKey: .schemaVersion)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(author, forKey: .author)
        // Legacy node style/gap fields are deliberately not written: the look
        // section is the only persisted appearance source.
        try container.encode(main.canonical(), forKey: .main)
        try container.encode(look, forKey: .look)
        try container.encode(network, forKey: .network)
    }
}

public struct TideMain: Codable, Sendable, Hashable {
    public var root: String
    public var interfaces: [TideInterface]
    public var capabilities: [TideCapabilityRequest]
    public var scripts: [TideScript]
    public var manifests: [TideManifest]

    public init(root: String, interfaces: [TideInterface],
                capabilities: [TideCapabilityRequest] = [],
                scripts: [TideScript] = [], manifests: [TideManifest] = []) {
        self.root = root
        self.interfaces = interfaces
        self.capabilities = capabilities
        self.scripts = scripts
        self.manifests = manifests
    }

    private enum CodingKeys: String, CodingKey {
        case root, interfaces, capabilities, scripts, manifests
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        root = try container.decode(String.self, forKey: .root)
        interfaces = try container.decode([TideInterface].self, forKey: .interfaces)
        capabilities = try container.decodeIfPresent([TideCapabilityRequest].self, forKey: .capabilities) ?? []
        scripts = try container.decodeIfPresent([TideScript].self, forKey: .scripts) ?? []
        manifests = try container.decodeIfPresent([TideManifest].self, forKey: .manifests) ?? []
    }

    func canonical() -> TideMain {
        TideMain(root: root, interfaces: interfaces.map { interface in
            TideInterface(id: interface.id, name: interface.name,
                          nodes: interface.nodes.map { $0.canonicalLook() })
        }, capabilities: capabilities, scripts: scripts, manifests: manifests)
    }
}

public struct TideLook: Codable, Sendable, Hashable {
    public var appearance: TidePageAppearance
    public var motion: TideMotionSpec
    public var presentation: TidePresentationSpec?
    public var nodes: [String: TideNodeLook]

    public init(appearance: TidePageAppearance = TidePageAppearance(),
                motion: TideMotionSpec = TideMotionSpec(),
                presentation: TidePresentationSpec? = nil,
                nodes: [String: TideNodeLook] = [:]) {
        self.appearance = appearance
        self.motion = motion
        self.presentation = presentation
        self.nodes = nodes
    }

    private enum CodingKeys: String, CodingKey {
        case appearance, motion, presentation, nodes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appearance = try container.decodeIfPresent(TidePageAppearance.self, forKey: .appearance) ?? TidePageAppearance()
        motion = try container.decodeIfPresent(TideMotionSpec.self, forKey: .motion) ?? TideMotionSpec()
        presentation = try container.decodeIfPresent(TidePresentationSpec.self, forKey: .presentation)
        nodes = try container.decodeIfPresent([String: TideNodeLook].self, forKey: .nodes) ?? [:]
    }
}

public struct TideNodeLook: Codable, Sendable, Hashable {
    public var size: Double?
    public var fontSize: Double?
    public var fontName: String?
    public var color: String?
    public var effect: String?
    public var transition: String?
    public var delay: Double?
    public var threshold: Double?
    public var style: String?
    public var gap: Int?
    public var opacity: Double?

    public init(size: Double? = nil, fontSize: Double? = nil, fontName: String? = nil,
                color: String? = nil, effect: String? = nil, transition: String? = nil,
                delay: Double? = nil, threshold: Double? = nil, style: String? = nil,
                gap: Int? = nil, opacity: Double? = nil) {
        self.size = size
        self.fontSize = fontSize
        self.fontName = fontName
        self.color = color
        self.effect = effect
        self.transition = transition
        self.delay = delay
        self.threshold = threshold
        self.style = style
        self.gap = gap
        self.opacity = opacity
    }
}

public struct TideNetworkGrant: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var domain: String
    public var purpose: String
    public var paths: [String]

    public init(id: String, domain: String, purpose: String, paths: [String] = []) {
        self.id = id
        self.domain = domain
        self.purpose = purpose
        self.paths = paths
    }
}

public struct TideCapabilityRequest: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case network
        case scriptBridge
        case data
        case manifest
    }

    public var id: String
    public var kind: Kind
    public var target: String?
    public var purpose: String

    public init(id: String, kind: Kind, target: String? = nil, purpose: String) {
        self.id = id
        self.kind = kind
        self.target = target
        self.purpose = purpose
    }
}

public struct TideScript: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var source: String
    public var bridges: [String]
    public var purpose: String

    public init(id: String, source: String, bridges: [String] = [], purpose: String) {
        self.id = id
        self.source = source
        self.bridges = bridges
        self.purpose = purpose
    }
}

public struct TideManifest: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case source
        case plugin
        case `extension`
        case theme
    }

    public var id: String
    public var kind: Kind
    public var name: String
    public var version: String
    public var main: String
    public var look: String
    public var capabilities: [TideCapabilityRequest]

    public init(id: String, kind: Kind, name: String, version: String,
                main: String, look: String = "", capabilities: [TideCapabilityRequest] = []) {
        self.id = id
        self.kind = kind
        self.name = name
        self.version = version
        self.main = main
        self.look = look
        self.capabilities = capabilities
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
            case .reference: "嵌套界面"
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
    /// Main-layer sandbox script and its declared bridge names.
    public var script: String?
    public var scriptBridges: [String]?

    public init(id: String, kind: Kind, title: String? = nil, subtitle: String? = nil,
                text: String? = nil, icon: String? = nil, data: TideDataSpec? = nil,
                action: TideAction? = nil, actions: [TideQuickAction]? = nil,
                children: [TideNode]? = nil, reference: String? = nil,
                params: [String: String]? = nil, style: String? = nil, gap: Int? = nil,
                showFavorite: Bool? = nil, cardScript: String? = nil,
                script: String? = nil, scriptBridges: [String]? = nil) {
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
        self.script = script
        self.scriptBridges = scriptBridges
    }

    func canonicalLook() -> TideNode {
        var copy = self
        copy.style = nil
        copy.gap = nil
        if let children { copy.children = children.map { $0.canonicalLook() } }
        return copy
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
    private struct ValidationContext {
        let textID: String
        let textName: String
        let interfaceID: String?
        let interfaceName: String?
    }

    private static func diagnostic(_ code: String, context: ValidationContext,
                                   node: TideNode? = nil, field: String,
                                   requested: String, impact: String,
                                   options: [String] = ["修正文本", "取消", "存为草稿"]) -> TidePageFailure {
        TidePageFailure(TideDiagnostic(severity: .blocked, textID: context.textID,
                                       textName: context.textName,
                                       interfaceID: context.interfaceID,
                                       interfaceName: context.interfaceName,
                                       nodeID: node?.id, nodeKind: node?.kind.rawValue,
                                       fieldPath: field, requested: requested,
                                       impact: impact, options: options, code: code))
    }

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
        try checkAppearance(text.look.appearance)
        try checkMotion(text.look.motion)
        try checkLook(text.look)
        try checkCapabilities(text.main.capabilities)
        try checkNetwork(text.network)
        try checkScripts(text.main.scripts)
        try checkManifests(text.main.manifests)
        guard !text.interfaces.isEmpty, text.interfaces.count <= TideInterfaceText.maximumInterfaces else {
            throw TidePageFailure("界面文本需要 1–\(TideInterfaceText.maximumInterfaces) 个界面")
        }
        let rootContext = ValidationContext(textID: text.id, textName: text.name,
                                            interfaceID: nil, interfaceName: nil)
        var interfaceIDs = Set<String>()
        for interface in text.interfaces {
            try checkID(interface.id, field: "界面 id")
            guard interfaceIDs.insert(interface.id).inserted else {
                throw diagnostic("interface.duplicate", context: rootContext,
                                 field: "main.interfaces.\(interface.id).id",
                                 requested: "使用唯一的界面 id",
                                 impact: "重复 id 会让链接和嵌套引用无法确定目标")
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
            let context = ValidationContext(textID: text.id, textName: text.name,
                                            interfaceID: interface.id,
                                            interfaceName: interface.name)
            for node in interface.nodes {
                try check(node, depth: 1, nodes: &nodes, nodeIDs: &nodeIDs,
                          interfaceIDs: interfaceIDs, references: &references,
                          source: interface.id, context: context)
            }
        }
        try checkReferenceGraph(references, interfaceIDs: interfaceIDs, context: rootContext)
    }

    public static func decode(_ data: Data) throws -> TideInterfaceText {
        guard data.count <= TideInterfaceText.maximumBytes else {
            throw TidePageFailure("界面文本超过 \(TideInterfaceText.maximumBytes / 1024) KB 限制")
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

    /// Writes a v2-shaped file. It exists so a stored v2 document can be
    /// produced and read again: the decoder upgrades it to v3 on load.
    public static func encodeLegacyV2(_ text: TideInterfaceText) throws -> Data {
        let legacy = TideLegacyWire(schemaVersion: 2, id: text.id, name: text.name,
                                author: text.author, appearance: text.look.appearance,
                                motion: text.look.motion,
                                presentation: text.look.presentation,
                                root: text.main.root, interfaces: text.main.interfaces)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(legacy)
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

    /// Migrates a v2-shaped text into v3: structure, actions, data and
    /// expressions stay in the main layer, while appearance, motion and the
    /// per-node style/gap values move into the look layer.
    public static func migrate(fromV2 legacy: TideInterfaceText) throws -> TideInterfaceText {
        var look = TideLook(appearance: legacy.appearance, motion: legacy.motion,
                            presentation: legacy.presentation)
        let interfaces = legacy.interfaces.map { interface in
            TideInterface(id: interface.id, name: interface.name,
                          nodes: TideInterfaceText.moveLegacyLook(interface.nodes, into: &look))
        }
        let text = TideInterfaceText(id: legacy.id, name: legacy.name, author: legacy.author,
                                     main: TideMain(root: legacy.root, interfaces: interfaces),
                                     look: look)
        try validate(text)
        return text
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
                        showFavorite: component.showFavorite, cardScript: component.cardScript,
                        script: component.script, scriptBridges: component.scriptBridges)
    }

    // MARK: - Validation

    private static func check(_ node: TideNode, depth: Int, nodes: inout Int,
                              nodeIDs: inout Set<String>, interfaceIDs: Set<String>,
                              references: inout [String: Set<String>],
                              source: String, context: ValidationContext) throws {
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
        if let script = node.script {
            guard script.utf8.count <= 32 * 1024 else {
                throw diagnostic("script.size", context: context, node: node,
                                 field: "script", requested: "执行主层脚本",
                                 impact: "脚本超过 32 KB，沙盒不会启动")
            }
        }
        if let bridges = node.scriptBridges {
            var seen = Set<String>()
            for bridge in bridges {
                guard (1...64).contains(bridge.count),
                      bridge.allSatisfy({ safeIDCharacters.contains($0) }) else {
                    throw diagnostic("script.bridge", context: context, node: node,
                                     field: "scriptBridges", requested: "声明脚本桥接 \(bridge)",
                                     impact: "桥接名不合法，沙盒不会暴露任何桥")
                }
                guard seen.insert(bridge).inserted else {
                    throw diagnostic("script.bridge.duplicate", context: context, node: node,
                                     field: "scriptBridges", requested: "重复声明脚本桥接 \(bridge)",
                                     impact: "同一节点的桥接名必须唯一")
                }
            }
        }
        if let params = node.params { try checkParams(params, context: context, node: node) }
        if let action = node.action { try check(action, interfaceIDs: interfaceIDs, context: context, node: node) }
        if let actions = node.actions {
            guard (1...16).contains(actions.count) else { throw TidePageFailure("快捷入口需为 1–16 个") }
            for item in actions {
                try checkText(item.title, field: "快捷入口标题", limit: 12)
                if let icon = item.icon { try checkIcon(icon) }
                try check(item.action, interfaceIDs: interfaceIDs, context: context, node: node)
            }
        }
        if let data = node.data { try check(data, context: context, node: node) }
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
            guard let children = node.children, (1...64).contains(children.count) else {
                throw TidePageFailure("容器需要 1–64 个子节点")
            }
            if let gap = node.gap, !(0...32).contains(gap) { throw TidePageFailure("容器间隔需在 0–32 之间") }
            for child in children {
                try check(child, depth: depth + 1, nodes: &nodes, nodeIDs: &nodeIDs,
                          interfaceIDs: interfaceIDs, references: &references,
                          source: source, context: context)
            }
        case .reference:
            guard let reference = node.reference, interfaceIDs.contains(reference) else {
                throw TidePageFailure("嵌套界面引用不存在")
            }
            references[source, default: []].insert(reference)
        case .list, .tagGroup, .progress, .toggle, .imagePlaceholder, .chart:
            if let data = node.data { try check(data, context: context, node: node) }
        case .scriptValue:
            guard let script = node.script, !script.isEmpty else {
                throw diagnostic("script.missing", context: context, node: node,
                                 field: "script", requested: "运行一个主层脚本",
                                 impact: "节点没有脚本内容，会降级为静态文本")
            }
            guard script.utf8.count <= TideScriptSandbox.maximumSourceBytes else {
                throw diagnostic("script.size", context: context, node: node,
                                 field: "script", requested: "运行一个超过 32 KB 的脚本",
                                 impact: "脚本超过体积上限，不会被沙盒执行")
            }
        case .splitPane:
            guard let children = node.children, children.count == 2 else {
                throw TidePageFailure("分割面板需要两个子节点")
            }
            for child in children {
                try check(child, depth: depth + 1, nodes: &nodes, nodeIDs: &nodeIDs,
                          interfaceIDs: interfaceIDs, references: &references,
                          source: source, context: context)
            }
        }
    }

    private static func check(_ data: TideDataSpec, context: ValidationContext,
                              node: TideNode) throws {
        if let limit = data.limit, !(0...100).contains(limit) {
            throw TidePageFailure("数据数量需在 0–100 之间")
        }
        guard Set(data.filters).count == data.filters.count else {
            throw TidePageFailure("数据筛选重复")
        }
        guard Set(data.fields).count == data.fields.count else {
            throw TidePageFailure("数据字段重复")
        }
        if let layout = data.layout {
            guard (1...6).contains(layout.columns), (1...layout.columns).contains(layout.span),
                  (0.4...3.2).contains(layout.ratio), (0...2).contains(layout.text),
                  (0...40).contains(layout.radius), (0...32).contains(layout.gap) else {
                throw TidePageFailure("数据布局的六个字段超出范围")
            }
        }
    }

    private static func check(_ action: TideAction, interfaceIDs: Set<String>,
                              context: ValidationContext, node: TideNode) throws {
        switch action.kind {
        case .openInterface:
            guard let target = action.target, interfaceIDs.contains(target) else {
                throw TidePageFailure("内部链接目标不存在")
            }
            if let params = action.params { try checkParams(params, context: context, node: node) }
        case .goToPage:
            throw TidePageFailure("v2 文本不使用页码跳转，请使用 openInterface")
        default:
            guard action.target == nil, action.params == nil else {
                throw TidePageFailure("\(action.kind.rawValue) 不接受目标或参数")
            }
        }
    }

    private static func checkParams(_ params: [String: String], context: ValidationContext,
                                    node: TideNode) throws {
        guard params.count <= 5 else {
            throw diagnostic("parameter.tooMany", context: context, node: node,
                             field: "params", requested: "传递超过 5 个参数",
                             impact: "多余参数不会生效，链接会降级为无参数")
        }
        for (key, value) in params {
            guard allowedParams.contains(key) else {
                throw diagnostic("parameter.unknown", context: context, node: node,
                                 field: "params.\(key)", requested: "使用参数 \(key)",
                                 impact: "该参数不属于受控数据设置，节点不会执行它")
            }
            guard (1...64).contains(value.count), !value.contains("\0") else {
                throw diagnostic("parameter.invalid", context: context, node: node,
                                 field: "params.\(key)", requested: "把 \(key) 设为 \(value)",
                                 impact: "参数值无法安全解析，链接会降级")
            }
            let valid: Bool
            switch key {
            case "source": valid = TidePageSource(rawValue: value) != nil
            case "filter": valid = TidePageModule(rawValue: value) != nil
            case "sort": valid = TideSort(rawValue: value) != nil
            case "field": valid = TideField(rawValue: value) != nil
            default: valid = (1...100).contains(Int(value) ?? 0)
            }
            guard valid else {
                throw diagnostic("parameter.range", context: context, node: node,
                                 field: "params.\(key)", requested: "把 \(key) 设为 \(value)",
                                 impact: "值不在受控范围内，链接会降级为默认设置")
            }
        }
    }

    private static func checkLook(_ look: TideLook) throws {
        for (nodeID, override) in look.nodes {
            try checkID(nodeID, field: "外观节点 id")
            if let size = override.size, !(8...2000).contains(size) { throw TidePageFailure("节点尺寸需在 8–2000 之间") }
            if let fontSize = override.fontSize, !(8...120).contains(fontSize) { throw TidePageFailure("字号需在 8–120 之间") }
            if let delay = override.delay, !(0...30).contains(delay) { throw TidePageFailure("延迟需在 0–30 秒之间") }
            if let threshold = override.threshold, !(0...2000).contains(threshold) { throw TidePageFailure("阈值需在 0–2000 之间") }
            if let opacity = override.opacity, !(0...1).contains(opacity) { throw TidePageFailure("透明度需在 0–1 之间") }
            if let color = override.color { try checkColor(color, field: "节点颜色") }
            if let gap = override.gap, !(0...64).contains(gap) { throw TidePageFailure("节点间隔需在 0–64 之间") }
            if let style = override.style, !allowedStyles.contains(style) { throw TidePageFailure("未知节点样式 \(style)") }
        }
    }

    private static func checkCapabilities(_ requests: [TideCapabilityRequest]) throws {
        var ids = Set<String>()
        for request in requests {
            guard ids.insert(request.id).inserted else { throw TidePageFailure("能力声明重复：\(request.id)") }
            try checkID(request.id, field: "能力 id")
            try checkText(request.purpose, field: "能力用途", limit: 160)
            if request.kind == .network {
                guard let target = request.target, !target.isEmpty, target.count <= 253,
                      !target.contains("/"), !target.contains("://") else {
                    throw TidePageFailure("联网能力必须声明具体域名")
                }
            }
        }
    }

    private static func checkNetwork(_ grants: [TideNetworkGrant]) throws {
        var ids = Set<String>()
        var domains = Set<String>()
        for grant in grants {
            guard ids.insert(grant.id).inserted else { throw TidePageFailure("联网授权 id 重复：\(grant.id)") }
            try checkID(grant.id, field: "联网授权 id")
            guard (1...253).contains(grant.domain.count),
                  grant.domain.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else {
                throw TidePageFailure("联网授权必须写明具体域名")
            }
            guard domains.insert(grant.domain.lowercased()).inserted else {
                throw TidePageFailure("联网授权域名重复：\(grant.domain)")
            }
            try checkText(grant.purpose, field: "联网用途", limit: 160)
            for path in grant.paths where !path.hasPrefix("/") {
                throw TidePageFailure("联网授权路径需以 / 开头")
            }
        }
    }

    private static func checkScripts(_ scripts: [TideScript]) throws {
        var ids = Set<String>()
        for script in scripts {
            guard ids.insert(script.id).inserted else { throw TidePageFailure("脚本 id 重复：\(script.id)") }
            try checkID(script.id, field: "脚本 id")
            try checkText(script.purpose, field: "脚本用途", limit: 160)
            guard script.source.utf8.count <= 32 * 1024 else { throw TidePageFailure("脚本超过 32 KB 限制") }
            var bridges = Set<String>()
            for bridge in script.bridges {
                guard (1...64).contains(bridge.count), bridge.allSatisfy({ safeIDCharacters.contains($0) }) else {
                    throw TidePageFailure("脚本桥接名不合法")
                }
                guard bridges.insert(bridge).inserted else {
                    throw TidePageFailure("脚本桥接声明重复：\(bridge)")
                }
            }
        }
    }

    /// Validates a standalone manifest list, used by the manifest importer.
    public static func validate(manifests: [TideManifest]) throws {
        guard !manifests.isEmpty else { throw TidePageFailure("清单里没有任何条目") }
        try checkManifests(manifests)
    }

    private static func checkManifests(_ manifests: [TideManifest]) throws {
        var ids = Set<String>()
        for manifest in manifests {
            guard ids.insert(manifest.id).inserted else { throw TidePageFailure("清单 id 重复：\(manifest.id)") }
            try checkID(manifest.id, field: "清单 id")
            try checkText(manifest.name, field: "清单名称", limit: 60)
            try checkText(manifest.version, field: "清单版本", limit: 24)
            try checkCapabilities(manifest.capabilities)
        }
    }

    private static func checkReferenceGraph(_ references: [String: Set<String>],
                                            interfaceIDs: Set<String>,
                                            context: ValidationContext) throws {
        func walk(_ id: String, visiting: inout Set<String>, depth: Int) throws {
            guard depth <= TideInterfaceText.maximumReferenceDepth else {
                throw diagnostic("reference.depth", context: context,
                                 field: "main.interfaces.\(id).reference",
                                 requested: "继续展开嵌套引用",
                                 impact: "引用深度超过上限，界面不会展开")
            }
            guard visiting.insert(id).inserted else {
                throw diagnostic("reference.cycle", context: context,
                                 field: "main.interfaces.\(id).reference",
                                 requested: "引用界面 \(id)",
                                 impact: "循环引用会导致无限展开，界面会保持上一个有效版本")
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
