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
#if DEBUG && targetEnvironment(simulator)
        .modifier(SourceFixtureCheck.Status(library: library, busy: showAdd || updatingAll))
#endif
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

/// Add from 1–3 index addresses or a script URL.
private struct AddSourceView: View {
    @Environment(SourceLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    // One address per track, remembered separately: editing the extended list
    // leaves the main one as typed. The published addresses only fill a first run.
    @AppStorage("lastIndexURL") private var mainAddress = OfficialIndex.main
    @AppStorage("lastExtendedIndexURL") private var extendedAddress = OfficialIndex.extended
    @AppStorage("lastModAddress") private var modAddress = OfficialIndex.mods
    // A video list is a different document from a comic index, so it gets its own
    // address instead of a track of theirs.
    @AppStorage("lastVideoIndexURL") private var videoAddress = OfficialIndex.video
    @State private var scriptText = ""
    @State private var page: SourceLibrary.SubscriptionPage?
    /// A comic and a video can share a key. Checking one must not opt into the other.
    @State private var selection: Set<SubscriptionListing.Row> = []
    @State private var subscriptionTask: Task<Void, Never>?
    /// "index", a source key while it installs, or "script".
    @State private var busy: String?
    /// "3/12" while a batch runs, so a slow list is not a frozen screen.
    @State private var progress: String?
    @State private var error: String?

    private var feeds: [SubscriptionFeed] {
        [SubscriptionFeed(lane: .main, address: mainAddress),
         SubscriptionFeed(lane: .extended, address: extendedAddress),
         SubscriptionFeed(lane: .mod, address: modAddress),
         SubscriptionFeed(lane: .main, address: videoAddress, kind: .video)]
    }

    private var filledFeeds: [SubscriptionFeed] { feeds.filter { !$0.isEmpty } }

    /// At least one filled address is an http(s) URL, so reading it can work.
    private var hasFetchableAddress: Bool { filledFeeds.contains(where: { $0.url != nil }) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    addressField("主订阅", text: $mainAddress, id: "sources.mainURL")
                    addressField("扩展", text: $extendedAddress, id: "sources.extendedURL")
                    addressField("MOD", text: $modAddress, id: "sources.modURL")
                    addressField("视频（vcvideo）", text: $videoAddress, id: "sources.videoURL")
                    Button("读取订阅", action: load)
                        .disabled(busy != nil || !hasFetchableAddress)
                        .accessibilityIdentifier("sources.loadIndex")
                } header: { Text("订阅地址") } footer: {
                    Text("可填 1–3 份漫画订阅（主订阅、扩展、MOD）和一份视频订阅。同一个源出现在多份里以主订阅为准；MOD 是第三方维护版，默认不勾选。视频源装好后只出现在视频源列表，不混进漫画源。")
                }

                if let listing = page?.listing, !listing.isEmpty {
                    ForEach(listing.groups) { group in
                        Section(group.title) {
                            ForEach(group.rows) { row in
                                SubscriptionRow(row: row, selected: selection.contains(row), busy: busy == row.key,
                                                 onSelect: { on in select(row, on) },
                                                 onInstall: { install([row]) })
                            }
                        }
                    }
                    if !selection.isEmpty {
                        Section {
                            Button(installTitle) { install(listing.rows.filter { selection.contains($0) }) }
                            .disabled(busy != nil)
                            .accessibilityIdentifier("sources.installSelected")
                        }
                    }
                    if !listing.problems.isEmpty {
                        Section {
                            ForEach(listing.problems) { problem in
                                Text(problem.message).font(.footnote)
                                    .accessibilityIdentifier("sources.indexProblem")
                            }
                        } header: { Text("已跳过") } footer: {
                            Text("一份地址读不通不影响其余；上面列出的源仍可安装。")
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
            .disabled(busy != nil)
            .overlay {
                if busy != nil {
                    HStack(spacing: 8) {
                        ProgressView()
                        if let progress { Text(progress).font(.footnote) }
                    }
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .onChange(of: filledFeeds) { invalidatePage() }
            .onChange(of: ObjectIdentifier(library)) { invalidatePage() }
            .onDisappear { invalidatePage() }
            .alert("操作失败", isPresented: .constant(error != nil), presenting: error) { _ in
                Button("好") { error = nil }
            } message: { Text($0) }
        }
    }

    /// A batch in progress says where it is; otherwise it says how many are checked.
    private var installTitle: String {
        if let progress { return "正在安装 \(progress)" }
        return "安装所选（\(selection.count)）"
    }

    private func addressField(_ title: String, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField("https://…/index.json", text: text)
                .accessibilityIdentifier(id)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }

    private func invalidatePage() {
        subscriptionTask?.cancel()
        page = nil
        selection.removeAll()
        error = nil
    }

    private func load() {
        let inputs = filledFeeds
        guard busy == nil, !inputs.isEmpty else { return }
        let target = library
        invalidatePage()
        busy = "index"
        subscriptionTask = Task {
            defer { busy = nil; subscriptionTask = nil }
            do {
                let result = try await target.subscriptionPage(inputs)
                guard !Task.isCancelled, target === library, inputs == filledFeeds else { return }
                page = result
                selection = Set(result.listing.rows.filter(\.isPreselected))
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private func select(_ row: SubscriptionListing.Row, _ on: Bool) {
        guard row.allowsPreselection else { return }
        if on { selection.insert(row) } else { selection.remove(row) }
    }

    private func install(_ rows: [SubscriptionListing.Row]) {
        guard busy == nil, let first = rows.first, let original = page else { return }
        let inputs = filledFeeds
        guard library.owns(original, for: inputs) else { invalidatePage(); return }
        busy = first.key
        progress = rows.count > 1 ? "0/\(rows.count)" : nil
        let target = library
        subscriptionTask = Task {
            defer { busy = nil; progress = nil; subscriptionTask = nil }
            var failures: [String] = []
            await target.installSubscriptions(rows) { done, failure in
                if let failure { failures.append("\(rows[done - 1].name)：\(failure)") }
                if done < rows.count { busy = rows[done].key }
                if rows.count > 1 { progress = "\(done)/\(rows.count)" }
            }
            guard !Task.isCancelled, target === library, inputs == filledFeeds else { return }
            do {
                let updated = try await target.subscriptionPage(inputs, reusing: original)
                guard !Task.isCancelled, target === library, inputs == filledFeeds else { return }
                page = updated
                // Keep checked failures retryable, including an explicitly selected MOD.
                selection.formIntersection(updated.listing.rows.filter(\.allowsPreselection))
            } catch is CancellationError {
                if !Task.isCancelled { invalidatePage() }
                return
            } catch {
                guard !Task.isCancelled, target === library, inputs == filledFeeds else { return }
                page = nil
                selection.removeAll()
                failures.append(error.localizedDescription)
            }
            if !failures.isEmpty { error = failures.joined(separator: "\n") }
        }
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

/// One entry of a loaded subscription: a checkbox when the reader may opt in,
/// a manual button when the entry is self-hosted, and its state otherwise.
private struct SubscriptionRow: View {
    let row: SubscriptionListing.Row
    let selected: Bool
    let busy: Bool
    let onSelect: (Bool) -> Void
    let onInstall: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.name).font(.headline)
                    if row.selfHosted { tag("自托管") }
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if busy {
                ProgressView()
            } else {
                switch row.status {
                case "installed":
                    Text("已安装").font(.caption).foregroundStyle(.secondary)
                case "other":
                    Text("已从其他订阅安装").font(.caption).foregroundStyle(.secondary)
                case "too-new":
                    Text("需要更新 App").font(.caption).foregroundStyle(.orange)
                case "conflict":
                    Text("同名源已按其他类型安装").font(.caption).foregroundStyle(.orange)
                default:
                    if row.status == "new", row.pluginType.isEmpty {
                        Text("本版装不了这个类型").font(.caption).foregroundStyle(.secondary)
                    } else if row.allowsPreselection {
                        Toggle(row.name, isOn: Binding(get: { selected }, set: onSelect))
                            .labelsHidden()
                            .accessibilityIdentifier("sources.pick.\(row.key)")
                    } else if row.isInstallable {
                        // Self-hosted: the address in a list is an example
                        // instance, so only a reader who knows their own adds it.
                        Button("手动安装", action: onInstall)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("sources.manual.\(row.key)")
                    }
                }
            }
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
    }

    private var detail: String {
        var parts = ["v\(row.version)"]
        if let v = row.installedVersion, v != row.version { parts[0] = "v\(v) → v\(row.version)" }
        // A video index asks for a Core version, which is news; a comic's floor is
        // already enforced by Core and every row would carry one.
        if row.kind == .video, let minimum = row.minAppVersion, !minimum.isEmpty {
            parts.append("需要 Core \(minimum)")
        }
        if row.selfHosted { parts.append("自托管实例，需手动添加") }
        if let d = row.description, !d.isEmpty { parts.append(d) }
        return parts.joined(separator: " · ")
    }
}
