# Nekularity

English | [简体中文](README.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/brand/nekularity-banner-dark.png">
  <img src="docs/assets/brand/nekularity-banner.png" alt="Nekularity" width="720">
</picture>

Nekularity is a SwiftUI client for iOS and iPadOS 26 or later. It reads comics and novels, plays video, and manages your library and downloads. [VeneraCat Core](https://github.com/laincat/VeneraCat-Core) runs source scripts and parses subscriptions.

## Quick start

Use a Mac with full Xcode. The app build workflow selects Xcode 27.3. Install Git, Go matching Core’s `go.mod` and [XcodeGen](https://github.com/yonaskolb/XcodeGen). Run these commands at the repository root.

```sh
sh scripts/fetch-core.sh
xcodegen generate
open Nekularity.xcodeproj
```

Run the `Nekularity` scheme on an iPhone or iPad simulator. Check the build under Settings → Diagnostics.

## Documentation

- [Tide design and simulator gallery](docs/design/README.en.md) · Neon V3 reference, 14 home layouts and iPhone and iPad captures
- [User guide](docs/APP-GUIDE.en.md) · [Interface Studio and permissions](docs/INTERFACE-PAGES.en.md)
- [Development guide](docs/DEVELOPMENT.en.md) · [Architecture and module boundaries](docs/ARCHITECTURE.en.md) · [API migration](docs/MIGRATION.en.md)
- [Tests and fixtures](docs/TESTING.en.md) · [Device acceptance](docs/DEVICE-ACCEPTANCE.en.md) · [Release and rollback](docs/RELEASE.en.md)

## Dependency maintenance

Dependabot checks Actions weekly, groups patch/minor into one PR, leaves a major version as a decision of its own, and **merges nothing by itself**; configuration is `.github/dependabot.yml`.

## Licence

LGPL-3.0-or-later with the App Store / DRM Exception; see [LICENSE](LICENSE). The GPL-3.0 text it incorporates is in [COPYING](COPYING).
