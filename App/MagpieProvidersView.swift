import SwiftUI
import NekularityKit

/// The provider list: what is installed on this device, who is signed in, and
/// the way in for a package the user has on disk.
///
/// Nothing here talks to a comic source. These accounts and their packages are
/// separate, which is why they live in their own screen instead of inside a
/// source's settings.
struct MagpieProvidersView: View {
    let accounts: MagpieAccounts
    /// Shown from 漫画源 as a sheet rather than as a tab, so it needs a way out.
    var showsClose = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var rows: [MagpieProviderRow] = []
    @State private var picking = false
    @State private var operations: [String: UUID] = [:]
    @State private var listing = UUID()
    private var busy: Bool { !operations.isEmpty }
    @State private var error: String?
    /// A check-in result is not a failure; the alert's title says which it is.
    @State private var noticeTitle = "操作失败"
    @State private var signingIn: MagpieProviderRow?
    @State private var showingUsage: MagpieProviderRow?
    @State private var showingOptions: MagpieProviderRow?

    var body: some View {
        NavigationStack {
            list
        }
    }

    private var list: some View {
        List {
            // The built-in protocols sit above the plugin list: they work on a
            // fresh install with nothing else, which is exactly the difference
            // a user needs to see.
            Section {
                NavigationLink {
                    StandardAIView()
                } label: {
                    Label("标准接口(OpenAI / Anthropic)", systemImage: "key.horizontal")
                }
            } footer: {
                Text("内置协议只需要自己的密钥,不需要安装任何插件。下面这些供应商则通过插件包提供。")
            }

            if rows.isEmpty {
                Section {
                    Text("还没有安装任何供应商插件。")
                        .foregroundStyle(.secondary)
                } footer: {
                    Text("供应商插件可以选已解开的文件夹,也可以选下载来的 .zip 或 .tar.gz。登录与用量都只在这台设备上使用这家供应商自己的授权。")
                }
            } else {
                Section("已安装") {
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(row.name).font(.headline)
                                Spacer()
                                Text(row.signedIn ? "已登录" : "未登录")
                                    .font(.footnote)
                                    .foregroundStyle(row.signedIn ? .green : .secondary)
                            }
                            if !row.version.isEmpty {
                                Text("版本 \(row.version)")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            LazyVGrid(columns: typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 82))], alignment: .leading, spacing: 8) {
                                if row.hasSignIn {
                                    Button(row.signedIn ? "重新登录" : "登录") {
                                        signingIn = row
                                    }
                                    .buttonStyle(.borderless)
                                }
                                if row.signedIn {
                                    NavigationLink("对话") {
                                        MagpieChatView(accounts: accounts,
                                                       provider: row.provider,
                                                       providerName: row.name.isEmpty ? row.provider : row.name)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                if row.optionCount > 0 {
                                    Button("开关") { showingOptions = row }
                                        .buttonStyle(.borderless)
                                }
                                if row.signedIn {
                                    Button("签到") { checkin(row) }
                                        .buttonStyle(.borderless)
                                }
                                if row.signedIn {
                                    Button("用量") { showingUsage = row }
                                        .buttonStyle(.borderless)
                                }
                                if row.signedIn {
                                    Button("退出登录", role: .destructive) {
                                        perform(provider: row.provider) { [accounts, provider = row.provider] in
                                            try accounts.signOut(provider: provider)
                                        }
                                    }
                                    .buttonStyle(.borderless)
                                }
                                Button("卸载", role: .destructive) {
                                    perform(provider: row.provider) { [accounts, provider = row.provider] in
                                        try accounts.remove(provider: provider)
                                    }
                                }
                                .buttonStyle(.borderless)
                            }
                            .font(.footnote)
                            .disabled(operations[row.provider] != nil)
                        }
                    }
                }
            }

            Section {
                Button {
                    picking = true
                } label: {
                    Label("安装插件包(文件夹或压缩包)…", systemImage: "folder.badge.plus")
                }
                .disabled(busy)
            } footer: {
                Text(buildLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .themedPage()
        .navigationTitle("AI 供应商")
        .toolbar {
            if showsClose {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .overlay { if busy { ProgressView() } }
        .sheet(item: $signingIn) { row in
            MagpieSignInView(
                accounts: accounts,
                provider: row.provider,
                providerName: row.name.isEmpty ? row.provider : row.name,
                onSignedIn: { reload() }
            )
        }
        .sheet(item: $showingOptions) { row in
            MagpieOptionsView(
                accounts: accounts,
                provider: row.provider,
                providerName: row.name.isEmpty ? row.provider : row.name
            )
        }
        .sheet(item: $showingUsage) { row in
            MagpieUsageView(
                accounts: accounts,
                provider: row.provider,
                providerName: row.name.isEmpty ? row.provider : row.name
            )
        }
        // A package arrives either as an extracted folder or as the zip / npm
        // tarball it was downloaded as; both end in the same install.
        //
        // `.data` is in the list because a `.tar.gz` from a registry does not
        // always report the type this picker would need to match: a file greyed
        // out is a dead end, while Core answers "这不是压缩包" for bytes it cannot
        // unpack, which is a sentence the user can act on.
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder, .zip, .gzip, .data]) { result in
            switch result {
            case .success(let url):
                perform { [accounts] in try accounts.importPackage(at: url) }
            case .failure(let failure):
                error = failure.localizedDescription
            }
        }
        .alert(noticeTitle, isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: {
            Text(error ?? "")
        }
        .task(id: ObjectIdentifier(accounts)) { reload() }
        .onDisappear {
            listing = UUID()
            operations.removeAll()
        }
    }

    /// A check-in runs on the package's own request, so it is off the main
    /// thread and reported in one place.
    private func checkin(_ row: MagpieProviderRow) {
        guard operations[row.provider] == nil else { return }
        let id = UUID()
        operations[row.provider] = id
        let name = row.name.isEmpty ? row.provider : row.name
        Task {
            defer { if operations[row.provider] == id { operations[row.provider] = nil } }
            do {
                let (runner, result) = try await MagpieAccounts.background { [accounts, provider = row.provider] in
                    let runner = try accounts.runner(for: provider)
                    return (runner, try runner.checkin(provider: provider))
                }
                guard operations[row.provider] == id, runner.isActive else { return }
                noticeTitle = "签到结果"
                error = "「\(name)」\(result.summary)"
            } catch {
                guard operations[row.provider] == id, !(error is CancellationError) else { return }
                noticeTitle = "操作失败"
                self.error = error.localizedDescription
            }
        }
    }

    /// Reading the list compiles a package the first time, so it stays off the
    /// main thread: a list that locks the window while a JavaScript runtime
    /// starts looks like a hang.
    private func reload() {
        let id = UUID()
        listing = id
        let revision = accounts.listRevision
        Task {
            do {
                let loaded = try await MagpieAccounts.background { [accounts] in try accounts.rows() }
                guard listing == id, revision == accounts.listRevision else { return }
                rows = loaded
            } catch {
                guard listing == id, revision == accounts.listRevision, !(error is CancellationError) else { return }
                noticeTitle = "操作失败"
                self.error = error.localizedDescription
            }
        }
    }

    /// What a bug report needs: the Core this build expects and the app's own
    /// version, on one line.
    private var buildLine: String {
        let app = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return "Core \(CoreVersion.short) · App \(app)"
    }

    /// The empty key is reserved for an import whose provider is not yet known.
    private func perform(provider: String = "", _ work: @escaping @Sendable () throws -> Void) {
        guard operations[provider] == nil else { return }
        let id = UUID()
        operations[provider] = id
        listing = UUID()
        Task {
            defer { if operations[provider] == id { operations[provider] = nil } }
            do { try await MagpieAccounts.background(work) }
            catch {
                guard operations[provider] == id else { return }
                if !(error is CancellationError) {
                    noticeTitle = "操作失败"
                    self.error = error.localizedDescription
                }
            }
            if operations[provider] == id { reload() }
        }
    }

}
