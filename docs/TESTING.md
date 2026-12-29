# 测试复跑、夹具与验证边界

[English](TESTING.en.md) | 简体中文 · [开发指南](DEVELOPMENT.md)

`ZZThemeLinkTests` 提示缺少主机服务时，启动专用模拟器，按下文的主题命令重跑。测试被跳过时先查前置条件，不能算通过。以下命令接续[首次构建](DEVELOPMENT.md)，从仓库根目录执行。

## 为改动选择最小回归

在 Mac 上执行 `swift test --no-parallel` 跑完整 Kit。定向使用 `swift test --filter 'Backup|Profile|Cookie'`，把引号内的内容替换为下表对应表达式。查看实际命中的套件，分别记录 Swift Testing 和 XCTest 的运行、失败和跳过项。

| Kit 过滤表达式 | 正向与隔离判据 |
|---|---|
| `SourceAPI`、`SourceLibrary`、`TransportLifecycle`、`CookieJars` | 安装后能恢复。取消、删源和跨域跳转不会把登录状态交给其他分区 |
| `Backup`、`Profile`、`SourcePromptQueue` | 从旧档导入并冷启。拒绝 Cookie、声明读取错误、写失败、切换中断和重复回调分别观察 |
| `ImageLoader`、`Download`、`Shelf`、`Novel` | 共享下载取消一个等待者不影响另一个，坏图不能完成。切章迟到不得改新位置 |
| `Media`、`VideoModels`、`PlaybackProgress` | 同名不同服务器保留独立历史。验证鉴权头、拒绝、移除与迟到回调。起播失败不归零 |
| `Tide`、`Theme` | 旧文迁移、应用恢复、授权竞争、纯预览、主题回退及窗口边界。检查另一个文本的状态与调用次数 |
| `StandardAI`、`Magpie`、`Service`、`Bangumi` | 正常流式与整包、响应头拒绝、取消与退出。A → B → A 不得接受旧请求 |

每例独占目录、键、假主机和响应表。通过正式入口注入替身并控制挂起与返回顺序。不要清空并行测试共用的全局表。构建后检查新用例确实执行。

### 添加订阅与批量安装

在 Mac 上用 `swift test --filter 'SubscriptionBatchTests|SubscriptionFeeds|SourceLibrary|TransportLifecycle'` 检查慢项乱序、同名冲突、错误摘要与身份、写盘失败、取消、资料库切换和重启。`SourceLibrary.installSubscriptions` 按列表顺序提交，每次最多下载 4 个脚本，上一组提交时可预取下一组。生产下载逐个限制为 4 MiB，最多两组脚本在途或待提交。此上限不含 Core 运行时、全库记录、解码和数据转换的内存。

新增漫画由 Core 校验，已占用的键不能覆盖。每组新增只写一次 `plugins.json`，原子保存失败时从末尾撤销新装项并重试其余前缀。如果撤销报错，须在 Core 确认该键已不存在才能重试保存。无法确认时，整组未保存的项都报失败，后续写入和刷新先重试清理。已接受的项在取消后仍须保存或撤销。更新和视频逐项提交，保留快照和身份校验。用挂起的下载验证同键同版本换脚本地址、换订阅或改为直装后，旧更新不能覆盖新选择。进度包含已处理的失败项，成功项须先保存。

「读取订阅」每次联网。添加页只在当前资料库和当前输入下保留本次结果，最多四份，每份下载上限 4 MiB。离开、切库或修改地址会取消任务并丢弃页面数据。安装后按原位置让 Core 重新比较漫画，用最新安装记录匹配视频，保留原有错误和仍可重试的勾选项。

运行 `python3 scripts/benchmark-subscriptions.py` 启动独立的本机 HTTP/1.1 服务。对照时在干净的 `ad009bc4` 副本中使用相同 Core，只复制该脚本和 `Tests/NekularityKitTests/SubscriptionBenchmarkTests.swift` 到对应位置，运行 `python3 scripts/benchmark-subscriptions.py --baseline`。两边交替或分别跑三次，记录中位数。普通测试没有服务端口时跳过这个用例。

每轮 100 个脚本各带 16 KiB 填充，延迟 30 ms，第 1、49、93 项延迟 120 ms。第 32 项返回 HTTP 503，第 74 项声明错误的键。检查 100 次脚本请求、无凭据、98 项成功、两项按原序报告、冷启动一致。首次读取有效索引和延迟 250 ms 返回 503 的索引。默认末尾重比应为 0 次索引请求。用相同驱动在 `95f2c1b` 运行 `--refetch`，保持批量安装并在末尾重新请求两份索引。`--baseline` 则串行安装并重读。三个模式均须保留失效地址的错误和两项可重试脚本。

分别记录 `install`（安装、保存、进度回调）、`compare`（末尾重比，旧路径含重读）和 `total`（两段总计）。计时不含编译、首次读取、重启及 SwiftUI 渲染。下表及后面的发布 Core 数字是增加索引夹具前的安装阶段数据。公网、真机耗时和内存峰值另测。

M4 Mac mini、Xcode 27.3、Core `b8c05d26` 的 Debug 回环实测如下。两边均为 100 次请求、98 项成功，未带 Cookie 或授权头。改后发生乱序，失败位置和冷启动结果一致。

| 安装路径 | 三轮秒数 | 中位秒数 | TCP 连接 | 记录写入 | 列表发布 |
|---|---|---|---|---|---|
| `ad009bc4` 串行 | 6.095 / 6.033 / 6.033 | 6.033 | 100 | 98 | 98 |
| 四路预取、分组保存 | 1.300 / 1.331 / 1.333 | 1.331 | 4 | 25 | 25 |

另用发布 Core `0ed26a0b` 对补强撤销和来源检查后的批量路径复核，三轮分别为 1.334、1.331 和 1.315 秒。每轮均为 100 次请求、4 条连接、25 次记录写入和 25 次列表发布，冷启动恢复 98 项。此组仅验证新路径，前后耗时对照使用上表同一版 Core。

### 首页布局、提醒、归档与播放进度

```sh
swift test --filter 'HomeProfileLayoutTests|HomeColumnVisibilityTests|ShelfLaunchTests'
swift test --filter 'AiringPlanTests|AiringProfileTests|AiringReminderSyncTests'
swift test -c release --filter ShelfLaunchTests
swift test --filter 'ReaderPageIsolationTests|DownloadCancellationTests'
swift test --filter MediaProgressReportTests
```

