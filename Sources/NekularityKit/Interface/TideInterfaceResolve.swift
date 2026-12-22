import Foundation

/// Builds the in-memory render tree used by the existing SwiftUI renderer.
/// It is derived from the canonical text on every render and is never written
/// back as a second configuration.
public extension TideInterfaceText {
    func resolvedDocument() -> TidePageDocument {
        Resolver(text: self).build()
    }
}

private final class Resolver {
    private let text: TideInterfaceText
    private var pages: [TidePageSpec] = []
    private var pageIndex: [String: Int] = [:]

    init(text: TideInterfaceText) {
        self.text = text
    }

    func build() -> TidePageDocument {
        let start = page(for: text.root, params: [:])
        return TidePageDocument(id: text.id, name: text.name, author: text.author,
                                appearance: text.appearance, motion: text.motion,
                                presentation: text.presentation, startPage: start,
                                pages: pages)
    }

    private func key(_ interfaceID: String, _ params: [String: String]) -> String {
        interfaceID + "|" + params.keys.sorted().map { "\($0)=\(params[$0] ?? "")" }.joined(separator: "&")
    }

    private func page(for interfaceID: String, params: [String: String]) -> Int {
        let pageKey = key(interfaceID, params)
        if let existing = pageIndex[pageKey] { return existing }
        guard let interface = text.interfaces.first(where: { $0.id == interfaceID }) else { return 0 }
        let index = pages.count
        pageIndex[pageKey] = index
        let suffix = params.isEmpty ? "" : "-" + TideInterfaceCodec.safeID(pageKey)
        // Reserve the page before resolving children: an internal link inside
        // this interface must append its target after the entry page.
        pages.append(TidePageSpec(id: TideInterfaceCodec.safeID(interfaceID + suffix),
                                  name: interface.name, components: []))
        let components = interface.nodes.compactMap { component($0, params: params, path: $0.id) }
        pages[index] = TidePageSpec(id: TideInterfaceCodec.safeID(interfaceID + suffix),
                                    name: interface.name, components: components)
        return index
    }

    private func component(_ node: TideNode, params: [String: String], path: String) -> TideComponent? {
        var data = node.data
        if let current = data { data = applying(params, to: current) }
        if data?.visible == false { return nil }
        let kind: TideComponent.Kind
        switch node.kind {
        case .header: kind = .header
        case .searchBar: kind = .searchBar
        case .flipDeck: kind = .flipDeck
        case .stackDeck: kind = .stackDeck
        case .posterGrid: kind = .posterGrid
        case .quickActions: kind = .quickActions
        case .actionButton: kind = .actionButton
        case .text: kind = .text
        case .spacer: kind = .spacer
        case .divider: kind = .divider
        case .vstack: kind = .vstack
        case .hstack: kind = .hstack
        case .reference: kind = .vstack
        case .list: kind = .list
        case .tagGroup: kind = .tagGroup
        case .progress: kind = .progress
        case .toggle: kind = .toggle
        case .imagePlaceholder: kind = .imagePlaceholder
        case .chart: kind = .chart
        case .splitPane: kind = .splitPane
        case .scriptValue: kind = .scriptValue
        }
        var children = node.children?.compactMap { component($0, params: params, path: path + "." + $0.id) }
        if node.kind == .reference, let reference = node.reference,
           let target = text.interfaces.first(where: { $0.id == reference }) {
            let merged = node.params.map { applying($0, to: params) } ?? params
            children = target.nodes.compactMap { component($0, params: merged, path: path + "." + $0.id) }
        }
        if node.kind == .reference, children?.isEmpty != false {
            children = [TideComponent(kind: .text, text: "（空界面）", style: "caption")]
        }
        let action = resolvedAction(node.action)
        let actions = node.actions?.map { item in
            TideQuickAction(title: item.title, icon: item.icon, action: resolvedAction(item.action) ?? .none)
        }
        let look = text.look.nodes[node.id]
        return TideComponent(kind: kind, id: node.id, title: node.title, subtitle: node.subtitle,
                             text: node.text, icon: node.icon, source: data?.source,
                             modules: data?.filters, filter: nil, limit: data?.limit,
                             action: action, actions: actions, children: children,
                             gap: look?.gap ?? node.gap, style: look?.style ?? node.style,
                             card: data?.layout, sort: data?.sort, fields: data?.fields,
                             visible: data?.visible, showFavorite: node.showFavorite,
                             cardScript: node.cardScript, script: node.script,
                             scriptBridges: node.scriptBridges, look: look)
    }

    private func resolvedAction(_ action: TideAction?) -> TideAction? {
        guard let action else { return nil }
        guard action.kind == .openInterface, let target = action.target else { return action }
        return .goToPage(page(for: target, params: action.params ?? [:]))
    }

