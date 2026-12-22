# 公开接口与存档迁移

[English](MIGRATION.en.md) | 简体中文 · [开发指南](DEVELOPMENT.md)

升级 Kit 时先搜索下列旧调用，再用隔离副本验证旧数据、写入、重启和降级。发布证据需取自[同一构建](RELEASE.md)。

## 媒体身份和鉴权

| 旧用法 | 当前调用 | 调用方要保留的语义 |
|---|---|---|
| `MediaServerClient.imageURL(base:id:token:)` 已移除 | `MediaServerStore.artwork(serverID:itemID:client:)` 异步返回 `Data`，视图用 `MediaServerArtwork(serverID:itemID:)` | `MediaItem.poster` 由客户端生成相对路径或 `nil`。按环境实例、服务器会话和作品区分图像，不拼接鉴权 URL |
| `playURL(server:token:item:)` 已移除 | `MediaServerStore.openPlayback(server:itemID:client:)` 返回 `Playback`，内部调用 `MediaServerClient.play(server:token:itemID:)` | 保留开播句柄，将 `playback.play` 整体传给播放器，保留 `requestHeaders` 中的 `X-Emby-Authorization`。本机文件不得带该头 |
| 按显示名查、删或续播服务器记录 | `ShelfStore.entry(serverID:id:)`、`forgetHistory(serverID:id:)`、`playbackStart(serverID:videoID:)` | 保存时携带 `serverID`。`ShelfHistory.key` 当作不透明标识。普通来源仍按来源和作品查，不匹配服务器行 |

[媒体客户端](../Sources/NekularityKit/Media/MediaServer.swift) 接受含主机的 HTTP(S) 根地址和代理子路径，省略协议会补 HTTP。拒绝用户信息、查询和片段。优先填写 HTTPS。仅 Jellyfin 与 Emby 走这套接口。原生客户端只跟随协议、主机、端口相同且无用户信息的跳转。`InsecureIfLocalDelegate` 对本地主机有证书信任例外，须在可信网络核实目标。封面和连接检测须丢弃已换凭据或已移除会话的结果。401/403 后重新验证，另测引擎在跳转时是否保护播放请求头。

[书架](../Sources/NekularityKit/Shelf/ShelfStore.swift) 沿用原 JSON 字段。服务器按 `serverID` 与作品 ID 去重，旧记录缺 ID 时不按同名服务器补全。读入可解码书架时清理服务器及可识别旧媒体封面的不安全引用，未知封面可能变占位图。写失败时检查 `hasPendingWrites`，修复存储后重试 `flush()` 并冷启核对。原备份、救援副本和无法解码的文件需另查，历史上已被覆盖的记录无法推断恢复。

验证两台同名服务器、相同条目 ID、改名、删除、同名普通源、重启及虚拟令牌只出现在允许的请求头。运行 `swift test --filter 'ShelfServerHistory|MediaArtworkPrivacy|MediaSession|MediaServer'`。回退先撤消费者。若播放器不能安全传头，停用受影响的远端路径，保留本机播放和清理逻辑。

[服务器浏览](../App/MediaServersView.swift)、[媒体库](../App/MediaHubView.swift)和[继续观看](../App/RexContinueWatching.swift)的服务器分支都在开播时绑定服务器、账号、令牌和条目。播放器回调先用 `isCurrentPlayback(_:)` 核对句柄，再记本地历史并直接调用 `reportProgress(_:seconds:)` 入队。不要另起任务打乱入队顺序，也不要为旧回调重取新令牌。

[MediaServerStore](../Sources/NekularityKit/Media/MediaServerStore.swift) 在单个实例内按服务器 ID、类型、根地址、用户 ID 和条目 ID 串行上报。同一组按回调顺序发送，允许后退和从零重播。前一次失败不阻塞下一次。重开同一条目会淘汰旧句柄，新上报仍等待已发出的请求结束。返回任务的 `.sent`、`.failed` 和 `.discarded` 表示本地处理结果，丢弃迟到结果不能撤回已发送的请求。Kit 提供 `retireProgressReports()` 和 `finishProgressReports()`，此版本的环境切换尚未调用它们。跨实例顺序和真实服务器进度须另验。

