import NekularityKit
import SwiftUI
import UniformTypeIdentifiers

/// A JSON file wrapper for `fileExporter` / `fileImporter`.
struct TidePageFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Lists installed pages, copies the official 《汐页》 into an editable user
/// page, imports/exports files and offers one-click recovery. The released
/// home remains the default until a page is applied here.
struct TidePageStudioView: View {
    @Environment(TidePageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editing: EditingSession?
    @State private var importing = false
    @State private var exporting = false
    @State private var exportDocument = TidePageFileDocument(data: Data())
    @State private var exportName = "tide-page.json"
    @State private var status: String?

    private struct EditingSession: Identifiable {
        let id = UUID()
        let document: TidePageDocument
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
                        store.resetToOfficial()
                        status = store.lastError == nil ? "已应用《汐页》" : store.lastError
                    }
                    .accessibilityIdentifier("interface.applyOfficial")
                    Button("恢复原首页") {
                        store.restoreLegacyHome()
                        status = "已恢复原首页"
                    }
                    .accessibilityIdentifier("interface.restoreLegacy")
                }
                .buttonStyle(.bordered)
                Text("未应用自定义界面时，首页保持原来的模块看板。恢复原首页不会删除你的界面文件。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("当前界面")
            }

            Section {
                row(store.official, official: true)
            } header: {
                Text("官方")
            } footer: {
                Text("官方《汐页》和用户界面走同一套 SwiftUI 渲染器。复制后即可编排，原稿不会被改动。")
            }

            Section {
                if store.userDocuments.isEmpty {
                    Text("还没有我的界面。可以从官方《汐页》复制一份，或导入 JSON 文件。")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    ForEach(store.userDocuments) { document in
                        row(document, official: false)
                    }
                }
            } header: {
                Text("我的界面")
            }

            Section {
                Button {
                    importing = true
                } label: {
                    Label("导入界面文件…", systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("interface.import")
            } footer: {
                Text("导入前会按协议和大小校验；失败时当前界面和已安装文件都保持不变。单个文件最大 256 KB。")
            }
        }
        .themedPage()
        .navigationTitle("界面主题与编排")
        .sheet(item: $editing) { session in
            NavigationStack {
                TidePageEditorView(template: session.document)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { editing = nil }
                        }
                    }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let document = try store.importDocument(data)
                    status = "已导入「\(document.name)」，可在“我的界面”里编辑或应用"
                } catch {
                    status = "导入失败，原界面保持不变：\(TidePageCodec.readable(error))"
                }
            case .failure(let error):
                status = "导入失败：\(error.localizedDescription)"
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

    private func row(_ document: TidePageDocument, official: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(document.name).font(.headline)
                    Text(official ? "官方 · \(document.pages.count) 屏" : "\(document.author ?? "我的") · \(document.pages.count) 屏")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if store.applied?.id == document.id {
                    Label("使用中", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tint)
                }
            }
            HStack(spacing: 8) {
                if official {
                    Button("复制并编辑") {
                        do {
                            let copy = try store.copy(document)
                            status = "已复制为「\(copy.name)」"
                            editing = EditingSession(document: copy)
                        } catch {
                            status = "复制失败：\(TidePageCodec.readable(error))"
                        }
                    }
                    .accessibilityIdentifier("interface.copyOfficial")
                    Button("应用") {
                        store.resetToOfficial()
                        status = store.lastError == nil ? "已应用《汐页》" : store.lastError
                    }
                    .accessibilityIdentifier("interface.apply.\(document.id)")
                } else {
                    Button("编辑") {
                        editing = EditingSession(document: document)
                    }
                    .accessibilityIdentifier("interface.edit.\(document.id)")
                    Button("应用") {
                        do {
                            try store.applyUser(document)
                            status = "已应用「\(document.name)」"
                        } catch {
                            status = "应用失败，原界面保持不变：\(TidePageCodec.readable(error))"
                        }
                    }
                    .accessibilityIdentifier("interface.apply.\(document.id)")
                    Button("复制") {
                        do {
                            let copy = try store.copy(document)
                            status = "已复制为「\(copy.name)」"
                        } catch {
                            status = "复制失败：\(TidePageCodec.readable(error))"
                        }
                    }
                }
                Button("导出") {
                    do {
                        exportDocument = TidePageFileDocument(data: try store.export(document))
                        exportName = TidePageCodec.safeID(document.name) + ".json"
                        exporting = true
                    } catch {
                        status = "导出失败：\(TidePageCodec.readable(error))"
                    }
                }
                if !official {
                    Button("删除", role: .destructive) {
                        store.remove(document)
                        status = "已删除「\(document.name)」"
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
