import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Beta default home, explicit choices and library isolation")
struct TideBetaHomeDefaultTests {
    private let files = FileManager.default

    private func library() throws -> URL {
        let url = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func beta(_ directory: URL) -> TideInterfaceStore {
        TideInterfaceStore(directory: directory, homeDefault: .officialBeta)
    }

    private func put(_ bytes: Data, _ name: String, in directory: URL) throws {
        let file = directory.appending(path: name)
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: file)
    }

    private func snapshot(_ directory: URL) throws -> [String: Data] {
        let entries = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])
        var result: [String: Data] = [:]
        for entry in entries {
            let name = entry.lastPathComponent
            if try entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                for (path, bytes) in try snapshot(entry) { result[name + "/" + path] = bytes }
            } else {
                result[name] = try Data(contentsOf: entry)
            }
        }
        return result
    }

    @Test func onlyPackagedBetaVersionSelectsPolicy() {
        let policy = TideInterfaceLaunch.HomeDefault.forReleaseVersion
        #expect(policy("0.5.2-beta.2") == .officialBeta)
        #expect(policy("12.0.31-beta.12") == .officialBeta)
        for version in [nil, "0.5.2", "0.5.2-rc.1", "v0.5.2-beta.2", "0.5.2-beta",
                        "0.5-beta.2", "0..2-beta.2", "0.5.2-beta.", "0.5.2-beta.2-extra",
                        "0.5.2-beta.2\n", "0.5.2-beta.２"] as [String?] {
            #expect(policy(version) == .original)
        }
    }

    @Test func freshBetaAndUntouched38UpgradeUseBuiltinWithoutPublishing() throws {
        for upgrade in [false, true] {
            let root = try library()
            defer { try? files.removeItem(at: root) }
            let directory = root.appending(path: "Interface")
            let unrelated = root.appending(path: "other-library-data")
            if upgrade {
                try Data("keep".utf8).write(to: unrelated)
                // Build 38's untouched startup reads the Interface folder but does not create it.
                #expect(TideInterfaceStore(directory: directory).active == nil)
                #expect(!files.fileExists(atPath: directory.path))
            }

            let store = beta(directory)
            #expect(store.active == store.official && store.active?.id == "official.tide")
            #expect(store.versions.isEmpty && store.history.isEmpty && store.userTexts.isEmpty)
            #expect(store.authorization.records.isEmpty && store.authorization.events.isEmpty)
            let entries = try files.contentsOfDirectory(atPath: directory.path)
            #expect(entries == ["home-selection-v1"])
            let marker = directory.appending(path: "home-selection-v1")
            try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100_000)], ofItemAtPath: marker.path)
            let before = try marker.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            #expect(before != nil)
            #expect(beta(directory).active == store.official)
            #expect(try marker.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == before)
            if upgrade { #expect(try Data(contentsOf: unrelated) == Data("keep".utf8)) }
        }
    }

    @Test func betaDefaultSurvivesDraftOnlyOrImportOnlyOnDisk() throws {
        for importOnly in [false, true] {
            let root = try library()
            defer { try? files.removeItem(at: root) }
            let directory = root.appending(path: "Interface")
            let store = beta(directory)
            let custom = try store.copy(store.official, name: "只准备，不应用")
            if importOnly {
                try store.importText(store.exportText(custom), apply: false)
            } else {
                try store.saveDraft(custom)
            }
            let before = try snapshot(directory)
            #expect(before["active.json"] == nil && before["active.previous.json"] == nil)
            #expect(before["home-selection-v1"] != nil)
            #expect(before.keys.contains(where: { $0.hasPrefix("texts/") }) == importOnly)
            #expect((before["draft.json"] != nil) == !importOnly)
            let reopened = beta(directory)
            #expect(reopened.active == reopened.official)
            #expect(reopened.draft == (importOnly ? nil : custom))
            #expect(reopened.userTexts == (importOnly ? [custom] : []))
            #expect(reopened.versions.isEmpty && reopened.history.isEmpty)
            #expect(reopened.authorization.records.isEmpty && reopened.authorization.events.isEmpty)
            #expect(try snapshot(directory) == before)
        }
    }

    @Test func betaStableBetaKeepsTheMarkerButDoesNotActivateItInStable() throws {
        let root = try library()
        defer { try? files.removeItem(at: root) }
        let directory = root.appending(path: "Interface")
        let first = beta(directory)
        let draft = try first.copy(first.official, name: "跨渠道保留草稿")
        try first.saveDraft(draft)
        let before = try snapshot(directory)
        let stable = TideInterfaceStore(directory: directory, homeDefault: .forReleaseVersion("0.5.2"))
        #expect(stable.active == nil && stable.draft == draft)
        #expect(try snapshot(directory) == before)
        let reopened = beta(directory)
        #expect(reopened.active == reopened.official && reopened.draft == draft)
        #expect(try snapshot(directory) == before)
        reopened.restoreLegacyHome()
        let restored = try snapshot(directory)
        #expect(restored["draft.json"] == before["draft.json"])
        #expect(restored["home-selection-v1"] != before["home-selection-v1"])
        #expect(TideInterfaceStore(directory: directory).active == nil)
        #expect(beta(directory).active == nil)
        #expect(try snapshot(directory) == restored)
    }

    @Test func shipped38RestoresWithoutMarkerAndRemainsOnOriginalHome() throws {
        let root = try library()
        defer { try? files.removeItem(at: root) }
        // Build 38 restores by deleting only active.json and active.previous.json.
        // With no prior application, all that remains is the folder created by its journal.
        let empty = root.appending(path: "previously-restored")
        try files.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(beta(empty).active == nil)
        #expect(try files.contentsOfDirectory(atPath: empty.path).isEmpty)

        let directory = root.appending(path: "draft-only")
        let old = TideInterfaceStore(directory: directory)
        let draft = try old.copy(old.official, name: "未应用草稿")
        try old.saveDraft(draft)
        let cold = beta(directory)
        #expect(cold.active == nil && cold.draft == draft)
        #expect(!files.fileExists(atPath: directory.appending(path: "home-selection-v1").path))
    }

    @Test func explicitHomeSurvivesRestartAndDoesNotChangeOtherLibraryOrStableDefault() throws {
        let root = try library()
        defer { try? files.removeItem(at: root) }
        let a = root.appending(path: "A/Interface")
        let b = root.appending(path: "B/Interface")
        let stable = root.appending(path: "stable/Interface")
        #expect(TideInterfaceStore(directory: stable).active == nil)
        #expect(!files.fileExists(atPath: stable.path))

        let first = beta(a)
        let second = beta(b)
        let draft = try first.copy(first.official, name: "资料库 A 的草稿")
        try first.saveDraft(draft)
        #expect(beta(a).active == first.official)
        first.restoreLegacyHome()
        #expect(first.lastError == nil && first.active == nil)
        #expect(beta(a).active == nil && beta(a).draft == draft)
        #expect(beta(b).active == second.official && beta(b).draft == nil)
        #expect(TideInterfaceStore(directory: b).active == nil)
        #expect(beta(b).active == second.official)
    }

    @Test func explicitSelectionsAndRollbackAreNotReplacedByDefault() throws {
        let root = try library()
        defer { try? files.removeItem(at: root) }
        let directory = root.appending(path: "Interface")
        let old = TideInterfaceStore(directory: directory)
        let custom = try old.copy(old.official, name: "已选择")
        try old.apply(custom)
        let store = beta(directory)
        #expect(store.active == custom)
        let version = try #require(store.versions.first?.id)
        try store.apply(store.official)
        #expect(TideInterfaceStore(directory: directory).active == store.official)
        try store.rollback(to: version)
        #expect(beta(directory).active == custom)
        store.remove(custom)
        #expect(beta(directory).active == nil)
    }

    @Test func explicitPublishReplacesBetaMarkerAndOldRestoreWithHistoryAlsoWins() throws {
        let root = try library()
        defer { try? files.removeItem(at: root) }
        let directory = root.appending(path: "Interface")
        let marker = directory.appending(path: "home-selection-v1")
        let store = beta(directory)
        let oldMarker = try Data(contentsOf: marker)
        try store.apply(store.official)
        #expect(!files.fileExists(atPath: marker.path))
        #expect(beta(directory).active == store.official)
        // Simulate an older build leaving a beta marker behind but restoring Original.
        try put(oldMarker, "home-selection-v1", in: directory)
        try files.removeItem(at: directory.appending(path: "active.json"))
        #expect(beta(directory).active == nil)
        #expect(try Data(contentsOf: marker) == oldMarker)
    }

    @Test func build38CannotRecordRestoreOfAnImplicitDefaultWithoutActiveFiles() throws {
        let root = try library()
        defer { try? files.removeItem(at: root) }
        let directory = root.appending(path: "Interface")
        let store = beta(directory)
        let before = try snapshot(directory)
        #expect(before["active.json"] == nil && before["active.previous.json"] == nil)
        #expect(before["home-selection-v1"] != nil)
        // Build 38's completed restore is equivalent to deleting only the two pointers.
        // No pointers were written by the default, so there is nothing for 38 to delete.
        for name in ["active.previous.json", "active.json"] {
            let path = directory.appending(path: name)
            if files.fileExists(atPath: path.path) { try files.removeItem(at: path) }
        }
        #expect(try snapshot(directory) == before)
        #expect(beta(directory).active == store.official)
    }

    @Test func failedExplicitRestoreAndPublishKeepBetaDefaultAndDraft() throws {
        let root = try library()
        defer { try? files.removeItem(at: root) }
        let directory = root.appending(path: "Interface")
        let store = beta(directory)
        let draft = try store.copy(store.official, name: "尚未提交")
        try store.saveDraft(draft)
        let before = try snapshot(directory)
        store.beforeStorageStep = { step in
            if step == "commit" { throw CocoaError(.fileWriteNoPermission) }
        }
        store.restoreLegacyHome()
        #expect(store.lastError != nil && store.active == store.official)
        #expect(try snapshot(directory) == before)
        #expect(throws: TidePageFailure.self) { try store.commitDraft() }
        #expect(try snapshot(directory) == before)
        let reopened = beta(directory)
        #expect(reopened.active == reopened.official && reopened.draft == draft)
        #expect(reopened.versions.isEmpty && reopened.history.isEmpty)
        #expect(try snapshot(directory) == before)
    }

    @Test func interruptedOriginalHomeRestoreRollsBackTheMarker() throws {
        let root = try library()
        defer { try? files.removeItem(at: root) }
        let directory = root.appending(path: "Interface")
        let store = beta(directory)
        let draft = try store.copy(store.official, name: "故障前的草稿")
        try store.saveDraft(draft)
        let before = try snapshot(directory)
        store.beforeStorageStep = { step in
            if step == "commit" || step == "rollback" { throw CocoaError(.fileWriteNoPermission) }
        }
        store.restoreLegacyHome()
        #expect(store.recoveryRequired && store.active == store.official)
        let interrupted = try snapshot(directory)
        #expect(interrupted["application-v1.undo"] != nil)
        #expect(interrupted["draft.json"] == before["draft.json"])
        let reopened = beta(directory)
        #expect(!reopened.recoveryRequired && reopened.recoveryNote != nil)
        #expect(reopened.active == reopened.official && reopened.draft == draft)
        #expect(try snapshot(directory) == before)
        reopened.restoreLegacyHome()
        #expect(beta(directory).active == nil)
    }

    @Test func corruptionNeverTurnsAppDefaultIntoRecovery() throws {
        let root = try library()
        defer { try? files.removeItem(at: root) }
        for name in ["home-selection-v1", "active.json", "draft.json", "application-v1.undo", "authorizations/records.json"] {
            let directory = root.appending(path: UUID().uuidString)
            // Start with a real beta marker except when it is itself the damaged file.
            if name != "home-selection-v1" { #expect(beta(directory).active != nil) }
            let bad = Data("damaged".utf8)
            try put(bad, name, in: directory)
            let reopened = beta(directory)
            #expect(reopened.active == nil)
            #expect(name != "application-v1.undo" || reopened.recoveryRequired)
            #expect(try Data(contentsOf: directory.appending(path: name)) == bad)
        }

        let fallback = root.appending(path: "previous")
        let store = beta(fallback)
        let custom = try store.copy(store.official, name: "可恢复前版")
        try store.apply(custom)
        try store.apply(store.official)
        try put(Data("damaged".utf8), "active.json", in: fallback)
        let reopened = beta(fallback)
        #expect(reopened.active == custom && reopened.recoveryNote != nil)
    }

    @Test func readOnlyLibraryDoesNotStartAnUncommittedDefault() throws {
        let root = try library()
        defer {
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? files.removeItem(at: root)
        }
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        // Fail clearly if this suite runs as a user with filesystem permission bypass.
        try #require(!files.isWritableFile(atPath: root.path))
        let directory = root.appending(path: "Interface")
        let store = beta(directory)
        #expect(store.active == nil && store.lastError != nil)
        #expect(try files.contentsOfDirectory(atPath: root.path).isEmpty)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        #expect(beta(directory).active == store.official)
    }

    @Test func betaCannotUseOrConsumeGrantsForAnOfficialVariant() throws {
        let root = try library()
        defer { try? files.removeItem(at: root) }
        let directory = root.appending(path: "Interface")
        let store = beta(directory)
        var requesting = store.official
        requesting.main.capabilities = [.init(id: "extra", kind: .data, purpose: "测试授权")]
        try TideInterfaceCodec.validate(requesting)
        store.authorize(requesting, capabilityID: "extra", decision: .once, detail: "测试")
        #expect(store.pendingDiagnostics(requesting).isEmpty)
        let records = store.authorization.records
        let events = store.authorization.events
        #expect(throws: TidePageFailure.self) { try TideInterfaceStore.validateBetaDefault(requesting) }
        #expect(store.authorization.records == records && store.authorization.events == events)
        #expect(store.pendingDiagnostics(requesting).isEmpty)
        #expect(store.active == store.official)
        let before = try snapshot(directory)
        let reopened = beta(directory)
        #expect(reopened.active == store.official)
        #expect(reopened.authorization.records.isEmpty)
        #expect(reopened.authorization.events == events)
        #expect(reopened.pendingDiagnostics(requesting).count == 1)
        #expect(try snapshot(directory) == before)
    }
}
