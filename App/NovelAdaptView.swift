import NekularityKit
import SwiftUI
import UIKit

/// Turns a novel chapter into a storyboard and renders its panels.
///
/// Every call goes through `NovelAdaptWorkbench` → `NovelAdaptCoordinator` →
/// `CoreClient.adaptChapter / renderPanel / renderStoryboard`. A stopped chapter
/// (call cap, cancellation, a failing chunk) keeps its checkpoint, and pressing
/// 改编 again continues from it. Rendered panels are written into
/// `NovelAdaptStore` under the environment's directory. Keys are typed here and
/// go to the Keychain only; the address/model settings never contain one.
struct NovelAdaptView: View {
    let sourceKey: String
    let novelID: String
    let title: String
    let chapters: [NovelChapter]

    @Environment(SourceLibrary.self) private var library
    @Environment(\.novelAdapt) private var context
    @State private var bench: NovelAdaptWorkbench?

    var body: some View {
        Group {
            if let bench {
                NovelAdaptForm(bench: bench, chapters: chapters)
            } else if context == nil {
                ContentUnavailableView("改编不可用", systemImage: "exclamationmark.triangle",
                                       description: Text("环境里没有改编存储,无法打开。"))
                    .accessibilityIdentifier("adapt.unavailable")
            } else {
                ProgressView().accessibilityIdentifier("adapt.loading")
            }
        }
        .themedPage()
        .navigationTitle("改编")
        .navigationBarTitleDisplayMode(.inline)
        // Created on appear, not in a task: this only builds an object graph and
        // writes one manifest, and a case that opened the screen once found no
        // form at all — the branch that shows it is the same view identity a task
        // would have to outlive.
        .onAppear(perform: open)
    }

    private func open() {
        guard bench == nil, let context else { return }
        bench = NovelAdaptWorkbench(sourceKey: sourceKey, novelID: novelID, title: title,
                                    provider: library.core, client: library.core,
                                    store: context.store, settingsStore: context.settings, keys: context.keys)
    }
}

private struct NovelAdaptForm: View {
    @Bindable var bench: NovelAdaptWorkbench
    let chapters: [NovelChapter]
    @Environment(\.dismiss) private var dismiss

    @State private var chapterID = ""
    @State private var textKey = ""
    @State private var imageKey = ""
    @State private var callLimit = ""

    private var chapter: NovelChapter? { chapters.first { $0.id == chapterID } }

