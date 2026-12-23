# 架构、接口与状态归属

[English](ARCHITECTURE.en.md) | 简体中文 · [开发指南](DEVELOPMENT.md)

## 从启动到一张页图

[App/NekularityApp.swift](../App/NekularityApp.swift) 中的 `AppModel.start` 打开环境清单，`build` 以目标目录和 Keychain 服务名装配环境，后台创建 Core 并恢复源。`AppModel` 发布当前环境，`RootView` 管每个窗口的导航。下面沿一条阅读请求追踪调用。

1. `SearchView` 提交关键词与源范围。页面模型保留查询代次、结果和翻页游标。`ComicDetailView` 以来源和作品 ID 取得章节，`ReaderView` 选择章节和页。
2. [CoreClient](../Sources/NekularityKit/Core/CoreClient.swift) 在后台队列调用 gomobile，支持取消的调用用 call ID 关联 Swift Task。Core 执行源脚本、构造请求和解析响应。界面只经 Kit 接口取值，`Mobile*` 留在适配层。用 `OrderedJSONDecoder` 或 `JSONValue.parse` 保留键序和数字原文。
3. [CoreHost](../Sources/NekularityKit/Core/CoreHost.swift) 接收 Core 回调，将 HTTP 交给 `URLSessionTransport`，源值交给 `SourceStore`，提示交给 `SourceUI`。`CoreStreamHost` 管每条流的分块、缓冲和关闭。阻塞桥可能等待主线程上的用户回答，禁止从主线程同步进入。
4. `ImageLoader.forDownloads` 连接 `DownloadStore` 与 [ImageLoader](../Sources/NekularityKit/Library/ImageLoader.swift)。非缩略图先查归档索引，在主 actor 外读当前文件并计算摘要，再查解码缓存。缓存键包含归档路径和内容摘要，在途请求还区分联网许可。归档保存的是 `onResponse` 处理后的字节，读取时不重复变换。
5. [ReaderPageState](../Sources/NekularityKit/Reader/ReaderPageState.swift) 按含章节的图片键、像素宽度和重试次数区分请求。每次 `begin(_:)` 签发新标识，只有当前且未取消的请求能提交结果。页面离开时 `close()` 清空状态。`ShelfStore` 另行保存阅读位置。

## 编译边界与依赖

[SwiftPM](../Package.swift) 使用 Swift 6，`NekularityKit` 依赖本地二进制 `VeneraCatCore`，`NekularityKitTests` 依赖 Kit。macOS 平台用于宿主测试。仓库没有桌面 App 目标。[XcodeGen](../project.yml) 生成 iPhone 和 iPad 共用的 `Nekularity`、内嵌的 `TideWidgets` 以及 `NekularityUITests`，启用完整并发检查。扩展直接编译 `TideSnapshot.swift` 和 `TideWidgets.swift`，不链接整个 Kit。

[构建脚本](../scripts/fetch-core.sh) 默认跟随 Core `main`。App 在工程规格中跟随 AetherEngine `main`，由 SwiftPM 解析具体修订。[Dependabot](../.github/dependabot.yml) 管理 Actions。复现时同时记录客户端、Core、引擎与工具链。`CoreService` 和 `CoreMagpie` 各封装自己的桥。媒体服务器、Bangumi 与 TMDB 仍有原生协议路径。新增跨端规则优先在 Core 实现。

## 功能接口索引

下表目录相对 [Sources/NekularityKit](../Sources/NekularityKit/)，视图位于 [App](../App/)。新增调用传最少的值、只读快照或命令。表中每个写入者只管理自己一域。