## 归档读取与取消

[下载归档](../Sources/NekularityKit/Download/DownloadStore.swift) 中，已有页图与记录摘要不符或摘要数组缺项时，加载器在查缓存前报损坏，需重新下载。只有整份摘要数组缺失才按旧档处理，按当前字节区分缓存并检查能否解码。文件缺失或无法读取按未命中处理。普通阅读请求允许联网补取，禁止联网且无可用缓存或副本时失败。`bytes(for:)` 会把读取错误折为 `nil`，不能单凭返回值区分缺失与损坏。

单章移除、全部清空和 `DownloadStore.retire()` 都会使对应下载尝试失效，取消在途取图并尝试删除该次未发布的目录。迟到结果不能覆盖重下版本。单章取消不影响其他任务，退役会清空队列并保留已完成章节和已保存的失败记录。删除清单写入失败时保留原文件，检查错误后再重试。

## 环境、标准 AI 和待处理请求

- `ProfileStore` 核对清单、凭据归属和迁移记录。重排或改名不能改变身份。删除重建、回放旧清单或归属无法确认时不得拿走旧凭据，可能需要重新登录。`recoveryRequired` 时保留原件，恢复一致的清单与归属记录后重开。不要删除一份记录来强迫认领。
- `StandardAIKeyStore(service:)` 与 `StandardAISettingsStore(defaults:key:)` 取消了服务名和 defaults 的默认值。生产调用使用 [StandardAIProfile](../Sources/NekularityKit/AI/StandardAIStore.swift) 的 `init(root:service:opening:)`。`ProfileEnvironment.standardAI` 提供对应实例。按服务名与环境目录末段派生作用域，在 `StandardAI/<scope>.json` 写厂商配置，Keychain 按作用域和厂商存键。旧全局 `standardAI` 配置和共享密钥不自动接管。
- 每次打开生成新的 `opening`。请求用 `StandardAIRequest.start(in:operation:receive:failure:)` 或 `startStream(in:operation:receive:delta:failure:)` 传当前实例。更换配置、密钥或 `retire()` 会使注册请求失效。配置损坏须先修复再访问密钥。降级不要把新凭据复制回共享槽。
- `SourcePromptQueue.suspend()` 先停止接收再结束当前和排队回答。`resumeAfterFailedSwitch()` 只接收新提示。`BangumiStore.refresh(type:)` 核对账号和请求身份。用 `swift test --filter 'ProfileStore|ProfileUpgrade|StandardAIProfile|SourcePromptQueue|BangumiRefreshIsolation'` 覆盖切换失败、双提示、退出和反序回调。

## 服务包调用方

适配 [ServiceStore](../Sources/NekularityKit/Service/ServiceStore.swift) 的异步接口时，将旧的同步刷新与移除改成 `await services.reload()` 和 `await services.remove(id)`。展示运行面板前检查 `await store.describe(record)` 的布尔结果、Store 实例及任务取消状态。返回 `true` 表示这次描述仍适用，方法列表可能为空，仍需处理 `ping` 回退。

同目录同包调用互斥，安装和移除占用整个服务目录。移除已提交后仍须清理账号和运行器。清理失败时保留具体原因，不能把已移除的包当作仍在。降级前同步调整 UI 调用点并保留后台执行和授权复核。

[SwitchProfileAction](../App/ProfileEnvironment.swift) 从只接收目标 ID 的异步闭包改为 `@MainActor (String, @MainActor (Bool) -> Void) async throws -> Void`。设置和足迹将同一入口传给 [ProfilesView](../App/ProfilesView.swift)。选择已有环境和创建成功后都调用 `try await switchTo(profile.id) { ... }`。回调只标记可取消的等待阶段，结束等待不代表切换成功。核对 `activeID` 后再关闭页面。

