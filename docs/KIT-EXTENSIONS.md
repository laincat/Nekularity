# 源、服务与 AI 扩展契约

[English](KIT-EXTENSIONS.en.md) | 简体中文 · [开发指南](DEVELOPMENT.md)

## 选择入口

内容源使用 `SourceLibrary` 和 `CoreClient` 的安装、恢复、请求与解析通道。[SourceAPI.level](../Sources/NekularityKit/Core/SourceAPI.swift) 当前为 `1.17.0`，供 `minAppVersion` 和 `getAppVersion()` 使用。不要填入 App 营销版本。安装兼容性还要用实际方法、稳定章节 ID、阅读顺序和空章节测试。更新索引、脚本和摘要要经过正式安装，不能直接改源记录。

新增共享协议先改 Core，再更新 Kit 适配、契约测试和 App 调用。检查生成头和 Swift 导入形状。返回 `NSString*` 的桥可能保留 `error:`，`BOOL` 加错误参数可导入为 `throws` 且返回 `Void`，例如 `try magpie.loadPackage(json)`。选择器 `cancelSignIn:error:` 在 Swift 中为 `cancelSign(in:)`。

## 服务包和内置调用

1. `ServicesView` 交给 [ServiceStore](../Sources/NekularityKit/Service/ServiceStore.swift) 安装，Core 管包数据。`describe` 默认不授予权限。手动调用由 `ServiceRunSheet` 校验 JSON，空输入归一为 `null`，按这次确认的权限运行 `handle(method, payloadText)`。
2. 内置功能通过 `makeBridge()` 选择当前目录、包 ID 和归档摘要匹配的已授权包。默认查找会跳过未授权版本，允许已有原生适配器使用自己的凭据。包被选中后，权限不足、凭据缺失、执行失败或响应无效必须报错。替换摘要后须重新授权。
3. [ServicePackageBridge.invokeIfInstalled](../Sources/NekularityKit/Service/ServiceBridge.swift) 取授权与声明交集，结构化调用需要 `network`，取账号值再需 `secrets`。仅借用指定 `secretKeys` 与 `oneOfSecretKeys` 中首个可用项。账号由当前环境的 `ServiceAccounts` 管理。禁止在 payload、错误或日志中传递密钥。
4. 返回外壳 `{ok, service, method, data}` 时核对服务和方法后解码 `data`。兼容直接结果。区分外层 `nil`、成功的 JSON `null` 和 `UNSUPPORTED_METHOD`，拒绝回显已传凭据的结果。

| 适配器 | 调用形状和凭据 | 接入边界 |
|---|---|---|
| `service.bangumi` | `account.me`、`metadata.search`、`metadata.detail`、`collection.get`、`collection.update`、`episode.update`。账号写读用 `access_token` | 条目用 `subjectId`，剧集更新带 `episodeIds` 与 `type`。每日放送走原生客户端 |
| `service.tmdb` | `metadata.search`、`metadata.detail`、`artwork.list` 带 `mediaType` 值 `tv` 和 `language`，凭据为 `api_read_token` 或 `api_key` | 搜索用 `query`，详情和图片用 `id`。缺少下集日期时不能推断已安排提醒 |
| `service.trakt` | `metadata.search` 用 `client_id`，账号、片单、历史及 `scrobble` 另需 `access_token` | `TraktService` 仅在 Kit 提供。写入、暂停等取决于包，回退须调用方提供 `TraktProvider` |

## Bangumi 与提醒

[BangumiStore](../Sources/NekularityKit/Bangumi/BangumiStore.swift) 验证个人令牌后才写入选定账号。服务包和原生钥匙串分开，退出尝试清除两路。刷新跨等待核对账号代次、凭据和请求。切筛选或退出后旧成功、错误与忙状态均不得覆盖新请求。

[原生客户端](../Sources/NekularityKit/Bangumi/BangumiClient.swift) 用 `/v0/me` 验证，`/calendar` 可匿名访问。Store 搜索默认动画，未连接且无可选服务包时返回空。原生 v0 搜索为空时可回退旧搜索。日期兼容 `date` 与 `air_date`。话数按 `total` 翻页，最多 2000。收藏列表默认一次 50 条。列表鉴权失败与已带令牌查询单条的 404 分开处理。标记看过的 202 表示已排队，须刷新确认。

`AiringPlan` 合并番剧和剧集日期。计划数量、系统接受的请求与设备实际送达分别取证，检查切换环境后旧通知是否残留。

## 标准 AI、供应商包与小说改编

- [标准接口](../Sources/NekularityKit/AI/StandardAI.swift) 提供 OpenAI Chat、OpenAI Responses 和 Anthropic Messages。标准页与工坊共享[环境配置与密钥作用域](MIGRATION.md)。模型列表用 `models`，标准页用 `replyStreaming` 增量展示，工坊用 `reply`。`StandardConversation` 管本轮消息。完成时避免重复追加，取消后检查迟到增量、错误与结束回调。
- [MagpieAccounts](../Sources/NekularityKit/Magpie/MagpieAccounts.swift) 以供应商为单位持有包和运行器。目录或归档进入 `CoreMagpie` 校验通道。`MagpieRunner` 经宿主传输执行登录、刷新、目录、用量和对话。凭据原文进环境钥匙串，选项独立保存。登录轮询和事件流要有终态，缺用量不能显示为零，已输出文本后不要自动重发。
- `NovelAdaptContext` 独立注入设置、`.adapt` 密钥和项目存储。检查预算、引用、取消和断点恢复，禁止借用标准 AI 或 Magpie 的凭据。

## Kit 阅读模块

[VCModuleDocument.parse](../Sources/NekularityKit/Module/VCModule.swift) 接受如下 UTF-8 草案。App 尚无该模块管理入口。

```ini
#!name=Paged
#!version=1
#!format=veneracat-module/1-draft
#!requires=settings-module.v1
[Reader]
layout=paged
page-gap=8
right-to-left=false
```

`name`、`version`、`format` 必填，另可写 `id`、`desc`、`requires`。`layout` 接受 `vertical` 或 `paged`，`page-gap` 为 0–128，`keep-screen-on`、`right-to-left` 和 `auto-next` 接受 `true` 或 `false`。至少一个设置，未知和重复键拒绝。`VCModuleStore.install` 由宿主传稳定 ID，新装默认停用，同 ID 更新保序和开关。`effectiveSettings(over:)` 按安装顺序逐键覆盖，禁用后重算。

运行 `swift test --filter 'Service|Bangumi|Metadata|Magpie|StandardAI|VCModule'`，再按[测试指南](TESTING.md)验证真实桥与回环传输。
