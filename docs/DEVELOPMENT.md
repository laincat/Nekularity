# 开发指南

[English](DEVELOPMENT.en.md) | 简体中文

## 桌面、锁屏与灵动岛

重新生成 Xcode 工程。主程序 `com.laincat.nekularity` 和扩展 `com.laincat.nekularity.widgets` 需同一团队的独立签名描述文件，均授权 `TIDE_GROUP`（默认 `group.com.laincat.nekularity`）。侧载重签时同时替换两个 Bundle ID 和共享组，保持扩展 ID 以主程序 ID 加点开头。无组授权时构建可传 `TIDE_ENTITLEMENTS= TIDE_GROUP=`，两个目标都不申请组权限，小组件提供打开 App 的入口。发布包检查 `PlugIns/TideWidgets.appex`，未签名包不能证明设备已授权。

在桌面添加继续阅读、继续观看或书架进度，检查小、中、大尺寸以及锁屏行内、圆形和矩形。共享文件仅含百分比、数量、生成时间和随机标记，24 小时过期。锁屏不显示作品名。点按由当前环境查找最新记录，旧环境入口失效。系统决定刷新频率。使用真实多页下载核对锁屏实时活动与灵动岛，检查完成、失败、取消、切换环境和重启清理。系统禁用实时活动时下载照常运行，未申请额外后台执行时间。

## 目录

| 目录 | 内容 |
|---|---|
| `App/` | SwiftUI 界面:源管理、搜索、详情、阅读器、源发起的对话框与人机验证 |
| `Sources/NekularityKit/` | 不含界面的部分:Core 封装、网络、Cookie、存储、图片加载 |
| `Tests/` | NekularityKit 单元测试 |
| `docs/` | 架构与状态 |
| `scripts/` | 编译 Core、文档检查、Swift 语法检查 |

## 模块边界与依赖方向

每项新功能先确定谁拥有数据、谁可以修改、谁负责外部操作。依赖从界面指向功能服务，再指向所需的协议、模型和适配接口。由应用入口提供具体实现。多个功能需要协作时，使用明确的操作和返回值，避免互相持有对方的可变存储。

| 边界 | 职责和依赖限制 |
|---|---|
| VeneraCat Core | 跨端业务规则、源脚本、订阅和数据解析。通过 `host` 接口请求宿主能力，保持独立于 SwiftUI 和 iOS 生命周期。 |
| Core 适配与平台服务 | `CoreClient` 封装 gomobile 调用。宿主实现网络、Cookie 分区、验证、播放器和系统存储等能力。平台类型和 `Mobile*` 留在相应适配层。 |
| 客户端功能 | 书架、搜索、阅读、下载等各自管理操作、状态及任务的取消。跨功能只传必要数据、标识或操作接口。切换环境时隔离旧任务的结果。 |
| 界面协议与转换 | 文本、清单、兼容迁移、校验、差异和渲染模型转换保持纯数据处理，返回结构化错误。不得依赖视图、文件系统或脚本引擎。 |
| 编辑与持久化 | 编辑器拥有未确认输入和预览。存储服务分别管理草稿、已应用版本和历史。只有明确提交或丢弃对应草稿才能清除它。 |
| 授权与运行时 | 权限服务根据文本身份、内容和具体能力判定访问。受限操作在实际执行前取得授权，一次许可须在首次异步等待前原子占用。未支持的能力保持关闭。 |
| SwiftUI 与主题 | 视图呈现相关状态、处理交互并调用功能接口。样式与行为分开。重绘不得触发受限操作，撤销授权要使相关旧结果失效。 |

模块可以先在现有 target 内按职责分离。只有在需要编译期限制依赖、独立复用或有构建测量依据时，再拆 SwiftPM target。拆分前核对访问级别、并发隔离、XcodeGen 和测试依赖。

### 变更验收

