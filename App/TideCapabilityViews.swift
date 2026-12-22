import NekularityKit
import SwiftUI

/// The explicit decision sheet for a capability request. It never grants
/// silently and always shows the structured diagnostic before a choice.
struct TideCapabilityPrompt: View {
    let text: TideInterfaceText
    let retry: () -> Void
    var onDenied: ((String) -> Void)? = nil
    @Environment(TideInterfaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var diagnostics: [TideDiagnostic] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(diagnostics) { diagnostic in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("用途：\(diagnostic.requested)")
                                .font(.callout.weight(.semibold))
                            Text("范围与后果：\(diagnostic.impact)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text(diagnostic.message)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            if let capabilityID = diagnostic.capabilityID {
                                let current = currentDecision(for: capabilityID)
                                if current == .denied {
                                    Text("当前选择：已拒绝")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Design.danger)
                                }
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        Button("允许这一次") { decide(diagnostic, .once, capabilityID) }
                                            .accessibilityIdentifier("capability.allowOnce.\(capabilityID)")
                                        Button("始终允许这份文本") { decide(diagnostic, .always, capabilityID) }
                                            .accessibilityIdentifier("capability.allowAlways.\(capabilityID)")
                                    }
                                    Button("拒绝此能力", role: .destructive) { decide(diagnostic, .denied, capabilityID) }
                                        .accessibilityIdentifier("capability.deny.\(capabilityID)")
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("这份文本请求的能力")
                } footer: {
                    Text("拒绝或取消不会改动当前首页或已有草稿；之后可随时在“设置 → 权限与记录”调整或撤销。")
                }
                Section {
                    Button("允许这份文本的全部能力") { allowAll() }
                        .accessibilityIdentifier("capability.allowAll")
                    Button("全部拒绝", role: .destructive) { denyAll() }
                        .accessibilityIdentifier("capability.denyAll")
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("capability.cancel")
                }
            }
            .navigationTitle("权限确认")
            .task { diagnostics = store.pendingDiagnostics(text) }
        }
    }

    private func currentDecision(for capabilityID: String) -> TideAuthorizationDecision? {
        store.authorization.decision(textID: text.id,
                                     contentHash: TideAuthorizationStore.contentHash(text),
                                     capabilityID: capabilityID)
    }

    private func decide(_ diagnostic: TideDiagnostic, _ decision: TideAuthorizationDecision,
                        _ capabilityID: String) {
        store.authorize(text, capabilityID: capabilityID, decision: decision,
                        detail: diagnostic.message)
        diagnostics = store.pendingDiagnostics(text)
        if diagnostics.isEmpty {
            dismiss()
            retry()
            return
        }
        // Regardless of whether the user denied first then allowed another
        // capability, or allowed first then denied, once every remaining
        // unauthorized item has been explicitly denied, finish consistently
        // without applying the text.
        let allRemainingDenied = diagnostics.allSatisfy { item in
            guard let id = item.capabilityID else { return true }
            return currentDecision(for: id) == .denied
        }
        if allRemainingDenied {
            onDenied?("部分或全部能力被拒绝，原界面与草稿保持不变")
            dismiss()
        }
    }

    private func allowAll() {
        store.authorizeAll(text, decision: .always, detail: "用户在弹窗中允许这份文本的全部能力")
        dismiss()
        retry()
    }

    private func denyAll() {
        for diagnostic in diagnostics {
            guard let capabilityID = diagnostic.capabilityID else { continue }
            store.authorize(text, capabilityID: capabilityID, decision: .denied,
                            detail: "全部拒绝：" + diagnostic.message)
        }
        onDenied?("已拒绝全部请求的能力，原界面保持不变")
        dismiss()
    }
}

/// Settings → Interface → Permissions and records. Grants are scoped to a
/// text and content hash, and can be revoked here.
struct TidePermissionCenterView: View {
    @Environment(TideInterfaceStore.self) private var store

    var body: some View {
        List {
            Section("当前授权") {
                if store.authorization.records.isEmpty {
                    Text("还没有授权记录").foregroundStyle(.secondary)
                }
                ForEach(store.authorization.records) { record in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.capabilityID).font(.callout.weight(.semibold))
                        Text("文本 \(record.textID) · 内容 \(record.contentHash.prefix(12))")
                            .font(.caption2).foregroundStyle(.secondary)
                        Text(record.decision.rawValue).font(.caption)
                        Button("撤销", role: .destructive) {
                            store.revoke(textID: record.textID, capabilityID: record.capabilityID)
                        }
                        .font(.caption)
                        .accessibilityIdentifier("permission.revoke.\(record.capabilityID)")
                    }
                }
            }
            Section("授权、降级与撤销记录") {
                if store.authorization.events.isEmpty {
                    Text("还没有记录").foregroundStyle(.secondary)
                }
                ForEach(store.authorization.events.sorted { $0.createdAt > $1.createdAt }) { event in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(event.decision) · \(event.capabilityID)").font(.caption.weight(.semibold))
                        Text(event.detail).font(.caption2).foregroundStyle(.secondary)
                        Text(event.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .themedPage()
        .navigationTitle("权限与记录")
    }
}
