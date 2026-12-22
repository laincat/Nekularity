#if DEBUG && targetEnvironment(simulator)
import Foundation
import NekularityKit
import SwiftUI

/// Only the local folder and reopening controls live here. The list, login,
/// options and logout are the same views used by the normal application.
struct MagpieInteractionFixture: App {
    static let requested = ProcessInfo.processInfo.environment["NK_MAGPIE_INTERACTION_TEST"] == "1"

    var body: some Scene {
        WindowGroup { MagpieFixtureView() }
    }
}

private struct MagpieFixtureView: View {
    @State private var fixture = LocalProvider()
    @State private var accounts: MagpieAccounts?
    @State private var listing = UUID()
    @State private var receipt = "empty"
    @State private var reopens = 0
    @State private var busy = false
    @State private var cleaned = false

    var body: some View {
        Group {
            if cleaned {
                Text("Cleaned").accessibilityIdentifier("magpie.fixture.cleaned")
            } else if let accounts {
                MagpieProvidersView(accounts: accounts)
                    .id(listing)
                    .safeAreaInset(edge: .bottom) {
                        VStack(spacing: 6) {
                            Text(verbatim: receipt).font(.caption)
                                .accessibilityIdentifier("magpie.fixture.receipt")
                            HStack {
                                control("V1", "import") { try await install(.original, in: accounts) }
                                control("Bad", "reject") { try await install(.invalid, in: accounts) }
                                control("V2", "replace") { try await install(.replacement, in: accounts) }
                                control("Open", "reopen") { try await reopen(accounts) }
                                control("End", "cleanup") { try await cleanup(accounts) }
                            }
                            .buttonStyle(.bordered)
                        }.disabled(busy).padding(.vertical, 4)
                    }
            } else {
                ProgressView().task { accounts = fixture.open() }
            }
        }
    }

    private func control(_ label: String, _ name: String, action: @escaping @MainActor () async throws -> Void) -> some View {
        Button(label) {
            guard !busy else { return }
            busy = true
            Task { @MainActor in
                defer { busy = false }
                do { try await action() }
                catch { receipt = "Error: " + error.localizedDescription }
            }
        }
        .accessibilityIdentifier("magpie.fixture." + name)
    }

    private func install(_ version: LocalProvider.Input, in accounts: MagpieAccounts) async throws {
        let result = try await MagpieAccounts.background { [fixture] in
            try fixture.importFolder(version, accounts: accounts)
        }
        // The system picker is deliberately bypassed. Remount to read the
        // installed package through the production provider-list task.
        listing = UUID()
        receipt = result
    }

    private func reopen(_ old: MagpieAccounts) async throws {
        old.retire()
        await old.finishWrites()
        let fresh = fixture.open()
        let result = try await MagpieAccounts.background { [fixture] in try fixture.snapshot(fresh) }
        reopens += 1
        accounts = fresh
        listing = UUID()
        receipt = "open\(reopens) " + result
    }

    private func cleanup(_ old: MagpieAccounts) async throws {
        old.retire()
        await old.finishWrites()
        try await MagpieAccounts.background { [fixture] in try fixture.cleanup() }
        accounts = nil
        cleaned = true
    }
}

private struct LocalProvider: Sendable {
    enum Input: String, Sendable { case original, invalid, replacement }
    private let root = FileManager.default.temporaryDirectory.appending(path: "magpie-ui-" + UUID().uuidString)
    private var directory: URL { root.appending(path: "installed") }
    private let provider = "baseline-provider"
    private let auth = MemoryMagpieAuthStore()

    func open() -> MagpieAccounts {
        MagpieAccounts(packages: MagpiePackageStore(directory: directory), auth: auth,
                       options: MagpieOptionStore(directory: directory), makeRunner: { [auth] name, files in
            let runner = MagpieRunner(core: try CoreMagpie(), store: auth)
            try runner.install(provider: name, files: files)
            return runner
        }, makeCore: { try CoreMagpie() })
    }

    func importFolder(_ version: Input, accounts: MagpieAccounts) throws -> String {
        let folder = root.appending(path: version.rawValue, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest = folder.appending(path: "package.json")
        if version == .invalid {
            try Data(#"{"name":"本地供应商","version":"0.0.0"}"#.utf8).write(to: manifest)
            do { try accounts.importPackage(at: folder) }
            catch is MagpiePackageReader.Rejection { return "rejected " + (try snapshot(accounts)) }
            throw CocoaError(.fileReadCorruptFile)
        }
        let number = version == .original ? 1 : 2
        let package = #"{"name":"本地供应商","version":"\#(number).0.0","main":"index.mjs","type":"module"}"#
        // Same local provider and switch shape as LegacyBaselineRoot. Supply
        // the immediate key result exercised by MagpieSignInBindingTests;
        // no host, network loader or external authorization page is needed.
        let method = number == 1 ? "本地登录" : "新版登录"
        let label = number == 1 ? "简洁回复" : "新版简洁回复"
        let plugin = """
        export async function BaselinePlugin() {
          return { auth: {
            provider: 'baseline-provider',
            methods: [{ label: '\(method)', kind: 'key',
              authorize: async () => ({type: 'success', key: 'ui-fixture-\(number)'}) }],
            options: [{key:'compact', label:'\(label)', type:'toggle', default:true}]
          } };
        }
        """
        try Data(package.utf8).write(to: manifest, options: .atomic)
        try Data(plugin.utf8).write(to: folder.appending(path: "index.mjs"), options: .atomic)
        let prior = version == .replacement ? try accounts.runner(for: provider) : nil
        try accounts.importPackage(at: folder)
        guard prior?.isActive != true else { throw CocoaError(.fileWriteUnknown) }
        return (number == 1 ? "import " : "replace ") + (try snapshot(accounts))
    }

    func snapshot(_ accounts: MagpieAccounts) throws -> String {
        let rows = try accounts.rows()
        guard rows.count == 1, let row = rows.first, row.provider == provider, row.hasSignIn, row.optionCount == 1 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let signed: String
        if let json = try auth.loadAuthJSON(provider: provider) {
            let key = try JSONValue.parse(json)["key"]?.stringValue
            switch key {
            case "ui-fixture-1": signed = "auth1"
            case "ui-fixture-2": signed = "auth2"
            default: throw CocoaError(.fileReadCorruptFile)
            }
        } else { signed = "out" }
        guard row.signedIn == (signed != "out") else { throw CocoaError(.fileReadCorruptFile) }
        let saved = try MagpieOptionStore(directory: directory).values(provider: provider)["compact"]
        let option = saved.map { $0 ? "on" : "off" } ?? "default"
        return "\(row.version) \(signed) \(option)"
    }

    func cleanup() throws {
        try auth.remove(provider: provider)
        try FileManager.default.removeItem(at: root)
    }
}
#endif
