import NekularityKit
import SwiftUI
import UniformTypeIdentifiers

/// Visual editing and JSON source editing act on the same document, with a
/// live preview above them. Invalid input leaves the last valid preview alone
/// and blocks applying until the error is fixed.
struct TidePageEditorView: View {
    @Environment(TidePageStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    @State private var draft: TidePageDocument
    @State private var previewDoc: TidePageDocument
    @State private var sourceText: String
    @State private var currentID: String
    @State private var tab: Tab = .visual
    @State private var sourceError: String?
    @State private var message: String?
    @State private var fullPreview = false
    @State private var exporting = false
    @State private var exportDocument = TidePageFileDocument(data: Data())
    @State private var exportName = "tide-page.json"
    @Namespace private var previewNamespace

    private enum Tab: String, CaseIterable, Identifiable {
        case visual = "编排"
        case source = "源码"
        var id: String { rawValue }
    }

    init(template: TidePageDocument) {
        _draft = State(initialValue: template)
        _previewDoc = State(initialValue: template)
        _currentID = State(initialValue: template.id)
        let encoded = (try? TidePageCodec.encode(template))
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        _sourceText = State(initialValue: encoded)
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                previewPane
                    .matchedGeometryEffect(id: "tide.page.preview", in: previewNamespace,
                                           isSource: !fullPreview)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Design.danger)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .accessibilityIdentifier("interface.message")
                }
                Picker("编辑方式", selection: $tab) {
                    ForEach(Tab.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .accessibilityIdentifier("interface.tab")
                if tab == .visual { visualEditor } else { sourceEditor }
            }
            if fullPreview {
                Color.black.opacity(0.45).ignoresSafeArea()
                    .onTapGesture { toggleFullPreview() }
                VStack(spacing: 10) {
                    previewPane
                        .matchedGeometryEffect(id: "tide.page.preview", in: previewNamespace,
                                               isSource: fullPreview)
                    Button("完成") { toggleFullPreview() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(14)
                .background(Color(.systemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
                .padding(12)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("编辑界面")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("另存并应用") { saveAndApply(asNew: false) }
                    .accessibilityIdentifier("interface.saveApply")
            }
        }
        .onChange(of: sourceText) { _, value in parseSource(value) }
        .onChange(of: draft) { _, value in syncFromDraft(value) }
        .fileExporter(isPresented: $exporting, document: exportDocument,
                      contentType: .json, defaultFilename: exportName) { result in
            switch result {
            case .success: message = "已导出"
            case .failure(let error): message = "导出失败：\(error.localizedDescription)"
            }
        }
    }

    private var previewPane: some View {
        TidePageRenderer(document: previewDoc, interactive: false)
            .frame(maxWidth: .infinity)
            .frame(height: fullPreview ? 470 : 280)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.primary.opacity(0.1), lineWidth: 0.75)
            }
            .overlay(alignment: .topTrailing) {
                Button {
                    toggleFullPreview()
                } label: {
                    Image(systemName: fullPreview
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.bold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .padding(8)
                .accessibilityLabel(fullPreview ? "收起预览" : "全屏预览")
            }
            .accessibilityIdentifier("interface.preview")
    }

    private func toggleFullPreview() {
        withAnimation(reduceMotion || !draft.motion.morph
                      ? nil : .spring(response: 0.26, dampingFraction: 0.86)) {
            fullPreview.toggle()
        }
    }

    // MARK: - Source and synchronization

    private func parseSource(_ value: String) {
        do {
            let document = try TidePageCodec.decode(Data(value.utf8))
            previewDoc = document
            draft = document
            sourceError = nil
        } catch {
            sourceError = TidePageCodec.readable(error)
        }
    }

    private func syncFromDraft(_ value: TidePageDocument) {
        do {
            try TidePageCodec.validate(value)
            guard value != previewDoc else {
                sourceError = nil
                return
            }
            previewDoc = value
            sourceError = nil
            if let data = try? TidePageCodec.encode(value),
               let text = String(data: data, encoding: .utf8),
               text != sourceText {
                sourceText = text
            }
        } catch {
            sourceError = TidePageCodec.readable(error)
        }
    }

    private func regenerateSource() {
        do {
            try TidePageCodec.validate(draft)
            previewDoc = draft
            sourceError = nil
            let data = try TidePageCodec.encode(draft)
            sourceText = String(data: data, encoding: .utf8) ?? ""
        } catch {
            sourceError = TidePageCodec.readable(error)
        }
    }

    // MARK: - Saving

    private func saveAndApply(asNew: Bool) {
        if let sourceError {
            message = "未应用：\(sourceError)"
            return
        }
        var target = draft
        do {
            try TidePageCodec.validate(target)
            if target.id == TidePageDocument.officialID || asNew || target.id != currentID {
                target.id = TidePageCodec.newUserID()
                if asNew { target.name = String((target.name + " 副本").prefix(40)) }
            }
            try store.applyUser(target)
            currentID = target.id
            draft = target
            previewDoc = target
            sourceError = nil
            if let data = try? TidePageCodec.encode(target),
               let text = String(data: data, encoding: .utf8) {
                sourceText = text
            }
            message = "已另存并应用「\(target.name)」"
        } catch {
            message = "未应用：\(TidePageCodec.readable(error))"
        }
    }

    private func exportCurrent() {
        do {
            try TidePageCodec.validate(draft)
            exportDocument = TidePageFileDocument(data: try TidePageCodec.encode(draft))
            exportName = TidePageCodec.safeID(draft.name) + ".json"
            exporting = true
        } catch {
            message = "导出失败：\(TidePageCodec.readable(error))"
        }
    }

    // MARK: - Visual editor

    private var darkBinding: Binding<Int> {
        Binding(get: {
            switch draft.appearance.dark {
            case .none: 0
            case .some(false): 1
            case .some(true): 2
            }
        }, set: { value in
            draft.appearance.dark = value == 0 ? nil : value == 2
        })
    }

    private var visualEditor: some View {
        Form {
            Section("名称") {
                TextField("界面名称", text: $draft.name)
                    .accessibilityIdentifier("interface.name")
            }
            Section("外观") {
                TextField("强调色 #RRGGBB", text: $draft.appearance.accent)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Text("圆角 \(Int(draft.appearance.radius.rounded()))")
                    Slider(value: $draft.appearance.radius, in: 0...40, step: 1)
                }
                Picker("明暗", selection: darkBinding) {
                    Text("跟随系统").tag(0)
                    Text("亮").tag(1)
                    Text("暗").tag(2)
                }
                .pickerStyle(.segmented)
            }
            Section("液态动效") {
                Toggle("启用液态动效", isOn: $draft.motion.enabled)
                Toggle("按压拉伸", isOn: $draft.motion.press).disabled(!draft.motion.enabled)
                Toggle("翻页丝带", isOn: $draft.motion.ribbon).disabled(!draft.motion.enabled)
                Toggle("分叉箭头", isOn: $draft.motion.split).disabled(!draft.motion.enabled)
                Toggle("面板形变", isOn: $draft.motion.morph).disabled(!draft.motion.enabled)
                Toggle("翻屏雾化", isOn: $draft.motion.mist).disabled(!draft.motion.enabled)
                VStack(alignment: .leading, spacing: 2) {
                    Text("按压时长 \(String(format: "%.2f", draft.motion.pressDuration)) 秒")
                        .font(.caption).foregroundStyle(.secondary)
                    Slider(value: $draft.motion.pressDuration, in: 0.05...0.8)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("翻页时长 \(String(format: "%.2f", draft.motion.pageDuration)) 秒")
                        .font(.caption).foregroundStyle(.secondary)
                    Slider(value: $draft.motion.pageDuration, in: 0.05...0.8)
                }
                Text("系统“减少动态效果”开启时，以上动效自动关闭，只保留状态变化。")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Section("屏幕") {
                Picker("默认打开", selection: $draft.startPage) {
                    ForEach(draft.pages.indices, id: \.self) { index in
                        Text("第 \(index + 1) 屏 · \(draft.pages[index].name)").tag(index)
                    }
                }
                ForEach(draft.pages.indices, id: \.self) { index in
                    if index < draft.pages.count {
                        pageEditor(index)
                    }
                }
                Button {
                    addPage()
                } label: {
                    Label("添加一屏", systemImage: "plus")
                }
            }
            Section("另存与导出") {
                Button {
                    saveAndApply(asNew: true)
                } label: {
                    Label("另存为副本并应用", systemImage: "doc.on.doc")
                }
                Button {
                    exportCurrent()
                } label: {
                    Label("导出 JSON", systemImage: "square.and.arrow.up")
                }
                Button {
                    store.resetToOfficial()
                    message = store.lastError == nil ? "已恢复《汐页》" : store.lastError
                } label: {
                    Label("一键恢复《汐页》", systemImage: "arrow.uturn.backward")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var sourceEditor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("协议 v\(TidePageDocument.currentVersion) · \(sourceText.utf8.count)/\(TidePageDocument.maximumBytes) 字节")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("由编排生成") { regenerateSource() }
                        .font(.caption)
                }
                TextEditor(text: $sourceText)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 320)
                    .padding(6)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("interface.source")
                if let sourceError {
                    Text(sourceError)
                        .font(.caption).foregroundStyle(Design.danger)
                        .accessibilityIdentifier("interface.sourceError")
                } else {
                    Text("源码有效 · 预览已更新")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("源码只描述白名单组件、真实数据来源和语义动作，不执行脚本、不联网、不留存凭据。")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private func pageEditor(_ page: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("第 \(page + 1) 屏").font(.caption.weight(.semibold))
                TextField("屏名称", text: pageNameBinding(page))
                    .textFieldStyle(.roundedBorder)
                Button { movePage(page, -1) } label: { Image(systemName: "arrow.up") }
                    .buttonStyle(.borderless).disabled(page == 0)
                Button { movePage(page, 1) } label: { Image(systemName: "arrow.down") }
                    .buttonStyle(.borderless).disabled(page + 1 >= draft.pages.count)
                Button(role: .destructive) { removePage(page) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).disabled(draft.pages.count <= 1)
            }
            if page < draft.pages.count {
                ForEach(draft.pages[page].components.indices, id: \.self) { component in
                    if page < draft.pages.count, component < draft.pages[page].components.count {
                        TideComponentEditor(component: componentBinding(page, component),
                                            pageCount: draft.pages.count)
                            .padding(.vertical, 4)
                        HStack {
                            Spacer()
                            Button("删除组件", role: .destructive) {
                                removeComponent(page, component)
                            }
                            .font(.caption)
                            .disabled(draft.pages[page].components.count <= 1)
                        }
                    }
                }
                Menu {
                    ForEach(TideComponent.Kind.allCases, id: \.self) { kind in
                        Button(kind.title) { addComponent(kind, page: page) }
                    }
                } label: {
                    Label("添加组件", systemImage: "plus.circle")
                }
                .font(.callout)
            }
        }
        .padding(.vertical, 6)
    }

    private func pageNameBinding(_ page: Int) -> Binding<String> {
        Binding(get: {
            draft.pages.indices.contains(page) ? draft.pages[page].name : ""
        }, set: { value in
            if draft.pages.indices.contains(page) { draft.pages[page].name = value }
        })
    }

    private func componentBinding(_ page: Int, _ component: Int) -> Binding<TideComponent> {
        Binding(get: {
            if draft.pages.indices.contains(page),
               draft.pages[page].components.indices.contains(component) {
                return draft.pages[page].components[component]
            }
            return TideComponent(kind: .divider)
        }, set: { value in
            if draft.pages.indices.contains(page),
               draft.pages[page].components.indices.contains(component) {
                draft.pages[page].components[component] = value
            }
        })
    }

    private func addPage() {
        let suffix = String(UUID().uuidString.prefix(8)).lowercased()
        let page = TidePageSpec(id: "page-" + suffix, name: "新屏 \(draft.pages.count + 1)", components: [
            TideComponent(kind: .header, title: "新屏", subtitle: "我的阅读"),
            TideComponent(kind: .posterGrid, source: .history, modules: [], limit: 12,
                          action: .openSelected, card: TideCardStyle())
        ])
        draft.pages.append(page)
    }

    private func removePage(_ page: Int) {
        guard draft.pages.count > 1, draft.pages.indices.contains(page) else { return }
        draft.pages.remove(at: page)
        if draft.startPage >= draft.pages.count {
            draft.startPage = max(0, draft.pages.count - 1)
        }
    }

    private func movePage(_ page: Int, _ delta: Int) {
        let target = page + delta
        guard draft.pages.indices.contains(page), draft.pages.indices.contains(target) else { return }
        draft.pages.swapAt(page, target)
        if draft.startPage == page {
            draft.startPage = target
        } else if draft.startPage == target {
            draft.startPage = page
        }
    }

    private func addComponent(_ kind: TideComponent.Kind, page: Int) {
        guard draft.pages.indices.contains(page) else { return }
        draft.pages[page].components.append(Self.defaultComponent(kind))
    }

    private func removeComponent(_ page: Int, _ component: Int) {
        guard draft.pages.indices.contains(page),
              draft.pages[page].components.indices.contains(component),
              draft.pages[page].components.count > 1 else { return }
        draft.pages[page].components.remove(at: component)
    }

    static func defaultComponent(_ kind: TideComponent.Kind) -> TideComponent {
        switch kind {
        case .header:
            TideComponent(kind: .header, title: "标题", subtitle: "副标题")
        case .flipDeck:
            TideComponent(kind: .flipDeck, source: .all, modules: [.resume, .favorite],
                          limit: 8, action: .continueSelected, showFavorite: true)
        case .stackDeck:
            TideComponent(kind: .stackDeck, source: .all, modules: [.favorite, .resume],
                          limit: 9, action: .continueSelected, showFavorite: true)
        case .posterGrid:
            TideComponent(kind: .posterGrid, source: .history, modules: [],
                          limit: 12, action: .openSelected, card: TideCardStyle(),
                          showFavorite: true)
        case .quickActions:
            TideComponent(kind: .quickActions, actions: [
                TideQuickAction(title: "搜索", icon: "magnifyingglass", action: .openSearch)
            ])
        case .actionButton:
            TideComponent(kind: .actionButton, title: "按钮", icon: "play.fill",
                          action: .openSelected)
        case .text:
            TideComponent(kind: .text, text: "一段文字", style: "subtitle")
        case .searchBar:
            TideComponent(kind: .searchBar, limit: 3)
        case .spacer:
            TideComponent(kind: .spacer, gap: 12)
        case .divider:
            TideComponent(kind: .divider)
        case .vstack, .hstack:
            TideComponent(kind: kind, children: [
                TideComponent(kind: .text, text: "内容", style: "plain")
            ], gap: 8)
        }
    }
}

/// One component's visual controls. Every field edits the same `TideComponent`
/// value that the JSON source tab edits, so switching tabs never loses work.
struct TideComponentEditor: View {
    @Binding var component: TideComponent
    let pageCount: Int

    private var actionKinds: [TideAction.Kind] {
        [.openSelected, .continueSelected, .openSearch, .openLibrary, .openHistory,
         .openStudio, .goToPage, .none]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(component.kind.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            switch component.kind {
            case .header:
                textField("标题", binding: string(\.title))
                textField("副标题", binding: string(\.subtitle))
            case .searchBar:
                textField("提示文字", binding: string(\.title))
                Stepper("最近搜索 \(component.limit ?? 3)",
                        value: int(\.limit, default: 3, range: 0...6), in: 0...6)
            case .flipDeck, .stackDeck, .posterGrid:
                deckFields
            case .quickActions:
                quickActionFields
            case .actionButton:
                VStack(alignment: .leading, spacing: 6) {
                    textField("标题", binding: string(\.title))
                    textField("图标（SF Symbol）", binding: string(\.icon))
                    actionPicker
                }
            case .text:
                VStack(alignment: .leading, spacing: 6) {
                    textField("文本", binding: string(\.text))
                    Picker("样式", selection: Binding(get: { component.style ?? "plain" },
                                                       set: { component.style = $0 })) {
                        ForEach(["plain", "caption", "subtitle", "title", "serif", "accent"], id: \.self) {
                            Text($0).tag($0)
                        }
                    }
                    .pickerStyle(.menu)
                }
            case .spacer:
                Stepper("留白 \(component.gap ?? 12)", value: int(\.gap, default: 12, range: 0...48),
                        in: 0...48)
            case .divider:
                Text("分隔线").font(.caption).foregroundStyle(.secondary)
            case .vstack, .hstack:
                Stepper("间隔 \(component.gap ?? 10)", value: int(\.gap, default: 10, range: 0...32),
                        in: 0...32)
                Text("\(component.children?.count ?? 0) 个子组件 · 嵌套内容可用源码编辑")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var deckFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("数据来源", selection: sourceBinding) {
                ForEach(TidePageSource.allCases, id: \.self) { source in
                    Text(source.title).tag(source)
                }
            }
            .pickerStyle(.menu)
            Text("模块（取并集）").font(.caption2).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 4) {
                ForEach(TidePageModule.allCases, id: \.self) { module in
                    let on = (component.modules ?? []).contains(module)
                    Button {
                        var list = component.modules ?? []
                        if let index = list.firstIndex(of: module) {
                            list.remove(at: index)
                        } else {
                            list.append(module)
                        }
                        component.modules = list
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            Text(module.title).font(.caption)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .frame(minHeight: 34)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(on ? Color.accentColor : Color.primary)
                }
            }
            Stepper("数量 \(component.limit ?? 8)",
                    value: int(\.limit, default: 8, range: 1...24), in: 1...24)
            Toggle("显示收藏按钮", isOn: Binding(get: { component.showFavorite == true }, set: { on in
                component.showFavorite = on
            }))
            if component.kind != .posterGrid {
                actionPicker
            }
            if component.kind == .posterGrid { cardFields }
        }
    }

    @ViewBuilder
    private var cardFields: some View {
        let enabled = component.card != nil
        Toggle("六字段卡片样式", isOn: Binding(get: { enabled }, set: { on in
            component.card = on ? (component.card ?? TideCardStyle()) : nil
        }))
        if enabled {
            let style = component.card ?? TideCardStyle()
            Stepper("列数 \(style.columns)", value: cardInt(\.columns, range: 1...4), in: 1...4)
            Stepper("跨列 \(style.span)", value: cardInt(\.span, range: 1...max(1, style.columns)),
                    in: 1...max(1, style.columns))
            VStack(alignment: .leading, spacing: 2) {
                Text("封面比例 \(String(format: "%.2f", style.ratio))")
                    .font(.caption).foregroundStyle(.secondary)
                Slider(value: cardDouble(\.ratio, range: 0.6...2.6), in: 0.6...2.6)
            }
            Picker("文字位置", selection: cardInt(\.text, range: 0...2)) {
                Text("图下").tag(0)
                Text("图内底部").tag(1)
                Text("图内顶部").tag(2)
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: 2) {
                Text("圆角 \(Int(style.radius.rounded()))").font(.caption).foregroundStyle(.secondary)
                Slider(value: cardDouble(\.radius, range: 0...26), in: 0...26)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("间隔 \(Int(style.gap.rounded()))").font(.caption).foregroundStyle(.secondary)
                Slider(value: cardDouble(\.gap, range: 4...20), in: 4...20)
            }
        }
    }

    @ViewBuilder
    private var quickActionFields: some View {
        let actions = component.actions ?? []
        ForEach(actions.indices, id: \.self) { index in
            if let current = component.actions, index < current.count {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TextField("标题", text: quickTitle(index))
                            .textFieldStyle(.roundedBorder)
                        Button(role: .destructive) {
                            component.actions?.remove(at: index)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    HStack {
                        TextField("图标", text: quickIcon(index))
                            .textFieldStyle(.roundedBorder)
                        Picker("动作", selection: quickAction(index)) {
                            ForEach(actionKinds, id: \.self) { kind in
                                Text(kind.rawValue).tag(kind)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
            }
        }
        if actions.count < 6 {
            Button("添加快捷入口") {
                var list = component.actions ?? []
                list.append(TideQuickAction(title: "入口", icon: "star", action: .openSearch))
                component.actions = list
            }
            .font(.caption)
        }
    }

    // MARK: - Bindings

    private func textField(_ title: String, binding: Binding<String>) -> some View {
        TextField(title, text: binding)
            .textFieldStyle(.roundedBorder)
    }

    private func string(_ keyPath: WritableKeyPath<TideComponent, String?>) -> Binding<String> {
        Binding(get: { component[keyPath: keyPath] ?? "" }, set: { value in
            component[keyPath: keyPath] = value.isEmpty ? nil : value
        })
    }

    private func int(_ keyPath: WritableKeyPath<TideComponent, Int?>,
                     default fallback: Int, range: ClosedRange<Int>) -> Binding<Int> {
        Binding(get: {
            min(range.upperBound, max(range.lowerBound, component[keyPath: keyPath] ?? fallback))
        }, set: { value in
            component[keyPath: keyPath] = min(range.upperBound, max(range.lowerBound, value))
        })
    }

    private var sourceBinding: Binding<TidePageSource> {
        Binding(get: { component.source ?? .all }, set: { component.source = $0 })
    }

    private var actionBinding: Binding<TideAction.Kind> {
        Binding(get: { component.action?.kind ?? .none }, set: { kind in
            if kind == .goToPage {
                component.action = .goToPage(0)
            } else {
                component.action = TideAction(kind: kind)
            }
        })
    }

    private var actionPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("动作", selection: actionBinding) {
                ForEach(actionKinds, id: \.self) { kind in
                    Text(kind.rawValue).tag(kind)
                }
            }
            .pickerStyle(.menu)
            if component.action?.kind == .goToPage, pageCount > 0 {
                Stepper("目标第 \(min(pageCount, (component.action?.page ?? 0) + 1)) 屏",
                        value: Binding(get: {
                            min(pageCount - 1, max(0, component.action?.page ?? 0))
                        }, set: { value in
                            component.action = .goToPage(min(pageCount - 1, max(0, value)))
                        }), in: 0...max(0, pageCount - 1))
            }
        }
    }

    private func cardInt(_ keyPath: WritableKeyPath<TideCardStyle, Int>,
                         range: ClosedRange<Int>) -> Binding<Int> {
        Binding(get: {
            min(range.upperBound, max(range.lowerBound,
                                      (component.card ?? TideCardStyle())[keyPath: keyPath]))
        }, set: { value in
            var style = component.card ?? TideCardStyle()
            style[keyPath: keyPath] = min(range.upperBound, max(range.lowerBound, value))
            if style.span > style.columns { style.span = style.columns }
            component.card = style
        })
    }

    private func cardDouble(_ keyPath: WritableKeyPath<TideCardStyle, Double>,
                            range: ClosedRange<Double>) -> Binding<Double> {
        Binding(get: {
            min(range.upperBound, max(range.lowerBound,
                                      (component.card ?? TideCardStyle())[keyPath: keyPath]))
        }, set: { value in
            var style = component.card ?? TideCardStyle()
            style[keyPath: keyPath] = min(range.upperBound, max(range.lowerBound, value))
            component.card = style
        })
    }

    private func quickTitle(_ index: Int) -> Binding<String> {
        Binding(get: {
            guard let actions = component.actions, actions.indices.contains(index) else { return "" }
            return actions[index].title
        }, set: { value in
            guard component.actions != nil, component.actions!.indices.contains(index) else { return }
            component.actions![index].title = value
        })
    }

    private func quickIcon(_ index: Int) -> Binding<String> {
        Binding(get: {
            guard let actions = component.actions, actions.indices.contains(index) else { return "" }
            return actions[index].icon ?? ""
        }, set: { value in
            guard component.actions != nil, component.actions!.indices.contains(index) else { return }
            component.actions![index].icon = value.isEmpty ? nil : value
        })
    }

    private func quickAction(_ index: Int) -> Binding<TideAction.Kind> {
        Binding(get: {
            guard let actions = component.actions, actions.indices.contains(index) else { return .none }
            return actions[index].action.kind
        }, set: { kind in
            guard component.actions != nil, component.actions!.indices.contains(index) else { return }
            component.actions![index].action = kind == .goToPage ? .goToPage(0) : TideAction(kind: kind)
        })
    }
}
