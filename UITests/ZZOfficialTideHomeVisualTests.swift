import UIKit
import XCTest

@MainActor
func tideHomeSettledScreenshot(in app: XCUIApplication, anchor: XCUIElement, name: String,
                                ready: () -> Bool = { true }) throws -> XCUIScreenshot {
    let deadline = Date().addingTimeInterval(15)
    var previous: [UInt8]?
    var previousFrame: CGRect?
    var consecutive = 0
    var lastSample = "no visible target"
    repeat {
        if ready(), anchor.exists, anchor.isHittable {
            let frame = anchor.frame
            let screen = app.frame
            let region = frame.intersection(screen)
            lastSample = "anchor=\(frame) visible=\(region) app=\(screen)"
            // Artwork can use an accessibility frame that extends beyond its
            // clipped display. Require its center and an actual visible area.
            if screen.contains(CGPoint(x: frame.midX, y: frame.midY)),
               region.width >= 24, region.height >= 24 {
                let shot = XCUIScreen.main.screenshot()
                if let pixels = tideHomeVisualSample(shot) {
                    let stableFrame = previousFrame?.integral == frame.integral
                    let stablePixels = previous.map { tideHomeStablePixels($0, pixels) } ?? false
                    consecutive = stableFrame && stablePixels ? consecutive + 1 : 1
                    lastSample += " consecutive=\(consecutive) geometryStable=\(stableFrame) pixelsStable=\(stablePixels)"
                    if consecutive == 3 { return shot }
                    previous = pixels
                    previousFrame = frame
                }
            } else {
                consecutive = 0
            }
        } else {
            consecutive = 0
        }
        Thread.sleep(forTimeInterval: 0.35)
    } while Date() < deadline
    throw BehaviorFailure("\(name): the intended view did not stay visible with stable geometry and pixels (\(lastSample))")
}

@MainActor
private func tideHomeVisualSample(_ shot: XCUIScreenshot) -> [UInt8]? {
    let size = 48
    guard let image = shot.image.cgImage else { return nil }
    var sample = [UInt8](repeating: 0, count: size * size * 4)
    let drawn = sample.withUnsafeMutableBytes { pixels in
        guard let context = CGContext(data: pixels.baseAddress, width: size, height: size,
                                      bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(size), height: CGFloat(size)))
        return true
    }
    return drawn ? sample : nil
}

private func tideHomeStablePixels(_ previous: [UInt8], _ current: [UInt8]) -> Bool {
    // The system compositor can dither pixels in otherwise steady glass.
    // Compare normalized screen samples, then keep the full original capture.
    var total = 0
    var changed = 0
    for (a, b) in zip(previous, current) {
        let difference = abs(Int(a) - Int(b))
        total += difference
        if difference > 10 { changed += 1 }
    }
    return total <= current.count && changed * 100 <= current.count
}

@MainActor
func tapTideMenuItem(_ identifier: String, label: String, in app: XCUIApplication) throws {
    let target = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@", identifier, label)).firstMatch
    let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "01 电影海报")).firstMatch
    let last = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "11 精装画册")).firstMatch
    for _ in 0..<4 {
        if target.wait(for: \.isHittable, toEqual: true, timeout: 3) {
            target.tap()
            return
        }
        if first.isHittable, last.isHittable {
            last.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.40))
                .press(forDuration: 0.08, thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.60)))
        } else if first.isHittable {
            first.swipeUp(velocity: .slow)
        } else { break }
    }
    throw BehaviorFailure("Native Tide menu item not reachable: \(label)\n\(app.debugDescription)")
}

