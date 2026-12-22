#if DEBUG && targetEnvironment(simulator)
import Foundation
import Network
import UIKit
import XCTest

/// Counts HTTP requests at the receiving end of both production transports.
/// Only route counts leave the server. Request headers are never logged.
private final class PreviewCoverServer: @unchecked Sendable {
    let route = UUID().uuidString
    private let queue = DispatchQueue(label: "preview-cover-loopback")
    private let listener: NWListener
    private let png: Data
    private let lock = NSLock()
    private var live = false
    private var previewComic = 0, previewMedia = 0, unknown = 0
    private var liveComic = 0, liveMedia = 0
    private var sentComic = 0, sentMedia = 0
    let unexpected = XCTestExpectation(description: "No cover request before live mode")
    let comicReply = XCTestExpectation(description: "Ordinary thumbnail response sent")
    let mediaReply = XCTestExpectation(description: "Authenticated media poster response sent")

    init(png: Data) throws {
        self.png = png
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        unexpected.isInverted = true
    }

    func start() throws -> UInt16 {
        let ready = XCTestExpectation(description: "Loopback ready")
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: self.queue)
            self.receive(connection, head: Data())
        }
        listener.start(queue: queue)
        guard XCTWaiter.wait(for: [ready], timeout: 5) == .completed, let port = listener.port else {
            throw URLError(.cannotConnectToHost)
        }
        return port.rawValue
    }

    func stop() { listener.cancel() }
    func startLive() { lock.withLock { live = true } }
    var previewCounts: [Int] { lock.withLock { [previewComic, previewMedia, unknown] } }
    var liveCounts: [Int] { lock.withLock { [liveComic, liveMedia, sentComic, sentMedia] } }

    private func receive(_ connection: NWConnection, head: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] bytes, _, ended, error in
            guard let self else { connection.cancel(); return }
            var data = head
            if let bytes { data.append(bytes) }
            guard data.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if ended || error != nil || data.count > 32768 { connection.cancel() }
                else { self.receive(connection, head: data) }
                return
            }
            self.respond(connection, head: String(decoding: data, as: UTF8.self))
        }
    }

    private func respond(_ connection: NWConnection, head: String) {
        let parts = head.split(separator: " ", maxSplits: 2)
        let target = parts.count == 3 && parts[0] == "GET" ? String(parts[1]) : ""
        let comic = target == "/\(route)/comic.png"
        let media = target == "/\(route)/Items/episode/Images/Primary?maxHeight=480"
        let auth = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("x-emby-authorization:") }
        let valid = (comic && auth == nil) || (media && auth?.contains("Token=\"preview-test-only\"") == true)
        let isLive = lock.withLock {
            if !valid { unknown += 1 }
            if live {
                if comic { liveComic += 1 }
                if media { liveMedia += 1 }
            } else {
                if comic { previewComic += 1 }
                if media { previewMedia += 1 }
            }
            return live
        }
        if !isLive { unexpected.fulfill() }
        guard valid else { connection.cancel(); return }
        let headers = "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nCache-Control: no-store\r\nContent-Length: \(png.count)\r\nConnection: close\r\n\r\n"
        var response = Data(headers.utf8)
        response.append(png)
        connection.send(content: response, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { [weak self] error in
            defer { connection.cancel() }
            guard let self, isLive, error == nil else { return }
            let first = self.lock.withLock {
                if comic { self.sentComic += 1; return self.sentComic == 1 }
                self.sentMedia += 1
                return self.sentMedia == 1
            }
            if first { (comic ? self.comicReply : self.mediaReply).fulfill() }
        })
    }
}

final class ZZTidePreviewIsolationTests: XCTestCase {
    @MainActor private func waitForLabel(_ app: XCUIApplication, _ id: String, _ label: String) {
        let match = app.staticTexts.matching(identifier: "isolation." + id)
            .matching(NSPredicate(format: "label == %@", label)).element
        XCTAssertTrue(match.waitForExistence(timeout: 15), "Expected \(id) = \(label)")
    }

