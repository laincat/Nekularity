import UIKit
import XCTest

/// 首次启动且从未选过外观时:暗色.
///
/// The unit tests cover `ThemeStore`'s fallback; this case covers what a person
/// sees. It launches with an empty value in the launch-argument domain, which is
/// exactly how "no stored preference" looks to `UserDefaults` — the app then has
/// to pick dark on its own, on a system that may well be in light mode. The
/// assertion reads the rendered pixels, because a view that stores `dark` and
/// draws light would pass any assertion made against the store.
final class ZZFirstLaunchAppearanceTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func testNeverChosenAppearanceIsDark() throws {
        try requireBehavior(.discover)
        app.launchArguments += ["-appearance", ""]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 90), "the app never reached the foreground")

        // The home screen has to have drawn something before its colour means
        // anything: a launching app is black because it is empty, not because it
        // is dark.
        let anyTab = app.tabBars.buttons.firstMatch
        let anyButton = app.buttons.firstMatch
        let ready = anyTab.waitForExistence(timeout: 60) || anyButton.waitForExistence(timeout: 10)
        XCTAssertTrue(ready, "the app drew no controls, so its background proves nothing")
        Thread.sleep(forTimeInterval: 1)

        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "first-launch-no-preference"
        attachment.lifetime = .keepAlways
        add(attachment)

        let luminance = try XCTUnwrap(Self.topLeftLuminance(shot.image),
                                      "the screenshot could not be read")
        // Light mode with a grouped background sits near 0.95; a dark page sits
        // under 0.15. The threshold is generous so a themed accent in the corner
        // does not make the case flaky.
        XCTAssertLessThan(luminance, 0.35,
                          "first launch with no appearance preference drew a light page (luminance \(luminance))")

        // And the picker must still say 系统: dark is the default, not a choice
        // silently written on the reader's behalf.
        let settings = app.tabBars.buttons["设置"].firstMatch
        let fallback = app.buttons.matching(NSPredicate(format: "label == %@", "设置")).firstMatch
        let settingsTab = settings.exists ? settings : fallback
        if settingsTab.waitForExistence(timeout: 20) {
            settingsTab.tap()
            let picker = app.descendants(matching: .any)
                .matching(identifier: "settings.appearance").firstMatch
            for _ in 0..<8 where !(picker.exists && picker.isHittable) {
                app.swipeUp()
            }
            if picker.waitForExistence(timeout: 10) {
                var chosen = ""
                for label in ["跟随系统", "亮", "暗"] {
                    let option = picker.buttons[label].firstMatch
                    if option.exists && option.isSelected { chosen = label }
                }
                XCTAssertEqual(chosen, "跟随系统",
                               "a first launch must not record an appearance choice")
            }
        }
    }

    /// Average luminance of the top-left corner, where the page background shows
    /// above the first row of artwork.
    private static func topLeftLuminance(_ image: UIImage) -> CGFloat? {
        guard let full = image.cgImage else { return nil }
        let side = max(8, min(64, full.width / 8))
        guard let corner = full.cropping(to: CGRect(x: 0, y: 0, width: side, height: side)) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &pixel, width: 1, height: 1,
                                      bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.interpolationQuality = .medium
        context.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let red = CGFloat(pixel[0]) / 255
        let green = CGFloat(pixel[1]) / 255
        let blue = CGFloat(pixel[2]) / 255
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }
}
