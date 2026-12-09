import NekularityKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Installed sources, install from URL or index, and source details.
struct SourcesView: View {
    let magpie: MagpieAccounts
    /// Presented from Settings, so it needs a way to close.
    var showsClose = false
    @Environment(\.dismiss) private var dismiss
    @Environment(SourceLibrary.self) private var library
    @Environment(ShelfStore.self) private var shelf
    @State private var showAdd = false
    /// One notice at a time: a view shows one alert, so failures share it.
    @State private var notice: Notice?
    @State private var showBackup = false
    @State private var showLogs = false
    @State private var showAI = false
    @State private var updatingAll = false
    /// Which source the batch update is on, so a slow batch is not a frozen button.
    @State private var updateStep: (done: Int, total: Int, name: String)?
    /// The last batch result, shown above the list until dismissed.
    @State private var lastUpdate: String?

    /// Sorted here rather than inside the `ForEach`: written as one expression the
    /// row builder was more than the type checker would take in reasonable time.
    private var restoreFailures: [(key: String, value: String)] {
        library.restoreFailures.sorted { $0.key < $1.key }
    }

    var body: some View {
        List {
            // The batch result is shown where the sources are, not in an alert. A
            // report about a list belongs next to the list: it survives a dismiss,
            // it can be read twice, and it does not depend on the alert layer.
            if let updateStep, updateStep.total > 0 {
                Section("正在更新") {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: Double(updateStep.done), total: Double(updateStep.total))
                        Text(updateStep.name.isEmpty
                             ? "完成更新"
                             : "\(updateStep.done)/\(updateStep.total) · \(updateStep.name)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("sources.updateProgress")
                }
            }
            if let lastUpdate {
                Section("更新结果") {
                    Text(lastUpdate)
                        .font(.footnote)
                        .accessibilityIdentifier("sources.updateSummary")
                    Button("关闭") { self.lastUpdate = nil }
                }
            }
            if !library.restoreFailures.isEmpty {
                Section {
                    ForEach(restoreFailures, id: \.key) { failure in
                        VStack(alignment: .leading) {
                            Text(failure.key).font(.headline)
                            Text(failure.value).font(.footnote).foregroundStyle(Color.secondary)
                        }
                    }
                    // A failed restore is not a reason to reinstall everything by
                    // hand: the fix is almost always one source's script, and the
                    // add sheet is where that goes.
                    Button {
                        showAdd = true
                    } label: {
                        Label("重新添加这些源", systemImage: "plus.circle")
                    }
                    .accessibilityIdentifier("sources.restoreFix")
                } header: {
                    Text("未能恢复")
                } footer: {
                    Text("这几次源恢复没有成功,它们的书架记录还在。重新装回同一个源的脚本后,记录会接上。")
                }
            }
            Section {
                ForEach(library.comicSources) { source in
                    NavigationLink {
                        SourceDetailView(source: source)
                    } label: {
                        SourceRow(source: source)
                    }
                        // A stable handle for the interface tests: a label is
                        // localized and a source renames itself.
                        .accessibilityIdentifier("source.\(source.key)")
                }
                .onDelete { offsets in
                    let keys = offsets.map { library.comicSources[$0].key }
                    Task {
                        for k in keys {
                            do { try await library.remove(k) } catch {
                                notice = Notice(title: "删除失败", text: error.localizedDescription)
                            }
                        }
                    }
                }
                if library.comicSources.isEmpty {
                    StatePanel(state: .empty, title: "还没有漫画源",
                               message: "从一个订阅地址或源链接开始。装好之后,搜索、书架和下载都从它取内容。",
                               actions: .one("添加漫画源") { showAdd = true },
                               identifier: "sources.empty")
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            } header: {
                Text("漫画源 · \(library.comicSources.count)")
            }
        }
        .themedPage()
        .navigationTitle("漫画源")
        .toolbar {
            if showsClose {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { showAdd = true } label: { Label("添加", systemImage: "plus") }
                    .accessibilityIdentifier("sources.add")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await updateAll() }
                } label: {
                    Label(updatingAll ? "正在更新…" : "更新全部源", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(updatingAll)
                .accessibilityIdentifier("sources.updateAll")
            }
            ToolbarItem(placement: .secondaryAction) {
                Menu {
                    // Import and export moved to their own page: a menu cannot
                    // show what a backup holds before writing it, progress while
                    // it writes, or the sources it could not install.
                    Button { showBackup = true } label: {
                        Label("备份与恢复", systemImage: "externaldrive.badge.timemachine")
                    }
                    Button { showLogs = true } label: {
                        Label("源日志", systemImage: "text.alignleft")
                    }
                    Divider()
                    Button { showAI = true } label: {
                        Label("AI 供应商", systemImage: "sparkles")
                    }
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
                .accessibilityIdentifier("sources.menu")
            }
        }
        .sheet(isPresented: $showAdd) { AddSourceView() }
        .sheet(isPresented: $showBackup) { NavigationStack { BackupView() } }
        .sheet(isPresented: $showLogs) { SourceLogView() }
        .sheet(isPresented: $showAI) {
            MagpieProvidersView(accounts: magpie, showsClose: true)
        }
        .alert(notice?.title ?? "", isPresented: Binding(
            get: { notice != nil },
            set: { if !$0 { notice = nil } }
        ), presenting: notice) { _ in
            Button("好") { notice = nil }
        } message: { Text($0.text) }
        .refreshable { await library.refresh() }
    }

    /// Runs the batch update and says what happened.
    ///
    /// The result used to be discarded: the sources updated and the screen showed
    /// nothing, which reads exactly like a button that does not work. The sentence
    /// itself lives in the kit, where it is tested.
    private func updateAll() async {
        guard !updatingAll else { return }
        updatingAll = true
        updateStep = (0, 0, "")
        defer {
            updatingAll = false
            updateStep = nil
        }
        let results = await library.updateAll { done, total, name in
            updateStep = (done + 1, total, name)
        }
        lastUpdate = SourceLibrary.SourceUpdate.summary(results)
    }
}

/// One exported archive, so the share sheet can write it wherever the user says.
/// The file is written to the temporary directory: an export is a document, not
/// something this app keeps.
struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// A share sheet for one file. SwiftUI's ShareLink needs a value known when the
/// view is built; here the file is made in response to a tap, so the controller
/// is presented directly.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// A message shown in the single alert this screen owns.
private struct Notice: Identifiable {
    let id = UUID()
    let title: String
    let text: String
}

private struct SourceRow: View {
    let source: PluginRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(source.name).font(.headline)
                if !source.enabled { Text("已停用").font(.caption).foregroundStyle(.secondary) }
            }
            Text("\(source.key) · v\(source.version)").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct SourceDetailView: View {
    let source: PluginRecord
    @Environment(SourceLibrary.self) private var library
    @State private var error: String?
    @State private var busy = false

    /// The live record, which changes after enabling or updating.
    private var current: PluginRecord { library.sources.first { $0.key == source.key } ?? source }

    var body: some View {
        Form {
            Section {
                LabeledContent("名称", value: current.name)
                LabeledContent("Key", value: current.key)
                LabeledContent("版本", value: current.version)
                LabeledContent("作者", value: authors)
                if let home = current.attribution?.homepage, let url = URL(string: home) {
                    Link(destination: url) { LabeledContent("主页", value: home) }
                } else {
                    LabeledContent("主页", value: "未提供")
                }
                if let origin = current.origin, !origin.isEmpty { LabeledContent("来源", value: origin).lineLimit(2) }
            }
            if let warnings = current.warnings, !warnings.isEmpty {
                Section("提示") { ForEach(warnings, id: \.self) { Text($0).font(.footnote) } }
            }
            Section {
                NavigationLink {
                    SourceSettingsView(source: current)
                } label: {
                    Label("设置", systemImage: "slider.horizontal.3")
                }
                .accessibilityIdentifier("source.settings")
                NavigationLink {
                    SourceFavoritesView(source: current)
                } label: {
                    Label("源收藏", systemImage: "heart")
                }
                .accessibilityIdentifier("source.favorites")
                Toggle("启用", isOn: Binding(get: { current.enabled }, set: { on in
                    Task { await run { try await library.setEnabled(current.key, on) } }
                }))
                if let origin = current.origin, let url = URL(string: origin), url.scheme?.hasPrefix("http") == true {
                    Button("从来源更新") {
                        Task { await run { try await library.install(from: url, indexURL: current.indexUrl.flatMap(URL.init(string:))) } }
                    }
                }
            }
        }
        .themedPage()
        .navigationTitle(current.name)
        .disabled(busy)
        .alert("操作失败", isPresented: .constant(error != nil), presenting: error) { _ in
            Button("好") { error = nil }
        } message: { Text($0) }
    }

    private var authors: String {
        let names = (current.attribution?.authors ?? []).map(\.name).filter { !$0.isEmpty }
        return names.isEmpty ? "未提供" : names.joined(separator: "、")
    }

    private func run(_ body: () async throws -> some Any) async {
        busy = true
        defer { busy = false }
        do { _ = try await body() } catch { self.error = error.localizedDescription }
    }
}

/// Add from an index (index.json) or a script URL.
private struct AddSourceView: View {
    @Environment(SourceLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    // The project's own index until the reader picks another; a value they
    // typed before is kept, so this only fills an empty first run.
    @AppStorage("lastIndexURL") private var indexText = OfficialIndex.comic
    @State private var scriptText = ""
    @State private var index: ComicIndex?
    @State private var indexURL: URL?
    @State private var busy: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://…/index.json", text: $indexText)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("读取订阅") { Task { await loadIndex() } }.disabled(URL(string: indexText)?.host() == nil)
                } header: { Text("订阅") } footer: { Text("兼容 Venera 的 index.json。") }

                if let index, let indexURL {
                    Section("订阅中的源") {
                        ForEach(index.rows) { row in
                            IndexEntryRow(row: row, busy: busy == row.key) {
                                Task { await install(row.entry, from: indexURL) }
                            }
                        }
                    }
                    if let problems = index.problems, !problems.isEmpty {
                        Section("已跳过") {
                            ForEach(problems, id: \.index) { p in
                                Text("第 \(p.index + 1) 项\(p.key.map { "(\($0))" } ?? ""):\(p.reason)").font(.footnote)
                            }
                        }
                    }
                }

                Section("脚本链接") {
                    TextField("https://…/source.js", text: $scriptText)
                        .accessibilityIdentifier("sources.scriptURL")
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("安装") { Task { await installScript() } }
                        .disabled(URL(string: scriptText)?.host() == nil)
                        .accessibilityIdentifier("sources.installScript")
                }
            }
            .themedPage()
            .navigationTitle("添加漫画源").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .disabled(busy == "index" || busy == "script")
            .overlay { if busy == "index" || busy == "script" { ProgressView() } }
            .alert("操作失败", isPresented: .constant(error != nil), presenting: error) { _ in
                Button("好") { error = nil }
            } message: { Text($0) }
        }
    }

    private func loadIndex() async {
        guard let url = URL(string: indexText.trimmingCharacters(in: .whitespaces)) else { return }
        busy = "index"
        defer { busy = nil }
        do {
            index = try await library.loadIndex(url)
            indexURL = url
        } catch { self.error = error.localizedDescription }
    }

    private func install(_ entry: IndexEntry, from url: URL) async {
        busy = entry.key
        defer { busy = nil }
        do {
            try await library.install(entry: entry, indexURL: url)
            index = try await library.loadIndex(url) // refresh statuses
        } catch { self.error = error.localizedDescription }
    }

    private func installScript() async {
        guard let url = URL(string: scriptText.trimmingCharacters(in: .whitespaces)) else { return }
        busy = "script"
        defer { busy = nil }
        let started = Date()
        do {
            let record = try await library.install(from: url)
            SourceProbe.log("step=install source=\(record.key) version=\(record.version) ms=\(SourceProbe.since(started))")
            scriptText = ""
            // Leave the sheet. Staying open meant the list underneath — and every
            // control in it — was covered by a panel the user had finished with,
            // which is what a batch update tapped "into nothing" looked like.
            dismiss()
        } catch {
            SourceProbe.failed("install", source: url.lastPathComponent, error: error)
            self.error = error.localizedDescription
        }
    }
}

private struct IndexEntryRow: View {
    let row: ComicIndex.Row
    let busy: Bool
    let action: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if busy {
                ProgressView()
            } else {
                switch row.status {
                case "new": Button("安装", action: action).buttonStyle(.borderedProminent)
                case "update": Button("更新", action: action).buttonStyle(.bordered)
                case "installed": Text("已安装").font(.caption).foregroundStyle(.secondary)
                case "other": Text("已从其他订阅安装").font(.caption).foregroundStyle(.secondary)
                case "too-new": Text("需要更新 App").font(.caption).foregroundStyle(.orange)
                default: EmptyView()
                }
            }
        }
    }

    private var detail: String {
        var parts = ["v\(row.version)"]
        if let v = row.installedVersion, v != row.version { parts[0] = "v\(v) → v\(row.version)" }
        if let d = row.description, !d.isEmpty { parts.append(d) }
        return parts.joined(separator: " · ")
    }
}
