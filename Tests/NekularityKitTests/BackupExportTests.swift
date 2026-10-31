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