#if DEBUG && targetEnvironment(simulator)
/// Runs only on a disposable simulator seeded by scripts/seed-visual-comparison.py.
/// The sources, artwork and reading positions come through the ordinary stores.
final class ZZOfficialTideHomeVisualTests: XCTestCase {
    @MainActor func testCaptureAllOfficialLayoutsWithVisualLibrary() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["NK_TIDE_NATIVE_VISUAL"] == "1",
                          "Enable the native capture only on the seeded visual simulator.")
        continueAfterFailure = false
        let server = try LocalImageServer()
        try server.start()
        defer { server.stop() }

        var covers = Set<Data>()
        for index in 1...8 {
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:18731/visual-cover-\(index).jpg"))
            let data = try Data(contentsOf: url)
            let image = try XCTUnwrap(UIImage(data: data))
            XCTAssertEqual(image.size, CGSize(width: 480, height: 680))
            covers.insert(data)
        }
        XCTAssertEqual(covers.count, 8)
        let poster = try XCTUnwrap(URL(string: "http://127.0.0.1:18731/visual-coast.jpg"))
        let posterImage = try XCTUnwrap(UIImage(data: try Data(contentsOf: poster)))
        XCTAssertEqual(posterImage.size, CGSize(width: 1600, height: 900))

        let orientation = XCUIDevice.shared.orientation
        XCUIDevice.shared.orientation = environment["NK_TIDE_NATIVE_ORIENTATION"] == "landscape" ? .landscapeLeft : .portrait
        defer { if orientation != .unknown { XCUIDevice.shared.orientation = orientation } }

        let app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launch()
        defer { app.terminate() }
        openOfficialHome(in: app)

        let work = "comic.visual_archive/1"
        let item = "tide.home.work.\(work)"
        let cases: [(number: String, title: String, anchor: String)] = [
            ("01", "电影海报", "tide.home.poster"),
            ("02", "立体叠片", "tide.home.deck.\(work)"),
            ("03", "瀑布流", item),
            ("04", "漫画分镜", item),
            ("05", "更新时刻", item),
            ("06", "杂志特刊", item),
            ("07", "横向胶片", item),
            ("08", "更新日历", item),
            ("09", "书脊长廊", "tide.home.spine.cover"),
            ("10", "环形封面廊", "tide.home.ring.\(work)"),
            ("11", "精装画册", item),
            ("12", "悬浮留影墙", "tide.home.wall.\(work)"),
            ("13", "极简索引", item),
            ("14", "连载看板", "tide.home.board.card.\(work)"),
        ]
        let requested = environment["NK_TIDE_NATIVE_LAYOUTS"].map { Set($0.split(separator: ",").map(String.init)) }
        let selected = cases.filter { requested?.contains($0.number) ?? true }
        XCTAssertFalse(selected.isEmpty)
        let picker = element("tide.home.layout", in: app)
        XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 20))
        for layout in selected {
            if picker.value as? String != layout.title {
                picker.tap()
                try tapTideMenuItem("tide.home.layout.\(layout.number)", label: "\(layout.number) \(layout.title)", in: app)
            }
            let anchor = element(layout.anchor, in: app)
            XCTAssertTrue(anchor.wait(for: \.isHittable, toEqual: true, timeout: 15), layout.title)
            XCTAssertTrue(anchor.label.contains("潮汐来信"), layout.title)
            if layout.number == "08" { assertCalendarColumns(first: anchor, in: app) }
            if layout.number == "14" { anchor.tap() }
            let shot = try tideHomeSettledScreenshot(in: app, anchor: anchor, name: layout.number) {
                guard picker.value as? String == layout.title else { return false }
                return layout.number != "14" || anchor.value as? String == "已展开"
            }
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = "official-tide-\(layout.number)"
            attachment.lifetime = .keepAlways
            add(attachment)
            if environment["NK_TIDE_NATIVE_HOST_CAPTURE"] == "1" {
                FileHandle.standardOutput.write(Data("NK_TIDE_CAPTURE \(layout.number)\n".utf8))
                Thread.sleep(forTimeInterval: 2)
            }
            if layout.number == "14" {
                let nextLane = app.buttons["后一栏"]
                nextLane.tap()
                let position = element("tide.home.board.position", in: app)
                XCTAssertTrue(position.wait(for: \.label, toEqual: "追更 2 / 4", timeout: 10))
                nextLane.tap()
                XCTAssertTrue(app.staticTexts["新更状态暂不可用"].waitForExistence(timeout: 10))
                XCTAssertEqual(element("tide.home.board.heading.3", in: app).label, "新更")
            }
        }
    }

    @MainActor private func assertCalendarColumns(first: XCUIElement, in app: XCUIApplication) {
        let second = element("tide.home.work.video.visual_cinema/ridge", in: app)
        XCTAssertTrue(second.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertEqual(first.frame.minY, second.frame.minY, accuracy: 3)
        XCTAssertEqual(first.frame.width, second.frame.width, accuracy: 3)
        XCTAssertLessThanOrEqual(first.frame.maxX, second.frame.minX)
        let left = element("tide.home.filter.type", in: app).frame.minX
        let right = element("tide.home.filter.source", in: app).frame.maxX
        let gridWidth = second.frame.maxX - first.frame.minX
        XCTAssertGreaterThanOrEqual(gridWidth, (right - left) * 0.76)
        XCTAssertEqual(first.value as? String, "海岸线 · 3/8 页")
    }

    @MainActor func testLargeTextSearchOpensWithKeyboardAndLocatesAWork() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NK_TIDE_NATIVE_VISUAL"] == "1",
                          "Enable only on the seeded visual simulator.")
        continueAfterFailure = false
        let server = try LocalImageServer()
        try server.start()
        defer { server.stop() }
        let app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launchEnvironment["NK_TIDE_WINDOW_DIAGNOSTIC"] = "1"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        defer { app.terminate() }
        openOfficialHome(in: app)
        XCTAssertEqual(try NekularityUITests.accessibilityState(app).size, "accessibility3")

        let search = element("tide.search.entry", in: app)
        XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 15))
        XCTAssertGreaterThanOrEqual(search.frame.width, 44)
        search.tap()
        let field = app.textFields["tide.home.search.field"]
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 10))
        field.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY)
        field.typeText("visual_archive")
        let result = element("tide.home.search.result.comic.visual_archive/1", in: app)
        XCTAssertTrue(result.wait(for: \.isHittable, toEqual: true, timeout: 15))
        XCTAssertLessThanOrEqual(result.frame.midY, keyboard.frame.minY)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "official-tide-accessibility-search-keyboard"
        attachment.lifetime = .keepAlways
        add(attachment)
        result.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
        let poster = element("tide.home.poster", in: app)
        XCTAssertTrue(poster.wait(for: \.isHittable, toEqual: true, timeout: 15))
        XCTAssertEqual(poster.label, "潮汐来信")
    }

    @MainActor func testSwitchLibraryAndApplyFromSettingsCanReturnDirectlyToOfficialHome() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NK_TIDE_NATIVE_VISUAL"] == "1",
                          "Enable only on the seeded visual simulator.")
        continueAfterFailure = false
        let server = try LocalImageServer()
        try server.start()
        defer { server.stop() }
        let app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launchEnvironment["NK_TIDE_WINDOW_DIAGNOSTIC"] = "1"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launch()
        defer { app.terminate() }
        XCTAssertEqual(try NekularityUITests.accessibilityState(app).size, "large")
        applyOfficialFromSettings(in: app)

        let layout = element("tide.home.layout", in: app)
        let discover = navigationSectionControl(app, "发现")
        if !layout.isHittable, discover.isHittable { discover.tap() }
        if !layout.isHittable {
            let studio = app.navigationBars["界面主题与编排"]
            let back = studio.buttons.element(boundBy: 0)
            XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 10), "The settings studio must offer a back path")
            back.tap()
            XCTAssertTrue(studio.waitForNonExistence(timeout: 10))
            XCTAssertTrue(discover.wait(for: \.isHittable, toEqual: true, timeout: 12), "精选 must be reachable after returning to Settings")
            discover.tap()
        }
        XCTAssertTrue(layout.wait(for: \.isHittable, toEqual: true, timeout: 15))
        let poster = element("tide.home.poster", in: app)
        XCTAssertTrue(poster.wait(for: \.isHittable, toEqual: true, timeout: 15))
        XCTAssertEqual(poster.label, "潮汐来信")
        poster.tap()
        XCTAssertTrue(element("detail.localFavorite", in: app).waitForExistence(timeout: 15))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(layout.wait(for: \.isHittable, toEqual: true, timeout: 15))
    }

    @MainActor private func openOfficialHome(in app: XCUIApplication) {
        applyOfficialFromSettings(in: app)
        // Capture starts from the persisted official interface, independent of
        // the studio's tab-bar animation after switching fixture libraries.
        app.terminate()
        app.launch()
        XCTAssertTrue(element("tide.home.layout", in: app).wait(for: \.isHittable, toEqual: true, timeout: 25))
    }

    @MainActor private func applyOfficialFromSettings(in app: XCUIApplication) {
        selectVisualLibrary(in: app)
        let settings = sectionControl(app, "设置")
        if !settings.isSelected { settings.tap() }
        reveal(element("settings.interface", in: app), in: app).tap()
        reveal(element("interface.applyOfficial", in: app), in: app).tap()
        let current = element("interface.current", in: app)
        let applied = NSPredicate(format: "label CONTAINS %@ OR value == %@", "汐页", "汐页")
        let proof = XCTNSPredicateExpectation(predicate: applied, object: current)
        XCTAssertEqual(XCTWaiter.wait(for: [proof], timeout: 15), .completed)
    }

    @MainActor private func selectVisualLibrary(in app: XCUIApplication) {
        let settings = sectionControl(app, "设置")
        XCTAssertTrue(settings.wait(for: \.isHittable, toEqual: true, timeout: 30))
        settings.tap()
        reveal(element("settings.profiles", in: app), in: app).tap()
        let navigation = app.navigationBars["环境"]
        let profile = app.buttons["profile.山海书房"]
        XCTAssertTrue(profile.wait(for: \.isHittable, toEqual: true, timeout: 15))
        if profile.isSelected { navigation.buttons["完成"].tap() }
        else { profile.tap() }
        XCTAssertTrue(navigation.waitForNonExistence(timeout: 30))
        XCTAssertTrue(settings.wait(for: \.isHittable, toEqual: true, timeout: 30))
    }

    @MainActor private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor private func reveal(_ target: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        for _ in 0..<12 where !target.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(target.isHittable)
        return target
    }
}
#endif