- [布局写入](../Tests/NekularityKitTests/HomeProfileLayoutTests.swift) 检查只读实例不抢写权、候选环境提交前不能写入、损坏原件保留，以及 A → B → A 后旧实例不能重新激活。分别用有、无 `homeBlocksV2` 的环境检查旧模板和默认布局。
- [栏目显隐](../Tests/NekularityKitTests/HomeColumnVisibilityTests.swift) 用已有目录结果和计数闭包检查暂存、呈现、旧响应、隐藏位置保留与手动添加去重。另在原首页核对出现和退出编辑两个时点。区分既有目录调用、匹配和栏目内容请求，单测不能证明真实源的网络次数。隐藏栏目后核对数据、源与插件状态、更新和推送均不受影响。
- [提醒绑定](../Tests/NekularityKitTests/AiringProfileTests.swift)和[同步](../Tests/NekularityKitTests/AiringReminderSyncTests.swift)使用通知中心替身。检查启动、切换和重开本身不调用通知中心，再手动开启、同步、关闭，核对权限拒绝、部分失败、空计划与待处理总数。
  - 挂起 A 的写入，登记关闭后立即切到 B，再放行写入。核对只清理 A 的[可识别提醒](MIGRATION.md#追剧提醒)，保留相似前缀、未知和旧版 ID，B 不显示 A 的回执。
  - 在同一进程内立即重新开启，或在清理完成回读前切到 B 再回 A 开启。核对旧写入、清理与回读、新写入的顺序。模拟移除未生效，检查残留提示、重试和无可取消项。系统队列与实际送达须在设备上另验。
- [书架启动](../Sources/NekularityKit/Shelf/ShelfLaunch.swift) 仅在 Debug 读取 `NK_SHELF_FILE`。文件名由 `search-`、`tide-`、`discover-`、`uitest-resume-`、`uitest-hls30-` 或 `interface-` 加带连字符的 36 字符 UUID 和 `.json` 组成，例如 `search-550e8400-e29b-41d4-a716-446655440000.json`。路径或格式不符时回到当前环境的 `shelf.json`。Release 忽略该变量。每例使用新 UUID。
- [页图隔离](../Tests/NekularityKitTests/ReaderPageIsolationTests.swift) 先填充解码缓存，再分别替换字节、删除文件、重下相同 URL，核对图像尺寸与请求数。[下载取消](../Tests/NekularityKitTests/DownloadCancellationTests.swift) 挂起取图后移除、清空或退役，检查取消、临时目录、其他任务与迟到写入。另用下方模拟器用例验证画面。
- [有序上报](../Tests/NekularityKitTests/MediaProgressReportTests.swift) 使用可控制响应的替身，检查前次失败、后退、归零、重新开播及换账号。分别从服务器浏览、媒体库、继续观看验证回调和本地历史。有授权的 Jellyfin 或 Emby 才能核实服务端实际记录，另测挂起请求期间切换环境。回环鉴权和 Kit 测试不能证明远端进度已保存。

## 在指定模拟器复跑

使用可丢弃的模拟器。`run-swiftui.sh` 会卸载并重装 App、注入数据，主题夹具会向该模拟器的信任库添加测试 CA。不要选日常使用的设备。先在 Xcode 创建独立模拟器，下面在同一终端逐段执行，按提示输入实际 UDID。需要 Bash、Python 3、OpenSSL、curl 和完整 Xcode。

```sh
xcrun simctl list devices available
printf 'Simulator UDID > '
read -r NK_UI_DEVICE
export NK_UI_DEVICE
export RUNNER_TEMP="$(mktemp -d)"
export NK_UI_DERIVED="$RUNNER_TEMP/derived"
xcrun simctl bootstatus "${NK_UI_DEVICE:?}" -b
```

日常开发用下面的命令构建。已有解析好的工程锁和对应检出时，可直接改用下方固定组合。

```sh
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity \
  -destination "platform=iOS Simulator,id=$NK_UI_DEVICE" \
  -derivedDataPath "$NK_UI_DERIVED" build-for-testing
```

**固定同一组依赖复跑**　可先用日常命令解析一次，或在生成工程后放回同一份已解析的工程锁和配套的专用 `SourcePackages`。保持工程、锁、Core 和构建目录不变。在同一 Bash 终端使用以下数组，让 `build-for-testing` 与每次 `test-without-building` 都传同一路径及全部锁定参数。测试阶段漏传仍可能重新解析依赖。即使已有缓存并传齐参数，也不能据此证明全程断网。

```sh
lock=Nekularity.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
packages="${NK_UI_DERIVED:?}/SourcePackages"
app="$NK_UI_DERIVED/Build/Products/Debug-iphonesimulator/Nekularity.app"
pinned=(-project Nekularity.xcodeproj -scheme Nekularity -configuration Debug
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" -derivedDataPath "$NK_UI_DERIVED"
  -clonedSourcePackagesDirPath "$packages" -onlyUsePackageVersionsFromResolvedFile
  -disableAutomaticPackageResolution -skipPackageUpdates)
pinned_ui=("${pinned[@]}" -parallel-testing-enabled NO -testLanguage zh-Hans -testRegion CN)
test -s "$lock" && test -d "$packages/checkouts" && test -s Vendor/CoreRevision.txt &&
  cp "$lock" "${RUNNER_TEMP:?}/Package.resolved" &&
  xcodebuild "${pinned[@]}" build-for-testing &&
  cmp "$RUNNER_TEMP/Package.resolved" "$lock" && cmp Vendor/CoreRevision.txt "$app/CoreRevision.txt" &&
  shasum -a 256 "$lock" "$app/Nekularity" &&
  if test -f "$app/Nekularity.debug.dylib"; then shasum -a 256 "$app/Nekularity.debug.dylib"; fi
```

任一步失败即停止。构建后和每轮测试后，将工程锁与保存的副本逐字节比较。按锁中每个包的 `identity` 找到 `SourcePackages/checkouts` 下的实际目录，包括 `AetherEngine`。在各目录核对 `git rev-parse HEAD` 等于对应的 `state.revision`，`git status --porcelain` 为空。核对 `Vendor/CoreRevision.txt`、App 内的 `CoreRevision.txt` 与预期 Core 修订，保留 `-dirty` 标记。记录并复核锁和 App 主可执行文件的 SHA-256。若有 `Nekularity.debug.dylib`，一并计算其摘要。缺失或不符时先查明原因。

**空白首启**　用全新、未播种且从未启动过 App 的模拟器，先单跑以下方法，再跑其他用例。多个 `-only-testing` 的列出顺序不保证执行顺序。[暗色用例](../UITests/ZZFirstLaunchAppearanceTests.swift) 以 `-appearance` 空字符串模拟未选择外观，已有容器也能模拟这一条件。等控件出现后，核对 `first-launch-no-preference` 截图左上角亮度低于 0.35。若找到外观选择器，还应选中“跟随系统”。

```sh
xcodebuild "${pinned_ui[@]}" test-without-building \
  -only-testing:NekularityUITests/ZZFirstLaunchAppearanceTests/testNeverChosenAppearanceIsDark
```

只复跑主题链接时，以下命令使用 HTTPS 18791 和 HTTP 18792，验证可安装、无效内容与明文拒绝。脚本停止服务但不会清空钥匙串或移除根证书，用毕删除这台专用模拟器。

```sh
NK_DD="$NK_UI_DERIVED" sh scripts/theme-fixture.sh "$NK_UI_DEVICE"
```

复跑页图或下载时，在专机上安装刚编译的 Debug 包并注入[仓内测试源](../UITests/Fixtures/seed/README.md)。如已有不同种子，脚本会保留它并退出，先换空模拟器。

```sh
xcrun simctl install "$NK_UI_DEVICE" "$NK_UI_DERIVED/Build/Products/Debug-iphonesimulator/Nekularity.app"
sh scripts/check-seed.sh UITests/Fixtures/seed/plugins.json
sh scripts/seed-simulator.sh UITests/Fixtures/seed/plugins.json com.laincat.nekularity "$NK_UI_DEVICE"
```

以下页图命令用于日常开发。固定组合须沿用上方数组，改用 `xcodebuild "${pinned_ui[@]}" test-without-building` 加同一完整选择器。

```sh
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity \
  -destination "platform=iOS Simulator,id=$NK_UI_DEVICE" \
  -derivedDataPath "$NK_UI_DERIVED" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN test-without-building \
  -only-testing:NekularityUITests/NekularityUITests/testReaderDrawsTheChaptersPage
```

**浏览、详情与阅读**　使用已播种四源的专用模拟器，独占宿主机端口 18731。沿用上方 `-only-testing:NekularityUITests/NekularityUITests/` 前缀，每次只接下列一个方法名。每个方法分别核对两种冷启起点。先用新容器播种，未选过源时将该方法作为首次启动。再确认已选 `Callback Probe`，保留该容器冷启重跑同一方法。换方法时重新准备首次启动条件。

- `testDetailToolbarSurvivesWindowResizeAndReturns` 进入 `Probe Shelf` 的 `Probe Comic` 详情。旋转前后下载和返回按钮都须可点。点击返回后详情须消失并回到浏览。若停在等待栏目，不能记为已验证详情旋转和返回。
- `testBrowseLoadsSections` 先核对首栏的 `Probe Comic`，再点 `Probe Second` 并核对 `Probe Other`。此例未控制分类回调的时序。另在[浏览页](../App/BrowseView.swift)验证切栏后当前目录的分类结果仍可生效，不能用默认页覆盖所选栏目，已换源或已被新查询取代的旧回调须丢弃。
- `testReaderDrawsTheChaptersPage` 核对“第 1 页”图片实际解码，旋转并恢复方向后仍可见，返回详情再进同一章节仍能显示页图，阅读时根导航隐藏。

[LocalImageServer](../UITests/LocalImageServer.swift) 在测试进程监听 18731，同一宿主上占用该端口的用例须串行。每例单独运行，先排除旧下载干扰。`testDownloadedChapterReadsWithNoServer` 检查停服后显示页图。`testDownloadedChapterBadImageFailsThenRetries` 用 HTTP 200 返回坏字节，须显示失败且没有完成章节。恢复有效 PNG 并重试，停服后从下载进入，核对实际解码的 `reader.page.1`。章节名或收藏按钮不能证明图片可见。

**下载列表 HTTP 500**　在已注入四源、下载列表初始为空的专机上，用固定组合单跑下列方法。保留成功记录，在同一设备和容器再跑一次，只重复测试命令。

```sh
xcodebuild "${pinned_ui[@]}" test-without-building \
  -only-testing:NekularityUITests/NekularityUITests/testAFailedDownloadCanBeRetriedFromTheDownloadsScreen
```

重跑时由用例清理唯一匹配 `Probe Comic` / `Chapter 1` 的旧失败或完成行。删除操作须唯一且位于目标行内，有歧义就停止，禁止任选一行删除。夹具让下一次 `/page.png` 请求返回 500。确认“已加入下载”弹窗并点“好”。本次失败行必须显示 `源返回错误:image HTTP 500`，只有一个可点的 `download.retry`，且没有完成章节。重试后须出现唯一的完成行（`1/1` 或 `1 页`），重试按钮消失。此例只验列表恢复，离线解码另验。

### 原首页栏目延迟呈现与编辑隔离

准备好 Core，按上文设置 `NK_UI_DEVICE` 和 `RUNNER_TEMP`，使用专用空白 iPhone 模拟器。[用例](../UITests/ZZHomeColumnIsolationTests.swift) 自行在 `127.0.0.1` 监听动态端口，生成 UUID 路由，设置 `NK_HOME_COLUMN_TEST=1`、`NK_HOME_COLUMN_PORT` 和 `NK_HOME_COLUMN_ROUTE`。[Debug 模拟器入口](../App/NekularityApp.swift) 启动[独立场景](../App/HomeColumnIsolationFixture.swift)，用临时目录和独立偏好域挂载正式 `DiscoverView`。无需播种、外部源或账号。

```sh
xcodegen generate
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/home-column" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZHomeColumnIsolationTests/testLateCatalogWaitsForPresentationAndLoadedColumnSurvivesEditing test
```

先确认原首页显示无源状态且回环计数为零，再安装合成源。`explorePages` 从本地脚本取得目录元数据。回环端分别统计索引 0 精选内容 `/lead`、索引 1 目标栏目内容 `/strip` 和两张封面 `/lead.png`、`/strip.png` 的请求。`ImageLoader.reportDecodes` 另计来源和地址匹配且宽高均为正的缩略图解码。按 `.xcresult` 中的 `Home column checkpoint` 附件核对以下累计值，每对数字均按精选、目标的顺序排列。

| 检查点 | 操作与预期 | 内容请求 | 封面请求 | 解码 |
|---|---|---|---|---|
| 1 | 本地目录已返回，挂起首次精选内容响应，目标仍未呈现 | 1/0 | 0/0 | 0/0 |
| 2 | 放行精选，显示 `Lead work`，目标仍不可见 | 1/0 | 1/0 | 1/0 |
| 3 | 首次进入编辑，目标栏目的隐藏按钮尚不存在 | 1/0 | 1/0 | 1/0 |
| 4 | 点“完成”，核对 `Late catalog` 标题下的 `Late work` 可点 | 2/1 | 1/1 | 1/1 |
| 5 | 再次编辑，点「从源添加」进入正式选栏页，选择 `Column Probe`，核对 `Lead catalog` 在 `Late catalog` 之前，取消且不添加 | 2/1 | 1/1 | 1/1 |
| 6 | 再次完成编辑，目标仍可见，仅精选内容请求增加 | 3/1 | 1/1 | 1/1 |

每次 `Inspect` 都应保留 `homeBlocksV2` 原始字节，且不创建 `home-layout.json`。检查没有意外请求或未知解码。结束时核对 `cleaned`，确认本次临时目录和偏好域已清理，回环监听由测试端停止。以上只覆盖此合成源的调用与解码，不能推断外部源的请求次数。

### 导航与窗口边界

沿用上文的专用模拟器和终端变量，确保启动时显示带 `discover.edit` 的原首页。[TideLayoutTests](../Tests/NekularityKitTests/TideLayoutTests.swift) 检查尺寸边界，[两个界面用例](../UITests/NekularityUITests.swift) 分别向 App 请求普通字号 `.large` 和辅助字号 `.accessibilityExtraLarge`。

```sh
swift test --filter TideLayoutTests
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/navigation" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/NekularityUITests/testResponsiveNavigationHasOneOwner \
  -only-testing:NekularityUITests/NekularityUITests/testResponsiveNavigationHasOneOwnerAtAccessibilitySize test
```

**区分启动请求与 App 实测值**　这两个导航用例和下方草稿用例只在 Debug 模拟器上显式设置 `NK_TIDE_WINDOW_DIAGNOSTIC=1`。[RootView](../App/RootView.swift) 此时才在 `tide.window.diagnostic` 中附加四项读数。SwiftUI 提供 `dynamicType` 和 `reduceMotion`，UIKit 提供 `uiCategory` 和 `systemMotion`，均来自 App 进程。诊断元素必须唯一，四个字段各出现一次且值合法。两项减动读数须一致，取值为 `off` 或 `on`。

- 两个用例都先横屏再竖屏。每个方向等前台首页窗口稳定后，检查 `NK_NAV`。`content` 是首页窗口与 App 可见区域的交集。`requestedCategory` 记录启动请求的原始值，用例按请求计算 `minimumHeight`。普通字号须读到 `dynamicType=large` 和 `uiCategory=large`，辅助字号须读到 `dynamicType=accessibility3` 和 `uiCategory=accessibilityExtraLarge`。App 按实际 SwiftUI 字号布局。
- 在精选、书架、返回精选三个时点，核对只有一套可操作的导航，五个入口均可点。返回后重新读取诊断，字号、类别和减动状态须与该方向进入书架前一致。查看 `.xcresult` 中的文本附件 `navigation-home-<orientation>`、`navigation-shelf-<orientation>`、`navigation-return-<orientation>`，方向为 `landscape` 或 `portrait`。同一方向的三份附件复用同一条 `NK_NAV`。返回后新读到的值由断言核对。
- 按实测窗口尺寸判定。宽度至少 620 pt 时，普通字号从高度 500 pt 起显示侧栏，辅助字号从 640 pt 起显示侧栏。在上述宽度下，高度 500–639 pt 时，普通字号应显示侧栏，辅助字号应显示系统标签栏。宽不足 620 pt 或高不足 500 pt 时，两档均用系统标签栏。
- 旋转只覆盖实际到达的尺寸。手动调整 iPad 分屏或短浮窗，在相同尺寸下分别核对两档字号，记录窗口尺寸、实际字号和可见导航。`testVisualComparison` 固定用 500 pt 高度门槛，不能作为辅助字号短浮窗的验收证据。

**减弱动态效果与草稿编辑**　在同一台专用模拟器上先记录设备标识、系统字号和“设置 → 辅助功能 → 动态效果 → 减弱动态效果”的原值。保持字号不变。按终端提示手动将系统开关先关闭再开启，每次确认设置后输入 `off` 或 `on`。每轮单独运行[草稿用例](../UITests/ZZInterfaceDeviceTests.swift)，由 `app.launch()` 冷启动 App。命令只按输入区分结果文件，不会切换系统设置。结束或中断后恢复原值。

```sh
(
  set -eu
  results=$(mktemp -d "${RUNNER_TEMP:?}/motion.XXXXXX")
  printf 'Results > %s\n' "$results"
  for motion in off on; do
    printf 'Set Reduce Motion to %s on %s, then type %s > ' "$motion" "${NK_UI_DEVICE:?}" "$motion"
    read -r confirmed
    test "$confirmed" = "$motion" || exit 1
    xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
      -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
      -derivedDataPath "$RUNNER_TEMP/navigation" -parallel-testing-enabled NO \
      -resultBundlePath "$results/$motion.xcresult" -testLanguage zh-Hans -testRegion CN \
      -only-testing:NekularityUITests/ZZInterfaceDeviceTests/testReducedMotionStillAllowsDraftEditing test
  done
)
```

- 复制官方界面，添加“文本”，核对“差异对比”标题出现，取消后须重新看到“当前首页”。用例在复制前和取消返回后分别读取诊断，要求字号、UIKit 类别和减动状态保持不变。分别查看 `off.xcresult` 和 `on.xcresult` 中的 `draft-edit-accessibility` 文本附件，与控制台的 `NK_DRAFT_EDIT` 核对。报告包含 `dynamicType`，用例还会比对 `uiCategory`，但报告中不列出该字段。
- 核对 `reduceMotionBefore`、`reduceMotionAfter`、`systemMotionBefore`、`systemMotionAfter` 四项。关闭轮应全部为 `off` 且 `reducedMotionCovered=false`，通过只算编辑回归。开启轮须全部为 `on` 且 `reducedMotionCovered=true`，用例通过才算覆盖开启减动时的编辑。缺少记录或实测值与目标设置不符时，不计该轮覆盖。用例未检查实际动画效果，须另行对照同一操作的画面。

## 测试源预检与逆向翻页

仅在 Mac 上用可丢弃的专用 Debug 模拟器。准备好 Core 后，从仓库根目录在 Bash 中整段运行。输入已安装且兼容的 iOS 26 或更高版本的完整运行时标识。需要时先将 `device_type` 换为 `xcrun simctl list devicetypes` 中兼容的 iPhone 类型。保留默认签名。Batch 独占 18741，与媒体回环错开。两条阅读用例串行独占 18757。服务由用例启动，无需外部站点。

命令新建两台模拟器。先在空白设备上单独运行 [ZZSourceFixtureCheckTests](../UITests/ZZSourceFixtureCheckTests.swift)，它只在内存检查允许与拒绝条件，不打开资料库、不启动 Core、不执行脚本。随后分别以空白和仓内四源为起点，每组先跑 Batch，再逐条跑阅读用例。四源组只在第一次启动前播种一次，最后在同一容器运行 `testSeededSourcesAppear`。组内不卸载、不重置、不补种，不用会重装 App 的 `run-swiftui.sh`。

```sh
(
  set -euo pipefail
  xcrun simctl list runtimes
  printf 'Installed iOS runtime identifier > '
  read -r runtime
  device_type=com.apple.CoreSimulator.SimDeviceType.iPhone-16
  work=$(mktemp -d)
  printf 'Results: %s\n' "$work"
  xcodegen generate
  xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/dd" build-for-testing
  app="$work/dd/Build/Products/Debug-iphonesimulator/Nekularity.app"
  seed=UITests/Fixtures/seed/plugins.json
  run_source_case() {
    local result="$work/$1.xcresult"
    xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
      -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$work/dd" \
      -parallel-testing-enabled NO -testLanguage zh-Hans -testRegion CN \
      -resultBundlePath "$result" "-only-testing:$2" test-without-building
    xcrun xcresulttool get test-results summary --path "$result" | python3 -c '
import json, sys
s = json.load(sys.stdin)
if (s["passedTests"], s["failedTests"], s["skippedTests"]) != (1, 0, 0):
    sys.exit("Expected exactly one passing case. Inspect the result bundle.")'
  }
  for base in empty seed; do
    device=$(xcrun simctl create "Source-$base-$(uuidgen)" "$device_type" "${runtime:?}")
    printf '%s UDID: %s\n' "$base" "$device"
    xcrun simctl bootstatus "$device" -b
    xcrun simctl install "$device" "$app"
    if [ "$base" = empty ]; then
      run_source_case self-test NekularityUITests/ZZSourceFixtureCheckTests/testOnlyKnownScriptsAndOwnedLoopbackInstallationsAreAccepted
    else
      for key in callback_probe privacy_probe video_probe novel_probe; do
        sh scripts/check-seed.sh "$seed" "UITests/Fixtures/$key.js" "$key"
      done
      sh scripts/seed-simulator.sh "$seed" com.laincat.nekularity "$device"
    fi
    run_source_case "$base-batch" NekularityUITests/NekularityUITests/testUpdateAllReportsCurrentRatherThanFailing
    run_source_case "$base-reverse" NekularityUITests/ZZReaderIsolationTests/testReversePagingKeepsChapterPixelsAndRestoresBothPositions
    run_source_case "$base-reopen" NekularityUITests/ZZReaderIsolationTests/testExitDuringLoadAndReopenSamePageBeforeOldReply
    if [ "$base" = seed ]; then
      run_source_case seed-final NekularityUITests/NekularityUITests/testSeededSourcesAppear
    fi
    xcrun simctl shutdown "$device"
  done
)
```

每次调用使用独立结果包。失败、跳过或没有执行目标用例时停下，检查对应 `.xcresult` 和清理结果。保留证据后只处置本次创建并记录的设备。不要在已有资料库上重试。

### 区分预检与清理

- [SourceFixtureSession](../UITests/SourceFixtureSession.swift) 只为 Batch、这两条阅读用例及其清理启动自动设置 `NK_SOURCE_FIXTURE` 的模式、本次 UUID 和预置类型，并用 `NK_SHELF_FILE`、`NK_SEARCH_HISTORY_FILE` 隔离书架和搜索历史。内存自检自行设置 `NK_SOURCE_FIXTURE=self-test`。这些参数不会自动播种，也不会为其他用例或普通启动启用预检。
- [应用端预检](../App/SourceFixtureCheck.swift) 在 Core 恢复源之前核对当前环境的 `plugins.json`。初始只接受空清单或与仓内四源完全匹配的清单，包括类型、来源、版本、启用状态和按脚本正文重算的摘要。非空时只把已核对的字节交给 Core 恢复，再比对磁盘、Core 记录、插件列表和 `SourceLibrary`。在漫画源页底部读取唯一可见且可交互的静态文本 `sources.fixture.inventory` 的标签。来源或操作状态变化时旧回执失效，等待 `checking` 结束。仅初始或移除后核对空白预置时接受 `empty`，四源预置及核验本次安装时要求 `matched`。遇 `rejected`、超时未取得有效回执、恢复错误或来源不明时立即停止。回执检查失败可查 `Source preflight` 附件。不要更新、覆盖、删除未知源或强制重播种。
- 已有 `localbatch` 时停止，不替换或删除它。测试在点按安装前登记清理操作。安装后核对唯一新增行、本次名称和键、脚本内容及原有行。详情中的来源须唯一且精确匹配本次 `origin`，Batch 为 `http://127.0.0.1:18741/source.js`，阅读为 `http://127.0.0.1:18757/source.js`。返回列表复核后才能更新或搜索。Batch 期望摘要为“已是最新”或“已更新”，无失败。
- 清理时重新启动并复核归属。若清单已恢复，核对后直接结束。否则按本次源标识锁定唯一列表和行，确认没有已展开的删除操作。滑动后重新核对 `matched`，仅点按列表内唯一可点且已启用的“删除”按钮。按钮中心须落在原行右半部和滑动前后共同的可见行高范围内。定位有歧义就停止。删除后核对目标行消失、原清单恢复。四源最后的页面断言只核漫画列表中两条漫画源各出现一次，视频与小说源不出现，不能替代全量检查。

### 阅读画面和请求时序

[ZZReaderIsolationTests](../UITests/ZZReaderIsolationTests.swift) 通过启动参数选择分页、从右向左和仅搜索当前源。安装后选中本次阅读源，确认只有该源的结果。四源组清理时恢复原漫画源选择，重启再核清单和选择。空白组重启核对空搜索页。

安装时核对回车前后的脚本地址。阅读用例的手工附件 `Reader installation controls` 只记录安装阶段、表单可视范围、键盘是否可见、输入匹配状态及控件位置、启用和可点状态。`Reader failure` 只记录阶段、预检失败标志和 B/1 请求数。

- `Reader chapter tap` 在确认唯一可见、可点且已启用的切章按钮后、实际点击前添加。检查翻章方向、按钮和页码框的位置，以及可用视口和点击坐标。点击点应位于按钮与阅读视口的交集中心，避开导航栏和页码区。附件只定位点击目标，不能证明已切章或已发出请求。
- `Reader chapter state` 仅在捕获到 `reading` 阶段抛出的错误时追加。它记录固定页 A1–A3、B1–B3 的回环请求计数、页码和首图的局部几何，以及等待超时、章节、加载、错误、空页、切章控件和首图存在等布尔状态。B/1 计数为零只表示采样时夹具尚未收到该请求，需结合点击位置和章节状态排查。

XCTest 分别等待首个 B/1 请求到达和放行后该请求的处理任务完成。后者只确认回环端已尝试响应。手工截图限于合成阅读页和等待画面。XCTest 的自动失败采集独立于这些限制，分享 `.xcresult` 或附件前仍需检查并脱敏。

1. **逆向翻页**　挂起 B 章第 1 页的首个请求，核对旧图消失并排除提前重复请求。放行后检查翻页、往返切章及重启后 B 章第 3 页和 A 章第 2 页的位置。结合章节名、页码和覆盖视口中心的图片，连续两次核对截图左右采样点的实际颜色。
2. **加载中退出再开**　保持首次 B/1 请求挂起，退出阅读器并重开同页。第二次请求须先显示正确页图，再释放旧请求并复查像素和切章位置。回环端应恰好收到两次 B/1 请求，重开前不得重复请求，等待不得超时。旧连接可能已取消，释放旧请求不能证明旧响应到达 App。另跑 `swift test --filter ReaderPageIsolationTests`，直接验证过期请求和关闭后的结果不能发布。

这组用例不替代竖向恢复 `testVerticalReaderRestoresDecodedPageInViewport`、停服离线阅读 `testDownloadedChapterReadsWithNoServer`、坏图重试 `testDownloadedChapterBadImageFailsThenRetries` 和下载列表重试 `testAFailedDownloadCanBeRetriedFromTheDownloadsScreen`。

## 混合收藏与小组件隔离复验

备好 Core，在 Mac 上先跑四个 Kit 套件，再重新生成工程。使用上文的专用空白 iPhone 模拟器和同一终端的 `NK_UI_DEVICE`、`RUNNER_TEMP`。两类用例只在 Debug 模拟器运行，各自启动独立场景。每例新建临时目录和独立的 UserDefaults 域，不导入真实资料、不播种、不共用存储。检查 `.xcresult` 中的断言和结束清理回执 `cleaned`。

```sh
swift test --no-parallel --filter 'ShelfCatalogTests|NovelShelfCatalogTests|WatchlistCatalogTests|TideWidgetTests'
xcodegen generate
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/collection-widget" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZTideCollectionIsolationTests \
  -only-testing:NekularityUITests/ZZTideWidgetIsolationTests test
```

- [ZZTideCollectionIsolationTests](../UITests/ZZTideCollectionIsolationTests.swift) 自行设置 `NK_COLLECTION_ISOLATION=1`。在正式 `TideCollection` 中选择跨类型同 ID 的作品。移除并原样重加后，旧选择及其重试应被拒绝且不产生撤销回执。重新选择后再移除、撤销，检查同一漫画在两个收藏夹中的原位置和各自内容。
- [收藏夹具](../App/TideCollectionIsolationFixture.swift) 仅在本地为小说写入注入错误。漫画和待看先成功，再加入同 ID 的新版漫画。解除故障后只重试小说。撤销时保留新版漫画、补回另一收藏夹的记录，已有作品只算一次。撤销再次遇到小说写入失败时，下一次只补小说。每次 `Inspect` 用新存储实例读回漫画和小说书架，直接读取 `video-watchlist.json`，核对原始字节、镜像、未选作品、阅读进度和各域写入次数。此处未模拟系统磁盘耗尽或进程重启。
- [ZZTideWidgetIsolationTests](../UITests/ZZTideWidgetIsolationTests.swift) 自行设置 `NK_WIDGET_ISOLATION=1`。分别让待看条目缺必填字段、JSON 损坏和文件不可读。核对投影返回 `nil`，快照、许可、到期标记和刷新次数均不变。修复后恢复发布，再写入 `[]`，核对空书架统计和保留的续看进度。切库时用相同显示值核对令牌更换，分别送达旧回调和旧快照。另让目标构建失败，核对恢复原快照及创建时间后还能发布新变化。
- [小组件夹具](../App/TideWidgetIsolationFixture.swift) 使用 SwiftUI 观察和真实的[投影、桥接与文件写入](ARCHITECTURE.md#混合收藏与小组件快照)，从临时文件读回验证。它使用刷新计数器，未挂载完整生产宿主，也不接下载任务。真实 App Group 授权、扩展读取、系统时间线刷新和实时活动按[真机清单](DEVICE-ACCEPTANCE.md)另验。

## 串行复跑源提示与 Magpie 交互

准备好 Core 后，按上文选择一台专用的空白 iPhone 模拟器，沿用 `NK_UI_DEVICE` 和 `RUNNER_TEMP`。两组用例可共用这台模拟器，无需源种子或真实账号。重新生成工程后用两个完整类选择器，勿用 `NK_UI_ONLY`。确保回环端口 18731 空闲，运行期间不要并发执行阅读用例或 `LegacyBaselineTests`。

```sh
xcodegen generate
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/prompt-magpie" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZSourcePromptTests \
  -only-testing:NekularityUITests/ZZMagpieInteractionTests test
```

[启动入口](../App/NekularityApp.swift) 仅在 Debug 模拟器中启用这两个独立场景。启动变量由各用例设置。复跑时在测试报告中逐项核对两个类实际执行的用例及其断言。

- [ZZSourcePromptTests](../UITests/ZZSourcePromptTests.swift) 将 `NK_SOURCE_PROMPT_TEST` 设为 `queue` 或 `verify`。[提示夹具](../App/SourcePromptFixture.swift) 使用正式弹层，检查连续应答、下拉取消和迟到回调。验证用例自行启动 `http://127.0.0.1:18731/login`，通过 WebView 检查旧会话的 Cookie 被拒绝、回滚后新会话可验证。夹具直接暂停和恢复提示队列，不覆盖真实站点登录或完整环境切换。
- [ZZMagpieInteractionTests](../UITests/ZZMagpieInteractionTests.swift) 设置 `NK_MAGPIE_INTERACTION_TEST=1`。[本地供应商夹具](../App/MagpieInteractionFixture.swift) 将临时文件夹传给 `importPackage(at:)`，由真实 `CoreMagpie` 加载有效包。用内存假凭据检查登录、开关、退出、拒绝坏包后保留原包和成功替换后使用新运行器。重开在同一进程中重建 `MagpieAccounts`，复用内存凭据并从目录读取包和选项。系统文件选择器、真实供应商网络与账号、跨进程钥匙串恢复和真机行为需另验。

## 复跑界面入口、草稿隔离与版本撤权

在专用空白 iPhone 模拟器上沿用上文的 `NK_UI_DEVICE` 和 `RUNNER_TEMP`。三个 Debug 测试类都通过正式入口启动，各用例自行指定独立的 `NK_INTERFACE_DIR`，无需预装源。先重跑 `xcodegen generate`，将新用例和草稿、撤权测试共用的 [TideStudioTestInput.swift](../UITests/TideStudioTestInput.swift) 纳入测试目标。助手逐键核对可视字段和规范化文本，必填字段清空时检查校验错误。用完整类选择器串行运行。

```sh
xcodegen generate
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/studio-entry" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZMineInterfaceSwitchTests \
  -only-testing:NekularityUITests/ZZTideDraftIsolationTests \
  -only-testing:NekularityUITests/ZZTideVersionRevocationTests test
```

- [ZZMineInterfaceSwitchTests](../UITests/ZZMineInterfaceSwitchTests.swift) 检查足迹与设置进入同一工坊、辅助字号下按钮可达、直接返回不应用，以及应用《汐页》和恢复原首页后的首页状态。用例打开「设置 → 切换资料库」，按「环境」页唯一选中行的名称核对资料库，不新建或切换资料库。名称相同不能证明全部数据、更新或推送保持不变，这些需另验。
- [ZZTideDraftIsolationTests](../UITests/ZZTideDraftIsolationTests.swift) 从「设置 → 界面 → 界面主题与编排」进入。首次启动注入已保存文本，普通冷启动沿用同一 `NK_INTERFACE_DIR`，移除 `NK_INTERFACE_SEED_TEXT` 后再读盘。拒绝或应用 B、重启、恢复原首页后，比对草稿 A 的完整规范化文本。应用同 ID 旧版时新草稿应保留，匹配的编辑器「保存并应用」后才清除草稿，重启核对新增节点和保存内容。
  - `testDraftSurvivesOtherTextCancellationAndInvalidSaveAndApply` 先保存草稿 A，再取消 B 的权限确认。清空 B 的必填名称，分别点「存为草稿」和「保存并应用」，两次均应被拒绝且不弹出权限确认。冷启动后核对原首页、草稿 A 和已保存的 B，逐字节比对规范化文本。再次应用 B 时仍须确认，取消后「权限与记录」中的授权和操作记录均应为空。
  - `testInvalidLaunchAndManifestKeepSavedTextAndDraftInSameDirectory` 在同一隔离目录主动重注入错误的文本种子与 `NK_INTERFACE_MANIFEST_DATA`。先核无效 Base64，再核与 B 同 ID 但入口不存在的文本和空清单。分别检查启动错误与点按「导入清单」后的错误。随后撤下文本种子，只注入合法清单，打开预览并取消。最终冷启动前移除两种输入，核对错误提示消失、原首页不变、草稿 A 和已保存 B 的规范化文本逐字节不变。
- [ZZTideVersionRevocationTests](../UITests/ZZTideVersionRevocationTests.swift) 依次授权副本 B、A 的旧版和新版。在“权限与记录”用文本 ID 和可见的 12 位十六进制内容摘要前缀定位唯一一行，行内同一能力的撤销按钮也必须唯一。撤销旧版后新版仍可用，撤销新版后当前页降级。重启后核对两条撤销记录，应用 B 时不应再次弹出授权提示。界面用例不读取完整摘要或授权记录 UUID。用 `swift test --filter TideAuthorizationIsolationTests` 另核完整摘要与当前记录 ID，拒绝截短摘要和过期记录。

另跑空库用例 `testDiscoverSectionOrderAndEmptyProfile` 时，使用与 `tide-visual` 不同的模拟器。空库用例会创建并清理临时资料库，视觉脚本会重装 App 并重建夹具。即使分设备，使用回环端口 18731 的视觉、阅读和登录验证用例也要串行。

### 撤权写入失败与重试

使用专用、可丢弃的空白 iPhone 模拟器，沿用上文的 `NK_UI_DEVICE` 和 `RUNNER_TEMP`。重新生成工程，保留 Xcode 的默认模拟器签名，勿传 `CODE_SIGNING_ALLOWED=NO`。仅 Debug 模拟器启用该入口。[用例](../UITests/ZZTidePermissionPersistenceTests.swift) 自行设置 `NK_PERMISSION_PERSISTENCE=1`，由[独立夹具](../App/TidePermissionPersistenceFixture.swift)直接挂载正式的[权限与记录页](../App/TideCapabilityViews.swift)，不经过生产 `AppModel`。

```sh
xcodegen generate
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/permission-persistence" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZTidePermissionPersistenceTests/testFailedRevokeBlocksImmediatelyAndRetryPersistsExactlyOnce test
```

1. 目标和对照文本各有同一能力 `localData` 的长期许可。夹具核实文件身份后，只限制本次临时目录中 `authorizations/records.json` 及其父目录的 POSIX 写权限，阻止原子替换。通过正式页面撤销目标许可，检查保存错误和“重试保存限制”。用 `claimForExecution` 核对当前会话立即阻止目标、仍允许对照。原文件字节和审计记录应不变，新建 Store 从磁盘仍可读到原许可。
2. 保持不可写时再点重试，检查仍未提交。只恢复写权限也不应自动提交。再次点重试后，核对错误与重试入口消失，只有目标被撤销，且仅新增一条匹配文本、能力和内容摘要的撤销事件。`Reopen` 在同一进程用原目录新建 `TideInterfaceStore`，读回权限和审计记录并重新显示权限页。
3. 核对结束回执 `cleaned`。清理前检查临时目录归属，仅当原文件身份未变时恢复原权限，再删除本次临时目录。`swift test --filter TideAuthorizationIsolationTests` 另用注入的 `writer` 模拟写失败。界面夹具不使用真实账号，不执行外部服务，也不验证强杀进程后的恢复。

## 独立复跑服务包写入期间的环境切换

在上文选定的独立模拟器上运行 [ZZServiceProfileSwitchTests](../UITests/ZZServiceProfileSwitchTests.swift)。沿用同一终端中的 `NK_UI_DEVICE` 和 `RUNNER_TEMP`。以下命令自行构建并运行 Debug 用例，无需注入源种子或启动回环服务。

```sh
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/service-switch" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZServiceProfileSwitchTests test
```

[启动入口](../App/NekularityApp.swift) 仅在 `DEBUG && targetEnvironment(simulator)` 下检查 `NK_SERVICE_SWITCH_TEST`。用例通过 `XCUIApplication.launchEnvironment` 分别设置 `install`、`remove` 或 `reject`，无需手动设置。[独立场景](../App/ServiceProfileSwitchFixture.swift) 使用临时目录、独立 defaults 和真实的 `ProfilesView`、`ServiceStore`、`ProfileStore`，在后台控制写入时机并调用 Core 校验和处理夹具包。核对等待目标、安装或移除完成后只切换一次、取消后原操作继续、新建环境仍可选，以及无效包被拒后显示原因并留在原环境。检查用例实际执行及清理结果。该场景绕过生产 `AppModel` 的完整切换流程，不覆盖系统文件选择器或真机行为。

### 工坊导入大小边界

1. **只读源码检查**　在仓库根目录运行 `python3 scripts/check-studio-import-limits.py`。[脚本](../scripts/check-studio-import-limits.py) 只读取 `App/TideInterfaceStudioView.swift`，检查 JSON 文件选择入口、元数据预检、读取后与内存输入共用的字节检查，以及预览阶段没有直接提交清单。它还核对文本和界面包保留各自的大小检查。脚本不执行 Swift，也不打开系统文件选择器。
2. **Kit 边界测试**　在已准备 Core 的 Mac 上运行 `swift test --filter TideInterfaceImportLimitTests`。[用例](../Tests/NekularityKitTests/TideInterfaceImportLimitTests.swift) 用尾随空格调整有效 JSON 的字节数。现代文本和整包在 256 KiB 加 1 字节及恰好 1 MiB 时应能导入且不自动应用，达到 1 MiB 加 1 字节时，即使请求应用也应拒绝，重开后原首页或已应用首页、草稿和用户文本应保持不变。第一代页面另测恰好 256 KiB 和多 1 字节。
3. **清单预览与替换保护**　同一套件的 `manifestPreviewAtLimitAndOneByteOverPreservesExistingState` 在已有首页和草稿时，用 `readManifestPackage` 读取恰好 256 KiB 的 v1 清单供预览。再加一个空格后，预览读取和指定 `replaceExistingDraft: true` 的导入都须拒绝。核对草稿修订、`active.json` 与 `draft.json` 原始字节不变，并用原实例和同目录新实例核对首页、草稿、用户文本及空的授权和审计记录。
4. **系统文件选择器**　另在工坊通过“文件”（Files）选择真实 JSON 文件。若元数据显示清单超过 256 KiB，应在读取前拒绝。若元数据未提供大小，工坊继续读取。实际字节数超限时应在预览前拒绝。对照[两阶段提示](INTERFACE-PAGES.md#导入草稿和中断恢复)。Kit 的旧 `256 KB` 错误文案和 Debug 内存注入均不能证明选择器实际走过哪条路径。未触发的分支单列。

### 工坊启动注入的限制

工坊的[启动注入](../Sources/NekularityKit/Interface/TideInterfaceLaunch.swift) 与上述场景独立。仅 Debug 接受 `NK_INTERFACE_DIR`、`NK_INTERFACE_SEED_TEXT` 和 `NK_INTERFACE_MANIFEST_DATA`。文本和清单输入使用 Base64。文本种子要求目录名以 `interface-` 开头、总长不超过 80 个字符，仅含字母、数字、短横线和下划线。[存储层](../Sources/NekularityKit/Interface/TideInterfaceStore.swift) 还会检查实际目录末段前缀和恢复状态。种子通过正式校验后只写用户文本，不自动应用。缺少或无效的目录名回退到 `Interface` 并拒绝种子写入。点按导入清单时，调试输入进入清单预览，仍需确认才能导入草稿。Release 忽略这些启动覆盖，即使直接构造启动配置也不会注入种子或清单。

单独复跑预览时，在服务包切换用例的 `xcodebuild` 命令中将 `-only-testing:NekularityUITests/ZZServiceProfileSwitchTests` 替换为 `-only-testing:NekularityUITests/ZZInterfaceCapabilityTests/testRealPreviewZeroSideEffectsAndRenderIsolation`。[该用例](../UITests/ZZInterfaceCapabilityTests.swift) 自行设置 `NK_INTERFACE_TRACE_RUNS=1`。仅 Debug 的[渲染器](../App/TidePageRenderer.swift) 按节点 ID 在进程内累计脚本运行器调用次数，通过 `interface.script.node-live` 的辅助功能值读取。预览及旋转重绘应保持 0，确认应用后应为 1，拒绝另一份文本的权限后仍应为 1。计数只说明调用次数。分别核对传输层实际请求、预览前后的文件变动，以及授权记录和一次许可余量。权限页为空或脚本计数为零都不能单独证明这些副作用未发生。

### 复跑预览隔离与封面对照

准备好 Core，在上文选定的独立 iPhone 模拟器上运行 [ZZTidePreviewIsolationTests](../UITests/ZZTidePreviewIsolationTests.swift)。[启动入口](../App/NekularityApp.swift) 只在 Debug 模拟器中启用[隔离场景](../App/TidePreviewIsolationFixture.swift)。测试进程自行监听 `127.0.0.1` 的动态端口，生成随机路由并传入启动参数。夹具安装内置测试源并使用内存媒体令牌，无需外部源、账号或手动启动服务。

```sh
xcodegen generate
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${RUNNER_TEMP:?}/preview-isolation" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZTidePreviewIsolationTests/testPreviewThenLiveTransportAndUnrelatedAuthorizationsKeepTheScrolledPage test
```

同一份文本 A 和同一组临时存储先用于预览，卸载预览后再用正常交互模式展示。结合用例断言和 `.xcresult` 中的 `Preview isolation and positive controls` 附件核对以下证据。

1. 预览显示示例作品，旋转和重绘后 `probe` 脚本计数应保持 0。直至卸载后的观察期结束，回环端收到的普通封面、媒体封面和异常请求均应为零。每次 `Check` 比较临时目录内文件的路径、字节、修改时间和文件编号，以及独立 defaults、应用文本、草稿、授权与审计记录。A 的一次许可 ID 不变，`usesRemaining` 应为 1，且无待写授权或持久化错误。
2. `Live` 应显示夹具漫画和视频，`probe` 计数应为 1。分别检查两条路径的请求接收数和 PNG 响应成功发送数均大于零。普通封面 `comic.png` 不带 `X-Emby-Authorization`，媒体封面 `Items/episode/Images/Primary?maxHeight=480` 须带含测试令牌的该请求头。发送成功本身不能证明图片已在屏幕解码。
3. 用 `Enter second` 进入第二页，再上滑至 `Third page anchor`，记录 `trace` 节点中心。依次授权不同 ID 的 B 和与 A 同 ID、内容不同的 A2。每次应新增一条独立审计事件，A 的许可 ID、余量和原事件 ID 不变。第三页锚点与返回按钮仍可见，`trace` 计数保持 1，中心横纵坐标变化各不超过 2 pt，首页入口不可点。最后返回首页并检查清理完成。

覆盖范围限于从 `TideInterfaceRenderer` 进入的两条封面路径及上述快照。绕过上层直接调用私有 Artwork 组件、产品按域联网和真实站点行为均需另验。

## 共享套件和界面取证

在上述 `build-for-testing` 成功后运行。每轮用新的输出目录，保留模拟器签名以覆盖 Keychain。

```sh
bash scripts/run-swiftui.sh Nekularity com.laincat.nekularity shared-ui
result="$(head -n 1 "$RUNNER_TEMP/shared-ui/result-path")"
xcrun xcresulttool get test-results summary --path "$result"
xcrun xcresulttool get test-results tests --path "$result" > "$RUNNER_TEMP/cases.json"
python3 scripts/check-shared-ui.py "$RUNNER_TEMP/cases.json"
```

- 共享脚本核对四个夹具源，启动[标准 AI 服务](../UITests/Fixtures/standard-ai/README.md)（18796）和主题服务。查 `.xcresult` 与服务日志。`check-shared-ui.py` 核对用例身份与允许跳过的理由。需要别的类时用完整 `-only-testing:NekularityUITests/ZZInterfaceStudioTests` 等选择器，按用例准备服务。
  - 标准 AI 的 [Kit 流式用例](../Tests/NekularityKitTests/StandardAIStreamDeliveryTests.swift) 是顶层函数。运行 `swift test --filter 'streamPiecesArriveInOrder|terminalStreamRejectsRetainedEmitter|streamStopsAtCancellationOrRetirement|aSupersededStreamIsDropped|streamAllowsUnrelatedDelegateWorkWhileMainIsBusy|cancellingAFullStreamReleasesTheDelegate|streamMainBurstHandlesReentrantReplacement'`，核对七个函数均执行。终值和旧请求被替换两例的 `throwing`、取消或退役的 `retire`、重入替换的 `replace` 都须分别覆盖 `false` 和 `true`。
  - 首片须在操作结束前送达，后续片段按序各交付一次，再交付终值。保持同一资料库活跃且修订不变，在成功或失败回调内及任务结束后调用保留的发送闭包，都不能追加片段或恢复已清空的临时文本。
  - 主线程忙时，后台发送单片后，同一串行委托队列上的无关工作仍须推进，最终先收到 `piece` 再收到 `answer`。
  - 另测[每个请求的缓冲区](../Sources/NekularityKit/AI/StandardAIRequest.swift)满时取消。当前容量为 64 片，按片段计数，不代表字节上限或性能承诺。填满后后台再发送可能等待。取消后同一队列上的后续工作须能执行，任务须标为已取消，忙碌状态清除，不能交付任何片段、终值或错误。
  - 主线程同步连发 129 片，缓冲区满时直接交付最早的片段。不替换时，循环结束立即可见前 65 片，最终按序收到全部 129 片和 `answer`。若在首片 `0` 的回调中重入并启动替换请求，循环结束只应看到 `0`，随后只追加 `catalog`。两支结束时均须空闲。
  - 取消请求或退役资料库后，任务应取消并退出忙碌状态，放行旧操作不得交付迟到片段、终值或错误。替换请求后，旧片段、旧结果和旧错误不得干扰新请求或提前清除其 `isRunning`。这些用例模拟请求接口。

**标准 AI 实际回环**　[ZZStandardAIStreamTests](../UITests/ZZStandardAIStreamTests.swift) 仅在可丢弃的专用模拟器上运行，`OpenAI Chat` 须未配置。端点、模型和密钥均须为空，禁止预填配置或使用真实凭据。若配置无效、钥匙串拒读、出现意外弹窗或无法在已核实的表单内唯一定位密钥框，立即停止，不覆盖或清空已有数据。

`shared-ui` 自行启动并在退出时停止共享服务。独立复跑时避开共享套件，独占 `127.0.0.1:18796`。每个方法都在第二个终端从仓库根目录启动一次[专用服务](../UITests/Fixtures/standard-ai/serve.py)，保留默认发送间隔。确认本进程输出 `ready` 且地址和端口正确，再在完成固定构建的原终端单跑对应命令。每轮复核并停服后再启动下一轮。

```sh
ai_run=$(mktemp -d) && python3 UITests/Fixtures/standard-ai/serve.py --port 18796 --log "$ai_run/ai.jsonl"
```

正常完成时须先看到正在写入，再按序显示完整的流式回答，写入提示消失。此例还通过 `GET /requests` 核对相对启动前只新增一个请求体，`stream=true` 且模型为 `fixture-model`。

```sh
xcodebuild "${pinned_ui[@]}" test-without-building \
  -only-testing:NekularityUITests/ZZStandardAIStreamTests/testStreamedAnswer
```

断流时须显示未完成错误，写入提示消失，不保留半截回答或流式完成标签。两例都使用 `/v1`，由合成输入触发断流。

```sh
xcodebuild "${pinned_ui[@]}" test-without-building \
  -only-testing:NekularityUITests/ZZStandardAIStreamTests/testStreamCutoff
```

- **用例直接断言**　两例在发送前记录 `GET /events` 的事件数，只检查该偏移之后的新增事件。须恰有一个 `request`，满足 `endpoint=chat/completions`、`authorized=true`、`cookie_present=false`。按该请求的整数 `id` 查找对应的 `stream_complete` 或 `stream_cut`。共享服务中按本次请求的实际 `id` 匹配，不要求等于 1。
- **手动复核**　在 `ai.jsonl` 中按本次事件范围和同一 `id` 核对 `request` 之后有 `streamed` 且 `protocol=chat`。正常路径应为 `mode=normal`、`stream_complete`、`sent=4`，断流路径应为 `mode=cutoff`、`stream_cut`、`sent=2`，没有完成标记。`mode` 查 `streamed`，`sent` 查终止事件。服务不可用而跳过、任一证据文件缺失或不可解析、只有旧事件均不能算通过。请求无效或被拒绝时停止。
- **清理与隐私**　若用例已修改表单，核对重启后配置仍符合本次写入阶段。仅在确认本例已保存密钥且状态一致时清除它，再核对无密钥、重置端点和模型并检查空表单。清理失败就停止复用该模拟器。`ai.jsonl.requests.jsonl` 保存合成请求体，`rejected` 事件也可能含正文。在独立服务的 `$ai_run` 或共享套件的 `$RUNNER_TEMP/shared-ui` 中就地核对两份文件，不粘贴或上传正文。独立服务用 `Ctrl+C` 停止，核验结束后删除本轮请求文件及事件日志。外部服务另验。

- [媒体服务器回环](#媒体服务器回环)和[旧媒体书架升级](#旧媒体书架升级)分别检查播放请求与旧存档。
- 工坊另查 `ZZInterfaceVisualEditorTests`、`ZZInterfaceCapabilityTests`、`ZZInterfaceGeneratorTests` 和 `ZZInterfaceLinkageTests`。相同条数换内容、取消权限提示、撤销另一版本、旋转和重新打开都要核对焦点和副作用。
- 共享套件排除专用截图。`bash scripts/run-swiftui.sh Nekularity com.laincat.nekularity tide-visual` 重建视觉数据并覆盖状态栏，`testBoardDragOrderSurvivesRelaunch` 验证拖动顺序。完整截图工程和清理顺序见[设计复核](DESIGN.md)。
- `NK_UI_TESTS=1` 让 `verify-ios.sh` 自动挑 iPhone，可指定 `NK_UI_SEED`。`NK_UI_ONLY` 只拼接 `NekularityUITests` 类下的方法名。不要用它筛选 `ZZ` 类。

### 媒体服务器回环

按上文准备专用空白 iPhone 模拟器，保留默认模拟器签名以访问 Keychain，勿传 `CODE_SIGNING_ALLOWED=NO`。[ZZMediaServerAuthTests](../UITests/ZZMediaServerAuthTests.swift) 自行启动回环服务，使用虚拟令牌。运行整类时在同一宿主独占 18741–18749，双服务器用例同时使用 18746 和 18747。`testUpdateAllReportsCurrentRatherThanFailing` 也占用 18741，即使使用不同模拟器也要错开运行。

```sh
xcodebuild -project Nekularity.xcodeproj -scheme Nekularity -configuration Debug \
  -destination "platform=iOS Simulator,id=${NK_UI_DEVICE:?}" \
  -derivedDataPath "${NK_UI_DERIVED:?}" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN \
  -only-testing:NekularityUITests/ZZMediaServerAuthTests test
```

按场景查看 `.xcresult` 中的用例断言和回环计数。所有请求 URL 都不得包含虚拟令牌。

| 端口 | 验收判据 |
|---|---|
| 18741 | 从服务器浏览页开播。核对登录和流 `GET`，封面与所有原站流请求均须通过 `X-Emby-Authorization` 携带测试令牌。带 `Range` 的 `GET` 至少有一次完整发送非空 206 响应，只有 `HEAD` 探测不够。 |
| 18742 → 18743 | 原站收到带 `X-Emby-Authorization` 的流 `GET`，跳转目标必须实际收到请求。目标的请求头不得含令牌，也不得出现 `X-Emby-Authorization`、`X-Emby-Token`、`X-MediaBrowser-Token` 或 `Authorization` 这些头名。目标到达数为零不能通过。 |
| 18744 | 所有流请求须通过 `X-Emby-Authorization` 携带测试令牌，服务器须对流 `GET` 完整发出 401。检查后续请求没有回退到查询参数传令牌。 |
| 18745 | 从媒体中心 `MediaHubView` 开播，核对封面和流请求的 `X-Emby-Authorization`、流 `GET`、非空 206 及关闭后的进度回写。在点击 `RexContinueWatching` 续播行前立即记录各项计数。相对此基线，续播须新增鉴权流 `GET` 和完整发送的非空 206 `Range` 响应，再次关闭后须新增进度回写。 |
| 18746 与 18747 | 两台本地服务器使用相同显示名和条目 ID `item-7`，各有独立的虚拟凭据和起点。每次添加后记录唯一新增行的稳定 ID，确认两者不同。首次播放和冷启动后都按稳定 ID 从服务器浏览页打开条目。 |
| 18748 | 流请求须通过 `X-Emby-Authorization` 携带测试令牌，回环端应对流 `GET` 完整发出 403。检查没有误计 401、没有未知回退路径，重试不把凭据放进 URL。 |
| 18749 | 在服务器浏览页主动回退，关闭播放器并核对回写。按稳定 ID 重进服务器刷新目录，再开同一条目。两次分别核对请求起点、播放时钟、非空 206 和鉴权回写。 |

18745 只统计精确匹配 `POST /Users/u1/Items/item-7/UserData` 的回写。每次都须带 `X-Emby-Authorization` 和非负整数值 `PlaybackPositionTicks`，布尔值不算。首次关闭后采到的最后一个值须严格大于夹具注入刻度，且低于测试片的 95% 片尾阈值。续播关闭后的最后一个值须不小于首轮值，允许相等。媒体中心取服务器整秒位置与本地可续播位置中的较大值，继续观看使用本地历史。另核请求起点与 `video.elapsed` 的变化。

单跑 18748 时，把上方类选择器换成 `-only-testing:NekularityUITests/ZZMediaServerAuthTests/test403StreamRefusalDoesNotFallbackToURLToken`。18748 和 18749 都要按新增服务器的稳定 ID、名称和地址检查清理结果。

**18749 回退后重开**

1. **首次播放**　目录注入 `65_000_000` 刻度（6.5 秒），截到整秒后，`video.diagnostic` 的请求起点 `start=` 应为 6 秒。`video.elapsed` 须严格大于 6 秒。核对鉴权流 `GET` 的 `Range` 请求收到完整发送的非空 206 响应。
2. **回退并关闭**　点 `video.back15`，先观察到时钟回到 2 秒以内。关闭播放器前，必须取得第二个时钟读数，且该读数须严格大于首次低位读数并至少为 1 秒。未取得符合条件的第二个读数，用例即失败。关闭后须至少收到一条 `POST /Users/u1/Items/item-7/UserData`。首轮最后一条 `PlaybackPositionTicks` 须大于等于 `10_000_000` 且小于 `40_000_000`（1 秒至不足 4 秒）。
3. **重进目录**　返回服务器列表，记录 `itemsHits` 和 `itemsAuthed`，按同一稳定 ID 重进。两项计数都须增加，新目录的 `lastReturnedItemTicks` 须等于首轮最后的回写刻度。目标行重新出现后，在点击前记录流 `GET`、非空 206、回写次数和已解析刻度数。
4. **重播并关闭**　核对新增鉴权流 `GET` 和非空 206。将新目录刻度除以 `10_000_000` 并截到整秒，作为本轮预期起点。再次核对 `start=`，`video.elapsed` 须严格大于本轮预期起点。5 秒门槛只限制书架续播，较小的目录起点仍可非零。关闭后回写次数须增加。排除点击前已记录的刻度后，至少须有一条新增有效刻度，最后一条须严格大于本轮预期起点的秒数乘以 `10_000_000`。
5. **逐轮核对与清理**　两轮 `start=` 的比对容差均为 0.1 秒。首轮关闭后和重播关闭后都须满足 `userDataTicks.count == userDataHits`，每条回写都要解析出非负整数刻度。流请求和回写均须带 `X-Emby-Authorization`，URL 不得含令牌。按新增服务器的稳定 ID 定位唯一行，核对名称和地址，移除后 ID 集合应只少这一项。

该用例在同一进程刷新目录，不覆盖直接点击未刷新的原行、跨资料库冲突或外部服务器持久化。

**同名双服务器复验**

上方类选择器已包含双服务器用例，单跑时用下方诊断列表中的双服务器方法选择器。保持模拟器和 App 容器不变。先依次播放 A、B，再由用例重启 App，按原稳定 ID 从[服务器浏览页](../App/MediaServersView.swift)依次复开 A、B。四轮都要核对请求起点、实际观测的整秒时钟和回写。18745 的 `RexContinueWatching` 入口另测。

1. **首次播放**　`video.diagnostic` 的 `start=` 应等于该端注入刻度经 `PlaybackProgress.seconds(fromTicks:)` 截取的整秒值。`video.duration` 的辅助功能值是当前播放时间四舍五入后的整秒读数。两端都必须观测到读数高于各自起点，超时未达标则断言失败。
2. **保存点**　每端首轮最后一次 `PlaybackPositionTicks` 须严格高于该端原始注入刻度。将回写刻度换算为秒并四舍五入，得到预期的[书架](../Sources/NekularityKit/Shelf/ShelfStore.swift)保存点。两个保存点须彼此不同，各自高于截整起点且低于测试片的 95% 片尾阈值，确保仍可续播。整秒读数不能替代原始刻度比较。
3. **冷启动复开**　`start=` 须精确等于该端的预期保存点。整秒时钟读数须达到该点，允许相等。另按端截取本轮新增的 `UserData` 回写，每端至少一条刻度须严格大于该端本次 `start=` 换算的刻度。这样可以检查不足一秒的进度变化，无需整秒时钟再跳一格。
4. **四轮流量隔离**　每轮目标端须新增流 `GET`、完整发送的非空 206 `Range` 响应和关闭后的 `UserData` 回写。流请求与回写均须在 `X-Emby-Authorization` 中携带该端令牌，每次回写都要有合法非负整数刻度。非目标端的流 `GET` 和回写计数不得增加。任一端的 URL 和请求头都不得出现另一端的令牌。回环只核对收到的回写，真实服务器持久化须另验。

**逐次启动核对诊断**

以下四个方法分别覆盖 18741、18745、双服务器（18746 和 18747）及 18749。它们主动设置 `NK_VIDEO_DIAGNOSTIC=1`，请求启用引擎日志。每次用一条完整选择器替换上方类选择器，分别运行。

- `-only-testing:NekularityUITests/ZZMediaServerAuthTests/testLoopbackMediaServerHeaderAuthAndCleanURLs`
- `-only-testing:NekularityUITests/ZZMediaServerAuthTests/testLoopbackMediaHubAndContinueWatchingWithProgressWriteback`
- `-only-testing:NekularityUITests/ZZMediaServerAuthTests/testSameNameDualServersResumeAndWritebackIsolation`
- `-only-testing:NekularityUITests/ZZMediaServerAuthTests/testActiveRewindAndReplayPersistsAndReopensAtRewoundPosition`

用例不自动检查 `Documents/engine.log`。按模拟器、方法和启动时间区分日志，每次启动前记录文件状态，下一次启动前确认本次有新写入、非空且可读，仅在本地扫描本次新增内容中的凭据标记。双服务器方法分别在首启和冷启动时播放，清理后还会再次启动检查列表。按次区分日志，末次扫描不能证明前两次播放的日志情况。未能单独取证的启动标为证据不足。分开记录读取状态与命中数。未开启诊断、文件缺失、为空、无新写入或读取失败均不能算零命中。不要展示日志正文、凭据或测试标记。

**核对清理结果**　双服务器用例先核对每次唯一新增行的稳定 ID、共享名称和对应地址，再登记清理目标。正常结束时按 ID 先移除 B 并确认 A 仍在，再移除 A。对仍在列表中的目标，核对移除后 ID 集合只少该目标。确认两个 ID 都消失后，再重启 App 回到服务器列表，核对两者均未恢复。中途失败时的兜底移除不具备同等验证，需另查残留。保留结果后清理本次专用模拟器。

**Kit 播放会话与上报顺序**

在备好 Core 的 Mac 上从仓库根目录运行。

```sh
swift test --no-parallel --filter 'MediaPlaybackSessionIsolationTests|MediaProgressReportTests'
```

- [MediaPlaybackSessionIsolationTests](../Tests/NekularityKitTests/MediaPlaybackSessionIsolationTests.swift) 用内存令牌、内存书架和记录请求的替身模拟播放器回调。`consumeProgress` 先检查 `isCurrentPlayback(_:)`，通过后才写书架，再上报进度。服务器 A 首次上报 6.5 秒，书架为 A 记 7 秒，B 无记录。移除 A、替换令牌或手动退役后，旧回调在检查失败时直接返回 `nil`，不写书架，也不调用 `reportProgress`。另用旧会话直接调用 `reportProgress`，结果须为 `.discarded`，替身仍只收到首个请求。
  - 新会话应返回 `.sent`。换令牌后 A 记 1 秒，B 仍无记录。移除 A 后 B 记 2 秒，A 保持 7 秒。手动退役并等待上报完成后，新建存储实例，A 记 0 秒，B 仍无记录。每种情形均只应收到两次请求，逐次核对目标 URL、鉴权头中的令牌和刻度。
- [MediaProgressReportTests](../Tests/NekularityKitTests/MediaProgressReportTests.swift) 用可挂起首个响应的替身检查同账号同条目的上报顺序、回退、归零、失败后继续发送、重开与换账号。分别核对收到和完成的请求，已发送的写入可能在会话失效后才完成。

两套测试直接调用 `retireProgressReports()` 和 `finishProgressReports()`。[AppModel](../App/NekularityApp.swift) 的 `switchProfile` 已按同一时序接线：在 `prepareSwitch` 完成最终落盘提交后同步对旧 `MediaServerStore` 调用 `retireProgressReports()`，并按原资料库 ID 登记后台 `finishProgressReports()`；切到不同资料库不等待旧请求，快速回开同一资料库 ID 时在 `build` 前等待该收尾任务并执行 `Task.checkCancellation()`；切换失败回滚及切换界面、隐藏栏目均不触发退役。[MediaProfileSwitchTests](../Tests/NekularityKitTests/MediaProfileSwitchTests.swift)（`swift test --filter MediaProfileSwitchTests`）在 Kit 层配合 `ProfileStore.prepareSwitch` 与 `ServiceStore.prepareForSwitch` 按宿主时序直接验证 `MediaServerStore`、取消等待与切换失败，但未直接运行 `AppModel`、启动播放器或访问外部服务器。

### 旧媒体书架升级

[升级脚本](../scripts/check-media-shelf-upgrade.py) 需要 Python 3.10 或更高版本。离线自测检查合成书架的比对规则和设备归属判定，不读取用户文件，也不启动 App 或模拟器。

```sh
python3 scripts/check-media-shelf-upgrade.py --self-test
```

在 Mac 上使用默认 CoreSimulator 设备集、完整 Xcode 和同一提交按上文构建的 `Debug-iphonesimulator/Nekularity.app`。从列表复制已安装、兼容的 iOS 26 或更高版本的完整标识，例如 `com.apple.CoreSimulator.SimRuntime.iOS-26-0`。确认运行时兼容默认设备类型 `com.apple.CoreSimulator.SimDeviceType.iPhone-16`，必要时用 `--device-type` 传入已安装的兼容 iPhone 类型完整标识。脚本只在自己新建的模拟器上安装和启动，不接受已有设备的 UDID。

```sh
xcrun simctl list runtimes
printf 'Installed iOS runtime identifier > '
read -r NK_SHELF_RUNTIME
python3 scripts/check-media-shelf-upgrade.py \
  --app "${NK_UI_DERIVED:?}/Build/Products/Debug-iphonesimulator/Nekularity.app" \
  --runtime "${NK_SHELF_RUNTIME:?}"
```

- 只在新容器写入合成资料库和测试书架，不使用真实源、服务器、账号或用户存档。按正式启动路径检查不安全封面引用清除、同名服务器身份与进度分离、无绑定旧记录和普通收藏保留。冷启动后核对内容、文件编号与修改时间未变，默认 `shelf.json` 未被创建。
- 可选的不可变文件检查验证写入受阻时保留原件、解除限制后下次启动重试。同进程过滤与 `flush()` 重试另跑 `swift test --filter MediaArtworkPrivacyTests`。`SKIP immutable-file=0` 表示未验证受阻写入，`SKIP app-log-evidence=0` 表示没有本次进程的日志证据。日志仅检查新设备上限定时段的应用日志是否含合成标记。
- 检查退出码和 `owned-devices-deleted=1` 清理回执。`FAIL` 或非零退出均按失败记录，跳过项单列。脚本只删除有创建回执且归属复核通过的设备。若出现 `unconfirmed-create=1`，先核实设备归属，不能凭名称删除。

## 工作流能证明什么

| 工作流 | 触发与实际范围 |
|---|---|
| [kit-macos](../.github/workflows/kit-macos.yml) | 匹配路径的推送、PR、定时或手动。构建 Core 和 Kit，串行跑 Kit。仅手动提供 `level_sources` 才增加真实源检查 |
| [app-build](../.github/workflows/app-build.yml) | 匹配路径的 PR 或手动。常规路径编译模拟器测试、截图并跑共享套件。指定 `drag_base` 走拖动对比 |
| [ios-live-sources](../.github/workflows/ios-live-sources.yml) | 手动公网测试。核对安装、搜索、详情、阅读，结合 `source-probe.log` 和 `scripts/check-live-probe.py` 检查数量、尺寸与字节。站点失败单独记录 |
| [ios-release](../.github/workflows/ios-release.yml) | 设备包与测试编译。界面执行另选，标签路径可发布，见[发布指南](RELEASE.md) |

默认 Core 检出可运行 `python3 scripts/fixtures/magpie-http/run.py build/core` 验证[Magpie 回环](../scripts/fixtures/magpie-http/README.md)。回环、[字幕夹具](../UITests/Fixtures/media/hls-subs.md)和模拟器不能替代[真机和授权账号验收](DEVICE-ACCEPTANCE.md)。