    var body: some View {
        Form {
            if chapters.isEmpty {
                Section {
                    StatePanel(state: .empty, title: "这本书没有可改编的章节",
                               message: "源没有返回章节列表,先回到目录看能不能读到正文。",
                               actions: .one("返回") { dismiss() },
                               identifier: "adapt.empty")
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            if let message = bench.message {
                Section {
                    Label {
                        Text(message).font(.callout)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(Design.danger)
                    }
                    .textSelection(.enabled)
                    .accessibilityIdentifier("adapt.message")
                }
            }
            textSection
            imageSection
            Section("章节") {
                Picker("章节", selection: $chapterID) {
                    ForEach(chapters) { Text($0.title.isEmpty ? $0.id : $0.title).tag($0.id) }
                }
                .accessibilityIdentifier("adapt.chapter")
                TextField("调用上限(0 = 不限)", text: $callLimit)
                    .keyboardType(.numberPad)
                    .accessibilityIdentifier("adapt.callLimit")
                Text(progressText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("adapt.progress")
                if let checkpoint = bench.coordinator.checkpoint(for: chapterID), checkpoint.totalChunks > 0 {
                    ProgressView(value: Double(checkpoint.completedChunks),
                                 total: Double(checkpoint.totalChunks))
                        .accessibilityLabel("已改编 \(checkpoint.completedChunks) 段,共 \(checkpoint.totalChunks) 段")
                }
                Button(bench.coordinator.checkpoint(for: chapterID) == nil ? "改编本章" : "继续改编") {
                    guard let chapter else { return }
                    Task { await bench.adapt(chapter: chapter, callLimit: Int64(callLimit) ?? 0) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(bench.busy || chapter == nil)
                .accessibilityIdentifier("adapt.run")
                Button("渲染全部分镜") { Task { await bench.renderAll(chapterID: chapterID) } }
                    .disabled(bench.busy || bench.coordinator.storyboard(for: chapterID) == nil)
                    .accessibilityIdentifier("adapt.renderAll")
                if bench.busy { ProgressView().accessibilityIdentifier("adapt.busy") }
            }
            if let storyboard = bench.coordinator.storyboard(for: chapterID) {
                storyboardSection(storyboard)
            }
            Section {
                Button("清除本书的改编结果", role: .destructive) { bench.reset() }
                    .disabled(bench.busy)
                    .accessibilityIdentifier("adapt.reset")
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .onAppear {
            if chapter == nil { chapterID = chapters.first?.id ?? "" }
            if let limit = bench.coordinator.project?.budget.maxCalls, limit > 0 { callLimit = String(limit) }
        }
        .onDisappear { bench.saveSettings() }
    }

    private var progressText: String {
        if let checkpoint = bench.coordinator.checkpoint(for: chapterID) {
            return "已完成 \(checkpoint.completedChunks)/\(checkpoint.totalChunks) 段,可继续"
        }
        if let storyboard = bench.coordinator.storyboard(for: chapterID) {
            return "分镜 \(storyboard.panelCount) 格,已渲染 \(storyboard.donePanelCount) 格"
        }
        if chapterID.isEmpty { return "先在上一页选一本有章节的书" }
        return "尚未改编。文本模型负责分镜,生图模型负责画面。"
    }

    private var textSection: some View {
        Section("文本模型") {
            Picker("接口", selection: $bench.settings.textProtocol) {
                ForEach(StandardProtocol.allCases) { Text($0.title).tag($0) }
            }
            TextField("接口地址(留空用默认)", text: $bench.settings.textBaseURL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("adapt.textBase")
            TextField("文本模型名", text: $bench.settings.textModel)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("adapt.textModel")
            keyRow(.text, value: $textKey, id: "adapt.textKey")
        }
    }

    private var imageSection: some View {
        Section("生图模型") {
            Picker("供应商", selection: $bench.settings.imageProvider) {
                ForEach(AdaptImageProvider.allCases) { Text($0 == .openai ? "OpenAI Images" : "Gemini").tag($0) }
            }
            TextField("生图地址(留空用默认)", text: $bench.settings.imageBaseURL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("adapt.imageBase")
            TextField("生图模型名", text: $bench.settings.imageModel)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("adapt.imageModel")
            keyRow(.image, value: $imageKey, id: "adapt.imageKey")
        }
    }

    @ViewBuilder
    private func keyRow(_ kind: NovelAdaptKeyKind, value: Binding<String>, id: String) -> some View {
        let name = kind == .text ? "文本" : "生图"
        if bench.hasKey(kind) {
            Button("清除\(name)密钥", role: .destructive) { bench.removeKey(kind) }
                .accessibilityIdentifier(kind == .text ? "adapt.textKey.clear" : "adapt.imageKey.clear")
        } else {
            SecureField("\(name)密钥", text: value)
                .accessibilityIdentifier(id)
            Button("保存\(name)密钥") {
                bench.saveKey(kind, key: value.wrappedValue)
                value.wrappedValue = ""
            }
            .disabled(value.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityIdentifier(kind == .text ? "adapt.textKey.save" : "adapt.imageKey.save")
        }
    }

    private func storyboardSection(_ storyboard: AdaptStoryboard) -> some View {
        Section("分镜") {
            ForEach(storyboard.scenes) { scene in
                ForEach(scene.panels) { panel in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(scene.id)/\(panel.id) · \(panel.shot) · \(statusText(panel))")
                            .font(.caption.bold())
                            .accessibilityIdentifier("adapt.panelStatus.\(scene.id)-\(panel.id)")
                        Text(panel.action).font(.callout)
                        if let data = bench.coordinator.panelImageData(chapterID: storyboard.chapterID,
                                                                       sceneID: scene.id, panelID: panel.id),
                           let image = UIImage(data: data) {
                            Image(uiImage: image)
                                .resizable()
                                .interpolation(.none)
                                .scaledToFit()
                                .frame(maxHeight: 180)
                                .accessibilityLabel("分镜图 \(scene.id)/\(panel.id)")
                                .accessibilityIdentifier("adapt.panelImage.\(scene.id)-\(panel.id)")
                        }
                        Button(panel.imageStatus == .done ? "重新渲染" : "渲染这一格") {
                            Task {
                                await bench.renderPanel(chapterID: storyboard.chapterID, sceneID: scene.id,
                                                        panelID: panel.id, force: panel.imageStatus == .done)
                            }
                        }
                        .disabled(bench.busy)
                        .accessibilityIdentifier("adapt.panelRender.\(scene.id)-\(panel.id)")
                    }
                }
            }
        }
    }

    private func statusText(_ panel: AdaptPanel) -> String {
        switch panel.imageStatus {
        case .pending: return "待渲染"
        case .generating: return "渲染中"
        case .done: return "已渲染"
        case .failed: return "失败" + (panel.imageError.map { ":\($0)" } ?? "")
        }
    }
}
