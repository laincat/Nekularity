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

    private enum Phase: String { case original, installed, returned, removal, removed }
    private enum Status: String { case absent, multiple, unknown, checking, rejected, empty, matched }

    struct InventoryFailure: LocalizedError {
        let errorDescription: String?
    }

    @MainActor private func inventory(_ app: XCUIApplication, phase: Phase) throws -> Status {
        let controls = app.staticTexts.matching(identifier: "sources.fixture.inventory")
        let deadline = Date().addingTimeInterval(10)
        var status = Status.absent
        var count = 0
        var visible = false
        repeat {
            count = controls.count
            visible = false
            guard count == 1 else {
                status = count == 0 ? .absent : .multiple
                continue
            }
            let control = controls.firstMatch
            guard control.exists else { status = .absent; continue }
            visible = control.frame.intersects(app.frame) && control.isHittable
            status = Status(rawValue: control.label) ?? .unknown
            if status == .rejected { break }
            guard visible else { continue }
            if status == .matched { return .matched }
            if status == .empty && (phase == .original || phase == .removed) { return .empty }
        } while Date() < deadline

        // Keep arbitrary labels, source identifiers, paths and hierarchy out of
        // the attachment and error, including when a control was unexpected.
        let summary = "stage=\(phase.rawValue) count=\(count) visible=\(visible) state=\(status.rawValue)"
        XCTContext.runActivity(named: "Source preflight") { activity in
            let report = XCTAttachment(string: summary)
            report.name = "Source preflight"
            report.lifetime = .keepAlways
            activity.add(report)
        }
        throw InventoryFailure(errorDescription: "Source preflight failed (\(summary))")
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
        try original(app, phase: .original)
    }

    @MainActor private func original(_ app: XCUIApplication, phase: Phase) throws -> Original {
        let base: Base
        switch try inventory(app, phase: phase) {
        case .matched: base = .seed
        case .empty: base = .empty
        default: throw BehaviorFailure("Unverified source inventory")
        }
        let labels = try rows(app)
        let wanted: Set<String> = base == .empty ? [] : ["source.callback_probe", "source.privacy_probe"]
        guard Set(labels.keys) == wanted, labels["source." + key] == nil,
              !labels.values.contains(where: { $0.contains(name) }) else {
            throw BehaviorFailure("Unexpected comic source inventory or pre-existing test source")
        }
        return Original(base: base, rows: labels)
    }

    @MainActor private func ownedRow(_ app: XCUIApplication, original: Original, phase: Phase) throws -> XCUIElement {
        guard try inventory(app, phase: phase) == .matched else { throw BehaviorFailure("Missing full installation proof") }
        var remaining = try rows(app)
        let identifier = "source." + key
        let matches = app.descendants(matching: .any).matching(identifier: identifier)
        guard let label = remaining.removeValue(forKey: identifier), remaining == original.rows,
              label.contains(name), label.contains(key + " · v1.0.0"), matches.count == 1,
              matches.element.isHittable else { throw BehaviorFailure("Cannot verify ownership of the only added source") }
        return matches.element
    }

    @MainActor func verifyInstallation(_ app: XCUIApplication, original: Original) throws {
        try ownedRow(app, original: original, phase: .installed).tap()
        let detail = app.navigationBars[name]
        let address = app.descendants(matching: .any).matching(NSPredicate(
            format: "(label == '来源' AND value == %@) OR label IN %@", origin,
            ["来源, " + origin, "来源，" + origin, "来源， " + origin, "来源、" + origin] as NSArray))
        guard detail.waitForExistence(timeout: 10), address.firstMatch.waitForExistence(timeout: 10),
              address.count == 1 else {
            throw BehaviorFailure("Cannot confirm the fixture loopback address")
        }
        detail.buttons.element(boundBy: 0).tap()
        _ = try ownedRow(app, original: original, phase: .returned)
    }

    @MainActor func cleanup(_ original: Original) throws {
        let app = XCUIApplication()
        configure(app, restoring: original.base)
        app.launch()
        defer { app.terminate() }
        try removeIfOwned(app, original: original)
    }

    /// SwiftUI can expose the swipe action beside its cell. Resolve the list
    /// through the verified source identifier, never the first list on screen.
    @MainActor private func removalTarget(_ app: XCUIApplication) throws -> (list: XCUIElement, band: CGRect) {
        let identifier = "source." + key
        let collections = app.collectionViews.containing(NSPredicate(format: "identifier == %@", identifier))
        let tables = app.tables.containing(NSPredicate(format: "identifier == %@", identifier))
        guard collections.count + tables.count == 1 else { throw BehaviorFailure("Ambiguous source list") }
        let list = collections.count == 1 ? collections.element : tables.element
        let rows = list.descendants(matching: .any).matching(identifier: identifier)
        let cells = list.cells.containing(NSPredicate(format: "identifier == %@", identifier))
        guard rows.count == 1, cells.count == 1, rows.element.label.contains(name),
              rows.element.label.contains(key + " · v1.0.0") else {
            throw BehaviorFailure("Cannot isolate the owned source cell")
        }
        let band = cells.element.frame.intersection(list.frame).intersection(app.frame)
        guard !band.isEmpty, band.height > 10, band.width > 0,
              rows.element.frame.midY > band.minY, rows.element.frame.midY < band.maxY else {
            throw BehaviorFailure("Owned source cell is outside the list")
        }
        return (list, band)
    }

    @MainActor private func deleteActions(in list: XCUIElement) -> [XCUIElement] {
        list.buttons.matching(NSPredicate(format: "label == '删除'"))
            .allElementsBoundByIndex.filter { $0.exists && $0.isHittable }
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
        let row = try ownedRow(app, original: original, phase: .removal)
        let before = try removalTarget(app)
        guard deleteActions(in: before.list).isEmpty else { throw BehaviorFailure("A delete action was already open") }
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.84, dy: 0.5))
        let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        guard try inventory(app, phase: .removal) == .matched else { throw BehaviorFailure("Lost source verification") }
        let after = try removalTarget(app)
        let actions = deleteActions(in: after.list)
        guard actions.count == 1, let delete = actions.first, delete.isEnabled else {
            throw BehaviorFailure("No unique enabled delete action in the verified source list")
        }
        // The cell may shift horizontally under the revealed action. Use its
        // original trailing edge and require the same vertical band both times.
        let action = delete.frame
        let overlap = min(before.band.maxY, after.band.maxY, action.maxY)
            - max(before.band.minY, after.band.minY, action.minY)
        guard abs(before.band.midY - after.band.midY) <= 3,
              overlap > 10, action.midY > max(before.band.minY, after.band.minY),
              action.midY < min(before.band.maxY, after.band.maxY),
              action.midX > before.band.midX, action.midX < before.band.maxX,
              action.maxX <= after.list.frame.maxX + 2, delete.isHittable else {
            throw BehaviorFailure("Delete action does not belong to the revealed source row")
        }
        delete.tap()
        guard row.waitForNonExistence(timeout: 15), try self.original(app, phase: .removed) == original else {
            throw BehaviorFailure("Removal did not restore the original source inventory")
        }
    }
}
#endif
