# 可自定义界面协议与界面工坊

[English](INTERFACE-PAGES.en.md) | 简体中文

## 范围

首页可以使用声明式协议描述的界面。官方《汐页》和用户界面是同一份数据格式，走同一个 SwiftUI 渲染器、同一份真实本地数据快照和同一套动效设置。协议只描述布局、数据来源和白名单动作，不执行脚本、不联网、不读取凭据或数据库，也不接受任意原生调用。

## 协议 v1

文档是 UTF-8 JSON，最大 256 KB。`schemaVersion` 必须为 `1`；未知版本、未知组件、未知动作、越界字段和非法颜色在导入、保存、应用和启动时都会被拒绝。`pages` 为 1–12 屏，每屏 1–64 个顶层组件，总节点最多 256 个，嵌套最多 8 层。

| 项目 | 白名单与限制 |
|---|---|
| 组件 | `header`、`flipDeck`、`stackDeck`、`posterGrid`、`quickActions`、`actionButton`、`text`、`spacer`、`divider`、`vstack`、`hstack` |
| 数据来源 | `all`、`continueReading`、`continueWatching`、`favorites`、`history`、`library`，只读现有书架、小说、视频历史与搜索/下载计数 |
| 模块 | `recommend`、`updated`、`following`、`favorite`、`history`、`resume`；多个模块取并集，已读完作品不进入“继续”来源 |
| 动作 | `openSelected`、`openSearch`、`openLibrary`、`openHistory`、`openStudio`、`goToPage`、`none` |
| 外观 | `accent` 必填，`background`、`surface` 可选，均为 `#RRGGBB` 或 `#RRGGBBAA`；`radius` 0–40；`dark` 可跟随系统或指定亮暗 |
| 动效 | `enabled` 与五个开关 `press`、`ribbon`、`split`、`morph`、`mist`；`pressDuration`、`pageDuration` 各 0.05–0.8 秒 |
| 六字段卡片 | `columns` 1–4、`span` 1–列数、`ratio` 0.6–2.6、`text` 0–2、`radius` 0–26、`gap` 4–20 |

官方《汐页》定义在 Kit 的 `TidePageCodec.official()` 中：第一屏是翻选海报 `flipDeck` 与快捷入口，第二屏是立体叠片 `stackDeck`，第三屏是海报网格 `posterGrid`。它不依赖网络或内置模拟数据，空状态会引导去搜索或连接内容源。

## 保存、恢复与隔离

界面文件保存在当前环境目录下的 `Interface/`：`pages/<id>.json` 是用户界面，`active.json` 是当前应用的快照，`active.previous.json` 是上一份有效快照。写入前先校验，写入采用原子替换；导入 id 冲突时生成新的用户 id，不覆盖官方页或已有界面。`active.json` 损坏时启动回退到上一份有效快照并显示提示；两份都损坏时回到原首页且保留已安装文件。`resetToOfficial()` 一键恢复官方《汐页》，`restoreLegacyHome()` 回到原来的模块看板且不删除用户文件。

新环境默认没有应用任何界面，已发布的原首页保持不变。环境切换会重建界面存储，因此用户界面不会跨环境共享；原有 `HomeLayout` 和主题文件保持不变。

## 入口与体验

入口在“设置 → 界面 → 界面主题与编排”：可应用官方《汐页》、把官方页复制为可编辑用户页、导入或导出 JSON、打开/删除用户页、一键恢复。编辑器里“编排”和“源码”编辑同一份文档，顶部预览随改动更新；源码无效时保留上次有效预览并阻止应用。应用后首页右上角仍有“编辑界面”按钮，可回到工坊或恢复原首页。

五种液态动效分别是：按压按钮的柔化拉伸与拖出取消、翻页丝带指示、分叉箭头、预览面板形变、翻屏雾化。系统“减少动态效果”开启时全部关闭，只保留状态变化；翻选海报与立体叠片支持横拖跟手、松开未过阈值即取消。

## 验证与边界

Windows 上运行文档检查和 Swift 语法解析；Kit 单元测试、App 构建与模拟器运行以 macOS 结果为准。当前阶段只覆盖首页渲染、编排、导入导出、保存恢复和真实本地数据；搜索、收藏切换、续读播放器联动、详情/阅读器/播放器展示层和脚本化六字段样式留待后续阶段。协议未执行任何第三方脚本，不包含原生调用、网络或凭据能力。
