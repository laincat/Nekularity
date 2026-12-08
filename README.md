# Nekularity

[English](README.en.md) | 简体中文

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/brand/nekularity-banner-dark.png">
  <img src="docs/assets/brand/nekularity-banner.png" alt="Nekularity" width="720">
</picture>

iOS/iPadOS 漫画客户端(视频为后续阶段),界面使用 SwiftUI,许可证为 LGPL-3.0-or-later(附 App Store / DRM 例外,与播放引擎一致)。业务逻辑来自 [VeneraCat Core](https://github.com/laincat/VeneraCat-Core),兼容 Venera 的漫画源脚本和订阅索引。

## 快速开始

在 macOS 安装 Xcode、Go 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)，然后在仓库根目录运行

```sh
scripts/fetch-core.sh
xcodegen generate
open Nekularity.xcodeproj
```

## 文档

- [应用与供应商](docs/APP-GUIDE.md)
- [开发指南](docs/DEVELOPMENT.md)
- [真机验收清单](docs/DEVICE-ACCEPTANCE.md)
- [外部条件交接](docs/HANDOFF.md)
- [验证状态](docs/STATUS.md)

## 依赖维护

Dependabot 每周检查 Actions,patch/minor 合成一个 PR、major 单独看,**不自动合并**,配置见 `.github/dependabot.yml`。

## 许可证

LGPL-3.0-or-later,附 App Store / DRM 例外,见 [LICENSE](LICENSE);LGPL 引用的 GPL-3.0 全文见 [COPYING](COPYING)。
