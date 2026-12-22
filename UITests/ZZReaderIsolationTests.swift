#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit
import XCTest

/// Only the first B/1 worker waits. Other connections, including the second
/// request for exactly the same URL, can finish while the old reader is gone.
private final class ReaderPageGate: @unchecked Sendable {
    private let lock = NSLock()
    private let release = DispatchSemaphore(value: 0)
    private let started = DispatchSemaphore(value: 0)
    private let finished = DispatchSemaphore(value: 0)
    private var requests = 0
    private var expired = false
    private var reopening = false
    private var duplicateBeforeReopen = false

    var count: Int { lock.withLock { requests } }
    func open() { release.signal() }

    func waitForRequest() throws {
        guard started.wait(timeout: .now() + 12) == .success else {
            throw BehaviorFailure("B/1 never reached the fixture")
        }
    }

    func beginReopen() throws {
        try lock.withLock {
            guard requests == 1, !expired else { throw BehaviorFailure("Expected one held B/1 before reopening") }
            reopening = true
        }
    }

    func finish(expecting count: Int) throws {
        open()
        guard finished.wait(timeout: .now() + 5) == .success else { throw BehaviorFailure("B/1 worker did not finish") }
        try lock.withLock {
            guard !expired, !duplicateBeforeReopen, requests == count else {
                throw BehaviorFailure("B/1 expired=\(expired) earlyDuplicate=\(duplicateBeforeReopen) requests=\(requests), expected \(count)")
            }
        }
    }

    func fixture(port: UInt16, key: String, name: String, staleFirst: Bool) -> LocalImageServer.ReaderFixture {
        let script = """
        class ReaderProbe extends ComicSource {
            name = "\(name)"
            key = "\(key)"
            version = "1.0.0"
            minAppVersion = "1.0.0"
            search = { load: async () => ({ comics: [{id: "book", title: "Reader Book"}], maxPage: 1 }) }
            comic = {
                loadInfo: async () => ({ title: "Reader Book", cover: "", tags: {},
                    chapters: { a: "Chapter A", b: "Chapter B" } }),
                loadEp: async (id, ep) => ({ images: [1, 2, 3].map(page =>
                    "http://127.0.0.1:\(port)/reader/\(key)/" + ep + "/" + page) })
            }
        }
        """
        return .init(script: script) { [self] route, reply in
            let prefix = "/reader/\(key)/"
            guard route.hasPrefix(prefix) else { return reply(0) }
            let path = String(route.dropFirst(prefix.count))
            if path == "b/1" {
                let first = lock.withLock {
                    requests += 1
                    if requests > 1 && !reopening { duplicateBeforeReopen = true }
                    return requests == 1
                }
                if first {
                    started.signal()
                    // Fail before the app's 30-second URLSession request timeout.
                    if release.wait(timeout: .now() + 25) == .timedOut { lock.withLock { expired = true } }
                    // 7 is never a valid page in either chapter. Cancellation
                    // may close the socket before this write is attempted.
                    reply(staleFirst ? 7 : 4)
                    finished.signal()
                    return
                }
            }
            let pages = ["a/1": 1, "a/2": 2, "a/3": 3, "b/1": 4, "b/2": 5, "b/3": 6]
            reply(pages[path] ?? 0)
        }
    }
}

/// Remember the selected comic source before installation. The current-only
/// scope is a process argument, so no test changes the saved search range.
private struct ReaderSelection: Sendable {
    let session: SourceFixtureSession
    let original: SourceFixtureSession.Original
    let previous: String?

    @MainActor static func launch(_ session: SourceFixtureSession, base: SourceFixtureSession.Base? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        session.configure(app, restoring: base)
        app.launchArguments += ["-readerLayout", "paged", "-readerRightToLeft", "YES", "-searchScope", "current"]
        app.launch()
        return app
    }

    @MainActor private static func picker(_ app: XCUIApplication) throws -> XCUIElement {
        let search = sectionControl(app, "搜索")
        guard search.waitForExistence(timeout: 20), search.isHittable else { throw BehaviorFailure("Search unavailable") }
        search.tap()
        let current = app.buttons["当前源"]
        let picker = app.navigationBars.buttons.matching(NSPredicate(
            format: "identifier == 'search.source' OR label BEGINSWITH '漫画源'")).element
        guard current.waitForExistence(timeout: 10), current.isSelected,
              !app.buttons["全部源"].isSelected, picker.waitForExistence(timeout: 10), picker.isHittable else {
            throw BehaviorFailure("Cannot verify current-source search")
        }
        return picker
    }

