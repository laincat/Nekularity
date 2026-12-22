import Foundation
import Testing
@testable import NekularityKit

/// Blocking doubles run on the same queue as the synchronous gomobile calls.
/// The main actor observes entry asynchronously and explicitly releases each gate.
private final class ServiceGate: @unchecked Sendable {
    private let latch = DispatchSemaphore(value: 0)
    private let signal = AsyncStream<Void>.makeStream()

    func block() throws {
        signal.continuation.finish()
        guard !Thread.isMainThread else { throw CoreServiceError.core("main actor entered blocking operation") }
        if latch.wait(timeout: .now() + 10) == .timedOut { throw CoreServiceError.core("fixture timeout") }
    }

    func entered() async {
        var iterator = signal.stream.makeAsyncIterator()
        _ = await iterator.next()
    }

    func release() { latch.signal() }
}

private final class ServiceTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [String] = []
    var calls: [String] { lock.withLock { events } }
    @discardableResult func add(_ value: String) -> Int {
        #expect(!Thread.isMainThread)
        return lock.withLock {
            events.append(value)
            return events.count
        }
    }
}

private final class RemovalFailureAccounts: ServiceAccounts, Sendable {
    let trace: ServiceTrace
    let memory = MemoryServiceAccounts()
    init(_ trace: ServiceTrace) { self.trace = trace }
    func values(service: String) throws -> [String: String] { try memory.values(service: service) }
    func set(service: String, key: String, value: String) throws { try memory.set(service: service, key: key, value: value) }
    func remove(service: String, key: String) throws { try memory.remove(service: service, key: key) }
    func removeAll(service: String) throws {
        trace.add("accounts")
        throw ServiceAccountError("fixture-private-value")
    }
}

@MainActor
@Suite("Service package execution isolation")
struct ServiceExecutionTests {
    private func record(_ id: String = "fixture") -> ServiceRecord {
        ServiceRecord(id: id, name: "Test", version: "1", origin: "test", sha256: "digest-1",
                      installed: "1", dir: "fixture", permissions: ["network", "secrets"])
    }

    private func host(_ root: URL) throws -> CoreHost {
        let jars = CookieJars(file: nil)
        return CoreHost(store: try SourceStore(root: root), cookies: jars,
                        transport: URLSessionTransport(cookies: jars, defaultUserAgent: "fixture"))
    }

    private func directory() -> URL { FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }

    @Test func installRemoveAndPostMutationListStayOffMainAndInOrder() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
        defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
        let trace = ServiceTrace(), accounts = MemoryServiceAccounts(), item = record()
        let other = record("other")
        try accounts.set(service: item.id, key: "k", value: "one")
        try accounts.set(service: other.id, key: "k", value: "two")
        var operations = ServiceOperations()
        operations.list = { _ in trace.add("list"); return trace.calls.contains("remove") ? [other] : [item, other] }
        operations.install = { _, name, digest, bytes in
            trace.add("install")
            #expect(name == "fixture.zip" && digest == ServiceStore.digest(of: bytes))
            return item
        }
        operations.remove = { _, id in trace.add("remove"); #expect(id == item.id) }
        operations.forget = { _ in
            trace.add("forget")
            #expect(accounts.keys(service: item.id).isEmpty)
        }
        let store = ServiceStore(directory: root, host: try host(root), accounts: accounts, defaults: prefs, operations: operations)
        let file = root.appending(path: "fixture.zip")
        try Data([1, 2]).write(to: file)
        await store.install(from: file)
        #expect(store.records == [item, other] && store.error == nil)
        store.setStructuredAccess(true, for: item)
        store.setStructuredAccess(true, for: other)
        await store.remove(item.id)
        #expect(trace.calls == ["install", "list", "remove", "forget", "list"])
        #expect(store.records == [other] && store.error == nil)
        #expect(!store.allowsStructuredAccess(item) && store.allowsStructuredAccess(other))
        #expect(try accounts.values(service: other.id) == ["k": "two"])
    }

