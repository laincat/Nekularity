# 界面工坊与文本协议

[English](INTERFACE-PAGES.en.md) | 简体中文 · [开发指南](DEVELOPMENT.md)

## 从一份可撤回的改动开始

从「足迹 → 切换界面」或「设置 → 界面 → 界面主题与编排」打开同一工坊。直接返回不会应用更改。「应用《汐页》」和「恢复原首页」只改变当前资料库的显示方式。GitHub 与 AltStore 使用同一个 Beta 安装包：新资料库或从构建 38 升级、尚未留下界面目录的资料库默认打开内置《汐页》；稳定版不使用 Beta 默认值。主动选择的界面或「恢复原首页」在重启后仍保留。要选择其他资料库，请用[设置里的「切换资料库」](APP-GUIDE.md#界面和环境)。

在工坊复制官方《汐页》，或把下例保存为 UTF-8 JSON 后导入界面文本。复制只创建编辑候选，导入会写入用户列表。两者都不会直接替换首页。

```json
{
  "schemaVersion": 3,
  "id": "sample-home",
  "name": "Sample",
  "main": {
    "root": "home",
    "interfaces": [{
      "id": "home",
      "name": "Home",
      "nodes": [{"id": "welcome", "kind": "text", "text": "Hello"}]
    }]
  }
}
```

在[编辑器](../App/TideInterfaceStudioView.swift)改 `welcome` 的文字，查看预览、文本差异、语义差异和受影响界面。可视化编排也修改同一文本。故意写错入口 ID，应保留最近有效预览并阻止保存。修正后「存为草稿」，重开继续，确认差异后「保存并应用」。取消只放弃本次未保存输入。「恢复原首页」清除当前和前一应用指针，并记住当前资料库选的是原首页，仍可重新应用官方文本。构建 38 未单独记录此意图；如果旧界面目录存在但没有活动文本（包括空目录或只有草稿的目录），不能区分从未应用与已经恢复，保留原首页和现有文件。

## 读取、校验和转换

[协议定义](../Sources/NekularityKit/Interface/TideInterfaceText.swift) 中的 `TideInterfaceCodec.decode` 先限大小再校验，`encode` 输出键排序的紧凑文本。v2 旧结构解码时转为 v3，旧节点样式移到 `look`。第一代页面经 `TidePageCodec` 和 `migrate`，旧 `pages/` 仍可读。只读成功不能证明磁盘已重写。拒绝未来版本，迁移测试要再保存、再解码并比较语义。

| 字段 | 约束与扩展点 |
|---|---|
| `main` | `root` 指向已有界面。`interfaces`、`capabilities`、`scripts`、`manifests` 承载结构和行为，单个脚本的 `bridges` 不得重复同一桥名。ID 使用 ASCII 字母、数字、点、短横线或下划线，长度 1–64。文本上限 1 MiB，界面 1–128 个，节点总数最多 2048，节点深度 24，引用深度 16 |
| `nodes` | 界面 ID 不重复，节点 ID 在整份文本唯一，单个节点的 `scriptBridges` 不得重复同一桥名（`script.bridge.duplicate`）；不同脚本或不同节点仍可分别声明同名桥。`reference` 嵌套其他界面，引用图不能成环。`openInterface` 按目标跳转。类型和必填字段见 `TideNode.Kind` 与校验分支 |
| `data` 和 `params` | `data.limit` 一般为 0–100，搜索栏为 0–6，翻选、叠片和海报网格为 1–24。链接只接受 `source`、`filter`、`sort`、`field` 的受控枚举及 `limit` 的 1–100 字符串值。链接不能提高渲染上限 |
| `look` | `appearance`、`motion`、`presentation` 和按节点 ID 的覆盖只管显示，不能扩大数据或权限。`cardScript` 用 `TideStyleExpression` 受限表达式计算布局，保留原表达式 |
| `network` | 顶层声明指定唯一 ID、用途、`domain` 和以 `/` 开头的可选路径前缀；同一文本内拒绝忽略大小写重复的 `domain`，同一域名下的多条前缀写在同一项 `paths` 中。它与 `main` 的能力用途说明分别校验，不能据此取得凭据、文件、数据库或任意原生调用 |

新增节点要同步检查解码、校验、`TideInterfaceResolve.swift`、差异、可视化编辑和 `TidePageRenderer`，再验证大字号与减少动效。局部导出会追踪 `reference` 依赖。另查链接目标和样式是否完整，需完整往返时导出全文。`importInterfaces(_:into:)` 是 Kit 的合并操作，按界面 ID 替换或追加，整图校验后只写已有用户目标。

## 预览、生成和应用的区别

- **预览**使用 `interactive: false` 和 `TideRenderPolicy`。静态 `previewSample`、占位图和只读诊断可以显示。旋转、重绘和切换节点不得运行脚本、加载真实封面、发请求、写入或占用一次许可。
- **AI 生成预览**是单独发起的请求，依赖当前环境的[标准接口](KIT-EXTENSIONS.md)、模型和密钥。`StandardAI.reply` 会向所选端点发送协议说明、当前已应用文本（否则用官方文本）和描述。先检查文本本身是否含敏感信息。返回对象经协议校验并分配新 ID，仍需审阅与确认。提示词不能代替权限检查。
- **应用后**使用当前环境的作品快照和宿主动作。搜索、继续和收藏复用已有入口。继续来源和 `resume` 筛选排除已完成作品。追到最新不等于读完，历史和收藏仍可保留。旧视频的百分比可供显示，但不能代替有效的播放位置和时长来判断能否续播。`scriptValue` 可运行无桥脚本，`TideScriptSandbox` 为每次运行创建 JavaScriptCore 上下文，源码上限 32 KiB。渲染器设置 0.25 秒预算，循环插桩不能保证强制中断任意代码。当前桥没有处理器，调用会被拒绝。

## 正式页面与预览的数据边界

正式声明页没有接入播出日历。`upcoming` 是保留的协议名称，不读取当前库的 TMDB 缓存。无论是首页还是内部链接页，都不展示日历条目，也不把未接入显示成 0 条。预览仍使用样例；原生播出日历独立运行。这里的 `upcoming` 不是追更、发布时间或最后更新时间。

应用界面时检查该版本声明的能力。运行时对具体域名和脚本桥分别检查授权。应用一次、长期授权或撤权都不会让声明页接入日历；本次没有新增权限。

[本地目录](../Sources/NekularityKit/Interface/TidePageCatalog.swift)对来源与类型取交集、多个模块取并集，再排序、计数和截取。总数未知不代表缺少内容源，也不代表 0；只有数据完整且无匹配时才能确认 0。例如，空待看是已知空，待看解码失败时相关总数未知。作品每批最多 24 部；网格的「已显示」只数实际排入的卡片，跨列卡片会占用多个位置。记录每批最多 100 条。搜索栏默认显示 3 条、最多 6 条本地最近搜索，0 隐藏记录；这些不是搜索结果。

## 权限判定和撤销

[授权记录](../Sources/NekularityKit/Interface/TideCapability.swift) 以文本 ID、规范化全文摘要和能力 ID 为键。仅改样式也可能改变摘要。待决选择暂存在提示页，取消不提交，全部拒绝覆盖本批暂选，全部允许保留已选的一次许可。未满足的能力阻止新应用，已应用页可显示降级诊断。

一次许可只在内存有效。顶层与清单声明的一次许可在成功应用后消费。运行时权限须在首次异步等待前原子占用。Kit 的 `fetchNetwork(_:for:gate:)` 核域名、路径和授权，拒绝内嵌账号和重定向，执行后复核记录。两次并发竞争至多发出一次，失败不返还。App 渲染器未接入该方法，不能把允许提示当成已联网。

在「设置 → 界面 → 权限与记录」按记录 `revoke(_:)`，旧 `revoke(textID:capabilityID:)` 会跨内容版本撤销。`authorizations/records.json` 的版本化快照原子保存持久决定与事件，兼读旧数组和 `events.json`。写失败不新增允许，撤权失败在本次会话阻止相关操作，重开仍可能读到旧许可。检查 `hasPendingWrites`、`persistenceError`，调用 `retryPersistence()` 后重启核对。不可读时保留文件并关闭能力。

## 导入、草稿和中断恢复

[每环境的 Interface 目录](../Sources/NekularityKit/Interface/TideInterfaceStore.swift) 由 `TideInterfaceStore` 管理。单文本与 v1 界面包默认写 `texts/`，冲突分配新 ID，包先验证整批。现代界面文本和整个界面包的导入上限均为 1 MiB。文件大小元数据已表明超限时，工坊提示“未读取”。读取后按实际字节数发现超限时，提示“已读取但未导入”。这两条超限路径均保留当前首页、草稿和用户文本列表。

v1 清单包和第一代页面各限 256 KiB。工坊对超限清单按阶段提示“清单文件超过 256 KiB 上限，未读取”或“清单文件超过 256 KiB 上限，已读取但未导入”。直接调用 `TideManifestPackageCodec.decode` 仍会收到“清单文件超过 256 KB 限制”，字节上限相同。预览不写入草稿。确认导入清单只生成描述草稿，不安装源或插件，也不授权。

每环境有一个 `draft.json`。编辑器保留打开或上次保存返回的 `DraftRevision`，用 `saveDraft(_:expecting:)` 更新，用 `discardDraft(expecting:)` 丢弃，用 `commit(_:expectingDraft:)` 提交。无版本只能向空槽存草稿，独立应用不会消费已有草稿。过期、同 ID 重建或磁盘内容不符时重新打开。

发布先准备 `application-v1.undo`，再改用户文本、有效前版、`versions/`、`history/`、匹配草稿和 `active.json`，移除恢复记录才算提交。启动先核对并撤回未提交写入。冲突或损坏时 `recoveryRequired` 阻止继续写，保留原件和恢复记录，检查存储后重开。当前文件损坏时尝试 `active.previous.json`，再回原首页。首次成功启用 Beta 默认时会写盘：在当前资料库的 `Interface/` 内用恢复事务提交 `home-selection-v1`，提交前不显示默认界面。不写 `active.json`、版本或差异记录，不改草稿、导入文本或权限，也不自动授权。后续打开读取标记和包内通过校验的文本，不重写默认标记；仅存草稿或仅导入不应用也不会改动该标记。显式选择已应用的文本优先，稳定版忽略 Beta 默认标记；读写失败不以默认值掩盖恢复。旧构建能继续读取已提交的活动文本；如果存在未恢复的事务，先用支持该事务的构建完成恢复再回退。若已有 Beta 默认标记、却从未显式应用过界面，降回构建 38 后点「恢复原首页」不会改标记，也没有活动指针可删除；重新升级时无法检测到这次操作，仍会使用 Beta 默认。需要永久切回原首页时，请在支持记录选择的构建中操作。差异保留 7 天，版本单独保存。Kit 的 `rollback(to:)` 重新应用并复核授权。

验收用 `swift test --filter 'TideInterface|TideDraftRevision|TideAuthorizationIsolation'`（含 `rejectsDuplicateNetworkDomainsAndDuplicateBridges`）。逐步注入写入及恢复故障，保留 A 草稿并应用 B 后重启，撤销 B 时核对 A 的脚本次数和返回位置不变。界面测试见[复跑指南](TESTING.md)。
