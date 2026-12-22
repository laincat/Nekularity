import Foundation
import Testing
@testable import NekularityKit

/// The injected transport holds a real client request. A write received here
/// can still complete after its local player loses permission to report.
private actor SwitchProgressEndpoint {
    private struct Position: Decodable { let PlaybackPositionTicks: Int64 }
    private let arrived = AsyncStream<Void>.makeStream()
    private let release = AsyncStream<Void>.makeStream()
    private let holdFirst: Bool
    private(set) var accepted: [Int64] = []
    private(set) var completed: [Int64] = []

    init(holdFirst: Bool = false) { self.holdFirst = holdFirst }

    nonisolated func client() -> MediaServerClient {
        MediaServerClient(deviceID: "fixture") { try await self.send($0) }
    }

    private func send(_ request: MediaServerClient.Request) async throws -> MediaServerClient.Response {
        guard request.method == "POST", request.url == "https://fixture.invalid/Users/user/Items/item/UserData",
              let body = request.body else { throw URLError(.badServerResponse) }
        let ticks = try JSONDecoder().decode(Position.self, from: body).PlaybackPositionTicks
        accepted.append(ticks)
        if holdFirst && accepted.count == 1 {
            arrived.continuation.finish()
            for await _ in release.stream { break }
        }
        completed.append(ticks)
        return .init(status: 204)
    }

    func waitForFirst() async { for await _ in arrived.stream { break } }
    func unblock() { release.continuation.finish() }
}

@MainActor
@Suite("Server playback through real profile commits", .timeLimit(.minutes(1)))
struct MediaProfileSwitchTests {
    private struct Rejected: Error {}

    @MainActor private struct Opening {
        let shelf: ShelfStore
        let servers: MediaServerStore
        let playback: MediaServerStore.Playback

        init(_ directory: URL, endpoint: SwitchProgressEndpoint) throws {
            let tokens = MemoryMediaTokenStore()
            try tokens.save(id: "server", token: "test-only")
            let store = MediaServerStore(directory: directory, tokens: tokens)
            let server = try #require(store.servers.first)
            playback = try store.openPlayback(server: server, itemID: "item", client: endpoint.client())
            servers = store
            shelf = ShelfStore(directory: directory)
        }

        // Same admission and synchronous enqueue order as the three App
        // callbacks. This suite does not present a player or run AppModel.
        func callback(_ seconds: Double) -> Task<MediaServerStore.ProgressResult, Never>? {
            guard servers.isCurrentPlayback(playback) else { return nil }
            shelf.recordVideo(provider: "NAS", videoID: "item", title: "Film", serverID: "server",
                              seconds: seconds, duration: 100)
            return servers.reportProgress(playback, seconds: seconds)
        }
    }

    @MainActor private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let defaults: UserDefaults
        let profiles: ProfileStore
        let a: String
        let b: String

        init() throws {
            guard let preferences = UserDefaults(suiteName: root.lastPathComponent) else { throw Rejected() }
            defaults = preferences
            profiles = ProfileStore(support: root, defaults: defaults)
            a = profiles.activeID
            b = try profiles.create(name: "B").id
            let server = MediaServer(id: "server", kind: .jellyfin, name: "NAS",
                                     baseURL: "https://fixture.invalid", userID: "user")
            for id in [a, b] {
                let directory = profiles.directory(for: id)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try JSONEncoder().encode([server]).write(to: directory.appending(path: "media-servers.json"))
            }
        }

        func cleanup() {
            defaults.removePersistentDomain(forName: root.lastPathComponent)
            try? FileManager.default.removeItem(at: root)
        }

