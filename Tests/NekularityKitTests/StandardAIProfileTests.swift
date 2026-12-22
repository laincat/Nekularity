import Foundation
import Testing
@testable import NekularityKit

@MainActor
@Suite("Standard AI profile ownership")
struct StandardAIProfileTests {
    @MainActor private final class Keys: StandardAICredentials {
        var values: [String: String] = [:]
        var reads = 0
        func load(vendor: String) throws -> String? { reads += 1; return values[vendor] }
        func save(vendor: String, key: String) throws { values[vendor] = key }
        func remove(vendor: String) throws { values[vendor] = nil }
    }

    @MainActor private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "ai-profile-" + UUID().uuidString
        let defaults: UserDefaults
        let legacySettings = Data(#"{"protocol":"chat","baseURL":"https://legacy.invalid","model":"legacy","anthropicVersion":"","maxTokens":128}"#.utf8)
        let profiles: ProfileStore
        let legacy = Keys()
        var banks: [String: Keys] = [:]

        init() {
            let prefs = UserDefaults(suiteName: suite)!
            defaults = prefs
            prefs.set(legacySettings, forKey: "standardAI")
            profiles = ProfileStore(support: root, defaults: prefs)
            legacy.values["OpenAI"] = "LEGACY_ONLY"
        }

        func close() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        func open(_ root: URL, _ service: String) -> StandardAIProfile {
            StandardAIProfile(root: root, service: service, opening: UUID()) { name in
                if name == "com.laincat.nekularity.standardai" { return self.legacy }
                if let existing = self.banks[name] { return existing }
                let keys = Keys()
                self.banks[name] = keys
                return keys
            }
        }

        func current() -> StandardAIProfile {
            open(profiles.activeDirectory, profiles.keychainService(for: profiles.activeID))
        }
    }

