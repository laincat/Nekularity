import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Durable interface application and recovery")
struct TideInterfaceTransactionTests {
    private func root() -> URL { FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }

    /// Compare real file names and bytes, including previous, draft and history.
    private func files(_ directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey]) {
            if try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                for (name, data) in try files(file) { result[file.lastPathComponent + "/" + name] = data }
            } else {
                result[file.lastPathComponent] = try Data(contentsOf: file)
            }
        }
        return result
    }

    @Test func everyFailedStepRestoresExactFilesAndLeavesOnceForRetry() throws {
        for stage in ["journal", "user", "previous", "version", "history", "draft.delete", "active", "commit"] {
            let directory = root()
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = TideInterfaceStore(directory: directory)
            try store.apply(store.official)
            let old = try store.copy(store.official, name: "Initial")
            try store.apply(old)
            var next = old
            next.name = "Replacement"
            next.main.capabilities = [TideCapabilityRequest(id: "read", kind: .data, purpose: "Fixture")]
            let revision = try store.saveDraft(next, expecting: nil)
            store.authorize(next, capabilityID: "read", decision: .once, detail: "fixture")
            let original = try files(directory)
            let oldVersions = store.versions
            let oldHistory = store.history
            var reached = false
            store.beforeStorageStep = { step in
                if stage == step { reached = true; throw CocoaError(.fileWriteOutOfSpace) }
            }
            #expect(throws: TidePageFailure.self) { try store.commit(next, expectingDraft: revision) }
            #expect(reached)
            #expect(store.lastError != nil)
            #expect(store.active == old && store.draft == next && store.draftRevision == revision)
            #expect(store.userTexts == [old])
            #expect(store.versions == oldVersions && store.history == oldHistory)
            #expect(store.pendingDiagnostics(next).isEmpty)
            #expect(try files(directory) == original)
            let cold = TideInterfaceStore(directory: directory)
            #expect(cold.active == old && cold.draft == next)
            #expect(cold.userTexts == [old])
            #expect(cold.versions.count == 2 && cold.history.count == 2)
            // The current opening still holds its claim. Cold readers never inherit it.
            #expect(cold.pendingDiagnostics(next).count == 1)
            store.beforeStorageStep = nil
            try store.commit(next, expectingDraft: revision)
            #expect(store.pendingDiagnostics(next).count == 1)
            let saved = TideInterfaceStore(directory: directory)
            #expect(saved.active == next && saved.userTexts == [next])
            #expect(saved.draft == nil && saved.versions.count == 3 && saved.history.count == 3)
            #expect(saved.lastError == nil)
        }
    }

    @Test func unfinishedRollbackIsRecoveredBeforeOpeningAnyNewState() throws {
        let directory = root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let old = try store.copy(store.official, name: "Before")
        let new = try store.copy(store.official, name: "After")
        try store.apply(old)
        try store.saveDraft(new)
        let original = try files(directory)
        store.beforeStorageStep = { step in
            if step == "commit" || step == "rollback" { throw CocoaError(.fileWriteNoPermission) }
        }
        #expect(throws: TidePageFailure.self) { try store.commitDraft() }
        #expect(store.recoveryRequired)
        #expect(store.active == old && store.draft == new)
        #expect(throws: TidePageFailure.self) { try store.apply(new) }
        #expect(throws: TidePageFailure.self) { try store.saveDraft(old) }
        let recovered = TideInterfaceStore(directory: directory)
        #expect(!recovered.recoveryRequired && recovered.recoveryNote != nil)
        #expect(recovered.active == old && recovered.draft == new)
        #expect(recovered.userTexts == [old])
        #expect(try files(directory) == original)
        let again = TideInterfaceStore(directory: directory)
        #expect(again.active == old && again.draft == new)
        try again.commitDraft()
        let cold = TideInterfaceStore(directory: directory)
        #expect(cold.active == new && cold.draft == nil)
        #expect(cold.versions.count == 2 && cold.history.count == 2)
    }

    @Test func partialRollbackCanResumeWithoutDuplicatingHistory() throws {
        let directory = root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let before = try store.copy(store.official, name: "Before")
        let after = try store.copy(store.official, name: "After")
        try store.apply(before)
        try store.saveDraft(after)
        let original = try files(directory)
        var steps = 0
        store.beforeStorageStep = { step in
            if step == "commit" { throw CocoaError(.fileWriteOutOfSpace) }
            if step == "rollback.file" {
                steps += 1
                if steps == 3 { throw CocoaError(.fileWriteNoPermission) }
            }
        }
        #expect(throws: TidePageFailure.self) { try store.commitDraft() }
        #expect(steps == 3 && store.recoveryRequired)
        let recovered = TideInterfaceStore(directory: directory)
        #expect(recovered.active == before && recovered.draft == after)
        #expect(recovered.versions.count == 1 && recovered.history.count == 1)
        #expect(try files(directory) == original)
    }

    @Test func unreadableJournalNeverExposesUncommittedActiveOrOverwritesEvidence() throws {
        let directory = root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        try store.apply(store.official)
        let journal = directory.appending(path: "application-v1.undo")
        try Data("broken".utf8).write(to: journal, options: .atomic)
        let original = try files(directory)
        let cold = TideInterfaceStore(directory: directory)
        #expect(cold.active == nil && cold.recoveryRequired && cold.lastError != nil)
        #expect(throws: TidePageFailure.self) { try cold.apply(cold.official) }
        #expect(try files(directory) == original)
    }

    @Test func conflictingRecoveryLeavesNewerFilesUntouchedAndDoesNotOpenCandidate() throws {
        let directory = root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let old = try store.copy(store.official, name: "Before")
        let next = try store.copy(store.official, name: "After")
        try store.apply(old)
        try store.saveDraft(next)
        store.beforeStorageStep = { step in
            if step == "commit" || step == "rollback" { throw CocoaError(.fileWriteNoPermission) }
        }
        #expect(throws: TidePageFailure.self) { try store.commitDraft() }
        let different = try TideInterfaceCodec.encode(old)
        try different.write(to: directory.appending(path: "draft.json"), options: .atomic)
        let before = try files(directory)
        let cold = TideInterfaceStore(directory: directory)
        #expect(cold.recoveryRequired && cold.lastError != nil)
        #expect(cold.active == nil && cold.userTexts.isEmpty)
        #expect(throws: TidePageFailure.self) { try cold.importText(different) }
        cold.restoreLegacyHome()
        cold.remove(next)
        cold.cleanupHistory(reference: .distantFuture)
        #expect(try files(directory) == before)
    }

    @Test func initialApplicationAndImportFailuresCannotCreateAnActiveOrOrphanText() throws {
        let directory = root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let first = try store.copy(store.official, name: "One")
        let second = try store.copy(store.official, name: "Two")
        let data = try store.exportText(first)
        let package = try store.exportPackage([first, second])
        store.beforeStorageStep = { if $0 == "history" { throw CocoaError(.fileWriteOutOfSpace) } }
        #expect(throws: TidePageFailure.self) { try store.importText(data, apply: true) }
        #expect(throws: TidePageFailure.self) { try store.importPackage(package, apply: true) }
        let empty = TideInterfaceStore(directory: directory)
        #expect(empty.active == nil && empty.userTexts.isEmpty)
        #expect(empty.versions.isEmpty && empty.history.isEmpty)
        store.beforeStorageStep = nil
        try store.importPackage(package, apply: true)
        let cold = TideInterfaceStore(directory: directory)
        #expect(cold.active == first && cold.userTexts.count == 2)
        #expect(cold.versions.count == 1 && cold.history.count == 1)
    }

    @Test func activeRemovalAndRestoringLegacyHomeReportFailureAndRemainRetryable() throws {
        let directory = root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        try store.apply(store.official)
        let target = try store.copy(store.official, name: "Saved")
        try store.apply(target)
        try store.saveDraft(target)
        let original = try files(directory)
        store.beforeStorageStep = { if $0 == "active" { throw CocoaError(.fileWriteNoPermission) } }
        store.remove(target)
        #expect(store.lastError != nil && store.active == target && store.userTexts == [target])
        #expect(try files(directory) == original)
        store.restoreLegacyHome()
        #expect(store.lastError != nil && store.active == target)
        #expect(try files(directory) == original)
        store.beforeStorageStep = nil
        store.restoreLegacyHome()
        #expect(store.lastError == nil && store.active == nil)
        let cold = TideInterfaceStore(directory: directory)
        #expect(cold.active == nil && cold.draft == target && cold.userTexts == [target])
        cold.remove(target)
        #expect(TideInterfaceStore(directory: directory).userTexts.isEmpty)
    }
}
