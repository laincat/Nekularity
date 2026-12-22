#if DEBUG && targetEnvironment(simulator)
import Foundation
import Network
import UIKit
import XCTest

/// One listener and URL namespace per test. The source's two real load
/// functions and the two ImageLoader URLs have independent counters.
private final class ColumnServer: @unchecked Sendable {
    let route = UUID().uuidString
    private let queue = DispatchQueue(label: "home-column-loopback")
    private let listener: NWListener
    private let lock = NSLock()
    private let png: Data
    private var lead = 0, strip = 0, leadCover = 0, stripCover = 0, unexpected = 0
    private var held: NWConnection?
    private var released = false
    private var presenting = false
    let firstLead = XCTestExpectation(description: "Index zero started after catalog resolution")
    let firstCover = XCTestExpectation(description: "Featured cover requested")
    let targetCover = XCTestExpectation(description: "Target cover requested")

    init(png: Data) throws {
        self.png = png
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() throws -> UInt16 {
        let ready = XCTestExpectation(description: "Column loopback listening")
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: self.queue)
            self.receive(connection, bytes: Data())
        }
        listener.start(queue: queue)
        guard XCTWaiter.wait(for: [ready], timeout: 5) == .completed, let port = listener.port else {
            listener.cancel()
            throw BehaviorFailure("Loopback did not start")
        }
        return port.rawValue
    }

    var counts: [Int] { lock.withLock { [lead, strip, leadCover, stripCover, unexpected] } }

    func beginPresentation() { lock.withLock { presenting = true } }

    func releaseLead() throws {
        let connection: NWConnection? = lock.withLock {
            released = true
            defer { held = nil }
            return held
        }
        guard let connection else { throw BehaviorFailure("Missing first featured request") }
        send(connection, cover: false)
    }

    func stop() {
        listener.cancel()
        lock.withLock {
            released = true
            held?.cancel()
            held = nil
        }
    }

    private func receive(_ connection: NWConnection, bytes: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] part, _, done, failure in
            guard let self else { connection.cancel(); return }
            let data = bytes + (part ?? Data())
            guard data.range(of: Data("\r\n\r\n".utf8)) != nil else {
                guard failure == nil, !done, data.count < 32768 else { connection.cancel(); return }
                self.receive(connection, bytes: data)
                return
            }
            let request = String(decoding: data.prefix(while: { $0 != 13 }), as: UTF8.self).split(separator: " ")
            let path = request.count == 3 && request[0] == "GET" ? String(request[1]) : ""
            self.answer(connection, path: path)
        }
    }

    private func answer(_ connection: NWConnection, path: String) {
        switch path {
        case "/\(route)/lead":
            let wait = lock.withLock {
                lead += 1
                guard lead == 1, !released else { return false }
                held = connection
                return true
            }
            if wait { firstLead.fulfill(); return }
        case "/\(route)/strip":
            lock.withLock {
                strip += 1
                if !presenting { unexpected += 1 }
            }
        case "/\(route)/lead.png":
            if lock.withLock({ leadCover += 1; return leadCover == 1 }) { firstCover.fulfill() }
        case "/\(route)/strip.png":
            if lock.withLock({ stripCover += 1; return stripCover == 1 }) { targetCover.fulfill() }
        default:
            lock.withLock { unexpected += 1 }
            connection.cancel()
            return
        }
        send(connection, cover: path.hasSuffix(".png"))
    }

    private func send(_ connection: NWConnection, cover: Bool) {
        let body = cover ? png : Data("{}".utf8)
        let type = cover ? "image/png" : "application/json"
        let headers = "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nCache-Control: no-store\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(headers.utf8) + body, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }
}

final class ZZHomeColumnIsolationTests: XCTestCase {
    @MainActor private func report(_ text: String, in app: XCUIApplication) {
        let result = app.staticTexts.matching(identifier: "column.fixture.status")
            .matching(NSPredicate(format: "label == %@", text)).element
        XCTAssertTrue(result.waitForExistence(timeout: 10), "Missing home checkpoint: \(text)")
    }