    @Test func rejectedInstallPreservesOriginalErrorAndFailedRemoveKeepsAccountAndGrant() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
        defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
        let trace = ServiceTrace(), item = record(), accounts = MemoryServiceAccounts()
        var operations = ServiceOperations()
        operations.list = { _ in trace.add("list"); return [item] }
        operations.install = { _, _, _, _ in trace.add("install"); throw CoreServiceError.core("invalid archive") }
        operations.remove = { _, _ in trace.add("remove"); throw CoreServiceError.core("remove failed") }
        operations.forget = { _ in Issue.record("Failed removal discarded the runtime") }
        let store = ServiceStore(directory: root, host: try host(root), accounts: accounts, defaults: prefs, operations: operations)
        let file = root.appending(path: "bad.zip")
        try Data([0]).write(to: file)
        await store.install(from: file)
        #expect(store.error?.contains("invalid archive") == true && store.records == [item])
        try accounts.set(service: item.id, key: "k", value: "one")
        store.setStructuredAccess(true, for: item)
        await store.remove(item.id)
        #expect(store.error?.contains("remove failed") == true && store.allowsStructuredAccess(item))
        #expect(accounts.keys(service: item.id) == ["k"])
        #expect(trace.calls == ["install", "list", "remove", "list"])
    }

    @Test func accountCleanupFailureReportsPartialRemovalAndStillForgetsRuntime() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
        defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
        let trace = ServiceTrace(), item = record()
        let accounts = RemovalFailureAccounts(trace)
        var operations = ServiceOperations()
        operations.remove = { _, _ in trace.add("remove") }
        operations.forget = { _ in trace.add("forget") }
        operations.list = { _ in trace.add("list"); return [] }
        let store = ServiceStore(directory: root, host: try host(root), accounts: accounts, defaults: prefs, operations: operations)
        store.setStructuredAccess(true, for: item)
        await store.remove(item.id)
        let error = try #require(store.error)
        #expect(error.contains("账号") && !error.contains("fixture-private-value"))
        #expect(!store.allowsStructuredAccess(item))
        #expect(trace.calls == ["remove", "accounts", "forget", "list"])
    }

    @Test func lateListingCannotOverrideANewerListingOrItsFailure() async throws {
        for failOld in [true, false] {
            let root = directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let trace = ServiceTrace(), gate = ServiceGate(), item = record()
            var operations = ServiceOperations()
            operations.list = { _ in
                if trace.add("list") == 1 {
                    try gate.block()
                    if failOld { throw CoreServiceError.core("obsolete") }
                    return []
                }
                if !failOld { throw CoreServiceError.core("new failure") }
                return [item]
            }
            let store = ServiceStore(directory: root, operations: operations)
            let old = Task { await store.reload() }
            await gate.entered()
            await store.reload()
            gate.release()
            await old.value
            if failOld { #expect(store.records == [item] && store.error == nil) }
            else { #expect(store.error?.contains("new failure") == true) }
        }
    }

    @Test func ordinaryWorkBlocksMutationUntilTheRealCallEndsEvenIfCancelled() async throws {
        for describe in [false, true] {
            let root = directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let gate = ServiceGate(), item = record(), trace = ServiceTrace()
            var operations = ServiceOperations()
            operations.describe = { _, _, _, _ in trace.add("describe"); try gate.block(); return [.init(name: "stale")] }
            operations.call = { _, _, _, _, _, _, _ in trace.add("call"); try gate.block(); return "late" }
            operations.remove = { _, _ in Issue.record("Removed in-use package") }
            operations.install = { _, _, _, _ in Issue.record("Replaced in-use package"); return item }
            operations.list = { _ in Issue.record("Mutation unexpectedly started"); return [] }
            let store = ServiceStore(directory: root, host: try host(root), operations: operations)
            let task = Task { @MainActor in
                if describe { _ = await store.describe(item) }
                else { await store.call(item, method: "ping", granted: []) }
            }
            await gate.entered()
            task.cancel()
            await store.remove(item.id)
            #expect(store.error?.contains("正在使用") == true)
            await store.install(from: root.appending(path: "unused.zip"))
            #expect(store.error?.contains("正在使用") == true)
            gate.release()
            await task.value
            #expect(store.run == nil && store.methodsFor == nil)
            #expect(store.running == nil && store.describing == nil && !store.installing)
            #expect(trace.calls.count == 1)
        }
    }

    @Test func oldOrdinaryCompletionCannotPublishAfterRollbackOrReleaseANewCall() async throws {
        for fail in [false, true] {
            let root = directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let old = record(), next = record("next"), gate = ServiceGate(), other = ServiceGate()
            var operations = ServiceOperations()
            operations.call = { _, _, record, _, _, _, _ in
                if record.id == old.id {
                    try gate.block()
                    if fail { throw CoreServiceError.core("stale failure") }
                    return "stale answer"
                }
                try other.block()
                return "current"
            }
            let store = ServiceStore(directory: root, host: try host(root), operations: operations)
            let request = Task { await store.call(old, method: "ping", granted: []) }
            await gate.entered()
            store.suspendForSwitch()
            store.resumeAfterFailedSwitch()
            let fresh = Task { await store.call(next, method: "ping", granted: []) }
            await other.entered()
            gate.release()
            await request.value
            #expect(store.run == nil && store.running == next.id)
            other.release()
            await fresh.value
            #expect(store.run?.text == "current" && store.running == nil)
        }
    }

    @Test func staleListingAndDescriptionCannotReopenOldSheet() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = record(), current = record("current")
        let listing = ServiceGate(), description = ServiceGate(), trace = ServiceTrace()
        var operations = ServiceOperations()
        operations.list = { _ in
            if trace.add("list") == 1 { try listing.block(); throw CoreServiceError.core("stale") }
            return [current]
        }
        operations.describe = { _, _, item, _ in
            if item.id == first.id { try description.block() }
            return [ServiceMethod(name: item.id)]
        }
        let store = ServiceStore(directory: root, host: try host(root), operations: operations)
        let reload = Task { await store.reload() }
        await listing.entered()
        let sheet = Task { await store.describe(first) }
        await description.entered()
        store.suspendForSwitch()
        store.resumeAfterFailedSwitch()
        await store.reload()
        let visible = await store.describe(current)
        listing.release()
        description.release()
        let stale = await sheet.value
        await reload.value
        #expect(visible && !stale)
        #expect(store.records == [current] && store.error == nil)
        #expect(store.methodsFor == current.id && store.offeredMethods(for: first.id).isEmpty)
    }

    @Test func cancelledRemovalFinishesCleanupAndRejectsReentry() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let trace = ServiceTrace(), gate = ServiceGate(), item = record(), accounts = MemoryServiceAccounts()
        try accounts.set(service: item.id, key: "key", value: "fixture")
        var operations = ServiceOperations()
        operations.remove = { _, _ in trace.add("remove"); try gate.block() }
        operations.forget = { _ in trace.add("forget") }
        operations.list = { _ in trace.add("list"); return [] }
        operations.call = { _, _, _, _, _, _, _ in Issue.record("Ran during removal"); return "" }
        let store = ServiceStore(directory: root, host: try host(root), accounts: accounts, operations: operations)
        let task = Task { await store.remove(item.id) }
        await gate.entered()
        task.cancel()
        await store.remove(item.id)
        await store.call(item, method: "ping", granted: [])
        #expect(store.removing == item.id && store.error?.contains("正在使用") == true)
        gate.release()
        await task.value
        #expect(store.removing == nil && accounts.keys(service: item.id).isEmpty)
        #expect(trace.calls == ["remove", "forget", "list"])
    }

    @Test func cancelledListingAndStaleBridgeLookupCannotPublishOrExecute() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = ServiceGate(), second = ServiceGate(), trace = ServiceTrace(), item = record()
        var operations = ServiceOperations()
        operations.list = { _ in
            if trace.add("list") == 1 { try first.block(); return [item] }
            try second.block()
            throw CoreServiceError.core("old lookup")
        }
        operations.structured = { _, _, _, _, _, _, _ in Issue.record("Stale lookup executed"); return "true" }
        let store = ServiceStore(directory: root, host: try host(root), operations: operations)
        let reload = Task { await store.reload() }
        await first.entered()
        reload.cancel()
        first.release()
        await reload.value
        #expect(store.records.isEmpty && store.error == nil)
        let bridge = store.makeBridge()
        let old = Task { try await bridge.invokeIfInstalled(item.id, method: "ping", as: Bool.self) }
        await second.entered()
        store.suspendForSwitch()
        store.resumeAfterFailedSwitch()
        second.release()
        await #expect(throws: CancellationError.self) { _ = try await old.value }
        #expect(store.error == nil && store.run == nil)
    }

    @Test func structuredLateSuccessAndFailureAreDiscardedAfterSwitchBack() async throws {
        for fail in [false, true] {
            let root = directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
            defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
            let item = record(), gate = ServiceGate()
            var operations = ServiceOperations()
            operations.list = { _ in [item] }
            operations.structured = { _, _, _, _, _, _, _ in
                try await CoreService.background {
                    try gate.block()
                    if fail { throw CoreServiceError.core("late") }
                    return "true"
                }
            }
            let store = ServiceStore(directory: root, host: try host(root), defaults: prefs, operations: operations)
            store.setStructuredAccess(true, for: item)
            let bridge = store.makeBridge()
            let task = Task { try await bridge.invokeIfInstalled(item.id, method: "ping", as: Bool.self) }
            await gate.entered()
            store.suspendForSwitch()
            let reopened = ServiceStore(directory: root, host: try host(root), defaults: prefs, operations: operations)
            await reopened.remove(item.id)
            #expect(reopened.error?.contains("正在使用") == true)
            gate.release()
            await #expect(throws: CancellationError.self) { _ = try await task.value }
            #expect(reopened.allowsStructuredAccess(item))
            await reopened.reload()
            #expect(reopened.records == [item] && reopened.error == nil)
        }
    }

    @Test func structuredExecutionBlocksMutationAndRechecksAuthorization() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
        defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
        let item = record(), gate = ServiceGate(), trace = ServiceTrace()
        var operations = ServiceOperations()
        operations.list = { _ in trace.add("list"); return [item] }
        operations.structured = { _, _, _, _, _, granted, _ in
            try await CoreService.background {
                trace.add("structured")
                #expect(granted == ["network"])
                try gate.block()
                return "true"
            }
        }
        operations.remove = { _, _ in Issue.record("Removed during a structured call") }
        let store = ServiceStore(directory: root, host: try host(root), defaults: prefs, operations: operations)
        store.setStructuredAccess(true, for: item)
        let bridge = store.makeBridge()
        let task = Task { try await bridge.invokeIfInstalled(item.id, method: "ping", as: Bool.self) }
        await gate.entered()
        await store.remove(item.id)
        #expect(store.error?.contains("正在使用") == true)
        await store.install(from: root.appending(path: "unused.zip"))
        #expect(store.error?.contains("正在使用") == true)
        store.setStructuredAccess(false, for: item)
        store.setStructuredAccess(true, for: item)
        gate.release()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(trace.calls == ["list", "structured"])
    }
}
