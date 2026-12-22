import Foundation
import Testing
@testable import NekularityKit

private final class MagpiePause: @unchecked Sendable {
    private let signal = AsyncStream<Void>.makeStream()
    private let latch = DispatchSemaphore(value: 0)
    func hold() throws {
        signal.continuation.finish()
        #expect(!Thread.isMainThread)
        guard latch.wait(timeout: .now() + 10) == .success else { throw MagpieError("fixture timeout") }
    }
    func entered() async {
        var iterator = signal.stream.makeAsyncIterator()
        _ = await iterator.next()
    }
    func release() { latch.signal() }
}

private final class ConcurrentMagpieCore: MagpieRunner.Core, @unchecked Sendable {
    let provider: String
    let gate: MagpiePause?
    let stage: String
    private let lock = NSLock()
    private var closeCount = 0
    var closes: Int { lock.withLock { closeCount } }
    init(_ provider: String, stage: String = "", gate: MagpiePause? = nil) {
        self.provider = provider
        self.stage = stage
        self.gate = gate
    }
    func readPackageArchive(_ data: Data) throws -> String { "{}" }
    func loadPackage(filesJSON: String) throws {}
    func setAuth(provider: String, authJSON: String) throws {}
    func call(_ export: String, argJSON: String) throws -> String { "{}" }
    func savedAuthJSON() throws -> String {
        if stage == "refresh" { try gate?.hold() }
        return #"{"type":"api","key":"obsolete"}"#
    }
    func authJSON() throws -> String {
        if stage == "spec" { try gate?.hold() }
        return #"{"provider":"\#(provider)","methods":[],"options":[],"hasUsage":true,"hasLoader":true}"#
    }
    func authorize(methodIndex: Int, inputsJSON: String) throws -> String {
        if stage == "immediate" {
            try gate?.hold()
            return #"{"id":1,"immediate":{"type":"success","key":"obsolete"}}"#
        }
        return #"{"id":1}"#
    }
    func poll(id: Int64) throws -> String {
        try gate?.hold()
        return #"{"type":"success","key":"obsolete"}"#
    }
    func cancelSignIn(id: Int64) throws {}
    func usageJSON(provider: String) throws -> String { "{}" }
    func usageSummaryJSON(provider: String) throws -> String { "null" }
    func modelsJSON() throws -> String { "[]" }
    func checkinJSON(provider: String) throws -> String { "{}" }
    func setPluginOptions(optionsJSON: String) throws {}
    func chatStart(model: String, messagesJSON: String, system: String, maxTokens: Int) throws -> String { #"{"id":1}"# }
    func chatNext(handle: Int64) throws -> String {
        try gate?.hold()
        return #"{"kind":"end"}"#
    }
    func chatCancel(handle: Int64) {}
    func close() { lock.withLock { closeCount += 1 } }
}

private final class PausedMagpieAuth: MagpieAuthStore, Sendable {
    let pause = MagpiePause()
    let memory = MemoryMagpieAuthStore()
    func loadAuthJSON(provider: String) throws -> String? { try memory.loadAuthJSON(provider: provider) }
    func saveAuthJSON(provider: String, json: String) throws {
        if provider == "A" { try pause.hold() }
        try memory.saveAuthJSON(provider: provider, json: json)
    }
    func remove(provider: String) throws { try memory.remove(provider: provider) }
}

private final class MagpieBuildLog: @unchecked Sendable {
    private let lock = NSLock()
    private var made: [String: [ConcurrentMagpieCore]] = [:]
    func append(_ core: ConcurrentMagpieCore) -> Int {
        lock.withLock {
            made[core.provider, default: []].append(core)
            return made[core.provider]?.count ?? 0
        }
    }
    func builds(_ id: String) -> [ConcurrentMagpieCore] { lock.withLock { made[id] ?? [] } }
}

@Suite("Magpie provider generation and publication")
struct MagpieAccountIsolationTests {
    private func directory() -> URL { FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }
    private func files(_ version: String = "1") -> [String: Data] {
        ["package.json": Data(#"{"name":"fixture","version":"\#(version)","main":"./index.mjs"}"#.utf8),
         "index.mjs": Data("export function Plugin() {}".utf8)]
    }

    @Test func parallelFirstUseSharesOneRunnerWithoutBlockingAnotherProvider() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let packages = MagpiePackageStore(directory: root), auth = MemoryMagpieAuthStore()
        try packages.install(provider: "A", files: files())
        try packages.install(provider: "B", files: files())
        let pause = MagpiePause(), log = MagpieBuildLog()
        let accounts = MagpieAccounts(packages: packages, auth: auth) { id, _ in
            let core = ConcurrentMagpieCore(id)
            let count = log.append(core)
            if id == "A", count == 1 { try pause.hold() }
            return MagpieRunner(core: core, store: auth)
        }
        let first = Task { try await MagpieAccounts.background { try accounts.runner(for: "A") } }
        await pause.entered()
        let waiting = (0..<6).map { _ in Task { try await MagpieAccounts.background { try accounts.runner(for: "A") } } }
        let other = try await MagpieAccounts.background { try accounts.runner(for: "B") }
        pause.release()
        let expected = try await first.value
        for task in waiting {
            let runner = try await task.value
            #expect(runner === expected)
        }
        #expect(log.builds("A").count == 1 && log.builds("B").count == 1)
        #expect(other !== expected)
    }