    @MainActor private func tap(_ button: XCUIElement) {
        XCTAssertTrue(button.waitForExistence(timeout: 10) && button.isHittable && button.isEnabled)
        button.tap()
    }

    @MainActor private func enterEditor(_ app: XCUIApplication) {
        tap(app.buttons["discover.edit"])
        let done = app.navigationBars.buttons["discover.edit"]
        XCTAssertTrue(done.waitForExistence(timeout: 10) && done.isHittable)
        XCTAssertEqual(done.label, "完成")
        XCTAssertTrue(app.buttons["discover.addBlock"].exists)
        XCTAssertTrue(app.buttons["home.hide.template:favorites"].waitForExistence(timeout: 10))
    }

    @MainActor private func finishEditor(_ app: XCUIApplication, firstPresentation: ColumnServer? = nil) {
        let done = app.navigationBars.buttons["discover.edit"]
        XCTAssertTrue(done.exists && done.isHittable && done.isEnabled)
        firstPresentation?.beginPresentation()
        done.tap()
        XCTAssertTrue(app.buttons["discover.addBlock"].waitForNonExistence(timeout: 10))
        let hero = app.staticTexts["tide.hero.title"]
        XCTAssertTrue(hero.waitForExistence(timeout: 15))
        XCTAssertEqual(hero.label, "Lead work")
    }

    @MainActor private func target(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == 'Late work'")).element
    }

