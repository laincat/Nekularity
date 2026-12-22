import NekularityKit
import SwiftUI

/// Shows what a manifest list contains and what it asks for before the
/// reader imports it. Nothing is applied here: the import produces a draft
/// interface text that still has to be reviewed and saved.
struct TideManifestPreviewView: View {
    let preview: TideInterfaceStudioView.ManifestPreview
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("清单") {
                    LabeledContent("名称", value: preview.package.name)
                    Text("共 \(preview.package.manifests.count) 个条目")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(preview.package.manifests) { manifest in
                    Section {
                        LabeledContent("名称", value: manifest.name)
                        LabeledContent("类型", value: manifest.kind.rawValue)
                        LabeledContent("版本", value: manifest.version)
                        if !manifest.main.isEmpty {
                            Text("主层：\(manifest.main)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !manifest.look.isEmpty {
                            Text("次层：\(manifest.look)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } header: {
                        Text(manifest.id)
                    }
                    if !manifest.capabilities.isEmpty {
                        Section("所需能力") {
                            ForEach(manifest.capabilities) { capability in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(capability.kind.rawValue).font(.caption.weight(.semibold))
                                    Text(capability.purpose).font(.caption)
                                    if let target = capability.target {
                                        Text(target).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("清单预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("interface.manifest.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入为草稿") {
                        confirm()
                        dismiss()
                    }
                    .accessibilityIdentifier("interface.manifest.confirm")
                }
            }
        }
    }
}
