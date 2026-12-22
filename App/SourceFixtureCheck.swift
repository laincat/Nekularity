#if DEBUG && targetEnvironment(simulator)
import CryptoKit
import Foundation
import NekularityKit
import SwiftUI

/// Only the two source-installing UI suites request this guard. Never show
/// record data or an underlying filesystem/Core error to the runner.
struct SourceFixtureCheck {
    static let request = ProcessInfo.processInfo.environment["NK_SOURCE_FIXTURE"]
    struct Refused: LocalizedError {
        var errorDescription: String? { "Source fixture rejected" }
    }

    private struct Identity: Equatable {
        let type: String
        let name: String
        let origin: String
        let digest: String

        init(_ type: String, _ name: String, _ digest: String, origin: String = "file") {
            self.type = type
            self.name = name
            self.origin = origin
            self.digest = digest
        }
    }
    private typealias Inventory = [String: Identity]

    // Pinned UTF-8 bodies, not the digest fields supplied by the installed records.
    private static let seed: Inventory = [
        "callback_probe": Identity("comic", "Callback Probe", "1ae642004947bb095a950db32b8b48ca3db1daf14c15e272d7f8b93609944af4"),
        "privacy_probe": Identity("comic", "Privacy Probe", "562837b858b6a4d29f616f6dc61cbf8fdbfcb1df6d07524e986f88ae69bd760b"),
        "video_probe": Identity("video-js", "Video Probe", "6eb6ef162f2f9c6da6dad8e6e8046d463df060392640bd34cd168969e29deb2f"),
        "novel_probe": Identity("novel-js", "Novel Probe", "559428507c0144f095c794628af2ef2920fa982ebcff6dabc27a91e864db827e")
    ]
    private let batch: Bool
    private let token: String
    private let baseline: String
    private var key: String { batch ? "localbatch" : "nkr" + String(token.prefix(20)) }
    private var name: String { (batch ? "Batch " : "Reader Probe ") + String(token.suffix(12)) }
    private var origin: String { "http://127.0.0.1:\(batch ? 18741 : 18757)/source.js" }

    init(_ request: String) throws {
        let parts = request.components(separatedBy: ":")
        guard parts.count == 3, ["batch", "reader"].contains(parts[0]),
              let id = UUID(uuidString: parts[1]), ["initial", "empty", "seed"].contains(parts[2]) else { throw Refused() }
        batch = parts[0] == "batch"
        token = id.uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        baseline = parts[2]
    }

