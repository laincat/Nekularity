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

    @Test func snapshotIsMinimalAndExpires() throws {
        let location = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: location) }
        let value = TideSnapshot(token: UUID(), reading: 120, watching: nil, shelf: 40, count: 3)
        let bytes = try JSONEncoder().encode(value)
        try bytes.write(to: location, options: .atomic)
        #expect(TideSnapshot.load(at: location) == value)
        #expect(value.reading == 100)
        #expect(TideSnapshot.load(at: nil) == nil)
        #expect(TideSnapshot.load(at: location, now: value.created.addingTimeInterval(86400)) == nil)
        let fields = try JSONDecoder().decode([String: JSONValue].self, from: bytes)
        #expect(Set(fields.keys) == ["token", "reading", "shelf", "count", "created"])
    }
}
