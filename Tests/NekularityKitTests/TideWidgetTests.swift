import Foundation
import Testing
@testable import NekularityKit

@Suite struct TideWidgetTests {
    @Test func routesAreCanonicalAndCannotCarryExternalTargets() throws {
        let token = UUID()
        for action in TideShortcut.allCases {
            let url = action.url(token: action == .home ? nil : token)
            let parsed = try #require(TideShortcut.parse(url))
            #expect(parsed.action == action)
            #expect(parsed.token == (action == .home ? nil : token))
        }
        for raw in ["https://widget/read/", "nekularity://widget/watch", "nekularity://widget/downloads/abc",
                    "nekularity://widget/home?url=https://example.invalid", "nekularity://widget/home#x",
                    "nekularity://widget/read/\(token)/more", "nekularity://other/read/\(token)"] {
            #expect(TideShortcut.parse(try #require(URL(string: raw))) == nil)
        }
    }

    @Test func lostContainerAccessCannotBypassAnOutstandingGrant() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let marker = dir.appending(path: "marker")
        try TideSnapshotStore.revokeForSwitch(storage: nil, marker: marker)
        let storage = TideSnapshotStore(file: dir.appending(path: "snapshot"))
        let value = TideSnapshot(token: UUID(), reading: 20, watching: nil, shelf: 10, count: 1)
        try storage.publish(value, marker: marker)
        #expect(throws: CocoaError.self) { try TideSnapshotStore.revokeForSwitch(storage: nil, marker: marker) }
        #expect(TideSnapshot.load(at: storage.file) == value)
        try TideSnapshotStore.revokeForSwitch(storage: nil, marker: marker, now: value.created.addingTimeInterval(86401))
        try TideSnapshotStore.revokeForSwitch(storage: storage, marker: marker)
        #expect(TideSnapshot.load(at: storage.file) == nil)
        try TideSnapshotStore.revokeForSwitch(storage: nil, marker: marker)
    }

    @Test func staleSnapshotCannotSurviveRevocationOrFailedWrite() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "test.json")
        let a = TideSnapshot(token: UUID(), reading: 65, watching: nil, shelf: 10, count: 2)
        let b = TideSnapshot(token: UUID(), reading: nil, watching: 10, shelf: 80, count: 3)
        var store = TideSnapshotStore(file: file)
        try store.publish(a)
        let old = try Data(contentsOf: file)
        store.writer = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try store.revoke() }
        #expect(TideSnapshot.load(at: file) == a)
        store.erase = { _ in throw CocoaError(.fileWriteNoPermission) }
        store.writer = { bytes, target in
            if target == file { throw CocoaError(.fileWriteOutOfSpace) }
            try bytes.write(to: target, options: .atomic)
        }
        try store.revoke()
        #expect(throws: CocoaError.self) { try store.publish(b) }
        #expect(try Data(contentsOf: file) == old)
        #expect(TideSnapshot.load(at: file) == nil)
        try TideSnapshotStore(file: file).publish(b)
        #expect(TideSnapshot.load(at: file) == b)
        try old.write(to: file, options: .atomic)
        #expect(TideSnapshot.load(at: file) == nil)
        try FileManager.default.removeItem(at: TideSnapshotStore.grant(for: file))
        #expect(TideSnapshot.load(at: file) == nil)
    }

    @Test func snapshotIsMinimalAndExpires() throws {
        let location = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: location) }
        let value = TideSnapshot(token: UUID(), reading: 120, watching: nil, shelf: 40, count: 3)
        let bytes = try JSONEncoder().encode(value)
        defer { try? FileManager.default.removeItem(at: TideSnapshotStore.grant(for: location)) }
        try TideSnapshotStore(file: location).publish(value)
        #expect(TideSnapshot.load(at: location) == value)
        #expect(value.reading == 100)
        #expect(TideSnapshot.load(at: nil) == nil)
        #expect(TideSnapshot.load(at: location, now: value.created.addingTimeInterval(86400)) == nil)
        let fields = try JSONDecoder().decode([String: JSONValue].self, from: bytes)
        #expect(Set(fields.keys) == ["token", "reading", "shelf", "count", "created"])
    }
}
