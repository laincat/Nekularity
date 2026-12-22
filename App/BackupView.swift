import NekularityKit
import SwiftUI
import UniformTypeIdentifiers

/// Exporting this device's sources and reading data, and restoring an official
/// `.venera` archive.
///
/// The import used to be one menu action: pick a file, wait with no sign of
/// life, then read a sentence. This page does the three things that action
/// could not: say what the file holds before anything is written, show the step
/// that is running while it runs, and keep the sources that failed on screen
/// with a way to retry them.
struct BackupView: View {
    @Environment(SourceLibrary.self) private var library
    @Environment(ShelfStore.self) private var shelf
    @Environment(SearchHistoryStore.self) private var searches

    /// What the picked archive would write, counted before the write.
    struct PlanPreview: Equatable {
        var sourcesToInstall = 0
        var sourcesAlreadyHere = 0
        var history = 0
        var favourites = 0
        var folders = 0
        var keptPages = 0
        var picturesSkipped = 0
        var searches = 0
        var pendingRows = 0
        var cookies = 0
    }

    /// What a finished import did, in the same terms.
    struct Outcome {
        var result: BackupImporter.Result
        var stage = ""
    }

    private enum Phase: Equatable {
        case idle
        case planning
        case planned
        case applying
        case done
        case failed(String)
    }

    @State private var phase: Phase = .idle
    @State private var plan: BackupPlan?
    @State private var preview = PlanPreview()
    @State private var outcome: Outcome?
    @State private var stage = ""
    @State private var restoreCookies = false
    @State private var pickingImport = false
    @State private var exported: ExportFile?
    @State private var exportedNote: String?
    @State private var notice: String?
    @State private var fileName = ""

    private var shelfCounts: (history: Int, favourites: Int, pictures: Int) { shelf.counts }

