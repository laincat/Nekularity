import SwiftUI
import NekularityKit

/// The switches a provider plugin declares, and the user's choices.
///
/// A change is written down and pushed to the package at once: the plugin reads
/// its options through `input.magpie.option`, so a value that only lives in the
/// screen would look applied until the next request, which is exactly when it
/// matters.
struct MagpieOptionsView: View {
    let accounts: MagpieAccounts
    let provider: String
    let providerName: String

    @Environment(\.dismiss) private var dismiss
    @State private var rows: [MagpieOptionStore.Resolved] = []
    @State private var error: String?
    @State private var loading = true
    @State private var runner: MagpieRunner?
    @State private var revision = UUID()

    var body: some View {
        NavigationStack {
            List {
                if loading {
                    Section { ProgressView("正在读取插件开关…") }
                }
                if let error {
                    Section { Text(error).foregroundStyle(Design.danger) }
                }
                if !rows.isEmpty {
                    Section {
                        ForEach(rows, id: \.key) { option in
                            Toggle(isOn: Binding(
                                get: { option.value },
                                set: { change(option, to: $0) }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.label)
                                    if !option.description.isEmpty {
                                        Text(option.description)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .disabled(loading)
                    } footer: {
                        Text("这些开关由插件自己声明,只影响 \(providerName),不会串到别家。")
                    }
                } else if !loading && error == nil {
                    Section { Text("这个插件没有声明开关。").foregroundStyle(.secondary) }
                }
            }
            .themedPage()
            .navigationTitle("\(providerName) 开关")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .task { await load() }
            .onDisappear { revision = UUID() }
        }
    }

    private func load() async {
        let ticket = revision
        loading = true
        defer { if revision == ticket { loading = false } }
        do {
            let (current, resolved) = try await MagpieAccounts.background { [accounts, provider] in
                guard let store = accounts.options else { throw MagpieError("没有配置开关的保存位置") }
                let current = try accounts.runner(for: provider)
                let spec = try current.auth(provider: provider)
                return (current, try store.resolve(spec?.options ?? [], provider: provider))
            }
            guard revision == ticket, !Task.isCancelled, current.isActive else { return }
            runner = current
            rows = resolved
        } catch {
            guard revision == ticket, !Task.isCancelled, !(error is CancellationError) else { return }
            self.error = error.localizedDescription
        }
    }

    private func change(_ option: MagpieOptionStore.Resolved, to value: Bool) {
        guard !loading, let runner, let store = accounts.options else { return }
        let ticket = revision
        loading = true
        Task {
            defer { if revision == ticket { loading = false } }
            do {
                try await MagpieAccounts.background { [provider] in
                    try runner.changeOption(provider: provider, key: option.key, value: value, store: store)
                }
                guard revision == ticket, runner.isActive else { return }
                if let index = rows.firstIndex(where: { $0.key == option.key }) { rows[index].value = value }
                error = nil
            } catch {
                guard revision == ticket, runner.isActive else { return }
                self.error = error.localizedDescription
            }
        }
    }
}
