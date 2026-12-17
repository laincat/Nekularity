import Foundation
import Testing

@testable import NekularityKit

@Suite("ProfileStore")
@MainActor
struct ProfileStoreTests {
    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "profiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "profile-test-\(UUID().uuidString)")!
    }

    @Test("a fresh install gets one environment, and it is the open one")
    func firstLaunch() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProfileStore(support: root, defaults: defaults())
        #expect(store.profiles.count == 1)
        #expect(store.active.name == "默认环境")
        #expect(store.activeID == store.profiles[0].id)
    }

    @Test("each environment has its own directory and credential namespace")
    func separation() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProfileStore(support: root, defaults: defaults())
        let first = store.profiles[0]
        let second = try store.create(name: "小号")

        #expect(store.directory(for: first.id) != store.directory(for: second.id))
        let base = "synthetic." + UUID().uuidString
        #expect(store.credentialNamespace(for: first.id, base: base) == base + "." + first.id)
        #expect(store.credentialNamespace(for: second.id, base: base) == base + "." + second.id)
    }

    @Test func credentialOwnershipSurvivesReorderingAndCannotTransferAfterDeletion() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = defaults()
        let base = "synthetic." + UUID().uuidString
        let manifest = root.appending(path: "profiles.json")
        let binding = UUID()
        var owner = Profile(name: "A")
        owner.legacyCredentialBinding = binding
        let a = owner.id
        try JSONEncoder().encode([owner]).write(to: manifest)
        let receipt = #"{"owner":"\#(a)","binding":"\#(binding.uuidString)","replacements":{}}"#
        try Data(receipt.utf8).write(to: root.appending(path: "credential-ownership.json"))
        try Data(#"{"confirmed":["\#(a)"],"revoked":[]}"#.utf8).write(to: root.appending(path: "credential-revocations.json"))
        let initial = ProfileStore(support: root, defaults: prefs)
        let b = try initial.create(name: "B").id
        let reversed = try JSONEncoder().encode(Array(initial.profiles.reversed()))
        try reversed.write(to: manifest, options: .atomic)
        let again = ProfileStore(support: root, defaults: prefs)
        #expect(again.credentialNamespace(for: a, base: base) == base)
        #expect(again.credentialNamespace(for: b, base: base) == base + "." + b)
        again.activate(b)
        try again.remove(a)
        let next = try again.create(name: "A")
        #expect(again.credentialNamespace(for: next.id, base: base) == base + "." + next.id)
        try reversed.write(to: manifest, options: .atomic)
        let restored = ProfileStore(support: root, defaults: prefs)
        for suffix in ["", ".services", ".adapt", ".media", ".tmdb", ".bangumi"] {
            let retired = restored.credentialNamespace(for: a, base: base) + suffix
            #expect(retired != base + suffix && retired != base + "." + a + suffix)
            #expect(restored.credentialNamespace(for: b, base: base) + suffix == base + "." + b + suffix)
        }
    }

    @Test func unreadableReceiptBlocksDeletionAndLegacyAccess() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let base = "synthetic." + UUID().uuidString
        let receipt = root.appending(path: "credential-ownership.json")
        try FileManager.default.createDirectory(at: receipt, withIntermediateDirectories: true)
        let store = ProfileStore(support: root, defaults: defaults())
        let a = store.activeID
        let b = try store.create(name: "B")
        store.activate(b.id)
        #expect(throws: CoreError.self) { try store.remove(a) }
        #expect(store.profiles.count == 2 && store.mayNeedSignIn)
        #expect(store.credentialNamespace(for: a, base: base) != base)
    }

    @Test func duplicateRestoredIDsNeverClaimCredentials() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = defaults()
        let base = "synthetic." + UUID().uuidString
        let binding = UUID()
        var first = Profile(name: "A")
        first.legacyCredentialBinding = binding
        let duplicate = Profile(id: first.id, name: "B")
        let manifest = root.appending(path: "profiles.json")
        try JSONEncoder().encode([first, duplicate]).write(to: manifest)
        let receipt = #"{"owner":"\#(first.id)","binding":"\#(binding.uuidString)","replacements":{}}"#
        try Data(receipt.utf8).write(to: root.appending(path: "credential-ownership.json"))
        try Data(#"{"confirmed":["\#(first.id)"],"revoked":[]}"#.utf8).write(to: root.appending(path: "credential-revocations.json"))
        let store = ProfileStore(support: root, defaults: prefs)
        #expect(store.profiles.count == 1 && store.activeID != first.id && store.mayNeedSignIn)
        #expect(store.credentialNamespace(for: first.id, base: base) != base)
        #expect(store.credentialNamespace(for: store.activeID, base: base) != base)
    }

    @Test func replayedOrUnprovableDeletionCannotRewriteFiles() throws {
        for mode in ["stale", "broken", "missing", "empty", "legacy"] {
            let root = try temporary()
            defer { try? FileManager.default.removeItem(at: root) }
            let prefs = defaults()
            let store = ProfileStore(support: root, defaults: prefs)
            let a = store.activeID
            let b = try store.create(name: "B").id
            let c = try store.create(name: "C").id
            let journal = root.appending(path: "profile-deletion.json")
            let ledger = root.appending(path: "credential-revocations.json")
            let file = root.appending(path: "profiles.json")
            var captured = Data()
            store.beforeDeletionStep = { if $0 == "ledger" { captured = try Data(contentsOf: journal) } }
            try store.remove(b)
            store.beforeDeletionStep = nil
            if mode == "stale" { try store.remove(c) }
            if mode == "broken" { try Data([0]).write(to: ledger) }
            if mode == "missing" { try FileManager.default.removeItem(at: ledger) }
            if mode == "empty" { try Data(#"{"confirmed":[],"revoked":[]}"#.utf8).write(to: ledger) }
            if mode == "legacy" { captured = Data("{}".utf8) }
            try captured.write(to: journal)
            let original = try Data(contentsOf: file)
            let evidence = try? Data(contentsOf: ledger)
            for _ in 0..<2 {
                let cold = ProfileStore(support: root, defaults: prefs)
                #expect(cold.listProtected && cold.activeID == a)
                #expect(!cold.profiles.contains { $0.id == b })
                #expect(try Data(contentsOf: file) == original)
                #expect(try Data(contentsOf: journal) == captured)
                #expect((try? Data(contentsOf: ledger)) == evidence)
            }
        }
    }

    @Test func protectedAndNormalListsNeverOverrideLedgerScopeWithLegacyBinding() throws {
        for conflict in [false, true] {
            let root = try temporary()
            defer { try? FileManager.default.removeItem(at: root) }
            let prefs = defaults()
            let binding = UUID()
            var a = Profile(id: "A", name: "A")
            a.legacyCredentialBinding = binding
            let b = Profile(id: "B", name: "B")
            let file = root.appending(path: "profiles.json")
            let data = try JSONEncoder().encode(conflict ? [a, b, b] : [a])
            try data.write(to: file)
            let receipt = #"{"owner":"A","binding":"\#(binding.uuidString)","replacements":{}}"#
            try Data(receipt.utf8).write(to: root.appending(path: "credential-ownership.json"))
            let ledger = #"{"confirmed":[],"revoked":[],"currentScopes":{"A":"\#(UUID().uuidString)"}}"#
            try Data(ledger.utf8).write(to: root.appending(path: "credential-revocations.json"))
            for _ in 0..<2 {
                let store = ProfileStore(support: root, defaults: prefs)
                let name = store.credentialNamespace(for: "A", base: "synthetic")
                #expect(name != "synthetic" && name != "synthetic.A")
                #expect(try Data(contentsOf: file) == data)
            }
        }
    }

    @Test func unknownJournalCannotOpenAnEnvironmentWhoseDirectoryIsStaged() async throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = defaults()
        let initial = ProfileStore(support: root, defaults: prefs)
        let a = initial.activeID
        let b = try initial.create(name: "B").id
        let c = try initial.create(name: "C").id
        try FileManager.default.createDirectory(at: initial.directory(for: a), withIntermediateDirectories: true)
        let parked = root.appending(path: "retired-\(UUID())")
        try FileManager.default.moveItem(at: initial.directory(for: b), to: parked)
        let journal = root.appending(path: "profile-deletion.json")
        let wrong = Data(#"{"id":"\#(c)","stage":"\#(UUID())","previous":{"replacements":{}}}"#.utf8)
        for bytes in [nil, Data([0]), Data("{}".utf8), wrong] {
            if let bytes { try bytes.write(to: journal) }
            let cold = ProfileStore(support: root, defaults: prefs)
            #expect(cold.profiles.map(\.id) == [a, c])
            cold.activate(b)
            #expect(cold.activeID != b)
            let opened = try await cold.prepareSwitch(to: cold.activeID == a ? c : a, flush: {}, build: { root, _ in root })
            #expect(opened == cold.activeDirectory)
            #expect(!FileManager.default.fileExists(atPath: initial.directory(for: b).path))
            #expect((try? Data(contentsOf: journal)) == bytes)
        }
    }

    @Test func safeProfilesCanSwitchInAConflictedManifest() async throws {
        for ids in [["A", "B", "b", "C"], ["A", "", "C"], ["A", "B", "B", "C"]] {
            let root = try temporary()
            defer { try? FileManager.default.removeItem(at: root) }
            let prefs = defaults()
            let file = root.appending(path: "profiles.json")
            let bytes = try JSONEncoder().encode(ids.map { Profile(id: $0, name: $0) })
            try bytes.write(to: file)
            for target in ["C", "A"] {
                let cold = ProfileStore(support: root, defaults: prefs)
                #expect(cold.profiles.map(\.id) == ["A", "C"])
                let opened = try await cold.prepareSwitch(to: target, flush: {}, build: { directory, _ in directory })
                #expect(opened == cold.activeDirectory)
                #expect(cold.activeID == target)
                #expect(try Data(contentsOf: file) == bytes)
            }
        }
    }

    @Test func confirmedLegacyReplacementMigratesStableScopeAndCanBeDeleted() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = defaults()
        let a = Profile(id: "legacyA", name: "A")
        let b = Profile(id: "legacyB", name: "B")
        try JSONEncoder().encode([a, b]).write(to: root.appending(path: "profiles.json"))
        let base = "synthetic." + UUID().uuidString
        let oldA = UUID(), oldB = UUID()
        let receipt = #"{"signInNotice":true,"replacements":{"legacyA":"\#(oldA.uuidString)","legacyB":"\#(oldB.uuidString)"}}"#
        try Data(receipt.utf8).write(to: root.appending(path: "credential-ownership.json"))
        let ledger = #"{"confirmed":["legacyA","legacyB"],"revoked":[]}"#
        try Data(ledger.utf8).write(to: root.appending(path: "credential-revocations.json"))
        let first = ProfileStore(support: root, defaults: prefs)
        let scopeA = first.credentialNamespace(for: a.id, base: base)
        let scopeB = first.credentialNamespace(for: b.id, base: base)
        #expect(scopeA != scopeB && scopeA != base + ".isolated." + oldA.uuidString)
        #expect(scopeA.contains(".isolated."))
        first.activate(b.id)
        first.activate(a.id)
        try first.remove(b.id)
        let next = ProfileStore(support: root, defaults: prefs)
        #expect(next.activeID == a.id && next.profiles.map(\.id) == [a.id])
        #expect(next.credentialNamespace(for: a.id, base: base) == scopeA)
        #expect(next.credentialNamespace(for: b.id, base: base) != scopeB)
        #expect(ProfileStore(support: root, defaults: prefs).credentialNamespace(for: a.id, base: base) == scopeA)
    }

    @Test func credentialMigrationRecoveryMatchesExactSnapshotsAndRejectsStaleOrInvalidJournals() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = defaults()
        let a = Profile(id: "A", name: "A")
        try JSONEncoder().encode([a]).write(to: root.appending(path: "profiles.json"))
        let oldScope = UUID().uuidString, newScope = UUID().uuidString
        func ledger(_ scope: String) -> Data { Data(#"{"confirmed":[],"revoked":[],"currentScopes":{"A":"\#(scope)"}}"#.utf8) }
        func ownership(_ scope: String) -> Data { Data(#"{"replacements":{"A":"\#(scope)"}}"#.utf8) }
        let ledgerURL = root.appending(path: "credential-revocations.json")
        let ownershipURL = root.appending(path: "credential-ownership.json")
        let journal = root.appending(path: "credential-migration.json")
        let tx = ProfileCredentialMigration.make(previousLedger: ledger(oldScope), previousOwnership: ownership(oldScope),
                                                  nextLedger: ledger(newScope), nextOwnership: ownership(newScope))
        // Exact previous and exact next are finished/retryable states: keep bytes and remove journal.
        for (l, o) in [(ledger(oldScope), ownership(oldScope)), (ledger(newScope), ownership(newScope))] {
            try l.write(to: ledgerURL); try o.write(to: ownershipURL)
            try JSONEncoder().encode(tx).write(to: journal)
            let store = ProfileStore(support: root, defaults: prefs)
            #expect(try Data(contentsOf: ledgerURL) == l)
            #expect(try Data(contentsOf: ownershipURL) == o)
            #expect(!FileManager.default.fileExists(atPath: journal.path))
            let scope = store.credentialNamespace(for: "A", base: "synthetic")
            #expect(scope.contains(l == ledger(oldScope) ? oldScope : newScope))
        }
        // A mixed pair from the same transaction rolls back to previous bytes.
        try ledger(newScope).write(to: ledgerURL); try ownership(oldScope).write(to: ownershipURL)
        try JSONEncoder().encode(tx).write(to: journal)
        _ = ProfileStore(support: root, defaults: prefs)
        #expect(try Data(contentsOf: ledgerURL) == ledger(oldScope))
        #expect(try Data(contentsOf: ownershipURL) == ownership(oldScope))
        #expect(!FileManager.default.fileExists(atPath: journal.path))
        // A stale/unrelated journal must leave both files and the journal untouched.
        let unrelatedLedger = ledger(UUID().uuidString)
        let unrelatedOwnership = ownership(UUID().uuidString)
        try unrelatedLedger.write(to: ledgerURL); try unrelatedOwnership.write(to: ownershipURL)
        try JSONEncoder().encode(tx).write(to: journal)
        _ = ProfileStore(support: root, defaults: prefs)
        #expect(try Data(contentsOf: ledgerURL) == unrelatedLedger)
        #expect(try Data(contentsOf: ownershipURL) == unrelatedOwnership)
        #expect(FileManager.default.fileExists(atPath: journal.path))
        // Even when current files equal tx.next, a bad digest is rejected without cleanup.
        try ledger(newScope).write(to: ledgerURL); try ownership(newScope).write(to: ownershipURL)
        let bad = ProfileCredentialMigration(identity: tx.identity, previousLedger: tx.previousLedger,
            previousOwnership: tx.previousOwnership, nextLedger: tx.nextLedger, nextOwnership: tx.nextOwnership,
            digest: Data([0]))
        try JSONEncoder().encode(bad).write(to: journal)
        _ = ProfileStore(support: root, defaults: prefs)
        #expect(try Data(contentsOf: ledgerURL) == ledger(newScope))
        #expect(try Data(contentsOf: ownershipURL) == ownership(newScope))
        #expect(FileManager.default.fileExists(atPath: journal.path))
    }

    @Test func credentialMigrationLeavesProtectedStatesByteIdentical() throws {
        let baseLedger = Data(#"{"confirmed":[],"revoked":[],"currentScopes":{"A":"\#(UUID().uuidString)"}}"#.utf8)
        let baseOwnership = Data(#"{"replacements":{"A":"\#(UUID().uuidString)"}}"#.utf8)
        for mode in ["revoked", "badLedger", "badOwnership", "duplicate", "staged"] {
            let root = try temporary()
            defer { try? FileManager.default.removeItem(at: root) }
            let prefs = defaults()
            var list = [Profile(id: "A", name: "A")]
            if mode == "duplicate" { list.append(Profile(id: "a", name: "A2")) }
            let manifestURL = root.appending(path: "profiles.json")
            let manifestBytes = try JSONEncoder().encode(list)
            try manifestBytes.write(to: manifestURL)
            let ledgerURL = root.appending(path: "credential-revocations.json")
            let ownershipURL = root.appending(path: "credential-ownership.json")
            let journal = root.appending(path: "credential-migration.json")
            let ledger = mode == "revoked" ? Data(#"{"confirmed":[],"revoked":["A"],"currentScopes":{}}"#.utf8)
                : mode == "badLedger" ? Data([0]) : baseLedger
            let ownership = mode == "badOwnership" ? Data([0]) : baseOwnership
            try ledger.write(to: ledgerURL); try ownership.write(to: ownershipURL)
            if mode == "staged" { try FileManager.default.createDirectory(at: root.appending(path: "retired-\(UUID())"), withIntermediateDirectories: true) }
            let tx = ProfileCredentialMigration.make(previousLedger: baseLedger, previousOwnership: baseOwnership,
                                                      nextLedger: ledger, nextOwnership: ownership)
            try JSONEncoder().encode(tx).write(to: journal)
            _ = ProfileStore(support: root, defaults: prefs)
            #expect(try Data(contentsOf: manifestURL) == manifestBytes)
            #expect(try Data(contentsOf: ledgerURL) == ledger)
            #expect(try Data(contentsOf: ownershipURL) == ownership)
            #expect(FileManager.default.fileExists(atPath: journal.path))
        }
    }

    @Test func conflictingRowsLeaveUnambiguousProfileAndManifestIntact() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = defaults()
        let a = Profile(name: "A")
        let b = Profile(name: "B")
        let file = root.appending(path: "profiles.json")
        let bytes = try JSONEncoder().encode([a, b, b])
        try bytes.write(to: file)
        prefs.set(a.id, forKey: "activeProfile")
        let store = ProfileStore(support: root, defaults: prefs)
        #expect(store.profiles.map(\.id) == [a.id] && store.activeID == a.id)
        store.rename(a.id, to: "C")
        #expect(throws: CoreError.self) { _ = try store.create(name: "D") }
        #expect(try Data(contentsOf: file) == bytes)
        #expect(ProfileStore(support: root, defaults: prefs).activeID == a.id)
    }

    @Test func unmarkedProfileArrayNeverClaimsLegacyCredentials() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = defaults()
        let base = "synthetic." + UUID().uuidString
        let old = Profile(name: "默认环境")
        try JSONEncoder().encode([old]).write(to: root.appending(path: "profiles.json"))
        let store = ProfileStore(support: root, defaults: prefs)
        #expect(store.mayNeedSignIn)
        let isolated = store.credentialNamespace(for: old.id, base: base)
        #expect(isolated != base && isolated != base + "." + old.id)
        let restarted = ProfileStore(support: root, defaults: prefs)
        #expect(restarted.credentialNamespace(for: old.id, base: base) == isolated)
    }

    @Test func revokedIDStaysRetiredAfterTwoFileRollbackAndDelayedRestore() throws {
        for mode in ["empty", "rollback", "delayed"] {
            let root = try temporary()
            defer { try? FileManager.default.removeItem(at: root) }
            let prefs = defaults()
            let store = ProfileStore(support: root, defaults: prefs)
            let a = store.activeID
            let b = try store.create(name: "B").id
            let base = "synthetic." + UUID().uuidString
            let file = root.appending(path: "profiles.json")
            let receipt = root.appending(path: "credential-ownership.json")
            let original = try Data(contentsOf: file)
            let previous = try Data(contentsOf: receipt)
            try store.remove(b)
            if mode == "delayed" {
                try FileManager.default.removeItem(at: receipt)
                let onlyA = ProfileStore(support: root, defaults: prefs)
                #expect(onlyA.activeID == a && onlyA.profiles.count == 1)
            } else if mode == "empty" {
                try Data(#"{"replacements":{}}"#.utf8).write(to: receipt)
            } else { try previous.write(to: receipt) }
            try original.write(to: file)
            for _ in 0..<2 {
                let cold = ProfileStore(support: root, defaults: prefs)
                #expect(cold.credentialNamespace(for: a, base: base) == base + "." + a)
                let service = cold.credentialNamespace(for: b, base: base)
                #expect(service != base && service != base + "." + b && cold.mayNeedSignIn)
            }
        }
    }

    @Test func missingOrConflictingReceiptsNeverRegrantDeletedServices() throws {
        for mode in ["missing", "broken", "live", "duplicate", "revoked"] {
            let root = try temporary()
            defer { try? FileManager.default.removeItem(at: root) }
            let prefs = defaults()
            let store = ProfileStore(support: root, defaults: prefs)
            let a = store.activeID
            let b = try store.create(name: "B").id
            let c = try store.create(name: "C").id
            let manifest = root.appending(path: "profiles.json")
            let original = try Data(contentsOf: manifest)
            let base = "synthetic." + UUID().uuidString
            try store.remove(b)
            try original.write(to: manifest)
            let receipt = root.appending(path: "credential-ownership.json")
            let shared = UUID().uuidString
            switch mode {
            case "missing": try FileManager.default.removeItem(at: receipt)
            case "broken": try Data([0]).write(to: receipt)
            default:
                let map = mode == "duplicate" ? [b: shared, c: shared] : [b: mode == "live" ? a : b]
                try JSONEncoder().encode(["replacements": map]).write(to: receipt)
            }
            let cold = ProfileStore(support: root, defaults: prefs)
            let service = cold.credentialNamespace(for: b, base: base)
            #expect(cold.mayNeedSignIn && service != base && service != base + "." + b)
            #expect(service != cold.credentialNamespace(for: a, base: base))
            #expect(service != cold.credentialNamespace(for: c, base: base))
        }
    }

    @Test func mixedFailureRetryAndConflictDoNotBlockOtherStores() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = defaults()
        let store = ProfileStore(support: root, defaults: prefs)
        let dir = store.activeDirectory
        let shelf = ShelfStore(directory: dir)
        let novels = NovelShelfStore(directory: dir)
        let x = ShelfComic(source: "fixture", id: "x", title: "X")
        let n = NovelShelfItem(source: "fixture", novelID: "n", title: "N")
        let video = Data(#"[{"id":"v"}]"#.utf8)
        let empty = Data("[]".utf8)
        try store.commitWatchlist(video, profile: store.activeID)
        shelf.add(x, to: "Original")
        try novels.replaceSelection(with: [n])
        let receipt = try shelf.removeFromAllFolders([x])
        novels.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        store.watchlistWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try novels.replaceSelection(with: []) }
        #expect(throws: CocoaError.self) { try store.commitWatchlist(empty, profile: store.activeID) }
        #expect(novels.items == [n] && receipt.count == 1)
        novels.fileWriter = nil; store.watchlistWriter = nil
        try novels.replaceSelection(with: [])
        try store.commitWatchlist(empty, profile: store.activeID)
        shelf.renameFolder("Original", to: "Changed")
        #expect(throws: CoreError.self) { try shelf.restoreFavorites(receipt) }
        try novels.replaceSelection(with: [n])
        try store.commitWatchlist(video, profile: store.activeID)
        shelf.renameFolder("Changed", to: "Original")
        try shelf.restoreFavorites(receipt)
        let cold = ProfileStore(support: root, defaults: prefs)
        #expect(ShelfStore(directory: dir).folder(named: "Original")?.items == [x])
        #expect(NovelShelfStore(directory: dir).items == [n])
        #expect(prefs.data(forKey: "videoWatchlist." + cold.activeID) == video)
    }

    @Test func watchlistFailureDoesNotPublishAndRestartUsesAtomicFile() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = defaults()
        let store = ProfileStore(support: root, defaults: prefs)
        let a = store.activeID
        let key = "videoWatchlist." + a
        let first = Data(#"[{"id":"v"}]"#.utf8)
        let empty = Data("[]".utf8)
        try store.commitWatchlist(first, profile: a)
        store.watchlistWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try store.commitWatchlist(empty, profile: a) }
        #expect(prefs.data(forKey: key) == first)
        prefs.removeObject(forKey: key)
        let cold = ProfileStore(support: root, defaults: prefs)
        #expect(prefs.data(forKey: key) == first)
        try cold.commitWatchlist(empty, profile: a)
        let b = try cold.create(name: "B")
        cold.activate(b.id)
        #expect(throws: CoreError.self) { try cold.commitWatchlist(first, profile: a) }
        cold.activate(a)
        #expect(prefs.data(forKey: key) == empty)
    }

    @Test func switchRejectsReentryAndRetainsDirtyStateOnFailure() async throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = defaults()
        let store = ProfileStore(support: root, defaults: prefs)
        let a = store.activeID
        let b = try store.create(name: "B").id
        let c = try store.create(name: "C").id
        let shelf = ShelfStore(directory: store.activeDirectory)
        shelf.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        shelf.record(ShelfHistory(comic: ShelfComic(source: "test", id: "A", title: "A"), page: 6))
        do {
            try await store.prepareSwitch(to: b, flush: {
                shelf.flush()
                if shelf.lastError != nil { throw CocoaError(.fileWriteOutOfSpace) }
            }, build: { _, _ in Issue.record("started despite failed flush") })
        } catch is CocoaError {}
        #expect(store.activeID == a)
        shelf.fileWriter = nil
        shelf.flush()
        #expect(ShelfStore(directory: store.activeDirectory).entry(source: "test", id: "A")?.page == 6)
        do {
            let _: Bool = try await store.prepareSwitch(to: b, flush: {}, build: { _, _ in throw URLError(.timedOut) })
        } catch is URLError {}
        #expect(ProfileStore(support: root, defaults: prefs).activeID == a)
        let ready = try await store.prepareSwitch(to: b, flush: {}) { directory, _ in
            #expect(directory == store.directory(for: b) && store.activeID == a)
            do {
                try await store.prepareSwitch(to: c, flush: {}, build: { _, _ in Issue.record("overlapping switch") })
                Issue.record("C was accepted while B was building")
            } catch is CoreError {}
            return directory
        }
        #expect(store.activeDirectory == ready && store.activeID == b)
        #expect(ProfileStore(support: root, defaults: prefs).activeID == b)
    }

    @Test func oldReplacementCannotAuthorizeItselfAfterRotationAndDeletion() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = defaults()
        let base = "synthetic." + UUID().uuidString
        let b = Profile(name: "B")
        let file = root.appending(path: "profiles.json")
        let receipt = root.appending(path: "credential-ownership.json")
        try JSONEncoder().encode([b]).write(to: file)
        let first = ProfileStore(support: root, defaults: prefs)
        let a = try first.create(name: "A").id
        let c = try first.create(name: "C").id
        first.activate(a)
        let original = try Data(contentsOf: file)
        let r1 = first.credentialNamespace(for: b.id, base: base)
        let oldReceipt = try Data(contentsOf: receipt)
        try FileManager.default.removeItem(at: receipt)
        let second = ProfileStore(support: root, defaults: prefs)
        let r2 = second.credentialNamespace(for: b.id, base: base)
        #expect(r1 != r2)
        second.beforeDeletionStep = { if $0 == "ledger" { throw CocoaError(.fileWriteOutOfSpace) } }
        #expect(throws: CocoaError.self) { try second.remove(b.id) }
        let rolledBack = ProfileStore(support: root, defaults: prefs)
        #expect(rolledBack.credentialNamespace(for: b.id, base: base) == r2)
        try rolledBack.remove(b.id)
        try original.write(to: file)
        try oldReceipt.write(to: receipt)
        for _ in 0..<3 {
            let cold = ProfileStore(support: root, defaults: prefs)
            let current = cold.credentialNamespace(for: b.id, base: base)
            #expect(![base, base + "." + b.id, r1, r2].contains(current))
            #expect(!cold.profiles.contains { $0.id == b.id })
            cold.activate(b.id)
            #expect(cold.activeID == a)
            for id in [a, c] { #expect(cold.credentialNamespace(for: id, base: base) == base + "." + id) }
        }
    }

    @Test func failedProfileDeletionRestoresFilesAndOwnership() throws {
        for step in ["directory", "ownership", "manifest", "ledger"] {
            let root = try temporary()
            defer { try? FileManager.default.removeItem(at: root) }
            let prefs = defaults()
            let store = ProfileStore(support: root, defaults: prefs)
            let b = try store.create(name: "B").id
            let file = store.directory(for: b).appending(path: "synthetic")
            try Data([7]).write(to: file)
            let base = "synthetic." + UUID().uuidString
            let prior = store.credentialNamespace(for: b, base: base)
            prefs.set(Data([1]), forKey: "videoWatchlist." + b)
            store.beforeDeletionStep = { if $0 == step { throw CocoaError(.fileWriteOutOfSpace) } }
            #expect(throws: CocoaError.self) { try store.remove(b) }
            #expect(store.credentialNamespace(for: b, base: base) == prior)
            let cold = ProfileStore(support: root, defaults: prefs)
            #expect(cold.profiles.count == 2 && cold.credentialNamespace(for: b, base: base) == prior)
            #expect(try Data(contentsOf: file) == Data([7]))
            #expect(prefs.data(forKey: "videoWatchlist." + b) == Data([1]))
            try cold.remove(b)
            #expect(prefs.data(forKey: "videoWatchlist." + b) == nil)
        }
    }

    @Test("opening a profile restores only its own sources and cookies")
    func environmentIsolation() async throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let profiles = ProfileStore(support: root, defaults: defaults())
        let firstID = profiles.activeID
        let first = ProfileEnvironment(profiles: profiles)
        let opened = try await SourceEnvironment(profile: first, ui: nil)
        try await opened.library.install(script: """
        class ProfileProbe extends ComicSource {
            name = "Profile Probe"; key = "profile_probe"; version = "1.0.0"
            search = { load: async () => ({ comics: [], maxPage: 1 }) }
        }
        """, origin: "test")
        let url = try #require(URL(string: "https://profile-fixture.test"))
        let partition = CookiePartition.comic("profile_probe")
        first.cookies.store(partition: partition, url: url, setCookieHeaders: ["sid=first; Max-Age=3600; Path=/"])

        let other = try profiles.create(name: "另一环境")
        profiles.activate(other.id)
        let second = try await SourceEnvironment(profile: ProfileEnvironment(profiles: profiles), ui: nil)
        #expect(second.library.comicSources.isEmpty)
        #expect(second.library.core.host.cookies.header(partition: partition, url: url) == nil)

        profiles.activate(firstID)
        let reopened = try await SourceEnvironment(profile: ProfileEnvironment(profiles: profiles), ui: nil)
        #expect(reopened.library.comicSources.map(\.key) == ["profile_probe"])
        #expect(reopened.library.core.host.cookies.header(partition: partition, url: url) == "sid=first")
    }

    @Test("switching, renaming and reopening survive a relaunch")
    func persistence() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = defaults()
        let store = ProfileStore(support: root, defaults: defaults)
        let second = try store.create(name: "小号")
        store.rename(second.id, to: "工作")
        store.activate(second.id)

        let again = ProfileStore(support: root, defaults: defaults)
        #expect(again.activeID == second.id)
        #expect(again.active.name == "工作")
        #expect(again.profiles.count == 2)
    }

    @Test("active environment deletion requires an explicit switch, and the last one cannot be deleted")
    func removal() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let preferences = defaults()
        let store = ProfileStore(support: root, defaults: preferences)
        let first = store.profiles[0]
        let second = try store.create(name: "小号")
        store.activate(second.id)
        let secondDir = store.directory(for: second.id)
        try Data("x".utf8).write(to: secondDir.appending(path: "cookies.json"))

        #expect(throws: CoreError.self) { try store.remove(second.id) }
        #expect(store.activeID == second.id && store.profiles.count == 2)
        #expect(try Data(contentsOf: secondDir.appending(path: "cookies.json")) == Data("x".utf8))
        let live = ShelfStore(directory: store.activeDirectory)
        let comic = ShelfComic(source: "test", id: "B", title: "B")
        live.record(ShelfHistory(comic: comic, page: 3))
        #expect(live.updateProgress(source: "test", id: "B", page: 5))
        live.flush()
        let restarted = ProfileStore(support: root, defaults: preferences)
        #expect(restarted.activeID == second.id)
        #expect(ShelfStore(directory: restarted.activeDirectory).entry(source: "test", id: "B")?.page == 5)
        store.activate(first.id)
        #expect(ShelfStore(directory: store.activeDirectory).entry(source: "test", id: "B") == nil)
        try store.remove(second.id)
        live.flush()
        let cold = ProfileStore(support: root, defaults: preferences)
        #expect(cold.activeID == first.id && cold.profiles.count == 1)
        #expect(store.profiles.count == 1)
        #expect(store.activeID == first.id)
        #expect(!FileManager.default.fileExists(atPath: secondDir.path), "deleting an environment must delete its files")

        // The survivor stays.
        try store.remove(first.id)
        #expect(store.profiles.count == 1)
    }

    @Test("an install from before environments keeps its data in the first one")
    func migratesLegacyFiles() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        // What the old layout left behind.
        try Data("{}".utf8).write(to: root.appending(path: "sources.json"))
        try Data("{}".utf8).write(to: root.appending(path: "cookies.json"))

        let store = ProfileStore(support: root, defaults: defaults())
        let dir = store.activeDirectory
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "sources.json").path))
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "cookies.json").path))
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "sources.json").path),
                "a migrated file must not stay at the root where nothing reads it")
    }
}
