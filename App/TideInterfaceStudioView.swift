import NekularityKit
import SwiftUI
import UniformTypeIdentifiers

/// A JSON file wrapper for the system importer and exporter.
struct TidePageFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// The text-first interface studio. Every change is a draft first; the diff
/// shows text, semantic fields and affected interfaces before anything is
/// committed or applied.
struct TideInterfaceStudioView: View {
    @Environment(TideInterfaceStore.self) private var store
    @Environment(SourceLibrary.self) private var library: SourceLibrary?
    @Environment(\.dismiss) private var dismiss
    @State private var editing: EditingSession?
    @State private var pendingApply: TideInterfaceText?
    @State private var importing = false
    @State private var packageImporting = false
    @State private var manifestImporting = false
    @State private var manifestPreview: ManifestPreview?
    @State private var manifestSession: EditingSession?
    @State private var exporting = false
    @State private var exportDocument = TidePageFileDocument(data: Data())
    @State private var exportName = "tide-interface.json"
    @State private var status: String?
    @State private var instruction = ""
    @Environment(StandardAIProfile.self) private var ai: StandardAIProfile?
    @State private var generated: TideInterfaceText?
    @State private var generatedFor: UUID?
    @State private var generationNote: String?
    @State private var hasAIKey = false
    @State private var aiRequest = StandardAIRequest()
    private var generating: Bool { aiRequest.isRunning }

    private struct EditingSession: Identifiable {
        let id = UUID()
        let text: TideInterfaceText
        var draftRevision: TideInterfaceStore.DraftRevision? = nil
    }

    /// A manifest list plus the bytes it came from, so the preview and the
    /// import act on the same file.
    struct ManifestPreview: Identifiable {
        let id = UUID()
        let package: TideManifestPackage
        let data: Data
    }

