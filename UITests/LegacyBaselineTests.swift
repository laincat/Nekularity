import XCTest

/// Run alone on a clean, seeded simulator with parallel testing disabled (the
/// chapter and video fixtures use a fixed simulator loopback port). Anchors are
/// controls or content from the shipped views, never IDs supplied by the router.
final class LegacyBaselineTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        #if DEBUG && !NEKULARITY_UIKIT_TESTS
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NK_LEGACY_CAPTURE"] == "1", "Set NK_LEGACY_CAPTURE=1 in the legacy screenshot runner.")
        #else
        throw XCTSkip("Legacy screenshots require the Debug SwiftUI test target.")
        #endif
    }

    @MainActor func testDiscover() throws {
        try capture("discover", bar: "发现", anchor: "discover.start")
    }

    @MainActor func testFeatured() throws {
        try capture("discover.featured", bar: "发现", anchor: "查看详情")
    }

    @MainActor func testHomeEditor() throws {
        try capture("home.editor", bar: "选择源", anchor: "Callback Probe")
    }

    @MainActor func testBrowse() throws {
        try capture("browse", bar: "浏览", anchor: "Probe Comic")
    }

    @MainActor func testSearch() throws {
        try capture("search", bar: "搜索", anchor: "Probe Comic")
    }

    @MainActor func testDetail() throws {
        try capture("detail", bar: "Probe Comic", anchor: "detail.start")
    }

    @MainActor func testComments() throws {
        try capture("comments", bar: "评论", anchor: "Probe comment body")
    }

    @MainActor func testReader() throws {
        let server = try LegacyBaselineHTTP(port: LocalImageServer.fixturePort)
        defer { server.stop() }
        try capture("reader", anchor: "reader.page.1")
    }

    @MainActor func testCategory() throws {
        try capture("category", bar: "Callback Probe", anchor: "分类筛选")
    }

    @MainActor func testSourceSearch() throws {
        try capture("source.search", bar: "callback_probe · probe", anchor: "Probe Comic")
    }

    @MainActor func testShelf() throws {
        try capture("shelf", bar: "书架", anchor: "Probe Comic")
    }

    @MainActor func testSourceFavorites() throws {
        try capture("source.favorites", bar: "Callback Probe 的收藏", anchor: "Probe Comic")
    }

    @MainActor func testLibrary() throws {
        try capture("library", bar: "资源库", anchor: "library.shelf")
    }

    @MainActor func testLocal() throws {
        let server = try LocalImageServer()
        try server.start()
        defer { server.stop() }
        try capture("local", bar: "本地漫画", anchor: "本地画册")
    }

    @MainActor func testLocalReader() throws {
        let server = try LocalImageServer()
        try server.start()
        defer { server.stop() }
        try capture("local.reader", bar: "本地画册", anchor: "local.page")
    }

    @MainActor func testContinueReading() throws {
        try capture("rex.reading", bar: "发现", anchor: "rex.reading.comic.callback_probe.1")
    }

    @MainActor func testContinueWatching() throws {
        try capture("rex.watching", bar: "发现", anchor: "rex.continueWatching.row.video_probe/clip")
    }

    @MainActor func testCalendar() throws {
        try capture("calendar", bar: "阅读日历", anchor: "calendar.month")
    }

    @MainActor func testMine() throws {
        try capture("mine", bar: "我的", anchor: "mine.calendar")
    }

    @MainActor func testBangumi() throws {
        try capture("bangumi", bar: "Bangumi", anchor: "bangumi.connect")
    }

    @MainActor func testBangumiDetail() throws {
        try capture("bangumi.detail", bar: "星塔夜雨", anchor: "星塔夜雨的动画改编。")
    }

    @MainActor func testNovel() throws {
        try capture("novel", bar: "小说", anchor: "novel.item.n1")
    }

    @MainActor func testNovelReader() throws {
        try capture("novel.reader", bar: "第一章 夜雨", anchor: "novel.paragraph.0")
    }

    @MainActor func testNovelDetail() throws {
        try capture("novel.detail", bar: "星塔夜雨", anchor: "novel.summary")
    }

    @MainActor func testNovelAdapt() throws {
        try capture("novel.adapt", bar: "改编", anchor: "adapt.textBase")
    }

    @MainActor func testWebviewLogin() throws {
        let login = try LegacyBaselineHTTP(port: LocalImageServer.fixturePort)
        defer { login.stop() }
        try capture("webview.login", bar: "登录 callback_probe", anchor: "Callback Probe 登录")
    }

    @MainActor func testVideo() throws {
        try capture("video", bar: "视频", anchor: "Probe Clip")
    }

    @MainActor func testVideoDetail() throws {
        try capture("video.detail", bar: "Probe Clip", anchor: "video.episode.line1.ep1")
    }

    @MainActor func testVideoPlayer() throws {
        let server = try LocalImageServer()
        try server.start()
        defer { server.stop() }
        try capture("video.player", bar: "Episode 1", anchor: "video.duration")
    }

    @MainActor func testMediaHub() throws {
        try capture("media.hub", bar: "媒体库", anchor: "mediaHub.search")
    }

    @MainActor func testMediaServers() throws {
        try capture("media.servers", bar: "媒体服务器", anchor: "media.add")
    }

    @MainActor func testMediaServerAdd() throws {
        try capture("media.server.add", bar: "添加服务器", anchor: "media.address")
    }

    @MainActor func testMediaBrowser() throws {
        let jellyfin = try LegacyBaselineHTTP(port: 18732)
        defer { jellyfin.stop() }
        try capture("media.browser", bar: "测试片库", anchor: "星塔夜雨 剧场版")
    }

    @MainActor func testDownloads() throws {
        try capture("downloads", bar: "下载", anchor: "还没有下载")
    }

    @MainActor func testAiring() throws {
        try capture("airing", bar: "设置", anchor: "settings.reminders")
    }

    @MainActor func testSettings() throws {
        try capture("settings", bar: "设置", anchor: "settings.profiles")
    }

    @MainActor func testSources() throws {
        try capture("settings.sources", bar: "漫画源", anchor: "source.callback_probe")
    }

    @MainActor func testSourceDetail() throws {
        try capture("source.detail", bar: "Callback Probe", anchor: "source.settings")
    }

    @MainActor func testSourceSettings() throws {
        try capture("source.settings", bar: "Callback Probe 的设置", anchor: "account.webviewLogin")
    }

    @MainActor func testSourceLog() throws {
        try capture("source.log", bar: "源日志", anchor: "关闭")
    }

    @MainActor func testProfiles() throws {
        try capture("profiles", bar: "环境", anchor: "profile.create")
    }

    @MainActor func testBackup() throws {
        try capture("backup", bar: "备份与恢复", anchor: "backup.export")
    }

    @MainActor func testDiagnostics() throws {
        try capture("diagnostics", bar: "自检", anchor: "复制报告")
    }

    @MainActor func testServices() throws {
        try capture("services", bar: "服务", anchor: "导入服务包")
    }

    @MainActor func testServiceRun() throws {
        try capture("service.run", bar: "运行 本地服务", anchor: "service.run.payload")
    }

    @MainActor func testServiceAccounts() throws {
        try capture("service.accounts", bar: "账号值", anchor: "service.account.key")
    }

    @MainActor func testProviders() throws {
        try capture("magpie.providers", bar: "AI 供应商", anchor: "本地供应商")
    }

    @MainActor func testMagpieSignIn() throws {
        try capture("magpie.signin", bar: "登录 本地供应商", anchor: "本地登录")
    }

    @MainActor func testMagpieChat() throws {
        try capture("magpie.chat", bar: "本地供应商", anchor: "说点什么")
    }

    @MainActor func testMagpieOptions() throws {
        try capture("magpie.options", bar: "本地供应商 开关", anchor: "简洁回复")
    }

    @MainActor func testMagpieUsage() throws {
        try capture("magpie.usage", bar: "本地供应商 用量", anchor: "每周请求")
    }

    @MainActor func testStandardAI() throws {
        try capture("standard.ai", bar: "标准接口", anchor: "standardAI.baseURL")
    }

    @MainActor func testPrompts() throws {
        try capture("prompts", bar: "选择章节", anchor: "第二章")
    }

    private struct Missing: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    @MainActor private func capture(_ id: String, bar: String? = nil, anchor: String) throws {
        let app = XCUIApplication(bundleIdentifier: "com.laincat.nekularity")
        app.launchEnvironment["NK_LEGACY_BASELINE"] = id
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-searchSource", "callback_probe"]
        app.launch()
        defer { app.terminate() }
        do {
            try navigate(id, in: app)
            if let bar, !app.navigationBars[bar].waitForExistence(timeout: 20) { throw Missing("导航栏 \(bar)") }
            let marker: XCUIElement
            if id == "reader" {
                marker = app.images.matching(identifier: anchor).firstMatch
                guard marker.waitForExistence(timeout: 40), !app.frame.intersection(marker.frame).isEmpty else {
                    throw Missing("已解码的阅读器页图 \(anchor)")
                }
            } else {
                marker = try visible(anchor, in: app)
            }
            if id == "local.reader", app.staticTexts["这一页读不出来"].exists { throw Missing("已导入的本地页图") }
            if id == "video.player" {
                let deadline = Date().addingTimeInterval(15)
                var advanced = false
                while !advanced && Date() < deadline {
                    let value = marker.value as? String ?? ""
                    advanced = value.split(separator: ":").contains { (Int($0) ?? 0) > 0 }
                    if !advanced { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
                }
                guard advanced else {
                    throw Missing("播放器时间没有推进")
                }
            }
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "baseline-\(id)"
            shot.lifetime = .keepAlways
            add(shot)
        } catch {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "failure-tree-\(id)"
            tree.lifetime = .keepAlways
            add(tree)
            throw Missing("\(id) 缺少画面证据：\(error.localizedDescription)")
        }
    }

    @MainActor private func navigate(_ id: String, in app: XCUIApplication) throws {
        switch id {
        case "mine", "library", "settings", "airing":
            let tab = id == "mine" ? "我的" : (id == "library" ? "资源库" : "设置")
            let inBar = app.tabBars.buttons[tab].firstMatch
            let button = inBar.waitForExistence(timeout: 2) ? inBar : app.buttons[tab].firstMatch
            guard button.waitForExistence(timeout: 15) else { throw Missing(tab) }
            button.tap()
        case "discover.featured":
            // Frame the actual featured shelf inside Discover. On a tall device
            // the hero may already be visible in the unscrolled Discover capture.
            let heading = try visible("discover.featured", in: app)
            let top = app.frame.height * 0.20
            if heading.frame.minY > top {
                let distance = min(0.48, (heading.frame.minY - top) / app.frame.height)
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75 - distance))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
            }
        case "search":
            try visible("discover.search", in: app).tap()
            let field = try visible("search.field", in: app)
            field.tap()
            field.typeText("probe\n")
        case "comments": try visible("detail.comments", in: app).tap()
        case "reader": try visible("detail.start", in: app).tap()
        case "novel.reader": try visible("novel.chapter.ch1", in: app).tap()
        case "novel.adapt": try visible("novel.adapt", in: app).tap()
        case "video":
            let field = try visible("video.query", in: app)
            field.tap()
            field.typeText("probe\n")
        case "video.player": try visible("video.episode.line1.ep1", in: app).tap()
        case "media.server.add": try visible("media.add", in: app).tap()
        case "webview.login": try visible("account.webviewLogin", in: app).tap()
        default: break
        }
    }

    @MainActor private func visible(_ key: String, in app: XCUIApplication) throws -> XCUIElement {
        let elements = app.descendants(matching: .any)
        let exact = elements.matching(NSPredicate(format: "identifier == %@ OR label == %@ OR placeholderValue == %@", key, key, key)).firstMatch
        // A NavigationLink may combine a title and its subtitle into one accessible row.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", key)).firstMatch
        for attempt in 0..<10 {
            for candidate in [exact, row] where candidate.exists && candidate.isHittable && app.frame.intersects(candidate.frame) {
                return candidate
            }
            if attempt == 0 { _ = exact.waitForExistence(timeout: 12) }
            else { app.swipeUp() }
        }
        throw Missing(key)
    }
}