    @MainActor private static func selected(_ picker: XCUIElement, _ name: String) -> Bool {
        picker.value as? String == name || picker.label.contains(name)
    }

    @MainActor static func capture(_ app: XCUIApplication, session: SourceFixtureSession) throws -> ReaderSelection {
        try session.openSources(app)
        let original = try session.original(app)
        var previous: String?
        if original.base == .seed {
            let control = try picker(app)
            let names = ["Callback Probe", "Privacy Probe"].filter { selected(control, $0) }
            guard names.count == 1 else { throw BehaviorFailure("Cannot identify original comic source") }
            previous = names[0]
            try session.openSources(app)
            guard try session.original(app) == original else { throw BehaviorFailure("Seed changed before install") }
        }
        return ReaderSelection(session: session, original: original, previous: previous)
    }

    @MainActor func choose(_ app: XCUIApplication, _ name: String) throws {
        let control = try Self.picker(app)
        control.tap()
        let choices = app.buttons.matching(NSPredicate(format: "label == %@", name))
        guard choices.firstMatch.waitForExistence(timeout: 10), choices.count == 1, choices.element.isHittable else {
            throw BehaviorFailure("Expected one matching source menu item")
        }
        choices.element.tap()
        guard app.buttons["当前源"].isSelected, !app.buttons["全部源"].isSelected,
              control.isHittable, Self.selected(control, name) else {
            throw BehaviorFailure("Picker did not select the requested source")
        }
    }

    @MainActor func cleanup() throws {
        let app = Self.launch(session, base: original.base)
        defer { app.terminate() }
        // No pending query survives this launch. Restore the original selection
        // without sending the reader keyword to any of the seed sources.
        var selectionFailure: Error?
        if let previous {
            do { try choose(app, previous) }
            catch {
                selectionFailure = error
                // A failed picker assertion must not strand the owned source.
                app.terminate()
                app.launch()
            }
        }
        try session.removeIfOwned(app, original: original)
        app.terminate()
        app.launch()
        try session.openSources(app)
        guard try session.original(app) == original else { throw BehaviorFailure("Inventory changed after cleanup") }
        if let previous {
            let control = try Self.picker(app)
            guard Self.selected(control, previous) else { throw BehaviorFailure("Original comic selection was not restored") }
        } else {
            sectionControl(app, "搜索").tap()
            guard app.navigationBars["搜索"].waitForExistence(timeout: 10),
                  app.descendants(matching: .any).matching(identifier: "search.source").count == 0,
                  !app.textFields["search.field"].exists else { throw BehaviorFailure("Expected an empty search page") }
        }
        if let selectionFailure { throw selectionFailure }
    }
}

/// Run on a disposable empty simulator or the exact four-source shared seed.
final class ZZReaderIsolationTests: XCTestCase {
    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func tap(_ item: XCUIElement, _ name: String, scroll: XCUIApplication? = nil) throws {
        if let app = scroll {
            for _ in 0..<6 {
                if item.exists && item.isHittable { break }
                app.swipeUp(velocity: .slow)
            }
        }
        guard item.waitForExistence(timeout: 15), item.isHittable, item.isEnabled else {
            throw BehaviorFailure("Cannot tap \(name)")
        }
        item.tap()
    }

    @MainActor private func install(_ app: XCUIApplication, selection: ReaderSelection) throws {
        let url = selection.session.origin
        let key = selection.session.key
        try tap(app.buttons["sources.add"], "Add")
        let field = app.textFields["sources.scriptURL"]
        try tap(field, "Script URL", scroll: app)
        field.typeText(url)
        guard field.value as? String == url else { throw BehaviorFailure("Script URL did not arrive intact") }
        addTeardownBlock { () async throws -> Void in try await selection.cleanup() }
        try tap(app.buttons["sources.installScript"], "Install", scroll: app)
        guard field.waitForNonExistence(timeout: 20), element(app, "source." + key).waitForExistence(timeout: 20) else {
            throw BehaviorFailure("Loopback source was not installed")
        }
    }

