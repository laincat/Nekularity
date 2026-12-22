import NekularityKit
import SwiftUI

/// Visual operations for canonical interface text. Every operation mutates the
/// draft text and immediately asks the editor to regenerate its source, diff
/// and preview; nothing here writes the active text or a second config.
struct TideInterfaceVisualEditor: View {
    @Binding var text: TideInterfaceText
    let changed: () -> Void

    @State private var interfaceID: String
    @State private var nodeID: String?

    init(text: Binding<TideInterfaceText>, changed: @escaping () -> Void) {
        _text = text
        self.changed = changed
        _interfaceID = State(initialValue: text.wrappedValue.root)
    }

    private struct FlatNode: Identifiable {
        let id: String
        let node: TideNode
        let depth: Int
    }

    private var selectedInterface: TideInterface? {
        text.interfaces.first { $0.id == interfaceID } ?? text.interfaces.first
    }

    private var flatNodes: [FlatNode] {
        guard let selectedInterface else { return [] }
        var result: [FlatNode] = []
        func walk(_ nodes: [TideNode], depth: Int) {
            for node in nodes {
                result.append(FlatNode(id: node.id, node: node, depth: depth))
                walk(node.children ?? [], depth: depth + 1)
            }
        }
        walk(selectedInterface.nodes, depth: 0)
        return result
    }

