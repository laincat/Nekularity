# 发布、签名与回退

[English](RELEASE.en.md) | 简体中文 · [开发指南](DEVELOPMENT.md)

## 固定候选构建

1. 对照 [project.yml](../project.yml) 中 `Nekularity` 和 `TideWidgets` 的 `MARKETING_VERSION` 与 `CURRENT_PROJECT_VERSION`，两个目标保持一致，公开新构建递增构建号。记录目标提交、实际 Core 修订、解析后的 `Package.resolved` 和 Xcode 版本。跟随上游分支的两次构建可能解析到不同代码。
2. 从干净构建目录执行[开发检查](DEVELOPMENT.md)和[对应回归](TESTING.md)。明确标注是否执行模拟器与[真机清单](DEVICE-ACCEPTANCE.md)。保留日志、结果包、跳过原因和回退所需的已知可用包。
3. 检查 [LICENSE](../LICENSE) 和 [COPYING](../COPYING) 随包分发。LGPL-3.0-or-later 的 App Store / DRM 例外限二进制分发路径，仍需提供完整对应源码和修改。分发前核对第三方许可、素材署名及商店要求，保留[测试媒体出处](../UITests/Fixtures/media/hls-subs.md)。

## 区分构建与公开发布

[ios-release.yml](../.github/workflows/ios-release.yml) 可手动运行，也由推送 `v*` 标签触发。只验证候选时手动选择分支。发布步骤检查 `refs/tags/v` 前缀，手动选版本标签也可能发布。作业构建 Core，跑 Magpie 回环、文档和 Swift 检查、Kit 测试、未签名 Release 设备构建、成品 ATS 和模拟器测试编译，打包并上传 `Nekularity-unsigned-ipa`。

只有启用 `ui_tests` 才执行界面用例。手动 `ui_only` 使用逗号分隔的 `XCUITestClass/testMethod`。获准发布时核对目标提交再创建带注释的版本标签。`vX.Y.Z-beta.N` 匹配 `v*-beta.*`，工作流创建预发布并关闭 latest，其余匹配发布条件的标签走普通发布。核对自动说明并补充用户可见变化、兼容性和已知限制。不要为改文案移动标签。App 的首页默认策略读取成品的 `CFBundleShortVersionString`：Release 的 `X.Y.Z-beta.N` 启用 Beta 默认，其余（包括 Debug）不启用。GitHub 与 AltStore 同一 IPA 不区分安装器或索引轨道。验收时分别核对 Release Beta 的全新资料库、构建 38 覆盖升级、恢复原首页后重启以及稳定版；另核对内置 `official.tide` 确为待发布的实际版式，默认选择测试不能代替视觉验收。Kit 的 `swift test --filter TideBetaHomeDefaultTests` 只验证策略与存储；还须检查生成的 Release App 确实不定义 `DEBUG`，成品版本值正确，再启动实际 Release Beta 与稳定对照包验证。

## 检查未签名 IPA

在 Mac 的仓库根目录执行，先把 `ipa` 指向实际下载的 `Nekularity.ipa`。用新的临时目录解包，检查每步退出状态。

```sh
ipa="$HOME/Downloads/Nekularity.ipa"
work="$(mktemp -d)"
shasum -a 256 "$ipa"
unzip -q "$ipa" -d "$work"
app="$work/Payload/Nekularity.app"
ext="$app/PlugIns/TideWidgets.appex"
test -x "$app/Nekularity" && test -x "$ext/TideWidgets"
test -s "$app/LICENSE" && test -s "$app/COPYING"
plutil -p "$app/Info.plist"
plutil -p "$ext/Info.plist"
sh scripts/verify-ats.sh --plist-only "$app/Info.plist"
```

对照附件摘要、大小、两个目标的版本与构建、最低系统 26.0、`com.laincat.nekularity` 和 `com.laincat.nekularity.widgets`。扩展点为 `com.apple.widgetkit-extension`。核对 `CoreRevision.txt` 与构建日志、`NSSupportsLiveActivities`、后台音频和两边 `TideGroup`。构建产物不能证明签名、组授权或系统功能实际可用。

## 重签与回退

主程序和扩展需要同一团队的独立描述文件。改标识时同时替换两者，扩展 ID 以主 ID 加点开头。两边授权同一 `TIDE_GROUP`，默认 `group.com.laincat.nekularity`。无组授权可在构建时传 `TIDE_ENTITLEMENTS= TIDE_GROUP=`，核对降级入口。先签内嵌扩展再签 App，查看双方实际 entitlements。覆盖升级保持原签名身份和容器访问条件。

回退前停止新增写入、保存重要文件和诊断，确认[迁移边界](MIGRATION.md)。`.venera` 不能还原整个容器。用副本对照旧包能否读取新书架、草稿、权限和凭据作用域。若不兼容，保留原件，先撤调用方再撤实现，必要时禁用受影响入口并发布修复。不得恢复带令牌的 URL、共享凭据或失效授权。

[AltStore 源仓库](https://github.com/laincat/AltStore) 独立生成索引。发布或回退后分别核对稳定与预发布轨道的目标版本、构建号、最低系统、下载地址和实际附件摘要，按需比较镜像。发现不一致先查上游发布标记与生成记录，不手改生成文件，不据此假定已同步。
