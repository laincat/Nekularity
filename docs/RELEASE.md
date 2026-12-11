# 发布与回退

[English](RELEASE.en.md) | 简体中文

本页写清本仓库怎么发一个版本、发前核对什么、AltStore 源怎么自己跟上，以及当前稳定版的回退方法。仍未在真机验证的项目见 [UNVERIFIED.md](UNVERIFIED.md)，现行构建与证据见 [STATUS.md](STATUS.md)。

## 发布流程

1. 版本号与构建号写在 `project.yml` 的两个 app target（`Nekularity` 与 `NekularityU`）里，一次改两处；构建号每次公开产物递增。
2. 提交推上 `main`，在**该提交**上打注释标签 `vX.Y.Z`（预发布用 `vX.Y.Z-beta.N`），然后推送标签。
3. 标签推送触发 `.github/workflows/ios-release.yml`：构建 Core、Magpie 回环验收、文档与 Swift 语法检查、Kit 单测、无签名设备构建与 ATS 校验、界面测试编译、打包 IPA 并上传产物；最后一步用 `gh release create --generate-notes` 建 Release。
4. `--generate-notes` 只写一条 compare 链接，发布后要用真实更新日志覆盖：`gh release edit vX.Y.Z --notes-file ...`。不改标签、不重写历史、不动公共依赖的跟随方式。
5. 预发布在 GitHub 上必须保持 `prerelease`——AltStore 的 nightly 轨道只收预发布，稳定轨道只收正式版。

## 发布前核对

| 核对项 | 怎么核 | 通过标准 |
|---|---|---|
| 版本与构建跟提交一致 | 读发布 IPA 里的 `Payload/Nekularity.app/Info.plist` | `CFBundleShortVersionString`、`CFBundleVersion` 与标签和 `project.yml` 一致 |
| Bundle ID 与最低系统 | 读同一份 plist，并确认包里不再有 `PlugIns/` 扩展 | `com.laincat.nekularity`、`MinimumOSVersion` 26.0；下载 Live Activity 已移除，包里不应再出现 widget 扩展 |
| 签名与包内容 | 看 IPA 内有无 `_CodeSignature`，是否带 `LICENSE` / `COPYING` | 未签名即预期（签名由侧载工具在设备上完成）；LGPL 要求的许可证随包分发 |
| 发布物完整性 | 本地下载的 IPA 与 Release 附件比对 SHA-256 | 与附件 digest 相等，且 `Content-Length` 等于体积 |
| 证据口径 | 只写 CI 上真跑过的作业 | 每条带作业名、运行链接与提交；模拟器、单测与真机分开写 |

## AltStore 源自己跟上

Nekularity 的条目由 `laincat/AltStore` 的「更新 SideStore 源」工作流生成，本仓库不写它：该工作流每小时第 7 分钟跑一次，收到 `repository_dispatch` 时也跑（当前约每 5 分钟一轮）。生成器 `tools/build_source.py --refresh` 重新读上游 Release 列表，稳定轨道取最新非预发布、nightly 轨道取最新预发布，并从 IPA 的 `Info.plist` 读版本、构建与最低系统。**不要手改源文件**；改了发布说明，下一轮刷新会同步过去。

三个公开入口必须逐字节一致才算同步完成：

- GitHub Release：`https://github.com/laincat/AltStore/releases/download/latest/apps.json`
- GitHub raw：`https://raw.githubusercontent.com/laincat/AltStore/main/apps.json`
- CNB：`https://cnb.cool/laincat/AltStore/-/git/raw/main/apps.json`

## 当前稳定版 0.5.1

| 项 | 值 |
|---|---|
| 标签 / 提交 | [`v0.5.1`](https://github.com/laincat/Nekularity/releases/tag/v0.5.1) / `3a45c36` |
| 产物 | `Nekularity.ipa`，36,965,230 字节，SHA-256 `993a2ffef95602647d26b355e3ab3c2b3287798a4bed692c965235bf318aa051` |
| 身份字段 | `0.5.1`（构建 36），`com.laincat.nekularity`，最低 iOS 26.0，内置 Core `bdb3741`。此 IPA 早于 `main` 移除下载实时活动的改动。 |
| 已发布改动 | [与 0.5.0 对比](https://github.com/laincat/Nekularity/compare/v0.5.0...v0.5.1)：漫画订阅分主订阅、扩展、MOD，另有独立的视频订阅；源 API 级别从 1.16.0 升到 1.17.0。 |
| 发布 CI | [运行 48430601052](https://github.com/laincat/Nekularity/actions/runs/48430601052)：Kit 单测、未签名设备构建、界面测试编译、IPA 发布通过；跳过了界面测试执行。 |
| 定向模拟器证据 | [视频运行 48372919127](https://github.com/laincat/Nekularity/actions/runs/48372919127) 在 `c215bf2` 上使用回环目录和 Apple 公共 HLS 样例。这是不同的源码提交，不是对已发布 IPA 或签名真机的测试。 |
| AltStore | [`bbad2bd`](https://github.com/laincat/AltStore/commit/bbad2bd11fd631c70982290542c818e09a23a026) 的完整、ACG 两份源均收录稳定版 `0.5.1` / 36；该快照的 nightly 仍是 `0.5.0-beta.2` / 35。 |

## 安装与回退

- IPA 未签名，安装前需重新签名。若覆盖升级，保留同一应用标识和签名配置。源码通过原来的 `lastIndexURL` 键保留已保存的自定义漫画订阅地址，作为主订阅；真机覆盖升级的保留情况未验。
- 如需旧包，可下载 [`v0.5.0`（构建 35）](https://github.com/laincat/Nekularity/releases/tag/v0.5.0)。先备份；回退后是否保留设置、书架和下载，未在真机上验证。
- 若需全源回退，先核对生成器会选中哪个较早的稳定版。不要手改 `apps.json`，也不要为修正文案移动标签或替换二进制。

## 已知未验项

- 真机签名安装、首次启动、覆盖升级与回退。
- 后台与锁屏播放、画中画，以及字幕在 AirPlay / 外接显示器上的呈现。
- 实际扬声器出声（CI 夹具没有音轨）。
- VoiceOver、动态字体大字号、减少动态效果。
- 真实 AI 端点与 Magpie 供应商账号、真实 Jellyfin / Emby / Plex 服务器。

逐项取证方式见 [DEVICE-ACCEPTANCE.md](DEVICE-ACCEPTANCE.md)、[HANDOFF.md](HANDOFF.md) 与 [UNVERIFIED.md](UNVERIFIED.md)。CI 模拟器通过不等于真机通过。
