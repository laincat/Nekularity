#if DEBUG && targetEnvironment(simulator)
import Foundation
import Observation
import SwiftUI
@testable import NekularityKit

/// A separate scene keeps AppModel's widget, credential and profile startup
/// out of the disposable store. Only the service worker waits on the gate.
struct ServiceProfileSwitchFixture: App {
    static let operation = ProcessInfo.processInfo.environment["NK_SERVICE_SWITCH_TEST"]

    var body: some Scene {
        WindowGroup { SwitchFixtureView() }
    }
}

private struct SwitchFixtureView: View {
    @State private var fixture: SwitchFixture?
    @State private var failure: String?
    @State private var cleaned = false

    var body: some View {
        ZStack {
            if cleaned {
                Text("Cleaned").accessibilityIdentifier("switch.fixture.cleaned")
            } else if let failure {
                Text(failure)
            } else if let fixture {
                @Bindable var session = fixture
                VStack {
                    status(fixture)
                        .accessibilityIdentifier("switch.fixture.root.status")
                        .accessibilityHidden(fixture.presented)
                    Button("Clean up") {
                        do {
                            try fixture.cleanup()
                            cleaned = true
                        } catch { failure = error.localizedDescription }
                    }
                    .disabled(!fixture.finished)
                    .accessibilityIdentifier("switch.fixture.cleanup")
                }
                .sheet(isPresented: $session.presented) {
                    ProfilesView(profiles: fixture.profiles, switchTo: fixture.select)
                        .safeAreaInset(edge: .bottom) {
                            HStack {
                                status(fixture).accessibilityIdentifier("switch.fixture.sheet.status")
                                Button("Release") { fixture.release() }
                                    .accessibilityIdentifier("switch.fixture.release")
                                    .disabled(fixture.released)
                            }.padding(8)
                        }
                }
            } else {
                ProgressView()
            }
        }
        .task {
            guard fixture == nil else { return }
            do {
                let session = try SwitchFixture()
                fixture = session
                try await session.run()
            } catch { failure = error.localizedDescription }
        }
    }

    private func status(_ session: SwitchFixture) -> some View {
        Text(verbatim: "\(session.profiles.active.name) \(session.requests) \(session.commits) \(session.result)")
            .accessibilityValue(Text(verbatim: session.rejection))
    }
}

@MainActor @Observable
private final class SwitchFixture {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let defaults: UserDefaults
    private let gate = DispatchSemaphore(value: 0)
    private let operation: String
    private let serviceID = "service.switchtest"
    let profiles: ProfileStore
    @ObservationIgnored private lazy var services = makeServices()
    var presented = false
    private(set) var released = false
    private(set) var finished = false
    private(set) var result = "starting"
    private(set) var rejection = ""
    private(set) var requests = 0
    private(set) var commits = 0

    init() throws {
        guard let mode = ServiceProfileSwitchFixture.operation, ["install", "remove", "reject"].contains(mode),
              let suite = UserDefaults(suiteName: root.lastPathComponent) else { throw CocoaError(.fileReadUnknown) }
        operation = mode
        defaults = suite
        let profiles = ProfileStore(support: root, defaults: suite)
        self.profiles = profiles
        profiles.rename(profiles.activeID, to: "Original")
        try profiles.create(name: "Target")
    }

    private func makeServices() -> ServiceStore {
        var operations = ServiceOperations()
        let install = operations.install, remove = operations.remove
        let began: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.result = self.operation
            self.presented = true
        }
        let block: @Sendable () throws -> Void = { [gate] in
            Task { @MainActor in began() }
            guard !Thread.isMainThread, gate.wait(timeout: .now() + 90) == .success else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        if operation == "remove" {
            operations.remove = { directory, id in
                try block()
                try remove(directory, id)
            }
        } else {
            operations.install = { directory, origin, digest, archive in
                try block()
                return try install(directory, origin, digest, archive)
            }
        }
        return ServiceStore(directory: profiles.activeDirectory.appending(path: "Services"),
                            defaults: defaults, operations: operations)
    }

