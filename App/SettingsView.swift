import NekularityKit
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    /// `#RRGGBB` or `#RRGGBBAA`. A theme file is written by hand, so a colour
    /// that will not parse falls back to the system's rather than drawing black.
    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else { return nil }
        let hasAlpha = text.count == 8
        let r = Double((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = Double((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = Double((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? Double(value & 0xFF) / 255 : 1
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

/// Device, reading, source connections, calendar and appearance preferences.
struct SettingsView: View {
    let magpie: MagpieAccounts
    @Environment(ThemeStore.self) private var themes
    @Environment(TideInterfaceStore.self) private var interfaces: TideInterfaceStore
    @Environment(\.tideTabVisibility) private var tabVisibility
    @Environment(DownloadStore.self) private var downloads
    @Environment(VideoLibraryStore.self) private var media
    @Environment(ProfileStore.self) private var profiles
    @Environment(MetadataStore.self) private var metadata
    @Environment(BangumiStore.self) private var bangumi
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var tmdbKey = ""
    @State private var reminders = AiringReminders()
    @State private var remindersOn = false
    @State private var metadataNote: String?
    @Environment(\.switchProfile) private var switchProfile
    @State private var showingProfiles = false
    @State private var importing = false
    @State private var showingThemeLink = false
    @State private var themeLink = ""
    @State private var note: String?
    @State private var showAI = false
    @AppStorage("readerLayout") private var readerLayout: ReaderLayout = .vertical
    @AppStorage("readerRightToLeft") private var readerRightToLeft = false
    @AppStorage("readerAutoNext") private var readerAutoNext = false
    @AppStorage("novelLargeText") private var novelLargeText = false
    @AppStorage("novelBodySize") private var novelBodySize = 18
    @AppStorage("tide.videoRate") private var playbackRate = 1.0

    private var readingSummary: String {
        novelLargeText ? "大字 · \(readerLayout.title)" : readerLayout.title
    }

    private var videoBytes: Int64 { Int64(media.items.reduce(0) { $0 + $1.bytes }) }
    private var total: Int64 { max(1, videoBytes + downloads.totalBytes) }

    var body: some View {
        NavigationStack {
            List {
                Section("设备与环境") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("空间占用", systemImage: "internaldrive").font(.headline)
                            Spacer()
                            Text(Self.size(videoBytes + downloads.totalBytes)).foregroundStyle(.secondary)
                        }
                        GeometryReader { proxy in
                            HStack(spacing: 2) {
                                bar(width: proxy.size.width * Double(videoBytes) / Double(total),
                                    color: .blue)
                                bar(width: proxy.size.width * Double(downloads.totalBytes) / Double(total),
                                    color: .orange)
                            }
                            .clipShape(Capsule())
                        }
                        .frame(height: 7)
                        .background(.quaternary, in: Capsule())
                        .accessibilityHidden(true)
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 14))
                        layout {
                            legend("视频", color: .blue, value: Self.size(videoBytes))
                            legend("下载", color: .orange, value: Self.size(downloads.totalBytes))
                        }
                        .font(.footnote)
                    }
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)

                    Button { showingProfiles = true } label: {
                        CollectionRow(title: "当前环境", detail: profiles.active.name, symbol: "person.crop.circle")
                    }
                    .accessibilityIdentifier("settings.profiles")
                    if profiles.profiles.count > 1 {
                        Text("共 \(profiles.profiles.count) 个环境").font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section("阅读设置") {
                    NavigationLink {
                        Form {
                            Section("小说") {
                                Picker("正文字号", selection: $novelBodySize) {
                                    ForEach(Array(stride(from: 16, through: 28, by: 2)), id: \.self) { size in
                                        Text("\(size) pt").tag(size)
                                    }
                                }
                                .pickerStyle(.menu).accessibilityValue("\(novelBodySize) pt")
                                .accessibilityIdentifier("settings.bodySize")
                                Button { novelLargeText.toggle() } label: {
                                    LabeledContent("放大正文", value: novelLargeText ? "开启" : "关闭")
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel("放大正文")
                                .accessibilityValue(novelLargeText ? "开启" : "关闭")
                                .accessibilityIdentifier("settings.novelLargeText")
                            }
                            Section("漫画") {
                                Picker("排版", selection: $readerLayout) {
                                    ForEach(ReaderLayout.allCases) { Text($0.title).tag($0) }
                                }
                                if readerLayout == .paged {
                                    Toggle("从右向左翻页", isOn: $readerRightToLeft)
                                } else {
                                    Toggle("自动接续下一章", isOn: $readerAutoNext)
                                }
                            }
                        }
                        .themedPage()
                        .navigationTitle("阅读偏好")
                    } label: {
                        LabeledContent("阅读偏好", value: readingSummary)
                    }
                    .accessibilityLabel("阅读偏好")
                    .accessibilityValue(readingSummary)
                    .accessibilityIdentifier("settings.reading")
                    Picker("播放速度", selection: $playbackRate) {
                        ForEach([0.5, 0.75, 1, 1.25, 1.5, 2], id: \.self) { rate in
                            Text(String(format: "%g×", rate)).tag(rate)
                        }
                    }.pickerStyle(.menu).accessibilityValue(String(format: "%g×", playbackRate))
                        .accessibilityIdentifier("settings.playbackRate")
                }

                Section("来源与服务") {
                    NavigationLink {
                        SourcesView(magpie: magpie)
                    } label: {
                        Label("漫画源与视频源", systemImage: "puzzlepiece.extension")
                    }
                    .accessibilityIdentifier("settings.sources")
                    NavigationLink {
                        BackupView()
                    } label: {
                        Label("备份与恢复", systemImage: "externaldrive.badge.timemachine")
                    }
                    .accessibilityIdentifier("settings.backup")
                    LabeledContent("漫画源登录", value: "在源的设置里登录")
                        .foregroundStyle(.secondary)
                    NavigationLink {
                        ServicesView()
                    } label: {
                        Label("服务", systemImage: "shippingbox")
                    }
                    .accessibilityIdentifier("settings.services")
                    Button { showAI = true } label: {
                        Label("AI 供应商与标准接口", systemImage: "sparkles")
                    }
                    .accessibilityIdentifier("settings.ai")
                }

                Section {
                    SecureField(metadata.hasKey ? "已保存,粘贴新 key 可替换" : "TMDB API key",
                                text: $tmdbKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("settings.tmdbKey")
                    HStack {
                        Button("保存") { saveKey() }
                            .disabled(tmdbKey.trimmingCharacters(in: .whitespaces).isEmpty)
                        Spacer()
                        if metadata.hasKey {
                            Button("清除", role: .destructive) {
                                do {
                                    try metadata.setKey("")
                                    tmdbKey = ""
                                    metadataNote = "已清除"
                                } catch {
                                    metadataNote = error.localizedDescription
                                }
                            }
                        }
                    }
                    if let metadataNote {
                        Text(metadataNote).font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("追剧日历 · 播出日期")
                } footer: {
                    Text("TMDB 的 key 或 v4 令牌,都存在钥匙串里。用它把剧名对到播出日期,日历才有「即将播出」。")
                }

                Section {
                    Toggle("追剧提醒", isOn: $remindersOn)
                        .accessibilityIdentifier("settings.reminders")
                        .onChange(of: remindersOn) { _, on in
                            Task { await toggleReminders(on) }
                        }
                    Button {
                        Task { await syncReminders() }
                    } label: {
                        Label("立即同步提醒", systemImage: "bell.badge")
                    }
                    .disabled(!reminders.authorised)
                    .accessibilityIdentifier("settings.reminders.sync")
                    if reminders.authorised {
                        Text("已安排 \(reminders.pending) 条").font(.caption).foregroundStyle(.secondary)
                    }
                    if let message = reminders.message {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("追剧日历 · 通知")
                } footer: {
                    Text("在播出日当天上午提醒。日期来自 TMDB;没有 key 时没有日期,也就没有提醒。")
                }

                Section("外观") {
                    // Bound to the reader's choice, not to what the app draws: dark is
                    // the first-launch default, and showing it as 暗 would say the
                    // reader picked it. Choosing still writes, so a stored 亮/暗 or an
                    // explicit 跟随系统 outlives a relaunch.
                    Picker("亮暗", selection: Binding(
                        get: { themes.appearanceSelection },
                        set: { themes.select(appearance: $0) }
                    )) {
                        ForEach(ThemeAppearance.allCases, id: \.self) { appearance in
                            Text(appearance.label).tag(appearance)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.appearance")
                    ForEach(themes.all) { theme in
                        Button { themes.select(theme) } label: {
                            HStack {
                                Circle().fill(Color(hex: theme.accent) ?? .accentColor)
                                    .frame(width: 18, height: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(theme.name)
                                    if let author = theme.author {
                                        Text(author).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if themes.active.id == theme.id {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                        .swipeActions {
                            if !BuiltinThemes.all.contains(where: { $0.id == theme.id }) {
                                Button("删除", role: .destructive) { themes.remove(theme) }
                            }
                        }
                    }
                    Button { importing = true } label: {
                        Label("导入主题文件", systemImage: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("settings.importTheme")
                    Button {
                        themeLink = ""
                        showingThemeLink = true
                    } label: {
                        Label("从链接安装主题", systemImage: "link")
                    }
                    .accessibilityIdentifier("settings.themeFromLink")
                }

                Section("界面") {
                    NavigationLink {
                        TideInterfaceStudioView()
                    } label: {
                        LabeledContent("界面主题与编排", value: interfaces.appliedTitle)
                    }
                    .accessibilityIdentifier("settings.interface")
                    Text("官方《汐页》和用户界面共用同一渲染器；未应用时保持原首页。")
                        .font(.caption).foregroundStyle(.secondary)
                    NavigationLink {
                        TidePermissionCenterView()
                    } label: {
                        Label("权限与记录", systemImage: "lock.shield")
                    }
                    .accessibilityIdentifier("settings.interfacePermissions")
                }

                Section("诊断与版本") {
                    NavigationLink { DiagnosticsView() } label: {
                        Label("自检", systemImage: "stethoscope")
                    }
                    .accessibilityIdentifier("settings.diagnostics")
                    LabeledContent("版本", value: Self.version)
                    LabeledContent("Core", value: CoreVersion.short)
                }
            }
            .navigationTitle("设置")
            .toolbar(tabVisibility, for: .tabBar)
            .themedPage()
            .sheet(isPresented: $showingProfiles) {
                ProfilesView(profiles: profiles, switchTo: switchProfile)
            }
            .sheet(isPresented: $showAI) { MagpieProvidersView(accounts: magpie, showsClose: true) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    do {
                        try themes.install(data: Data(contentsOf: url))
                        note = "已导入主题，在上面的列表里选中它即可"
                    } catch {
                        note = (error as? CoreError)?.message ?? error.localizedDescription
                    }
                case .failure(let error):
                    note = error.localizedDescription
                }
            }
            // A sheet, not a second alert: SwiftUI keeps one alert per view, and the
            // older one is the result message. Two of them meant one silently never
            // appeared.
            .sheet(isPresented: $showingThemeLink) {
                NavigationStack {
                    Form {
                        Section {
                            TextField("https://…/theme.json", text: $themeLink)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("settings.themeLinkField")
                        } footer: {
                            Text("粘贴一个主题 JSON 的地址。装好后在上面的列表里选中它。")
                        }
                        Section {
                            Button("安装") { Task { await installThemeFromLink() } }
                                .accessibilityIdentifier("settings.themeLinkInstall")
                        }
                    }
                    .themedPage()
                    .navigationTitle("从链接安装主题")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showingThemeLink = false }
                        }
                    }
                }
                .presentationDetents([.medium])
            }
            .alert(note ?? "", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
                Button("好") { note = nil }
            }
        }
    }

    /// Installs a theme from a URL, through the same store path as a picked file.
    private func installThemeFromLink() async {
        let text = themeLink.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only the shape of a link is checked here; the store enforces HTTPS, so a
        // caller that bypasses this screen does not get a weaker rule. The error is
        // shown here because this is where the address was typed.
        guard let url = URL(string: text), url.host != nil else {
            note = "这不是一个可用的链接"
            return
        }
        do {
            try ThemeSource.validate(url)
            try await themes.install(from: url) { address in
                try await ThemeSource.fetch(address)
            }
            showingThemeLink = false
            note = "已安装主题，在上面的列表里选中它即可"
        } catch {
            note = (error as? CoreError)?.message ?? error.localizedDescription
        }
    }

    private func bar(width: Double, color: Color) -> some View {
        Rectangle().fill(color).frame(width: max(0, width))
    }

    private func legend(_ name: String, color: Color, value: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("\(name) \(value)").foregroundStyle(.secondary)
        }
    }

    private static func size(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    static var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "?"
    }

    /// Saving is also the check: a key that the source rejects is worse than no
    /// key, because the calendar would then quietly show nothing for ever.
    private func saveKey() {
        let key = tmdbKey
        tmdbKey = ""
        metadataNote = "正在验证…"
        Task {
            do {
                try await metadata.setPreferredKey(key)
                let found = try await metadata.search(query: "Severance")
                metadataNote = found.isEmpty ? "key 可用" : "key 可用,能查到剧集"
            } catch {
                metadataNote = error.localizedDescription
            }
        }
    }


    private func toggleReminders(_ on: Bool) async {
        guard on else {
            await reminders.cancelAll()
            return
        }
        guard await reminders.requestAuthorisation() else { return }
        await syncReminders()
    }

    /// Plans from what the metadata store already knows, plus the Bangumi shows in
    /// 「在看」. TMDB and Bangumi answer different questions — one knows broadcast
    /// dates for western shows, the other has the Chinese title and the episode
    /// list — and a reminder is a date either way, so the two lists are merged
    /// before planning.
    private func syncReminders() async {
        var shows = metadata.upcoming(within: 30, from: Date()).map(\.info)
        if bangumi.hasToken {
            shows += await bangumi.airingShows()
        }
        let plan = AiringPlan.plan(shows, days: 30)
        await reminders.sync(plan: plan)
    }

}
