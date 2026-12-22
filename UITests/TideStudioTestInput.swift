#if DEBUG && targetEnvironment(simulator)
import Foundation
import XCTest

/// Input shared by the draft and permission tests. Use the editor's own JSON
/// as a second observation of each edit. A timeout never resends a keystroke.
@MainActor
struct TideStudioTestInput {
    private struct InputFailure: Error, CustomStringConvertible {
        let description: String
    }

    private let field: XCUIElement
    private let source: XCUIElement
    private let error: XCUIElement

    init(_ field: XCUIElement, in app: XCUIApplication) {
        self.field = field
        source = app.textViews["interface.source"]
        error = app.staticTexts["interface.sourceError"]
    }

    func replace(_ original: String, with replacement: String,
                 canonicalValue: (Data) throws -> String?) throws {
        XCTAssertTrue(field.isHittable && field.isEnabled)
        XCTAssertFalse(original.isEmpty || replacement.isEmpty)
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        try check(original, phase: "before focus", read: canonicalValue)

        // These short, left-aligned fixture strings fit in the field. Tap in
        // the trailing space and target the same field even as its value changes.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        var expected = original
        while !expected.isEmpty {
            expected.removeLast()
            field.typeText(XCUIKeyboardKey.delete.rawValue)
            try check(expected, phase: "delete", read: canonicalValue)
        }
        for digit in replacement {
            expected.append(digit)
            field.typeText(String(digit))
            try check(expected, phase: "input", read: canonicalValue)
        }
        // Return can end editing. Send it only after the entire value reached
        // the model, then verify that leaving the field preserved the edit.
        field.typeText("\n")
        try check(replacement, phase: "after Return", read: canonicalValue)
    }

    private func check(_ expected: String, phase: String, read: (Data) throws -> String?) throws {
        let deadline = Date().addingTimeInterval(5)
        var displayed: String?
        var decoded: String?
        var invalid = false
        repeat {
            displayed = field.value as? String
            invalid = error.exists
            if expected.isEmpty {
                // The empty required field keeps the last valid JSON. In the
                // text node even the placeholder equals the initial value.
                let placeholder = field.placeholderValue ?? field.label
                if invalid && (displayed == nil || displayed == "" || displayed == placeholder) { return }
            } else {
                let json = try XCTUnwrap(source.value as? String)
                decoded = try read(Data(json.utf8))
                if !invalid && displayed == expected && decoded == expected { return }
            }
        } while Date() < deadline
        let target = field.placeholderValue ?? field.label
        let details = "field=\(displayed ?? "<nil>"), JSON=\(decoded ?? "<nil>"), invalid=\(invalid)"
        throw InputFailure(description: "Studio \(target) \(phase), expected='\(expected)', \(details)")
    }
}
#endif