    func run() async throws {
        let source = services
        let archive = root.appending(path: "fixture.zip")
        guard let package = Data(base64Encoded: Self.package, options: .ignoreUnknownCharacters) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try (operation == "reject" ? Data("invalid".utf8) : package).write(to: archive)
        let directory = profiles.activeDirectory.appending(path: "Services")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if operation == "remove" {
            await source.install(from: archive)
            guard source.records.map(\.id) == [serviceID] else { throw CoreError(source.error ?? "Seed failed") }
            try source.accounts.set(service: serviceID, key: "probe", value: "fixture")
            await source.remove(serviceID)
        } else {
            await source.install(from: archive)
        }
        // Read the original directory again, independently of the switched store.
        let cold = ServiceStore(directory: directory, defaults: defaults)
        await cold.reload()
        let expected = operation == "install" ? [serviceID] : []
        guard released, cold.error == nil, cold.records.map(\.id) == expected,
              source.records == cold.records, (source.error != nil) == (operation == "reject"),
              try source.accounts.values(service: serviceID).isEmpty else {
            throw CoreError(source.error ?? cold.error ?? "Unexpected package or account state")
        }
        if let message = source.error {
            rejection = CoreError(message).localizedDescription
            result = "rejected"
        } else {
            result = operation == "install" ? "installed" : "removed"
        }
        finished = true
    }

    func release() {
        guard !released else { return }
        released = true
        gate.signal()
    }

    func select(_ id: String, waiting: @MainActor (Bool) -> Void) async throws {
        requests += 1
        let original = profiles.activeID, source = services
        try await source.prepareForSwitch(valid: {
            self.services === source && self.profiles.activeID == original && original != id &&
                self.profiles.profiles.contains { $0.id == id }
        }, waiting: waiting)
        do {
            services = try await profiles.prepareSwitch(to: id, flush: {}) { directory, _ in
                let target = directory.appending(path: "Services")
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                let next = ServiceStore(directory: target, defaults: self.defaults)
                await next.reload()
                guard next.error == nil, next.records.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                return next
            }
            commits += 1
        } catch {
            source.resumeAfterFailedSwitch()
            throw error
        }
    }

    func cleanup() throws {
        guard finished, !presented, ProfileStore(support: root, defaults: defaults).activeID == profiles.activeID else {
            throw CocoaError(.fileReadCorruptFile)
        }
        defaults.removePersistentDomain(forName: root.lastPathComponent)
        try FileManager.default.removeItem(at: root)
    }

    // Stored ZIP of service.json (service.switchtest, no permissions) and
    // index.mjs (a no-op handle). The real Core validates and installs it.
    private static let package = """
    UEsDBBQAAAAAAAAAIQD/5X3WcgAAAHIAAAAMAAAAc2VydmljZS5qc29ueyJpZCI6InNlcnZpY2Uu
    c3dpdGNodGVzdCIsIm5hbWUiOiJTd2l0Y2giLCJ2ZXJzaW9uIjoiMSIsImtpbmQiOiJzZXJ2aWNl
    LmpzIiwiZW50cnkiOiJpbmRleC5tanMiLCJwZXJtaXNzaW9ucyI6W119UEsDBBQAAAAAAAAAIQBc
    PrCAKQAAACkAAAAJAAAAaW5kZXgubWpzZXhwb3J0IGZ1bmN0aW9uIGhhbmRsZSgpIHsgcmV0dXJu
    IG51bGw7IH1QSwECFAAUAAAAAAAAACEA/+V91nIAAAByAAAADAAAAAAAAAAAAAAAgAEAAAAAc2Vy
    dmljZS5qc29uUEsBAhQAFAAAAAAAAAAhAFw+sIApAAAAKQAAAAkAAAAAAAAAAAAAAIABnAAAAGlu
    ZGV4Lm1qc1BLBQYAAAAAAgACAHEAAADsAAAAAAA=
    """
}
#endif