        func coldSeconds(_ id: String) -> Int? {
            ShelfStore(directory: profiles.directory(for: id)).entry(serverID: "server", id: "item")?.seconds
        }
    }

    @Test func committedSwitchRejectsQueuedAndLateCallbacksBeforeReopening() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let endpoint = SwitchProgressEndpoint(holdFirst: true)
        let old = try Opening(f.profiles.activeDirectory, endpoint: endpoint)
        let otherEndpoint = SwitchProgressEndpoint()
        let initial = old.callback(11)
        let sent = try #require(initial)
        await endpoint.waitForFirst()
        var queued: Task<MediaServerStore.ProgressResult, Never>?
        let comic = ShelfComic(source: "other", id: "work", title: "Other")
        old.shelf.record(ShelfHistory(comic: comic, page: 1))
        old.shelf.progressSaveDelay = .seconds(60)
        var flushes = 0
        let second = try await f.profiles.prepareSwitch(to: f.b, flush: {
            flushes += 1
            old.shelf.flush()
            guard !old.shelf.hasPendingWrites else { throw Rejected() }
        }) { directory, _ in
            #expect(f.profiles.activeID == f.a && old.servers.isCurrentPlayback(old.playback))
            // A final player callback during the build is still valid locally.
            // Its server write is behind the held request at the commit point.
            queued = old.callback(22)
            #expect(old.shelf.updateProgress(source: "other", id: "work", page: 7))
            return try Opening(directory, endpoint: otherEndpoint)
        }
        old.servers.retireProgressReports()
        let drain = Task { @MainActor in await old.servers.finishProgressReports() }
        #expect(flushes == 2 && f.profiles.activeID == f.b)
        #expect(!old.shelf.hasPendingWrites && !old.servers.isCurrentPlayback(old.playback))
        #expect(old.callback(33) == nil)
        #expect(await old.servers.reportProgress(old.playback, seconds: 34).value == .discarded)
        #expect(f.coldSeconds(f.a) == 22 && f.coldSeconds(f.b) == nil)
        let current = second.callback(44)
        let active = try #require(current)
        #expect(await active.value == .sent)
        #expect(f.coldSeconds(f.b) == 44)
        #expect(await otherEndpoint.completed == [440_000_000])
        #expect(await endpoint.accepted == [110_000_000])
        #expect(await endpoint.completed.isEmpty)

        // Begin returning to A before A's transport responds. B remains
        // current during the build and the old player must stay retired.
        let joining = AsyncStream<Void>.makeStream()
        let returning = Task { @MainActor in
            try await f.profiles.prepareSwitch(to: f.a, flush: { second.shelf.flush() }) { directory, _ in
                joining.continuation.finish()
                await drain.value
                try Task.checkCancellation()
                #expect(await endpoint.completed == [110_000_000])
                return try Opening(directory, endpoint: endpoint)
            }
        }
        for await _ in joining.stream { break }
        #expect(f.profiles.activeID == f.b && second.servers.isCurrentPlayback(second.playback))
        #expect(old.callback(50) == nil)
        await endpoint.unblock()
        let fresh = try await returning.value
        second.servers.retireProgressReports()
        await second.servers.finishProgressReports()
        let queuedResult = await queued?.value
        #expect(await sent.value == .discarded)
        #expect(queuedResult == .discarded)
        #expect(fresh.shelf.entry(source: "other", id: "work")?.page == 7)
        #expect(fresh.shelf.entry(serverID: "server", id: "item")?.seconds == 22)
        #expect(f.profiles.activeID == f.a && !fresh.servers.isCurrentPlayback(old.playback))
        #expect(second.callback(55) == nil)
        let resumed = fresh.callback(3)
        let replay = try #require(resumed)
        #expect(await replay.value == .sent)
        #expect(old.callback(66) == nil)
        #expect(await endpoint.accepted == [110_000_000, 30_000_000])
        #expect(await endpoint.completed == [110_000_000, 30_000_000])
        #expect(await otherEndpoint.accepted == [440_000_000])
        #expect(f.coldSeconds(f.a) == 3 && f.coldSeconds(f.b) == 44)
    }

    @Test func cancellationWhileWaitingForAServiceWriteKeepsPlayback() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let started = AsyncStream<Void>.makeStream()
        let waiting = AsyncStream<Void>.makeStream()
        let release = DispatchSemaphore(value: 0)
        var operations = ServiceOperations()
        operations.remove = { _, _ in
            started.continuation.finish()
            guard release.wait(timeout: .now() + 10) == .success else { throw Rejected() }
        }
        operations.forget = { _ in }
        operations.list = { _ in [] }
        let services = ServiceStore(directory: f.root.appending(path: "Services"),
                                    defaults: f.defaults, operations: operations)
        let endpoint = SwitchProgressEndpoint()
        let old = try Opening(f.profiles.activeDirectory, endpoint: endpoint)
        let package = Task { @MainActor in await services.remove("fixture") }
        defer { release.signal() }
        for await _ in started.stream { break }
        let selection = Task { @MainActor in
            try await services.prepareForSwitch(valid: { f.profiles.activeID == f.a }, waiting: { visible in
                if visible { waiting.continuation.finish() }
            })
        }
        for await _ in waiting.stream { break }
        let during = old.callback(8)
        selection.cancel()
        do {
            try await selection.value
            Issue.record("Cancelled selection was admitted")
        } catch is CancellationError {}
        let after = old.callback(14)
        release.signal()
        await package.value
        #expect(services.error == nil && f.profiles.activeID == f.a)
        let duringResult = await during?.value
        let afterResult = await after?.value
        #expect(duringResult == .sent && afterResult == .sent)
        #expect(await endpoint.completed == [80_000_000, 140_000_000])
        #expect(f.coldSeconds(f.a) == 14 && f.coldSeconds(f.b) == nil)
    }

    @Test(arguments: ["build", "cancel", "finalFlush"])
    func rejectedSwitchKeepsTheOriginalPlayerWritable(_ failure: String) async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let endpoint = SwitchProgressEndpoint()
        let old = try Opening(f.profiles.activeDirectory, endpoint: endpoint)
        let attempt = Task { @MainActor in
            var flushes = 0
            do {
                let _: URL = try await f.profiles.prepareSwitch(to: f.b, flush: {
                    flushes += 1
                    old.shelf.flush()
                    guard !old.shelf.hasPendingWrites else { throw Rejected() }
                }) { directory, _ in
                    if failure == "build" { throw Rejected() }
                    if failure == "cancel" { withUnsafeCurrentTask { $0?.cancel() } }
                    if failure == "finalFlush" {
                        old.shelf.fileWriter = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
                        old.shelf.record(ShelfHistory(comic: ShelfComic(source: "other", id: "work", title: "Other"), page: 9))
                    }
                    return directory
                }
                Issue.record("Unexpected profile commit")
            } catch is CancellationError {
                #expect(failure == "cancel" && flushes == 1)
            } catch is Rejected {
                #expect(failure == "build" ? flushes == 1 : failure == "finalFlush" && flushes == 2)
            }
        }
        try await attempt.value
        #expect(f.profiles.activeID == f.a && old.servers.isCurrentPlayback(old.playback))
        #expect(old.shelf.hasPendingWrites == (failure == "finalFlush"))
        old.shelf.fileWriter = nil
        let accepted = old.callback(17)
        let write = try #require(accepted)
        #expect(await write.value == .sent)
        #expect(await endpoint.completed == [170_000_000])
        #expect(f.coldSeconds(f.a) == 17 && f.coldSeconds(f.b) == nil)
        if failure == "finalFlush" {
            let recovered = ShelfStore(directory: f.profiles.activeDirectory)
            #expect(recovered.entry(source: "other", id: "work")?.page == 9)
        }
    }
}
