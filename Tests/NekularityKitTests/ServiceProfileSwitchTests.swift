import Foundation
import Testing
@testable import NekularityKit

/// A real background operation can be held without blocking the main actor.
private final class PackageWriteGate: @unchecked Sendable {
    private let started = AsyncStream<Void>.makeStream()
    private let latch = DispatchSemaphore(value: 0)

    func block() throws {
        started.continuation.finish()
        guard !Thread.isMainThread, latch.wait(timeout: .now() + 10) == .success else {
            throw CoreServiceError.core("fixture timeout")
        }
    }

    func waitForStart() async {
        var iterator = started.stream.makeAsyncIterator()
        _ = await iterator.next()
    }

    func release() { latch.signal() }
}

@MainActor
@Suite("Profile selection while a service package write is in progress")
struct ServiceProfileSwitchTests {
    @MainActor private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let defaults: UserDefaults
        let store: ServiceStore
        let profiles: ProfileStore
        let gate = PackageWriteGate()
        let archive: URL
        var waiting: [Bool] = []
        var startedSwitches: [String] = []
        let shown = AsyncStream<Void>.makeStream()

        init(fail: Bool = false, failList: Bool = false) throws {
            defaults = UserDefaults(suiteName: root.lastPathComponent)!
            profiles = ProfileStore(support: root, defaults: defaults)
            archive = root.appending(path: "fixture.zip")
            try Data([1]).write(to: archive)
            let gate = self.gate
            let item = ServiceRecord(id: "fixture", name: "Fixture", version: "1", origin: "fixture",
                                     sha256: "test", installed: "1", dir: "fixture", permissions: [])
            var operations = ServiceOperations()
            operations.install = { _, _, _, _ in
                try gate.block()
                if fail { throw CoreServiceError.core("fixture write failure") }
                return item
            }
            operations.remove = { _, _ in
                try gate.block()
                if fail { throw CoreServiceError.core("fixture write failure") }
            }
            operations.forget = { _ in }
            operations.list = { _ in
                if failList { throw CoreServiceError.unreadable("测试列表") }
                return fail ? [] : [item]
            }
            store = ServiceStore(directory: root.appending(path: "Services"), defaults: defaults, operations: operations)
        }

        func cleanup() {
            defaults.removePersistentDomain(forName: root.lastPathComponent)
            try? FileManager.default.removeItem(at: root)
        }

        func write(removing: Bool) async -> Task<Void, Never> {
            let task = Task { @MainActor in
                if removing { await self.store.remove("fixture") }
                else { await self.store.install(from: self.archive) }
            }
            await gate.waitForStart()
            return task
        }

        func select(_ target: String, failBuild: Bool = false) async throws {
            let original = profiles.activeID
            try await store.prepareForSwitch(valid: {
                self.profiles.activeID == original && target != original && self.profiles.profiles.contains { $0.id == target }
            }, waiting: { value in
                self.waiting.append(value)
                if value { self.shown.continuation.finish() }
            })
            startedSwitches.append(target)
            do {
                try await profiles.prepareSwitch(to: target, flush: {}) { _, _ in
                    if failBuild { throw CocoaError(.fileReadCorruptFile) }
                }
            } catch {
                store.resumeAfterFailedSwitch()
                throw error
            }
        }