    private static func digest(_ body: String) -> String {
        SHA256.hash(data: Data(body.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // Only the generated name and (for the reader) two occurrences of the
    // source key may differ from the fixed script served by LocalImageServer.
    private func matchesScript(_ body: String) -> Bool {
        let marker = String(token.suffix(12))
        var parts = body.components(separatedBy: name)
        guard parts.count == 2 else { return false }
        var normalized = parts.joined(separator: String(name.dropLast(marker.count)) + String(repeating: "0", count: 12))
        if !batch {
            parts = normalized.components(separatedBy: key)
            guard parts.count == 3 else { return false }
            normalized = parts.joined(separator: "nkr" + String(repeating: "0", count: 20))
        }
        let expected = batch ? "a4f64647a18bc50584617905d4c959adf4d42ad97c46d96b6a0cf3151f7927b1"
                             : "b0687bc50fd8bda2cd337a6206e02d612bb85652d37bea13a08dd8e112a58843"
        return Self.digest(normalized) == expected
    }

    private func parse(_ json: String) throws -> Inventory {
        guard let rows = try JSONValue.parse(json).array, rows.count <= 5 else { throw Refused() }
        var result: Inventory = [:]
        let fields: Set<String> = ["key", "name", "type", "version", "enabled", "body", "sha256", "origin",
                                   "attribution", "indexAttribution", "indexUrl", "warnings"]
        for row in rows {
            guard case .object(let object) = row else { throw Refused() }
            let names = Set(object.entries.map { $0.0 })
            guard names.count == object.entries.count, names.isSubset(of: fields),
                  row["attribution"] == nil || row["attribution"] == .object(OrderedObject()),
                  row["indexAttribution"] == nil || row["indexAttribution"] == .object(OrderedObject()),
                  row["warnings"] == nil || row["warnings"] == .array([]),
                  case .string(let id)? = row["key"], result[id] == nil,
                  case .string(let type)? = row["type"], case .string(let title)? = row["name"],
                  case .string(let address)? = row["origin"], case .string(let body)? = row["body"],
                  row["version"] == .string("1.0.0"), row["enabled"] == .bool(true),
                  row["indexUrl"] == nil || row["indexUrl"] == .string("") else { throw Refused() }
            let hash = Self.digest(body)
            guard row["sha256"] == .string(hash) else { throw Refused() }
            if id == key {
                guard type == "comic", title == name, address == origin, matchesScript(body) else { throw Refused() }
            }
            result[id] = Identity(type, title, hash, origin: address)
        }
        return result
    }

    private func check(_ inventory: Inventory, launching: Bool, failures: [String: String] = [:],
                       seed: Inventory = SourceFixtureCheck.seed) throws -> String {
        guard failures.isEmpty else { throw Refused() }
        var original = inventory
        if original.removeValue(forKey: key) != nil, launching && baseline == "initial" { throw Refused() }
        if original.isEmpty, baseline != "seed" { return inventory.isEmpty ? "empty" : "matched" }
        guard original == seed, baseline != "empty" else { throw Refused() }
        return "matched"
    }

    private func snapshot(_ root: URL) throws -> (json: String, inventory: Inventory) {
        // Only a genuinely missing entry in a readable directory is blank.
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        let matches = names.filter { $0.lowercased() == "plugins.json" }
        if matches.isEmpty { return ("[]", [:]) }
        guard matches == ["plugins.json"] else { throw Refused() }
        let url = root.appending(path: "plugins.json", directoryHint: .notDirectory)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw Refused() }
        let json = try String(contentsOf: url, encoding: .utf8)
        return (json, try parse(json))
    }

    @MainActor func restore(_ library: SourceLibrary, root: URL) async throws {
        do {
            guard root == library.core.host.store.root else { throw Refused() }
            let saved = try snapshot(root)
            _ = try check(saved.inventory, launching: true)
            // SourceLibrary.restore() would open the file a second time. Use
            // its same Core restore and refresh operations on the checked bytes.
            if !saved.inventory.isEmpty {
                let failures = try await library.core.restore(recordsJSON: saved.json)
                _ = try check(saved.inventory, launching: true, failures: failures)
            }
            await library.refresh()
            _ = try await verify(library, expected: saved.inventory)
        } catch { throw Refused() }
    }

    @MainActor private func verify(_ library: SourceLibrary, expected: Inventory? = nil) async throws -> String {
        let json = try await library.core.recordsJSON()
        let actual = try parse(json)
        let plugins = try await library.core.plugins()
        let disk = try snapshot(library.core.host.store.root).inventory
        guard actual == disk, expected == nil || actual == expected,
              plugins.count == actual.count, library.sources.count == plugins.count,
              Set(plugins) == Set(library.sources), Set(plugins.map(\.key)) == Set(actual.keys) else { throw Refused() }
        for row in plugins {
            guard let item = actual[row.key], row.enabled, row.version == "1.0.0",
                  row.name == item.name, row.origin == item.origin, row.type == item.type,
                  (row.indexUrl ?? "").isEmpty else { throw Refused() }
        }
        return try check(actual, launching: false, failures: library.restoreFailures)
    }

    /// The toolbar can bridge its button to UIKit without forwarding dynamic
    /// accessibility values. Keep this observer on the page, outside lazy rows.
    struct Status: ViewModifier {
        let library: SourceLibrary
        let busy: Bool

        @ViewBuilder func body(content: Content) -> some View {
            if let request = SourceFixtureCheck.request, let check = try? SourceFixtureCheck(request) {
                let input = InventoryInput(library, busy: busy)
                content.safeAreaInset(edge: .bottom, spacing: 0) {
                    // Replace just the receipt, never the list or its selection.
                    // A new input starts in checking even before its task runs.
                    Receipt(check: check, library: library, input: input)
                        .id(input)
                }
            } else { content }
        }
    }

    private struct InventoryInput: Hashable {
        let owner: ObjectIdentifier
        let rows: [PluginRecord]
        let failures: [String: String]
        let busy: Bool

        @MainActor init(_ library: SourceLibrary, busy: Bool) {
            self.busy = busy
            owner = ObjectIdentifier(library)
            rows = library.sources
            failures = library.restoreFailures
        }
    }

    private struct Receipt: View {
        let check: SourceFixtureCheck
        let library: SourceLibrary
        let input: InventoryInput
        @State private var status = "checking"

        var body: some View {
            Text(verbatim: status)
                .font(.caption.monospaced())
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(.bar)
                .accessibilityIdentifier("sources.fixture.inventory")
                .task {
                    status = "checking"
                    guard !input.busy else { return }
                    let next: String
                    do { next = try await check.verify(library) }
                    catch { next = "rejected" }
                    guard !Task.isCancelled, input == InventoryInput(library, busy: false) else { return }
                    status = next
                }
                .onDisappear { status = "checking" }
        }
    }
}

/// In-memory negative controls. This entry never opens a profile, starts Core
/// or runs any of the artificial records.
struct SourceFixtureSelfTest: App {
    var body: some Scene {
        WindowGroup {
            Text((try? SourceFixtureCheck.exercise()) == true ? "matched" : "rejected")
                .accessibilityIdentifier("fixtureCheck")
        }
    }
}

extension SourceFixtureCheck {
    fileprivate static func exercise() throws -> Bool {
        let id = "12345678-1234-4567-8234-123456789abc"
        let initial = try Self("batch:\(id):initial")
        let cleanup = try Self("batch:\(id):seed")
        let fake = seed.mapValues { Identity($0.type, $0.name, digest($0.name)) }
        func row(_ key: String, _ item: Identity, body: String? = nil) -> JSONValue {
            .object(OrderedObject([("key", .string(key)), ("name", .string(item.name)),
                ("type", .string(item.type)), ("version", .string("1.0.0")), ("origin", .string(item.origin)),
                ("enabled", .bool(true)), ("body", .string(body ?? item.name)), ("sha256", .string(item.digest))]))
        }
        let rows = fake.map { row($0.key, $0.value) }
        let json = JSONValue.array(rows).jsonText
        let parsed = try initial.parse(json)
        let extra = row("additional", Identity("comic", "Other", digest("Other")))
        guard let first = rows.first,
              try initial.check(initial.parse("[]"), launching: true) == "empty",
              try initial.check(parsed, launching: true, seed: fake) == "matched",
              (try? initial.check(parsed, launching: true)) == nil,
              (try? initial.check(parsed, launching: false, failures: ["video_probe": "failed"], seed: fake)) == nil,
              (try? initial.parse("")) == nil, (try? initial.parse("null")) == nil,
              (try? initial.parse(JSONValue.array(rows + [first]).jsonText)) == nil,
              (try? initial.check(initial.parse(JSONValue.array(rows + [extra]).jsonText), launching: true, seed: fake)) == nil,
              (try? initial.check(initial.parse(JSONValue.array(Array(rows.dropLast())).jsonText), launching: true, seed: fake)) == nil
        else { return false }
        for key in ["video_probe", "novel_probe"] {
            guard case .object(var altered)? = rows.first(where: { $0["key"] == .string(key) }) else { return false }
            let others = rows.filter { $0["key"] != .string(key) }
            let mutations: [(String, JSONValue)] = [("origin", .string("https://example.invalid/")),
                                         ("enabled", .bool(false)), ("body", .string("forged")),
                                         ("sha256", .string(digest("forged"))), ("key", .string("localbatch")),
                                         ("version", .string("2")), ("type", .string("comic"))]
            for (field, replacement) in mutations {
                var changed = altered
                changed.entries.removeAll { $0.0 == field }
                changed.entries.append((field, replacement))
                let bad = JSONValue.array(others + [.object(changed)]).jsonText
                if let value = try? initial.parse(bad), (try? initial.check(value, launching: true, seed: fake)) != nil { return false }
            }
            altered.entries.append(("origin", .string("file")))
            if (try? initial.parse(JSONValue.array(others + [.object(altered)]).jsonText)) != nil { return false }
        }
        let script = """
        class LocalBatch extends ComicSource {
            name = "\(initial.name)"
            key = "localbatch"
            version = "1.0.0"
            minAppVersion = "1.0.0"
            search = { load: async (keyword, options, page) => ({ comics: [], maxPage: 1 }) }
        }
        """
        func withBatch(_ name: String, _ origin: String, _ body: String) -> String {
            let item = Identity("comic", name, digest(body), origin: origin)
            return JSONValue.array(rows + [row("localbatch", item, body: body)]).jsonText
        }
        let owned = try cleanup.parse(withBatch(initial.name, initial.origin, script))
        guard (try? initial.check(owned, launching: true, seed: fake)) == nil,
              try cleanup.check(owned, launching: true, seed: fake) == "matched",
              (try? cleanup.parse(withBatch("Batch", initial.origin, script))) == nil,
              (try? cleanup.parse(withBatch(initial.name, initial.origin + "?wrong", script))) == nil,
              (try? cleanup.parse(withBatch(initial.name, initial.origin, script + " "))) == nil else { return false }
        return true
    }
}
#endif