    private func applying(_ params: [String: String], to data: TideDataSpec) -> TideDataSpec {
        var result = data
        if let source = params["source"].flatMap(TidePageSource.init(rawValue:)) { result.source = source }
        if let filter = params["filter"].flatMap(TidePageModule.init(rawValue:)) { result.filters = [filter] }
        if let sort = params["sort"].flatMap(TideSort.init(rawValue:)) { result.sort = sort }
        if let limit = params["limit"].flatMap(Int.init) { result.limit = limit }
        if let field = params["field"].flatMap(TideField.init(rawValue:)) { result.fields = [field] }
        return result
    }

    private func applying(_ overrides: [String: String], to params: [String: String]) -> [String: String] {
        var result = params
        for (key, value) in overrides { result[key] = value }
        return result
    }

}

public struct TideInterfaceChange: Codable, Sendable, Hashable, Identifiable {
    public var id: String { layer + "/" + interfaceID + "/" + nodeID + "/" + field }
    /// `main` changes behaviour or capabilities; `look` changes appearance only.
    public var layer: String
    public var interfaceID: String
    public var nodeID: String
    public var field: String
    public var before: String?
    public var after: String?

    public init(layer: String = "main", interfaceID: String, nodeID: String, field: String,
                before: String?, after: String?) {
        self.layer = layer
        self.interfaceID = interfaceID
        self.nodeID = nodeID
        self.field = field
        self.before = before
        self.after = after
    }
}

/// What a proposed text changes: a readable line diff, semantic field
/// changes and every interface that can reach a changed interface.
public struct TideInterfaceDiff: Codable, Sendable, Hashable {
    public var text: String
    public var changes: [TideInterfaceChange]
    public var affected: [String]

    public init(text: String, changes: [TideInterfaceChange], affected: [String]) {
        self.text = text
        self.changes = changes
        self.affected = affected
    }

    public var isEmpty: Bool { changes.isEmpty && text.isEmpty }
}

public enum TideInterfaceDiffEngine {
    public static func diff(from old: TideInterfaceText?, to new: TideInterfaceText) -> TideInterfaceDiff {
        let oldText = old.map { (try? TideInterfaceCodec.formatted($0)) ?? "" } ?? ""
        let newText = (try? TideInterfaceCodec.formatted(new)) ?? ""
        let changes = semanticChanges(from: old, to: new)
        let changedInterfaces = Set(changes.map(\.interfaceID))
        let affected = affectedInterfaces(changed: changedInterfaces, text: new, old: old)
        return TideInterfaceDiff(text: lineDiff(oldText, newText), changes: changes, affected: affected)
    }

    private static func lineDiff(_ old: String, _ new: String) -> String {
        let oldLines = old.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let newLines = new.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let difference = newLines.difference(from: oldLines)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var out: [String] = []
        for (index, line) in oldLines.enumerated() where removed.contains(index) {
            out.append("- " + line)
        }
        for (index, line) in newLines.enumerated() where inserted.contains(index) {
            out.append("+ " + line)
        }
        return out.joined(separator: "\n")
    }

    private static func semanticChanges(from old: TideInterfaceText?,
                                        to new: TideInterfaceText) -> [TideInterfaceChange] {
        var changes: [TideInterfaceChange] = []
        let oldInterfaces = Dictionary(uniqueKeysWithValues: (old?.interfaces ?? []).map { ($0.id, $0) })
        let newInterfaces = Dictionary(uniqueKeysWithValues: new.interfaces.map { ($0.id, $0) })
        for id in Set(oldInterfaces.keys).union(newInterfaces.keys).sorted() {
            guard let oldInterface = oldInterfaces[id] else {
                changes.append(TideInterfaceChange(interfaceID: id, nodeID: "", field: "interface",
                                                   before: nil, after: newInterfaces[id]?.name))
                continue
            }
            guard let newInterface = newInterfaces[id] else {
                changes.append(TideInterfaceChange(interfaceID: id, nodeID: "", field: "interface",
                                                   before: oldInterface.name, after: nil))
                continue
            }
            if oldInterface.name != newInterface.name {
                changes.append(TideInterfaceChange(interfaceID: id, nodeID: "", field: "name",
                                                   before: oldInterface.name, after: newInterface.name))
            }
            compareNodes(oldInterface.nodes, newInterface.nodes, interfaceID: id, changes: &changes)
        }
        if old?.root != new.root {
            changes.append(TideInterfaceChange(interfaceID: new.root, nodeID: "", field: "root",
                                               before: old?.root, after: new.root))
        }
        let oldMain = old.map { String(describing: $0.main.capabilities) + String(describing: $0.main.scripts)
            + String(describing: $0.main.manifests) } ?? ""
        let newMain = String(describing: new.main.capabilities) + String(describing: new.main.scripts)
            + String(describing: new.main.manifests)
        if oldMain != newMain {
            changes.append(TideInterfaceChange(layer: "main", interfaceID: new.root, nodeID: "",
                                               field: "main.capabilities/scripts/manifests",
                                               before: oldMain.isEmpty ? nil : oldMain, after: newMain))
        }
        let oldLook = old.map { String(describing: $0.look) } ?? ""
        let newLook = String(describing: new.look)
        if oldLook != newLook {
            changes.append(TideInterfaceChange(layer: "look", interfaceID: new.root, nodeID: "",
                                               field: "look", before: oldLook.isEmpty ? nil : oldLook,
                                               after: newLook))
        }
        for (nodeID, override) in new.look.nodes {
            let before = old?.look.nodes[nodeID]
            if String(describing: before) != String(describing: override) {
                changes.append(TideInterfaceChange(layer: "look", interfaceID: new.root,
                                                   nodeID: nodeID, field: "look.nodes",
                                                   before: before.map(String.init(describing:)),
                                                   after: String(describing: override)))
            }
        }
        return changes.sorted { $0.id < $1.id }
    }