[AppModel](../App/NekularityApp.swift) 改为先调用 `ServiceStore.prepareForSwitch(valid:waiting:)`。只有当前实例正在安装或移除服务包时才等待这一次写入、相关清理与列表刷新，期间显示目标。取消只结束选择任务，保留新建环境和独立写入。操作失败时提示原因并留在原环境。两种情况都不会在后续写入时自动切换。

等待成功后复核服务实例、打开代次、写入身份、原环境及目标有效性。没有服务包写入时直接继续。`prepareForSwitch` 内部调用 `suspendForSwitch()` 使旧服务结果失效。

返回后先调用 [MagpieAccounts](../Sources/NekularityKit/Magpie/MagpieAccounts.swift) 的 `retire()`，再暂停源提示、退役标准 AI，进入 `.starting` 后调用 `await env.magpie.finishWrites()`。只等待已开始的凭据、选项或包文件写入，无需等待包发现、引擎调用或登录轮询。此时不再触发服务包的可取消等待回调。写入结束后才暂停小组件发布并调用 `ProfileStore.prepareSwitch`。

若后续切换失败，服务和提示队列用 `resumeAfterFailedSwitch()` 恢复接收。Magpie 则用原环境目录、Keychain 服务名及原 `CoreHost` 调用 `makeMagpie(root:service:host:)` 新建实例，标准 AI 也使用新的 `opening`。回滚或重新打开同一环境时，不得复用旧运行器或选项句柄。

可用 `swift test --filter ServiceProfileSwitchTests` 检查等待、自动切换、取消、目标失效和构建失败后的重试。用 `swift test --filter MagpieProfileLifecycleTests` 检查已开始的写入能完成、旧登录与刷新结果不能回写，以及回滚和 A → B → A 后的隔离。目标名称、取消按钮、失败提示及新建后取消仍能再次选择，尚需在设备上验证。

## 备份导入的写入结果与重试

[BackupView](../App/BackupView.swift) 导出时只向 `CoreClient.exportBackup` 传最近搜索和漫画源键，后者用 `SourceStore.allValues` 合并设置与私有数据，同名时私有数据优先，交 Core 生成源备份。没有把本地 `ShelfStore` 或 Cookie 罐交给导出器。导入器能接受外部备份的历史、收藏夹、页收藏和可选 Cookie，不能据此推断导出覆盖相同范围。

1. `planBackup` 生成预览，确认后才调用 [BackupImporter.apply](../Sources/NekularityKit/Backup/BackupImporter.swift)。已安装源不覆盖。为新装且标识匹配的漫画源查询设置声明。成功的空声明允许写私有数据，查询失败则设置和数据都不写。部分失败只保留未完成字段。
2. 书架批量合并，仍有待写项时重试 `flush()`，确认写入再计数。`SearchHistoryStore.mergeForBackup` 返回已保存数和待重试词，失败时不发布候选列表。Cookie 逐目标核对存储实例与源代次。`cookiesAdded` 包含 `sessionCookiesAdded`，后者不落盘。快照成功而旧撤销记录清理失败时只重试清理，不重复写 Cookie。
3. 调用方读取 `Result.failures`、`canRetry` 和累计计数。在本次结果页将前一次结果交给 `retry(_:library:shelf:searches:jars:progress:)`，只处理剩余项。登录项仍需勾选。重试绑定原服务实例，离开页面或重开后应重新选文件。`pendingRows` 需要先补源再重新规划。用 `swift test --filter 'BackupRestoreFailure|BackupStorageReceipt|BackupCookieImport'` 检查写失败、重复重试和删除重装。

## 界面与其他存储