    var body: some View {
        List {
            Section {
                LabeledContent("当前首页", value: store.appliedTitle)
                    .accessibilityIdentifier("interface.current")
                if let note = store.recoveryNote {
                    Text(note).font(.caption).foregroundStyle(.orange)
                }
                if let error = store.lastError {
                    Text(error).font(.caption).foregroundStyle(Design.danger)
                        .accessibilityIdentifier("interface.error")
                }
                if let status {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("interface.status")
                }
                HStack(spacing: 10) {
                    Button("应用《汐页》") {
                        store.applyOfficial()
                        status = store.lastError == nil ? "已应用《汐页》" : store.lastError
                    }
                    .accessibilityIdentifier("interface.applyOfficial")
                    Button("恢复原首页") {
                        store.restoreLegacyHome()
                        status = store.lastError ?? "已恢复原首页"
                    }
                    .accessibilityIdentifier("interface.restoreLegacy")
                }
                .buttonStyle(.bordered)
                if let draft = store.draft, let revision = store.draftRevision {
                    HStack(spacing: 10) {
                        Button("继续草稿") {
                            editing = EditingSession(text: draft, draftRevision: revision)
                        }
                            .accessibilityIdentifier("interface.continueDraft")
                        Button("丢弃草稿", role: .destructive) {
                            do {
                                try store.discardDraft(expecting: revision)
                                status = "已丢弃草稿"
                            } catch {
                                status = "未能丢弃草稿：\(TideInterfaceCodec.readable(error))"
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                }
                Text("草稿不会影响正在使用的界面；确认保存才生成新版本并可回退。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("当前界面")
            }

            Section {
                row(store.official, official: true)
            } header: {
                Text("官方")
            } footer: {
                Text("官方《汐页》与用户文本共用同一渲染器。复制后可编辑，原稿不会被改动。")
            }

            Section {
                if store.userTexts.isEmpty {
                    Text("还没有我的界面文本。可以复制官方《汐页》或导入文件。")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    ForEach(store.userTexts) { text in
                        row(text, official: false)
                    }
                }
            } header: {
                Text("我的界面文本")
            }

            Section("AI 生成（先预览）") {
                TextField("描述想要的界面，不要输入个人信息", text: $instruction, axis: .vertical)
                    .lineLimit(1...4)
                    .accessibilityIdentifier("interface.ai.instruction")
                if let dependency = aiDependency {
                    Text(dependency).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("interface.ai.dependency")
                }
                Button(generating ? "生成中…" : "生成预览") { generate() }
                    .disabled(generating || aiDependency != nil || instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("interface.ai.generate")
                if let generationNote {
                    Text(generationNote).font(.caption).foregroundStyle(Design.danger)
                }
                if let generated, let ai, ai.isActive, generatedFor == ai.opening {
                    Text("已生成草稿「\(generated.name)」，尚未保存或应用。")
                        .font(.caption)
                    Button("审查差异") { editing = EditingSession(text: generated) }
                        .accessibilityIdentifier("interface.ai.review")
                }
                Text("只发送协议说明、当前文本和你的描述；不发送书架、历史、Cookie、凭据或数据库。")
                    .font(.caption2).foregroundStyle(.secondary)
            }

            Section("导入与导出") {
                Button {
                    importing = true
                } label: {
                    Label("导入界面文本…", systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("interface.import")
                Button {
                    packageImporting = true
                } label: {
                    Label("导入界面包…", systemImage: "shippingbox")
                }
                .accessibilityIdentifier("interface.importPackage")
                Button {
                    if let input = store.debugManifestInput {
                        switch input {
                        case .data(let data):
                            previewManifestData(data)
                        case .invalid(let reason):
                            status = "清单导入失败：\(reason)"
                        }
                        return
                    }
                    manifestImporting = true
                } label: {
                    Label("导入清单（源/插件/扩展/主题）…", systemImage: "list.bullet.rectangle")
                }
                .accessibilityIdentifier("interface.importManifest")
                Text("文本是唯一事实来源；导入、导出、渲染和差异都使用同一份规范化文本。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if !store.history.isEmpty {
                Section("最近差异（保留 7 天）") {
                    ForEach(store.history.prefix(8)) { record in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(record.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                            Text("变更 \(record.diff.changes.count) 项 · 受影响 \(record.diff.affected.count) 个界面")
                                .font(.caption)
                        }
                    }
                }
            }
        }
        .themedPage()
        .navigationTitle("界面主题与编排")
        .task(id: ai?.opening) {
            refreshAIKey()
        }
        .onChange(of: ai?.opening) {
            aiRequest.cancel()
            instruction = ""
            generated = nil
            generationNote = nil
        }
        .onChange(of: ai?.revision) {
            refreshAIKey()
            generated = nil
            generationNote = nil
        }
        .onDisappear { aiRequest.cancel() }
        .sheet(item: $editing) { session in
            NavigationStack {
                TideInterfaceEditorView(text: session.text, draftRevision: session.draftRevision)
                    .id(session.id)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { editing = nil }
                        }
                    }
            }
        }
        .sheet(item: $pendingApply) { text in
            TideCapabilityPrompt(text: text, retry: {
                do {
                    try store.apply(text)
                    status = "已应用「\(text.name)」"
                } catch {
                    status = "应用失败，原界面保持不变：\(TideInterfaceCodec.readable(error))"
                }
            }, onDenied: { reason in
                status = reason
            })
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            importFile(result, package: false)
        }
        .fileImporter(isPresented: $packageImporting, allowedContentTypes: [.json]) { result in
            importFile(result, package: true)
        }
        .fileImporter(isPresented: $manifestImporting, allowedContentTypes: [.json]) { result in
            importManifest(result)
        }
        .sheet(item: $manifestPreview, onDismiss: {
            if let pending = manifestSession {
                manifestSession = nil
                editing = pending
            }
        }) { preview in
            TideManifestPreviewView(preview: preview) {
                do {
                    let text = try store.importManifestPackage(preview.data)
                    manifestSession = EditingSession(text: text, draftRevision: store.draftRevision)
                    status = "已导入清单草稿「\(text.name)」，尚未应用"
                } catch {
                    status = "清单导入失败：\(TideInterfaceCodec.readable(error))"
                }
            }
        }
        .fileExporter(isPresented: $exporting, document: exportDocument,
                      contentType: .json, defaultFilename: exportName) { result in
            switch result {
            case .success: status = "已导出"
            case .failure(let error): status = "导出失败：\(error.localizedDescription)"
            }
        }
    }

    private func refreshAIKey() {
        guard let ai, ai.isActive, !ai.config.model.isEmpty else { hasAIKey = false; return }
        hasAIKey = (try? ai.loadKey())?.isEmpty == false
    }

    private var aiDependency: String? {
        guard library != nil, let ai, ai.isActive else { return "需要先连接 Core；当前没有可用的生成通道。" }
        if let reason = ai.settingsError { return reason }
        guard !ai.config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "未配置模型：请先在“设置 → AI 供应商与标准接口”填写模型。"
        }
        guard hasAIKey else {
            return "未配置 API 密钥：请先在“设置 → AI 供应商与标准接口”保存密钥。"
        }
        return nil
    }

    private func generate() {
        guard let library, let ai, aiDependency == nil else {
            generationNote = aiDependency
            return
        }
        guard let key = try? ai.loadKey(), !key.isEmpty else {
            hasAIKey = false
            return
        }
        let config = ai.config
        let client = StandardAI(core: library.core)
        let base = store.active ?? store.official
        let prompt = """
        只返回一个符合 Nekularity 界面文本 v\(TideInterfaceText.currentVersion) 的 JSON 对象，不要返回解释、Markdown 或代码围栏。
        只能使用稳定界面 id、节点 id、reference、openInterface 和受控 data 字段；不得加入脚本、URL、凭据或个人信息。
        当前文本：
        \((try? TideInterfaceCodec.formatted(base)) ?? "")
        用户描述：
        \(instruction)
        """
        generated = nil
        generationNote = nil
        aiRequest.start(in: ai, operation: {
            try await client.reply(
                config: config, apiKey: key,
                messages: [StandardMessage(role: "user", content: prompt)])
        }, receive: { reply in
            do {
                generated = try Self.generatedText(reply.text)
                generatedFor = ai.opening
                generationNote = "已生成预览，尚未保存或应用"
            } catch {
                generated = nil
                generationNote = "生成结果未通过协议校验：\(TideInterfaceCodec.readable(error))"
            }
        }, failure: { failure in
            generated = nil
            generationNote = "生成失败：\(failure.localizedDescription)"
        })
    }

    private static func generatedText(_ answer: String) throws -> TideInterfaceText {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let start = trimmed.firstIndex(of: "{")
        let end = trimmed.lastIndex(of: "}")
        guard let start, let end, start <= end else {
            throw TidePageFailure("模型没有返回 JSON 对象")
        }
        let data = Data(trimmed[start...end].utf8)
        var text: TideInterfaceText
        do { text = try TideInterfaceCodec.decode(data) }
        catch { text = try TideInterfaceCodec.migrate(TidePageCodec.decode(data)) }
        if text.schemaVersion < TideInterfaceText.currentVersion {
            text = try TideInterfaceCodec.migrate(fromV2: text)
        }
        text.id = TideInterfaceCodec.newUserID()
        text.name = "AI 草稿"
        try TideInterfaceCodec.validate(text)
        return text
    }

    private func importFile(_ result: Result<URL, Error>, package: Bool) {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                if let size = values.fileSize, size > TideInterfaceText.maximumBytes {
                    throw TideInterfaceStore.importSizeFailure(package: package, alreadyRead: false)
                }
                let data = try Data(contentsOf: url)
                guard data.count <= TideInterfaceText.maximumBytes else {
                    throw TideInterfaceStore.importSizeFailure(package: package, alreadyRead: true)
                }
                if package {
                    let texts = try store.importPackage(data)
                    status = "已导入 \(texts.count) 份界面文本"
                } else {
                    let text = try store.importText(data)
                    status = "已导入「\(text.name)」"
                }
            } catch {
                status = "导入失败，原界面保持不变：\(TideInterfaceCodec.readable(error))"
            }
        case .failure(let error):
            status = "导入失败：\(error.localizedDescription)"
        }
    }

    private func importManifest(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                if let size = values.fileSize, size > TideManifestPackage.maximumBytes {
                    throw TidePageFailure("清单文件超过 \(TideManifestPackage.maximumBytes / 1024) KiB 上限，未读取")
                }
                let data = try Data(contentsOf: url)
                previewManifestData(data)
            } catch {
                status = "清单导入失败：\(TideInterfaceCodec.readable(error))"
            }
        case .failure(let error):
            status = "清单导入失败：\(error.localizedDescription)"
        }
    }

    private func previewManifestData(_ data: Data) {
        do {
            guard data.count <= TideManifestPackage.maximumBytes else {
                throw TidePageFailure("清单文件超过 \(TideManifestPackage.maximumBytes / 1024) KiB 上限，已读取但未导入")
            }
            let package = try store.readManifestPackage(data)
            manifestPreview = ManifestPreview(package: package, data: data)
        } catch {
            status = "清单导入失败：\(TideInterfaceCodec.readable(error))"
        }
    }

    private func row(_ text: TideInterfaceText, official: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(text.name).font(.headline)
                    Text("\(text.interfaces.count) 个界面 · 入口 \(text.root)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if store.active?.id == text.id {
                    Label("使用中", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(.tint)
                }
            }
            HStack(spacing: 8) {
                if official {
                    Button("复制并编辑") {
                        do {
                            let copy = try store.copy(text)
                            status = "已复制为「\(copy.name)」"
                            editing = EditingSession(text: copy)
                        } catch {
                            status = "复制失败：\(TideInterfaceCodec.readable(error))"
                        }
                    }
                    .accessibilityIdentifier("interface.copyOfficial")
                    Button("应用") {
                        store.applyOfficial()
                        status = store.lastError == nil ? "已应用《汐页》" : store.lastError
                    }
                    .accessibilityIdentifier("interface.apply.\(text.id)")
                } else {
                    Button("编辑") { editing = EditingSession(text: text) }
                        .accessibilityIdentifier("interface.edit.\(text.id)")
                    Button("应用") {
                        do {
                            try store.apply(text)
                            status = "已应用「\(text.name)」"
                        } catch let failure as TidePageFailure where failure.diagnostic?.capabilityID != nil {
                            pendingApply = text
                        } catch {
                            status = "应用失败，原界面保持不变：\(TideInterfaceCodec.readable(error))"
                        }
                    }
                    .accessibilityIdentifier("interface.apply.\(text.id)")
                    Button("复制") {
                        do {
                            let copy = try store.copy(text)
                            status = "已生成草稿「\(copy.name)」，确认保存后才会写入"
                            editing = EditingSession(text: copy)
                        } catch {
                            status = "复制失败：\(TideInterfaceCodec.readable(error))"
                        }
                    }
                }
                Button("导出") {
                    do {
                        exportDocument = TidePageFileDocument(data: try store.exportText(text))
                        exportName = TideInterfaceCodec.safeID(text.name) + ".json"
                        exporting = true
                    } catch {
                        status = "导出失败：\(TideInterfaceCodec.readable(error))"
                    }
                }
                Button("导出入口") {
                    do {
                        exportDocument = TidePageFileDocument(
                            data: try store.exportInterfaces(text, ids: [text.root]))
                        exportName = TideInterfaceCodec.safeID(text.name) + "-entry.json"
                        exporting = true
                    } catch {
                        status = "导出失败：\(TideInterfaceCodec.readable(error))"
                    }
                }
                if !official {
                    Button("删除", role: .destructive) {
                        store.remove(text)
                        status = store.lastError ?? "已删除「\(text.name)」"
                    }
                }
            }
            .font(.footnote)
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.vertical, 2)
    }
}

