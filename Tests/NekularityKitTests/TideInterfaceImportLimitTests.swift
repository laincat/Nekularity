import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Studio import byte limits")
struct TideInterfaceImportLimitTests {
    private let legacyLimit = 256 * 1024
    private let modernLimit = 1024 * 1024

    // JSON permits trailing whitespace. Keep the content valid on both sides
    // of each byte boundary, independent of field length and node limits.
    private func padded(_ json: Data, to count: Int) throws -> Data {
        try #require(json.count <= count)
        return json + Data(repeating: 0x20, count: count - json.count)
    }

    private func text(_ id: String) -> TideInterfaceText {
        let node = TideNode(id: "heading", kind: .header, title: "首页")
        let page = TideInterface(id: "home", name: "首页", nodes: [node])
        return TideInterfaceText(id: id, name: id, root: page.id, interfaces: [page])
    }

    @Test(arguments: [256 * 1024 + 1, 1024 * 1024])
    func validTextAndPackageAreImportedWithoutApplying(bytes: Int) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let draft = text("user.draft")
        let revision = try store.saveDraft(draft, expecting: nil)
        let single = text("user.single")
        let bundled = [text("user.first"), text("user.second")]
        let file = try padded(store.exportText(single), to: bytes)
        let package = try padded(store.exportPackage(bundled), to: bytes)
        let imported = try store.importText(file)
        let unpacked = try store.importPackage(package)
        #expect(imported == single)
        #expect(unpacked == bundled)
        #expect(store.draftRevision == revision)
        let cold = TideInterfaceStore(directory: directory)
        for reader in [store, cold] {
            #expect(Set(reader.userTexts) == Set([single] + bundled))
            #expect(reader.active == nil && reader.appliedTitle == "原首页")
            #expect(reader.draft == draft)
        }
    }

    @Test(arguments: [false, true])
    func oversizedImportsKeepTheActiveHomeAndDraft(customHome: Bool) throws {
        #expect(TideInterfaceText.maximumBytes == modernLimit)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let home = customHome ? text("user.home") : nil
        if let home { try store.apply(home) }
        let draft = text("user.draft")
        let revision = try store.saveDraft(draft, expecting: nil)
        let activeURL = directory.appending(path: "active.json")
        let draftURL = directory.appending(path: "draft.json")
        let activeBytes = try home.map { _ in try Data(contentsOf: activeURL) }
        let draftBytes = try Data(contentsOf: draftURL)
        let incoming = text("user.incoming")
        let file = try padded(store.exportText(incoming), to: modernLimit + 1)
        let package = try padded(store.exportPackage([incoming, text("user.extra")]), to: modernLimit + 1)
        let unreadText = TideInterfaceStore.importSizeFailure(package: false, alreadyRead: false)
        let unreadPackage = TideInterfaceStore.importSizeFailure(package: true, alreadyRead: false)
        #expect(unreadText.message == "界面文本超过 1 MiB 上限，未读取")
        #expect(unreadPackage.message == "界面包超过 1 MiB 上限，未读取")
        #expect(throws: TidePageFailure("界面文本超过 1 MiB 上限，已读取但未导入")) {
            try store.importText(file, apply: true)
        }
        #expect(throws: TidePageFailure("界面包超过 1 MiB 上限，已读取但未导入")) {
            try store.importPackage(package, apply: true)
        }
        if let activeBytes {
            #expect(try Data(contentsOf: activeURL) == activeBytes)
        } else {
            #expect(!FileManager.default.fileExists(atPath: activeURL.path))
        }
        #expect(try Data(contentsOf: draftURL) == draftBytes)
        #expect(store.draftRevision == revision)
        let cold = TideInterfaceStore(directory: directory)
        for reader in [store, cold] {
            #expect(reader.active == home && reader.draft == draft)
            #expect(reader.appliedTitle == (home?.name ?? "原首页"))
            #expect(reader.userTexts == (home.map { [$0] } ?? []))
        }
    }

    @Test(arguments: [2, 3])
    func invalidRootKeepsItsDiagnosticAtEverySize(version: Int) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let home = text("user.home")
        try store.apply(home)
        let draft = text("user.draft")
        let revision = try store.saveDraft(draft, expecting: nil)
        let activeURL = directory.appending(path: "active.json")
        let draftURL = directory.appending(path: "draft.json")
        let activeBytes = try Data(contentsOf: activeURL)
        let draftBytes = try Data(contentsOf: draftURL)

        var invalid = text("user.invalid")
        invalid.root = "missing"
        // The normal export validates before encoding, so build the invalid
        // wire document directly and verify the codec's reason independently.
        let json: Data
        if version == 2 { json = try TideInterfaceCodec.encodeLegacyV2(invalid) }
        else { json = try JSONEncoder().encode(invalid) }
        try #require(json.count < legacyLimit)
        let reason = TidePageFailure("入口界面 missing 不存在")
        for bytes in [json.count, legacyLimit + 1, modernLimit] {
            let file = try padded(json, to: bytes)
            #expect(throws: reason) { try TideInterfaceCodec.decode(file) }
            #expect(throws: reason) { try store.importText(file, apply: true) }
            #expect(store.active == home && store.draft == draft)
            #expect(store.draftRevision == revision && store.userTexts == [home])
            #expect(try Data(contentsOf: activeURL) == activeBytes)
            #expect(try Data(contentsOf: draftURL) == draftBytes)
        }
        let cold = TideInterfaceStore(directory: directory)
        #expect(cold.active == home && cold.draft == draft && cold.userTexts == [home])
    }

    @Test func upgradedV2AndLegacyPageWithExtraFieldsStillImport() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let modern = text("user.v2")
        let v2 = try padded(TideInterfaceCodec.encodeLegacyV2(modern), to: modernLimit)
        let upgraded = try store.importText(v2)
        #expect(upgraded == modern)

        // Extra top-level fields can also decode as a v2 shape. Its invalid
        // root must not prevent migration of the valid v1 pages.
        var page = TidePageCodec.official()
        page.id = "user.mixed"
        var data = try TidePageCodec.encode(page)
        try #require(data.first == 0x7b)
        data.insert(contentsOf: #""root":"missing","interfaces":[],"#.utf8, at: 1)
        let candidate = try JSONDecoder().decode(TideInterfaceText.self, from: data)
        #expect(throws: TidePageFailure.self) { try TideInterfaceCodec.validate(candidate) }
        let migrated = try store.importText(data)
        #expect(try TideInterfaceCodec.migrate(page) == migrated)
        #expect(store.active == nil && store.draft == nil)
    }

    @Test func manifestPreviewAtLimitAndOneByteOverPreservesExistingState() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let home = text("user.home")
        try store.apply(home)
        let draft = text("user.draft")
        let revision = try store.saveDraft(draft, expecting: nil)
        let activeURL = directory.appending(path: "active.json")
        let draftURL = directory.appending(path: "draft.json")
        let activeBytes = try Data(contentsOf: activeURL)
        let draftBytes = try Data(contentsOf: draftURL)

        let capability = TideCapabilityRequest(id: "local", kind: .data, purpose: "读取本地展示数据")
        let item = TideManifest(id: "theme", kind: .theme, name: "主题", version: "1", main: "说明",
                                capabilities: [capability])
        let manifest = TideManifestPackage(schemaVersion: 1, name: "清单", manifests: [item])
        let exact = try padded(TideManifestPackageCodec.encode(manifest), to: legacyLimit)
        let oversized = exact + Data([0x20])
        #expect(try store.readManifestPackage(exact) == manifest)
        // The extra JSON space changes only the byte count. Keep the public
        // codec's original error even when the App explains the read stage.
        let reason = TidePageFailure("清单文件超过 256 KB 限制")
        #expect(throws: reason) { try store.readManifestPackage(oversized) }
        #expect(throws: reason) { try store.importManifestPackage(oversized, replaceExistingDraft: true) }
        #expect(store.draftRevision == revision)
        #expect(try Data(contentsOf: activeURL) == activeBytes)
        #expect(try Data(contentsOf: draftURL) == draftBytes)
        let cold = TideInterfaceStore(directory: directory)
        for reader in [store, cold] {
            #expect(reader.active == home && reader.draft == draft)
            #expect(reader.userTexts == [home])
            #expect(reader.authorization.records.isEmpty && reader.authorization.events.isEmpty)
        }
    }

    @Test func manifestAndLegacyPageKeepTheirOwnLimits() throws {
        #expect(TideManifestPackage.maximumBytes == legacyLimit)
        #expect(TidePageDocument.maximumBytes == legacyLimit)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let item = TideManifest(id: "theme", kind: .theme, name: "主题", version: "1", main: "说明")
        let manifest = TideManifestPackage(schemaVersion: 1, name: "清单", manifests: [item])
        let list = try padded(TideManifestPackageCodec.encode(manifest), to: legacyLimit)
        #expect(try store.readManifestPackage(list) == manifest)
        var page = TidePageCodec.official()
        page.id = "user.legacy"
        let legacy = try padded(TidePageCodec.encode(page), to: legacyLimit)
        let migrated = try store.importText(legacy)
        #expect(migrated.id == page.id)
        #expect(throws: TidePageFailure("清单文件超过 256 KB 限制")) {
            try store.importManifestPackage(list + Data([0x20]))
        }
        #expect(throws: TidePageFailure("界面文件超过 256 KB 限制")) {
            try store.importText(legacy + Data([0x20]))
        }
        #expect(store.userTexts == [migrated])
        #expect(store.active == nil && store.draft == nil)
    }
}