    @MainActor private func visible(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 15))
        let predicate = NSPredicate(format: "isHittable == YES")
        let ready = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
    }

    @MainActor private func script(_ app: XCUIApplication, node: String, contains text: String, count: String) -> XCUIElement {
        let element = app.descendants(matching: .any).matching(identifier: "interface.script." + node).element
        visible(element)
        let match = NSPredicate(format: "label CONTAINS %@ AND value == %@", text, count)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: match, object: element)], timeout: 10), .completed)
        return element
    }

    @MainActor private func evidence(_ app: XCUIApplication) throws -> [String] {
        let value = try XCTUnwrap(app.staticTexts["isolation.receipt"].value as? String)
        let fields = value.components(separatedBy: "|")
        guard fields.count == 5 else { throw CocoaError(.fileReadCorruptFile) }
        XCTAssertNotNil(UUID(uuidString: fields[0]))
        XCTAssertEqual(fields[1], "1")
        XCTAssertNotNil(UUID(uuidString: fields[2]))
        XCTAssertGreaterThanOrEqual(Int(fields[4]) ?? 0, 6)
        return fields
    }

    @MainActor private func work(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).element
    }

    @MainActor func testPreviewThenLiveTransportAndUnrelatedAuthorizationsKeepTheScrolledPage() throws {
        continueAfterFailure = false
        let png = UIGraphicsImageRenderer(size: CGSize(width: 18, height: 24)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 18, height: 24))
        }
        XCTAssertNotNil(UIImage(data: png))
        let server = try PreviewCoverServer(png: png)
        defer { server.stop() }
        let port = try server.start()
        let device = XCUIDevice.shared
        let previous = device.orientation
        device.orientation = .portrait
        defer { device.orientation = previous == .unknown ? .portrait : previous }
        let app = XCUIApplication()
        app.launchEnvironment["NK_TIDE_PREVIEW_ISOLATION"] = "1"
        app.launchEnvironment["NK_PREVIEW_PORT"] = String(port)
        app.launchEnvironment["NK_PREVIEW_ROUTE"] = server.route
        app.launchEnvironment["NK_INTERFACE_TRACE_RUNS"] = "1"
        app.launch()
        defer { app.terminate() }
        waitForLabel(app, "receipt", "baseline")
        let original = try evidence(app)
        XCTAssertEqual(original[3], "2")
        XCTAssertEqual(server.previewCounts, [0, 0, 0])
        app.buttons["isolation.preview"].tap()
        waitForLabel(app, "geometry", "tall")
        visible(work(app, "示例漫画"))
        visible(work(app, "示例视频"))
        @MainActor func checkpoint(_ index: Int, mounted: Bool = true) throws {
            if mounted {
                _ = script(app, node: "probe", contains: "预览模式不运行脚本", count: "0")
                XCTAssertFalse(work(app, "Live comic").exists || work(app, "Live video").exists)
            }
            app.buttons["isolation.check"].tap()
            waitForLabel(app, "receipt", "unchanged \(index)")
            XCTAssertEqual(try evidence(app), original)
            XCTAssertEqual(server.previewCounts, [0, 0, 0])
        }
        try checkpoint(1)
        device.orientation = .landscapeLeft
        waitForLabel(app, "geometry", "wide")
        try checkpoint(2)
        app.buttons["isolation.redraw"].tap()
        waitForLabel(app, "receipt", "redraw 1")
        try checkpoint(3)
        device.orientation = .portrait
        waitForLabel(app, "geometry", "tall")
        try checkpoint(4)
        app.buttons["isolation.pause"].tap()
        XCTAssertTrue(app.staticTexts["Unmounted"].waitForExistence(timeout: 10))
        try checkpoint(5, mounted: false)
        // Drain late loopback attempts while preview is already unmounted.
        XCTAssertEqual(XCTWaiter.wait(for: [server.unexpected], timeout: 1), .completed)
        XCTAssertEqual(server.previewCounts, [0, 0, 0])
        server.startLive()
        app.buttons["isolation.live"].tap()
        visible(work(app, "Live comic"))
        visible(work(app, "Live video"))
        _ = script(app, node: "probe", contains: "Live script", count: "1")
        XCTAssertEqual(XCTWaiter.wait(for: [server.comicReply, server.mediaReply], timeout: 20), .completed)
        let live = server.liveCounts, preview = server.previewCounts
        XCTAssertTrue(live.allSatisfy { $0 > 0 }, "Both requests and PNG responses must reach loopback")
        XCTAssertEqual(preview, [0, 0, 0])
        let counts = XCTAttachment(string: """
            Preview requests comic=\(preview[0]) media=\(preview[1]) unexpected=\(preview[2])
            Live requests comic=\(live[0]) media=\(live[1])
            Live PNG responses comic=\(live[2]) media=\(live[3])
            Grant=\(original[0]) usesRemaining=\(original[1]) audit=\(original[2]) events=\(original[3]) files=\(original[4])
            """)
        counts.name = "Preview isolation and positive controls"
        counts.lifetime = .keepAlways
        add(counts)

        // Use the real internal link first, then scroll the renderer's paging
        // ScrollView to the third page. A remount would return to page one.
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Enter second")).element
        visible(first)
        first.tap()
        visible(app.staticTexts["Second page"])
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.68))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.15))
        from.press(forDuration: 0.05, thenDragTo: to)
        let back = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Back to first")).element
        visible(back)
        let anchor = script(app, node: "trace", contains: "Anchor script", count: "1")
        visible(app.staticTexts["Third page anchor"])
        let position = anchor.frame
        XCTAssertTrue(app.frame.contains(position) && !position.isEmpty)
        for (id, label, eventCount) in [("other", "B granted", "3"), ("version", "A2 granted", "4")] {
            app.buttons["isolation." + id].tap()
            waitForLabel(app, "receipt", label)
            let now = try evidence(app)
            XCTAssertEqual(Array(now.prefix(3)), Array(original.prefix(3)))
            XCTAssertEqual(now[3], eventCount)
            visible(back)
            visible(app.staticTexts["Third page anchor"])
            let stillHere = script(app, node: "trace", contains: "Anchor script", count: "1")
            XCTAssertEqual(stillHere.frame.midY, position.midY, accuracy: 2)
            XCTAssertEqual(stillHere.frame.midX, position.midX, accuracy: 2)
            XCTAssertFalse(first.exists && first.isHittable)
        }
        back.tap()
        visible(first)
        app.buttons["isolation.cleanup"].tap()
        XCTAssertTrue(app.staticTexts["isolation.cleaned"].waitForExistence(timeout: 10))
    }
}
#endif