1. 说明改动涉及的接口、状态作用域与副作用。涉及持久化或协议时，用旧版数据验证读取、再保存和恢复，写明迁移与回退方式。
2. 为改动增加正向用例和隔离用例。例如《汐页》中，应用 B 后重启仍能恢复 A 的草稿。拒绝或取消 B 时原首页与草稿不变。撤销 B 的授权不应重建 A、重跑 A 的脚本或改变其导航位置。
3. 涉及权限时，分别核对界面提示和实际执行次数。用离线替身证明获准操作可以执行，拒绝或撤销后没有发出请求，并发争用同一份一次许可时最多执行一次。注明产品入口是否实际接入。
4. 记录所测提交、命令、设备、通过与失败结果及跳过项。按改动范围运行下方构建和测试。界面改动还要验证真实交互、宽窄屏与无障碍表现。仅通过语法检查不能证明构建或交互通过。

## 编译

需要 macOS、Xcode 26、Go(版本见 Core 的 `go.mod`)和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。

```sh
scripts/fetch-core.sh            # 编译 VeneraCatCore.xcframework 到 Vendor/
swift test                       # NekularityKit 单元测试
xcodegen generate                # 生成 Nekularity.xcodeproj
open Nekularity.xcodeproj
```

默认构建 Core 的上游 `main`。也可以传入本地 Core 目录:`scripts/fetch-core.sh '../VeneraCat Core'`。

### 多个工作树共享编译缓存（Xcode 27+）

把工作树放在 `A/Nekularity`、`B/Nekularity` 这样的路径下。SwiftPM 用真实目录名生成 `-package-name`，名字不同会让 Kit 和 App 缓存失效。先在各树准备同一版本的 Core 并运行 `xcodegen generate`。在第一棵树解析依赖，将生成的 `Nekularity.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` 复制到其他树的相同位置。

```sh
xcodebuild -resolvePackageDependencies -project Nekularity.xcodeproj -scheme Nekularity
scripts/xcode-cas-build.sh
NK_CONFIGURATION=Release scripts/xcode-cas-build.sh
du -sh ~/Library/Caches/Nekularity/{CAS,DerivedData}
```

脚本默认以 Debug 编译 Nekularity 和对应的 UI 测试包，使用 iOS 模拟器目标，关闭索引和签名，不运行测试。可选 Release。`NK_CAS_PATH` 和 `NK_DERIVED_DATA` 接受绝对路径，默认共享上述 CAS，按工作树路径隔离 DerivedData。只在自己信任的代码之间复用 CAS，目录仅限本人读写。停止相关构建后可删除 `~/Library/Caches/Nekularity/CAS` 释放空间，下次编译会重建缓存。

## iPhone 与 iPad 窗口验证

目标为 iOS 和 iPadOS 26 及以上。iPhone 11 系列起覆盖 SE 2/3、mini、Plus、Pro Max、Air 和 Duo 等尺寸，iPad 覆盖 mini、标准、大屏和窄窗。按场景实际可用宽高和动态字号布局，设备名只用于选择验证样本。iPhone 支持竖屏和左右横屏，iPad 还支持倒置竖屏。短横屏保留系统导航。Duo 需要在折叠、展开、旋转时检查系统保留区、书架选择、阅读位置和播放连续性。

运行 `swift test --filter TideLayoutTests` 检查边界。仅在独立模拟器安装测试包后运行 `python3 scripts/seed-visual-comparison.py UDID`，它会重建两个视觉夹具环境的测试数据。用 `-only-testing:NekularityUITests/NekularityUITests/testVisualComparison` 生成首页、书架、统计切换和宽屏收放的附件。`TEST_RUNNER_NK_VISUAL_ORIENTATION` 可指定 `portrait`、`landscape` 或 `current`。旧单本基线使用种子参数 `--single-book` 并设 `TEST_RUNNER_NK_VISUAL_SINGLE_BOOK=1`。完整 53 屏仍走 `scripts/legacy-capture-project.py` 和 `scripts/run-swiftui.sh`。脚本在临时 `Capture/` 生成独立入口；`project.yml` 的 Debug 配置为 App 与 UI 测试定义 `DEBUG`，截图工程继承。CI 生成后用 `scripts/check-capture-project.py` 校验入口已进入 Sources 阶段。用后删除 `Capture/` 并重新生成正式工程。排序回归用 `testBoardDragOrderSurvivesRelaunch`。

