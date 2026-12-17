import NekularityKit
import SwiftUI

/// Environments: switch between accounts, and make or delete one.
///
/// Each environment carries its own sources, cookies, AI sign-ins, shelf and
/// downloads, so switching is a real switch rather than a filter — which is the
/// only version of "two accounts" that does not leak one account's sessions into
/// the other.
struct ProfilesView: View {
    let profiles: ProfileStore
    /// Rebuilds the object graph; provided by the app model.
    let switchTo: (String) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var newName = ""
    @State private var renaming: Profile?
    @State private var renameText = ""
    @State private var busy = false
    @State private var deletionError: String?
    @State private var creationError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(profiles.profiles) { profile in
                        Button {
                            guard profile.id != profiles.activeID else { return }
                            busy = true
                            Task {
                                await switchTo(profile.id)
                                busy = false
                                dismiss()
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: profile.id == profiles.activeID ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(profile.id == profiles.activeID ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(profile.name).font(.headline)
                                    Text(Self.date(profile.created)).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            // Without this the row only answers where it has
                            // text, which reads as "the list ignores my taps".
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(profile.id == profiles.activeID ? .isSelected : [])
                        .accessibilityIdentifier("profile.\(profile.name)")
                        .swipeActions {
                            if !profiles.listProtected { Button("重命名") { renaming = profile; renameText = profile.name } }
                            if !profiles.listProtected && !busy && profile.id != profiles.activeID && profiles.profiles.count > 1 {
                                Button("删除", role: .destructive) {
                                    guard !busy else { return }
                                    do { try profiles.remove(profile.id) }
                                    catch { deletionError = error.localizedDescription }
                                }
                            }
                        }
                    }
                } footer: {
                    Text("每个环境有自己的漫画源、登录状态、书架和下载。要删除当前环境，请先切换到其他环境。")
                    if profiles.listProtected { Text("环境清单需要恢复，仅显示没有冲突的环境。清单修复前可切换，不能增删或重命名。") }
                    if profiles.mayNeedSignIn {
                        Text("升级后部分旧登录无法确认所属环境，请在对应环境重新登录。书架和本地文件仍然保留。")
                    }
                }

                Section {
                    Button {
                        newName = ""
                        creating = true
                    } label: {
                        Label("新建环境", systemImage: "plus.circle")
                    }
                    .accessibilityIdentifier("profile.create")
                    .disabled(profiles.listProtected)
                }
            }
            .disabled(busy)
            .interactiveDismissDisabled(busy)
            .alert("无法删除环境", isPresented: Binding(get: { deletionError != nil }, set: { if !$0 { deletionError = nil } })) {
                Button("好") { deletionError = nil }
            } message: { Text(deletionError ?? "") }
            .alert("重命名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("名称", text: $renameText)
                Button("取消", role: .cancel) { renaming = nil }
                Button("保存") {
                    if let profile = renaming { profiles.rename(profile.id, to: renameText) }
                    renaming = nil
                }
            }
            .themedPage()
            .navigationTitle("环境")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .overlay { if busy { ProgressView("正在切换…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
            .alert("未能创建环境", isPresented: Binding(get: { creationError != nil }, set: { if !$0 { creationError = nil } })) {
                Button("重试") { createProfile() }
                Button("取消", role: .cancel) { creationError = nil }
            } message: { Text(creationError ?? "") }
            .alert("新环境名称", isPresented: $creating) {
                TextField("名称", text: $newName)
                Button("取消", role: .cancel) {}
                Button("创建") { createProfile() }
            }
        }
    }

    private func createProfile() {
        guard !busy else { return }
        creationError = nil
        do {
            let profile = try profiles.create(name: newName)
            busy = true
            Task {
                await switchTo(profile.id)
                busy = false
                if profiles.activeID == profile.id { dismiss() }
            }
        } catch { creationError = error.localizedDescription }
    }

    private static func date(_ value: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy年M月d日"
        return formatter.string(from: value)
    }
}
