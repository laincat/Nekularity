# 开发指南

[English](DEVELOPMENT.en.md) | 简体中文

首次运行从下面的模拟器步骤开始。修改已有功能前读[仓库约定](../AGENTS.md)，用[使用指南](APP-GUIDE.md)找到用户实际走的路径。

## 在 Mac 上首次运行

使用完整 Xcode 和可用的 iOS 26 或更高版本模拟器。App 和发布工作流选择 Xcode 27.2，部署下限仍是 26.0。Kit 的宿主测试要求 macOS 26 或更高版本。准备 Git、[XcodeGen](https://github.com/yonaskolb/XcodeGen)、符合 [Core 的 go.mod](https://github.com/laincat/VeneraCat-Core/blob/main/go.mod) 的 Go。首次拉取 Core、Go 模块和播放器依赖需要联网。在仓库根目录执行各段命令。

```sh
xcodebuild -version
xcrun simctl list devices available
go version
xcodegen --version
sh scripts/fetch-core.sh
swift test --no-parallel
xcodegen generate
xcodebuild -resolvePackageDependencies -project Nekularity.xcodeproj -scheme Nekularity
open Nekularity.xcodeproj
```

1. 在 Xcode 选 `Nekularity` 方案、Debug 和一台 iPhone 或 iPad 模拟器，运行。没有可选设备时先安装对应 runtime。若 `xcodebuild` 只找到 Command Line Tools，在 Xcode 的 Locations 里选择完整工具链。
2. 打开「设置 → 自检」，核对版本、构建与 Core 修订。空环境可以先看「书架」和「设置」。想验证首张页图，无需真实账号，按[测试指南](TESTING.md)在独立模拟器运行阅读用例。
3. 缺少二进制目标时检查 `Vendor/VeneraCatCore.xcframework`。脚本默认在 `build/core` 检出 `origin/main` 并替换框架，写出 `Vendor/CoreRevision.txt`。复现指定版本可改用 `sh scripts/fetch-core.sh ../VeneraCat-Core`，参数是已检出目标提交的 Core 仓库。更换后重新生成工程，保留真实修订和 `-dirty` 标记。

[Package.swift](../Package.swift) 定义 Kit 和测试。[project.yml](../project.yml) 定义 App、扩展和界面测试。修改文件归属、资源、签名或编译条件后重跑 `xcodegen generate`。不要提交 `Vendor/` 或手改生成工程来保存配置。

## 从功能找到代码

| 要做的事 | 从这里进入 | 交付前要能说明 |
|---|---|---|
| 改源、阅读、下载、书架或播放 | [架构与状态归属](ARCHITECTURE.md) | 哪个服务写入，取消或切环境后谁丢弃旧结果 |
| 适配旧客户端或旧存档 | [公开接口与数据迁移](MIGRATION.md) | 旧值如何读、重存、重启和回退 |
| 接服务、标准 AI、供应商或阅读模块 | [扩展契约](KIT-EXTENSIONS.md) | 凭据来源、最小权限、未接入与失败路径 |
| 改界面文本、主题或导航 | [协议与工坊](INTERFACE-PAGES.md) · [设计依据](DESIGN.md) | 预览与应用差别，哪些变化需要用户确认，如何保持返回位置 |
| 验证并交付 | [测试与夹具](TESTING.md) · [真机验收](DEVICE-ACCEPTANCE.md) · [发布与回退](RELEASE.md) | 实际执行范围、失败和跳过项、复现与撤回办法 |

## 模块边界与变更顺序

1. 先写出输入、返回值、依赖方向、状态作用域和唯一写入者。改旧功能先隔离本次涉及的共享状态与副作用。跨端规则在 Core 定义，客户端通过适配接口接入，在 App 入口组装实现。保持单向依赖，禁止跨模块私改文件、互持可变存储和循环调用。
2. 例如增加一种首页数据筛选，先在 Kit 的 `Interface/` 校验字段并从 `TidePageCatalog` 派生结果，再由编辑器生成差异，渲染器展示结果。需要写收藏时向原功能提交意图。不要把 Store、令牌或网络客户端交给文本。
3. 将样式、纯转换、请求执行、授权、持久化分开。预览和重绘不得触发受限操作。异步完成后核对当前环境、来源、版本和请求，只更新相关视图。保持现有目标划分，拆目标须有编译隔离、复用或构建测量依据。
4. 在测试或调试入口注入独立目录、账号和可控制返回顺序的替身，经过正式校验。验证成功与失败，也验证无关环境、稿件、导航和请求次数不变。结构调整与功能变化分别提交，说明模块、兼容性、验证命令、未测项和回退顺序。

## 本地检查与故障定位

```sh
sh scripts/check-docs.sh
python3 scripts/check-swift.py
git diff --check
```

文档中英文成对、顶部互链。用 Python 3.10+ 执行 `python3 scripts/update-pair.py spec.json`，双语锚点格式见[脚本开头](../scripts/update-pair.py)，`pair` 填实际存在的中英文路径。结构检查只比较配对、根目录、二级标题和表格行数，另核链接、锚点和语义。

在独立 Python 环境安装 `python3 -m pip install tree-sitter tree-sitter-swift` 可启用语法解析。缺解析器时记录仅运行规则。已准备 Go 和 Core 源码时，`sh scripts/check-surface-offline.sh build/core` 用 gobind 核对 ObjC 选择器。两项都不能验证 Swift 类型、作用域与并发。

Mac 上备好框架后运行 `sh scripts/verify-ios.sh`。查 `build/verify/` 的日志，核对 Kit 测试、未签名设备构建和成品 ATS。默认跳过界面执行。没有 XcodeGen 时默认失败，显式 `NK_TYPECHECK_ONLY=1` 才尝试降级，不能据此验收 App 资源。解包时间戳异常或依赖变化时用干净构建目录重验。

可选的 `sh scripts/xcode-cas-build.sh` 要求 Xcode 27+ 和已解析的 `Package.resolved`，只编译模拟器测试产物。可信工作树间复用时保持相同目录末名与依赖修订，`NK_CAS_PATH` 和 `NK_DERIVED_DATA` 使用不同绝对路径，后者按树隔离。
