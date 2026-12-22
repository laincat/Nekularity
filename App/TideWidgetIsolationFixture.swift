#if DEBUG && targetEnvironment(simulator)
import Foundation
import NekularityKit
import SwiftUI

/// An independent scene. Nothing here attaches downloads, opens an app group
/// or invokes the normal activity-enumerating initializer.
struct TideWidgetIsolationFixture: App {
    static let requested = ProcessInfo.processInfo.environment["NK_WIDGET_ISOLATION"] == "1"

    var body: some Scene {
        WindowGroup { WidgetFixtureView() }
    }
}

private struct WidgetFixtureView: View {
    @State private var session: WidgetFixtureData?
    @State private var result = "starting"
    @State private var busy = false
    @State private var observing = true
    @State private var step = "initial"

    var body: some View {
        VStack(spacing: 12) {
            Text(verbatim: result).accessibilityIdentifier("widget.fixture.result")
            if let session {
                if observing {
                    VStack {
                        ForEach(["schema", "broken", "unreadable", "repair", "empty"], id: \.self) { input in
                            Button(input) {
                                step = input
                                do { try session.changeWatchlist(input) }
                                catch { result = "input failed " + input }
                            }.accessibilityIdentifier("widget.fixture." + input)
                        }
                    }
                    .onChange(of: session.profiles.watchlistSnapshot, initial: true) {
                        guard observing else { return }
                        do { result = try session.receiveChange(step) }
                        catch { result = "observation failed " + step }
                    }
                    Button("Switch") { run(session, rollback: false) }
                        .accessibilityIdentifier("widget.fixture.switch")
                    Button("Rollback") { run(session, rollback: true) }
                        .accessibilityIdentifier("widget.fixture.rollback")
                }
                Button("Clean up") {
                    do {
                        try session.cleanup()
                        self.session = nil
                        result = "cleaned"
                    } catch { result = "cleanup failed" }
                }.disabled(busy).accessibilityIdentifier("widget.fixture.cleanup")
            }
        }
        .buttonStyle(.bordered)
        .task {
            guard result == "starting" else { return }
            do { session = try WidgetFixtureData.make() }
            catch { result = "setup failed" }
        }
    }

    private func run(_ session: WidgetFixtureData, rollback: Bool) {
        observing = false
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                if rollback { result = try await session.failedSwitch() }
                else { result = try await session.switchAndDeliverLateChanges() }
            } catch { result = "switch failed " + session.stage }
        }
    }
}

@MainActor private final class WidgetFixtureData {
    private final class Counter { var calls = 0 }
    private struct BuildFailure: Error {}
    private struct Files: Equatable {
        let snapshot: Data
        let grant: Data
        let marker: Data
    }
    private let root: URL
    private let defaults: UserDefaults
    let profiles: ProfileStore
    private let bridge: TideWidgetBridge
    private let reloads: Counter
    private let file: URL
    private let marker: URL
    private var grant: URL { file.appendingPathExtension("grant") }
    private var watchlist: URL { profiles.activeDirectory.appending(path: "video-watchlist.json", directoryHint: .notDirectory) }
    private let first: TideWidgetProjection
    private var lastGood: Files?
    private(set) var stage = "initial"

