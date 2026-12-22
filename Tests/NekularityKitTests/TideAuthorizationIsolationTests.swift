import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Tide authorization revisions and persistence")
struct TideAuthorizationIsolationTests {
    private let capability = "network:fixture.invalid"
    private let url = URL(string: "https://fixture.invalid/v1/catalog")!

    private func document(_ name: String = "First") throws -> TideInterfaceText {
        var text = try TideInterfaceCodec.migrate(TidePageCodec.official())
        text.id = "user.fixture"
        text.name = name
        text.network = [TideNetworkGrant(id: "net", domain: "fixture.invalid", purpose: "Catalog", paths: ["/v1/"])]
        try TideInterfaceCodec.validate(text)
        return text
    }

    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    @Test func rowRequiresFullVersionAndCurrentGrantWhileLegacyAPIRevokesAllVersions() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        let first = try document(), second = try document("Second")
        store.authorize(first, capabilityID: capability, decision: .always, detail: "one")
        let stale = try #require(store.authorization.records(for: first).first)
        store.authorize(first, capabilityID: capability, decision: .always, detail: "replacement")
        store.authorize(second, capabilityID: capability, decision: .always, detail: "two")
        let current = try #require(store.authorization.records(for: first).first)
        let other = store.authorization.records(for: second)
        let events = store.authorization.events.count
        var truncated = current
        truncated.contentHash = String(current.contentHash.prefix(12))
        #expect(!store.revoke(stale))
        #expect(!store.revoke(truncated))
        #expect(store.authorization.events.count == events)
        #expect(store.authorization.records(for: first) == [current])
        #expect(store.revoke(current))
        #expect(store.authorization.records(for: first).isEmpty)
        #expect(store.authorization.records(for: second) == other)
        let cold = TideInterfaceStore(directory: root)
        #expect(cold.authorizedDomains(for: first).isEmpty)
        #expect(cold.authorization.records(for: second).map(\.id) == other.map(\.id))
        cold.authorize(first, capabilityID: capability, decision: .always, detail: "again")
        cold.revoke(textID: first.id, capabilityID: capability)
        #expect(TideInterfaceStore(directory: root).authorization.records.isEmpty)
    }

    @Test func failedRevokeBlocksLocallyUntilRetryAndThenSurvivesReopening() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        let first = try document(), second = try document("Other")
        store.authorize(first, capabilityID: capability, decision: .always, detail: "first")
        store.authorize(second, capabilityID: capability, decision: .always, detail: "other")
        let row = try #require(store.authorization.records(for: first).first)
        let originalEvents = store.authorization.events
        store.authorization.writer = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(!store.revoke(row))
        #expect(store.authorization.persistenceError != nil)
        #expect(store.authorization.hasPendingWrites)
        #expect(store.authorization.events == originalEvents)
        #expect(store.authorizedDomains(for: first).isEmpty)
        #expect(!store.authorizedDomains(for: second).isEmpty)
        let gate = TideNetworkGate { _ in Issue.record("revoked send"); throw CancellationError() }
        await #expect(throws: TidePageFailure.self) { _ = try await store.fetchNetwork(url, for: first, gate: gate) }
        #expect(!store.authorization.retryPersistence())
        // A failed disk operation cannot promise protection after process death.
        #expect(!TideInterfaceStore(directory: root).authorizedDomains(for: first).isEmpty)
        store.authorization.writer = nil
        #expect(store.authorization.retryPersistence())
        #expect(!store.authorization.hasPendingWrites)
        #expect(store.authorization.persistenceError == nil)
        let cold = TideInterfaceStore(directory: root)
        #expect(cold.authorizedDomains(for: first).isEmpty)
        #expect(!cold.authorizedDomains(for: second).isEmpty)
        #expect(cold.authorization.events.filter { $0.decision == "revoked" }.count == 1)
    }

    @Test func failedBatchDoesNotPublishAllowsOrReplayThemDuringDenialRetry() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        var text = try document()
        text.main.capabilities = [TideCapabilityRequest(id: "other", kind: .data, purpose: "Data")]
        try TideInterfaceCodec.validate(text)
        store.authorize(text, capabilityID: capability, decision: .always, detail: "old")
        let previous = store.authorization.events
        var attempts = 0
        store.authorization.writer = { _, _ in attempts += 1; throw CocoaError(.fileWriteNoPermission) }
        #expect(!store.authorize(text, decisions: [capability: .denied, "other": .always], detailPrefix: "mixed"))
        #expect(attempts == 1)
        #expect(store.authorization.events == previous)
        #expect(store.pendingDiagnostics(text).count == 2)
        #expect(store.authorizedDomains(for: text).isEmpty)
        #expect(store.authorization.hasPendingWrites)
        store.authorization.writer = nil
        #expect(store.authorization.retryPersistence())
        let cold = TideInterfaceStore(directory: root)
        #expect(cold.authorization.records(for: text).map(\.decision) == [.denied])
        #expect(cold.pendingDiagnostics(text).count == 2)
        #expect(cold.authorization.events.count == previous.count + 1)
        #expect(cold.authorization.events.last?.decision == "denied")
        #expect(cold.authorize(text, decisions: [capability: .once, "other": .always], detailPrefix: "explicit"))
        #expect(cold.pendingDiagnostics(text).isEmpty)
        let again = TideInterfaceStore(directory: root)
        #expect(again.authorization.records(for: text).map(\.capabilityID) == ["other"])
        #expect(again.authorizedDomains(for: text).isEmpty)
    }

    @Test func cancellationAndFailedPositiveDecisionsNeverGrant() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        let text = try document()
        var writes = 0
        store.authorization.writer = { _, _ in writes += 1; throw CocoaError(.fileWriteNoPermission) }
        var pending = TideCapabilityDecisionBatch(pendingIDs: [capability, "second"])
        pending.set(.always, for: capability)
        #expect(!pending.isComplete)
        #expect(writes == 0)
        #expect(store.authorization.events.isEmpty)
        for choice in [TideAuthorizationDecision.once, .always] {
            #expect(!store.authorize(text, decisions: [capability: choice], detailPrefix: "failed"))
            #expect(store.authorization.persistenceError != nil)
            #expect(store.authorization.records.isEmpty)
            #expect(store.authorization.events.isEmpty)
        }
        #expect(writes == 2)
        store.authorization.writer = nil
        #expect(store.authorizedDomains(for: text).isEmpty)
        #expect(store.authorize(text, decisions: [capability: .always], detailPrefix: "retry"))
        #expect(store.authorization.events.count == 1)
    }

    @Test func retryOfTheSamePromptRecordsEachDecisionOnce() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        var text = try document()
        text.main.capabilities = [TideCapabilityRequest(id: "other", kind: .data, purpose: "Data")]
        let choices: [String: TideAuthorizationDecision] = [capability: .denied, "other": .once]
        store.authorization.writer = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        for _ in 0..<2 { #expect(!store.authorize(text, decisions: choices, detailPrefix: "failed")) }
        #expect(store.authorization.events.isEmpty)
        store.authorization.writer = nil
        #expect(store.authorize(text, decisions: choices, detailPrefix: "retry"))
        #expect(store.authorization.events.count == 2)
        #expect(store.authorization.events.filter { $0.decision == "denied" }.count == 1)
        #expect(store.authorization.events.filter { $0.decision == "once" }.count == 1)
        #expect(!store.authorization.hasPendingWrites)
        #expect(TideInterfaceStore(directory: root).authorization.records.map(\.decision) == [.denied])
    }

    @Test func corruptSnapshotIsNotSilentlyReplaced() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "authorizations", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "records.json")
        let corrupt = Data("unreadable".utf8)
        try corrupt.write(to: file)
        let store = TideInterfaceStore(directory: root)
        let text = try document()
        #expect(!store.authorize(text, decisions: [capability: .always], detailPrefix: "blocked"))
        #expect(store.authorization.persistenceError != nil)
        #expect(store.authorizedDomains(for: text).isEmpty)
        #expect(try Data(contentsOf: file) == corrupt)
    }

    private actor Transport {
        private var started: CheckedContinuation<Void, Never>?
        private var waiting: CheckedContinuation<Void, Never>?
        private(set) var calls = 0

        func send(_ url: URL, fail: Bool = false) async throws -> (Data, URLResponse) {
            calls += 1
            guard calls == 1 else { throw URLError(.badServerResponse) }
            await withCheckedContinuation { continuation in
                waiting = continuation
                started?.resume()
                started = nil
            }
            if fail { throw URLError(.badServerResponse) }
            return (Data([7]), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }

        func waitForRequest() async {
            if calls == 0 { await withCheckedContinuation { started = $0 } }
        }

        func finish() { waiting?.resume(); waiting = nil }
    }

    @Test func revokeThenRegrantRejectsBothStalePayloadAndStaleError() async throws {
        for choice in [TideAuthorizationDecision.always, .once] {
            for fail in [true, false] {
                let root = directory()
                defer { try? FileManager.default.removeItem(at: root) }
                let store = TideInterfaceStore(directory: root)
                let text = try document()
                store.authorize(text, capabilityID: capability, decision: choice, detail: "old")
                let row = try #require(store.authorization.records(for: text).first)
                let transport = Transport()
                let gate = TideNetworkGate { target in try await transport.send(target, fail: fail) }
                let address = url
                let old = Task { @MainActor in try await store.fetchNetwork(address, for: text, gate: gate) }
                await transport.waitForRequest()
                #expect(store.authorization.revocableRecords.contains { $0.id == row.id })
                #expect(store.revoke(row))
                store.authorize(text, capabilityID: capability, decision: .always, detail: "new")
                await transport.finish()
                await #expect(throws: CancellationError.self) { _ = try await old.value }
                let calls = await transport.calls
                #expect(calls == 1)
                #expect(!store.authorizedDomains(for: text).isEmpty)
            }
        }
    }

    @Test func onceHasOneWinnerAndOtherVersionsCannotInvalidateIt() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        let text = try document(), other = try document("Other")
        store.authorize(text, capabilityID: capability, decision: .once, detail: "single")
        store.authorize(other, capabilityID: capability, decision: .always, detail: "other")
        let transport = Transport()
        let gate = TideNetworkGate { target in try await transport.send(target) }
        let address = url
        let winner = Task { @MainActor in try await store.fetchNetwork(address, for: text, gate: gate) }
        await transport.waitForRequest()
        await #expect(throws: TidePageFailure.self) { _ = try await store.fetchNetwork(address, for: text, gate: gate) }
        let second = try #require(store.authorization.records(for: other).first)
        #expect(store.revoke(second))
        await transport.finish()
        let payload = try await winner.value
        let calls = await transport.calls
        #expect(payload == Data([7]))
        #expect(store.authorization.revocableRecords.isEmpty)
        #expect(calls == 1)
        #expect(store.authorizedDomains(for: text).isEmpty)
        #expect(TideInterfaceStore(directory: root).authorizedDomains(for: text).isEmpty)
    }

    @Test func cancelledBeforeClaimAndStaleExecutionBothSendNothing() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TideInterfaceStore(directory: root)
        let text = try document()
        store.authorize(text, capabilityID: capability, decision: .once, detail: "test")
        let gate = TideNetworkGate { _ in Issue.record("invalid execution reached transport"); throw URLError(.badURL) }
        let address = url
        let task = Task { @MainActor in try await store.fetchNetwork(address, for: text, gate: gate) }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(store.authorizedDomains(for: text) == ["fixture.invalid"])
        let authorization = store.authorization
        let hash = TideAuthorizationStore.contentHash(text)
        let ticket = try #require(authorization.beginExecution(textID: text.id, contentHash: hash, capabilityID: capability))
        store.authorize(text, capabilityID: capability, decision: .always, detail: "replaced")
        await #expect(throws: CancellationError.self) {
            _ = try await gate.request(address, grants: text.network, authorizedDomains: ["fixture.invalid"]) {
                authorization.isCurrent(ticket)
            }
        }
        #expect(!store.revoke(ticket))
        #expect(!store.authorizedDomains(for: text).isEmpty)
    }

    @Test func legacyFilesUpgradeOnCommitWithoutRevivingOnce() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "authorizations", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = try document()
        let row = TideAuthorizationRecord(textID: text.id, contentHash: TideAuthorizationStore.contentHash(text),
                                          capabilityID: capability, decision: .always, createdAt: Date())
        let old = TideAuthorizationEvent(createdAt: Date(), textID: text.id, capabilityID: capability, decision: "always", detail: "old")
        let once = TideAuthorizationRecord(textID: text.id, contentHash: row.contentHash,
                                           capabilityID: "other", decision: .once, createdAt: Date(), usesRemaining: 1)
        try JSONEncoder().encode([row, once]).write(to: folder.appending(path: "records.json"))
        try JSONEncoder().encode([old]).write(to: folder.appending(path: "events.json"))
        let store = TideInterfaceStore(directory: root)
        #expect(store.revoke(row))
        let cold = TideInterfaceStore(directory: root)
        #expect(cold.authorization.events.map(\.decision) == ["always", "revoked"])
        #expect(cold.authorization.records.isEmpty)
    }
}
