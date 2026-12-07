# 发布与回退

[English](RELEASE.en.md) | 简体中文

本页写清本仓库怎么发一个版本、发前核对什么、AltStore 源怎么自己跟上，以及当前稳定版的回退方法。仍未在真机验证的项目见 [UNVERIFIED.md](UNVERIFIED.md)，现行构建与证据见 [STATUS.md](STATUS.md)。

## 发布流程

1. 版本号与构建号写在 `project.yml` 的两个 target（App 与 Widgets 扩展）里，一次改两处；构建号每次公开产物递增。
2. 提交推上 `main`，在**该提交**上打注释标签 `vX.Y.Z`（预发布用 `vX.Y.Z-beta.N`），然后推送标签。
3. 标签推送触发 `.github/workflows/ios-release.yml`：构建 Core、Magpie 回环验收、文档与 Swift 语法检查、Kit 单测、无签名设备构建与 ATS 校验、界面测试编译、打包 IPA 并上传产物；最后一步用 `gh release create --generate-notes` 建 Release。
4. `--generate-notes` 只写一条 compare 链接，发布后要用真实更新日志覆盖：`gh release edit vX.Y.Z --notes-file ...`。不改标签、不重写历史、不动公共依赖的跟随方式。
5. 预发布在 GitHub 上必须保持 `prerelease`——AltStore 的 nightly 轨道只收预发布，稳定轨道只收正式版。

## 发布前核对

| 核对项 | 怎么核 | 通过标准 |
|---|---|---|
| 版本与构建跟提交一致 | 读发布 IPA 里的 `Payload/Nekularity.app/Info.plist` | `CFBundleShortVersionString`、`CFBundleVersion` 与标签和 `project.yml` 一致 |
| Bundle ID 与最低系统 | 同一份 plist，另读 `PlugIns/NekularityWidgets.appex/Info.plist` | `com.laincat.nekularity`、`MinimumOSVersion` 26.0；扩展 `com.laincat.nekularity.widgets` 同版本同构建 |
| 签名与包内容 | 看 IPA 内有无 `_CodeSignature`，是否带 `LICENSE` / `COPYING` | 未签名即预期（签名由侧载工具在设备上完成）；LGPL 要求的许可证随包分发 |
| 发布物完整性 | 本地下载的 IPA 与 Release 附件比对 SHA-256 | 与附件 digest 相等，且 `Content-Length` 等于体积 |
| 证据口径 | 只写 CI 上真跑过的作业 | 每条带作业名、运行链接与提交；模拟器、单测与真机分开写 |

## AltStore 源自己跟上

Nekularity 的条目由 `laincat/AltStore` 的「更新 SideStore 源」工作流生成，本仓库不写它：该工作流每小时第 7 分钟跑一次，收到 `repository_dispatch` 时也跑（当前约每 5 分钟一轮）。生成器 `tools/build_source.py --refresh` 重新读上游 Release 列表，稳定轨道取最新非预发布、nightly 轨道取最新预发布，并从 IPA 的 `Info.plist` 读版本、构建与最低系统。**不要手改源文件**；改了发布说明，下一轮刷新会同步过去。

三个公开入口必须逐字节一致才算同步完成：

- GitHub Release：`https://github.com/laincat/AltStore/releases/download/latest/apps.json`
- GitHub raw：`https://raw.githubusercontent.com/laincat/AltStore/main/apps.json`
- CNB：`https://cnb.cool/laincat/AltStore/-/git/raw/main/apps.json`

## 当前稳定版 0.5.0

| 项 | 值 |
|---|---|
| 标签 / 提交 | `v0.5.0` / `b7a15d2`（从 `0.5.0-beta.2` 那棵树去掉预发布后缀，构建号仍为 35） |
| 产物 | 36,738,312 字节，SHA-256 `a08c3dae9fa3b8f3050fef43908375651851129759af7118515ea57ecd21bea5` |
| 身份字段 | `0.5.0`（35），`com.laincat.nekularity`，最低 iOS 26.0，内置 Core `c7da6f2` |
| 发布 CI | `47841814075`：Kit 单测 589 tests / 102 suites + 34 XCTest、Magpie 回环、文档与语法检查、设备构建与 ATS、界面测试编译、IPA 打包与发布 |
| 界面用例 | 定向 `ZZFirstLaunchAppearanceTests` 在 `8c9011d` 上 1/1 通过（运行 `47824840322`）；本版树未跑界面用例 |
| AltStore 稳定轨道 | `0.5.0` / 35（生成提交 `653190c`，首次带上它的运行 `47848759063`） |
| AltStore nightly 轨道 | 仍为 `0.5.0-beta.2` / 35，未关闭 |
| 三入口核对 | `apps.json` SHA-256 `d34fec4204cf762221976689b43b1f9d686faff0167fb6dbf4d3911251d33321`，`apps-acg.json` `c5ebad23826d2d10781cc4a39209bfe02ff83c07fa2c03151dff9d94e919e1a5`；三入口与 `origin/main` 同提交逐字节一致 |

## 回退到 0.4.11

- **装回旧包**：取 [v0.4.11（构建 33）](https://github.com/laincat/Nekularity/releases/tag/v0.4.11) 的 IPA 重新签名安装。0.5.0 没有改动存储格式（只多了外观与主题相关的偏好键），书架、下载与阅读进度不会因降级丢失；装回后客户端可能仍提示可升级到 0.5.0，忽略即可。
- **把整版从源上撤回**：在 GitHub 把 `v0.5.0` 标回预发布（`gh release edit v0.5.0 --prerelease`，同时取消 Latest），下一轮刷新后稳定轨道自动回到 `0.4.11`。**不要手改 `apps.json`**；也不必删除标签或重写历史。
- 撤回后若要重新发同一版本，按上面的流程在新提交上重打标签，不要复用已撤回的那个。

## 已知未验项

- 真机签名安装、首次启动与从 0.4.11 覆盖升级。
- 后台与锁屏播放、画中画，以及字幕在 AirPlay / 外接显示器上的呈现。
- 实际扬声器出声（CI 夹具没有音轨）、下载 Live Activity 在锁屏与灵动岛上的呈现。
- VoiceOver、动态字体大字号、减少动态效果。
- 真实 AI 端点与 Magpie 供应商账号、真实 Jellyfin / Emby / Plex 服务器。

逐项取证方式见 [DEVICE-ACCEPTANCE.md](DEVICE-ACCEPTANCE.md)、[HANDOFF.md](HANDOFF.md) 与 [UNVERIFIED.md](UNVERIFIED.md)。CI 模拟器通过不等于真机通过。