    @Test func delayedFactoryCannotPublishOverReplacementRemovalOrLogout() async throws {
        for change in ["replace", "remove", "logout"] {
            let root = directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let packages = MagpiePackageStore(directory: root), auth = MemoryMagpieAuthStore()
            try packages.install(provider: "A", files: files())
            let pause = MagpiePause(), log = MagpieBuildLog()
            let accounts = MagpieAccounts(packages: packages, auth: auth) { id, _ in
                let core = ConcurrentMagpieCore(id)
                if log.append(core) == 1 { try pause.hold() }
                return MagpieRunner(core: core, store: auth)
            }
            let cold = Task { try await MagpieAccounts.background { try accounts.runner(for: "A") } }
            await pause.entered()
            if change == "replace" { try accounts.install(provider: "A", files: files("2")) }
            else if change == "remove" { try accounts.remove(provider: "A") }
            else { try accounts.signOut(provider: "A") }
            pause.release()
            await #expect(throws: CancellationError.self) { _ = try await cold.value }
            #expect(log.builds("A").first?.closes == 1)
            if change == "remove" {
                #expect(throws: MagpieError.self) { _ = try accounts.runner(for: "A") }
            } else {
                _ = try accounts.runner(for: "A")
                #expect(log.builds("A").count == 2)
                #expect(try packages.list().first?.version == (change == "replace" ? "2" : "1"))
            }
        }
    }

    @Test func staleLegacySpecCannotRecreatePackageAfterRemoval() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let packages = MagpiePackageStore(directory: root), auth = MemoryMagpieAuthStore()
        try packages.install(provider: "A", files: files())
        let pause = MagpiePause()
        let accounts = MagpieAccounts(packages: packages, auth: auth) { id, _ in
            MagpieRunner(core: ConcurrentMagpieCore(id, stage: "spec", gate: pause), store: auth)
        }
        let old = Task { try await MagpieAccounts.background { try accounts.rows() } }
        await pause.entered()
        try accounts.remove(provider: "A")
        pause.release()
        _ = try? await old.value
        #expect(try packages.list().isEmpty)
        #expect(try accounts.rows().isEmpty)
    }

