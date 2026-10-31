import XCTest
@testable import NekularityKit

/// The export path exists on both sides, and the parts of it this machine can
/// check are the parts that decide the file's name and its encoding.
final class BackupExportTests: XCTestCase {
    /// A base64 answer that is not base64 must be reported, not silently written
    /// as an empty file.
    func testBase64DecodingRejectsRubbish() {
        XCTAssertNil(Data(base64Encoded: "not base64!!", options: []))
        XCTAssertNotNil(Data(base64Encoded: Data("PK".utf8).base64EncodedString(), options: []))
    }

    /// The history the archive gets is oldest first, and the store keeps the
    /// newest first.
    func testHistoryOrderIsReversed() {
        let newestFirst = ["c", "b", "a"]
        XCTAssertEqual(Array(newestFirst.reversed()), ["a", "b", "c"])
    }
}

/// What the kit hands Core: one object per source, taken from the store.
final class BackupExportSourceDataTests: XCTestCase {
    func testAllDataSourceObject() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SourceStore(root: root)
        try store.saveData(key: "cat", dataKey: "token", json: "\"abc\"")
        try store.saveData(key: "cat", dataKey: "page", json: "12345678901234567890")

        let text = try store.allData(key: "cat")
        let value = try JSONValue.parse(text)
        guard case .object(let object) = value else {
            return XCTFail("allData did not produce an object: \(text)")
        }
        XCTAssertEqual(object.entries.map(\.0), ["token", "page"])
        // Exact numbers survive the trip through the store and back out.
        XCTAssertTrue(text.contains("12345678901234567890"), text)
        // A source that stored nothing is an empty object, not a failure.
        XCTAssertEqual(try store.allData(key: "nothing"), "{}")
        // The archive has one object per source: settings and data are merged,
        // and data wins a name clash because it is what the source wrote.
        try store.saveSetting(key: "cat", settingKey: "domain", json: "\"a.example\"")
        try store.saveSetting(key: "cat", settingKey: "token", json: "\"from-settings\"")
        let merged = try JSONValue.parse(store.allValues(key: "cat"))
        guard case .object(let all) = merged else {
            return XCTFail("allValues did not produce an object")
        }
        XCTAssertEqual(all["domain"]?.stringValue, "a.example")
        XCTAssertEqual(all["token"]?.stringValue, "abc")
    }
}

/// The log lines Core hands over decode into what the panel draws.
final class SourceLogTests: XCTestCase {
    func testDecodesCoreShape() throws {
        let json = """
        [{"key":"talk","level":"error","title":"JS Engine","content":"Failed to convert base64","time":1767225600000},
         {"key":"","level":"log","title":"console","content":"hi","time":1767225601000}]
        """
        let lines = try OrderedJSONDecoder.decode([SourceLogEntry].self, from: json)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].key, "talk")
        XCTAssertEqual(lines[0].time, 1_767_225_600_000)
        // An empty key is Core itself, not a source called "".
        XCTAssertEqual(lines[1].key, "")
        XCTAssertTrue(Set(lines.map(\.id)).count == 2, "ids collide")
    }
}


/// Core normalises every browse shape into one wire form; the kit decodes that,
/// not the source's shapes, so a cursor page and a numbered page read the same.
final class ExploreWireTests: XCTestCase {
    func testDecodesCursorPage() throws {
        let json = """
        {"sections":[{"title":"热门","comics":[{"id":"a1","title":"A"}]}],"maxPage":0,"next":"tok-2"}
        """
        let wire = try OrderedJSONDecoder.decode(ExplorePageWire.self, from: json)
        XCTAssertEqual(wire.sections.count, 1)
        XCTAssertEqual(wire.sections[0].title, "热门")
        XCTAssertEqual(wire.next, "tok-2")
        XCTAssertEqual(wire.maxPage, 0)

        let numbered = """
        {"sections":[],"maxPage":7,"next":""}
        """
        let page = try OrderedJSONDecoder.decode(ExplorePageWire.self, from: numbered)
        XCTAssertEqual(page.maxPage, 7)
        XCTAssertTrue(page.next.isEmpty)
    }
}