    private static func compareNodes(_ old: [TideNode], _ new: [TideNode], interfaceID: String,
                                     changes: inout [TideInterfaceChange]) {
        let oldNodes = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let newNodes = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) })
        for id in Set(oldNodes.keys).union(newNodes.keys).sorted() {
            guard let oldNode = oldNodes[id] else {
                changes.append(TideInterfaceChange(interfaceID: interfaceID, nodeID: id, field: "node",
                                                   before: nil, after: newNodes[id]?.kind.rawValue))
                continue
            }
            guard let newNode = newNodes[id] else {
                changes.append(TideInterfaceChange(interfaceID: interfaceID, nodeID: id, field: "node",
                                                   before: oldNode.kind.rawValue, after: nil))
                continue
            }
            if oldNode.kind != newNode.kind {
                changes.append(TideInterfaceChange(interfaceID: interfaceID, nodeID: id, field: "kind",
                                                   before: oldNode.kind.rawValue, after: newNode.kind.rawValue))
            }
            for field in ["title", "subtitle", "text", "icon", "reference", "style", "gap",
                          "showFavorite", "cardScript", "script", "scriptBridges"] {
                let before = value(oldNode, field)
                let after = value(newNode, field)
                if before != after {
                    changes.append(TideInterfaceChange(interfaceID: interfaceID, nodeID: id, field: field,
                                                       before: before, after: after))
                }
            }
            let beforeData = oldNode.data.map { String(describing: $0) }
            let afterData = newNode.data.map { String(describing: $0) }
            if beforeData != afterData {
                changes.append(TideInterfaceChange(interfaceID: interfaceID, nodeID: id, field: "data",
                                                   before: beforeData, after: afterData))
            }
            let beforeAction = oldNode.action.map { String(describing: $0) }
            let afterAction = newNode.action.map { String(describing: $0) }
            if beforeAction != afterAction {
                changes.append(TideInterfaceChange(interfaceID: interfaceID, nodeID: id, field: "action",
                                                   before: beforeAction, after: afterAction))
            }
            compareNodes(oldNode.children ?? [], newNode.children ?? [], interfaceID: interfaceID,
                         changes: &changes)
        }
    }

    private static func value(_ node: TideNode, _ field: String) -> String? {
        switch field {
        case "title": node.title
        case "subtitle": node.subtitle
        case "text": node.text
        case "icon": node.icon
        case "reference": node.reference
        case "style": node.style
        case "gap": node.gap.map(String.init)
        case "showFavorite": node.showFavorite.map(String.init)
        case "cardScript": node.cardScript
        case "script": node.script
        case "scriptBridges": node.scriptBridges.map(String.init(describing:))
        default: nil
        }
    }

    private static func affectedInterfaces(changed: Set<String>, text: TideInterfaceText,
                                           old: TideInterfaceText?) -> [String] {
        var graph: [String: Set<String>] = [:]
        for interface in text.interfaces {
            graph[interface.id] = references(in: interface.nodes)
        }
        var affected = changed
        var changedNow = changed
        while !changedNow.isEmpty {
            var next = Set<String>()
            for (id, targets) in graph {
                guard !affected.contains(id),
                      targets.contains(where: { changedNow.contains($0) }) else { continue }
                affected.insert(id)
                next.insert(id)
            }
            changedNow = next
        }
        if let old, old.root != text.root { affected.insert(text.root) }
        return affected.sorted()
    }

    private static func references(in nodes: [TideNode]) -> Set<String> {
        var result = Set<String>()
        for node in nodes {
            if let reference = node.reference { result.insert(reference) }
            result.formUnion(references(in: node.children ?? []))
        }
        return result
    }
}
