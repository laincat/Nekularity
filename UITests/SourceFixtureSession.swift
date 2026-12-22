#if DEBUG && targetEnvironment(simulator)
import Foundation
import XCTest

/// The runner supplies a mode and a fresh nonce, never a list of trusted
/// scripts. The application checks the actual active profile and Core records.
struct SourceFixtureSession: Sendable {
    enum Kind: String, Sendable { case batch, reader }
    enum Base: String, Sendable { case empty, seed }
    let kind: Kind
    init(_ kind: Kind) { self.kind = kind }
    private let id = UUID()
    private var token: String { id.uuidString.lowercased().replacingOccurrences(of: "-", with: "") }
    var key: String { kind == .batch ? "localbatch" : "nkr" + String(token.prefix(20)) }
    var name: String { (kind == .batch ? "Batch " : "Reader Probe ") + String(token.suffix(12)) }
    var origin: String { "http://127.0.0.1:\(kind == .batch ? 18741 : 18757)/source.js" }

    @MainActor func configure(_ app: XCUIApplication, restoring base: Base? = nil) {
        app.launchEnvironment["NK_SOURCE_FIXTURE"] = "\(kind.rawValue):\(id.uuidString):\(base?.rawValue ?? "initial")"
        app.launchEnvironment["NK_SHELF_FILE"] = "search-\(id.uuidString).json"
        app.launchEnvironment["NK_SEARCH_HISTORY_FILE"] = "privacy-\(id.uuidString).json"
    }

    @MainActor private func matched(_ app: XCUIApplication) throws -> Bool {
        let button = app.buttons["sources.add"]
        guard button.waitForExistence(timeout: 15) else { throw BehaviorFailure("Source preflight unavailable") }
        let deadline = Date().addingTimeInterval(10)
        repeat {
            switch button.value as? String {
            case "matched": return true
            case "empty": return false
            case "rejected": throw BehaviorFailure("Source inventory rejected")
            default: continue
            }
        } while Date() < deadline
        throw BehaviorFailure("Missing verified source inventory")
    }

    @MainActor func openSources(_ app: XCUIApplication) throws {
        let settings = sectionControl(app, "设置")
        guard settings.waitForExistence(timeout: 30), settings.isHittable else {
            throw BehaviorFailure("Cannot open verified test environment")
        }
        settings.tap()
        if app.navigationBars["漫画源"].exists { return }
        let entry = app.buttons["settings.sources"].firstMatch
        for _ in 0..<6 {
            if entry.exists && entry.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        guard entry.exists, entry.isHittable else { throw BehaviorFailure("Source settings unavailable") }
        entry.tap()
    }

    @MainActor private func rows(_ app: XCUIApplication) throws -> [String: String] {
        guard app.navigationBars["漫画源"].waitForExistence(timeout: 20),
              !app.buttons["sources.restoreFix"].exists else { throw BehaviorFailure("Source list not ready") }
        let items = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'source.'"))
        var result: [String: String] = [:]
        for row in items.allElementsBoundByIndex {
            guard result.updateValue(row.label, forKey: row.identifier) == nil else {
                throw BehaviorFailure("Duplicate comic source row")
            }
        }
        return result
    }

    struct Original: Sendable, Equatable {
        let base: Base
        let rows: [String: String]
    }

    @MainActor func original(_ app: XCUIApplication) throws -> Original {
        let base: Base = try matched(app) ? .seed : .empty
        let labels = try rows(app)
        let wanted: Set<String> = base == .empty ? [] : ["source.callback_probe", "source.privacy_probe"]
        guard Set(labels.keys) == wanted, labels["source." + key] == nil,
              !labels.values.contains(where: { $0.contains(name) }) else {
            throw BehaviorFailure("Unexpected comic source inventory or pre-existing test source")
        }
        return Original(base: base, rows: labels)
    }

    @MainActor private func ownedRow(_ app: XCUIApplication, original: Original) throws -> XCUIElement {
        guard try matched(app) else { throw BehaviorFailure("Missing full installation proof") }
        var remaining = try rows(app)
        let identifier = "source." + key
        let matches = app.descendants(matching: .any).matching(identifier: identifier)
        guard let label = remaining.removeValue(forKey: identifier), remaining == original.rows,
              label.contains(name), label.contains(key + " · v1.0.0"), matches.count == 1,
              matches.element.isHittable else { throw BehaviorFailure("Cannot verify ownership of the only added source") }
        return matches.element
    }

    @MainActor func verifyInstallation(_ app: XCUIApplication, original: Original) throws {
        try ownedRow(app, original: original).tap()
        let detail = app.navigationBars[name]
        let address = app.descendants(matching: .any).matching(NSPredicate(
            format: "(label == '来源' AND value == %@) OR label IN %@", origin,
            ["来源, " + origin, "来源，" + origin, "来源， " + origin] as NSArray))
        guard detail.waitForExistence(timeout: 10), address.firstMatch.waitForExistence(timeout: 10) else {
            throw BehaviorFailure("Cannot confirm the fixture loopback address")
        }
        detail.buttons.element(boundBy: 0).tap()
        _ = try ownedRow(app, original: original)
    }

    @MainActor func cleanup(_ original: Original) throws {
        let app = XCUIApplication()
        configure(app, restoring: original.base)
        app.launch()
        defer { app.terminate() }
        try removeIfOwned(app, original: original)
    }

    /// Called by XCTest teardown even if a failed assertion interrupted the
    /// test. A fresh process rechecks the installed bytes before any deletion.
    @MainActor func removeIfOwned(_ app: XCUIApplication, original: Original) throws {
        try openSources(app)
        let existing = try rows(app)
        if existing == original.rows {
            guard try self.original(app) == original else { throw BehaviorFailure("Original inventory changed") }
            return
        }
        try verifyInstallation(app, original: original)
        let cells = app.cells.containing(NSPredicate(format: "identifier == %@", "source." + key))
        guard cells.count == 1 else { throw BehaviorFailure("Cannot isolate the fixture cell for removal") }
        let row = try ownedRow(app, original: original)
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.84, dy: 0.5))
        let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        let delete = cells.element.buttons.matching(NSPredicate(format: "label == '删除'"))
        guard delete.count == 1, delete.element.isHittable else {
            throw BehaviorFailure("No unambiguous delete action inside the fixture cell")
        }
        delete.element.tap()
        guard row.waitForNonExistence(timeout: 15), try self.original(app) == original else {
            throw BehaviorFailure("Removal did not restore the original source inventory")
        }
    }
}
#endif
