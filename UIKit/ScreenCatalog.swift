import Foundation

/// One screen the UIKit shell still owes.
///
/// The list is the migration's own checklist: every entry names the SwiftUI file
/// it replaces, so a person can open that file and read what the UIKit screen has
/// to do. P0 draws each entry as an empty page with its title; nothing here claims
/// a screen works, only that it is known and accounted for.
///
/// An entry is a *screen*, not a file: `MediaServersView.swift` holds three
/// screens and gets three entries, because each of them is a separate thing to
/// migrate and a separate thing to verify.
struct ShellScreen: Identifiable, Hashable, Sendable {
    enum Group: String, CaseIterable, Sendable {
        case reading = "浏览与阅读"
        case media = "视频与媒体"
        case settings = "设置与工具"
        case ai = "AI 与插件"
    }

    let id: String
    let title: String
    /// One line on what the screen is for, as the catalog row shows it.
    let detail: String
    /// The SF Symbol the shipped app would use for this kind of page.
    let symbol: String
    let group: Group
    /// The SwiftUI file this screen comes from.
    let source: String
}

enum ScreenCatalog {
    /// Every screen in `App/`, in an order that reads like the app's own tabs.
    static let all: [ShellScreen] = [
        // 浏览与阅读
        .init(id: "discover", title: "发现", detail: "首页模块：自己排的列表与源提供的区块",
              symbol: "square.grid.2x2", group: .reading, source: "DiscoverView.swift"),
        .init(id: "discover.featured", title: "精选", detail: "源的精选页，横向排列的封面",
              symbol: "sparkles.rectangle.stack", group: .reading, source: "DiscoverFeaturedView.swift"),
        .init(id: "home.editor", title: "首页编辑", detail: "挑一个源与它的浏览页，放进首页模块",
              symbol: "slider.horizontal.3", group: .reading, source: "HomeEditorView.swift"),
        .init(id: "browse", title: "浏览", detail: "源自己声明的分类与列表，不经搜索",
              symbol: "square.stack", group: .reading, source: "BrowseView.swift"),
        .init(id: "search", title: "搜索", detail: "按源搜索，结果是封面网格",
              symbol: "magnifyingglass", group: .reading, source: "SearchView.swift"),
        .init(id: "detail", title: "漫画详情", detail: "简介、章节列表、收藏与继续阅读",
              symbol: "book.closed", group: .reading, source: "ComicDetailView.swift"),
        .init(id: "comments", title: "评论", detail: "源自己的评论区",
              symbol: "text.bubble", group: .reading, source: "ComicCommentsView.swift"),
        .init(id: "reader", title: "阅读器", detail: "一章的翻页、双页、方向与进度记忆",
              symbol: "book.pages", group: .reading, source: "ReaderView.swift"),
        .init(id: "category", title: "分类", detail: "按维度取值后读它返回的列表",
              symbol: "line.3.horizontal.decrease", group: .reading, source: "CategoryView.swift"),
        .init(id: "source.search", title: "源内搜索结果", detail: "点一个标签后的结果页",
              symbol: "tag", group: .reading, source: "SourceSearchSheet.swift"),
        .init(id: "shelf", title: "书架", detail: "阅读历史与收藏，阅读器自己的列表",
              symbol: "books.vertical", group: .reading, source: "ShelfView.swift"),
        .init(id: "source.favorites", title: "源的收藏", detail: "源保存在它那边的收藏，与本地书架不同",
              symbol: "star", group: .reading, source: "SourceFavoritesView.swift"),
        .init(id: "library", title: "内容与源管理", detail: "当前环境的内容与源一览",
              symbol: "rectangle.stack", group: .reading, source: "LibraryView.swift"),
        .init(id: "local", title: "本地漫画", detail: "导入的文件夹与 .cbz 压缩包",
              symbol: "folder", group: .reading, source: "LocalComicsView.swift"),
        .init(id: "local.reader", title: "本地漫画阅读", detail: "读一部导入的漫画",
              symbol: "doc.richtext", group: .reading, source: "LocalComicsView.swift"),
        .init(id: "rex.reading", title: "继续阅读", detail: "首页上通往上次阅读位置的卡片",
              symbol: "bookmark", group: .reading, source: "RexContinueReading.swift"),
        .init(id: "rex.watching", title: "继续观看", detail: "首页上通往上次播放位置的卡片",
              symbol: "play.rectangle", group: .reading, source: "RexContinueWatching.swift"),
        .init(id: "calendar", title: "阅读日历", detail: "一个月读过与看过什么，连续天数",
              symbol: "calendar", group: .reading, source: "CalendarView.swift"),
        .init(id: "mine", title: "我的", detail: "当前环境的阅读与观看记录，按天排列",
              symbol: "person.crop.circle", group: .reading, source: "MineView.swift"),
        .init(id: "bangumi", title: "Bangumi 追番", detail: "连接账号、看收藏、改状态与进度",
              symbol: "dot.radiowaves.left.and.right", group: .reading, source: "BangumiView.swift"),
        .init(id: "bangumi.detail", title: "Bangumi 条目", detail: "一个条目自己的收藏与进度",
              symbol: "text.book.closed", group: .reading, source: "BangumiView.swift"),
        .init(id: "novel", title: "小说", detail: "小说书架与章节",
              symbol: "book", group: .reading, source: "NovelView.swift"),
        .init(id: "novel.reader", title: "小说阅读器", detail: "一章小说的正文与进度",
              symbol: "text.alignleft", group: .reading, source: "NovelView.swift"),
        .init(id: "novel.detail", title: "小说详情", detail: "简介与章节目录",
              symbol: "list.bullet.rectangle", group: .reading, source: "NovelView.swift"),
        .init(id: "novel.adapt", title: "小说改编", detail: "把一章改成分镜并渲染出画面",
              symbol: "wand.and.stars", group: .reading, source: "NovelAdaptView.swift"),
        .init(id: "webview.login", title: "登录网页", detail: "源自己的登录页，由源决定何时算完成",
              symbol: "key", group: .reading, source: "WebviewLoginView.swift"),

        // 视频与媒体
        .init(id: "video", title: "视频源", detail: "一个视频源的搜索结果",
              symbol: "play.tv", group: .media, source: "VideoView.swift"),
        .init(id: "video.detail", title: "视频详情", detail: "剧集列表与播放入口",
              symbol: "film", group: .media, source: "VideoView.swift"),
        .init(id: "video.player", title: "播放器", detail: "AetherEngine 播放一集",
              symbol: "play.circle", group: .media, source: "VideoPlayerView.swift"),
        .init(id: "media.hub", title: "媒体库", detail: "这个环境能播的所有影片，一处可搜索",
              symbol: "rectangle.on.rectangle", group: .media, source: "MediaHubView.swift"),
        .init(id: "media.servers", title: "媒体服务器", detail: "连上 Jellyfin / Emby / Plex",
              symbol: "externaldrive.connected.to.line.below", group: .media, source: "MediaServersView.swift"),
        .init(id: "media.server.add", title: "添加媒体服务器", detail: "地址、账号与令牌",
              symbol: "plus.rectangle.on.rectangle", group: .media, source: "MediaServersView.swift"),
        .init(id: "media.browser", title: "媒体库浏览", detail: "一台服务器自己的目录",
              symbol: "folder.badge.person.crop", group: .media, source: "MediaServersView.swift"),
        .init(id: "downloads", title: "下载", detail: "留在本机的章节，占用与清理",
              symbol: "arrow.down.circle", group: .media, source: "DownloadsView.swift"),
        .init(id: "airing", title: "放送提醒", detail: "开播时间与提醒",
              symbol: "bell.badge", group: .media, source: "AiringReminders.swift"),

        // 设置与工具
        .init(id: "settings", title: "设置", detail: "设备、阅读、源连接、日历与外观",
              symbol: "gearshape", group: .settings, source: "SettingsView.swift"),
        .init(id: "settings.sources", title: "源", detail: "已安装的源，从 URL 或索引安装",
              symbol: "puzzlepiece", group: .settings, source: "SourcesView.swift"),
        .init(id: "source.detail", title: "源详情", detail: "一个源的状态、设置与登录",
              symbol: "puzzlepiece.extension", group: .settings, source: "SourcesView.swift"),
        .init(id: "source.settings", title: "源设置", detail: "源自己声明的设置项，按类型画",
              symbol: "switch.2", group: .settings, source: "SourceSettingsView.swift"),
        .init(id: "source.log", title: "源日志", detail: "源打印了什么，每行带来源",
              symbol: "text.append", group: .settings, source: "SourceLogView.swift"),
        .init(id: "profiles", title: "环境", detail: "切换账号，或新建、删除一个环境",
              symbol: "person.2", group: .settings, source: "ProfilesView.swift"),
        .init(id: "backup", title: "备份", detail: "导出这个设备的源与记录，或恢复 .venera 包",
              symbol: "arrow.up.arrow.down.circle", group: .settings, source: "BackupView.swift"),
        .init(id: "diagnostics", title: "自检", detail: "这份构建能说明自己的哪些事，可粘贴",
              symbol: "stethoscope", group: .settings, source: "DiagnosticsView.swift"),
        .init(id: "services", title: "服务", detail: "Core 持有的服务包与它们要的权限",
              symbol: "shippingbox", group: .settings, source: "ServicesView.swift"),
        .init(id: "service.run", title: "运行服务方法", detail: "调用一个服务声明的方法",
              symbol: "bolt", group: .settings, source: "ServiceRunSheet.swift"),
        .init(id: "service.accounts", title: "服务账号", detail: "一个服务可以读的账号值",
              symbol: "person.badge.key", group: .settings, source: "ServiceAccountsView.swift"),

        // AI 与插件
        .init(id: "magpie.providers", title: "Magpie 提供者", detail: "装了哪些插件、谁登录了",
              symbol: "bird", group: .ai, source: "MagpieProvidersView.swift"),
        .init(id: "magpie.signin", title: "Magpie 登录", detail: "按插件声明的登录方式登录",
              symbol: "person.crop.circle.badge.checkmark", group: .ai, source: "MagpieSignInView.swift"),
        .init(id: "magpie.chat", title: "Magpie 对话", detail: "与一个提供者的一次对话",
              symbol: "bubble.left.and.bubble.right", group: .ai, source: "MagpieChatView.swift"),
        .init(id: "magpie.options", title: "Magpie 选项", detail: "插件声明的开关与用户的选择",
              symbol: "switch.2", group: .ai, source: "MagpieOptionsView.swift"),
        .init(id: "magpie.usage", title: "Magpie 用量", detail: "账号额度窗口，按插件的说法",
              symbol: "chart.bar", group: .ai, source: "MagpieUsageView.swift"),
        .init(id: "standard.ai", title: "标准 AI 协议", detail: "OpenAI / Anthropic 协议，用自己的密钥",
              symbol: "brain", group: .ai, source: "StandardAIView.swift"),
        .init(id: "prompts", title: "提示词中心", detail: "源发起的提示、对话框与输入",
              symbol: "text.bubble", group: .ai, source: "PromptCenter.swift"),
    ]

    /// The groups in the order they are drawn, each with its own screens.
    static var grouped: [(group: ShellScreen.Group, screens: [ShellScreen])] {
        ShellScreen.Group.allCases.compactMap { group in
            let screens = all.filter { $0.group == group }
            return screens.isEmpty ? nil : (group, screens)
        }
    }

    /// The first entry of the first group, which the interface test pushes.
    static var first: ShellScreen { all[0] }
}
