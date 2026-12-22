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
    @State private var batch = TideCapabilityDecisionBatch(pendingIDs: [])
    @State private var failedDecisions: [String: TideAuthorizationDecision]?
    @State private var failure: String?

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
                                if let chosen = batch.staged[capabilityID] {
                                    Text("当前选择：\(decisionTitle(chosen))")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(chosen == .denied ? Design.danger : .accentColor)
                                }
                                VStack(alignment: .leading, spacing: 6) {
                                    Button("允许这一次") { decide(diagnostic, .once, capabilityID) }
                                        .accessibilityIdentifier("capability.allowOnce.\(capabilityID)")
                                    Button("始终允许这份文本") { decide(diagnostic, .always, capabilityID) }
                                        .accessibilityIdentifier("capability.allowAlways.\(capabilityID)")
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
                    Button("允许本次未决能力（其余始终允许，已选单次保留）") { allowAll() }
                        .accessibilityIdentifier("capability.allowAll")
                    Button("全部拒绝本次请求", role: .destructive) { denyAll() }
                        .accessibilityIdentifier("capability.denyAll")
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("capability.cancel")
                }
            }
            .navigationTitle("权限确认")
            .safeAreaInset(edge: .bottom) {
                if let failure {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(failure).font(.footnote).foregroundStyle(Design.danger)
                            .accessibilityIdentifier("capability.saveError")
                        if let failedDecisions {
                            Button("重试保存本次选择") { commitDecisions(failedDecisions, detailPrefix: "重试：") }
                                .accessibilityIdentifier("capability.retry")
                        }
                    }
                    .padding().frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial)
                }
            }
            .task {
                let pending = store.pendingDiagnostics(text)
                diagnostics = pending
                batch = TideCapabilityDecisionBatch(pendingIDs: pending.compactMap(\.capabilityID))
            }
        }
    }

    private func decisionTitle(_ decision: TideAuthorizationDecision) -> String {
        switch decision {
        case .once: "允许这一次"
        case .always: "始终允许"
        case .denied: "已拒绝"
        }
    }

    private func decide(_ diagnostic: TideDiagnostic, _ decision: TideAuthorizationDecision,
                        _ capabilityID: String) {
        failedDecisions = nil
        failure = nil
        batch.set(decision, for: capabilityID)
        guard batch.isComplete else { return }
        commitDecisions(batch.staged, detailPrefix: "")
    }

    private func allowAll() {
        commitDecisions(batch.resolvedAllowAll(), detailPrefix: "批量允许：")
    }

    private func denyAll() {
        commitDecisions(batch.resolvedDenyAll(), detailPrefix: "全部拒绝：")
    }

    private func commitDecisions(_ decisions: [String: TideAuthorizationDecision], detailPrefix: String) {
        let pending = Set(store.pendingDiagnostics(text).compactMap(\.capabilityID))
        guard !decisions.isEmpty, Set(decisions.keys) == pending else {
            failedDecisions = nil
            failure = "权限状态已变更，请取消后重新确认。"
            return
        }
        guard store.authorize(text, decisions: decisions, detailPrefix: detailPrefix) else {
            batch = TideCapabilityDecisionBatch(pendingIDs: batch.pendingIDs, staged: decisions)
            failedDecisions = decisions
            failure = store.authorization.persistenceError ?? "本次选择未保存，请重试。"
            return
        }
        if decisions.values.contains(.denied) {
            onDenied?(decisions.values.allSatisfy { $0 == .denied }
                ? "已拒绝本次请求的全部能力，原界面与草稿保持不变"
                : "部分或全部能力被拒绝，原界面与草稿保持不变")
            dismiss()
        } else {
            dismiss()
            retry()
        }
    }
}

/// Settings → Interface → Permissions and records. Grants are scoped to a
/// text and content hash, and can be revoked here.
struct TidePermissionCenterView: View {
    @Environment(TideInterfaceStore.self) private var store
    @State private var staleRow = false

    var body: some View {
        List {
            if let failure = store.authorization.persistenceError {
                Section {
                    Text(failure).foregroundStyle(Design.danger)
                        .accessibilityIdentifier("permission.saveError")
                    if store.authorization.hasPendingWrites {
                        Button("重试保存限制") { _ = store.authorization.retryPersistence() }
                            .accessibilityIdentifier("permission.retry")
                    }
                }
            }
            Section("当前授权") {
                if staleRow { Text("这条授权已更新或失效，未撤销其他记录。") }
                if store.authorization.revocableRecords.isEmpty {
                    Text("还没有授权记录").foregroundStyle(.secondary)
                }
                ForEach(store.authorization.revocableRecords) { record in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.capabilityID).font(.callout.weight(.semibold))
                        Text("文本 \(record.textID) · 内容 \(record.contentHash.prefix(12))")
                            .font(.caption2).foregroundStyle(.secondary)
                        Text(record.decision == .once && record.usesRemaining == 0 ? "单次执行中" : record.decision.rawValue)
                            .font(.caption)
                        Button("撤销", role: .destructive) {
                            staleRow = !store.revoke(record) && store.authorization.persistenceError == nil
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