        func waitUntilShown() async {
            var iterator = shown.stream.makeAsyncIterator()
            _ = await iterator.next()
        }
    }

    @Test func noWriteSwitchesDirectlyAndFailedBuildAllowsRetry() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let original = f.profiles.activeID
        let target = try f.profiles.create(name: "New").id
        await #expect(throws: CocoaError.self) { try await f.select(target, failBuild: true) }
        #expect(f.profiles.activeID == original && f.waiting.isEmpty)
        try await f.select(target)
        #expect(f.startedSwitches == [target, target] && f.profiles.activeID == target)
        #expect(f.waiting.isEmpty)
    }

    @Test func writeSuccessAutomaticallySwitchesOnceForExistingAndNewProfiles() async throws {
        for removing in [false, true] {
            let f = try Fixture()
            defer { f.cleanup() }
            let original = f.profiles.activeID
            let other = try f.profiles.create(name: "Existing").id
            let write = await f.write(removing: removing)
            let target: String
            if removing { target = other }
            else { target = try f.profiles.create(name: "New").id }
            let selection = Task { try await f.select(target) }
            await f.waitUntilShown()
            #expect(f.profiles.activeID == original && f.startedSwitches.isEmpty)
            #expect(f.waiting == [true])
            await #expect(throws: CancellationError.self) { try await f.select(target) }
            f.gate.release()
            await write.value
            try await selection.value
            #expect(f.startedSwitches == [target] && f.profiles.activeID == target)
            #expect(f.waiting == [true, false])
            #expect(!f.store.installing && f.store.removing == nil)
        }
    }

    @Test func cancelOnlyStopsTheSelectionAndLaterWritesCannotTriggerIt() async throws {
        for removing in [false, true] {
            let f = try Fixture()
            defer { f.cleanup() }
            let original = f.profiles.activeID
            let target = try f.profiles.create(name: "Other").id
            let write = await f.write(removing: removing)
            let selection = Task { try await f.select(target) }
            await f.waitUntilShown()
            selection.cancel()
            await #expect(throws: CancellationError.self) { try await selection.value }
            #expect(f.waiting == [true, false] && f.startedSwitches.isEmpty)
            #expect(f.store.installing || f.store.removing != nil)
            #expect(!write.isCancelled && f.profiles.activeID == original)
            f.gate.release()
            await write.value
            #expect(f.store.error == nil && f.startedSwitches.isEmpty)
            f.gate.release()
            await f.store.install(from: f.archive)
            #expect(f.profiles.activeID == original && f.startedSwitches.isEmpty)
        }
    }

    @Test func writeOrRefreshFailureStaysInOriginalProfileAndNeverRearms() async throws {
        for removing in [false, true] {
            for failList in [false, true] {
                let f = try Fixture(fail: !failList, failList: failList)
                defer { f.cleanup() }
                let original = f.profiles.activeID
                let target = try f.profiles.create(name: "Other").id
                let write = await f.write(removing: removing)
                let selection = Task { try await f.select(target) }
                await f.waitUntilShown()
                f.gate.release()
                await write.value
                do {
                    try await selection.value
                    Issue.record("Failed package operation started a switch")
                } catch {
                    #expect(error.localizedDescription.contains(failList ? "测试列表" : "fixture write failure"))
                }
                #expect(f.waiting == [true, false] && f.startedSwitches.isEmpty && f.profiles.activeID == original)
                try await f.select(target)
                #expect(f.startedSwitches == [target] && f.profiles.activeID == target)
            }
        }
    }

    @Test func cancelledIntentCannotConsumeTheNextSelectionForTheSameOperation() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let first = try f.profiles.create(name: "First").id
        let second = try f.profiles.create(name: "Second").id
        let write = await f.write(removing: true)
        let old = Task { try await f.select(first) }
        await f.waitUntilShown()
        old.cancel()
        await #expect(throws: CancellationError.self) { try await old.value }
        let (stream, shown) = AsyncStream<Void>.makeStream()
        let next = Task { @MainActor in
            try await f.store.prepareForSwitch(valid: { true }, waiting: { if $0 { shown.finish() } })
            f.startedSwitches.append(second)
        }
        var iterator = stream.makeAsyncIterator()
        _ = await iterator.next()
        old.cancel()
        f.gate.release()
        await write.value
        try await next.value
        #expect(f.startedSwitches == [second])
    }

    @Test func failedProfileBuildAfterSuccessfulWriteRestoresOriginalServiceAdmission() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let original = f.profiles.activeID
        let target = try f.profiles.create(name: "New").id
        let write = await f.write(removing: false)
        let selection = Task { try await f.select(target, failBuild: true) }
        await f.waitUntilShown()
        f.gate.release()
        await write.value
        await #expect(throws: CocoaError.self) { try await selection.value }
        #expect(f.profiles.activeID == original && f.waiting == [true, false])
        f.gate.release()
        await f.store.remove("fixture")
        #expect(f.store.error == nil && f.startedSwitches == [target])
        try await f.select(target)
        #expect(f.profiles.activeID == target && f.startedSwitches == [target, target])
    }

    @Test func disappearingTargetCannotStartSwitchOrPoisonTheNextIntent() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let original = f.profiles.activeID
        let removed = try f.profiles.create(name: "Removed").id
        let kept = try f.profiles.create(name: "Kept").id
        let write = await f.write(removing: false)
        let selection = Task { try await f.select(removed) }
        await f.waitUntilShown()
        try f.profiles.remove(removed)
        f.gate.release()
        await write.value
        await #expect(throws: CoreError.self) { try await selection.value }
        #expect(f.profiles.activeID == original && f.startedSwitches.isEmpty)
        try await f.select(kept)
        #expect(f.startedSwitches == [kept])
    }
}