    @MainActor private func detail(_ app: XCUIApplication, selection: ReaderSelection) throws {
        let key = selection.session.key
        try selection.session.verifyInstallation(app, original: selection.original)
        try selection.choose(app, selection.session.name)
        let field = app.textFields["search.field"]
        try tap(field, "Search field")
        field.typeText("123")
        guard field.value as? String == "123" else { throw BehaviorFailure("Search input incomplete") }
        field.typeText("\n")
        let card = app.buttons["search.hit.\(key)/book"].firstMatch
        guard card.waitForExistence(timeout: 15), app.buttons["当前源"].isSelected,
              app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'search.hit.'")).count == 1 else {
            throw BehaviorFailure("Expected only the installed reader fixture's result")
        }
        try tap(card, "Reader Book")
        guard element(app, "detail.start").waitForExistence(timeout: 15) else {
            throw BehaviorFailure("Reader Book did not open")
        }
    }

    @MainActor private func runReader(staleFirst: Bool,
                                      body: (XCUIApplication, ReaderPageGate, ReaderSelection) throws -> Void) throws {
        let session = SourceFixtureSession(.reader)
        let app = ReaderSelection.launch(session)
        let selection = try ReaderSelection.capture(app, session: session)
        let gate = ReaderPageGate()
        let port: UInt16 = 18757
        let fixture = gate.fixture(port: port, key: session.key, name: session.name, staleFirst: staleFirst)
        let server = try LocalImageServer(port: port, reader: fixture)
        guard server.scriptURL == session.origin else { throw BehaviorFailure("Unexpected fixture address") }
        try server.start()
        addTeardownBlock { gate.open(); server.stop() }
        defer { gate.open() }
        try install(app, selection: selection)
        session.configure(app, restoring: selection.original.base)
        do {
            try detail(app, selection: selection)
            try tap(element(app, "detail.chapter.0"), "Chapter A", scroll: app)
            try body(app, gate, selection)
        } catch {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "Reader failure, B/1 requests=\(gate.count)"
            add(shot)
            add(XCTAttachment(string: app.debugDescription))
            throw error
        }
    }

    /// Compare the two margins inside the visible image, away from the white
    /// number. Each numbered strip PNG has a distinct sRGB background.
    private func matches(_ image: CGImage, at point: CGPoint, strip: Int) -> Bool {
        let palette = [[217, 163, 54], [163, 217, 54], [54, 217, 54],
                       [54, 217, 163], [54, 163, 217], [54, 54, 217], [163, 54, 217]]
        let patch = CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12)
        guard let cropped = image.cropping(to: patch), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return false }
        var pixel = [UInt8](repeating: 0, count: 4)
        return pixel.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return (0..<3).allSatisfy { abs(Int(bytes[$0]) - palette[strip - 1][$0]) <= 24 }
        }
    }

    @MainActor private func verify(_ app: XCUIApplication, _ chapter: String, _ page: Int,
                                   afterRelease: Bool = false) throws {
        let strip = chapter == "A" ? page : page + 3
        let bar = app.navigationBars["Chapter " + chapter]
        let counter = app.staticTexts["reader.pages"]
        let image = app.images["reader.page.\(page)"].firstMatch
        let bounds = app.frame
        let deadline = Date().addingTimeInterval(15)
        var samples = 0
        repeat {
            guard bar.exists, counter.exists, counter.label == "第 \(page) / 3 页", image.exists,
                  image.frame.contains(CGPoint(x: bounds.midX, y: bounds.midY)) else {
                if afterRelease { throw BehaviorFailure("The reopened page disappeared after releasing the old load") }
                samples = 0
                continue
            }
            let shot = app.screenshot()
            let pixels = try XCTUnwrap(shot.image.cgImage)
            let frame = image.frame
            let points = [CGFloat(0.18), 0.82].map { fraction in
                CGPoint(x: (frame.minX + fraction * frame.width - bounds.minX) * CGFloat(pixels.width) / bounds.width,
                        y: (frame.midY - bounds.minY) * CGFloat(pixels.height) / bounds.height)
            }
            guard points.allSatisfy({ matches(pixels, at: $0, strip: strip) }) else {
                if afterRelease || points.contains(where: { matches(pixels, at: $0, strip: 7) }) {
                    throw BehaviorFailure("Stale or unexpected pixels in \(chapter)/\(page)")
                }
                samples = 0
                continue
            }
            samples += 1
            if samples == 2 {
                let attachment = XCTAttachment(screenshot: shot)
                attachment.name = "Reader \(chapter)/\(page) strip \(strip) afterRelease=\(afterRelease)"
                attachment.lifetime = .keepAlways
                add(attachment)
                return
            }
        } while Date() < deadline
        throw BehaviorFailure("Expected two visible samples of \(chapter)/\(page), strip \(strip)")
    }

    @MainActor private func switchChapter(_ app: XCUIApplication, _ title: String) throws {
        let visible = app.buttons.matching(NSPredicate(format: "label == %@", title)).allElementsBoundByIndex
            .filter { $0.isHittable && app.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        guard visible.count == 1 else { throw BehaviorFailure("Expected one visible \(title) button, found \(visible.count)") }
        visible[0].tap()
    }

    @MainActor private func turn(_ app: XCUIApplication, forward: Bool = true) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: forward ? 0.22 : 0.78, dy: 0.48))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: forward ? 0.78 : 0.22, dy: 0.48))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    @MainActor private func heldFirstPage(_ app: XCUIApplication, gate: ReaderPageGate) throws {
        try switchChapter(app, "下一章")
        try gate.waitForRequest()
        let bar = app.navigationBars["Chapter B"]
        let counter = app.staticTexts["reader.pages"]
        guard bar.waitForExistence(timeout: 8), counter.waitForExistence(timeout: 5), counter.label == "第 1 / 3 页",
              !app.images["reader.page.1"].firstMatch.exists, gate.count == 1 else {
            throw BehaviorFailure("B/1 was not waiting with the previous image cleared")
        }
        // The paged reader can preload its neighbours. Only the middle of
        // the visible viewport must be clear while the new page is held.
        let shot = app.screenshot()
        let pixels = try XCTUnwrap(shot.image.cgImage)
        let point = CGPoint(x: CGFloat(pixels.width) * 0.18, y: CGFloat(pixels.height) * 0.5)
        guard !(1...7).contains(where: { matches(pixels, at: point, strip: $0) }) else {
            throw BehaviorFailure("A strip image was still visible while B/1 was held")
        }
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "B/1 waiting for the fixture"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func backFromB(_ app: XCUIApplication) throws {
        try tap(app.navigationBars["Chapter B"].buttons.element(boundBy: 0), "Reader back")
        guard app.staticTexts["reader.pages"].waitForNonExistence(timeout: 8) else {
            throw BehaviorFailure("Reader did not leave the screen")
        }
    }

    @MainActor private func resumeB(_ app: XCUIApplication, page: Int) throws {
        let start = element(app, "detail.start")
        guard start.waitForExistence(timeout: 10), start.label.contains("继续阅读"),
              start.label.contains("Chapter B"), start.label.contains("第 \(page) 页") else {
            throw BehaviorFailure("Detail did not retain B/\(page)")
        }
        try tap(start, "Resume B")
    }

    @MainActor func testReversePagingKeepsChapterPixelsAndRestoresBothPositions() throws {
        try runReader(staleFirst: false) { app, gate, selection in
            try verify(app, "A", 1)
            try heldFirstPage(app, gate: gate)
            try gate.finish(expecting: 1)
            try verify(app, "B", 1)
            turn(app)
            try verify(app, "B", 2)
            try switchChapter(app, "上一章")
            try verify(app, "A", 1)
            turn(app)
            try verify(app, "A", 2)
            try switchChapter(app, "下一章")
            try verify(app, "B", 2)
            turn(app)
            try verify(app, "B", 3)
            try backFromB(app)
            app.terminate()
            app.launch()
            try selection.session.openSources(app)
            try detail(app, selection: selection)
            try resumeB(app, page: 3)
            try verify(app, "B", 3)
            try switchChapter(app, "上一章")
            try verify(app, "A", 2)
            turn(app, forward: false)
            try verify(app, "A", 1)
        }
    }

    @MainActor func testExitDuringLoadAndReopenSamePageBeforeOldReply() throws {
        try runReader(staleFirst: true) { app, gate, _ in
            try verify(app, "A", 1)
            turn(app)
            try verify(app, "A", 2)
            try heldFirstPage(app, gate: gate)
            try backFromB(app)
            try gate.beginReopen()
            try resumeB(app, page: 1)
            try verify(app, "B", 1)
            try gate.finish(expecting: 2)
            try verify(app, "B", 1, afterRelease: true)
            try switchChapter(app, "上一章")
            try verify(app, "A", 2)
            try switchChapter(app, "下一章")
            try verify(app, "B", 1)
        }
    }
}
#endif