    @Test func pickerImportUsesWorkerAndOnlyTheDeclaredAccount() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "B", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (path, data) in files() { try data.write(to: folder.appending(path: path)) }
        let packages = MagpiePackageStore(directory: root), auth = MemoryMagpieAuthStore()
        try auth.saveAuthJSON(provider: "B", json: "other")
        let log = MagpieBuildLog()
        let accounts = MagpieAccounts(packages: packages, auth: auth, makeRunner: { id, _ in
            #expect(!Thread.isMainThread)
            let core = ConcurrentMagpieCore(id)
            _ = log.append(core)
            return MagpieRunner(core: core, store: auth)
        }, makeCore: {
            #expect(!Thread.isMainThread)
            return ConcurrentMagpieCore("A")
        })
        try await MagpieAccounts.background { try accounts.importPackage(at: folder) }
        #expect(log.builds("A").count == 1 && log.builds("B").isEmpty)
        #expect(try packages.list().map(\.provider) == ["A"])
        let runner = try accounts.runner(for: "A")
        #expect(throws: CancellationError.self) { _ = try runner.usage(provider: "B") }
        #expect(throws: CancellationError.self) { try runner.signOut(provider: "B") }
        #expect(try auth.loadAuthJSON(provider: "B") == "other")
        #expect(try auth.loadAuthJSON(provider: "A") == nil)
    }

    @Test func delayedProviderDiscoveryCannotUndoRemoval() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "unknown", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (path, data) in files("2") { try data.write(to: folder.appending(path: path)) }
        let packages = MagpiePackageStore(directory: root), auth = MemoryMagpieAuthStore()
        try packages.install(provider: "A", files: files())
        let pause = MagpiePause()
        let accounts = MagpieAccounts(packages: packages, auth: auth, makeRunner: { id, _ in
            Issue.record("A removed provider was rebound by an old picker result")
            return MagpieRunner(core: ConcurrentMagpieCore(id), store: auth)
        }, makeCore: { ConcurrentMagpieCore("A", stage: "spec", gate: pause) })
        let importing = Task { try await MagpieAccounts.background { try accounts.importPackage(at: folder) } }
        await pause.entered()
        try accounts.remove(provider: "A")
        pause.release()
        await #expect(throws: CancellationError.self) { try await importing.value }
        #expect(try packages.list().isEmpty)
    }

    @Test func failedReplacementKeepsPreviousRunnerAndOldOptionsCannotWriteAfterSuccess() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let packages = MagpiePackageStore(directory: root), auth = MemoryMagpieAuthStore()
        let options = MagpieOptionStore(directory: root)
        let accounts = MagpieAccounts(packages: packages, auth: auth, options: options) { id, files in
            let invalid = files["index.mjs"] == Data("invalid".utf8)
            return MagpieRunner(core: ConcurrentMagpieCore(invalid ? "B" : id), store: auth)
        }
        try accounts.install(provider: "A", files: files())
        let initial = try accounts.runner(for: "A")
        var bad = files("2")
        bad["index.mjs"] = Data("invalid".utf8)
        #expect(throws: MagpieError.self) { try accounts.install(provider: "A", files: bad) }
        let preserved = try accounts.runner(for: "A")
        #expect(initial === preserved && preserved.isActive)
        #expect(try packages.list().first?.version == "1")
        try accounts.install(provider: "A", files: files("3"))
        #expect(!initial.isActive)
        #expect(throws: CancellationError.self) { try initial.changeOption(provider: "A", key: "flag", value: true, store: options) }
        #expect(try options.values(provider: "A").isEmpty)
        #expect(try packages.list().first?.version == "3")
    }

    @Test func lateRefreshAfterReplacementOrRemovalCannotWriteToTheNewSlot() async throws {
        for removing in [false, true] {
            let root = directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let packages = MagpiePackageStore(directory: root), auth = MemoryMagpieAuthStore()
            try packages.install(provider: "A", files: files())
            let pause = MagpiePause()
            let accounts = MagpieAccounts(packages: packages, auth: auth) { id, _ in
                MagpieRunner(core: ConcurrentMagpieCore(id, stage: "refresh", gate: pause), store: auth)
            }
            let runner = try accounts.runner(for: "A")
            let old = Task { try await MagpieAccounts.background { try runner.usage(provider: "A") } }
            await pause.entered()
            if removing { try accounts.remove(provider: "A") }
            else { try accounts.install(provider: "A", files: files("2")) }
            try auth.saveAuthJSON(provider: "A", json: "new")
            pause.release()
            await #expect(throws: CancellationError.self) { _ = try await old.value }
            #expect(try auth.loadAuthJSON(provider: "A") == "new")
            #expect(try packages.list().isEmpty == removing)
        }
    }

    @Test func twoEnvironmentsWithTheSameProviderKeepIndependentGenerations() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MagpiePackageStore(directory: root.appending(path: "first"))
        let second = MagpiePackageStore(directory: root.appending(path: "second"))
        try first.install(provider: "A", files: files())
        try second.install(provider: "A", files: files())
        let authA = MemoryMagpieAuthStore(), authB = MemoryMagpieAuthStore()
        let pause = MagpiePause()
        let a = MagpieAccounts(packages: first, auth: authA) { id, _ in
            try pause.hold()
            return MagpieRunner(core: ConcurrentMagpieCore(id), store: authA)
        }
        let b = MagpieAccounts(packages: second, auth: authB) { id, _ in
            MagpieRunner(core: ConcurrentMagpieCore(id), store: authB)
        }
        let old = Task { try await MagpieAccounts.background { try a.runner(for: "A") } }
        await pause.entered()
        try authA.saveAuthJSON(provider: "A", json: "first")
        try b.remove(provider: "A")
        pause.release()
        let runner = try await old.value
        #expect(runner.isActive)
        #expect(try authA.loadAuthJSON(provider: "A") == "first")
        #expect(try first.list().count == 1)
        #expect(try second.list().isEmpty)
    }

    @Test func signOutDrainsAnAdmittedWriteWithoutBlockingUnrelatedProviders() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let packages = MagpiePackageStore(directory: root), auth = PausedMagpieAuth()
        try packages.install(provider: "A", files: files())
        try packages.install(provider: "B", files: files())
        let accounts = MagpieAccounts(packages: packages, auth: auth) { id, _ in
            MagpieRunner(core: ConcurrentMagpieCore(id), store: auth)
        }
        let runner = try accounts.runner(for: "A")
        let old = Task { try await MagpieAccounts.background { try runner.usage(provider: "A") } }
        await auth.pause.entered()
        let closing = Task { try await MagpieAccounts.background { try accounts.signOut(provider: "A") } }
        let other = try await MagpieAccounts.background { try accounts.runner(for: "B") }
        #expect(other.isActive)
        auth.pause.release()
        _ = try? await old.value
        try await closing.value
        #expect(try auth.loadAuthJSON(provider: "A") == nil)
        #expect(!runner.isActive && other.isActive)
    }

    @Test func staleRefreshAndBothLoginPathsCannotRestoreOldAuth() async throws {
        for stage in ["refresh", "immediate", "poll", "chat"] {
            let root = directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let packages = MagpiePackageStore(directory: root), auth = MemoryMagpieAuthStore()
            try packages.install(provider: "A", files: files())
            try auth.saveAuthJSON(provider: "B", json: "other")
            let pause = MagpiePause()
            let accounts = MagpieAccounts(packages: packages, auth: auth) { id, _ in
                MagpieRunner(core: ConcurrentMagpieCore(id, stage: stage, gate: pause), store: auth)
            }
            let old = try accounts.runner(for: "A")
            let work = Task { () throws -> Void in
                if stage == "refresh" { _ = try await MagpieAccounts.background { try old.models(provider: "A") } }
                else if stage == "chat" {
                    for try await _ in old.makeChat(provider: "A").send(model: "m", messages: []) {}
                } else {
                    let session = old.makeSignIn(provider: "A")
                    _ = try await MagpieAccounts.background { try session.start() }
                    if case .success = await session.waitForResult() { Issue.record("Old login succeeded") }
                }
            }
            await pause.entered()
            try accounts.signOut(provider: "A")
            try auth.saveAuthJSON(provider: "A", json: "new")
            pause.release()
            _ = try? await work.value
            #expect(try auth.loadAuthJSON(provider: "A") == "new")
            #expect(try auth.loadAuthJSON(provider: "B") == "other")
            #expect(throws: CancellationError.self) { _ = try old.usage(provider: "A") }
        }
    }
}
