#if DEBUG && targetEnvironment(simulator)
import Foundation
import NekularityKit
import SwiftUI

/// Separate from AppModel. The production permission center owns both the
/// revoke and retry actions. The fixture only seeds, blocks and observes.
struct TidePermissionPersistenceFixture: App {
    static let requested = ProcessInfo.processInfo.environment["NK_PERMISSION_PERSISTENCE"] == "1"

    var body: some Scene {
        WindowGroup { PermissionPersistenceView() }
    }
}

private struct PermissionPersistenceView: View {
    @State private var session: PermissionPersistenceData?
    @State private var reopened: TideInterfaceStore?
    @State private var report = "starting"
    @State private var reads = 0

    var body: some View {
        VStack(spacing: 6) {
            if let session {
                let store = reopened ?? session.store
                NavigationStack {
                    TidePermissionCenterView()
                        .environment(store)
                        .onAppear {
                            if let reopened, store === reopened { report = "reopened" }
                        }
                }
                .id(ObjectIdentifier(store))
                HStack {
                    Button("Block") {
                        perform { try session.block(); return "blocked" }
                    }.accessibilityIdentifier("permission.fixture.block")
                    Button("Inspect") {
                        reads += 1
                        perform { "\(reads) " + (try session.inspect()) }
                    }.accessibilityIdentifier("permission.fixture.inspect")
                    Button("Restore") {
                        perform { try session.restoreAccess(); return "writable" }
                    }.accessibilityIdentifier("permission.fixture.restore")
                    Button("Reopen") {
                        perform {
                            reopened = try session.reopen()
                            return "reopening"
                        }
                    }.accessibilityIdentifier("permission.fixture.reopen")
                }
                .buttonStyle(.bordered)
                Button("Clean up") {
                    perform {
                        try session.cleanup()
                        reopened = nil
                        self.session = nil
                        return "cleaned"
                    }
                }.accessibilityIdentifier("permission.fixture.cleanup")
            }
            Text(verbatim: report).font(.caption)
                .accessibilityIdentifier("permission.fixture.report")
        }
        .task {
            guard report == "starting" else { return }
            perform {
                session = try PermissionPersistenceData.make()
                return "ready"
            }
        }
    }

    private func perform(_ action: () throws -> String) {
        do { report = try action() }
        catch { report = "fixture failed" }
    }
}

@MainActor private final class PermissionPersistenceData {
    private struct Failure: Error {}
    private let root: URL
    private let directory: URL
    private let file: URL
    private let rootID: UInt64
    private let directoryID: UInt64
    private let fileID: UInt64
    private let directoryMode: Int
    private let fileMode: Int
    private let original: Data
    private let grants: [TideAuthorizationRecord]
    private let audit: [TideAuthorizationEvent]
    private let target: TideInterfaceText
    private let control: TideInterfaceText
    private static let capability = "localData"
    let store: TideInterfaceStore

