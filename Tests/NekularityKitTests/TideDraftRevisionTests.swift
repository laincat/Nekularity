import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Draft revision checks at the store boundary")
struct TideDraftRevisionTests {
    private func root() -> URL { FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }

    @Test func staleEditorsCannotSaveDiscardOrCommitEvenAfterIdenticalRecreation() throws {
        let directory = root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let original = try store.copy(store.official, name: "Original")
        var updated = original
        updated.name = "Updated"
        let first = try store.saveDraft(original, expecting: nil)
        let second = try store.saveDraft(updated, expecting: first)
        #expect(throws: TidePageFailure.self) { try store.saveDraft(original, expecting: first) }
        #expect(throws: TidePageFailure.self) { try store.discardDraft(expecting: first) }
        #expect(throws: TidePageFailure.self) { try store.commit(updated, expectingDraft: first) }
        #expect(throws: TidePageFailure.self) { try store.saveDraft(original) }
        #expect(store.active == nil && store.draft == updated)
        try store.discardDraft(expecting: second)
        #expect(throws: TidePageFailure.self) { try store.saveDraft(updated, expecting: second) }
        let third = try store.saveDraft(updated, expecting: nil)
        #expect(third != second)
        #expect(throws: TidePageFailure.self) { try store.commit(updated, expectingDraft: second) }
        #expect(store.versions.isEmpty && store.history.isEmpty)
        let cold = TideInterfaceStore(directory: directory)
        #expect(cold.draft == updated && cold.active == nil)
        #expect(throws: TidePageFailure.self) { try cold.discardDraft(expecting: third) }
        let revision = try #require(cold.draftRevision)
        try cold.commit(original, expectingDraft: revision)
        let saved = TideInterfaceStore(directory: directory)
        #expect(saved.draft == nil && saved.active == original)
    }

    @Test func anotherStoreCannotReplaceIdenticalNewerDiskContents() throws {
        let directory = root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = TideInterfaceStore(directory: directory)
        let draft = try first.copy(first.official)
        let version = try first.saveDraft(draft, expecting: nil)
        let other = TideInterfaceStore(directory: directory)
        let otherVersion = try #require(other.draftRevision)
        try other.discardDraft(expecting: otherVersion)
        try other.saveDraft(draft)
        #expect(throws: TidePageFailure.self) { try first.discardDraft(expecting: version) }
        #expect(throws: TidePageFailure.self) { try first.saveDraft(draft, expecting: version) }
        #expect(throws: TidePageFailure.self) { try first.commit(draft, expectingDraft: version) }
        let cold = TideInterfaceStore(directory: directory)
        #expect(cold.draft == draft && cold.active == nil)
    }

    @Test func unrelatedEditorNeverOwnsTheDraftEvenIfContentsMatch() throws {
        let directory = root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let a = try store.copy(store.official, name: "A")
        let b = try store.copy(store.official, name: "B")
        let revision = try store.saveDraft(a, expecting: nil)
        #expect(throws: TidePageFailure.self) { try store.saveDraft(b, expecting: revision) }
        #expect(throws: TidePageFailure.self) { try store.commit(b, expectingDraft: revision) }
        try store.commit(a, expectingDraft: nil)
        #expect(store.draftRevision == revision && store.draft == a)
        try store.commit(b, replacingDraft: a)
        let cold = TideInterfaceStore(directory: directory)
        #expect(cold.draft == a && cold.active == b)
    }

    @Test func failedSaveAndDiscardKeepTheLiveRevisionAndCanRetry() throws {
        let directory = root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TideInterfaceStore(directory: directory)
        let draft = try store.copy(store.official)
        let revision = try store.saveDraft(draft, expecting: nil)
        let file = directory.appending(path: "draft.json")
        let before = try Data(contentsOf: file)
        #expect(try TideInterfaceCodec.decode(before) == draft)
        store.beforeStorageStep = { _ in throw CocoaError(.fileWriteNoPermission) }
        #expect(throws: CocoaError.self) { try store.saveDraft(draft, expecting: revision) }
        #expect(throws: CocoaError.self) { try store.discardDraft(expecting: revision) }
        #expect(store.draft == draft && store.draftRevision == revision)
        #expect(try Data(contentsOf: file) == before)
        #expect(TideInterfaceStore(directory: directory).draft == draft)
        store.beforeStorageStep = nil
        try store.discardDraft(expecting: revision)
        #expect(store.draft == nil && store.draftRevision == nil)
        #expect(TideInterfaceStore(directory: directory).draft == nil)
    }

    @Test func oldDraftFormatsCanBeEditedButUnreadableBytesAreProtected() throws {
        let directory = root()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "draft.json")
        var page = TidePageCodec.official()
        page.id = "user.legacy"
        let migrated = try TideInterfaceCodec.migrate(page)
        for bytes in [try TidePageCodec.encode(page), try TideInterfaceCodec.encodeLegacyV2(migrated),
                      try TideInterfaceCodec.encode(migrated)] {
            try bytes.write(to: file, options: .atomic)
            let store = TideInterfaceStore(directory: directory)
            let version = try #require(store.draftRevision)
            var text = try #require(store.draft)
            text.name = "Saved"
            try store.saveDraft(text, expecting: version)
            #expect(TideInterfaceStore(directory: directory).draft == text)
        }
        let malformed = Data("damaged draft".utf8)
        try malformed.write(to: file, options: .atomic)
        let store = TideInterfaceStore(directory: directory)
        #expect(store.lastError != nil)
        #expect(throws: TidePageFailure.self) { try store.saveDraft(migrated) }
        #expect(try Data(contentsOf: file) == malformed)
    }
}
