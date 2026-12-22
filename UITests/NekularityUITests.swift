import Vision
import XCTest

/// Drives the app the way a person would, on a simulator seeded with sources.
///
/// Why this exists: the Windows machine can compile neither Swift nor an
/// interface, so "the page draws and the button works" was only ever checked by
/// hand on the Mac. That is how a settings screen shipped saying a source's login
/// and callback buttons were unsupported after both had been implemented.
///
/// The sources come from `scripts/seed-simulator.sh`, which writes the store file
/// a client restores from. A missing fixture row fails the seeded behavior check.
final class NekularityUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }


    // MARK: - Reaching a screen

    /// The root sections, wherever this idiom puts them.
    ///
    private func sectionButton(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        sectionControl(app, name)
    }

    private func tab(_ app: XCUIApplication, _ name: String) {
        let button = sectionButton(app, name)
        XCTAssertTrue(button.waitForExistence(timeout: 30), "no \(name) section")
        button.tap()
    }

    private func openSearch(_ app: XCUIApplication) throws {
        tab(app, "发现")
        let button = element(app, "discover.search")
        guard button.waitForExistence(timeout: 20) else { throw BehaviorFailure("发现 has no search button") }
        button.tap()
    }

    private func openBrowse(_ app: XCUIApplication) throws {
        tab(app, "发现")
        let button = element(app, "discover.browse")
        guard button.waitForExistence(timeout: 20) else { throw BehaviorFailure("发现 has no browse button") }
        button.tap()
    }

    private func openSources(_ app: XCUIApplication) throws {
        tab(app, "设置")
        let button = element(app, "settings.sources")
        guard button.waitForExistence(timeout: 20) else { throw BehaviorFailure("设置 has no sources entry") }
        button.tap()
    }

    private func openLibraryProfiles(_ app: XCUIApplication) {
        tab(app, "设置")
        let switcher = app.buttons["settings.profiles"]
        XCTAssertTrue(switcher.waitForExistence(timeout: 20))
        XCTAssertTrue(scrollToHittable(app, switcher))
        switcher.tap()
        XCTAssertTrue(app.buttons["profile.create"].waitForExistence(timeout: 10))
    }

    private func openShelf(_ app: XCUIApplication) throws {
        tab(app, "我的")
        let link = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '书架与收藏夹'")).firstMatch
        XCTAssertTrue(scrollToHittable(app, link), "我的 has no shelf link")
        link.tap()
    }

    private func openVideo(_ app: XCUIApplication) throws {
        tab(app, "资源库")
        try libraryAction(app, "library.video").tap()
    }

    /// `diagnostic` turns on the player's hidden one-line report of who owns
    /// subtitles on this route; it changes nothing a person sees.
    private func launch(diagnostic: Bool = false,
                        environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        if diagnostic { app.launchEnvironment["NK_VIDEO_DIAGNOSTIC"] = "1" }
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launch()
        return app
    }

    /// Types into a field, retrying when the runner reports no keyboard focus.
    ///
    /// A tap whose normalised offset lands a couple of points off the text field
    /// leaves it without focus, and `typeText` then fails to synthesise the key
    /// events - a runner-side flake that once failed the HLS case before the player
    /// had even opened. The retry taps the field again and waits for the keyboard.
    private func type(_ text: String, into field: XCUIElement, in app: XCUIApplication,
                      file: StaticString = #filePath, line: UInt = #line) {
        // `typeText` does not throw: without focus it records a failure on the
        // spot. So the retry is decided before typing, by whether a keyboard is up.
        for _ in 1...3 {
            field.tap()
            if app.keyboards.firstMatch.waitForExistence(timeout: 5) {
                field.typeText(text)
                return
            }
        }
        XCTFail("no keyboard appeared after three taps on \(field)", file: file, line: line)
    }

    /// The element with this identifier, whatever kind it is.
    ///
    /// A `NavigationLink { Label(…) }` becomes a cell on one iOS version and a
    /// button on another, and a label is localized and can be renamed by a source,
    /// so the app tags the controls these tests press and the test asks for the
    /// tag. Labels are only the fallback, for a screen that has no tag yet.
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        // Type-scoped queries first. Asking every descendant of a busy screen costs
        // seconds per evaluation, and a `waitForExistence` whose evaluation runs
        // past its own timeout reports "missing" for an element that is on screen —
        // that is how a detail page full of controls failed to load in one run.
        for query in [app.buttons, app.staticTexts, app.cells, app.otherElements] {
            let match = query.matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
            if match.exists { return match }
        }
        // An offscreen lazy row can be absent now and acquire its identifier
        // after scrolling. Keep that branch of the live query for later snapshots.
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ OR label == %@", identifier, identifier)).firstMatch
    }

    /// A button inside the dialog that is on screen, not anywhere in the app.
    ///
    /// Puts a card's size back to what it was, and says so rather than asserting:
    /// this is housekeeping for the next case, so a board that cannot be restored
    /// must not turn a correct case into a failure.
    private func restoreBoardSize(_ app: XCUIApplication, of control: XCUIElement, to wanted: String) {
        let edit = app.buttons.matching(NSPredicate(format: "identifier == 'discover.edit'")).firstMatch
        if edit.label != "完成" { edit.tap() }
        guard control.waitForExistence(timeout: 5) else {
            print("NK_SIZE_RESTORE_SKIPPED: no size control after reopening arranging")
            return
        }
        if control.label == wanted {
            edit.tap()
            return
        }
        control.tap()
        let option = dialogButton(app, wanted)
        if option.waitForExistence(timeout: 5) { option.tap() }
        // Confirm the restored label while still in arranging mode, before
        // tapping 完成 removes `home.size.*`. Never treat a missing control as restored.
        let restored: String? = control.waitForExistence(timeout: 5) ? control.label : nil
        if edit.exists && edit.label == "完成" { edit.tap() }
        if restored != wanted {
            print("NK_SIZE_RESTORE_NO_EFFECT: board is at \(restored ?? "missing"), wanted \(wanted)")
        }
    }

    /// `confirmationDialog` presents as a sheet on iPhone, and its buttons have no
    /// identifiers of their own, so they can only be found by label — which the cards
    /// underneath already use. Scoping the query to the dialog is what makes the label
    /// unambiguous.
    private func dialogButton(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        let sheet = app.sheets.firstMatch
        if sheet.exists { return sheet.buttons[label] }
        return app.alerts.firstMatch.buttons[label]
    }

    private func downloadedProbeChapter(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", #"Chapter 1(\b.*)?"#)).firstMatch
    }

    /// Removes the fixture chapter from the downloads screen if an earlier run
    /// left it there. A download that is already on disk is not fetched again, so
    /// the failed-download case would make no request at all; the cleanup uses the
    /// same swipe a user has rather than deleting files behind the app.
    private func removeDownloadedProbeChapter(_ app: XCUIApplication) {
        tab(app, "我的")
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '下载'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 15), "我的 has no downloads entry for cleanup")
        entry.tap()
        XCTAssertTrue(app.navigationBars["下载"].waitForExistence(timeout: 15))
        // A previous run can leave a downloaded chapter and a failure row, which
        // now survives a relaunch; they sit in different sections, so clear until
        // neither is left. A failure left behind would also leave a retry button
        // in front of the one this case is about.
        let comic = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Probe Comic'")).firstMatch
        if comic.waitForExistence(timeout: 3) {
            let failed = app.cells.containing(.staticText, identifier: "Probe Comic")
                .containing(.button, identifier: "download.retry").firstMatch
            for row in [failed, downloadedProbeChapter(app)] where row.exists {
                row.swipeLeft()
                let delete = app.buttons["删除"].firstMatch
                XCTAssertTrue(delete.waitForExistence(timeout: 5), "the fixture chapter has no delete action")
                delete.tap()
            }
            XCTAssertFalse(comic.exists, "the previous fixture download survived cleanup")
        }
        // Leave the pushed screen. Tapping the tab does not pop the stack, so
        // staying here would hide the downloads entry from the rest of the test.
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.waitForExistence(timeout: 10) { back.tap() }
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "我的 has no downloads entry after the cleanup")
    }

    /// The first element whose label contains `text`, whichever type it is.
    ///
    /// Each predicate is built where it is used: storing one and passing it to
    /// `matching` is what `check-swift` flags, because a stored predicate can carry
    /// its isolation across a call boundary.
    /// Scrolls the app until `element` can actually be tapped.
    ///
    /// At the largest accessibility text sizes a row that is laid out can still sit
    /// outside the viewport, and tapping an off-screen element fails with
    /// "Activation point invalid" — which reads like a broken control and is
    /// really a case that assumed one screenful was enough. The horizontal pass
    /// exists for chip rows, which scroll sideways.
    @discardableResult
    private func scrollToHittable(_ app: XCUIApplication, _ element: XCUIElement,
                                  horizontal: Bool = false, attempts: Int = 8) -> Bool {
        for _ in 0..<attempts {
            if hittable(element) { return true }
            if horizontal {
                // The chip row is its own horizontal scroll view. Swiping the whole
                // app scrolls the list under it instead, and the chip that needs to
                // come into view is off-screen to the right, so its own frame cannot
                // be the gesture's origin either. The drag runs along the row's
                // vertical centre, which is known even while the chip is not on screen.
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0))
                    .withOffset(CGVector(dx: 0, dy: element.frame.midY))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0))
                    .withOffset(CGVector(dx: 0, dy: element.frame.midY))
                start.press(forDuration: 0.05, thenDragTo: end)
            } else {
                app.swipeUp(velocity: .slow)
            }
        }
        return hittable(element)
    }

    /// Whether a tap would land on this element.
    ///
    /// `isHittable` raises "Failed to determine hittability … Activation point
    /// invalid" for an element whose frame is entirely outside the screen, which is
    /// what a row below the fold looks like at accessibility text sizes. Asking is
    /// therefore only safe once the frame intersects the viewport.
    private func hittable(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let screen = XCUIApplication().windows.firstMatch.frame
        guard screen.width > 0, screen.height > 0 else { return element.isHittable }
        guard element.frame.intersects(screen) else { return false }
        return element.isHittable
    }

    /// Waits for a row that a lazy list only builds once it is scrolled near.
    ///
    /// At the accessibility text sizes the detail page's chapter list starts below
    /// the fold, so a plain `waitForExistence` times out on a row that exists in the
    /// data and would appear the moment a person scrolled.
    @discardableResult
    private func scrollToExist(_ app: XCUIApplication, _ element: XCUIElement,
                               timeout: TimeInterval = 30, attempts: Int = 8) -> Bool {
        // On screen already is the common case, and swiping first would scroll a
        // row that was in view past the viewport before it was ever checked.
        if element.waitForExistence(timeout: timeout) { return true }
        // No wall-clock deadline inside the loop: at the accessibility sizes one
        // screenful is a few hundred points, a slow swipe costs about four seconds,
        // and stopping on the clock returned false on a page that still had content
        // to reach. The attempt count is the bound instead.
        for _ in 0..<attempts {
            app.swipeUp(velocity: .slow)
            if element.waitForExistence(timeout: 2) { return true }
        }
        return element.exists
    }

    private func firstElement(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        let asButton = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        if asButton.exists { return asButton }
        let asCell = app.cells.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        if asCell.exists { return asCell }
        let asLabel = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        if asLabel.exists { return asLabel }
        return asButton
    }

    /// Picks a source in the toolbar picker of the screen it is called on.
    ///
    /// Which source is selected is remembered by the app between launches, so a
    /// case that assumes "the first one" is really assuming whatever the last run
    /// left behind — that is how the browse case started skipping once another case
    /// had switched to a source with no categories.
    private func chooseSource(_ app: XCUIApplication, _ name: String) throws {
        // 全部源 has no single-source picker to open, so a case that needs one
        // source asks for the range that has it instead of skipping.
        let one = app.buttons["当前源"]
        if one.waitForExistence(timeout: 5), one.isSelected == false { one.tap() }
        let picker = app.navigationBars.buttons
            .matching(NSPredicate(format: "label BEGINSWITH '漫画源'")).firstMatch
        guard picker.waitForExistence(timeout: 15) else {
            throw BehaviorFailure("this screen has no source picker")
        }
        picker.tap()
        let target = app.buttons[name].firstMatch
        guard target.waitForExistence(timeout: 10) else {
            throw BehaviorFailure("the source \(name) is not in the list")
        }
        target.tap()
        let switched = app.navigationBars.buttons
            .matching(NSPredicate(format: "label CONTAINS '\(name)'")).firstMatch
        XCTAssertTrue(switched.waitForExistence(timeout: 15), "the picker did not switch to \(name)")
    }

    /// Opens 漫画源 → source → 设置 and hands back the settings screen.
    private func openSettings(_ app: XCUIApplication, source key: String) throws {
        try openSources(app)
        let row = element(app, "source.\(key)")
        guard row.waitForExistence(timeout: 25) else {
            throw BehaviorFailure("no sources seeded: run scripts/seed-simulator.sh first")
        }
        row.tap()
        let settings = element(app, "source.settings")
        XCTAssertTrue(settings.waitForExistence(timeout: 20), "\(key) has no settings row")
        settings.tap()
    }

    private func screenAnchor(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        switch title {
        case "发现": app.buttons["discover.edit"].firstMatch
        case "资源库": app.staticTexts["tide.shelf.title"].firstMatch
        case "我的": app.navigationBars["足迹"].firstMatch
        default: app.navigationBars[title].firstMatch
        }
    }

    /// The five tabs are the whole surface of the app; if one is missing its
    /// screen is unreachable and no other test means anything.
    func testTabsExist() throws {
        let app = launch()
        for title in ["发现", "我的", "资源库", "设置", "搜索"] {
            tab(app, title)
            XCTAssertTrue(screenAnchor(app, title).waitForExistence(timeout: 20), "\(title) did not open")
        }
    }

    func testReadingPreferenceSummarySurvivesRelaunch() throws {
        let app = launch()
        let row = app.buttons["settings.reading"].firstMatch
        let toggle = app.buttons["settings.novelLargeText"].firstMatch
        func openSettingsTab() {
            tab(app, "设置")
            XCTAssertTrue(scrollToHittable(app, row))
            XCTAssertEqual(row.label, "阅读偏好")
        }
        func openPreference() {
            row.tap()
            XCTAssertTrue(app.navigationBars["阅读偏好"].waitForExistence(timeout: 10))
            XCTAssertTrue(toggle.waitForExistence(timeout: 10))
            XCTAssertTrue(toggle.isHittable)
            XCTAssertEqual(toggle.label, "放大正文")
        }
        func assertValue(_ element: XCUIElement, _ expected: String, line: UInt = #line) {
            let match = NSPredicate(format: "value == %@", expected)
            let updated = XCTNSPredicateExpectation(predicate: match, object: element)
            XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 10), .completed,
                           "\(element.identifier) expected \(expected), got \(String(describing: element.value))", line: line)
        }

        openSettingsTab()
        let summary = try XCTUnwrap(row.value as? String)
        openPreference()
        let original = try XCTUnwrap(toggle.value as? String)
        XCTAssertTrue(["关闭", "开启"].contains(original))
        let layout = try XCTUnwrap(["竖向滚动", "单页翻页"].first {
            summary == (original == "开启" ? "大字 · \($0)" : $0)
        }, "Unexpected reading summary \(summary) for switch value \(original)")
        let changed = original == "关闭" ? "开启" : "关闭"
        let changedSummary = changed == "开启" ? "大字 · \(layout)" : layout
        defer {
            app.terminate()
            app.launch()
            openSettingsTab()
            openPreference()
            if toggle.value as? String != original { toggle.tap() }
            assertValue(toggle, original)
            app.navigationBars["阅读偏好"].buttons.firstMatch.tap()
            assertValue(row, summary)
        }
        toggle.tap()
        assertValue(toggle, changed)
        app.navigationBars["阅读偏好"].buttons.firstMatch.tap()
        assertValue(row, changedSummary)
        app.terminate()
        app.launch()
        openSettingsTab()
        assertValue(row, changedSummary)
        openPreference()
        assertValue(toggle, changed)
    }

    func testSwitchingTabsPreservesDiscoveryEditing() throws {
        let app = launch()
        tab(app, "发现")
        let edit = element(app, "discover.edit")
        XCTAssertTrue(edit.waitForExistence(timeout: 20))
        edit.tap()
        XCTAssertEqual(edit.label, "完成")
        tab(app, "设置")
        tab(app, "发现")
        XCTAssertTrue(edit.waitForExistence(timeout: 20))
        XCTAssertEqual(edit.label, "完成", "switching tabs discarded the board's editing state")
        edit.tap()
    }

    func testLibraryModuleLinksOpenTheirPages() throws {
        let app = launch()
        tab(app, "资源库")
        // A direct button query: at accessibility sizes the tree is large enough that
        // the generic lookup's four passes can each run past a wait's own timeout and
        // report a row that is on screen as missing.
        let comics = app.buttons.matching(NSPredicate(format: "identifier == %@", "library.comicSources")).firstMatch
        XCTAssertTrue(scrollToExist(app, comics), "no comic sources row on 资源库")
        XCTAssertTrue(scrollToHittable(app, comics), "the comic sources row never became tappable")
        comics.tap()
        XCTAssertTrue(app.navigationBars["漫画源"].waitForExistence(timeout: 20))
        app.navigationBars["漫画源"].buttons.element(boundBy: 0).tap()
        let videos = app.buttons.matching(NSPredicate(format: "identifier == %@", "library.videoSources")).firstMatch
        XCTAssertTrue(scrollToExist(app, videos), "no video sources row on 资源库")
        XCTAssertTrue(scrollToHittable(app, videos), "the video sources row never became tappable")
        videos.tap()
        XCTAssertTrue(app.navigationBars["视频"].waitForExistence(timeout: 20))
        let online = app.segmentedControls["video.mode"].buttons["在线源"]
        XCTAssertTrue(online.waitForExistence(timeout: 10))
        XCTAssertTrue(online.isSelected, "the video-source entry opened the local-files segment")
    }

    /// Seeded sources appear, which is the precondition for every other check.
    func testSeededSourcesAppear() throws {
        let app = launch()
        try openSources(app)
        // Only the two comic fixtures belong on this screen. Other tests can
        // independently install a Batch source.
        // The sources list is filled by Core, and on a cold launch that can take
        // longer than the 25 s the other cases wait: this one runs first and saw
        // an empty list while the next case found the same row in a second.
        guard element(app, "source.callback_probe").waitForExistence(timeout: 60) else {
            throw BehaviorFailure("no sources seeded: run scripts/seed-simulator.sh first")
        }
        XCTAssertTrue(element(app, "source.privacy_probe").waitForExistence(timeout: 30))
        for key in ["callback_probe", "privacy_probe", "novel_probe", "video_probe"] {
            let rows = app.descendants(matching: .any).matching(identifier: "source." + key)
            XCTAssertEqual(rows.count, ["callback_probe", "privacy_probe"].contains(key) ? 1 : 0, key)
        }
    }

    /// A source that logs in on its own page must offer that, not a sentence
    /// saying the client cannot.
    func testSourceOffersInPageLogin() throws {
        let app = launch()
        // The repository's own source declares the browser login real sources
        // declare, so this runs without `nhentai` and without a site. The URL it
        // names is the test runner's loopback server.
        try openSettings(app, source: "callback_probe")

        let login = element(app, "account.webviewLogin")
        XCTAssertTrue(login.waitForExistence(timeout: 25), "the in-page login button is missing")
        login.tap()
        // The sheet titles itself after the source's key, not its display name.
        let sheet = app.navigationBars["登录 callback_probe"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 40), "the login sheet did not open")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "in-page-login-sheet"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["取消"].firstMatch.tap()
    }

    /// A callback setting is a button the source names itself; pressing it must
    /// reach the source rather than report that the client cannot do it.
    ///
    /// This preuses a source that has no network in it, deliberately. The first
    /// version pressed `wnacg`'s refresh button, and that source refreshes its
    /// domain list over the network from `init`, so on a machine that cannot reach
    /// that host the button never ran and the test measured the site. A callback
    /// that reports what it did, with nobody's network in the way, is what makes a
    /// failure here a failure of the client.
    func testCallbackSettingRuns() throws {
        let app = launch()
        try openSettings(app, source: "callback_probe")

        let run = element(app, "setting.callback.run")
        XCTAssertTrue(run.waitForExistence(timeout: 25), "the declared callback button is missing")
        run.tap()

        // Three things can prove the press reached the client, and any one is
        // enough: the control going busy, the source's dialog, or its answer.
        // Waiting for the busy marker alone was wrong: this source asks its
        // question immediately, and presenting a sheet can take the settings
        // screen out of the accessibility tree, so the marker is never visible.
        let busy = element(app, "setting.running.run")
        let dialog = app.navigationBars["Probe Result"].firstMatch
        let answer = app.staticTexts["setting.answer.run"]
        var reached = false
        let deadline = Date().addingTimeInterval(40)
        while Date() < deadline {
            if busy.exists || dialog.exists || answer.exists {
                reached = true
                break
            }
            if !element(app, "setting.callback.run").isEnabled {
                reached = true
                break
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        guard reached else {
            // The tree is what says why: a press that lands nowhere and one that
            // hangs look the same from here.
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "callback-tree"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("the press never reached the client")
            return
        }

        // A source may ask before answering; the answer can only appear once that
        // dialog is dealt with.
        if dialog.exists {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "callback-dialog"
            shot.lifetime = .keepAlways
            add(shot)
            // The dialog is not an `app.sheets` element here, so asking for one
            // matched nothing and the case failed with a dialog on screen. Press
            // the action the source named, or the first button in that dialog's own
            // navigation bar.
            let ok = app.buttons["OK"].firstMatch
            if ok.exists {
                ok.tap()
            } else {
                app.navigationBars["Probe Result"].buttons.element(boundBy: 0).tap()
            }
        }

        // Once the dialog is answered the call returns, and the screen says so.
        XCTAssertTrue(answer.waitForExistence(timeout: 30), "the callback did not report a result")
        XCTAssertEqual(answer.label, "ran", "the source's own answer was not shown")
    }

    func testHomeToolbarHitAreasAtRegularTextSize() {
        let app = XCUIApplication()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launch()
        tab(app, "发现")
        openSearchFromHomeToolbarEdge(app)
    }

    private func visibleBrand(_ app: XCUIApplication) -> XCUIElement {
        let rail = app.buttons["tide.tab.精选"].firstMatch
        let wide = rail.exists && rail.isHittable
        let brand = app.descendants(matching: .any).matching(identifier: wide ? "tide.rail.brand" : "tide.brand").firstMatch
        let duplicate = app.descendants(matching: .any).matching(identifier: wide ? "tide.brand" : "tide.rail.brand").firstMatch
        XCTAssertTrue(brand.waitForExistence(timeout: 20))
        XCTAssertFalse(duplicate.exists, "Duplicate brand in the hero and rail")
        XCTAssertEqual(brand.label, "Nekularity")
        XCTAssertGreaterThan(brand.frame.width, 10)
        XCTAssertGreaterThan(brand.frame.height, 10)
        XCTAssertTrue(brand.frame.intersects(app.frame))
        XCTAssertTrue(brand.isHittable, "Visible brand is occluded")
        if wide {
            XCTAssertLessThan(brand.frame.maxY, rail.frame.minY)
            XCTAssertTrue((rail.frame.minX...rail.frame.maxX).contains(brand.frame.midX))
        }
        return brand
    }

    private func openSearchFromHomeToolbarEdge(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["discover.edit"].waitForExistence(timeout: 20))
        let brand = visibleBrand(app)
        let edit = app.buttons["discover.edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(brand.frame.maxX, edit.frame.minX + 1, "the brand overlaps the home controls")
        for id in ["discover.edit", "discover.browse", "discover.search"] {
            let action = app.buttons[id].firstMatch
            XCTAssertTrue(action.exists && action.isHittable, "\(id) is not tappable")
            XCTAssertGreaterThanOrEqual(action.frame.width, 44, "\(id) hit width")
            XCTAssertGreaterThanOrEqual(action.frame.height, 44, "\(id) hit height")
        }
        // Tap within the outer corners, outside the visible glyphs.
        let corner = CGVector(dx: 0.9, dy: 0.9)
        edit.coordinate(withNormalizedOffset: corner).tap()
        let done = app.navigationBars.buttons["discover.edit"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        XCTAssertEqual(done.label, "完成")
        done.tap()
        let browse = app.buttons["discover.browse"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 10))
        browse.coordinate(withNormalizedOffset: corner).tap()
        let browseBar = app.navigationBars["浏览"].firstMatch
        XCTAssertTrue(browseBar.waitForExistence(timeout: 10))
        browseBar.buttons.firstMatch.tap()
        let search = app.buttons["discover.search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.coordinate(withNormalizedOffset: corner).tap()
        XCTAssertTrue(app.textFields["search.field"].waitForExistence(timeout: 20))
    }

    func testSearchScopeAtAccessibilitySize() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        tab(app, "发现")
        XCTAssertTrue(app.buttons["discover.search"].waitForExistence(timeout: 20))
        let homeShot = XCTAttachment(screenshot: app.screenshot())
        homeShot.name = "home-brand-accessibility"
        homeShot.lifetime = .keepAlways
        add(homeShot)
        openSearchFromHomeToolbarEdge(app)
        let current = app.buttons["当前源"].firstMatch
        let all = app.buttons["全部源"].firstMatch
        let source = app.navigationBars.buttons["search.source"].firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 20))
        XCTAssertTrue(all.waitForExistence(timeout: 20))
        let wasAll = all.isSelected
        defer { if wasAll && !all.isSelected { all.tap() } }
        for option in [current, all] {
            XCTAssertTrue(option.isHittable)
            XCTAssertGreaterThanOrEqual(option.frame.height, 44)
            XCTAssertGreaterThanOrEqual(option.frame.width, 100)
        }
        XCTAssertFalse(current.frame.intersects(all.frame))
        all.tap()
        XCTAssertTrue(all.isSelected)
        XCTAssertFalse(current.isSelected)
        XCTAssertTrue(source.waitForNonExistence(timeout: 5))
        current.tap()
        XCTAssertTrue(current.isSelected)
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertTrue(source.isHittable)
        XCTAssertTrue(app.textFields["search.field"].isHittable)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "search-scope-accessibility"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A tag the source has an opinion about is a control, not a word.
    ///
    /// The tag used to sit inside a `LabeledContent`, which gave it a hit area that
    /// did not take a press: the row was visible and tapping it did nothing, so the
    /// source's own `comic.onClickTag` could never run. This uses the repository's
    /// own source, so the answer depends on the client and not on a site.
    func testTagTapOpensTheSourcesRule() throws {
        let app = launch()
        try openSearch(app)

        // The tab searches the source the picker names, and the app remembers the
        // last choice, so this has to say which source it needs.
        try chooseSource(app, "Callback Probe")

        let field = element(app, "search.field")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the search tab has no field")
        field.tap()
        field.typeText("probe")
        app.typeText("\n")

        // Results are cards in a grid, not rows in a list: the link is a button
        // whose label carries the comic's title.
        let card = app.scrollViews.buttons
            .matching(NSPredicate(format: "label CONTAINS 'Probe Comic'")).firstMatch
        guard card.waitForExistence(timeout: 60) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "tag-search-tree"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("the test source returned no comic")
            return
        }
        card.tap()

        let tag = app.buttons["probe"].firstMatch
        guard tag.waitForExistence(timeout: 30) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "tag-detail-tree"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("the detail page drew no tappable tag")
            return
        }
        tag.tap()

        // The source maps that tag to a search, and the client opens its own search
        // sheet on the keyword the source chose.
        let sheet = app.navigationBars["callback_probe · probe"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 30), "the tag tap did not reach the source's rule")
    }

    /// Searching from the search tab reaches a comic's detail page with tags,
    /// which is the path the reading flow depends on.
    func testSearchReachesDetailWithTags() throws {
        let app = launch()
        try openSearch(app)
        // The repository's own source: no network, and a comic with tags. Inheriting
        // whatever source a previous case left selected would make this case depend
        // on the order the suite runs in.
        try chooseSource(app, "Callback Probe")
        // The screen carries its own field with a stable identifier. Before that
        // existed, `.searchable` drew no field at all here on iOS 27 — the tree
        // showed a navigation bar with the two pickers and nothing to type in —
        // so this case could only ever skip.
        let field = element(app, "search.field")
        guard field.waitForExistence(timeout: 25) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "search-tree"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("the search tab has no field")
            return
        }
        field.tap()
        field.typeText("love")
        app.typeText("\n")

        // This local fixture always returns this comic. An error or another
        // labelled control cannot stand in for its result, and a missing result
        // is a regression rather than an unavailable external site.
        let firstResult = app.scrollViews.buttons
            .matching(NSPredicate(format: "label CONTAINS 'Probe Comic'")).firstMatch
        guard firstResult.waitForExistence(timeout: 60) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "fixture-search-failure"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("Callback Probe is local and must return Probe Comic; inspect the fixture or Core error")
            return
        }
        firstResult.tap()

        // The details screen offers comments for a source that declares them; a
        // source that does not still shows chapters, which is the other proof the
        // page loaded rather than staying on an empty one.
        // Comments for a source that declares them; otherwise chapters, which the
        // page draws as rows of its list. A predicate cannot ask for "a label of
        // some length" here, so the rows are counted instead.
        var loaded = element(app, "detail.comments").waitForExistence(timeout: 20)
        if !loaded {
            // Chapters are rows of the detail list; one cell is enough to know the
            // page drew its content rather than staying empty.
            loaded = app.cells.firstMatch.waitForExistence(timeout: 25)
        }
        if !loaded {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "detail-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(loaded, "the detail page did not load its controls")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "detail-page"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A source that keeps comments shows its thread, and the thread is the
    /// source's own text rather than a placeholder.
    ///
    /// The desktop client has this pinned against real sources; on iOS nothing had
    /// ever opened the screen, so this case uses the repository's own source, which
    /// now answers `loadComments`.
    func testCommentsShowTheSourcesThread() throws {
        let app = launch()
        try openSearch(app)
        try chooseSource(app, "Callback Probe")

        let field = element(app, "search.field")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the search tab has no field")
        field.tap()
        field.typeText("probe")
        app.typeText("\n")

        let card = app.scrollViews.buttons
            .matching(NSPredicate(format: "label CONTAINS 'Probe Comic'")).firstMatch
        guard card.waitForExistence(timeout: 60) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "comments-search-tree"
            tree.lifetime = .keepAlways
            add(tree)
            throw BehaviorFailure("the source returned no results: it did not answer search")
        }
        card.tap()

        // The entry is only drawn when the source declares comments.
        let entry = element(app, "detail.comments")
        guard entry.waitForExistence(timeout: 30) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "comments-entry-tree"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("a source that keeps comments offered no comments entry")
            return
        }
        entry.tap()

        // The author and the body both have to arrive: a thread that opened on an
        // empty page would still render the entry.
        let author = app.staticTexts["probe_user"].firstMatch
        let opened = author.waitForExistence(timeout: 30)
        let body = app.staticTexts["Probe comment body"].firstMatch
        let bodyShown = body.waitForExistence(timeout: 30)
        if !(opened && bodyShown) {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "comments-thread-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(opened, "the thread did not show the comment's author")
        XCTAssertTrue(bodyShown, "the thread did not show the comment's body")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "comments-thread"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Keep the direction when known. XCTest may report unknown or face-up
    /// even though the foreground window already has a usable orientation.
    private func restorableOrientation(_ frame: CGRect) -> UIDeviceOrientation {
        let device = XCUIDevice.shared.orientation
        if frame.width > frame.height {
            return device.isLandscape ? device : .landscapeLeft
        }
        return device.isPortrait ? device : .portrait
    }

    @discardableResult
    private func rotateWindow(_ app: XCUIApplication, to orientation: UIDeviceOrientation,
                              measure: (() -> CGRect)? = nil, ready: ((CGRect) -> Bool)? = nil,
                              line: UInt = #line) -> CGRect {
        XCUIDevice.shared.orientation = orientation
        let deadline = Date().addingTimeInterval(ready == nil ? 10 : 12)
        var prior = CGRect.zero
        var stableSince = Date()
        repeat {
            let frame = measure?() ?? app.windows.firstMatch.frame
            let matches = orientation.isLandscape ? frame.width > frame.height : frame.height > frame.width
            if frame != prior {
                if measure != nil {
                    print("NK_NAV_SAMPLE requested=\(orientation.rawValue) actual=\(XCUIDevice.shared.orientation.rawValue) app=\(app.frame) content=\(frame)")
                }
                stableSince = Date()
                prior = frame
            } else if matches && !frame.isEmpty && !frame.isInfinite && !frame.isNull {
                if let ready {
                    // A transient window can already have the requested aspect ratio.
                    // Re-evaluate the expected layout if its frame changes during the wait.
                    if Date().timeIntervalSince(stableSince) >= 0.75, ready(frame), measure?() == frame {
                        return frame
                    }
                } else { return frame }
            }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        let message = "Window did not settle: requested=\(orientation.rawValue) actual=\(XCUIDevice.shared.orientation.rawValue) app=\(app.frame) content=\(prior)"
        navigationEvidence(app, name: "rotation-timeout", message: message)
        XCTFail(message, line: line)
        return .zero
    }

    private func navigationEvidence(_ app: XCUIApplication, name: String, message: String) {
        #if DEBUG && targetEnvironment(simulator)
        // The responsive cases also arrive here on a rotation timeout.
        if app.launchEnvironment["NK_TIDE_WINDOW_DIAGNOSTIC"] == "1" {
            let report = XCTAttachment(string: message)
            report.name = name
            report.lifetime = .keepAlways
            add(report)
            return
        }
        #endif
        let tree = XCTAttachment(string: "\(message)\n\(app.debugDescription)")
        tree.name = "\(name)-hierarchy"
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "\(name)-screen"
        for attachment in [tree, image] {
            attachment.lifetime = .deleteOnSuccess
            add(attachment)
        }
    }

    /// A loaded detail has a persistent toolbar action even when the chapter
    /// link is still below the viewport in the lazy list.
    private func probeChapter(_ app: XCUIApplication, line: UInt = #line) throws -> XCUIElement {
        let detail = app.navigationBars["Probe Comic"].firstMatch
        let download = app.descendants(matching: .any).matching(identifier: "detail.download").firstMatch
        let deadline = Date().addingTimeInterval(20)
        func remaining() -> TimeInterval { max(0, deadline.timeIntervalSinceNow) }
        guard detail.waitForExistence(timeout: remaining()), download.waitForExistence(timeout: remaining()),
              waitForSectionChrome(app, "发现", visible: true, timeout: min(12, remaining())) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "reader-detail-tree-\(line)"
            tree.lifetime = .keepAlways
            add(tree)
            throw BehaviorFailure("Probe Comic detail or root navigation missing at line \(line)")
        }
        let chapter = app.descendants(matching: .any).matching(identifier: "detail.chapter.0").firstMatch
        guard scrollToHittable(app, chapter) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "reader-chapter-tree-\(line)"
            tree.lifetime = .keepAlways
            add(tree)
            throw BehaviorFailure("Probe Comic chapter 0 never became tappable at line \(line)")
        }
        return chapter
    }

    /// The reader draws the pages a chapter hands back.
    ///
    /// Reading was the one stretch of the main path with no iOS evidence: it needs
    /// images, and images used to need a site. The test runner and the app share
    /// the simulator's loopback, so a server in the runner serves one page and the
    /// chapter points at it — a real decode, no network.
    func testReaderDrawsTheChaptersPage() throws {
        let server = try LocalImageServer()
        try server.start()
        addTeardownBlock { server.stop() }

        let app = launch()
        try openBrowse(app)
        try chooseSource(app, "Callback Probe")
        let section = app.buttons["Probe Shelf"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 30))
        XCTAssertTrue(scrollToHittable(app, section, horizontal: true))
        section.tap()
        let card = app.scrollViews.buttons
            .matching(NSPredicate(format: "label CONTAINS 'Probe Comic'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "the fixture browse section has no comic")
        card.tap()

        try probeChapter(app).tap()

        let page = app.images["第 1 页"]
        XCTAssertTrue(page.waitForExistence(timeout: 40), "the fixture page did not decode")
        let keep = app.buttons["收藏本页"].firstMatch
        guard keep.waitForExistence(timeout: 40) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "reader-tree"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("the reader never showed its toolbar")
            return
        }
        let waitUntil = Date().addingTimeInterval(40)
        while !keep.isEnabled && Date() < waitUntil {
            Thread.sleep(forTimeInterval: 0.5)
        }
        let empty = app.staticTexts["这一话没有可读的页面"].exists
        if !keep.isEnabled || empty {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "reader-page-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertFalse(empty, "the reader says the chapter has no pages")
        XCTAssertTrue(keep.isEnabled, "the decoded page could not be kept")
        XCTAssertTrue(waitForSectionChrome(app, "发现", visible: false), "the root section bar is still covering the reader")

        let initialFrame = app.windows.firstMatch.frame
        let originalOrientation = restorableOrientation(initialFrame)
        defer { XCUIDevice.shared.orientation = originalOrientation }
        rotateWindow(app, to: originalOrientation.isLandscape ? .portrait : .landscapeLeft)
        XCTAssertTrue(page.exists, "rotation lost the decoded image")
        XCTAssertTrue(waitForSectionChrome(app, "发现", visible: false), "rotation exposed root tabs in the reader")
        rotateWindow(app, to: originalOrientation)
        let restored = app.windows.firstMatch.frame
        XCTAssertEqual(restored.width, initialFrame.width, accuracy: 1)
        XCTAssertEqual(restored.height, initialFrame.height, accuracy: 1)
        XCTAssertTrue(page.exists, "restoring orientation lost the decoded image")
        XCTAssertTrue(waitForSectionChrome(app, "发现", visible: false), "restoring orientation exposed root tabs")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "reader-page"
        shot.lifetime = .keepAlways
        add(shot)

        // Going back to the detail page and forward again must not lose the pages.
        let readerBar = app.navigationBars["Chapter 1"].firstMatch
        XCTAssertTrue(readerBar.waitForExistence(timeout: 10))
        readerBar.buttons.firstMatch.tap()
        let reopened = try probeChapter(app)
        XCTAssertFalse(page.exists, "first return did not leave the reader")
        reopened.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 40), "reopening the chapter did not draw its page")
        XCTAssertTrue(waitForSectionChrome(app, "发现", visible: false), "the reopened reader did not hide the root tabs")
        XCTAssertTrue(readerBar.waitForExistence(timeout: 10))
        readerBar.buttons.firstMatch.tap()
        _ = try probeChapter(app)
        XCTAssertFalse(page.exists, "second return did not leave the reader")
    }

    /// A source that declares a category page gets one, with its parts, its
    /// options and its results.
    ///
    /// The contract is easy to get half right: `category` carries the parts and
    /// `categoryComics` carries the options and the loader, so a client that reads
    /// only the first shows choosers that never load anything.
    func testCategoryPageListsItsPartsAndComics() throws {
        let app = launch()
        try openBrowse(app)
        try chooseSource(app, "Callback Probe")

        // The browse screen offers the category page as a chip once the source
        // declares one.
        let entry = app.buttons["分类"].firstMatch
        guard entry.waitForExistence(timeout: 30) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "category-entry-tree"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("a source with a category page offered no entry for it")
            return
        }
        entry.tap()

        // A part value names a choice, and the result has to follow it.
        let choice = app.buttons["test"].firstMatch
        let choicesShown = choice.waitForExistence(timeout: 30)
        let comic = app.staticTexts["Probe Comic"].firstMatch
        let comicShown = comic.waitForExistence(timeout: 30)
        if !choicesShown || !comicShown {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "category-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(choicesShown, "the category page listed no part values")
        XCTAssertTrue(comicShown, "the category page listed no comics")

        // Picking another value has to mark itself as chosen and reload the list.
        // Waiting on the comic alone would pass instantly, since it is already on
        // screen; the chip's selected state is the part that has to change.
        choice.tap()
        let chosen = NSPredicate(format: "isSelected == true")
        let expectation = XCTNSPredicateExpectation(predicate: chosen, object: choice)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 30), .completed,
                       "the chosen value did not become the selected one")
        XCTAssertTrue(app.staticTexts["Probe Comic"].firstMatch.waitForExistence(timeout: 30),
                      "choosing another value emptied the list")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "category"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Reading a chapter puts the comic on the shelf, with where it stopped.
    ///
    /// The shelf is written by the reader, so this is the other half of the reading
    /// path that had no iOS evidence: the pages arrive from the runner's own server
    /// (see LocalImageServer) and the shelf has to remember the visit afterwards.
    func testReadingPutsTheComicOnTheShelf() throws {
        let server = try LocalImageServer()
        try server.start()
        addTeardownBlock { server.stop() }

        let app = launch(environment: ["NK_SHELF_FILE": "search-\(UUID()).json"])
        tab(app, "搜索")
        try chooseSource(app, "Callback Probe")
        let field = element(app, "search.field")
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        type("probe\n", into: field, in: app)
        let card = app.scrollViews.buttons
            .matching(NSPredicate(format: "label CONTAINS 'Probe Comic'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60))
        card.tap()
        try probeChapter(app).tap()
        let page = app.images["第 1 页"]
        XCTAssertTrue(page.waitForExistence(timeout: 40), "the fixture page did not decode")
        // Moving the reader is what makes it write progress rather than merely open.
        app.swipeUp()

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let fixtureKey = ["comic", "callback_probe", "1"].joined(separator: ".")
        let resume = app.buttons["rex.reading.\(fixtureKey)"].firstMatch
        for title in ["我的", "发现"] {
            tab(app, title)
            XCTAssertTrue(screenAnchor(app, title).waitForExistence(timeout: 20))
            XCTAssertTrue(scrollToHittable(app, resume))
            for text in ["Probe Comic", "Chapter 1", "第 1 页", "继续阅读"] {
                XCTAssertEqual(resume.label.components(separatedBy: text).count - 1, 1,
                               "\(title) should announce \(text) once: \(resume.label)")
            }
        }
        resume.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 40))
        app.navigationBars.buttons.firstMatch.tap()
        try openShelf(app)

        // The comic's title also appears on the detail page, so a tab switch that
        // silently failed would leave it on screen and make a title-only assertion
        // pass for the wrong reason. The shelf's own header comes first.
        let onShelf = app.navigationBars["书架"].waitForExistence(timeout: 20)
        // The row's second line is the shelf's: chapter, then page, then how long
        // ago — the detail page draws no such line.
        let progress = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS 'Chapter 1' AND label CONTAINS '第 1 页'"))
            .firstMatch
        let listed = app.staticTexts["Probe Comic"].firstMatch.waitForExistence(timeout: 30)
        let progressShown = progress.waitForExistence(timeout: 20)
        if !(onShelf && listed && progressShown) {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "shelf-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(onShelf, "the shelf tab did not open")
        XCTAssertTrue(listed, "reading the chapter did not put the comic on the shelf")
        XCTAssertTrue(progressShown, "the shelf row does not say where reading stopped")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "shelf-after-reading"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The favourites a source keeps on its own side are listed, and the entry
    /// that opens them only appears through the source's own page.
    ///
    /// Source favourites are a top-level `favorites` block, not part of `comic`,
    /// which is the kind of thing a client gets wrong silently: the screen opens
    /// and shows its empty state.
    func testSourceFavoritesShowWhatTheSourceKeeps() throws {
        let app = launch()
        try openSources(app)

        let row = element(app, "source.callback_probe")
        guard row.waitForExistence(timeout: 25) else {
            throw BehaviorFailure("the test source is not seeded")
        }
        row.tap()

        let entry = element(app, "source.favorites")
        guard entry.waitForExistence(timeout: 20) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "favorites-entry-tree"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("the source page offers no favourites entry")
            return
        }
        entry.tap()

        // The source answers with one comic; the empty state says "这个收藏夹没有内容".
        let comic = app.staticTexts["Probe Comic"].firstMatch
        let shown = comic.waitForExistence(timeout: 30)
            || app.buttons.matching(NSPredicate(format: "label CONTAINS 'Probe Comic'")).firstMatch.exists
        if !shown {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "favorites-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(shown, "the favourites the source keeps were not listed")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "source-favorites"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A search a reader made is still there after the app is opened again.
    ///
    /// This is the one thing about the history that a unit test cannot show: the
    /// store can be correct and the app can still fail to write it, or to read it
    /// back on the next launch.
    func testSearchHistorySurvivesRelaunch() throws {
        let app = launch()
        try openSearch(app)
        try chooseSource(app, "Callback Probe")

        let field = element(app, "search.field")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the search tab has no field")
        field.tap()
        field.typeText("probe")
        app.typeText("\n")

        // Wait for the search to have run: the history is written with it, so
        // reopening before this would test nothing.
        let card = app.scrollViews.buttons
            .matching(NSPredicate(format: "label CONTAINS 'Probe Comic'")).firstMatch
        guard card.waitForExistence(timeout: 60) else {
            throw BehaviorFailure("the source did not answer search, so nothing was recorded")
        }

        app.terminate()
        app.launch()
        try openSearch(app)

        // The word comes back as a chip above the results. With an empty field the
        // screen shows the recent searches, which is where it has to appear.
        let chip = app.buttons["probe"].firstMatch
        let shown = chip.waitForExistence(timeout: 30)
        if !shown {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "history-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(app.staticTexts["最近搜索"].exists,
                      "the search screen came back without its recent searches")
        XCTAssertTrue(shown, "the keyword was not kept across a relaunch")
    }

    /// The browse tab lists a source's sections and switches between them.
    ///
    /// This used to assert a section chip on a source with a single section, which
    /// the client deliberately does not draw: with one section it goes straight to
    /// the comics. The source now declares two, so the chips are part of what is
    /// being checked, along with the switch between them.
    func testBrowseLoadsSections() throws {
        let app = launch()
        try openBrowse(app)
        let current = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH '漫画源' AND label CONTAINS 'Callback Probe'")).firstMatch
        if !current.waitForExistence(timeout: 5) { try chooseSource(app, "Callback Probe") }

        let shelf = app.buttons["Probe Shelf"].firstMatch
        guard shelf.waitForExistence(timeout: 30) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "browse-tree"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("the browse tab drew no section chip")
            return
        }
        XCTAssertTrue(app.buttons["Probe Second"].firstMatch.exists,
                      "a source with two sections offered one chip")

        // The first section's comic: a chip row over an empty list is a section
        // that did not load.
        func waitForComic(_ title: String) -> Bool {
            let text = app.staticTexts[title].firstMatch
            let link = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
            let deadline = Date().addingTimeInterval(30)
            repeat {
                if text.exists || link.exists { return true }
                Thread.sleep(forTimeInterval: 0.2)
            } while Date() < deadline
            return false
        }
        let comicShown = waitForComic("Probe Comic")
        if !comicShown {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "browse-first-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(comicShown, "the first section loaded no comic")

        // Switching sections has to change the list, not only the selection.
        let second = app.buttons["Probe Second"].firstMatch
        // The chip row scrolls sideways: at large text the second chip starts
        // outside the viewport, and tapping it there is not possible.
        XCTAssertTrue(scrollToHittable(app, second, horizontal: true),
                      "the second section chip never became tappable")
        second.tap()
        let otherShown = waitForComic("Probe Other")
        if !otherShown {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "browse-second-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(otherShown, "switching sections did not load the other section")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "browse-sections"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// 资源库 is the hub: 全源搜索, 书库, 视频, 下载 are its entries.
    ///
    /// The 全源搜索 entry has to land in 全部源 rather than one source, because
    /// a search screen that silently searches one source is not what the entry
    /// promised.
    func testLibraryHubReachesItsEntries() throws {
        let app = launch()
        tab(app, "资源库")

        for id in ["library.searchAll", "library.shelf", "library.video", "library.downloads"] {
            let action = try libraryAction(app, id)
            XCTAssertTrue(action.exists && action.isHittable, "资源库 has no tappable \(id)")
        }

        try libraryAction(app, "library.searchAll", returningUp: true).tap()
        // A client with no sources has nothing to search: the screen says so
        // instead of drawing a field. That is the empty case, not a broken
        // entry. The seeded CI run requires the fixture to be present.
        if !element(app, "search.field").waitForExistence(timeout: 20) {
            if app.staticTexts["没有可用的漫画源"].exists {
                throw BehaviorFailure("no sources seeded: run scripts/seed-simulator.sh first")
            }
            XCTFail("全源搜索 opened nothing to type in")
        }
        // 全部源 is the scope the entry promises.
        XCTAssertTrue(app.buttons["全部源"].waitForExistence(timeout: 10),
                      "全源搜索 did not offer 全部源")
    }

    /// The video path end to end: a provider answers, the client asks where the
    /// episode plays, and the engine decodes the bytes.
    ///
    /// The clip comes from the runner on loopback, and that server refuses the
    /// request unless it carries the `Referer` the source declared. So a passing
    /// case is evidence for three things at once: `video.loadPlay` reached the
    /// client, the headers travelled to the engine, and the picture decoded. A
    /// duration only exists once frames are being produced, which is why the
    /// assertion waits for it rather than for the player screen opening.
    func testVideoPlaysTheSourcesClip() throws {
        let server = try LocalImageServer()
        try server.start()
        addTeardownBlock { server.stop() }

        let app = launch()
        try openVideo(app)

        // The tab opens on 本机; the provider search is the other segment.
        let online = app.buttons["在线源"].firstMatch
        if online.waitForExistence(timeout: 10) { online.tap() }
        let picker = element(app, "video.source")
        guard picker.waitForExistence(timeout: 20) else {
            throw BehaviorFailure("the 视频 tab has no source picker")
        }
        picker.tap()
        let provider = app.buttons["Video Probe"].firstMatch
        guard provider.waitForExistence(timeout: 10) else {
            throw BehaviorFailure("the video fixture is not seeded: run scripts/seed-simulator.sh")
        }
        provider.tap()

        let field = element(app, "video.query")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the 视频 tab has no field")
        field.tap()
        field.typeText("probe")
        app.typeText("\n")

        // The 30 s clip, not the 10 s one: this case reads the clock, waits four
        // seconds and reads it again, and a 10 s clip has reached its end by the
        // second reading - the picture then reports 10 s twice and the case
        // fails for having run out of clip rather than for being broken.
        let card = firstElement(app, containing: "Probe Resume")
        guard card.waitForExistence(timeout: 60) else {
            throw BehaviorFailure("the video fixture did not answer search")
        }
        card.tap()

        let episode = firstElement(app, containing: "Episode 1")
        XCTAssertTrue(episode.waitForExistence(timeout: 30), "the detail page lists no episode")
        episode.tap()

        // Three different failures used to share one message: the detail page
        // refused the play answer, the player never opened, or it opened and drew
        // nothing. Waiting for either of the first two says which one happened.
        let player = element(app, "video.close")
        let refused = element(app, "video.failure")
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline, !player.exists, !refused.exists {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(player.exists || refused.exists,
                      "tapping the episode did nothing: neither a player nor a refusal appeared")
        XCTAssertFalse(refused.exists, "the detail page refused to open a player")
        // 关闭 lives in the navigation bar, so it is there whether or not the
        // transport bar has auto-hidden: this asks "did the screen open", nothing
        // about playback.
        XCTAssertTrue(player.exists, "the player screen never opened")
        let duration = element(app, "video.duration")
        XCTAssertTrue(duration.waitForExistence(timeout: 90),
                      "no duration: \(server.clipSummary())")
        XCTAssertTrue(waitForSectionChrome(app, "资源库", visible: false), "the root navigation stayed exposed behind the player")
        XCTAssertTrue(seekControlPresent(app), "seek, transport and options should be present with the player")

        // A duration exists as soon as decoding starts, even if the picture then
        // stalls on its first frame. The element's value is the engine's own
        // clock, so two reads a few seconds apart say whether frames advance.
        // This is what an engine upgrade has to keep working.
        func seconds(_ clock: String) -> Int? {
            let parts = clock.split(separator: ":").compactMap { Int($0) }
            guard !parts.isEmpty, parts.count == clock.split(separator: ":").count else { return nil }
            return parts.reduce(0) { $0 * 60 + $1 }
        }
        let first = seconds(duration.value as? String ?? "")
        Thread.sleep(forTimeInterval: 4)
        // The transport bar may have hidden itself; a tap on the picture brings
        // it back without pausing.
        if !duration.exists { app.windows.firstMatch.tap() }
        XCTAssertTrue(duration.waitForExistence(timeout: 10), "the transport did not come back")
        let second = seconds(duration.value as? String ?? "")
        XCTAssertNotNil(first, "the clock was not readable: \(String(describing: duration.value))")
        XCTAssertNotNil(second, "the clock was not readable: \(String(describing: duration.value))")
        if let first, let second {
            XCTAssertGreaterThan(second, first,
                                 "the picture did not advance: \(first)s then \(second)s")
        }

        let seek = app.sliders["video.seek"]
        XCTAssertTrue(seek.waitForExistence(timeout: 10))
        XCTAssertEqual(seek.label, "播放进度")
        let transport = app.buttons["video.playPause"]
        transport.tap()
        let paused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "播放"), object: transport)
        XCTAssertEqual(XCTWaiter.wait(for: [paused], timeout: 10), .completed)
        let length = try XCTUnwrap(seconds(duration.label))
        let start = try XCTUnwrap(seconds(duration.value as? String ?? ""))
        guard length > 0 else { throw BehaviorFailure("Video duration must be positive") }
        // The slider's accessibility increments are ten seconds. Drag the thumb
        // directly to 70% and check playback against the independent engine clock.
        let goal = 0.7
        let thumb = seek.coordinate(withNormalizedOffset: CGVector(dx: CGFloat(start) / CGFloat(length), dy: 0.5))
        let target = seek.coordinate(withNormalizedOffset: CGVector(dx: CGFloat(goal), dy: 0.5))
        thumb.press(forDuration: 0.2, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.2)
        let expected = Double(length) * goal
        let seekDeadline = Date().addingTimeInterval(10)
        while Date() < seekDeadline {
            if let actual = seconds(duration.value as? String ?? ""),
               abs(Double(actual) - expected) <= 2 {
                print("NK_VIDEO_SEEK start=\(start) target=\(expected) actual=\(actual)")
                player.tap()
                XCTAssertTrue(player.waitForNonExistence(timeout: 15))
                XCTAssertTrue(waitForSectionChrome(app, "资源库", visible: true), "closing the player did not restore navigation")
                return
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTFail("Scrub from \(start)s to \(expected)s left the player clock at \(String(describing: duration.value))")
    }

    private func seekControlPresent(_ app: XCUIApplication) -> Bool {
        app.sliders["video.seek"].exists && app.buttons["video.playPause"].exists
            && app.buttons["video.back15"].exists && app.buttons["video.forward15"].exists
            && app.buttons["video.speed"].exists && app.buttons["video.danmaku"].exists
    }

    /// Opens one of the loopback probe videos and its only episode.
    private func openProbe(_ app: XCUIApplication, title: String, fromSearchTab: Bool = false) throws {
        if fromSearchTab {
            tab(app, "搜索")
            let video = app.buttons["搜索视频"].firstMatch
            XCTAssertTrue(video.waitForExistence(timeout: 20))
            video.tap()
        } else {
            try openVideo(app)
        }
        let online = app.buttons["在线源"].firstMatch
        if online.waitForExistence(timeout: 10) { online.tap() }
        let picker = element(app, "video.source")
        guard picker.waitForExistence(timeout: 20) else {
            throw BehaviorFailure("the 视频 tab has no source picker")
        }
        picker.tap()
        // First launch after an install reads the seed while Core is still
        // starting; 10 s was not enough on a run of 2026-11-07 and the case
        // skipped with the source present all along.
        let provider = app.buttons["Video Probe"].firstMatch
        guard provider.waitForExistence(timeout: 60) else {
            throw BehaviorFailure("the video fixture is not seeded: run scripts/seed-simulator.sh")
        }
        provider.tap()
        let field = element(app, "video.query")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the 视频 tab has no field")
        type("probe", into: field, in: app)
        app.typeText("\n")
        let card = firstElement(app, containing: title)
        XCTAssertTrue(card.waitForExistence(timeout: 60), "Video Probe returned no \(title)")
        card.tap()
        let episode = firstElement(app, containing: "Episode 1")
        XCTAssertTrue(episode.waitForExistence(timeout: 30), "the detail page lists no episode")
        episode.tap()
    }

    /// The duration element lives in the transport bar, which auto-hides. A
    /// relaunched app can therefore open a playing picture with no visible
    /// clock; a tap on the picture brings it back without pausing.
    private func showClock(_ app: XCUIApplication) -> Bool {
        let duration = element(app, "video.duration")
        if duration.exists { return true }
        app.windows.firstMatch.tap()
        return duration.waitForExistence(timeout: 20)
    }

    /// The start position the client handed the engine, from the hidden
    /// diagnostic line. Unlike a clock reading taken later, this is the resume
    /// decision itself.
    private func requestedStart(_ app: XCUIApplication) -> Double? {
        let line = app.descendants(matching: .any)
            .matching(identifier: "video.diagnostic").firstMatch
        guard line.waitForExistence(timeout: 10) else { return nil }
        guard let range = line.label.range(of: "start=") else { return nil }
        return Double(line.label[range.upperBound...].split(separator: " ").first ?? "")
    }

    /// Seconds shown by the engine clock on the duration element's value.
    private func playedSeconds(_ app: XCUIApplication) -> Int? {
        let clock = element(app, "video.duration").value as? String ?? ""
        let parts = clock.split(separator: ":")
        let numbers = parts.compactMap { Int($0) }
        guard !numbers.isEmpty, numbers.count == parts.count else { return nil }
        return numbers.reduce(0) { $0 * 60 + $1 }
    }

    private func recordProbeVideoProgress(_ app: XCUIApplication, server: LocalImageServer,
                                          fromSearchTab: Bool = false, duration: String = "0:30") throws -> Int {
        try openProbe(app, title: "Probe Resume", fromSearchTab: fromSearchTab)
        XCTAssertTrue(element(app, "video.close").waitForExistence(timeout: 60), server.clipSummary())
        XCTAssertTrue(showClock(app), server.clipSummary())
        XCTAssertTrue(app.staticTexts[duration].waitForExistence(timeout: 10), server.clipSummary())
        let deadline = Date().addingTimeInterval(45)
        var saved: Int?
        while Date() < deadline {
            if let seconds = playedSeconds(app), seconds >= 7 { saved = seconds; break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        let seconds = try XCTUnwrap(saved, "the picture never reached 7 s: \(server.clipSummary())")
        let close = element(app, "video.close")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10))
        return seconds
    }

    private func waitForValue(_ control: XCUIElement, _ value: String, line: UInt = #line) {
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: control)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed, "Expected \(value) on \(control)", line: line)
    }

    private func chooseTideSetting(_ app: XCUIApplication, _ id: String, _ value: String) {
        let control = app.buttons[id].firstMatch
        XCTAssertTrue(scrollToHittable(app, control))
        control.tap()
        let option = app.buttons[value].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 8))
        option.tap()
        waitForValue(control, value)
    }

    func testSearchKeepsDraftsAndLinksOutOfOtherSourcesAndHistory() throws {
        let server = try LocalImageServer()
        try server.start()
        addTeardownBlock { server.releasePrivacyRequest(); server.stop() }
        let app = launch(environment: ["NK_SEARCH_HISTORY_FILE": "privacy-\(UUID()).json",
                                       "NK_SEARCH_TEST_MARKER": "nk-privacy-delay", "NK_SEARCH_TEST_PORT": "18731"])
        tab(app, "搜索")
        try chooseSource(app, "Callback Probe")
        let field = app.textFields["search.field"].firstMatch
        let allMedia = app.buttons["tide.search.全部"].firstMatch
        let comics = app.buttons["tide.search.漫画"].firstMatch
        let linkNotice = app.staticTexts["search.linkNotice"].firstMatch
        let callbackHit = app.buttons["tide.hit.comic.callback_probe/1"].firstMatch
        func clear() { app.buttons["search.clear"].firstMatch.tap() }
        func counts() -> [String: Int] {
            Dictionary(grouping: server.searchPrivacyEvents(), by: { $0 }).mapValues(\.count)
        }
        func eventCount(_ name: String) -> Int { counts()[name] ?? 0 }
        func waitFor(_ condition: @escaping () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(8)
            repeat {
                if condition() { return true }
                Thread.sleep(forTimeInterval: 0.1)
            } while Date() < deadline
            return condition()
        }
        func notice(_ text: String) {
            XCTAssertTrue(linkNotice.waitForExistence(timeout: 20))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: linkNotice)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
        }

        type("nk-privacy-draft", into: field, in: app)
        app.buttons["全部源"].firstMatch.tap()
        allMedia.tap()
        XCTAssertTrue(allMedia.isSelected)
        XCTAssertEqual(field.value as? String, "nk-privacy-draft")
        XCTAssertFalse(callbackHit.exists)
        XCTAssertTrue(server.searchPrivacyEvents().isEmpty, "Draft was sent before submission")
        clear()

        type("https://nk-foreign.example/comic/1?token=nk-privacy-unowned\n", into: field, in: app)
        notice("无法打开此链接")
        XCTAssertTrue(server.searchPrivacyEvents().isEmpty, "An unowned link became a keyword search")
        comics.tap()
        XCTAssertTrue(comics.isSelected)
        XCTAssertTrue(linkNotice.waitForNonExistence(timeout: 10))
        clear()

        type("https://nk-owned.example/not-a-comic?token=nk-privacy-unrecognised\n", into: field, in: app)
        notice("无法打开此链接")
        clear()
        type("https://nk-owned.example/throw?tag=nk-privacy-parse-error\n", into: field, in: app)
        notice("无法打开此链接")
        XCTAssertTrue(waitFor { eventCount("owner") == 2 }, "Parser failure did not stay on the owner lookup")
        clear()
        type("https://nk-owned.example/comic/owned?token=nk-privacy-owned\n", into: field, in: app)
        let owned = app.navigationBars["Owned Probe Comic"].firstMatch
        XCTAssertTrue(owned.waitForExistence(timeout: 30))
        owned.buttons.firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        clear()
        XCTAssertFalse(app.staticTexts["最近搜索"].exists, "Links or drafts were saved as search history")
        XCTAssertEqual(counts(), ["owner": 3])

        allMedia.tap()
        for address in ["nas:8080/p?tag=nk-privacy-synthetic", "reader@nas:8080/p?tag=nk-privacy-synthetic",
                        "nk-owned。example/p?tag=nk-privacy-synthetic", "nk-owned.example/a b?tag=nk-privacy-synthetic", "nk-owned.example/p?q=a b&tag=nk-privacy-synthetic",
                        "reader@nk-owned.example/p?tag=nk-privacy-synthetic", "nk.xn--fiqs8s/p?tag=nk-privacy-synthetic"] {
            type(address + "\n", into: field, in: app)
            notice("无法打开此链接")
            clear()
            XCTAssertTrue(linkNotice.waitForNonExistence(timeout: 10))
            XCTAssertFalse(app.staticTexts["最近搜索"].exists)
        }
        XCTAssertEqual(counts(), ["owner": 4])
        type("nk-privacy-keyword\n", into: field, in: app)
        XCTAssertTrue(callbackHit.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["tide.hit.novel.novel_probe/n1"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["tide.hit.video.video_probe/clip"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(waitFor { eventCount("second/keyword") == 1 })
        XCTAssertEqual(counts(), ["owner": 4, "comic/keyword": 1, "novel/keyword": 1,
                                  "video/keyword": 1, "second/keyword": 1])
        clear()
        let recent = app.buttons["nk-privacy-keyword"].firstMatch
        XCTAssertTrue(scrollToHittable(app, recent))
        recent.tap()
        XCTAssertTrue(callbackHit.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["tide.hit.novel.novel_probe/n1"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["tide.hit.video.video_probe/clip"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(waitFor { eventCount("second/keyword") == 2 })
        XCTAssertTrue(callbackHit.exists)
        XCTAssertEqual(counts(), ["owner": 4, "comic/keyword": 2, "novel/keyword": 2,
                                  "video/keyword": 2, "second/keyword": 2])
        clear()

        comics.tap()
        let current = app.buttons["当前源"].firstMatch
        XCTAssertTrue(waitFor { current.exists && current.isHittable })
        current.tap()
        try chooseSource(app, "Callback Probe")
        let single = app.buttons["search.hit.callback_probe/1"].firstMatch
        type("nk-privacy-keyword\n", into: field, in: app)
        XCTAssertTrue(single.waitForExistence(timeout: 20))
        XCTAssertEqual(eventCount("comic/keyword"), 3)
        clear()
        XCTAssertTrue(single.waitForNonExistence(timeout: 10))
        func release(_ event: String, _ count: Int) {
            server.releasePrivacyRequest()
            XCTAssertTrue(waitFor { eventCount(event + "/released") == count })
            let client = event == "owner/delay" ? "client/owner" : "client/comic"
            let expected = event == "comic/delay" && count >= 2 ? count + 1 : count
            XCTAssertTrue(waitFor { eventCount(client) == expected }, "Client did not settle after \(event)")
        }
        for phase in 1...3 {
            type("https://nk-owned.example/held/comic/owned?tag=nk-privacy-delay-\(phase)\n", into: field, in: app)
            XCTAssertTrue(waitFor { eventCount("owner/delay") == phase })
            if phase == 1 { clear(); type("nk-privacy-draft-after", into: field, in: app) }
            if phase == 2 { try chooseSource(app, "Privacy Probe") }
            if phase == 3 { tab(app, "我的") }
            release("owner/delay", phase)
            if phase == 3 { tab(app, "搜索") }
            XCTAssertTrue(field.waitForExistence(timeout: 15))
            XCTAssertTrue(linkNotice.waitForNonExistence(timeout: 10))
            XCTAssertFalse(owned.exists || single.exists)
            if app.buttons["search.clear"].firstMatch.exists { clear() }
            if phase == 2 { try chooseSource(app, "Callback Probe") }
        }
        type("nk-privacy-delay\n", into: field, in: app)
        XCTAssertTrue(waitFor { eventCount("comic/delay") == 1 })
        clear()
        type("nk-privacy-draft-after", into: field, in: app)
        release("comic/delay", 1)
        XCTAssertFalse(single.exists, "A cancelled delayed response populated the screen")
        XCTAssertEqual(eventCount("comic/delay"), 1)
        XCTAssertEqual(eventCount("owner"), 4)
        clear()

        type("nk-privacy-delay\n", into: field, in: app)
        XCTAssertTrue(waitFor { eventCount("comic/delay") == 2 })
        try chooseSource(app, "Privacy Probe")
        release("comic/delay", 2)
        XCTAssertTrue(waitFor { eventCount("second/delay") == 1 })
        XCTAssertTrue(element(app, "search.empty").waitForExistence(timeout: 15))
        XCTAssertFalse(single.exists, "Old source response leaked after switching source")
        XCTAssertEqual(eventCount("comic/delay"), 2)
        XCTAssertEqual(eventCount("second/delay"), 1)
        XCTAssertEqual(eventCount("owner"), 4)

        try chooseSource(app, "Callback Probe")
        XCTAssertTrue(waitFor { eventCount("comic/delay") == 3 })
        tab(app, "我的")
        release("comic/delay", 3)
        tab(app, "搜索")
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertFalse(single.exists, "Response arrived after leaving the search tab")
        if app.buttons["search.clear"].firstMatch.exists { clear() }
        try chooseSource(app, "Callback Probe")
        type("nk-privacy-delay\n", into: field, in: app)
        XCTAssertTrue(waitFor { eventCount("comic/delay") == 4 })
        release("comic/delay", 4)
        XCTAssertTrue(single.waitForExistence(timeout: 20))
        clear()
        type("https://nk-owned.example/held/comic/owned?tag=nk-privacy-delay-positive\n", into: field, in: app)
        XCTAssertTrue(waitFor { eventCount("owner/delay") == 4 })
        release("owner/delay", 4)
        XCTAssertTrue(owned.waitForExistence(timeout: 20))
        app.terminate()
        app.launch()
        tab(app, "搜索")
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertEqual(counts(), ["owner": 4, "comic/keyword": 3, "novel/keyword": 2, "video/keyword": 2,
                                  "second/keyword": 2, "owner/delay": 4, "owner/delay/released": 4,
                                  "comic/delay": 4, "comic/delay/released": 4, "second/delay": 1,
                                  "client/owner": 4, "client/comic": 5])
        XCTAssertTrue(scrollToHittable(app, recent))
        XCTAssertFalse(app.buttons["nk-privacy-draft-after"].exists, "Draft entered history")
        for button in app.buttons.allElementsBoundByIndex {
            let label = button.label
            XCTAssertFalse(label.contains("token") || label.contains("[::1]") || label.contains("nk-owned") || label.contains("nk-privacy-synthetic"), "Link entered history: \(label)")
        }
    }

    func testTideSearchSizeAndNovelTimeline() throws {
        let app = launch()
        func preferences() {
            tab(app, "设置")
            let reading = app.buttons["settings.reading"].firstMatch
            XCTAssertTrue(scrollToHittable(app, reading))
            reading.tap()
            XCTAssertTrue(app.buttons["settings.bodySize"].waitForExistence(timeout: 10))
        }
        preferences()
        let size = app.buttons["settings.bodySize"].firstMatch
        let initial = try XCTUnwrap(size.value as? String)
        let enlarged = app.buttons["settings.novelLargeText"].firstMatch.value as? String == "开启"
        let points = initial == "24 pt" ? 16 : 24
        let choice = "\(points) pt"
        defer {
            app.terminate(); app.launch(); preferences()
            chooseTideSetting(app, "settings.bodySize", initial)
        }
        chooseTideSetting(app, "settings.bodySize", choice)
        app.terminate(); app.launch(); preferences()
        waitForValue(size, choice)
        tab(app, "搜索")
        let all = app.buttons["tide.search.全部"]
        XCTAssertTrue(all.waitForExistence(timeout: 20))
        all.tap()
        type("tide\n", into: app.textFields["search.field"], in: app)
        let novel = app.buttons["tide.hit.novel.novel_probe/n1"]
        let video = app.buttons["tide.hit.video.video_probe/pair"]
        XCTAssertTrue(novel.waitForExistence(timeout: 30))
        XCTAssertTrue(video.waitForExistence(timeout: 30))
        XCTAssertTrue(novel.label.contains("搜索:tide"))
        app.buttons["tide.search.小说"].tap()
        XCTAssertTrue(video.waitForNonExistence(timeout: 10))
        XCTAssertTrue(scrollToHittable(app, novel))
        novel.tap()
        let chapter = app.buttons["novel.chapter.ch2"].firstMatch
        let font = app.staticTexts["novel.effectiveSize"]
        let paragraph = app.staticTexts["novel.paragraph.0"]
        for _ in 0..<2 {
            XCTAssertTrue(scrollToHittable(app, chapter))
            chapter.tap()
            XCTAssertTrue(font.waitForExistence(timeout: 20))
            XCTAssertEqual(font.label, "\(points + (enlarged ? 4 : 0)) pt")
            XCTAssertTrue(paragraph.waitForExistence(timeout: 15))
            XCTAssertTrue(paragraph.label.contains("塔顶有风"))
            XCTAssertTrue(waitForSectionChrome(app, "搜索", visible: false), "search reader left root navigation exposed")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(chapter.waitForExistence(timeout: 15))
            XCTAssertTrue(waitForSectionChrome(app, "搜索", visible: true), "search reader did not restore navigation")
            XCTAssertTrue(navigationSectionControl(app, "搜索").isSelected)
        }
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(novel.waitForExistence(timeout: 15))
        XCTAssertEqual(app.textFields["search.field"].value as? String, "tide")
        app.buttons["tide.search.漫画"].tap()
        XCTAssertTrue(novel.waitForNonExistence(timeout: 10))
        XCTAssertTrue(firstElement(app, containing: "Probe Comic").waitForExistence(timeout: 30))
        app.terminate(); app.launch()
        tab(app, "我的")
        app.buttons["mine.timeline"].tap()
        let timeline = app.navigationBars["全部记录"].firstMatch
        let row = app.buttons["rex.reading.novel.novel_probe.n1"].firstMatch
        XCTAssertTrue(timeline.waitForExistence(timeout: 15))
        XCTAssertTrue(scrollToHittable(app, row))
        XCTAssertTrue(row.label.contains("第二章"))
        XCTAssertTrue(navigationSectionControl(app, "我的").isSelected)

        func captureTimelineResume(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let historyTab = navigationSectionControl(app, "我的")
        let searchTab = navigationSectionControl(app, "搜索")
        row.tap()
        XCTAssertTrue(font.waitForExistence(timeout: 15))
        XCTAssertTrue(paragraph.waitForExistence(timeout: 15))
        XCTAssertTrue(paragraph.label.contains("塔顶有风"))
        XCTAssertTrue(waitForSectionChrome(app, "我的", visible: false), "timeline reader did not hide navigation")
        captureTimelineResume("timeline-resume-01-open")
        // Check continuously after the push settles, so a late navigation
        // lifecycle callback cannot reveal tabs between the two screenshots.
        let observationEnd = Date().addingTimeInterval(2)
        repeat {
            XCTAssertFalse(historyTab.exists && historyTab.isHittable, "History tab reappeared while reading")
            XCTAssertFalse(searchTab.exists && searchTab.isHittable, "Search tab reappeared while reading")
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < observationEnd
        XCTAssertTrue(paragraph.label.contains("塔顶有风"))
        captureTimelineResume("timeline-resume-02-still-reading")

        app.navigationBars["第二章 塔顶"].buttons.firstMatch.tap()
        XCTAssertTrue(timeline.waitForExistence(timeout: 15), "reader back did not return to the timeline")
        XCTAssertTrue(font.waitForNonExistence(timeout: 10))
        XCTAssertTrue(waitForSectionChrome(app, "我的", visible: true), "timeline reader did not restore navigation")
        XCTAssertTrue(navigationSectionControl(app, "我的").isSelected, "reader back changed the selected tab")
        XCTAssertTrue(row.isHittable)
        XCTAssertTrue(row.label.contains("第二章"))
        captureTimelineResume("timeline-resume-03-back")

        tab(app, "搜索")
        XCTAssertTrue(app.textFields["search.field"].waitForExistence(timeout: 15))
        XCTAssertTrue(navigationSectionControl(app, "搜索").isSelected)
        tab(app, "我的")
        XCTAssertTrue(timeline.waitForExistence(timeout: 15), "switching tabs discarded the timeline")
        XCTAssertTrue(navigationSectionControl(app, "我的").isSelected)
        XCTAssertTrue(row.isHittable)
        row.tap()
        XCTAssertTrue(paragraph.waitForExistence(timeout: 15))
        XCTAssertTrue(paragraph.label.contains("塔顶有风"))
        XCTAssertTrue(waitForSectionChrome(app, "我的", visible: false), "switching tabs broke timeline immersion")
        app.navigationBars["第二章 塔顶"].buttons.firstMatch.tap()
        XCTAssertTrue(timeline.waitForExistence(timeout: 15))
        XCTAssertTrue(waitForSectionChrome(app, "我的", visible: true))
        XCTAssertTrue(navigationSectionControl(app, "我的").isSelected)
    }

    func testTideVideoJumpNextAndResume() throws {
        let server = try LocalImageServer(resumePlaylist: "resume/discover.m3u8")
        try server.start()
        addTeardownBlock { server.stop() }
        let app = launch(diagnostic: true, environment: ["NK_SHELF_FILE": "tide-\(UUID()).json"])
        tab(app, "设置")
        let setting = app.buttons["settings.playbackRate"].firstMatch
        XCTAssertTrue(scrollToHittable(app, setting))
        let initial = try XCTUnwrap(setting.value as? String)
        let rate = initial == "1.25×" ? "1.5×" : "1.25×"
        defer {
            app.terminate(); app.launch(); tab(app, "设置")
            chooseTideSetting(app, "settings.playbackRate", initial)
        }
        chooseTideSetting(app, "settings.playbackRate", rate)
        app.terminate(); app.launch(); tab(app, "设置")
        XCTAssertTrue(scrollToHittable(app, setting))
        waitForValue(setting, rate)
        tab(app, "搜索")
        let filter = app.buttons["tide.search.视频"]
        XCTAssertTrue(filter.waitForExistence(timeout: 20))
        filter.tap()
        type("tide\n", into: app.textFields["search.field"], in: app)
        let hit = app.buttons["tide.hit.video.video_probe/pair"]
        XCTAssertTrue(hit.waitForExistence(timeout: 20))
        hit.tap()
        let first = app.buttons["video.episode.line1.ep1"].firstMatch
        XCTAssertTrue(scrollToHittable(app, first))
        first.tap()
        XCTAssertTrue(showClock(app), server.clipSummary())
        waitForValue(app.buttons["video.speed"], rate)
        func pause() {
            let toggle = app.buttons["video.playPause"]
            if toggle.label == "暂停" { toggle.tap() }
            let paused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "播放"), object: toggle)
            XCTAssertEqual(XCTWaiter.wait(for: [paused], timeout: 10), .completed)
        }
        func checkClock(_ expected: Int) throws {
            let deadline = Date().addingTimeInterval(12)
            while Date() < deadline {
                if let time = playedSeconds(app), abs(time - expected) <= 2 { return }
                Thread.sleep(forTimeInterval: 0.2)
            }
            let actual = try XCTUnwrap(playedSeconds(app))
            XCTAssertLessThanOrEqual(abs(actual - expected), 2)
        }
        pause()
        let start = try XCTUnwrap(playedSeconds(app))
        app.buttons["video.forward15"].tap()
        try checkClock(start + 15)
        app.buttons["video.back15"].tap()
        try checkClock(start)
        app.buttons["video.nextEpisode"].tap()
        XCTAssertTrue(app.navigationBars["Tide Two"].waitForExistence(timeout: 30))
        XCTAssertTrue(showClock(app))
        XCTAssertEqual(try XCTUnwrap(requestedStart(app)), 0, accuracy: 0.1)
        XCTAssertFalse(app.buttons["video.nextEpisode"].exists)
        pause()
        let nextStart = try XCTUnwrap(playedSeconds(app))
        app.buttons["video.forward15"].tap()
        try checkClock(nextStart + 15)
        let saved = try XCTUnwrap(playedSeconds(app))
        app.buttons["video.close"].tap()
        XCTAssertTrue(app.buttons["video.close"].waitForNonExistence(timeout: 15))
        let resumed = app.buttons.matching(NSPredicate(format: "label CONTAINS '继续播放' AND label CONTAINS 'Tide Two'")).firstMatch
        XCTAssertTrue(resumed.waitForExistence(timeout: 15))
        app.terminate(); app.launch(); tab(app, "我的")
        app.buttons["mine.timeline"].tap()
        let row = app.buttons["history.video.video_probe/pair"]
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertTrue(row.label.contains("Tide Two"))
        row.tap()
        XCTAssertTrue(app.navigationBars["Tide Two"].waitForExistence(timeout: 30))
        XCTAssertTrue(showClock(app))
        XCTAssertEqual(try XCTUnwrap(requestedStart(app)), Double(saved), accuracy: 2)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(playedSeconds(app)), saved - 2)
    }

    #if DEBUG && targetEnvironment(simulator)
    /// Parse only the fixed fields from the existing App window diagnostic.
    /// Missing, repeated and unknown values cannot count as device evidence.
    static func accessibilityState(_ app: XCUIApplication) throws -> (size: String, category: String, motion: String, system: String) {
        let matches = app.descendants(matching: .any).matching(identifier: "tide.window.diagnostic")
        guard matches.firstMatch.waitForExistence(timeout: 15), matches.count == 1 else {
            throw BehaviorFailure("Missing or ambiguous App accessibility diagnostic")
        }
        let tokens = matches.element.label.split(separator: " ")
        func field(_ key: String, allowed: [String]) throws -> String {
            let prefix = key + "="
            let values = tokens.filter { $0.hasPrefix(prefix) }
            guard values.count == 1, let token = values.first,
                  let value = allowed.first(where: { token.dropFirst(prefix.count) == $0 }) else {
                throw BehaviorFailure("Missing or invalid App accessibility field")
            }
            return value
        }
        let size = try field("dynamicType", allowed: ["xSmall", "small", "medium", "large", "xLarge", "xxLarge", "xxxLarge",
                                                      "accessibility1", "accessibility2", "accessibility3", "accessibility4", "accessibility5"])
        let category = try field("uiCategory", allowed: ["large", "accessibilityExtraLarge", "other"])
        let motion = try field("reduceMotion", allowed: ["on", "off"])
        let system = try field("systemMotion", allowed: ["on", "off"])
        guard motion == system else { throw BehaviorFailure("SwiftUI and UIKit disagree on Reduce Motion") }
        return (size, category, motion, system)
    }
    #endif

    func testResponsiveNavigationHasOneOwner() throws {
        try checkResponsiveNavigation(category: .large)
    }

    func testResponsiveNavigationHasOneOwnerAtAccessibilitySize() throws {
        try checkResponsiveNavigation(category: .accessibilityExtraLarge)
    }

    private func checkResponsiveNavigation(category: UIContentSizeCategory) throws {
        // Supply the category to the app. The runner may have a different size.
        let minimumHeight: CGFloat = category.isAccessibilityCategory ? 640 : 500
        let app = XCUIApplication()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", category.rawValue]
        #if DEBUG && targetEnvironment(simulator)
        app.launchEnvironment["NK_TIDE_WINDOW_DIAGNOSTIC"] = "1"
        #endif
        app.launch()
        let home = app.windows.containing(.button, identifier: "discover.edit").firstMatch
        guard home.waitForExistence(timeout: 20) else {
            navigationEvidence(app, name: "navigation-launch", message: "No foreground home window")
            throw BehaviorFailure("Missing window containing discover.edit")
        }
        let previousOrientation = restorableOrientation(home.frame)
        defer { XCUIDevice.shared.orientation = previousOrientation }
        let labels = ["精选", "搜索", "书架", "足迹", "设置"]
        func railButton(_ label: String) -> XCUIElement { app.buttons["tide.tab." + label].firstMatch }
        func visibleNativeNavigation() -> Int {
            let screen = app.frame
            let controls = app.radioButtons.allElementsBoundByIndex + app.tabBars.allElementsBoundByIndex
            return controls.filter { $0.exists && $0.frame.intersects(screen) && $0.isHittable }.count
        }
        func expectsRail(_ frame: CGRect) -> Bool { frame.width >= 620 && frame.height >= minimumHeight }
        func measureHome() -> CGRect {
            guard app.state == .runningForeground, home.exists else { return .zero }
            let frame = home.frame.intersection(app.frame)
            guard !frame.isNull, abs(frame.width - frame.height) > 10 else { return .zero }
            return frame
        }
        func navigationReady(_ frame: CGRect) -> Bool {
            if expectsRail(frame) {
                let settings = railButton("设置")
                return railButton("书架").exists && settings.exists && settings.isHittable
                    && visibleNativeNavigation() == 0
            }
            let featured = app.tabBars.buttons["精选"].firstMatch
            return !railButton("书架").exists && featured.exists && featured.isHittable
        }
        for (orientation, name) in [(UIDeviceOrientation.landscapeLeft, "landscape"), (.portrait, "portrait")] {
            let before = measureHome()
            let frame = rotateWindow(app, to: orientation, measure: measureHome, ready: navigationReady)
            let wide = expectsRail(frame)
            var info = "NK_NAV requested=\(name) actual=\(XCUIDevice.shared.orientation.rawValue) before=\(before) app=\(app.frame) content=\(frame) wide=\(wide)"
                + " requestedCategory=\(category.rawValue) minimumHeight=\(minimumHeight)"
            #if DEBUG && targetEnvironment(simulator)
            let observed = try Self.accessibilityState(app)
            info += " dynamicType=\(observed.size) uiCategory=\(observed.category) reduceMotion=\(observed.motion) systemMotion=\(observed.system)"
            // Accessibility Medium, Large and Extra Large map to AX1, AX2 and AX3.
            XCTAssertEqual(observed.category, category == .large ? "large" : "accessibilityExtraLarge", info)
            XCTAssertEqual(observed.size, category == .large ? "large" : "accessibility3", info)
            #endif
            print(info)
            navigationEvidence(app, name: "navigation-home-\(name)", message: info)
            XCTAssertTrue(navigationReady(frame), info)
            func action(_ label: String) -> XCUIElement {
                wide ? railButton(label) : app.tabBars.buttons[label].firstMatch
            }
            func verifyOwner() {
                if wide {
                    XCTAssertEqual(visibleNativeNavigation(), 0, "wide window must show only the rail")
                }
                // A tab bar container can be non-hittable while its buttons are live.
                let bars = app.tabBars.allElementsBoundByIndex.filter { bar in
                    bar.exists && bar.frame.intersects(app.frame)
                        && (bar.isHittable || bar.buttons.allElementsBoundByIndex.contains { $0.isHittable })
                }
                XCTAssertEqual(bars.count, wide ? 0 : 1, info)
                for label in labels {
                    let rails = app.buttons.matching(identifier: "tide.tab." + label)
                    XCTAssertEqual(rails.count, wide ? 1 : 0, "Unexpected rail count for \(label) in \(info)")
                    let button = action(label)
                    XCTAssertTrue(button.exists && button.isEnabled && button.isHittable, "Unavailable action \(label) in \(info)")
                }
            }
            func verifyHomeBrand() {
                let mark = visibleBrand(app)
                XCTAssertEqual(mark.identifier, wide ? "tide.rail.brand" : "tide.brand")
                XCTAssertLessThan(mark.frame.maxX, app.buttons["discover.edit"].firstMatch.frame.minX)
            }
            verifyOwner()
            verifyHomeBrand()
            action("书架").tap()
            let shelfReady = app.staticTexts["tide.shelf.title"].waitForExistence(timeout: 15)
            navigationEvidence(app, name: "navigation-shelf-\(name)", message: info)
            XCTAssertTrue(shelfReady)
            verifyOwner()
            if wide {
                let shelfMark = visibleBrand(app)
                XCTAssertLessThan(shelfMark.frame.maxX, app.staticTexts["tide.shelf.title"].frame.minX)
            }
            action("精选").tap()
            let returned = app.buttons["discover.edit"].waitForExistence(timeout: 15)
            navigationEvidence(app, name: "navigation-return-\(name)", message: info)
            XCTAssertTrue(returned)
            verifyOwner()
            verifyHomeBrand()
            #if DEBUG && targetEnvironment(simulator)
            let returnedState = try Self.accessibilityState(app)
            XCTAssertEqual(returnedState.size, observed.size)
            XCTAssertEqual(returnedState.category, observed.category)
            XCTAssertEqual(returnedState.motion, observed.motion)
            #else
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "single-navigation-\(name)"
            shot.lifetime = .keepAlways
            add(shot)
            #endif
        }
    }

    func testDetailToolbarSurvivesWindowResizeAndReturns() throws {
        let app = launch()
        let original = restorableOrientation(app.windows.firstMatch.frame)
        defer { XCUIDevice.shared.orientation = original }
        try openBrowse(app)
        try chooseSource(app, "Callback Probe")
        let section = app.buttons["Probe Shelf"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 30))
        XCTAssertTrue(scrollToHittable(app, section, horizontal: true))
        section.tap()
        let card = app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS 'Probe Comic'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60))
        card.tap()
        let detail = app.navigationBars["Probe Comic"].firstMatch
        let download = app.descendants(matching: .any).matching(identifier: "detail.download").firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 30))
        XCTAssertTrue(download.waitForExistence(timeout: 15))
        XCTAssertTrue(download.isHittable)
        let back = detail.buttons.element(boundBy: 0)
        XCTAssertTrue(back.exists && back.isHittable)

        rotateWindow(app, to: original.isLandscape ? .portrait : .landscapeLeft)
        XCTAssertTrue(detail.waitForExistence(timeout: 15), "detail navigation was rebuilt or hidden after resize")
        XCTAssertTrue(download.waitForExistence(timeout: 15), "download toolbar item disappeared after resize")
        XCTAssertTrue(download.isHittable)
        let returned = detail.buttons.element(boundBy: 0)
        XCTAssertTrue(returned.exists && returned.isHittable, "back item is missing after resize")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "detail-toolbar-after-resize"
        shot.lifetime = .keepAlways
        add(shot)
        returned.tap()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 15), "resized detail could not return")
        XCTAssertTrue(app.navigationBars["浏览"].waitForExistence(timeout: 15), "return did not reach the browse screen")
    }

    @MainActor func testTopChromeClearsWindowControls() throws {
        let app = XCUIApplication()
        app.launchEnvironment["NK_TIDE_WINDOW_DIAGNOSTIC"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["discover.edit"].waitForExistence(timeout: 20))
        let brand = visibleBrand(app)
        let diagnostic = app.descendants(matching: .any).matching(identifier: "tide.window.diagnostic").firstMatch
        XCTAssertTrue(diagnostic.waitForExistence(timeout: 10), "window layout diagnostic missing")
        let info = diagnostic.label
        print("NK_TIDE_WINDOW=\(info)")
        let diagnosticAttachment = XCTAttachment(string: info)
        diagnosticAttachment.name = "window-controls-layout"
        diagnosticAttachment.lifetime = .keepAlways
        add(diagnosticAttachment)
        let edit = app.buttons["discover.edit"].firstMatch
        let browse = app.buttons["discover.browse"].firstMatch
        let search = app.buttons["discover.search"].firstMatch
        XCTAssertTrue(edit.exists && browse.exists && search.exists)
        XCTAssertTrue(edit.isHittable && browse.isHittable && search.isHittable)
        for field in ["screen=", "windowFrame=", "windowSafeTop=", "layoutWindow=", "clearance="] {
            XCTAssertTrue(info.contains(field), "missing \(field) in window diagnostic: \(info)")
        }
        let appFrame = app.frame
        let screen = UIScreen.main.bounds.size
        let sameScreen = (abs(appFrame.width - screen.width) <= 2 && abs(appFrame.height - screen.height) <= 2)
            || (abs(appFrame.width - screen.height) <= 2 && abs(appFrame.height - screen.width) <= 2)
        // The expected window state comes from the UI runner's independent
        // window bounds, not from the app's diagnostic or compensation value.
        let expectsWindowControls = ProcessInfo.processInfo.isiOSAppOnMac || !sameScreen
        func localTop(_ control: XCUIElement) -> CGFloat { control.frame.minY - appFrame.minY }
        let trafficLights = CGRect(x: appFrame.minX + 20, y: appFrame.minY + 21, width: 42, height: 22)
        if expectsWindowControls {
            XCTAssertFalse(info.contains("clearance=0.0 "), "windowed frame received no top clearance: \(info)")
            // Traffic lights sit outside UIKit's top safe area. XCUI reports
            // global coordinates for a floating window whose origin is non-zero.
            for control in [brand, edit, browse, search] {
                XCTAssertGreaterThanOrEqual(localTop(control), 32, "window controls overlap \(control.identifier): localY=\(localTop(control)), frame=\(appFrame), \(info)")
                XCTAssertTrue(control.frame.intersects(appFrame))
                XCTAssertFalse(control.frame.intersects(trafficLights), "Window controls cover \(control.identifier)")
            }
            let homeShot = XCTAttachment(screenshot: app.screenshot())
            homeShot.name = "window-controls-home"
            homeShot.lifetime = .keepAlways
            add(homeShot)
            tab(app, "资源库")
            let shelfTitle = app.staticTexts["tide.shelf.title"].firstMatch
            XCTAssertTrue(shelfTitle.waitForExistence(timeout: 15))
            XCTAssertGreaterThanOrEqual(localTop(shelfTitle), 32, "window controls overlap the shelf title: localY=\(localTop(shelfTitle)), frame=\(appFrame), \(info)")
            XCTAssertFalse(shelfTitle.frame.intersects(trafficLights))
            XCTAssertTrue(shelfTitle.isHittable)
            if app.buttons["tide.tab.书架"].firstMatch.exists {
                let shelfBrand = visibleBrand(app)
                XCTAssertFalse(shelfBrand.frame.intersects(trafficLights))
            }
            let shelfShot = XCTAttachment(screenshot: app.screenshot())
            shelfShot.name = "window-controls-shelf"
            shelfShot.lifetime = .keepAlways
            add(shelfShot)
        } else {
            XCTAssertTrue(info.contains("clearance=0.0 "), "unsupported extra clearance for full-screen window: \(info)")
        }
    }

    /// Run on the simulator prepared by scripts/seed-visual-comparison.py.
    @MainActor func testVisualComparison() throws {
        let orientation = ProcessInfo.processInfo.environment["NK_VISUAL_ORIENTATION"]
        let landscape = orientation.map { $0 == "landscape" } ?? (UIDevice.current.userInterfaceIdiom == .pad)
        let server = try LocalImageServer()
        try server.start()
        addTeardownBlock { server.stop() }
        let bannerURL = try XCTUnwrap(URL(string: "http://127.0.0.1:18731/visual-coast.jpg"))
        let banner = try XCTUnwrap(UIImage(data: try Data(contentsOf: bannerURL)))
        XCTAssertEqual(banner.size, CGSize(width: 1600, height: 900))
        for index in 1...8 {
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:18731/visual-cover-\(index).jpg"))
            let image = try XCTUnwrap(UIImage(data: try Data(contentsOf: url)))
            XCTAssertEqual(image.size, CGSize(width: 480, height: 680))
        }
        let app = launch()
        let previousOrientation = restorableOrientation(app.windows.firstMatch.frame)
        if orientation != "current" { rotateWindow(app, to: landscape ? .landscapeLeft : .portrait) }
        defer { if orientation != "current" { XCUIDevice.shared.orientation = previousOrientation } }
        func require(_ item: XCUIElement, line: UInt = #line) {
            XCTAssertTrue(item.waitForExistence(timeout: 30), "Missing \(item)", line: line)
        }
        func selectProfile(_ name: String) {
            tab(app, "我的")
            require(app.buttons["mine.switchInterface"])
            if !app.staticTexts[name].exists {
                openLibraryProfiles(app)
                let profile = app.buttons["profile." + name]
                require(profile)
                profile.tap()
                XCTAssertTrue(app.buttons["profile.create"].waitForNonExistence(timeout: 30))
                tab(app, "我的")
            }
            require(app.staticTexts[name])
        }
        func capture(_ name: String, on screen: String) {
            require(screenAnchor(app, screen))
            // Wait for navigation and asynchronous artwork to settle on the actual display.
            var previous = app.screenshot().pngRepresentation
            let deadline = Date().addingTimeInterval(12)
            repeat {
                Thread.sleep(forTimeInterval: 0.4)
                let screenshot = app.screenshot()
                let data = screenshot.pngRepresentation
                if data == previous {
                    let attachment = XCTAttachment(screenshot: screenshot)
                    attachment.name = "visual-" + name
                    attachment.lifetime = .keepAlways
                    add(attachment)
                    return
                }
                previous = data
            } while Date() < deadline
            XCTFail("\(screen) did not settle for visual-\(name)")
        }

        selectProfile("空白环境")
        tab(app, "发现")
        let empty = app.staticTexts.matching(NSPredicate(
            format: "label == %@ OR identifier == %@", "启用漫画源或小说源后，这里会显示推荐作品。", "discover.start"
        )).firstMatch
        require(empty)
        let coast = app.images["tide.coast"]
        require(coast)
        XCTAssertGreaterThan(coast.frame.width, 200)
        let fixtureKey = ["comic", "visual_archive", "1"].joined(separator: ".")
        let reading = app.buttons["rex.reading.\(fixtureKey)"].firstMatch
        XCTAssertFalse(reading.exists)
        capture("empty", on: "发现")

        selectProfile("山海书房")
        app.terminate()
        app.launch()
        tab(app, "发现")
        let headings = ["discover.resume", "discover.featured"].map {
            app.staticTexts[$0].firstMatch
        }
        for heading in headings {
            require(heading)
            XCTAssertGreaterThan(heading.frame.height, 0)
        }
        XCTAssertLessThan(headings[0].frame.maxY, headings[1].frame.minY)
        XCTAssertGreaterThan(headings[1].frame.minY, headings[0].frame.maxY + 44)
        XCTAssertTrue(headings[0].isHittable, "Discover must be at the top for capture")
        let watching = app.buttons["rex.continueWatching.row.visual_cinema/ridge"].firstMatch
        require(reading)
        require(watching)
        func checkResumeFrames() {
            let upper = headings[0].frame.maxY
            let lower = headings[1].frame.minY
            let left = reading.frame
            let right = watching.frame
            print("NK_RESUME_FRAMES upper=\(upper) lower=\(lower) reading=\(left) watching=\(right)")
            XCTAssertEqual(left.minY, right.minY, accuracy: 3)
            XCTAssertGreaterThan(right.minX, left.minX)
            XCTAssertLessThanOrEqual(left.maxX, right.minX, "Resume controls overlap horizontally")
            // Test each button against its neighbours, independently of the
            // other cover's aspect ratio and the user's caption text size.
            for frame in [left, right] {
                XCTAssertGreaterThanOrEqual(frame.minY, upper, "Resume action covers its section heading")
                XCTAssertLessThanOrEqual(frame.maxY, lower, "Resume action reaches into featured picks")
                XCTAssertGreaterThanOrEqual(frame.height, 44)
            }
        }
        checkResumeFrames()
        XCTAssertTrue(reading.isEnabled && reading.label.contains("第 3 页"), reading.label)
        XCTAssertTrue(watching.label.contains("0:12") && watching.label.contains("第一集"), watching.label)
        // Artwork, caption and badge share a single spoken label per work.
        for token in ["潮汐来信", "第 3 页"] {
            XCTAssertEqual(reading.label.components(separatedBy: token).count - 1, 1, reading.label)
        }
        for token in ["山脊以北", "0:12"] {
            XCTAssertEqual(watching.label.components(separatedBy: token).count - 1, 1, watching.label)
        }
        let hero = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                   "潮汐来信", "查看详情")).firstMatch
        require(hero)
        if orientation != "current" { XCTAssertEqual(app.frame.width > app.frame.height, landscape) }
        let pad = app.frame.width >= 620 && app.frame.height >= 500
        XCTAssertTrue(hero.isHittable)
        _ = visibleBrand(app)
        let headline = app.staticTexts["tide.hero.title"].firstMatch
        require(headline)
        XCTAssertEqual(headline.label, "潮汐来信")
        XCTAssertTrue(headline.isHittable)
        let summary = app.staticTexts["tide.hero.summary"].firstMatch
        if pad {
            require(summary)
            XCTAssertTrue(summary.label.contains("未寄出的信"))
            XCTAssertTrue(summary.isHittable)
            XCTAssertLessThan(headline.frame.maxY, summary.frame.minY)
            XCTAssertLessThan(summary.frame.maxY, hero.frame.minY)
            if app.frame.width >= 1100 { XCTAssertGreaterThan(headline.frame.height, 55) }
            let rail = app.buttons["tide.tab.精选"]
            require(rail)
            XCTAssertGreaterThan(hero.frame.minX, rail.frame.maxX)
            XCTAssertGreaterThan(headings[0].frame.minX, rail.frame.maxX)
        } else {
            XCTAssertFalse(summary.exists)
        }
        capture("discover", on: "发现")
        capture(pad ? "ipad-home" : "iphone-home", on: "发现")
        // Repeat after both asynchronous images have settled in the screenshot.
        checkResumeFrames()
        app.buttons["第 2 幅"].tap()
        XCTAssertTrue(app.buttons["第 2 幅"].isSelected)
        XCTAssertTrue(summary.waitForNonExistence(timeout: 5))
        XCTAssertEqual(headline.label, "星际列车")
        app.buttons["第 1 幅"].tap()
        XCTAssertEqual(headline.label, "潮汐来信")
        if pad { require(summary) }

        tab(app, "我的")
        require(app.staticTexts["山海书房"])
        require(app.buttons["mine.switchInterface"])
        let dayVideo = app.buttons["history.video.visual_cinema/ridge"].firstMatch
        require(dayVideo)
        XCTAssertTrue(dayVideo.label.contains("0:12"), dayVideo.label)
        capture("mine", on: "我的")
        tab(app, "资源库")
        let stats = app.buttons["tide.stats"]
        let split = app.buttons["tide.split"]
        let first = app.buttons["tide.work.comic.visual_archive/1"]
        require(stats)
        require(first)
        func expectLabel(_ control: XCUIElement, _ label: String) {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: control)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        }
        if pad {
            require(split)
            if split.label == "展开目录" { split.tap() }
            expectLabel(split, "收起目录")
            XCTAssertGreaterThan(first.frame.minX, app.buttons["tide.tab.书架"].frame.maxX)
            XCTAssertGreaterThan(stats.frame.minX, app.buttons["tide.tab.书架"].frame.maxX)
        } else { XCTAssertFalse(split.exists) }
        if stats.label == "切换圆环" { stats.tap() }
        expectLabel(stats, "切换横条")
        let singleBook = ProcessInfo.processInfo.environment["NK_VISUAL_SINGLE_BOOK"] == "1"
        // 3/8 of the first of two chapters, averaged over eight works.
        let readingValue = singleBook ? "阅读 38%" : "阅读 2%"
        XCTAssertTrue((stats.value as? String)?.contains(readingValue) == true)
        capture("library", on: "资源库")
        capture(pad ? "ipad-shelf-expanded" : "iphone-shelf", on: "资源库")
        func checkColumns(_ count: Int) {
            if singleBook {
                XCTAssertFalse(app.buttons["tide.work.comic.visual_archive/2"].exists)
                return
            }
            let next = app.buttons["tide.work.comic.visual_archive/\(count)"]
            require(next)
            XCTAssertEqual(first.frame.minY, next.frame.minY, accuracy: 2)
            let secondRow = app.buttons["tide.work.comic.visual_archive/\(count + 1)"]
            require(secondRow)
            XCTAssertGreaterThan(secondRow.frame.minY, first.frame.minY + 44)
            XCTAssertEqual(secondRow.frame.minX, first.frame.minX, accuracy: 2)
        }
        if (350...440).contains(app.frame.width) { checkColumns(3) }
        if app.frame.width == 1024 { checkColumns(4) }
        if app.frame.width == 1376 { checkColumns(6) }
        let initialLeft = first.frame.minX
        if pad {
            split.tap()
            expectLabel(split, "展开目录")
            capture("ipad-shelf-compact", on: "资源库")
            XCTAssertLessThan(first.frame.minX, initialLeft - 70)
            XCTAssertGreaterThan(first.frame.minX, app.buttons["tide.tab.书架"].frame.maxX)
            if app.frame.width == 1024 { checkColumns(5) }
            if app.frame.width == 1376 { checkColumns(7) }
        }
        stats.tap()
        expectLabel(stats, "切换圆环")
        capture(pad ? "ipad-shelf-bars" : "iphone-shelf-bars", on: "资源库")
        stats.tap()
        expectLabel(stats, "切换横条")
        if pad {
            let start = split.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: 113, dy: 0)))
            expectLabel(split, "收起目录")
        }
        app.buttons["tide.select"].tap()
        let pick = app.buttons["tide.pick.comic.visual_archive/1"]
        require(pick)
        pick.tap()
        XCTAssertTrue(pick.isSelected)
        if orientation != "current" {
            let before = restorableOrientation(app.windows.firstMatch.frame)
            rotateWindow(app, to: landscape ? .portrait : .landscapeLeft)
            require(pick)
            XCTAssertTrue(pick.isSelected, "Rotation discarded shelf selection")
            rotateWindow(app, to: before)
            XCTAssertTrue(pick.isSelected, "Restoring orientation discarded shelf selection")
        }
        tab(app, "设置")
        tab(app, "资源库")
        require(pick)
        XCTAssertTrue(pick.isSelected, "Switching tabs discarded shelf selection")
        pick.tap()
        XCTAssertFalse(app.buttons["tide.remove"].isEnabled)
        app.buttons["tide.all"].tap()
        app.buttons["tide.remove"].tap()
        require(app.buttons["tide.undo"])
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertTrue((stats.value as? String)?.contains("阅读 0%") == true)
        app.buttons["tide.undo"].tap()
        require(first)
        XCTAssertTrue((stats.value as? String)?.contains(readingValue) == true)
        if !singleBook {
            let second = app.buttons["tide.work.comic.visual_archive/2"]
            require(second)
            XCTAssertGreaterThan(second.frame.minX, first.frame.minX, "Undo changed the shelf order")
        }
        let shelfLink = try libraryAction(app, "library.shelf")
        XCTAssertTrue(shelfLink.exists && shelfLink.isHittable)
        shelfLink.tap()
        require(app.navigationBars["书架"])
        require(app.buttons["shelf.more"])
        let folder = app.textFields["新收藏夹的名字"].firstMatch
        XCTAssertTrue(scrollToHittable(app, folder), "书库没有可操作的收藏夹输入框")
        tab(app, "设置")
        require(element(app, "settings.profiles"))
        capture("settings", on: "设置")

        tab(app, "搜索")
        require(app.textFields["search.field"])
        let recent = app.buttons["山海"].firstMatch
        // Use the actual vertical search container, not a whole-app swipe whose
        // start can land on the horizontal chip row or the floating tab bar.
        let categories = app.staticTexts["按类别浏览"].firstMatch
        require(categories)
        let searchScroll = app.scrollViews.allElementsBoundByIndex.first {
            $0.exists && $0.frame.width > 100 && $0.frame.height > 40
                && $0.frame.intersects(categories.frame)
                && abs($0.frame.midX - categories.frame.midX) < $0.frame.width * 0.45
        }
        let scrollFrame = searchScroll?.frame ?? .zero
        let appFrame = app.frame
        let visibleScroll = scrollFrame.intersection(appFrame)
        // The compact native tab bar floats over the middle of the scroll area.
        // Stay on its left shoulder while using the actual container's height.
        let dragX = visibleScroll.minX + max(24, min(140, visibleScroll.width * 0.17))
        let dragStartY = min(visibleScroll.maxY - 12,
                             max(visibleScroll.minY + 30, appFrame.maxY - max(40, appFrame.height * 0.12)))
        let dragDistance = max(48, min(120, appFrame.height * 0.24))
        let dragEndY = max(visibleScroll.minY + 12, dragStartY - dragDistance)
        var searchLog: [String] = ["NK_SEARCH_SCROLL container=\(scrollFrame) visible=\(visibleScroll) drag=(\(dragX),\(dragStartY))→(\(dragX),\(dragEndY)) recentExists=\(recent.exists)"]
        if let searchScroll, visibleScroll.height > 48, visibleScroll.width > dragX - visibleScroll.minX {
            for attempt in 0..<8 {
                if hittable(recent) { break }
                let before = categories.exists ? categories.frame : .zero
                let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: dragX, dy: dragStartY))
                let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: dragX, dy: dragEndY))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
                let after = categories.exists ? categories.frame : .zero
                let state = "attempt=\(attempt + 1) container=\(searchScroll.frame) before=\(before) after=\(after) recentExists=\(recent.exists) recentFrame=\(recent.exists ? String(describing: recent.frame) : "absent") hittable=\(hittable(recent))"
                searchLog.append(state)
                print("NK_SEARCH_SCROLL " + state)
            }
        } else {
            print(searchLog[0])
        }
        XCTAssertTrue(hittable(recent), "recent search is not reachable: \(searchLog.joined(separator: " | "))")
        capture("search", on: "搜索")
        recent.tap()
        let result = app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS %@", "潮汐来信")).firstMatch
        require(result)
        result.tap()
        let title = app.cells.staticTexts.matching(NSPredicate(format: "label == %@", "潮汐来信")).firstMatch
        require(title)
        let resume = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@",
            "继续阅读", "海岸线", "第 3 页", "38%"
        )).firstMatch
        require(resume)
        XCTAssertTrue(resume.isEnabled)
        require(app.images["潮汐来信封面"])
        capture("detail", on: "潮汐来信")
        tab(app, "发现")
        require(reading)
        XCTAssertTrue(reading.label.contains("第 3 页"), reading.label)
        XCTAssertTrue(watching.label.contains("0:12"), watching.label)
        checkResumeFrames()
        // A horizontal drag on the actual artwork must still reach the strip.
        if watching.frame.maxX > app.frame.maxX {
            let initialX = watching.frame.minX
            reading.swipeLeft()
            XCTAssertLessThan(watching.frame.minX, initialX)
            checkResumeFrames()
        }
        // The heading's action sits inside the old oversized portrait hit box
        // on phones. It must open history without activating the video.
        let history = app.buttons["全部记录"].firstMatch
        XCTAssertTrue(history.isHittable)
        history.tap()
        let timelineBar = app.navigationBars["全部记录"].firstMatch
        require(timelineBar)
        XCTAssertFalse(app.buttons["video.close"].exists)
        timelineBar.buttons.firstMatch.tap()
        XCTAssertTrue(timelineBar.waitForNonExistence(timeout: 15), "history did not exit")
        XCTAssertTrue(app.buttons["discover.edit"].firstMatch.waitForExistence(timeout: 15))
        require(reading)
        require(watching)
        let homeHeading = app.staticTexts["discover.resume"].firstMatch
        func revealResumeCard(_ card: XCUIElement) -> Bool {
            var log = ["NK_HOME_SCROLL card=\(card.identifier) started=\(hittable(card)) frame=\(card.frame) heading=\(homeHeading.exists ? String(describing: homeHeading.frame) : "absent")"]
            for _ in 0..<6 {
                if hittable(card) { break }
                guard homeHeading.exists && hittable(homeHeading) else {
                    log.append("heading is not an actionable drag origin")
                    break
                }
                let candidates = app.scrollViews.allElementsBoundByIndex.filter { view in
                    view.exists && view.frame.width > 100 && view.frame.height > 80
                        && view.frame.contains(CGPoint(x: view.frame.midX, y: homeHeading.frame.midY))
                }
                let vertical = candidates.max(by: { $0.frame.height < $1.frame.height })
                let bottom = app.tabBars.firstMatch.exists
                    ? min(app.frame.maxY, app.tabBars.firstMatch.frame.minY) : app.frame.maxY
                // Include the card's whole visible surface above the floating bar.
                let overhang = card.frame.maxY - (bottom - 8)
                let startX = homeHeading.frame.midX
                let startY = homeHeading.frame.midY
                let start = homeHeading.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                let availableUp = max(0, startY - (app.frame.minY + 24))
                let distance = min(availableUp, max(56, min(220, overhang)))
                guard distance >= 48 else {
                    log.append("insufficient drag distance=\(distance) overhang=\(overhang)")
                    break
                }
                let end = start.withOffset(CGVector(dx: 0, dy: -distance))
                let before = card.frame
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
                let after = card.frame
                log.append("container=\(vertical?.frame ?? .zero) bottom=\(bottom) drag=(\(startX),\(startY))→(\(startX),\(startY - distance)) distance=\(distance) before=\(before) after=\(after) moved=\(before.minY - after.minY) hittable=\(hittable(card))")
                if abs(after.minY - before.minY) < 1 {
                    log.append("no vertical movement")
                    break
                }
            }
            print(log.joined(separator: " | "))
            return hittable(card)
        }
        XCTAssertTrue(revealResumeCard(watching), "Resume video is behind the tab bar or outside the viewport")
        watching.tap()
        require(app.buttons["video.close"])
        XCTAssertTrue(showClock(app), server.clipSummary())
        app.buttons["video.close"].tap()
        XCTAssertTrue(app.buttons["video.close"].waitForNonExistence(timeout: 15))
        // Playback updates the video history timestamp. Reopen the comic once
        // so its unchanged position becomes newest again for the next run.
        require(reading)
        if !hittable(reading) {
            watching.swipeRight()
        }
        XCTAssertTrue(revealResumeCard(reading), "Reading card is not tappable for order cleanup")
        reading.tap()
        let pages = app.staticTexts["reader.pages"].firstMatch
        XCTAssertTrue(pages.waitForExistence(timeout: 30))
        XCTAssertTrue(pages.label.contains("第 3 / 8 页"), pages.label)
        let readerBack = app.navigationBars["海岸线"].buttons.element(boundBy: 0)
        XCTAssertTrue(readerBack.waitForExistence(timeout: 15))
        readerBack.tap()
        require(reading)
        require(watching)
        XCTAssertLessThan(reading.frame.minX, watching.frame.minX, "Visual fixture order was not restored")
    }

    func testDiscoverSectionOrderAndEmptyProfile() throws {
        let app = launch()
        let name = "Discover-\(UUID().uuidString.prefix(8))"
        tab(app, "我的")
        XCTAssertTrue(app.buttons["mine.switchInterface"].waitForExistence(timeout: 20))
        let mineLabels = Set(app.staticTexts.allElementsBoundByIndex.map { $0.label })
        openLibraryProfiles(app)
        let create = app.buttons["profile.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        let profiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'profile.'"))
        let originals = profiles.allElementsBoundByIndex.map { $0.identifier }.filter {
            mineLabels.contains(String($0.dropFirst("profile.".count)))
        }
        XCTAssertEqual(originals.count, 1, "could not identify the active profile for restoration")
        let original = try XCTUnwrap(originals.first)
        create.tap()
        let alert = app.alerts["新环境名称"]
        let field = alert.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        type(name, into: field, in: app)
        alert.buttons["创建"].tap()
        defer {
            openLibraryProfiles(app)
            let prior = app.buttons[original]
            XCTAssertTrue(prior.waitForExistence(timeout: 10))
            prior.tap()
            XCTAssertTrue(create.waitForNonExistence(timeout: 30))
            openLibraryProfiles(app)
            let temporary = app.buttons["profile." + name]
            temporary.swipeLeft()
            app.buttons["删除"].firstMatch.tap()
            XCTAssertTrue(temporary.waitForNonExistence(timeout: 10))
        }
        XCTAssertTrue(create.waitForNonExistence(timeout: 30))
        tab(app, "我的")
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 20))
        tab(app, "发现")
        XCTAssertTrue(app.staticTexts["discover.start"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["discover.resume"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'rex.reading.' OR identifier BEGINSWITH 'rex.continueWatching.row.'")).firstMatch.exists)
        let connect = app.buttons["discover.connectSources"]
        XCTAssertTrue(connect.isHittable)
        connect.tap()
        XCTAssertTrue(app.navigationBars["漫画源"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "sources.add").exists)
    }

    func testDiscoverResumesVideoAfterReturnAndRelaunch() throws {
        // Leave time for XCUI queries while playback advances on a busy simulator.
        let server = try LocalImageServer(resumePlaylist: "resume/discover.m3u8")
        try server.start()
        // XCTest can abort the test without unwinding Swift defers when an assertion fails.
        addTeardownBlock { server.stop() }
        XCTAssertNotNil(LocalImageServer.hlsDirectory)
        let app = launch(diagnostic: true, environment: ["NK_SHELF_FILE": "discover-\(UUID()).json"])
        tab(app, "我的")
        XCTAssertTrue(scrollToExist(app, app.staticTexts["rex.continueWatching.empty"]))
        let saved = try recordProbeVideoProgress(app, server: server, fromSearchTab: true, duration: "3:00")
        let row = app.buttons["rex.continueWatching.row.video_probe/resume"]
        tab(app, "我的")
        XCTAssertTrue(screenAnchor(app, "我的").waitForExistence(timeout: 20))
        XCTAssertTrue(scrollToHittable(app, row))
        let mineProgress = row.label
        func assertSinglePlaybackLabel(_ label: String, line: UInt = #line) {
            XCTAssertTrue(label.range(of: #"^Video Probe, Probe Resume, Episode 1 · [0-9]+:[0-5][0-9], 继续播放$"#,
                                      options: .regularExpression) != nil, label, line: line)
        }
        assertSinglePlaybackLabel(mineProgress)
        tab(app, "发现")
        let watching = app.staticTexts["discover.resume"]
        XCTAssertTrue(watching.waitForExistence(timeout: 20))
        XCTAssertTrue(scrollToHittable(app, row))
        XCTAssertEqual(row.label, mineProgress)
        XCTAssertTrue(row.label.contains("Probe Resume"))
        XCTAssertTrue(row.label.contains("Episode 1"))

        app.terminate()
        app.launch()
        tab(app, "发现")
        XCTAssertTrue(scrollToHittable(app, row))
        XCTAssertEqual(row.label, mineProgress, "Relaunch changed the saved video label")
        row.tap()
        let close = element(app, "video.close")
        XCTAssertTrue(close.waitForExistence(timeout: 30))
        XCTAssertTrue(showClock(app))
        let start = try XCTUnwrap(requestedStart(app))
        XCTAssertGreaterThanOrEqual(start, Double(saved - 1))
        let startSeconds = Int(start)
        XCTAssertTrue(mineProgress.contains(String(format: "%d:%02d", startSeconds / 60, startSeconds % 60)),
                      "Requested start \(start) differs from the saved row \(mineProgress)")
        let clock = try XCTUnwrap(playedSeconds(app))
        XCTAssertGreaterThanOrEqual(clock, startSeconds - 1)
        let deadline = Date().addingTimeInterval(15)
        var later = clock
        while later <= clock, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.5)
            later = playedSeconds(app) ?? clock
        }
        XCTAssertGreaterThan(later, clock, "The restored playback clock did not advance")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 20))
        XCTAssertTrue(screenAnchor(app, "发现").waitForExistence(timeout: 20))
        XCTAssertTrue(watching.waitForExistence(timeout: 20))
        XCTAssertTrue(scrollToHittable(app, row))
        XCTAssertTrue(row.label.contains("Episode 1"))
        assertSinglePlaybackLabel(row.label)
    }

    /// Watching a 30 s clip past 7 s, closing it, relaunching the app, and
    /// opening the same episode again must start from the saved position.
    ///
    /// A 10 s clip puts 7 s within a few seconds of the end, where an engine may
    /// legitimately wrap to zero; the 30 s fixture keeps the save point away from
    /// both edges. The case uses a fresh UUID-named shelf file, so it neither
    /// inherits nor leaves a position in the app's default `shelf.json`.
    func testResumeStartsWhereTheVideoWasLeft() throws {
        let server = try LocalImageServer()
        try server.start()
        addTeardownBlock { server.stop() }
        guard LocalImageServer.hlsDirectory != nil else {
            XCTFail("the 30 s HLS fixture is not in the test bundle")
            return
        }
        let env = ["NK_SHELF_FILE": "uitest-resume-\(UUID().uuidString).json",
                   "NK_VIDEO_DIAGNOSTIC": "1"]
        let app = launch(environment: env)

        let saved = try recordProbeVideoProgress(app, server: server)

        // A new process: the saved position has to come back from the file, not
        // from a view still sitting in memory.
        app.terminate()
        for (key, value) in env { app.launchEnvironment[key] = value }
        app.launch()
        try openProbe(app, title: "Probe Resume")
        XCTAssertTrue(element(app, "video.close").waitForExistence(timeout: 60),
                      "the reopened player never opened: \(server.clipSummary())")
        XCTAssertTrue(showClock(app),
                      "the reopened player has no visible clock: \(server.clipSummary())")
        let start = requestedStart(app)
        let resumed = playedSeconds(app)
        print("resume: saved at \(String(describing: saved)) s, requested start \(String(describing: start)) s, reopened at \(String(describing: resumed)) s")
        XCTAssertNotNil(start, "the reopened player did not report its requested start position")
        if let start {
            XCTAssertGreaterThanOrEqual(start, 6,
                                         "the client asked the engine to start at \(start) s, not the saved position")
            // Tying the request to the moment the player closed: a stale entry
            // from an earlier run, or a hardcoded resume point, would otherwise
            // also satisfy "at least 6". The gap allows only the seconds the
            // close button itself took to tap.
            XCTAssertGreaterThanOrEqual(start, Double(saved) - 1,
                                        "the resume point \(start) s is older than the position at close \(saved) s")
            XCTAssertLessThanOrEqual(start, Double(saved) + 10,
                                     "the resume point \(start) s is far beyond the position at close \(saved) s")
        }
        XCTAssertNotNil(resumed, "the reopened player's clock was not readable")
        if let resumed {
            XCTAssertGreaterThanOrEqual(resumed, 6,
                                         "the episode restarted near the beginning instead of the saved position")
        }
        // And it keeps playing from there rather than freezing on the seeked frame.
        Thread.sleep(forTimeInterval: 2)
        _ = showClock(app)
        let later = playedSeconds(app)
        if let resumed, let later {
            XCTAssertGreaterThan(later, resumed, "the resumed picture did not advance")
        }
        element(app, "video.close").tap()
    }

    /// HLS with subtitles, on the engine this build pins.
    ///
    /// The fixture is a 30 s master playlist with two WebVTT groups (中文 default,
    /// English alternate) over fMP4 byte ranges, every request refused without the
    /// source's `Referer`. The WebVTT segments carry `X-TIMESTAMP-MAP`, without
    /// which AVFoundation never puts a cue on the media timeline. The case asks four things in turn: the picture advances,
    /// the English track can be chosen, its cue is actually drawn (the overlay's
    /// text, not the track name in a menu), and turning subtitles off removes it.
    func testHLSPlaysAndSwitchesSubtitles() throws {
        let server = try LocalImageServer()
        try server.start()
        addTeardownBlock { server.stop() }
        guard LocalImageServer.hlsDirectory != nil else {
            XCTFail("the HLS fixture is not in the test bundle")
            return
        }

        let app = launch(diagnostic: true)
        try openVideo(app)
        let online = app.buttons["在线源"].firstMatch
        if online.waitForExistence(timeout: 10) { online.tap() }
        let picker = element(app, "video.source")
        guard picker.waitForExistence(timeout: 20) else {
            throw BehaviorFailure("the 视频 tab has no source picker")
        }
        picker.tap()
        let provider = app.buttons["Video Probe"].firstMatch
        guard provider.waitForExistence(timeout: 10) else {
            throw BehaviorFailure("the video fixture is not seeded: run scripts/seed-simulator.sh")
        }
        provider.tap()
        let field = element(app, "video.query")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the 视频 tab has no field")
        type("probe", into: field, in: app)
        app.typeText("\n")

        let card = firstElement(app, containing: "Probe HLS")
        guard card.waitForExistence(timeout: 60) else {
            throw BehaviorFailure("the seeded video fixture predates the HLS entry: regenerate the seed")
        }
        card.tap()
        let episode = firstElement(app, containing: "Episode 1")
        XCTAssertTrue(episode.waitForExistence(timeout: 30), "the detail page lists no episode")
        episode.tap()

        XCTAssertTrue(element(app, "video.close").waitForExistence(timeout: 60),
                      "the player screen never opened: \(server.clipSummary())")
        // Pause before waiting for the transport's duration: the clip starts
        // playing the moment the player opens, and a slow runner spent up to 19 of
        // the 30 seconds waiting for the transport to appear, then reached the end
        // and had no picture left on which a cue could appear.
        let playPauseEarly = element(app, "video.playPause")
        if playPauseEarly.waitForExistence(timeout: 30) { playPauseEarly.tap() }
        let duration = element(app, "video.duration")
        XCTAssertTrue(duration.waitForExistence(timeout: 90), "no duration: \(server.clipSummary())")

        func seconds(_ clock: String) -> Int? {
            let parts = clock.split(separator: ":")
            let numbers = parts.compactMap { Int($0) }
            guard !numbers.isEmpty, numbers.count == parts.count else { return nil }
            return numbers.reduce(0) { $0 * 60 + $1 }
        }
        func showTransport() {
            if !duration.exists { app.windows.firstMatch.tap() }
            _ = duration.waitForExistence(timeout: 10)
        }
        // Playback was paused on entry. Resume briefly, then pause for the menu.
        let paused = playedSeconds(app)
        element(app, "video.playPause").tap()
        Thread.sleep(forTimeInterval: 1)
        showTransport()
        element(app, "video.playPause").tap()
        showTransport()
        let second = playedSeconds(app)
        print("HLS clock: \(String(describing: paused)) -> \(String(describing: second))")
        XCTAssertNotNil(paused, "the clock was not readable while paused")
        if let paused, let second {
            XCTAssertGreaterThan(second, paused,
                                 "the picture did not advance while playing: \(paused)s then \(second)s")
            XCTAssertLessThan(second, 30, "the clip ended before it could be paused; no cue is due at the end")
        }

        showTransport()
        let menu = element(app, "video.subtitles")
        XCTAssertTrue(menu.waitForExistence(timeout: 20),
                      "no subtitle menu: the engine listed no tracks (\(server.clipSummary()))")
        menu.tap()
        let english = app.buttons.matching(NSPredicate(
            format: "label CONTAINS[c] %@ OR label CONTAINS %@", "English", "英语")).firstMatch
        XCTAssertTrue(english.waitForExistence(timeout: 10), "the menu offers no English track")
        english.tap()

        // A cue only reaches the legible output while the picture is moving;
        // the case pauses before opening the menu, so resume here.
        element(app, "video.playPause").tap()
        Thread.sleep(forTimeInterval: 2)
        showTransport()
        let diagnostic = app.descendants(matching: .any)
            .matching(identifier: "video.diagnostic").firstMatch
        if diagnostic.waitForExistence(timeout: 5) {
            print("HLS diagnostic after choosing English: \(diagnostic.label)")
        } else {
            print("HLS diagnostic: the player showed no diagnostic element")
        }

        let cue = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS %@", "Subtitle rendering proof")).firstMatch
        if !cue.waitForExistence(timeout: 20) {
            // Say what was on screen instead: the cue missing from the
            // accessibility tree and the cue missing from the picture are
            // different failures, and the screenshot settles which.
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "hls-english-no-cue"
            shot.lifetime = .keepAlways
            add(shot)
            var labels: [String] = []
            for text in app.staticTexts.allElementsBoundByIndex { labels.append(text.label) }
            print("HLS on-screen texts: \(labels)")
            print("HLS subtitle value: \(String(describing: menu.value)) phase via clock \(String(describing: duration.value))")
        }
        XCTAssertTrue(cue.exists,
                      "English was chosen but its cue was never drawn; vtt requests: \(server.subtitleFilesRequested())")
        let seek = element(app, "video.seek")
        XCTAssertTrue(seek.exists)
        XCTAssertLessThanOrEqual(cue.frame.maxY, seek.frame.minY, "the caption overlaps playback controls")
        print("HLS subtitle requests: \(server.subtitleFilesRequested())")

        showTransport()
        menu.tap()
        let off = app.buttons["关闭字幕"].firstMatch
        XCTAssertTrue(off.waitForExistence(timeout: 10), "the menu has no 关闭字幕")
        off.tap()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, cue.exists { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertFalse(cue.exists, "subtitles were turned off but the English cue is still drawn")

        // Choosing a language or 关闭字幕 makes it the default for the next
        // episode, which is the behaviour under test - so put the default back
        // to the system, or this case would hand every later case a preference
        // it never asked for.
        showTransport()
        menu.tap()
        let followSystem = app.buttons["跟随系统语言"].firstMatch
        XCTAssertTrue(followSystem.waitForExistence(timeout: 10),
                      "the menu offers no way back to the system language")
        followSystem.tap()
    }

    /// Reads the text actually drawn on screen, which is the only way to see a
    /// caption AVPlayer composites into its layer: those glyphs are pixels, not
    /// accessibility elements.
    private func recognizedText(_ image: UIImage) -> String {
        guard let cg = image.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        do {
            try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
        } catch {
            return "ocr-failed: \(error)"
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }

    /// How many times a phrase appears in recognised text.
    ///
    /// A caption drawn twice - once by AVPlayer into its layer and once by the
    /// host overlay - reads as two lines with the same words, so counting the
    /// occurrences is how a duplicate is told apart from one clean caption.
    private func occurrences(of phrase: String, in text: String) -> Int {
        let needle = phrase.lowercased()
        var count = 0
        var haystack = text.lowercased()
        while let range = haystack.range(of: needle) {
            count += 1
            haystack = String(haystack[range.upperBound...])
        }
        return count
    }

    /// Captions on the AVPlayer-owned route, checked where they are drawn.
    ///
    /// The engine hands the legible selection to AVPlayer and keeps
    /// `subtitleCues` empty, and AVPlayer composites the caption into its own
    /// layer as pixels. Sample both the picture and the host's accessible cue
    /// during playback. OCR can take most of the clip on a slow simulator.
    ///
    /// AVPlayer drawing the caption is also what carries it into PiP, AirPlay
    /// and an external display, so the host must not draw a second copy. The
    /// case therefore checks that the words appear exactly once.
    func testHLSLongSubtitlesAreDrawnInThePicture() throws {
        let server = try LocalImageServer()
        try server.start()
        addTeardownBlock { server.stop() }
        let env = ["NK_SHELF_FILE": "uitest-hls30-\(UUID().uuidString).json"]
        // The engine log says which legible option AVPlayer actually selected.
        let app = launch(diagnostic: true, environment: env)

        try openProbe(app, title: "Probe HLS 30")
        XCTAssertTrue(element(app, "video.close").waitForExistence(timeout: 60),
                      "the player never opened: \(server.clipSummary())")
        XCTAssertTrue(showClock(app), "the player has no visible clock: \(server.clipSummary())")
        XCTAssertTrue(app.staticTexts["0:30"].waitForExistence(timeout: 10),
                      "the 30 s fixture did not load: \(server.clipSummary())")

        // Pause before opening the menu: on this runner the menu alone can take
        // 25 s, which is most of a 30 s clip. The cue is then presented when we
        // resume, rather than having expired while XCTest was finding buttons.
        element(app, "video.playPause").tap()
        let menu = element(app, "video.subtitles")
        XCTAssertTrue(menu.waitForExistence(timeout: 20), "no subtitle menu")
        menu.tap()
        let english = app.buttons.matching(NSPredicate(
            format: "label CONTAINS[c] %@ OR label CONTAINS %@", "English", "英语")).firstMatch
        XCTAssertTrue(english.waitForExistence(timeout: 10), "the menu offers no English track")
        english.tap()

        // Resume: AVPlayer only presents a cue while the picture is running.
        element(app, "video.playPause").tap()
        Thread.sleep(forTimeInterval: 3)
        let screen = app.screenshot()
        let caption = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "Subtitle rendering proof")).firstMatch
        let accessibleWhilePlaying = caption.waitForExistence(timeout: 10)

        // Pause inside the cue so it cannot expire while XCTest opens the menu.
        _ = showClock(app)
        element(app, "video.playPause").tap()
        let pausedAt = playedSeconds(app)
        let accessibleBeforeOff = caption.exists
        menu.tap()
        let off = app.buttons["关闭字幕"].firstMatch
        XCTAssertTrue(off.waitForExistence(timeout: 10), "the menu has no 关闭字幕")
        off.tap()
        let disappeared = caption.waitForNonExistence(timeout: 10)

        let seen = recognizedText(screen.image)
        print("HLS30 OCR: \(seen)")
        print("HLS30 subtitle requests: \(server.subtitleFilesRequested())")
        XCTAssertTrue(server.subtitleFilesRequested().contains { $0.contains("sub-en30.vtt") },
                      "the selected track was never fetched: \(server.subtitleFilesRequested())")
        if !seen.lowercased().contains("subtitle") {
            let attachment = XCTAttachment(screenshot: screen)
            attachment.name = "hls30-no-caption"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertTrue(seen.lowercased().contains("subtitle") || seen.lowercased().contains("proof"),
                      "the picture shows no caption: \(seen)")
        // Exactly once: AVPlayer owns the pixels, the host only keeps the text
        // for accessibility, so a second copy means both drew it.
        let repeats = occurrences(of: "subtitle rendering proof", in: seen)
        XCTAssertEqual(repeats, 1,
                       "the caption is drawn \(repeats) times: \(seen)")
        XCTAssertTrue(accessibleWhilePlaying,
                      "the playing caption was missing from accessibility: \(seen)")
        XCTAssertLessThan(try XCTUnwrap(pausedAt, "the paused clock was unreadable"), 30,
                          "the fixture ended before subtitles were turned off")
        XCTAssertTrue(accessibleBeforeOff, "the caption disappeared before subtitles were turned off")
        XCTAssertTrue(disappeared, "turning subtitles off left the accessible caption present")

        // Leave the default where it was.
        _ = showClock(app)
        menu.tap()
        let followSystem = app.buttons["跟随系统语言"].firstMatch
        if followSystem.waitForExistence(timeout: 10) { followSystem.tap() }
        element(app, "video.close").tap()
    }

#if DEBUG && targetEnvironment(simulator)

    /// The batch update, driven through the interface it is reached by.
    ///
    /// It shipped broken: every installed source failed with "already exists" because
    /// the replace branch looked for a wording Core no longer uses. A unit test pins
    /// that now, but the button is what a person presses — this installs a source from
    /// the loopback server, presses 更新全部, and expects the answer "already current"
    /// rather than a failure list.
    @MainActor func testUpdateAllReportsCurrentRatherThanFailing() throws {
        let fixture = SourceFixtureSession(.batch)
        let app = XCUIApplication()
        fixture.configure(app)
        app.launch()
        try fixture.openSources(app)
        let original = try fixture.original(app)
        guard original.rows["source.localbatch"] == nil else {
            throw BehaviorFailure("localbatch already exists. Refusing to replace or delete it.")
        }
        let script = LocalImageServer.scriptBody.replacingOccurrences(of: "\"Batch\"", with: "\"\(fixture.name)\"")
        guard script.contains(fixture.name), !original.rows.values.contains(where: { $0.contains(fixture.name) }) else {
            throw BehaviorFailure("Cannot establish a fresh Batch marker")
        }
        let server = try LocalImageServer(port: 18741, reader: .init(script: script, respond: { _, reply in reply(0) }))
        guard server.scriptURL == fixture.origin else { throw BehaviorFailure("Unexpected Batch origin") }
        try server.start()
        addTeardownBlock { server.stop() }

        // Add from a URL, which is the flow the failure broke first.
        let addButton = element(app, "sources.add")
        XCTAssertTrue(addButton.waitForExistence(timeout: 20), "the sources page has no add button")
        addButton.tap()

        // Asked for as a text field directly: the generic lookup can land on the
        // placeholder label, and a tap there focuses nothing. The value is then read
        // back, because "the install button is disabled" and "the URL never arrived"
        // are the same symptom from the outside.
        let field = app.textFields["sources.scriptURL"]
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the add sheet has no URL field")
        field.tap()
        field.typeText(server.scriptURL)
        let typed = Date().addingTimeInterval(15)
        while Date() < typed, (field.value as? String) != server.scriptURL {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertEqual(field.value as? String, server.scriptURL,
                       "the URL never reached the add sheet's field")

        let install = element(app, "sources.installScript")
        XCTAssertTrue(install.exists, "the add sheet has no install button")
        // Register before the write. XCTest runs teardown even when
        // continueAfterFailure is false and the test body is interrupted.
        addTeardownBlock { () async throws -> Void in try await fixture.cleanup(original) }
        install.tap()
        // The sheet stayed open after a successful install once, covering the list and
        // every control in it — which is what a batch update that did nothing was.
        // Polled rather than expectation(_:evaluatedWith:): that form hands the element
        // to a non-isolated predicate callback, which strict concurrency rejects.
        let closed = Date().addingTimeInterval(30)
        while Date() < closed, field.exists {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertFalse(field.exists, "the add sheet stayed open after installing")

        let row = app.descendants(matching: .any).matching(identifier: "source.localbatch").element
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the installed source never appeared")
        try fixture.verifyInstallation(app, original: original)

        // Update-all is a first-class toolbar button. It used to sit inside a menu
        // labelled 导入备份, which is both hard to find and wrongly named.
        let update = element(app, "sources.updateAll")
        XCTAssertTrue(update.waitForExistence(timeout: 20), "the sources page has no update-all button")
        update.tap()

        // Did the tap start anything? The button relabels itself while the update
        // runs, so this separates "the task never began" from "it ran and showed
        // nothing" — two failures that used to read the same.
        let started = app.buttons.matching(NSPredicate(format: "label CONTAINS '正在更新'"))
            .firstMatch.waitForExistence(timeout: 20)

        // The result lands in the list, under 更新结果. It used to be an alert, where
        // "no alert" and "an alert saying something else" looked identical from a test.
        let summary = element(app, "sources.updateSummary")
        let appeared = summary.waitForExistence(timeout: 60)
        let said = appeared ? summary.label : ""
        server.stop()
        if !appeared {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "no-summary-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(appeared, "pressing 更新全部 produced no summary (task started: \(started))")
        XCTAssertFalse(said.contains("already exists"),
                       "the update reported the old refusal instead of a result: \(said)")
        XCTAssertFalse(said.contains("失败"), "the update failed: \(said)")
        XCTAssertTrue(said.contains("已是最新") || said.contains("已更新"),
                      "the update produced no result line: \(said)")
    }
#endif

    /// Arranging the board: the controls that appear, the sizes on offer, and that
    /// 完成 puts them away.
    ///
    /// 编辑 is the entry this case uses. The long-press entry and persistence across
    /// a fresh process are exercised separately below.
    func testArrangingTheBoardShowsItsControls() throws {
        let app = launch()
        tab(app, "发现")

        let size = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'home.size.'")).firstMatch
        XCTAssertFalse(size.exists, "the size menu is on screen before arranging was entered")

        let edit = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'discover.edit'")).firstMatch
        guard edit.waitForExistence(timeout: 25) else {
            XCTFail("发现 has no 编辑 button")
            return
        }
        edit.tap()

        XCTAssertTrue(size.waitForExistence(timeout: 10),
                      "编辑 did not put the board into arranging")
        let hide = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'home.hide.'")).firstMatch
        XCTAssertTrue(hide.exists, "arranging shows no hide control")

        // The size this case starts from is whatever a previous case left behind,
        // so it is recorded and put back: a board left at 中 changes the layout a
        // later screenshot or case sees, and an iPad screenshot once came out in
        // one column because of exactly that.
        let original = size.label
        size.tap()
        // Scoped to the dialog: the card's own size button carries the same 小/中
        // label, so an app-wide query for 中 matches several elements and the tap
        // fails with "Multiple matching elements found" — a broken query, not a
        // broken control.
        let small = dialogButton(app, "小")
        XCTAssertTrue(small.waitForExistence(timeout: 5), "the size dialog offers no 小")
        let medium = dialogButton(app, "中")
        XCTAssertTrue(medium.exists, "the size dialog offers no 中")
        medium.tap()

        let done = app.buttons["完成"].firstMatch
        if done.waitForExistence(timeout: 5) { done.tap() }
        XCTAssertFalse(size.exists, "the size control stayed after arranging ended")

        restoreBoardSize(app, of: size, to: original)
    }

    /// Uses the gesture entry, changes a size, and checks that the saved choice
    /// survives a new process. A label changing before termination alone would
    /// only prove that in-memory state changed, not that the choice was saved.
    ///
    /// The press goes on the handle, not the whole card: a card long press belongs to
    /// `.draggable` and never reaches a simultaneous long-press gesture on the board.
    func testBoardLongPressAndSizeSurviveRelaunch() throws {
        let app = launch()
        tab(app, "发现")
        defer {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "board-long-press-and-persistence"
            tree.lifetime = .keepAlways
            add(tree)
        }

        XCTAssertTrue(screenAnchor(app, "发现").waitForExistence(timeout: 20))
        let sizeID = "home.size.template:history"
        let size = app.buttons.matching(NSPredicate(format: "identifier == %@", sizeID)).firstMatch
        XCTAssertFalse(size.exists, "arranging was already active before the long press")
        let handle = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'board.handle.template:history'")).firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 10),
                      "the board offers no visible way into arranging")
        handle.press(forDuration: 1.0)
        XCTAssertTrue(size.waitForExistence(timeout: 10), "a long press did not enter arranging")
        let edit = app.buttons.matching(NSPredicate(format: "identifier == 'discover.edit'")).firstMatch
        XCTAssertEqual(edit.label, "完成", "the long press did not change the edit action")

        // 大 is a real choice too: a case that left the board at 大 used to fail
        // here for a reason that had nothing to do with long presses.
        let original = size.label
        XCTAssertTrue(["小", "中", "大"].contains(original), "unexpected size label: \(original)")
        let chosen = original == "小" ? "中" : "小"
        size.tap()
        let option = dialogButton(app, chosen)
        XCTAssertTrue(option.waitForExistence(timeout: 5), "the size choice is missing")
        option.tap()
        let changed = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", sizeID, chosen)).firstMatch
        XCTAssertTrue(changed.waitForExistence(timeout: 5), "the chosen size did not reach the card")
        edit.tap()

        app.terminate()
        app.launch()
        tab(app, "发现")
        XCTAssertFalse(size.exists, "arranging unexpectedly survived a relaunch")
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "the edit action is missing after relaunch")
        edit.tap()
        XCTAssertTrue(changed.waitForExistence(timeout: 10), "the size choice was not restored after relaunch")

        // Restore the starting size so this case does not choose the next case's
        // layout. It deliberately chooses the opposite of whatever was persisted.
        changed.tap()
        let restore = dialogButton(app, original)
        XCTAssertTrue(restore.waitForExistence(timeout: 5), "the original size choice is missing")
        restore.tap()
        edit.tap()
    }

    /// A downloaded chapter has to survive the network going away.
    ///
    /// The test downloads a chapter from the loopback fixture, **stops the
    /// server**, and only then opens the reader. If the pages still draw, the
    /// bytes came from disk — which is the whole promise of a download, and the
    /// one thing a "the file exists" assertion would not prove.
    func testVerticalReaderRestoresDecodedPageInViewport() throws {
        let server = try LocalImageServer()
        try server.start()
        addTeardownBlock { server.stop() }
        let app = launch(environment: ["NK_SEARCH_HISTORY_FILE": "privacy-\(UUID()).json"])
        let keyword = "viewport-" + UUID().uuidString.lowercased()
        func downloads() throws -> XCUIElement {
            tab(app, "我的")
            let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '下载'")).firstMatch
            guard entry.waitForExistence(timeout: 15) else { throw BehaviorFailure("Downloads entry missing") }
            entry.tap()
            return app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Viewport Strip'")).firstMatch
        }
        func remove(_ row: XCUIElement) {
            row.swipeLeft()
            let delete = app.buttons["删除"].firstMatch
            XCTAssertTrue(delete.waitForExistence(timeout: 5))
            delete.tap()
            XCTAssertTrue(row.waitForNonExistence(timeout: 10))
        }
        let old = try downloads()
        if old.waitForExistence(timeout: 3) { remove(old) }
        app.navigationBars["下载"].buttons.firstMatch.tap()
        tab(app, "搜索")
        try chooseSource(app, "Callback Probe")
        type(keyword + "\n", into: element(app, "search.field"), in: app)
        let card = app.buttons["search.hit.callback_probe/" + keyword].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        card.tap()
        let chapter = element(app, "detail.chapter.0")
        XCTAssertTrue(scrollToHittable(app, chapter))
        chapter.press(forDuration: 1.2)
        let keep = app.buttons["下载这一话"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 10))
        keep.tap()
        XCTAssertTrue(app.alerts.buttons["好"].waitForExistence(timeout: 20))
        app.alerts.buttons["好"].tap()
        let row = try downloads()
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        server.stop()
        row.tap()
        let counter = app.staticTexts["reader.pages"].firstMatch
        func verify(_ number: Int) throws {
            let page = app.images["reader.page.\(number)"].firstMatch
            let deadline = Date().addingTimeInterval(20)
            var frames: [CGRect] = []
            while Date() < deadline && frames.count < 3 {
                guard page.exists, counter.exists, counter.label == "第 \(number) / 8 页" else { frames = []; continue }
                let frame = page.frame
                let top = app.navigationBars["Viewport Strip"].firstMatch.frame.maxY
                let bottom = counter.frame.minY
                let visible = min(frame.maxY, bottom) - max(frame.minY, top)
                guard visible > min(frame.height, bottom - top) * 0.6,
                      abs(frame.height / frame.width - CGFloat(144 + 6 * number) / 120) < 0.02 else { frames = []; continue }
                if let last = frames.last, abs(last.minY - frame.minY) > 1 { frames = [] }
                frames.append(frame)
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "viewport-\(number)-\(frames.count)"
                shot.lifetime = .keepAlways
                add(shot)
            }
            guard frames.count == 3 else { throw BehaviorFailure("Decoded page \(number) was not stable inside the reading viewport") }
        }
        try verify(1)
        // Establish progress only on the first visit. The cold visit must
        // restore the viewport before any gesture is sent to the reader.
        for _ in 0..<6 {
            if (3...7).contains(where: { counter.label == "第 \($0) / 8 页" }) { break }
            app.swipeUp(velocity: .slow)
        }
        let target = try XCTUnwrap((3...7).first { counter.label == "第 \($0) / 8 页" })
        app.navigationBars["Viewport Strip"].buttons.firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        let restored = try downloads()
        XCTAssertTrue(restored.waitForExistence(timeout: 15))
        restored.tap()
        try verify(target)
        app.swipeUp()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", "第 \(target) / 8 页"), object: counter)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        app.navigationBars["Viewport Strip"].buttons.firstMatch.tap()
        XCTAssertTrue(restored.waitForExistence(timeout: 10))
        remove(restored)
    }

    func testDownloadedChapterReadsWithNoServer() throws {
        let server = try LocalImageServer()
        try server.start()
        // Always stop it: a case that fails before this point used to hold port
        // 18731 and fail the next three cases with "address already in use".
        addTeardownBlock { server.stop() }

        let app = launch()
        // A corrupt control run leaves a chapter on disk. Downloads are
        // deliberately not re-fetched, so this case must start clean or it would
        // read the previous run's bytes instead of downloading the real image.
        removeDownloadedProbeChapter(app)
        try openSearch(app)
        try chooseSource(app, "Callback Probe")

        let field = element(app, "search.field")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the search tab has no field")
        field.tap()
        field.typeText("probe")
        app.typeText("\n")

        let card = app.scrollViews.buttons
            .matching(NSPredicate(format: "label CONTAINS 'Probe Comic'")).firstMatch
        guard card.waitForExistence(timeout: 60) else {
            throw BehaviorFailure("the source did not answer search")
        }
        card.tap()
        let readingAction = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH '开始阅读' OR label BEGINSWITH '继续阅读'"
        )).firstMatch
        XCTAssertTrue(readingAction.waitForExistence(timeout: 30))
        let originalPosition = readingAction.label

        // After a prior read, the resume button also names Chapter 1. Only the
        // numbered chapter row owns the download context menu.
        let chapter = app.descendants(matching: .any).matching(identifier: "detail.chapter.0").firstMatch
        XCTAssertTrue(scrollToExist(app, chapter), "the detail page lists no chapter")
        XCTAssertTrue(scrollToHittable(app, chapter), "the chapter row never became tappable")
        chapter.press(forDuration: 1.2)
        let keep = app.buttons["下载这一话"].firstMatch
        guard keep.waitForExistence(timeout: 10) else {
            throw BehaviorFailure("no download action on a chapter row")
        }
        keep.tap()
        let queued = app.alerts.buttons["好"]
        XCTAssertTrue(queued.waitForExistence(timeout: 15))
        queued.tap()
        XCTAssertFalse(app.images["Probe Comic封面"].exists)
        let preview = app.images["预览第 1 页"]
        for _ in 0..<8 {
            if preview.waitForExistence(timeout: 2) { break }
            app.swipeDown()
        }
        XCTAssertTrue(preview.waitForExistence(timeout: 15), "the downloaded page did not decode in the coverless detail")
        app.swipeDown()
        XCTAssertTrue(readingAction.waitForExistence(timeout: 10))
        XCTAssertEqual(readingAction.label, originalPosition)

        // The downloads screen lives under 我的 now, next to the calendar.
        tab(app, "我的")
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '下载'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 15), "我的 has no downloads entry")
        entry.tap()
        let downloaded = downloadedProbeChapter(app)
        XCTAssertTrue(downloaded.waitForExistence(timeout: 90), "the chapter never appeared in downloads")

        // From here on there is no server: anything that draws is on disk.
        server.stop()

        // The downloads row is the way in, and the only one that can work: asking
        // the source for a chapter list with the server gone would be asking the
        // network to prove that the network is not needed.
        downloaded.tap()
        // ReaderPage assigns this identifier only after ImageLoader returns a CGImage.
        let page = app.images.matching(identifier: "reader.page.1").firstMatch
        guard page.waitForExistence(timeout: 90) else {
            XCTFail("no decoded page image appeared with the server stopped")
            return
        }
        let screenshot = XCTAttachment(screenshot: page.screenshot())
        screenshot.name = "downloaded-page-with-server-stopped"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "downloaded-page-with-server-stopped-tree"
        tree.lifetime = .keepAlways
        add(tree)
    }

    /// HTTP 200 bytes that are not an image are a failed download, not a
    /// completed chapter. The store must show a retry; after the fixture serves
    /// a real PNG, retry saves it, and the reader decodes it with the server
    /// stopped. This replaces the old negative control, which asserted the
    /// incorrect "bad bytes still form a chapter" behaviour.
    func testDownloadedChapterBadImageFailsThenRetries() throws {
        let server = try LocalImageServer(corruptPages: true)
        try server.start()
        addTeardownBlock { server.stop() }

        let app = launch()
        removeDownloadedProbeChapter(app)
        try openSearch(app)
        try chooseSource(app, "Callback Probe")

        let field = element(app, "search.field")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the search tab has no field")
        field.tap()
        field.typeText("probe")
        app.typeText("\n")

        let card = app.scrollViews.buttons
            .matching(NSPredicate(format: "label CONTAINS 'Probe Comic'")).firstMatch
        guard card.waitForExistence(timeout: 60) else {
            throw BehaviorFailure("the source did not answer search")
        }
        card.tap()

        let chapter = element(app, "detail.chapter.0")
        XCTAssertTrue(scrollToExist(app, chapter), "the detail page lists no chapter")
        XCTAssertTrue(scrollToHittable(app, chapter), "the chapter row never became tappable")
        chapter.press(forDuration: 1.2)
        let keep = app.buttons["下载这一话"].firstMatch
        guard keep.waitForExistence(timeout: 10) else {
            throw BehaviorFailure("no download action on a chapter row")
        }
        keep.tap()
        let queued = app.alerts.buttons["好"]
        XCTAssertTrue(queued.waitForExistence(timeout: 15))
        queued.tap()

        tab(app, "我的")
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '下载'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 15), "我的 has no downloads entry")
        entry.tap()
        let retry = app.buttons["download.retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 90),
                      "HTTP 200 garbage did not produce a retryable download failure")
        XCTAssertFalse(app.staticTexts["1 页"].exists,
                       "undecodable bytes were recorded as a saved page")
        XCTAssertFalse(downloadedProbeChapter(app).exists,
                       "undecodable bytes were recorded as a completed chapter")
        let failure = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        failure.name = "bad-image-download-failure"
        failure.lifetime = .keepAlways
        add(failure)
        let failureTree = XCTAttachment(string: app.debugDescription)
        failureTree.name = "bad-image-download-failure-tree"
        failureTree.lifetime = .keepAlways
        add(failureTree)

        // The fixture recovers, and the existing retry fetches the real bytes.
        server.setCorruptPages(false)
        retry.tap()
        // The completed chapter link combines its title and the live progress or saved page count.
        let downloaded = app.buttons.matching(NSPredicate(format: "label MATCHES %@",
            #"(?s)Chapter 1\b.*(?<![0-9])(?:1/1(?![0-9])|1\s*页).*"#)).firstMatch
        XCTAssertTrue(downloaded.waitForExistence(timeout: 90),
                      "retry did not produce a completed Chapter 1 row showing 1/1 or 1 页")
        XCTAssertFalse(retry.exists, "the failure row survived a successful retry")

        server.stop()
        downloaded.tap()
        XCTAssertTrue(app.buttons["收藏本页"].waitForExistence(timeout: 90),
                      "the reader toolbar is missing after the retry")
        let page = app.images.matching(identifier: "reader.page.1").firstMatch
        guard page.waitForExistence(timeout: 90) else {
            XCTFail("no decoded page image appeared after the recovered download")
            return
        }
        let screenshot = XCTAttachment(screenshot: page.screenshot())
        screenshot.name = "retried-page-with-server-stopped"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "retried-page-with-server-stopped-tree"
        tree.lifetime = .keepAlways
        add(tree)
    }

    /// A chapter that failed has to be visible and retryable. Before this, a
    /// failure left no record: the row showed nothing, the downloads screen was
    /// empty, and the chapter the user asked for silently never arrived.
    func testAFailedDownloadCanBeRetriedFromTheDownloadsScreen() throws {
        let server = try LocalImageServer()
        try server.start()
        addTeardownBlock { server.stop() }
        let app = launch()
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '下载'"))
        let bar = app.navigationBars["下载"]
        let failures = app.cells.containing(.staticText, identifier: "Probe Comic")
            .containing(.staticText, identifier: "Chapter 1").containing(.button, identifier: "download.retry")
        let retries = app.buttons.matching(identifier: "download.retry")
        let saved = app.buttons.matching(NSPredicate(format: "label MATCHES %@",
            #"(?s)Chapter 1[、,，\s]+(?:1/1(?![0-9])|1\s*页).*"#))
        let title = app.staticTexts.matching(NSPredicate(format: "label MATCHES[c] %@",
            #"Probe Comic(?:[、,，\s]+1\s*话\s*·.*)?"#))

        // A persisted failure can supply a stale retry. A saved chapter skips
        // the fetch altogether. Only clear an unambiguous fixture on this device.
        tab(app, "我的")
        XCTAssertTrue(entry.firstMatch.waitForExistence(timeout: 15), "我的 has no downloads entry for cleanup")
        XCTAssertEqual(entry.count, 1)
        let previous = entry.element.label
        entry.element.tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        if title.firstMatch.waitForExistence(timeout: 3) {
            let row: XCUIElement
            if retries.count == 1, failures.count == 1, !downloadedProbeChapter(app).exists {
                row = failures.element
            } else if previous == "下载（1 话）", retries.count == 0, title.count == 1, saved.count == 1 {
                row = saved.element
            } else { throw BehaviorFailure("cannot isolate the previous Probe Comic download") }
            let delete = app.buttons.matching(NSPredicate(format: "label == '删除'"))
            guard row.isHittable, delete.count == 0 else { throw BehaviorFailure("ambiguous download cleanup") }
            let band = row.frame
            let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.5))
            let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            guard delete.firstMatch.waitForExistence(timeout: 5), delete.count == 1,
                  delete.element.isEnabled, delete.element.isHittable,
                  band.contains(CGPoint(x: delete.element.frame.midX, y: delete.element.frame.midY)) else {
                throw BehaviorFailure("no unique delete action on the fixture row")
            }
            delete.element.tap()
            XCTAssertTrue(title.firstMatch.waitForNonExistence(timeout: 10), "the previous fixture download survived cleanup")
        }
        XCTAssertFalse(retries.firstMatch.exists)
        XCTAssertFalse(downloadedProbeChapter(app).exists)
        let back = bar.buttons.matching(NSPredicate(format: "label IN {'足迹','返回','Back'}"))
        guard back.count == 1, back.element.isHittable else { throw BehaviorFailure("no unique downloads back button") }
        back.element.tap()
        XCTAssertTrue(entry.firstMatch.waitForExistence(timeout: 10), "我的 has no downloads entry after the cleanup")
        try openSearch(app)
        try chooseSource(app, "Callback Probe")

        let field = element(app, "search.field")
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the search tab has no field")
        field.tap()
        field.typeText("probe")
        app.typeText("\n")

        let card = app.scrollViews.buttons.matching(identifier: "search.hit.callback_probe/1")
        guard card.firstMatch.waitForExistence(timeout: 60), card.count == 1,
              card.element.label.contains("Probe Comic") else {
            throw BehaviorFailure("the source did not answer search with the fixture comic")
        }
        card.element.tap()

        let chapter = element(app, "detail.chapter.0")
        XCTAssertTrue(scrollToExist(app, chapter), "the detail page lists no chapter")
        XCTAssertTrue(scrollToHittable(app, chapter), "the chapter row never became tappable")
        chapter.press(forDuration: 1.2)
        let download = app.buttons["下载这一话"]
        guard download.waitForExistence(timeout: 10), download.isEnabled, download.isHittable else {
            throw BehaviorFailure("no download action on a chapter row")
        }
        // The server counts /page.png requests, not chapter identities.
        server.failNextPageRequests(1)
        download.tap()
        let queued = app.alerts["已加入下载"]
        guard queued.waitForExistence(timeout: 15), app.alerts.count == 1,
              queued.buttons.count == 1, queued.buttons["好"].exists,
              queued.buttons["好"].isEnabled, queued.buttons["好"].isHittable else {
            throw BehaviorFailure("missing the download queue acknowledgement")
        }
        queued.buttons["好"].tap()
        XCTAssertTrue(queued.waitForNonExistence(timeout: 10))
        XCTAssertEqual(app.alerts.count, 0)

        tab(app, "我的")
        XCTAssertTrue(entry.firstMatch.waitForExistence(timeout: 15), "我的 has no downloads entry")
        XCTAssertEqual(entry.count, 1)
        entry.element.tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 15))

        let retry = failures.buttons.matching(identifier: "download.retry")
        guard retry.firstMatch.waitForExistence(timeout: 30), failures.count == 1,
              retries.count == 1, retry.count == 1, retry.element.isEnabled, retry.element.isHittable else {
            throw BehaviorFailure("the failed download is not listed with a unique retry")
        }
        XCTAssertTrue(failures.element.staticTexts["源返回错误:image HTTP 500"].exists)
        XCTAssertFalse(downloadedProbeChapter(app).exists)
        retry.element.tap()

        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 90),
                      "the retry did not produce a downloaded chapter")
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(title.count, 1)
        XCTAssertTrue(downloadedProbeChapter(app).exists)
        XCTAssertFalse(app.buttons["download.retry"].exists,
                       "the failure is still listed after a successful retry")
    }

    /// The board's drag path: a real drag on the visible handle, the other cards'
    /// relative order, and the same order after a new process.
    ///
    /// Long-press entering arranging is covered by its own case. This one does not
    /// call the layout's move methods: it presses and drags the control a person
    /// would, then reads the card identifiers back from the screen.
    func testBoardDragOrderSurvivesRelaunch() throws {
        let app = launch()
        tab(app, "发现")

        func order() -> [String] {
            // A card's header and its chevron both inherit the card identifier, so
            // the raw list repeats every card. Keeping the first occurrence gives
            // the order a person sees; without this the first two entries are the
            // same card and a drag between them would assert nothing.
            var seen = Set<String>()
            return app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH 'home.card.'"))
                .allElementsBoundByIndex
                .map { String($0.identifier.dropFirst("home.card.".count)) }
                .filter { seen.insert($0).inserted }
        }
        /// Whether `moved` now sits before `other`, with the same cards as before.
        ///
        /// The claim this case makes is relative order, not one flat sequence: on a
        /// multi-column board the cards are read column by column, so dragging one
        /// card shifts every later entry and comparing whole arrays reports a correct
        /// rearrangement as a failure.
        func waitForRelative(_ moved: String, before other: String,
                             set: [String], timeout: TimeInterval = 20) -> (matches: Bool, order: [String]) {
            let deadline = Date().addingTimeInterval(timeout)
            var now: [String]
            repeat {
                now = order()
                if let i = now.firstIndex(of: moved), let j = now.firstIndex(of: other),
                   i < j, Set(now) == Set(set) {
                    return (true, now)
                }
                usleep(200_000)
            } while Date() < deadline
            return (false, now)
        }
        func handle(_ id: String) -> XCUIElement {
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier == %@", "board.handle.\(id)"))
                .firstMatch
        }
        func dropTarget(_ id: String) -> XCUIElement {
            // The title shares home.card.* with other header elements and can sit
            // under the drag handle. The size button is inside the card's drop area.
            app.buttons["home.size.\(id)"]
        }
        func attach(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = name + "-tree"
            tree.lifetime = .keepAlways
            add(tree)
        }

        let edit = app.buttons.matching(NSPredicate(format: "identifier == 'discover.edit'")).firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 20), "发现 has no edit button")

        attach("board-before-arranging")
        let arrangeStart = ProcessInfo.processInfo.systemUptime
        edit.tap()
        // The button's own label is the cheapest proof that arranging started. A
        // drag sent while the board is still animating its controls lands on a
        // card that is moving, and a runner that never waited read that as "the
        // drag does nothing".
        let arrangeBy = Date().addingTimeInterval(10)
        while edit.label != "完成" && Date() < arrangeBy { usleep(200_000) }
        XCTAssertEqual(edit.label, "完成", "编辑 did not put the board into arranging")
        print("NK_BOARD_ARRANGE_ELAPSED_SECONDS=\(ProcessInfo.processInfo.systemUptime - arrangeStart)")
        let before = order()
        print("NK_BOARD_INITIAL=\(before.joined(separator: ","))")
        XCTAssertGreaterThanOrEqual(before.count, 3, "the board shows fewer than three cards")
        let first = before[0], second = before[1], third = before[2]
        attach("board-before-drag")
        let source = handle(second), destination = dropTarget(first)
        XCTAssertTrue(hittable(source), "drag handle for \(second) is unreachable")
        XCTAssertTrue(hittable(destination), "drop target for \(first) is unreachable")

        func logGeometry(_ phase: String) {
            let viewport = app.scrollViews.firstMatch
            print("NK_BOARD_\(phase)_VIEWPORT=\(viewport.exists ? String(describing: viewport.frame) : "absent")")
            // The third card gives a reference point for viewport movement during the drag.
            for (role, element) in [("SOURCE", source), ("DESTINATION", destination),
                                    ("THIRD_CARD", dropTarget(third))] {
                let frame = element.exists ? String(describing: element.frame) : "absent"
                print("NK_BOARD_\(phase)_\(role)_FRAME=\(frame)")
            }
        }
        logGeometry("BEFORE_DRAG")
        // Slow, with a pause before release: SwiftUI's drop target only sees a
        // drag that hovers over it, and the default synthetic drag crosses the
        // card in a few milliseconds, which the runner reported as "the drag
        // changed nothing" while a person's drag reorders the board.
        source.press(forDuration: 1.0, thenDragTo: destination,
                     withVelocity: .slow, thenHoldForDuration: 0.6)
        attach("board-after-drag")
        logGeometry("AFTER_DRAG")
        let afterDrag = waitForRelative(second, before: first, set: before)
        print("NK_BOARD_AFTER_DRAG=\(afterDrag.order.joined(separator: ","))")
        let previousFailureMode = continueAfterFailure
        continueAfterFailure = true
        XCTAssertTrue(afterDrag.matches,
                      "dragging \(second) before \(first) produced \(afterDrag.order), expected it before \(first)")
        continueAfterFailure = previousFailureMode

        edit.tap()
        app.terminate()
        app.launch()
        tab(app, "发现")
        XCTAssertTrue(edit.waitForExistence(timeout: 20))
        edit.tap()
        let afterRelaunch = waitForRelative(second, before: first, set: before, timeout: 30)
        print("NK_BOARD_AFTER_RELAUNCH=\(afterRelaunch.order.joined(separator: ","))")
        attach("board-after-relaunch")
        XCTAssertTrue(afterRelaunch.matches,
                      "after relaunch the board is \(afterRelaunch.order), expected \(second) before \(first)")

        // Put the starting arrangement back. Reordering the same two cards is the
        // inverse of the drag above and keeps the next case's layout unchanged.
        if ProcessInfo.processInfo.environment["NK_DRAG_KEEP"] != "1" {
            XCTAssertTrue(handle(second).waitForExistence(timeout: 10),
                          "arranging shows no handle for the moved card")
            // The inverse drag needs the card that follows `first` on screen. At the
            // accessibility text sizes it is below the fold, so the restore is only
            // attempted when the gesture has somewhere real to land; otherwise the
            // arrangement is left as the forward drag made it, which is what the
            // forward assertion already proved.
            // Putting the arrangement back is housekeeping for the next case, not a
            // claim of its own: on a multi-column board the drag to a card in another
            // column is not a reordering gesture, and the restore then simply does not
            // happen. That is reported, not asserted, so a correct forward drag and
            // relaunch are not turned into a failure by the cleanup.
            if hittable(dropTarget(third)) {
                handle(second).press(forDuration: 1.0, thenDragTo: dropTarget(third),
                                     withVelocity: .slow, thenHoldForDuration: 0.6)
                if !waitForRelative(first, before: second, set: before).matches {
                    print("NK_DRAG_RESTORE_NO_EFFECT: board is \(order()); left as the forward drag made it")
                }
            } else {
                print("NK_DRAG_RESTORE_SKIPPED: \(third) is off screen at this text size")
            }
        }
        edit.tap()
    }
}