    private static let one = Data(#"[{"key":"fixture","id":"x","title":"One"}]"#.utf8)
    private static let two = Data(#"[{"key":"fixture","id":"x","title":"One"},{"key":"fixture","id":"y","title":"Two"}]"#.utf8)

    static func make() throws -> WidgetFixtureData {
        let root = FileManager.default.temporaryDirectory.appending(path: "widget-" + UUID().uuidString, directoryHint: .isDirectory)
        guard let defaults = UserDefaults(suiteName: root.lastPathComponent) else { throw CocoaError(.fileReadUnknown) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        do { return try WidgetFixtureData(root: root, defaults: defaults) }
        catch {
            defaults.removePersistentDomain(forName: root.lastPathComponent)
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    private init(root: URL, defaults: UserDefaults) throws {
        self.root = root
        self.defaults = defaults
        let profiles = ProfileStore(support: root.appending(path: "data"), defaults: defaults)
        self.profiles = profiles
        guard !profiles.recoveryRequired else { throw CocoaError(.fileReadUnknown) }
        file = root.appending(path: "snapshot.json")
        marker = root.appending(path: "expiry.json")
        let counter = Counter()
        reloads = counter
        let writer = TideWidgetBridge(testStore: TideSnapshotStore(file: file), marker: marker) { counter.calls += 1 }
        bridge = writer
        try profiles.commitWatchlist(Self.one, expecting: profiles.watchlistSnapshot)
        first = Self.open(profiles, writer, defaults)
        first.shelf.recordVideo(provider: "fixture", videoID: "x", title: "One", seconds: 60, duration: 100)
    }

    private static func open(_ profiles: ProfileStore, _ bridge: TideWidgetBridge,
                             _ defaults: UserDefaults) -> TideWidgetProjection {
        let token = bridge.activate(profileID: profiles.activeID, defaults: defaults)
        return TideWidgetProjection(profiles: profiles, profileID: profiles.activeID,
                                    shelf: ShelfStore(directory: profiles.activeDirectory),
                                    novelShelf: NovelShelfStore(directory: profiles.activeDirectory),
                                    token: token, reading: { nil })
    }

    private func files() throws -> Files {
        try Files(snapshot: Data(contentsOf: file), grant: Data(contentsOf: grant), marker: Data(contentsOf: marker))
    }

    private func read(_ owner: TideWidgetProjection) throws -> TideSnapshot {
        guard let value = TideSnapshot.load(at: file), value.token == owner.token,
              profiles.activeID == owner.profileID, defaults.string(forKey: "tide.widget.profile") == owner.profileID,
              defaults.string(forKey: "tide.widget.token") == owner.token.uuidString,
              try Data(contentsOf: grant) == Data(owner.token.uuidString.utf8),
              try JSONDecoder().decode(Date.self, from: Data(contentsOf: marker)) == value.created.addingTimeInterval(86400),
              value.reading == nil else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }

    func changeWatchlist(_ input: String) throws {
        guard profiles.activeID == first.profileID else { throw CocoaError(.fileReadUnknown) }
        switch input {
        case "schema":
            // Valid array for the store, missing a required VideoRoute field.
            try profiles.commitWatchlist(Data(#"[{"key":"fixture","id":"x"}]"#.utf8), expecting: profiles.watchlistSnapshot)
        case "broken":
            try Data("[".utf8).write(to: watchlist, options: .atomic)
            profiles.activate(first.profileID)
        case "unreadable":
            try FileManager.default.removeItem(at: watchlist)
            try FileManager.default.createDirectory(at: watchlist, withIntermediateDirectories: false)
            profiles.activate(first.profileID)
        case "repair":
            try FileManager.default.removeItem(at: watchlist)
            try Self.two.write(to: watchlist, options: .atomic)
            profiles.activate(first.profileID)
        case "empty":
            try profiles.commitWatchlist(Data("[]".utf8), expecting: profiles.watchlistSnapshot)
        default: throw CocoaError(.fileReadUnknown)
        }
    }

    /// This runs only from the SwiftUI change observer. An invalid input must
    /// fail projection itself, not merely get hidden by publication deduplication.
    func receiveChange(_ input: String) throws -> String {
        let before = reloads.calls
        let projected = first.snapshot()
        first.publishIfCurrent(to: bridge)
        let value = try read(first)
        let current = try files()
        let source = profiles.watchlistSnapshot
        switch input {
        case "schema", "broken", "unreadable":
            guard projected == nil, source.profile == first.profileID,
                  (input == "schema" ? source.error == nil && source.data != nil : source.error != nil && source.data == nil),
                  reloads.calls == before, current == lastGood else { throw CocoaError(.fileReadCorruptFile) }
        default:
            guard projected != nil, reloads.calls == before + 1, current != lastGood,
                  source.error == nil, source.data == (input == "empty" ? Data("[]".utf8) : input == "repair" ? Self.two : Self.one)
            else { throw CocoaError(.fileReadCorruptFile) }
            lastGood = current
        }
        return "\(input) count=\(value.count) shelf=\(value.shelf) watching=\(value.watching ?? -1) reloads=\(reloads.calls)"
    }

    private func suspend() async throws {
        stage = "revoke"
        try await bridge.suspendBeforeSwitch()
        let before = reloads.calls
        first.publishIfCurrent(to: bridge)
        guard TideSnapshot.load(at: file) == nil, try Data(contentsOf: grant).isEmpty,
              !FileManager.default.fileExists(atPath: marker.path), before == reloads.calls else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    func failedSwitch() async throws -> String {
        let original = try read(first)
        let other = try profiles.create(name: "B")
        try await suspend()
        stage = "rollback"
        do {
            let _: Bool = try await profiles.prepareSwitch(to: other.id, flush: {}) { _, _ in throw BuildFailure() }
            throw CocoaError(.fileReadUnknown)
        } catch is BuildFailure { bridge.rollbackSwitch() }
        // Rollback writes a fresh JSON encoding. Compare the complete decoded
        // snapshot (including creation time), not dictionary key ordering.
        guard try read(first) == original, reloads.calls == 3 else { throw CocoaError(.fileReadCorruptFile) }
        try profiles.commitWatchlist(Self.two, expecting: profiles.watchlistSnapshot)
        first.publishIfCurrent(to: bridge)
        let next = try read(first)
        return "rollback restored count=\(next.count) shelf=\(next.shelf) reloads=\(reloads.calls)"
    }

    func switchAndDeliverLateChanges() async throws -> String {
        let original = try read(first)
        let other = try profiles.create(name: "B")
        // Capture two independent kinds of late work before changing profiles:
        // an observer callback, and an already computed, visibly different value.
        let notify = { [first, bridge] in first.publishIfCurrent(to: bridge) }
        first.shelf.recordVideo(provider: "fixture", videoID: "x", title: "One", seconds: 20, duration: 100)
        guard let delayed = first.snapshot(), delayed.watching == 20 else { throw CocoaError(.fileReadUnknown) }
        try await suspend()
        stage = "activate B"
        let _: URL = try await profiles.prepareSwitch(to: other.id, flush: {}) { directory, _ in directory }
        bridge.clear()
        let second = Self.open(profiles, bridge, defaults)
        try profiles.commitWatchlist(Self.one, expecting: profiles.watchlistSnapshot)
        second.shelf.recordVideo(provider: "fixture", videoID: "x", title: "One", seconds: 60, duration: 100)
        second.publishIfCurrent(to: bridge)
        let fresh = try read(second)
        guard fresh.token != original.token, fresh.count == original.count, fresh.shelf == original.shelf,
              fresh.watching == original.watching else { throw CocoaError(.fileReadCorruptFile) }
        stage = "late A"
        let before = try files()
        let calls = reloads.calls
        guard first.snapshot() == nil else { throw CocoaError(.fileReadCorruptFile) }
        notify()
        bridge.publish(delayed)
        guard try files() == before, try read(second) == fresh, reloads.calls == calls else {
            throw CocoaError(.fileReadCorruptFile)
        }
        stage = "current B"
        try profiles.commitWatchlist(Self.two, expecting: profiles.watchlistSnapshot)
        second.publishIfCurrent(to: bridge)
        let next = try read(second)
        return "switch equal payload, late A ignored, B count=\(next.count) shelf=\(next.shelf) reloads=\(reloads.calls)"
    }

    func cleanup() throws {
        defaults.removePersistentDomain(forName: root.lastPathComponent)
        try FileManager.default.removeItem(at: root)
        guard !FileManager.default.fileExists(atPath: root.path),
              defaults.persistentDomain(forName: root.lastPathComponent)?.isEmpty != false else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
#endif