    @Test func targetDuringBuildAndReturnToAUseOnlyTheirOwnFilesAndKeys() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let profiles = fixture.profiles
        let id = profiles.activeID
        let second = try profiles.create(name: "B")
        let a = fixture.current()
        let config = StandardAIConfig(protocol: .chat, baseURL: "https://a.invalid/v1", model: "model-a")
        try a.save(config)
        try a.saveKey("KEY_A")
        var responses = config
        responses.protocol = .responses
        try a.select(.responses)
        #expect(a.config == responses)
        #expect(try a.loadKey() == "KEY_A")
        #expect(a.config.baseURL == config.baseURL)
        a.retire()
        let b = try await profiles.prepareSwitch(to: second.id, flush: {}) { root, service in
            #expect(profiles.activeID == id)
            return fixture.open(root, service)
        }
        #expect(b.config == StandardAIConfig())
        #expect(try b.loadKey() == nil)
        try b.save(StandardAIConfig(baseURL: "https://b.invalid/v1", model: "model-b"))
        try b.saveKey("KEY_B")
        #expect(try b.loadKey() == "KEY_B")
        try b.removeKey()
        #expect(try b.loadKey() == nil)
        try b.saveKey("KEY_B")
        b.retire()
        let returned = try await profiles.prepareSwitch(to: id, flush: {}) { root, service in fixture.open(root, service) }
        #expect(returned.opening != a.opening)
        #expect(returned.config == responses)
        #expect(try returned.loadKey() == "KEY_A")
        #expect(throws: CancellationError.self) { try a.save(StandardAIConfig()) }
        #expect(throws: CancellationError.self) { try a.removeKey() }
        #expect(throws: CancellationError.self) { _ = try b.loadKey() }
        try profiles.remove(second.id)
        let next = try profiles.create(name: "B")
        #expect(next.id != second.id)
        let recreated = fixture.open(profiles.directory(for: next.id), profiles.keychainService(for: next.id))
        #expect(recreated.config == StandardAIConfig())
        #expect(try recreated.loadKey() == nil)
        let cold = ProfileStore(support: fixture.root, defaults: fixture.defaults)
        let first = fixture.open(cold.activeDirectory, cold.keychainService(for: cold.activeID))
        #expect(first.config == responses)
        #expect(try first.loadKey() == "KEY_A")
        #expect(fixture.legacy.reads == 0)
        #expect(fixture.legacy.values == ["OpenAI": "LEGACY_ONLY"])
        #expect(fixture.defaults.data(forKey: "standardAI") == fixture.legacySettings)
        #expect(fixture.banks.count == 3)
    }

    @Test func vendorAndCredentialScopeAreIndependentEvenAtTheSameRoot() throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let root = fixture.profiles.activeDirectory
        let a = fixture.open(root, "synthetic.first")
        try a.saveKey("KEY_ONE")
        try a.save(StandardAIConfig(baseURL: "https://first.invalid", model: "one"))
        try a.select(.messages)
        #expect(a.config == StandardAIConfig(protocol: .messages))
        #expect(try a.loadKey() == nil)
        try a.saveKey("KEY_TWO")
        try a.save(StandardAIConfig(protocol: .messages, baseURL: "https://second.invalid", model: "two"))
        try a.select(.responses)
        #expect(a.config.model == "one")
        #expect(a.config.baseURL == "https://first.invalid")
        #expect(try a.loadKey() == "KEY_ONE")
        a.retire()
        let restored = fixture.open(root, "synthetic.first")
        try restored.select(.messages)
        #expect(restored.config.model == "two")
        #expect(try restored.loadKey() == "KEY_TWO")
        restored.retire()
        let rotated = fixture.open(root, "synthetic.second")
        #expect(rotated.config == StandardAIConfig())
        #expect(try rotated.loadKey() == nil)
        let files = try FileManager.default.contentsOfDirectory(at: root.appending(path: "StandardAI"), includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let file = try #require(files.first)
        let bytes = try Data(contentsOf: file)
        #expect(!String(decoding: bytes, as: UTF8.self).contains("KEY_"))
    }

    @Test func failedSwitchReopensOnlyThePreviousScope() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let profiles = fixture.profiles
        let id = profiles.activeID
        let b = try profiles.create(name: "B")
        let a = fixture.current()
        try a.save(StandardAIConfig(model: "original"))
        try a.saveKey("KEY_A")
        a.retire()
        do {
            let _: Bool = try await profiles.prepareSwitch(to: b.id, flush: {}) { _, _ in throw CocoaError(.fileReadCorruptFile) }
            Issue.record("Unexpected successful switch")
        } catch is CocoaError {}
        let restored = fixture.current()
        #expect(profiles.activeID == id)
        #expect(restored.opening != a.opening)
        #expect(restored.config.model == "original")
        #expect(try restored.loadKey() == "KEY_A")
        #expect(throws: CancellationError.self) { try a.saveKey("LATE") }
        #expect(try restored.loadKey() == "KEY_A")
        #expect(throws: CancellationError.self) { try a.save(StandardAIConfig(model: "late")) }
        #expect(fixture.current().config.model == "original")
    }

    @Test func failedWriteAndDamagedSettingsDoNotRebindOrEraseCredentials() throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let directory = fixture.profiles.activeDirectory.appending(path: "StandardAI", directoryHint: .isDirectory)
        let a = fixture.current()
        let expected = StandardAIConfig(baseURL: "https://first.invalid", model: "expected")
        try a.save(expected)
        try a.saveKey("SAVED_KEY")
        let revision = a.revision
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let file = try #require(files.first)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(throws: StandardAIError.self) { try a.select(.messages) }
        #expect(a.config == expected)
        #expect(a.revision == revision)
        a.retire()
        try FileManager.default.removeItem(at: file)
        let damaged = Data("invalid".utf8)
        try damaged.write(to: file)
        let restored = fixture.current()
        #expect(restored.settingsError != nil)
        #expect(throws: StandardAIError.self) { _ = try restored.loadKey() }
        #expect(throws: StandardAIError.self) { try restored.saveKey("WRONG") }
        #expect(throws: StandardAIError.self) { try restored.removeKey() }
        #expect(try Data(contentsOf: file) == damaged)
        #expect(fixture.banks.values.first?.reads == 0)
        try restored.save(expected)
        #expect(try restored.loadKey() == "SAVED_KEY")
    }

    @Test func changedCredentialsCancelQueuedWorkBeforeTheFirstCall() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let profile = fixture.current()
        try profile.saveKey("ORIGINAL")
        let request = StandardAIRequest()
        let job = request.start(in: profile, operation: {
            Issue.record("The superseded operation ran")
            return "unexpected"
        }, receive: { _ in Issue.record("Old value published") }, failure: { _ in Issue.record("Old error published") })
        try profile.removeKey()
        #expect(!request.isRunning)
        await job.value
        #expect(try profile.loadKey() == nil)
    }

    private actor Gate {
        private var pending: [CheckedContinuation<Void, Never>] = []
        private var ready: CheckedContinuation<Void, Never>?

        func hold() async {
            await withCheckedContinuation { continuation in
                pending.append(continuation)
                if pending.count == 3 { ready?.resume(); ready = nil }
            }
        }

        func waitUntilStarted() async {
            if pending.count < 3 { await withCheckedContinuation { ready = $0 } }
        }

        func release() {
            for waiter in pending { waiter.resume() }
            pending.removeAll()
        }
    }

    @Test func oldModelStreamAndGeneratorNeverPublishIntoAReopenedProfile() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let first = fixture.current()
        let catalog = StandardAIRequest(), generator = StandardAIRequest(), chat = StandardAIRequest()
        var events: [String] = []
        let gate = Gate()
        let model = catalog.start(in: first, operation: {
            await gate.hold()
            return "late model"
        }, receive: { events.append($0) }, failure: { _ in events.append("error") })
        let preview = generator.start(in: first, operation: { () async throws -> String in
            await gate.hold()
            throw StandardAIError("late failure")
        }, receive: { events.append($0) }, failure: { _ in events.append("late generator") })
        let stream = chat.startStream(in: first, operation: { emit in
            await gate.hold()
            emit("stale delta")
            return "stale answer"
        }, receive: { events.append($0) }, delta: { events.append($0) }, failure: { _ in events.append("chat failure") })
        await gate.waitUntilStarted()
        first.retire()
        #expect(!catalog.isRunning && !generator.isRunning && !chat.isRunning)
        let current = fixture.current()
        let fresh = catalog.start(in: current, operation: { "fresh" }, receive: { events.append($0) }, failure: { _ in })
        await gate.release()
        await model.value
        await preview.value
        await stream.value
        await fresh.value
        let refused = generator.start(in: first, operation: { Issue.record("Retired request ran"); return "late" },
                                      receive: { events.append($0) }, failure: { _ in events.append("stale") })
        await refused.value
        #expect(events == ["fresh"])
    }
}