/// Text editing with a live preview and a mandatory diff before commit.
struct TideInterfaceEditorView: View {
    @Environment(TideInterfaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let original: TideInterfaceText
    @State private var text: TideInterfaceText
    @State private var source: String
    @State private var lastValid: TideInterfaceText
    @State private var preview: TideInterfaceText
    @State private var error: String?
    @State private var message: String?
    @State private var diff: TideInterfaceDiff
    @State private var exporting = false
    @State private var exportDocument = TidePageFileDocument(data: Data())
    @State private var exportName = "tide-interface.json"
    @State private var capabilityText: TideInterfaceText?
    @State private var draftRevision: TideInterfaceStore.DraftRevision?

    init(text: TideInterfaceText, draftRevision: TideInterfaceStore.DraftRevision? = nil) {
        original = text
        _draftRevision = State(initialValue: draftRevision)
        _text = State(initialValue: text)
        _lastValid = State(initialValue: text)
        _preview = State(initialValue: text)
        _diff = State(initialValue: TideInterfaceDiffEngine.diff(from: text, to: text))
        _source = State(initialValue: (try? TideInterfaceCodec.formatted(text)) ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                TideInterfaceRenderer(text: preview, interactive: false)
                    .frame(height: 250)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(.primary.opacity(0.1), lineWidth: 0.75)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("interface.preview")
                if let message {
                    Text(message).font(.caption).foregroundStyle(Design.danger)
                        .accessibilityIdentifier("interface.message")
                }
                TextField("界面名称", text: Binding(get: { text.name }, set: { value in
                    text.name = value
                    syncFromText()
                }))
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("interface.name")
                TideInterfaceVisualEditor(text: $text, changed: syncFromText)
                Text("规范化文本（唯一事实来源）").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $source)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 300)
                    .padding(6)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("interface.source")
                    .onChange(of: source) { _, value in parse(value) }
                if let error {
                    Text(error).font(.caption).foregroundStyle(Design.danger)
                        .accessibilityIdentifier("interface.sourceError")
                    Text("请修正上方文本，或点“由编排生成”恢复最近一次有效文本；当前输入不会自动覆盖原草稿或已应用界面。")
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text("文本有效 · 预览和差异已更新").font(.caption).foregroundStyle(.secondary)
                }
                Button("由编排生成") {
                    source = (try? TideInterfaceCodec.formatted(lastValid)) ?? ""
                    text = lastValid
                    preview = lastValid
                    error = nil
                    diff = store.diff(lastValid, base: original)
                }
                .font(.caption)
                .accessibilityLabel("由编排生成")
                diffSection
                HStack(spacing: 8) {
                    Button("存为草稿") { saveDraft() }
                        .accessibilityIdentifier("interface.saveDraft")
                    Button("取消") {
                        // Cancel only abandons this editing session; any draft
                        // that already existed before opening the editor stays intact.
                        dismiss()
                    }
                    .accessibilityIdentifier("interface.cancel")
                    Button("保存并应用") { commit() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("interface.saveApply")
                }
                .buttonStyle(.bordered)
                Button("导出当前文本") {
                    do {
                        exportDocument = TidePageFileDocument(data: try store.exportText(text))
                        exportName = TideInterfaceCodec.safeID(text.name) + ".json"
                        exporting = true
                    } catch {
                        message = "导出失败：\(TideInterfaceCodec.readable(error))"
                    }
                }
                .font(.caption)
            }
            .padding(16)
        }
        .navigationTitle("编辑界面文本")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $capabilityText) { pending in
            TideCapabilityPrompt(text: pending, retry: {
                commit()
            }, onDenied: { reason in
                message = reason
            })
        }
        .fileExporter(isPresented: $exporting, document: exportDocument,
                      contentType: .json, defaultFilename: exportName) { result in
            switch result {
            case .success: message = "已导出"
            case .failure(let failure): message = "导出失败：\(failure.localizedDescription)"
            }
        }
    }

    private var diffSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("差异对比").font(.headline).accessibilityIdentifier("interface.diff")
            if diff.text.isEmpty && diff.changes.isEmpty {
                Text("没有差异").font(.caption).foregroundStyle(.secondary)
            } else {
                if !diff.text.isEmpty {
                    Text(diff.text)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                }
                ForEach(diff.changes.prefix(20)) { change in
                    Text("\(change.layer == "look" ? "次层" : "主层") · \(change.interfaceID)/\(change.nodeID) · \(change.field)：\(change.before ?? "∅") → \(change.after ?? "∅")")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Text("受影响界面：" + (diff.affected.isEmpty ? "无" : diff.affected.joined(separator: "、")))
                .font(.caption)
                .accessibilityIdentifier("interface.affected")
        }
    }

    private func parse(_ value: String) {
        do {
            let parsed = try TideInterfaceCodec.decode(Data(value.utf8))
            text = parsed
            lastValid = parsed
            preview = parsed
            error = nil
            diff = store.diff(parsed, base: original)
        } catch let failure {
            error = TideInterfaceCodec.readable(failure)
        }
    }

    private func syncFromText() {
        do {
            try TideInterfaceCodec.validate(text)
            lastValid = text
            preview = text
            error = nil
            source = try TideInterfaceCodec.formatted(text)
            diff = store.diff(text, base: original)
        } catch let failure {
            error = TideInterfaceCodec.readable(failure)
        }
    }

    private func saveDraft() {
        guard error == nil else {
            message = "当前文本未通过校验，未保存草稿（原草稿与正在使用的界面均未改变）。请修正文本或点“由编排生成”恢复。"
            return
        }
        do {
            draftRevision = try store.saveDraft(text, expecting: draftRevision)
            message = "已存为草稿，正在使用的界面未改变"
        } catch {
            message = "草稿未保存：\(TideInterfaceCodec.readable(error))"
        }
    }

    private func commit() {
        guard error == nil else {
            message = "当前文本未通过校验，未应用（原草稿与正在使用的界面均未改变）。请修正文本或点“由编排生成”恢复。"
            return
        }
        do {
            let applied = try store.commit(text, expectingDraft: draftRevision)
            draftRevision = nil
            message = "已保存并应用「\(applied.name)」"
            diff = store.diff(applied, base: original)
        } catch let failure as TidePageFailure where failure.diagnostic?.capabilityID != nil {
            capabilityText = text
        } catch {
            message = "未应用：\(TideInterfaceCodec.readable(error))"
        }
    }
}