## macOS 构建范围

本仓库没有 macOS 应用目标:`project.yml` 只生成 iOS App和 iOS 界面测试。`Package.swift` 让 NekularityKit 同时声明 macOS,目的是让单测直接在构建 App 的 Mac 上运行。`.github/workflows/kit-macos.yml` 因此在 `macos-26` 上从源码构建 Core 的 macOS slice,执行 `swift build` 与 `swift test --no-parallel`。

这是真实的 macOS 进程与真实的 Core 运行时,但**不是桌面版 App**:没有窗口、没有界面,也不能替代真机验收。需要桌面端时用 Nekophage。

`kit-macos.yml` 只编译 `Sources/` 与测试,**不编译 `App/`**:改了界面代码而没人编译,只有发布作业或手动的 live-source 作业会发现。`.github/workflows/app-build.yml` 补上这一段——`xcodegen` + `xcodebuild build` 编到模拟器,不起模拟器、不跑用例、不签名,只在 `App/**` 或 `project.yml` 变化时跑。它**不覆盖界面测试**:`build` 不会编译 `UITests/`,那仍然只有 live-source 作业会碰到。

为了不让文档改动排队等 macOS:push 与 PR 只在 `Sources/`、`Tests/`、`Package.swift`、构建 Core 的脚本和本 workflow 自身变化时触发;另有一次每天 02:30(Asia/Shanghai,18:30 UTC)的全量运行,`workflow_dispatch` 可手动跑。定时运行不受 path 过滤限制,所以上游 Core 变了、这一天没人提交,也照样跑一次。只改根目录或 `docs/` 的 Markdown 不会触发它。

## iOS 模拟器上的真实源

`.github/workflows/ios-live-sources.yml` 只手动触发，不属于 push/PR 门禁：一个站点周日挂了、或者关键词不再命中，不该决定一次提交是否合格。它构建 Core、App 与界面测试（Xcode 27 工具链，与发版一致 —— AetherEngine 的类型检查在 Xcode 26.6 上过不去），然后跑 `ZZLiveSourceTests`：三条声明 1.17.0 的 `photo_deck` 源按固定提交经 App 自己的「添加 → 脚本链接」装进去，再逐段搜索、详情、阅读，首图必须解码出宽高。一个源一个用例，一个站点被挡只停那一条。

界面用例看不见 Core 返回了多少条、多少页、图片多少字节。所以 App 在 `NK_SOURCE_PROBE=1` 时把四段结果和耗时写进容器里的 `Documents/source-probe.log`，`scripts/check-live-probe.py` 把这份日志变成结论：缺一段、没有结果、章节没有页、解码没有尺寸或字节，作业就失败。这个开关在 Release 里恒为假。

## 仓库

本仓库是**私有**的:`https://github.com/laincat/Nekularity`。Core 与它不同,是公开的 —— 所以验证机器可以 clone Core,却需要凭据才能拿到这里的源码。

## 在没有 Xcode 的机器上

`scripts/check-swift.sh` 只解析语法,任何机器都能跑:`python3 scripts/check-swift.py`(不需要 Xcode,能抓未闭合的字符串、括号这类错误)。

接口面也能在这里查:`scripts/check-surface-offline.sh` 用 gobind 生成 Core 的 ObjC 头,再跑与 Mac 同一份选择器清单,约十秒。它查的是**头文件**,不是记忆 —— 清单里写错一个选择器,以前要等一趟传输之后才会暴露。

在另一台 Mac 上验证时优先直接拉取 Git 提交或跑 `.github/workflows/ios-release.yml`;无法直接 clone 远程时,用 `scripts/make-tree-transfer.sh` 打包并回验整棵 Git 树(带 `.git` 与完整工程配置)。