    @MainActor private func showTarget(_ app: XCUIApplication) {
        let card = target(app)
        for attempt in 0...8 {
            if card.exists, card.isHittable, app.frame.contains(CGPoint(x: card.frame.midX, y: card.frame.midY)) { break }
            guard attempt < 8 else { return XCTFail("No visible target link in the original home") }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.73))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.36))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        let title = app.staticTexts.matching(identifier: "home.card.source:columnprobe#1")
            .matching(NSPredicate(format: "label == 'Late catalog'")).element
        // The drag handle overlays the header. Verify its position with the
        // actual tappable result below it rather than tapping the handle.
        XCTAssertTrue(title.exists && title.frame.intersects(app.frame))
        XCTAssertLessThan(title.frame.maxY, card.frame.minY)
    }

    @MainActor private func inspect(_ app: XCUIApplication, _ server: ColumnServer, _ expected: String, counts: [Int]) {
        let decoded = "decoded=\(counts[2])/\(counts[3]) unknown=0"
        let images = app.staticTexts.matching(identifier: "column.fixture.decodes")
            .matching(NSPredicate(format: "label == %@", decoded)).element
        XCTAssertTrue(images.waitForExistence(timeout: 10), "Unexpected cover decodes at \(expected)")
        tap(app.buttons["column.fixture.inspect"])
        report(expected, in: app)
        let observed = server.counts
        let evidence = XCTAttachment(string: "\(expected) \(decoded) featured=\(observed[0]) target=\(observed[1]) featuredCover=\(observed[2]) targetCover=\(observed[3]) other=\(observed[4])")
        evidence.name = "Home column checkpoint " + expected
        evidence.lifetime = .keepAlways
        add(evidence)
        XCTAssertEqual(observed, counts, "Expected lead, target, lead cover, target cover, unexpected")
    }

    @MainActor private static func cleanup() throws {
        let app = XCUIApplication()
        defer { app.terminate() }
        for title in ["选择源", "Column Probe"] {
            let cancel = app.navigationBars[title].buttons["取消"]
            if cancel.exists && cancel.isHittable { cancel.tap() }
        }
        let button = app.buttons["column.fixture.cleanup"]
        guard button.waitForExistence(timeout: 5), button.isHittable, button.isEnabled else {
            throw BehaviorFailure("Home fixture cleanup unavailable")
        }
        button.tap()
        let done = app.staticTexts.matching(identifier: "column.fixture.status")
            .matching(NSPredicate(format: "label == 'cleaned'")).element
        guard done.waitForExistence(timeout: 5) else { throw BehaviorFailure("Home fixture cleanup failed") }
    }

    @MainActor func testLateCatalogWaitsForPresentationAndLoadedColumnSurvivesEditing() throws {
        continueAfterFailure = false
        let png = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 40)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 40))
        }
        let server = try ColumnServer(png: png)
        let port = try server.start()
        addTeardownBlock { server.stop() }
        let app = XCUIApplication()
        app.launchEnvironment["NK_HOME_COLUMN_TEST"] = "1"
        app.launchEnvironment["NK_HOME_COLUMN_PORT"] = String(port)
        app.launchEnvironment["NK_HOME_COLUMN_ROUTE"] = server.route
        app.launch()
        addTeardownBlock { () async throws -> Void in try await Self.cleanup() }
        report("ready", in: app)
        XCTAssertTrue(app.buttons["discover.connectSources"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["discover.edit"].isHittable)
        XCTAssertEqual(server.counts, [0, 0, 0, 0, 0])

        // The real featured loader calls explorePages and passes the result to
        // HomeLayout before invoking index 0. Hold that invocation at the server.
        tap(app.buttons["column.fixture.install"])
        XCTAssertEqual(XCTWaiter.wait(for: [server.firstLead], timeout: 15), .completed)
        report("installed", in: app)
        inspect(app, server, "1 local", counts: [1, 0, 0, 0, 0])
        try server.releaseLead()
        XCTAssertEqual(XCTWaiter.wait(for: [server.firstCover], timeout: 15), .completed)
        let hero = app.staticTexts["tide.hero.title"]
        XCTAssertTrue(hero.waitForExistence(timeout: 10) && hero.isHittable)
        XCTAssertEqual(hero.label, "Lead work")
        inspect(app, server, "2 local", counts: [1, 0, 1, 0, 0])
        XCTAssertFalse(target(app).exists)

        enterEditor(app)
        let hide = app.buttons["home.hide.source:columnprobe#1"]
        XCTAssertFalse(hide.exists)
        inspect(app, server, "3 local", counts: [1, 0, 1, 0, 0])
        finishEditor(app, firstPresentation: server)
        showTarget(app)
        XCTAssertEqual(XCTWaiter.wait(for: [server.targetCover], timeout: 15), .completed)
        inspect(app, server, "4 presented", counts: [2, 1, 1, 1, 0])

        // The picker displays real directory metadata. Cancel without adding
        // anything; a refreshed catalog must not re-fetch the loaded strip.
        enterEditor(app)
        XCTAssertTrue(hide.waitForExistence(timeout: 10) && hide.isHittable)
        tap(app.buttons["discover.addBlock"])
        XCTAssertTrue(app.navigationBars["选择源"].waitForExistence(timeout: 10))
        tap(app.buttons["Column Probe"])
        XCTAssertTrue(app.navigationBars["Column Probe"].waitForExistence(timeout: 10))
        let lead = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lead catalog'")).element
        let late = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Late catalog'")).element
        XCTAssertTrue(lead.waitForExistence(timeout: 10) && lead.isHittable)
        XCTAssertTrue(late.waitForExistence(timeout: 10) && late.isHittable)
        XCTAssertLessThan(lead.frame.maxY, late.frame.midY)
        XCTAssertEqual(server.counts, [2, 1, 1, 1, 0])
        tap(app.navigationBars["Column Probe"].buttons["取消"])
        XCTAssertTrue(app.navigationBars["Column Probe"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(hide.isHittable)
        inspect(app, server, "5 presented", counts: [2, 1, 1, 1, 0])
        finishEditor(app)
        showTarget(app)
        inspect(app, server, "6 presented", counts: [3, 1, 1, 1, 0])
    }
}
#endif