[工坊存储约定](INTERFACE-PAGES.md) 说明 `DraftRevision`、按记录撤权、旧版本读取和应用恢复。旧客户端可能读不懂新的授权快照，回退必须保留拒绝边界。在旧程序写入前先用副本检查同名服务器去重和草稿保留。

### 原首页布局

App 的 `build` 和 Kit 的 `ProfileEnvironment` 使用 [HomeLayout(directory:profiles:)](../Sources/NekularityKit/Home/HomeLayout.swift)。切换时传入候选环境的 `root`，此时 `activeDirectory` 仍指向旧环境。每个环境独立保存 `home-layout.json`。缺文件时从内置模板开始，读取本身不写盘。已有文件无法解码时显示默认布局，保留原件并设置 `lastError`，修复后重新打开。只有当前环境目录最新打开的可写实例才能保存，原子写入成功后再发布布局。

旧 `HomeLayout(defaults:)` 仍可读写 `homeBlocksV2`。按环境装配时保留旧值，不自动把其中的来源和排序归给任何环境。此版本没有供用户指定旧布局归属的交互。

### 书架收藏与视频待看

在主 actor 上保留生成当前选择的快照。提交时将这份快照传给 `expecting:`，避免在写入前重新取值而跳过冲突检查。漫画和小说的 `setFavorite(_:kept:expecting:)` 明确设置收藏状态，校验所属实例与收藏版本。仅更新阅读进度会改变目录快照，仍允许提交原收藏意图并保留新进度。收藏版本已变时先刷新并重新确认选择。

| 快照与内容 | 移除命令和回执 | 撤销命令 |
|---|---|---|
| [ShelfStore.catalogSnapshot](../Sources/NekularityKit/Shelf/ShelfStore.swift) 含历史与收藏夹 | `removeFromAllFolders(_:expecting:)` 返回各收藏夹实际移除的 `[RemovedFavorite]` | `restoreFavorites(_:)` |
| [NovelShelfStore.catalogSnapshot](../Sources/NekularityKit/Novel/NovelShelfStore.swift) 含小说条目与进度 | `removeSelection(_:expecting:)` 返回 `SelectionRemoval` | `restoreSelection(_:)` |
| [ProfileStore.watchlistSnapshot](../Sources/NekularityKit/Profile/ProfileStore.swift) 含环境、数据与读取错误 | `removeWatchlist(_:expecting:)` 按来源键和作品 ID 组成的 `key/id` 移除，返回 `WatchlistRemoval` | `restoreWatchlist(_:)` |

视频待看优先读当前环境的 `video-watchlist.json`。仅当文件不存在时才读取 defaults 中的 `videoWatchlist.<activeID>`，读取旧值不会创建文件。若读取或解析失败，检查快照的 `error`，保留原件，修复后重新打开环境。不要用空表覆盖，也不要回退到旧镜像。`commitWatchlist(_:expecting:)` 核对环境、本次打开、修订和存储内容，写入成功后才发布新快照并更新镜像。成功切换或重新打开后丢弃旧快照和回执，即使 A → B → A 后数据相同也不能复用。切换失败时原环境的待看快照仍有效。

三个存储分别提交。只按写入确认后返回的实际移除回执提供撤销，空回执不计为移除。部分失败时保留已成功项的回执，只重试失败部分。撤销写入失败可保留相应回执再试。撤销只补回仍缺失的条目，保留后来新增的条目和更新后的元数据。同一条目重新加入后再次移除，只能用最近一次移除的回执。拒绝跨实例或已过期的撤销。用 `swift test --filter 'ShelfCatalogTests|NovelShelfCatalogTests|WatchlistCatalogTests'` 核对写失败、过期回执与重开行为。

订阅地址 `lastIndexURL`、搜索选择 `searchSource`、小说选择 `novelSource` 及部分展示偏好仍用应用级 defaults。测试时同时检查根目录、凭据和界面选择，不要据此承诺所有偏好按环境隔离。