    private var selectedNode: TideNode? {
        guard let nodeID else { return flatNodes.first?.node }
        return flatNodes.first { $0.id == nodeID }?.node
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("可视化编辑（只改草稿文本）")
                .font(.headline)
                .accessibilityIdentifier("interface.visual")
            Text("每次操作都会重写规范化文本，并立即更新下方文本差异、语义差异和受影响界面。")
                .font(.caption).foregroundStyle(.secondary)

            Picker("界面", selection: Binding(get: { interfaceID }, set: { value in
                interfaceID = value
                nodeID = nil
            })) {
                ForEach(text.interfaces) { interface in
                    Text("\(interface.name) · \(interface.id)").tag(interface.id)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("interface.visual.interface")

            nodeList
            if let selectedNode {
                nodeEditor(selectedNode)
            }
            globalEditor
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var nodeList: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("节点").font(.subheadline.weight(.semibold))
                Spacer()
                Menu("添加节点") {
                    ForEach(TideNode.Kind.allCases, id: \.self) { kind in
                        Button(kind.title) { addNode(kind) }
                    }
                }
                .font(.caption)
                .accessibilityIdentifier("interface.visual.add")
            }
            ForEach(flatNodes) { item in
                Button {
                    nodeID = item.id
                } label: {
                    HStack(spacing: 6) {
                        Text(String(repeating: "  ", count: item.depth))
                        Text(item.node.kind.title).font(.caption.weight(.semibold))
                        Text(item.node.id).font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(item.id == (nodeID ?? flatNodes.first?.id)
                                ? Color.accentColor.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("interface.visual.node." + item.id)
            }
            if let nodeID, let selectedNode {
                HStack(spacing: 8) {
                    Button("上移") { moveNode(nodeID, -1) }
                        .disabled(!canMove(nodeID, -1))
                        .accessibilityIdentifier("interface.visual.moveUp")
                    Button("下移") { moveNode(nodeID, 1) }
                        .disabled(!canMove(nodeID, 1))
                        .accessibilityIdentifier("interface.visual.moveDown")
                    Button("删除", role: .destructive) { deleteNode(nodeID) }
                        .accessibilityIdentifier("interface.visual.delete")
                        .disabled(!canDelete(nodeID))
                    Spacer()
                    Text(selectedNode.kind.title).font(.caption).foregroundStyle(.secondary)
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private func nodeEditor(_ node: TideNode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("节点设置 · \(node.id)").font(.subheadline.weight(.semibold))
            Picker("类型", selection: Binding(get: { node.kind }, set: { kind in
                updateNode(node.id) { $0 = changing($0, to: kind) }
            })) {
                ForEach(TideNode.Kind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("interface.visual.kind")
            if node.kind == .header || node.kind == .actionButton || node.kind == .searchBar {
                textField("标题", value: node.title ?? "") { value in
                    updateNode(node.id) { $0.title = value.isEmpty ? nil : value }
                }
            }
            if node.kind == .header {
                textField("副标题", value: node.subtitle ?? "") { value in
                    updateNode(node.id) { $0.subtitle = value.isEmpty ? nil : value }
                }
            }
            if node.kind == .text {
                textField("文本", value: node.text ?? "") { value in
                    updateNode(node.id) { $0.text = value.isEmpty ? nil : value }
                }
            }
            if node.kind == .actionButton || node.kind == .quickActions {
                textField("图标", value: node.icon ?? "") { value in
                    updateNode(node.id) { $0.icon = value.isEmpty ? nil : value }
                }
            }
            if node.kind == .reference { referenceEditor(node) }
            if node.kind == .actionButton { actionEditor(node) }
            if node.kind == .quickActions { quickActionsEditor(node) }
            if [.flipDeck, .stackDeck, .posterGrid, .searchBar].contains(node.kind) {
                dataEditor(node)
            }
            if node.kind == .vstack || node.kind == .hstack {
                Text("子节点 \(node.children?.count ?? 0) 个；选中节点后点“添加节点”可插入子节点。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            lookEditor(node)
            VStack(alignment: .leading, spacing: 4) {
                Text("受控样式源码（不会被可视化字段覆盖）")
                    .font(.caption).foregroundStyle(.secondary)
                TextEditor(text: Binding(get: { node.cardScript ?? "" }, set: { value in
                    updateNode(node.id) { $0.cardScript = value.isEmpty ? nil : value }
                }))
                .font(.system(.caption, design: .monospaced))
                .frame(minHeight: 70)
                .padding(5)
                .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityIdentifier("interface.visual.script")
            }
        }
        .padding(10)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func lookEditor(_ node: TideNode) -> some View {
        let override = text.look.nodes[node.id] ?? TideNodeLook()
        VStack(alignment: .leading, spacing: 4) {
            Text("次层外观（不影响行为）").font(.caption.weight(.semibold))
            HStack {
                Text("字号 \(Int(override.fontSize ?? 15))")
                Slider(value: Binding(get: { override.fontSize ?? 15 }, set: { value in
                    setLook(node.id) { $0.fontSize = value }
                }), in: 8...72)
            }
            HStack {
                Text("圆角 \(Int(override.size ?? 14))")
                Slider(value: Binding(get: { override.size ?? 14 }, set: { value in
                    setLook(node.id) { $0.size = value }
                }), in: 0...40)
            }
            HStack {
                Text("延迟 \(String(format: "%.2f", override.delay ?? 0)) 秒")
                Slider(value: Binding(get: { override.delay ?? 0 }, set: { value in
                    setLook(node.id) { $0.delay = value }
                }), in: 0...4)
            }
            HStack {
                Text("阈值 \(Int(override.threshold ?? 60))")
                Slider(value: Binding(get: { override.threshold ?? 60 }, set: { value in
                    setLook(node.id) { $0.threshold = value }
                }), in: 0...400)
            }
            HStack {
                Text("不透明度 \(String(format: "%.2f", override.opacity ?? 1))")
                Slider(value: Binding(get: { override.opacity ?? 1 }, set: { value in
                    setLook(node.id) { $0.opacity = value }
                }), in: 0...1)
            }
            TextField("颜色 #RRGGBB", text: Binding(get: { override.color ?? "" }, set: { value in
                setLook(node.id) { $0.color = value.isEmpty ? nil : value }
            }))
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        }
        .font(.caption)
    }

    private func setLook(_ nodeID: String, _ body: @escaping (inout TideNodeLook) -> Void) {
        mutateLook { look in
            var override = look.nodes[nodeID] ?? TideNodeLook()
            body(&override)
            look.nodes[nodeID] = override
        }
    }

    @ViewBuilder
    private func referenceEditor(_ node: TideNode) -> some View {
        Picker("嵌套界面", selection: Binding(get: { node.reference ?? text.root }, set: { value in
            updateNode(node.id) { $0.reference = value }
        })) {
            ForEach(text.interfaces) { interface in
                Text("\(interface.name) · \(interface.id)").tag(interface.id)
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("interface.visual.reference")
        Text("解除嵌套：把类型改回其他节点即可；引用参数只接受受控字段。")
            .font(.caption2).foregroundStyle(.secondary)
        paramsEditor(node)
    }

    @ViewBuilder
    private func actionEditor(_ node: TideNode) -> some View {
        let action = node.action ?? .none
        Picker("动作", selection: Binding(get: { action.kind }, set: { kind in
            updateNode(node.id) { value in
                value.action = kind == .none ? nil
                    : (kind == .openInterface ? .openInterface(text.root) : TideAction(kind: kind))
            }
        })) {
            ForEach(actionKinds, id: \.self) { kind in
                Text(kind.rawValue).tag(kind)
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("interface.visual.action")
        if action.kind == .openInterface {
            Picker("链接界面", selection: Binding(get: { action.target ?? text.root }, set: { target in
                updateNode(node.id) { value in
                    value.action = .openInterface(target, params: value.action?.params)
                }
            })) {
                ForEach(text.interfaces) { interface in
                    Text("\(interface.name) · \(interface.id)").tag(interface.id)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("interface.visual.link")
            paramsEditor(node, action: action)
        }
    }

    @ViewBuilder
    private func quickActionsEditor(_ node: TideNode) -> some View {
        let actions = node.actions ?? []
        ForEach(Array(actions.enumerated()), id: \.offset) { index, item in
            VStack(alignment: .leading, spacing: 4) {
                textField("入口标题", value: item.title) { value in
                    updateNode(node.id) { node in
                        guard node.actions?.indices.contains(index) == true else { return }
                        node.actions![index].title = value
                    }
                }
                Picker("动作", selection: Binding(get: { item.action.kind }, set: { kind in
                    updateNode(node.id) { node in
                        guard node.actions?.indices.contains(index) == true else { return }
                        node.actions![index].action = kind == .openInterface
                            ? .openInterface(text.root) : TideAction(kind: kind)
                    }
                })) {
                    ForEach(actionKinds, id: \.self) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .pickerStyle(.menu)
                if item.action.kind == .openInterface {
                    Picker("链接界面", selection: Binding(get: { item.action.target ?? text.root }, set: { target in
                        updateNode(node.id) { node in
                            guard node.actions?.indices.contains(index) == true else { return }
                            node.actions![index].action = .openInterface(target,
                                                                         params: node.actions![index].action.params)
                        }
                    })) {
                        ForEach(text.interfaces) { interface in
                            Text("\(interface.name) · \(interface.id)").tag(interface.id)
                        }
                    }
                    .pickerStyle(.menu)
                }
                Button("删除入口", role: .destructive) {
                    updateNode(node.id) { node in
                        guard node.actions?.indices.contains(index) == true else { return }
                        node.actions!.remove(at: index)
                    }
                }
                .font(.caption)
            }
            .padding(.vertical, 3)
        }
        Button("添加入口") {
            updateNode(node.id) { node in
                var list = node.actions ?? []
                list.append(TideQuickAction(title: "入口", icon: "star", action: .openSearch))
                node.actions = list
            }
        }
        .font(.caption)
    }

    @ViewBuilder
    private func dataEditor(_ node: TideNode) -> some View {
        let data = node.data ?? TideDataSpec(source: .all, filters: [], limit: 8,
                                             layout: TideCardStyle(), visible: true)
        VStack(alignment: .leading, spacing: 8) {
            Text("数据设置").font(.caption.weight(.semibold))
            Picker("来源", selection: Binding(get: { data.source ?? .all }, set: { value in
                updateNode(node.id) { node in
                    var next = node.data ?? data
                    next.source = value
                    node.data = next
                }
            })) {
                ForEach(TidePageSource.allCases, id: \.self) { source in
                    Text(source.title).tag(source)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("interface.visual.source")
            Picker("排序", selection: Binding(get: { data.sort }, set: { value in
                updateNode(node.id) { node in
                    var next = node.data ?? data
                    next.sort = value
                    node.data = next
                }
            })) {
                ForEach(TideSort.allCases, id: \.self) { sort in
                    Text(sort.title).tag(sort)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("interface.visual.sort")
            Stepper("数量 \(data.limit ?? 8)", value: Binding(get: { data.limit ?? 8 }, set: { value in
                updateNode(node.id) { node in
                    var next = node.data ?? data
                    next.limit = min(24, max(1, value))
                    node.data = next
                }
            }), in: 1...24)
            .accessibilityIdentifier("interface.visual.limit")
            Toggle("显示", isOn: Binding(get: { data.visible != false }, set: { value in
                updateNode(node.id) { node in
                    var next = node.data ?? data
                    next.visible = value
                    node.data = next
                }
            }))
            .accessibilityIdentifier("interface.visual.visible")
            Text("筛选（取并集）").font(.caption2).foregroundStyle(.secondary)
            ForEach(TidePageModule.allCases, id: \.self) { module in
                Toggle(module.title, isOn: Binding(get: { data.filters.contains(module) }, set: { on in
                    updateNode(node.id) { node in
                        var next = node.data ?? data
                        if on { if !next.filters.contains(module) { next.filters.append(module) } }
                        else { next.filters.removeAll { $0 == module } }
                        node.data = next
                    }
                }))
                .font(.caption)
                .accessibilityIdentifier("interface.visual.filter." + module.rawValue)
            }
            Text("字段").font(.caption2).foregroundStyle(.secondary)
            ForEach(TideField.allCases, id: \.self) { field in
                Toggle(field.title, isOn: Binding(get: { data.fields.contains(field) }, set: { on in
                    updateNode(node.id) { node in
                        var next = node.data ?? data
                        if on { if !next.fields.contains(field) { next.fields.append(field) } }
                        else { next.fields.removeAll { $0 == field } }
                        node.data = next
                    }
                }))
                .font(.caption)
                .accessibilityIdentifier("interface.visual.field." + field.rawValue)
            }
            layoutEditor(data)
        }
    }

    @ViewBuilder
    private func layoutEditor(_ data: TideDataSpec) -> some View {
        let style = data.layout ?? TideCardStyle()
        VStack(alignment: .leading, spacing: 4) {
            Text("六字段布局").font(.caption.weight(.semibold))
            Stepper("列数 \(style.columns)", value: Binding(get: { style.columns }, set: { value in
                updateLayout { $0.columns = min(4, max(1, value)); $0.span = min($0.span, $0.columns) }
            }), in: 1...4)
            .accessibilityIdentifier("interface.visual.layout.columns")
            Stepper("跨列 \(style.span)", value: Binding(get: { style.span }, set: { value in
                updateLayout { $0.span = min($0.columns, max(1, value)) }
            }), in: 1...max(1, style.columns))
            .accessibilityIdentifier("interface.visual.layout.span")
            HStack {
                Text("比例 \(String(format: "%.2f", style.ratio))")
                Slider(value: Binding(get: { style.ratio }, set: { value in
                    updateLayout { $0.ratio = min(2.6, max(0.6, value)) }
                }), in: 0.6...2.6)
            }
            Picker("文字", selection: Binding(get: { style.text }, set: { value in
                updateLayout { $0.text = min(2, max(0, value)) }
            })) {
                Text("图下").tag(0)
                Text("图内底部").tag(1)
                Text("图内顶部").tag(2)
            }
            .pickerStyle(.segmented)
            HStack {
                Text("圆角 \(Int(style.radius.rounded()))")
                Slider(value: Binding(get: { style.radius }, set: { value in
                    updateLayout { $0.radius = min(26, max(0, value)) }
                }), in: 0...26)
            }
            HStack {
                Text("间隔 \(Int(style.gap.rounded()))")
                Slider(value: Binding(get: { style.gap }, set: { value in
                    updateLayout { $0.gap = min(20, max(4, value)) }
                }), in: 4...20)
            }
        }
        .font(.caption)
    }

    @ViewBuilder
    private func paramsEditor(_ node: TideNode, action: TideAction? = nil) -> some View {
        let params = action?.params ?? node.params ?? [:]
        VStack(alignment: .leading, spacing: 4) {
            Text("参数").font(.caption.weight(.semibold))
            ForEach(params.keys.sorted(), id: \.self) { key in
                HStack {
                    Text(key).font(.caption)
                    Spacer()
                    Button("移除", role: .destructive) {
                        updateNode(node.id) { value in
                            if action != nil {
                                var next = value.action ?? .none
                                var values = next.params ?? [:]
                                values.removeValue(forKey: key)
                                next.params = values.isEmpty ? nil : values
                                value.action = next
                            } else {
                                var values = value.params ?? [:]
                                values.removeValue(forKey: key)
                                value.params = values.isEmpty ? nil : values
                            }
                        }
                    }
                    .font(.caption2)
                }
                paramValuePicker(node: node, key: key, value: params[key] ?? "", action: action)
            }
            Menu("添加参数") {
                // The menu only offers keys that are not already present.
                ForEach(["source", "filter", "sort", "limit", "field"], id: \.self) { key in
                    if params[key] == nil {
                        Button(key) { addParam(node: node, key: key, action: action) }
                    }
                }
            }
            .font(.caption)
            .accessibilityIdentifier("interface.visual.params.add")
        }
    }

    @ViewBuilder
    private func paramValuePicker(node: TideNode, key: String, value: String,
                                  action: TideAction?) -> some View {
        let choices = paramChoices(key)
        Picker(key, selection: Binding(get: { value }, set: { next in
            updateNode(node.id) { node in
                if action != nil {
                    var current = node.action ?? .none
                    var values = current.params ?? [:]
                    values[key] = next
                    current.params = values
                    node.action = current
                } else {
                    var values = node.params ?? [:]
                    values[key] = next
                    node.params = values
                }
            }
        })) {
            ForEach(choices, id: \.self) { choice in Text(choice).tag(choice) }
        }
        .pickerStyle(.menu)
        .font(.caption)
    }

    private func paramChoices(_ key: String) -> [String] {
        switch key {
        case "source": return TidePageSource.allCases.map(\.rawValue)
        case "filter": return TidePageModule.allCases.map(\.rawValue)
        case "sort": return TideSort.allCases.map(\.rawValue)
        case "field": return TideField.allCases.map(\.rawValue)
        default: return (1...24).map(String.init)
        }
    }

    private func addParam(node: TideNode, key: String, action: TideAction?) {
        let value: String
        switch key {
        case "source": value = TidePageSource.all.rawValue
        case "filter": value = TidePageModule.resume.rawValue
        case "sort": value = TideSort.recent.rawValue
        case "field": value = TideField.title.rawValue
        default: value = "8"
        }
        updateNode(node.id) { node in
            if action != nil {
                var current = node.action ?? .none
                var values = current.params ?? [:]
                values[key] = value
                current.params = values
                node.action = current
            } else {
                var values = node.params ?? [:]
                values[key] = value
                node.params = values
            }
        }
    }

    private var globalEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("展示、导航与动效").font(.subheadline.weight(.semibold))
            let presentation = text.presentation ?? TidePresentationSpec()
            Picker("详情", selection: Binding(get: { presentation.detail.mode }, set: { value in
                mutateLook { $0.presentation = TidePresentationSpec(
                    detail: TideSurfaceSpec(mode: value), reader: presentation.reader,
                    player: presentation.player, navigation: presentation.navigation) }
            })) {
                ForEach(TideSurfaceSpec.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("interface.visual.detail")
            Picker("阅读器", selection: Binding(get: { presentation.reader.mode }, set: { value in
                mutateLook { $0.presentation = TidePresentationSpec(
                    detail: presentation.detail, reader: TideSurfaceSpec(mode: value),
                    player: presentation.player, navigation: presentation.navigation) }
            })) {
                ForEach(TideSurfaceSpec.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("interface.visual.reader")
            Picker("播放器", selection: Binding(get: { presentation.player.mode }, set: { value in
                mutateLook { $0.presentation = TidePresentationSpec(
                    detail: presentation.detail, reader: presentation.reader,
                    player: TideSurfaceSpec(mode: value), navigation: presentation.navigation) }
            })) {
                ForEach(TideSurfaceSpec.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("interface.visual.player")
            Toggle("隐藏底部标签栏", isOn: Binding(get: { presentation.navigation.hidesTabBar }, set: { value in
                mutateLook { $0.presentation = TidePresentationSpec(
                    detail: presentation.detail, reader: presentation.reader, player: presentation.player,
                    navigation: TideNavigationSpec(hidesTabBar: value)) }
            }))
            .accessibilityIdentifier("interface.visual.navigation")
            HStack {
                Text("圆角 \(Int(text.appearance.radius.rounded()))")
                Slider(value: Binding(get: { text.appearance.radius }, set: { value in
                    mutateLook { $0.appearance.radius = value }
                }), in: 0...40)
            }
            .font(.caption)
            Toggle("启用液态动效", isOn: Binding(get: { text.motion.enabled }, set: { value in
                mutateLook { $0.motion.enabled = value }
            }))
            ForEach(["press", "ribbon", "split", "morph", "mist"], id: \.self) { key in
                Toggle(key, isOn: Binding(get: { motionValue(key) }, set: { value in
                    mutateLook { setLookMotion(key, value, in: &$0) }
                }))
                .font(.caption)
                .accessibilityIdentifier("interface.visual.motion." + key)
            }
            HStack {
                Text("按压时长 \(String(format: "%.2f", text.motion.pressDuration))")
                Slider(value: Binding(get: { text.motion.pressDuration }, set: { value in
                    mutateLook { $0.motion.pressDuration = min(0.8, max(0.05, value)) }
                }), in: 0.05...0.8)
            }
            HStack {
                Text("翻页时长 \(String(format: "%.2f", text.motion.pageDuration))")
                Slider(value: Binding(get: { text.motion.pageDuration }, set: { value in
                    mutateLook { $0.motion.pageDuration = min(0.8, max(0.05, value)) }
                }), in: 0.05...0.8)
            }
            .font(.caption)
        }
        .padding(10)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    private var actionKinds: [TideAction.Kind] {
        [.openSelected, .continueSelected, .openSearch, .openLibrary, .openHistory,
         .openStudio, .openDownloads, .openLocalComics, .openLocalVideos, .openSources,
         .openInterface, .none]
    }

    private func motionValue(_ key: String) -> Bool {
        switch key {
        case "press": text.motion.press
        case "ribbon": text.motion.ribbon
        case "split": text.motion.split
        case "morph": text.motion.morph
        default: text.motion.mist
        }
    }

    private func setMotion(_ key: String, _ value: Bool, in text: inout TideInterfaceText) {
        setLookMotion(key, value, in: &text.look)
    }

    private func setLookMotion(_ key: String, _ value: Bool, in look: inout TideLook) {
        switch key {
        case "press": look.motion.press = value
        case "ribbon": look.motion.ribbon = value
        case "split": look.motion.split = value
        case "morph": look.motion.morph = value
        default: look.motion.mist = value
        }
    }

    private func textField(_ title: String, value: String,
                           set: @escaping (String) -> Void) -> some View {
        TextField(title, text: Binding(get: { value }, set: set))
            .textFieldStyle(.roundedBorder)
    }

    private func mutate(_ body: (inout TideInterfaceText) -> Void) {
        var next = text
        body(&next)
        text = next
        changed()
    }

    /// Look-layer edits only change appearance. They live in `look`, never in
    /// the node's main-layer fields, so they cannot grant a capability or
    /// change behaviour.
    private func mutateLook(_ body: (inout TideLook) -> Void) {
        var next = text
        var look = next.look
        body(&look)
        next.look = look
        text = next
        changed()
    }

    private func updateNode(_ id: String, _ body: (inout TideNode) -> Void) {
        mutate { text in
            for index in text.interfaces.indices {
                if updateNodes(&text.interfaces[index].nodes, id: id, body: body) { break }
            }
        }
    }

    private func updateNodes(_ nodes: inout [TideNode], id: String,
                             body: (inout TideNode) -> Void) -> Bool {
        for index in nodes.indices {
            if nodes[index].id == id {
                body(&nodes[index])
                return true
            }
            if nodes[index].children != nil {
                var children = nodes[index].children ?? []
                if updateNodes(&children, id: id, body: body) {
                    nodes[index].children = children
                    return true
                }
            }
        }
        return false
    }

    private func updateLayout(_ body: (inout TideCardStyle) -> Void) {
        guard let nodeID else { return }
        updateNode(nodeID) { node in
            var data = node.data ?? TideDataSpec(source: .all, limit: 8,
                                                 layout: TideCardStyle(), visible: true)
            var style = data.layout ?? TideCardStyle()
            body(&style)
            data.layout = style
            node.data = data
        }
    }

    private func changing(_ node: TideNode, to kind: TideNode.Kind) -> TideNode {
        var next = node
        next.kind = kind
        switch kind {
        case .header:
            next.title = next.title ?? "标题"
            next.data = nil
        case .searchBar:
            next.data = nil
        case .flipDeck, .stackDeck, .posterGrid:
            next.data = next.data ?? TideDataSpec(source: .all, limit: 8,
                                                  layout: TideCardStyle(), visible: true)
        case .quickActions:
            next.actions = next.actions ?? [TideQuickAction(title: "搜索", icon: "magnifyingglass",
                                                            action: .openSearch)]
        case .actionButton:
            next.title = next.title ?? "按钮"
            next.action = next.action ?? .openSelected
        case .text:
            next.text = next.text ?? "文本"
        case .spacer:
            next.gap = next.gap ?? 12
        case .vstack, .hstack:
            next.children = next.children ?? [TideNode(id: newID(), kind: .text, text: "内容")]
        case .reference:
            next.reference = next.reference ?? text.root
            // Keep the existing parameters when a reference is created.
        case .scriptValue:
            next.script = next.script ?? "return { text: '脚本结果' };"
        case .list, .tagGroup, .progress, .chart:
            next.data = next.data ?? TideDataSpec(source: .all, limit: 8,
                                                  layout: TideCardStyle(), visible: true)
        case .toggle, .imagePlaceholder:
            next.title = next.title ?? next.kind.title
        case .splitPane:
            next.children = next.children ?? [TideNode(id: newID(), kind: .text, text: "左"),
                                              TideNode(id: newID(), kind: .text, text: "右")]
        case .divider:
            break
        }
        if kind != .reference {
            next.reference = nil
            next.params = nil
        }
        return next
    }

    private func addNode(_ kind: TideNode.Kind) {
        let node = changing(TideNode(id: newID(), kind: kind), to: kind)
        mutate { text in
            guard let index = text.interfaces.firstIndex(where: { $0.id == interfaceID }) else { return }
            if let nodeID, insert(node, after: nodeID, in: &text.interfaces[index].nodes) { return }
            text.interfaces[index].nodes.append(node)
        }
        nodeID = node.id
    }

    private func insert(_ node: TideNode, after id: String, in nodes: inout [TideNode]) -> Bool {
        for index in nodes.indices {
            if nodes[index].id == id {
                if nodes[index].kind == .vstack || nodes[index].kind == .hstack {
                    var children = nodes[index].children ?? []
                    children.append(node)
                    nodes[index].children = children
                } else {
                    nodes.insert(node, at: index + 1)
                }
                return true
            }
            if nodes[index].children != nil {
                var children = nodes[index].children ?? []
                if insert(node, after: id, in: &children) {
                    nodes[index].children = children
                    return true
                }
            }
        }
        return false
    }

    private func canDelete(_ id: String) -> Bool {
        guard let selectedInterface else { return false }
        return !(selectedInterface.nodes.count == 1 && selectedInterface.nodes.first?.id == id)
    }

    private func deleteNode(_ id: String) {
        mutate { text in
            for index in text.interfaces.indices {
                if remove(id, from: &text.interfaces[index].nodes) { break }
            }
        }
        nodeID = nil
    }

    private func remove(_ id: String, from nodes: inout [TideNode]) -> Bool {
        if let index = nodes.firstIndex(where: { $0.id == id }) {
            nodes.remove(at: index)
            return true
        }
        for index in nodes.indices where nodes[index].children != nil {
            var children = nodes[index].children ?? []
            if remove(id, from: &children) {
                nodes[index].children = children
                return true
            }
        }
        return false
    }

    private func canMove(_ id: String, _ delta: Int) -> Bool {
        guard let selectedInterface else { return false }
        return canMove(id, delta, in: selectedInterface.nodes)
    }

    private func canMove(_ id: String, _ delta: Int, in nodes: [TideNode]) -> Bool {
        if let index = nodes.firstIndex(where: { $0.id == id }) {
            return nodes.indices.contains(index + delta)
        }
        for node in nodes {
            if canMove(id, delta, in: node.children ?? []) { return true }
        }
        return false
    }

    private func moveNode(_ id: String, _ delta: Int) {
        mutate { text in
            for index in text.interfaces.indices {
                if move(id, delta, in: &text.interfaces[index].nodes) { break }
            }
        }
    }

    private func move(_ id: String, _ delta: Int, in nodes: inout [TideNode]) -> Bool {
        if let index = nodes.firstIndex(where: { $0.id == id }) {
            let target = index + delta
            guard nodes.indices.contains(target) else { return false }
            nodes.swapAt(index, target)
            return true
        }
        for index in nodes.indices where nodes[index].children != nil {
            var children = nodes[index].children ?? []
            if move(id, delta, in: &children) {
                nodes[index].children = children
                return true
            }
        }
        return false
    }

    private func newID() -> String {
        "node-" + String(UUID().uuidString.prefix(8)).lowercased()
    }
}