| 入口和模块 | 输入 → 结果 | 状态与副作用 |
|---|---|---|
| `SourcesView` · `Library/` `Storage/` | 订阅、脚本、选择 → 插件记录与安装错误 | `SourceLibrary` 串行化变更并发布列表，`SourceStore` 分开写记录、设置和私有值。替换失败核对原源仍可用 |
| `DiscoverView` · `Home/` `Search/` | 模块顺序、筛选、已提交词或链接 → 看板、结果或目标 | `HomeLayout` 只管理[原首页布局](MIGRATION.md#原首页布局)，复用已有栏目目录结果。`SearchHistoryStore` 管环境内历史。输入草稿与链接解析不能广播成搜索 |
| `ReaderView` · `Reader/` `Shelf/` | 章节 ID、方向、位置 → 显示页、续读、日历 | 视图持滚动状态，`ShelfStore` 合并高频写并 `flush()`。本地收藏和源端收藏分别确认 |
| `DownloadsView` · `Download/` `Local/` | 页请求或本机归档 → 校验后的离线章节或本地书 | `DownloadStore` 按下载尝试管理任务与临时目录，重下失败保留旧完成版。见[归档读取与取消](MIGRATION.md#归档读取与取消)。`LocalComicStore` 管导入和本地位置 |
| `NovelView` · `Novel/` | 源、章节、段落 → 目录、正文和续读 | `NovelCatalogCoordinator` 与 `NovelReaderCoordinator` 管请求，`NovelShelfStore` 管进度。改编由 `NovelAdaptCoordinator` 调度，`NovelAdaptStore` 写资源和检查点，密钥独立 |
| `TideCollection` · `Profile/` `Shelf/` `Novel/` | 多选、移除、撤销 → 各域结果 | 漫画、小说各写自己的书架，视频待看经 `ProfileStore.commitWatchlist` 先写文件再更新镜像。部分成功只重试失败项 |
| `VideoView` `MediaHubView` · `Video/` `Media/` | 线路与集、本机文件或服务器条目 → `VideoPlay` 和起点 | `VideoPlayerModel` 持有 AetherEngine。`VideoLibraryStore` 管本机文件和进度，`MediaServerStore` 绑定开播账号并按回调顺序上报。调用方先核对[播放身份](MIGRATION.md#媒体身份和鉴权)再记历史 |
| `BackupView` · `Backup/` | `.venera`、已知源、勾选 → Core 计划和逐项结果 | `BackupImporter` 编排安装与合并，各 Store 自写。归档和数据库格式留给 Core |
| `ServicesView` · `Service/` `Metadata/` `Bangumi/` | 方法、账号、剧集 → 结构化结果和播出计划 | `ServiceStore` 管包调用与许可，`MetadataStore` 管缓存，`BangumiStore` 管账号与收藏，`AiringReminders` 仅按[用户的提醒操作](MIGRATION.md#追剧提醒)调度系统通知 |
| `StandardAIView` · `AI/` `Magpie/` `Module/` | 配置和消息 → 模型与回答。模块文本 → 有效设置 | `StandardAIProfile` 与 `MagpieAccounts` 分开管理。`VCModuleStore` 是 Kit 能力。见[扩展契约](KIT-EXTENSIONS.md) |
| `TideInterfaceStudioView` · `Interface/` `Theme/` | 文本和操作 → 预览、差异或应用版本 | 编辑器持临时输入，`TideInterfaceStore` 持版本，`TideAuthorizationStore` 管授权，`ThemeStore` 管应用级外观。见[工坊](INTERFACE-PAGES.md) |
| `TideWidgetBridge` · `Widgets/` | 进度、数量、时间和随机标记 → 快照、活动与入口 | App 写共享文件和许可，扩展只读。入口在当前环境解析，设备验证见[清单](DEVICE-ACCEPTANCE.md) |

## 混合收藏与小组件快照

[TideCollection](../App/TideCollection.swift) 在开始选择时保存漫画、小说和待看的快照，按内容类型区分相同来源和 ID。移除和重试都用原选择的版本。即使条目重加后内容相同，旧选择仍会被拒绝。三个存储分别提交，视图保留成功回执，只重试失败项。撤销只补缺失项，保留新加入的内容。撤销部分失败时，仅保留未完成的回执。见[写入与撤销接口](MIGRATION.md#书架收藏与视频待看)。

小组件的写入方向是 `TideWidgetHost` → `TideWidgetProjection` → `TideWidgetBridge` → `TideSnapshotStore`。

1. [宿主](../App/TideWidgetBridge.swift) 观察漫画与小说目录快照、来源、待看快照和场景状态。投影保留宿主的资料库 ID 与令牌，收到变化时读取最新值，核对当前资料库和待看快照归属。待看文件不可读、JSON 损坏或无法解码为 `[VideoRoute]` 时跳过发布，保留上次有效快照。合法空表会重新计算书架数量与进度，继续观看仍取独立历史。
2. 桥接层拒绝暂停期间和令牌不匹配的发布，并对相同内容去重。[快照存储](../Sources/NekularityKit/Widgets/TideSnapshot.swift) 先写应用私有的到期标记，再撤销旧许可、写入快照，最后写匹配令牌的许可。[扩展](../Sources/TideWidgets/TideWidgets.swift) 只读未过期且许可匹配的快照。下载实时活动由桥接层另接下载回调。
3. 切库前撤销旧许可并暂停发布。成功后清除旧发布状态，为新资料库分配新令牌，即使显示值相同，旧观察回调和已算好的旧快照也不能覆盖新发布。构建失败时 `rollbackSwitch()` 恢复原令牌，有上次成功快照时重新发布该快照，并继续接收变化。见[隔离复验](TESTING.md#混合收藏与小组件隔离复验)。

## 环境切换的提交点

环境目录与 Keychain 服务名隔离实际数据和凭据。首页显示方式、栏目显隐、排序和宽度只影响布局。隐藏栏目保留业务记录、源与插件的安装和启用状态，也不改变更新或推送设置。

`ProfileStore` 持有 `profiles.json`、凭据归属和 `Profiles/<id>/` 的定位。`AppModel.switchProfile` 先调用 `ServiceStore.prepareForSwitch(valid:waiting:)`。当前服务包正在安装或移除时，等待本次写入、相关清理和列表刷新完成，再复核原环境与目标。没有写入时通过校验即可继续。取消等待只取消本次切换，服务包操作继续。操作失败会提示原因。两种情况下都留在原环境，Magpie、源提示、标准 AI 和小组件发布照常工作。详见[服务包调用方迁移](MIGRATION.md#服务包调用方)。

准备通过后，`prepareForSwitch` 在返回前调用 `suspendForSwitch()`，停止旧服务接收新操作并使旧结果失效。随后 App 调用 `env.magpie.retire()` 撤销旧实例的写权，暂停源提示，退役标准 AI 实例并进入 `.starting`。`await env.magpie.finishWrites()` 只等待退役前已开始的持久化写入完成。这一步不提供“取消切换”。

写入收尾后，App 才暂停小组件发布。`prepareSwitch` 先刷新旧书架、小说和改编；若目标资料库 ID 仍有上次退出登记的媒体上报收尾任务，在构建候选环境前先等待其完成并执行 `Task.checkCancellation()`，切到其他资料库则不等待旧库请求；随后使用候选目录与服务名构建新环境，检查取消与身份，再刷新并保存选择。`prepareSwitch` 提交后，App 立即对旧 `MediaServerStore` 同步调用 `retireProgressReports()`，并按原资料库 ID 登记后台 `finishProgressReports()`；切换失败回滚或仅切换界面、隐藏栏目均不触发媒体退役。候选布局只读。首次启动完成装配或切换成功后，App 调用 `ready.home.activate()` 启用布局写入，再用 `bindReminderActions` 绑定下一次手动操作。启动和切换本身不查询通知权限、不枚举、重排或取消通知。切换成功后才让旧媒体上报、下载与改编失去写权并发布新环境。

若暂停小组件发布或 `prepareSwitch` 失败，App 回滚小组件发布，恢复原环境的服务和提示接收，并为原环境新建 `MagpieAccounts` 和 `StandardAIProfile` 实例。旧实例的写权和旧请求均不恢复。`ProfileStore.activate(_:)` 只更新环境选择与待看快照，不会激活布局写入。Kit 的 `ProfileEnvironment` 读取当前环境，候选构建期间当前 ID 仍指向旧环境。测试需覆盖生产装配、切换失败和 A → B → A。成功、失败、进度和结束清理都要核对请求身份，主 actor 不能阻止等待期间的替换。

## 源分区与网络

`Platform/CookieJars` 使用 Core 指定的分区和代次。漫画与小说使用 `comic:<key>`，视频使用 `video:<key>`。普通恢复用 `restore(source:cookies:)`，备份导入用 `restoreForBackup` 取得写入回执，同时断言正确分区有值、裸 key 和其他源无值。禁用、删除或重装后检查迟到响应。验证和登录使用非持久化 WebView，只向目标分区交回答案。`PromptCenter` 通过 `SourcePromptQueue` 管排队、取消和一次性完成。

[ATS](../App/Info.plist) 关闭任意加载，允许本地网络，并为 `lrr.tvc-16.science` 及子域声明例外。[CleartextPolicy](../Sources/NekularityKit/Platform/CleartextPolicy.swift) 在使用它的路径另核本地地址，公网 HTTP 例外只匹配内容源分区和明列主机。主题要求全程 HTTPS。独立媒体客户端、播放器与界面网络门各自核查重定向和凭据，不能从一条路径推断另一条安全。
