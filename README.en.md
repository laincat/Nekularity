# Nekularity

English | [简体中文](README.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/brand/nekularity-banner-dark.png">
  <img src="docs/assets/brand/nekularity-banner.png" alt="Nekularity" width="720">
</picture>

A comic client for iOS/iPadOS with a SwiftUI interface (video comes later), licensed LGPL-3.0-or-later with the App Store / DRM Exception, matching the playback engine. Its logic comes from [VeneraCat Core](https://github.com/laincat/VeneraCat-Core), which is compatible with Venera comic-source scripts and their indexes.

## Quick start

On macOS, install Xcode, Go and [XcodeGen](https://github.com/yonaskolb/XcodeGen). From the repository root, run

```sh
scripts/fetch-core.sh
xcodegen generate
open Nekularity.xcodeproj
```

## Documentation

- [App and providers](docs/APP-GUIDE.en.md)
- [Development guide](docs/DEVELOPMENT.en.md)
- [Device acceptance checklist](docs/DEVICE-ACCEPTANCE.en.md)
- [External-condition handoff](docs/HANDOFF.en.md)
- [Verification status](docs/STATUS.en.md)

## Licence

LGPL-3.0-or-later with the App Store / DRM Exception; see [LICENSE](LICENSE). The GPL-3.0 text it incorporates is in [COPYING](COPYING).
