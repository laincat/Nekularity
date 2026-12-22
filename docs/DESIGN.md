# 汐页设计依据与复核入口

[English](DESIGN.en.md) | 简体中文 · [开发指南](DEVELOPMENT.md)

## 如何对照旧稿

先核对[模块与接口](ARCHITECTURE.md)，再单独审阅布局和材质。原 `DESIGN` 的信息层级、导航和书架意图见下表。原 `LIQUID-GLASS` 的材质限制、无障碍目标和参考出处见下一节。旧图用于对照，当前行为以正式目标与同一构建的交互为准。

| 旧稿意图 | 当前复核入口 | 应保持的行为 |
|---|---|---|
| 精选、搜索、书架、足迹、设置 | [RootView](../App/RootView.swift) 与 [TideLayout](../Sources/NekularityKit/TideLayout.swift) | 按可用窗口和字号切换底栏与侧栏。侧栏要求宽至少 620 pt、高至少 500 pt，辅助字号要求高至少 640 pt。短横屏保留系统导航，兼顾安全区和窗口按钮 |
| 大画幅封面、衬线标题、继续上次、精选和书架 | [DiscoverView](../App/DiscoverView.swift)、[应用首页](../App/TidePageAppliedHome.swift) | 原首页的模块排序与可应用文本分开。空态可连接来源，标题在复杂图片上仍可辨认。搜索返回保留词与结果，阅读和播放时让出内容空间 |
| 可收放书架、统计、批量撤销 | [TideCollection](../App/TideCollection.swift)、[LibraryView](../App/LibraryView.swift) | 手柄与点按均可操作。阅读用珊瑚色，观看用青色，配文字和百分比。圆环和横条可切换。移出收藏保留历史，撤销不吞并新加入的项目 |
| 翻选海报、叠片、按压、箭头和面板反馈 | [TidePageRenderer](../App/TidePageRenderer.swift)、[TidePageEffects](../App/TidePageEffects.swift) | 未过阈值松手取消。减动时仍能切换与返回，状态变化可读。预览和已应用页面遵循[不同的数据与权限规则](INTERFACE-PAGES.md) |

## Liquid Glass 与可读性

iOS 优先，桌面保留共同体验方向。旧稿的「iOS 27 级别」是质感参考，部署下限仍为 26。先在现有表面比较材质，固定布局、间距、圆角、字体、图标身份与文案。更换播放器控制条、新控件或整体布局需另行评审。

- [DesignSystem](../App/DesignSystem.swift) 的 `Pill` 和[播放器控制](../App/VideoPlayerView.swift) 可对照原生 `glassEffect`。系统导航不叠加第二层。海报角标、验证提示和加载层优先可读，不给小面积或运动表面追加折射与色散。漫画页和视频正文保留原始画面。
- `GlassCard` 使用稳定的内容底色。表单、错误、长文本和源码保留对比、焦点与语义色。主题外观、布局预设和业务数据分离。[Theme](../Sources/NekularityKit/Theme/Theme.swift) 的现有颜色、圆角和明暗字段须向后兼容。旧稿的明暗独立染色、清晰度、图像采样与光学参数是待审方案，不作为已支持字段。
- 检查明暗、复杂图片、减少透明度、增强对比度、减弱动态效果。按最终合成结果评估，普通文字目标至少 4.5∶1，大字和必要控件至少 3∶1。背景影响可读性时优先提高底色不透明度。不逐帧在主线程采样视频。动态图标对应播放、收藏或真实加载，保留可访问名称。另测滚动、视频帧率与能耗。

参考 [Kubai087 的材质思路](https://x.com/Kubai087)、[Apple 自定义视图指南](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views) 和桌面 [MyGo Glass](https://github.com/egoist/mygo/tree/v0.7.3/plugins/glass)。桌面窗口背景、场景材质和 WebView 是不同合成层。Web 先评估 CSS，在真实画面验证前不把 SVG 镜片、RGB 色散或 CSS 模糊值映射成 SwiftUI 参数。

## 同场景复核

按[测试指南](TESTING.md)跑 `tide-visual`，比较同一数据、窗口、字号和方向下的首页、书架、统计及收放。`TEST_RUNNER_NK_VISUAL_SINGLE_BOOK=1` 选择单本。方向用 `TEST_RUNNER_NK_VISUAL_ORIENTATION` 的 `portrait`、`landscape` 或 `current`。记录旋转前后的选中项、搜索结果、阅读位置和播放时钟。

完整场景目录见 [ScreenCatalog](../scripts/ScreenCatalog.swift)。完整截图按 [app-build 的截图步骤](../.github/workflows/app-build.yml) 在独立工作区用 `legacy-capture-project.py` 生成临时 `Capture/` 入口与专用规格，运行 `check-capture-project.py` 核对 Sources，再构建并运行 `legacy-baseline`。导出附件后只清理该次生成的 `Capture/` 和 `capture.yml`，重新 `xcodegen generate`。不要把截图入口打入发布包。
