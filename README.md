# Nekularity

[English](README.en.md) | 简体中文

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/brand/nekularity-banner-dark.png">
  <img src="docs/assets/brand/nekularity-banner.png" alt="Nekularity" width="720">
</picture>

Nekularity 是面向 iOS 和 iPadOS 26 及以上的 SwiftUI 客户端，可阅读漫画和小说、播放视频、管理书架与下载。源脚本和订阅解析由 [VeneraCat Core](https://github.com/laincat/VeneraCat-Core) 提供。

## 快速开始

使用配有完整 Xcode 的 Mac。App 构建工作流使用 Xcode 27.2。准备 Git、符合 Core `go.mod` 的 Go 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)，在仓库根目录运行

```sh
sh scripts/fetch-core.sh
xcodegen generate
open Nekularity.xcodeproj
```

选择 `Nekularity` 方案和 iPhone 或 iPad 模拟器，运行后在「设置 → 自检」核对构建。

## 文档

- [汐页设计与实测](docs/design/README.md) · Neon V3 原稿、14 种首页版式与双端模拟器截图
- [使用指南](docs/APP-GUIDE.md) · [界面工坊与权限](docs/INTERFACE-PAGES.md)
- [开发入口](docs/DEVELOPMENT.md) · [架构与模块边界](docs/ARCHITECTURE.md) · [接口迁移](docs/MIGRATION.md)
- [测试与夹具](docs/TESTING.md) · [真机验收](docs/DEVICE-ACCEPTANCE.md) · [发布与回退](docs/RELEASE.md)

## 依赖维护

Dependabot 每周检查 Actions,patch/minor 合成一个 PR、major 单独看,**不自动合并**,配置见 `.github/dependabot.yml`。

## 许可证

LGPL-3.0-or-later,附 App Store / DRM 例外,见 [LICENSE](LICENSE);LGPL 引用的 GPL-3.0 全文见 [COPYING](COPYING)。
