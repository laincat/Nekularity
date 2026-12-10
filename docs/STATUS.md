# Nekularity 现行状态

[English](STATUS.en.md) | 简体中文

本页只保留当前构建、已证实行为与有效证据指针。历史版本流水（0.2.x–0.4.8）、旧 Core pin 变动和旧分段交接留在 Git 历史与 GitHub Releases 中。仍待真机或真实账号核实的项目见 [UNVERIFIED.md](UNVERIFIED.md)，外部交接步骤见 [HANDOFF.md](HANDOFF.md)。

## 当前构建与基线

小说页现在可从空状态通过脚本 URL 安装 `novel-js` 源。安装失败留在表单中显示原因，成功则打开该源的书目。

| 项 | 现行状态 | 证据 / 备注 |
|---|---|---|
| 最近公开产物 | `v0.5.0` / build `35`（`b7a15d2`，内置 Core `c7da6f2`） | 发布 CI `47841814075`；IPA 36,738,312 字节，SHA-256 `a08c3dae9fa3b8f3050fef43908375651851129759af7118515ea57ecd21bea5`；AltStore 稳定轨道 `0.5.0`/35、nightly 仍 `0.5.0-beta.2`/35，三入口逐字节一致（`653190c`）；流程与回退见 [RELEASE.md](RELEASE.md) |
| 最近完整 Apple CI 回归 | `9b64e1a`（ATS 默认 HTTPS + `CleartextPolicy`） | CI `42743715195` **success**：Kit **509 tests / 87 suites**，模拟器界面 **34 PASS / 0 FAIL / 0 SKIP**，Magpie 回环夹具通过 |
| 依赖与 Core 策略 | `e353650` 起移除 Core pin，默认跟上游 `main`；播放引擎跟 `AetherEngine` 上游 `main`（FFmpegBuild 4.0.0） | 公开 IPA 现为 `0.5.0/35`，后续改动需新版本发布才会进入公开包 |
| 许可证 | LGPL-3.0-or-later 附 App Store / DRM 例外 | 见根目录 [LICENSE](../LICENSE) 与 [COPYING](../COPYING) |

## 已证实能力地图

小说的热门、搜索、详情、章节阅读，以及改编在 1/2 段暂停后续跑、整章出图、单格重绘和本地图片读取，均已在[模拟器回环回归](https://github.com/laincat/Nekularity/actions/runs/46370134163)通过。该次 Kit（Swift Testing 583、XCTest 34）和 App 构建通过；完整 UI 34 通过、2 失败、0 跳过，失败均在标准 AI 用例的输入框清理，不是小说用例。未验证真机、真实 AI 端点。

| 领域 | 已证实行为 | 证据指针 |
|---|---|---|
| 漫画主线与隔离存储 | 源安装/更新、搜索分页、详情评分、阅读器解码与断网离线重读、书架、下载重试隔离、备份导入导出与分区 Cookie 隔离 | CI `42743715195`（Kit 509/87，UI 34/0/0） |
| 网络安全（ATS） | 默认 HTTPS（`NSAllowsArbitraryLoads=false`），`NSAllowsLocalNetworking=true`，仅对 `lrr.tvc-16.science` 设例外；`CleartextPolicy` 在建连前拒绝未声明的公网 HTTP（含 AI/Magpie/索引） | 提交 `51b9c3d`、`9b64e1a`；CI `42743715195`（11 条新单测 + 完整 UI） |
| 视频播放与字幕 | `AetherEngine` 画面时钟推进、源 `Referer` 传递、AVPlayer 字幕绘制与中英切换/关闭、30 秒 HLS 7 秒续播恢复 | CI `42199314431`、`42743715195`（共享夹具 `UITests/Fixtures/media/hls-subs/`） |
| 标准 AI 流式接口 | OpenAI Chat / Responses 与 Anthropic Messages 均已接流式呈现、增量输出、断流与响应头即时拒收（401 等不等待正文） | 提交 `b81b52d`；CI `42193319262`（`ZZStandardAIStreamTests`）及后续完整 UI |
| Magpie 原生供应商包 | 文件夹与归档导入、Keychain 凭据隔离、设备码/表单/API Key 登录、模型目录、流式对话与截断提示、本地真实 HTTP 回环验收 | `CoreMagpieTests`、`scripts/fixtures/magpie-http/run.py`、CI `42743715195` |
| 下载进度（仅 app 内） | 下载列表与详情页仍逐步显示每章页数进度；锁屏与灵动岛的 Live Activity 已移除（2026-12-10 决定，扩展与 kit 状态机一并删除） | `testAFailedDownloadCanBeRetriedFromTheDownloadsScreen`、`testDownloadedChapterReadsWithNoServer` 等下载 UI 用例；本轮 app-build CI |
| 主题与自适应布局 | 主题本地 HTTPS 安装与 HTTP 拒绝、iPad 宽屏与 AX5 辅助字号布局 | `scripts/theme-fixture.sh`、CI `42743715195`（UI 34/0/0） |

## 证据边界与后续工作

- CI 模拟器通过不等于真机签名安装、后台/锁屏播放、PiP、扬声器声音、真实账号或真实公网站点通过,详见 [UNVERIFIED.md](UNVERIFIED.md)。
- 本地 Windows 环境只负责文档结构（`scripts/check-docs.sh`）与 Swift 语法解析（`scripts/check-swift.py`），Swift 类型检查、`swift test` 与 App/UI 构建以 macOS / GitHub Actions 为准。
- 本轮架构演进与精简路线见 [ROADMAP.md](ROADMAP.md)。