    var body: some View {
        List {
            exportSection
            importSection
            if phase == .planned || phase == .applying { planSection }
            if let outcome { resultSection(outcome) }
        }
        .themedPage()
        .navigationTitle("备份与恢复")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $pickingImport, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): Task { await plan(url) }
            case .failure(let failure): phase = .failed(failure.localizedDescription)
            }
        }
        .sheet(item: $exported) { file in
            ShareSheet(url: file.url)
        }
        .alert(notice ?? "", isPresented: Binding(
            get: { notice != nil },
            set: { if !$0 { notice = nil } }
        )) {
            Button("好") { notice = nil }
        }
    }

    // MARK: - Export

    private var exportSection: some View {
        Section {
            LabeledContent("源", value: "\(library.sources.count) 个")
            LabeledContent("阅读历史", value: "\(shelfCounts.history) 条")
            LabeledContent("收藏", value: "\(shelfCounts.favourites) 部")
            LabeledContent("最近搜索", value: "\(searches.queries.count) 条")
            Button {
                Task { await export() }
            } label: {
                Label("导出 .venera 备份", systemImage: "square.and.arrow.up")
            }
            .disabled(phase == .applying)
            .accessibilityIdentifier("backup.export")
            if let exportedNote {
                Text(exportedNote).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("backup.exportNote")
            }
        } header: {
            Text("导出")
        } footer: {
            Text("备份带走源、阅读历史和收藏,不包含登录状态:它是这台设备的凭据,不应该躺在一个可以寄出去的文件夹里。")
        }
    }

    // MARK: - Import

    private var importSection: some View {
        Section {
            Toggle("同时恢复登录状态", isOn: $restoreCookies)
                .disabled(phase == .applying || phase == .planning)
                .accessibilityIdentifier("backup.cookies")
            Button {
                pickingImport = true
            } label: {
                Label(fileName.isEmpty ? "选择 .venera 备份" : "重新选择备份", systemImage: "square.and.arrow.down")
            }
            .disabled(phase == .applying || phase == .planning)
            .accessibilityIdentifier("backup.pick")

            switch phase {
            case .planning:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在读取备份…")
                }
                .accessibilityIdentifier("backup.planning")
            case .applying:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(stage.isEmpty ? "正在导入…" : stage)
                            .font(.footnote)
                            .lineLimit(2)
                    }
                    // The archive can take minutes on a slow phone; saying so
                    // is the difference between "working" and "stuck".
                    Text("导入期间可以切到别的页面,回来仍会显示结果。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("backup.applying")
            case .failed(let message):
                Label {
                    Text(message).font(.footnote).textSelection(.enabled)
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Design.danger)
                }
                .accessibilityIdentifier("backup.failed")
            case .idle, .planned, .done:
                EmptyView()
            }
        } header: {
            Text("导入")
        } footer: {
            Text("导入只补上新条目:这台设备上更新的阅读位置和已有收藏不会被旧备份覆盖。")
        }
    }

    // MARK: - Preview

    private var planSection: some View {
        Section {
            if !fileName.isEmpty {
                LabeledContent("文件", value: fileName)
            }
            LabeledContent("要安装的源", value: "\(preview.sourcesToInstall) 个")
            if preview.sourcesAlreadyHere > 0 {
                LabeledContent("已在设备上的源", value: "\(preview.sourcesAlreadyHere) 个")
            }
            LabeledContent("阅读历史", value: "\(preview.history) 条")
            LabeledContent("收藏", value: "\(preview.favourites) 部")
            if preview.folders > 0 {
                LabeledContent("收藏夹", value: "\(preview.folders) 个")
            }
            if preview.keptPages > 0 {
                LabeledContent("收藏的页面", value: "\(preview.keptPages) 页")
            }
            if preview.searches > 0 {
                LabeledContent("搜索记录", value: "\(preview.searches) 条")
            }
            if restoreCookies, preview.cookies > 0 {
                LabeledContent("登录状态", value: "\(preview.cookies) 条")
            }
            if preview.pendingRows > 0 {
                Label {
                    Text("还有 \(preview.pendingRows) 条记录需要一个备份里没有的源。")
                        .font(.footnote)
                } icon: {
                    Image(systemName: "shippingbox").foregroundStyle(.secondary)
                }
            }
            if preview.picturesSkipped > 0 {
                Text("有 \(preview.picturesSkipped) 部图片收藏无法定位到页面,将被跳过。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button {
                Task { await apply() }
            } label: {
                Label("导入这些内容", systemImage: "tray.and.arrow.down.fill")
            }
            .disabled(phase == .applying)
            .accessibilityIdentifier("backup.apply")
            Button("取消", role: .cancel) {
                plan = nil
                phase = .idle
                fileName = ""
            }
            .disabled(phase == .applying)
        } header: {
            Text("这份备份里有")
        } footer: {
            Text(restoreCookies ? "登录状态会写进对应源的独立分区。" : "没有勾选登录状态,导入后需要在源设置里重新登录。")
        }
    }

    // MARK: - Result

    private func resultSection(_ restored: Outcome) -> some View {
        Section {
            LabeledContent("安装的源", value: "\(restored.result.sourcesInstalled) 个")
            LabeledContent("阅读历史", value: "\(restored.result.historyAdded) 条")
            LabeledContent("收藏", value: "\(restored.result.favouritesAdded) 部")
            if restored.result.foldersCreated > 0 {
                LabeledContent("新建收藏夹", value: "\(restored.result.foldersCreated) 个")
            }
            if restored.result.searchesAdded > 0 {
                LabeledContent("搜索记录", value: "\(restored.result.searchesAdded) 条")
            }
            if restored.result.pagesAdded > 0 {
                LabeledContent("收藏的页面", value: "\(restored.result.pagesAdded) 页")
            }
            if restored.result.pagesAlreadyKept > 0 {
                LabeledContent("已经有的页面", value: "\(restored.result.pagesAlreadyKept) 页")
            }
            if restored.result.valuesRestored > 0 {
                LabeledContent("源数据", value: "\(restored.result.valuesRestored) 项")
            }
            if restored.result.cookiesAdded > 0 {
                LabeledContent("登录状态", value: "\(restored.result.cookiesAdded) 条")
                if restored.result.sessionCookiesAdded > 0 {
                    Text("其中 \(restored.result.sessionCookiesAdded) 条仅在本次会话中有效。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if restored.result.picturesSkipped > 0 || restored.result.pagesSkipped > 0 {
                Text("跳过 \(restored.result.picturesSkipped) 部图片收藏、\(restored.result.pagesSkipped) 页图片:源或页面已经对不上。")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            if !restored.result.failures.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("以下项目需要处理", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Design.danger)
                    ForEach(Array(restored.result.failures.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption).textSelection(.enabled)
                    }
                }
            }
            if restored.result.canRetry {
                Button {
                    Task { await apply() }
                } label: {
                    Label("重试未完成的项目", systemImage: "arrow.clockwise")
                }
                .disabled(phase == .applying)
                .accessibilityIdentifier("backup.retryFailed")
            }
            if restored.result.pendingRows > 0 {
                Text("还有 \(restored.result.pendingRows) 条记录在等一个备份里没有的源。装好那个源之后,再导入一次同一个文件即可补上。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button {
                outcome = nil
                plan = nil
                phase = .idle
                fileName = ""
            } label: {
                Text("完成")
            }
            .disabled(phase == .applying)
            .accessibilityIdentifier("backup.finish")
        } header: {
            Text("导入结果")
        }
    }

    // MARK: - Work

    private func export() async {
        do {
            let data = try await library.core.exportBackup(
                searchHistory: searches.queries.reversed(),
                sourceKeys: library.comicSources.map(\.key))
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("nekularity-\(Self.stamp()).venera")
            try data.write(to: url, options: .atomic)
            exportedNote = "已生成 \(url.lastPathComponent),\(Self.size(Int64(data.count)))。"
            exported = ExportFile(url: url)
        } catch {
            notice = "导出失败:" + error.localizedDescription
        }
    }

    private func plan(_ url: URL) async {
        phase = .planning
        plan = nil
        outcome = nil
        fileName = url.lastPathComponent
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let tmp = FileManager.default.temporaryDirectory
            .appending(path: "nekularity-\(UUID().uuidString).venera")
        do {
            try? FileManager.default.removeItem(at: tmp)
            try FileManager.default.copyItem(at: url, to: tmp)
            defer { try? FileManager.default.removeItem(at: tmp) }

            let made = try await library.core.planBackup(
                path: tmp.path,
                tempDir: tmp.deletingLastPathComponent().path,
                knownKeys: library.sources.map(\.key),
                includeCookies: restoreCookies)
            // Counted here rather than in the importer, because this is the
            // moment the user is deciding: the numbers describe a plan, not a
            // result.
            let known = Set(library.sources.map(\.key))
            var counts = PlanPreview()
            for source in made.sources ?? [] {
                if known.contains(source.key) { counts.sourcesAlreadyHere += 1 }
                else if !(source.script ?? "").isEmpty { counts.sourcesToInstall += 1 }
            }
            counts.history = made.history?.count ?? 0
            counts.folders = made.folders?.count ?? 0
            counts.favourites = (made.folders ?? []).reduce(0) { $0 + $1.items.count }
            counts.keptPages = (made.imageFavorites ?? []).reduce(0) { $0 + $1.keptPages }
            counts.searches = made.searchHistory?.count ?? 0
            counts.pendingRows = made.pending?.rowCount ?? 0
            counts.cookies = made.cookies?.count ?? 0
            preview = counts
            plan = made
            phase = .planned
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func apply() async {
        guard phase == .planned || phase == .done else { return }
        let previous = outcome?.result
        guard plan != nil || previous?.canRetry == true else { return }
        phase = .applying
        stage = "正在准备…"
        let jars = restoreCookies ? library.cookieJars : nil
        let result: BackupImporter.Result
        if let previous {
            result = await BackupImporter().retry(previous, library: library, shelf: shelf, searches: searches,
                                                  jars: jars, progress: { stage = $0 })
        } else if let plan {
            result = await BackupImporter().apply(plan, library: library, shelf: shelf, searches: searches,
                                                  jars: jars, progress: { stage = $0 })
        } else { return }
        stage = ""
        outcome = Outcome(result: result)
        phase = .done
        // The result holds just the retryable subset. Missing-source rows need
        // a fresh Core plan after the user installs the missing source.
        self.plan = nil
    }

    /// A file name that sorts by time and carries no spaces: 20261101-010203.
    static func stamp(_ now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: now)
    }

    private static func size(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