    static func make() throws -> PermissionPersistenceData {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        do { return try PermissionPersistenceData(root: root) }
        catch {
            // Initialization never changes permissions. Only this call created root.
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    private static func attributes(_ url: URL, type: FileAttributeType) throws -> (id: UInt64, mode: Int) {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == type,
              let id = attributes[.systemFileNumber] as? NSNumber,
              let mode = attributes[.posixPermissions] as? NSNumber else { throw Failure() }
        return (id.uint64Value, mode.intValue)
    }

    private static func text(_ id: String) throws -> TideInterfaceText {
        let page = TideInterface(id: "home", name: "Local", nodes: [TideNode(id: "title", kind: .header, title: id)])
        let access = TideCapabilityRequest(id: capability, kind: .data, purpose: "读取本地展示数据")
        let text = TideInterfaceText(id: id, name: id, main: TideMain(root: page.id, interfaces: [page], capabilities: [access]))
        try TideInterfaceCodec.validate(text)
        return text
    }

    private init(root: URL) throws {
        self.root = root
        rootID = try Self.attributes(root, type: .typeDirectory).id
        directory = root.appending(path: "authorizations", directoryHint: .isDirectory)
        file = directory.appending(path: "records.json", directoryHint: .notDirectory)
        target = try Self.text("user.target")
        control = try Self.text("user.control")
        let store = TideInterfaceStore(directory: root)
        self.store = store
        for text in [control, target] {
            guard store.authorize(text, decisions: [Self.capability: .always], detailPrefix: "本地测试：") else { throw Failure() }
        }
        grants = store.authorization.records
        audit = store.authorization.events
        original = try Data(contentsOf: file)
        let folder = try Self.attributes(directory, type: .typeDirectory)
        directoryID = folder.id
        directoryMode = folder.mode
        let snapshot = try Self.attributes(file, type: .typeRegular)
        fileID = snapshot.id
        fileMode = snapshot.mode
        guard grants.count == 2, audit.count == 2, audit.allSatisfy({ $0.decision == "always" }),
              try inspect() == "initial" else { throw Failure() }
    }

    private func checkOwner() throws {
        guard try Self.attributes(root, type: .typeDirectory).id == rootID,
              try Self.attributes(directory, type: .typeDirectory).id == directoryID else { throw Failure() }
    }

    func block() throws {
        try checkOwner()
        guard try Self.attributes(file, type: .typeRegular).id == fileID,
              try Data(contentsOf: file) == original else { throw Failure() }
        // A read-only file alone is replaceable. Also deny creation/rename
        // in its private parent, leaving the original readable in place.
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: file.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        guard !FileManager.default.isWritableFile(atPath: directory.path),
              !FileManager.default.isWritableFile(atPath: file.path),
              try inspect() == "initial" else { throw Failure() }
    }

    func restoreAccess() throws {
        try checkOwner()
        guard try Self.attributes(file, type: .typeRegular).id == fileID else { throw Failure() }
        try FileManager.default.setAttributes([.posixPermissions: directoryMode], ofItemAtPath: directory.path)
        try FileManager.default.setAttributes([.posixPermissions: fileMode], ofItemAtPath: file.path)
        guard FileManager.default.isWritableFile(atPath: directory.path),
              FileManager.default.isWritableFile(atPath: file.path) else { throw Failure() }
    }

    // Both initial decisions are persistent. A real execution claim for the
    // control is non-consuming. No script, host or external service runs.
    private func allows(_ value: TideInterfaceStore, _ text: TideInterfaceText) throws -> Bool {
        let hash = TideAuthorizationStore.contentHash(text)
        guard !hash.isEmpty else { throw Failure() }
        let allowed = value.authorization.isAuthorized(textID: text.id, contentHash: hash, capabilityID: Self.capability)
        guard value.authorization.claimForExecution(textID: text.id, contentHash: hash, capabilityID: Self.capability) == allowed,
              value.pendingDiagnostics(text).isEmpty == allowed else { throw Failure() }
        return allowed
    }

    func inspect() throws -> String {
        try checkOwner()
        let live = store.authorization
        let cold = TideInterfaceStore(directory: root)
        let disk = cold.authorization
        let bytes = try Data(contentsOf: file)
        guard try allows(store, control), try allows(cold, control),
              disk.persistenceError == nil, !disk.hasPendingWrites else { throw Failure() }
        let kept = grants.filter { $0.textID == control.id }
        guard kept.count == 1 else { throw Failure() }
        if bytes == original {
            guard try Self.attributes(file, type: .typeRegular).id == fileID,
                  disk.records == grants, disk.events == audit, try allows(cold, target), live.events == audit else { throw Failure() }
            if live.hasPendingWrites {
                guard live.persistenceError != nil, live.records == kept, try !allows(store, target) else { throw Failure() }
                return "target blocked, control allowed, disk unchanged"
            }
            guard live.persistenceError == nil, live.records == grants, try allows(store, target) else { throw Failure() }
            return "initial"
        }
        try verifyCommitted(cold)
        return "target revoked, control allowed, audit 1"
    }

    private func verifyCommitted(_ cold: TideInterfaceStore) throws {
        let live = store.authorization
        let disk = cold.authorization
        let kept = grants.filter { $0.textID == control.id }
        guard !live.hasPendingWrites, live.persistenceError == nil, disk.persistenceError == nil, !disk.hasPendingWrites,
              kept.count == 1, live.records == kept, disk.records == kept,
              try !allows(store, target), try !allows(cold, target), try allows(store, control), try allows(cold, control),
              live.events == disk.events, disk.events.count == audit.count + 1,
              Array(disk.events.dropLast()) == audit, let event = disk.events.last,
              event.decision == "revoked", event.textID == target.id, event.capabilityID == Self.capability,
              event.contentHash == TideAuthorizationStore.contentHash(target) else { throw Failure() }
    }

    func reopen() throws -> TideInterfaceStore {
        try checkOwner()
        let cold = TideInterfaceStore(directory: root)
        try verifyCommitted(cold)
        return cold
    }

    func cleanup() throws {
        try checkOwner()
        // A successful atomic replace owns a new inode; never chmod that file.
        let current = try Self.attributes(file, type: .typeRegular)
        if current.id == fileID { try restoreAccess() }
        try FileManager.default.removeItem(at: root)
        guard !FileManager.default.fileExists(atPath: root.path) else { throw Failure() }
    }
}
#endif
