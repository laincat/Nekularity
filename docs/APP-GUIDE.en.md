# App and providers

English | [简体中文](APP-GUIDE.md)

## Status

The main path is **add a comic source → search or browse → open a comic → read it → keep it on the shelf**. There is also a separate "AI providers" tab that runs Magpie provider plugin packages: installing (a folder or a `.zip`/`.tar.gz`), sign-in, usage, model lists, chat, check-in and the plugin's own switches. The two are unrelated — different packages, accounts and cookies, and AI credentials go to the Keychain only.

The latest run on macOS 27 / Xcode 27 / Swift 6.4: `swift test` passes **407 tests / 76 suites** (commit `9f15203`), Kit and App Swift 6 type checks and the iOS module pass, and the Core pin is `214e7782`. CI archives with `xcodebuild` and produces an unsigned IPA, and 0.2.9 (build 11) is published and verified; the simulator UI suite passes 26/26 at `5f15769`. What is **not** verified: signed installation, on-device behaviour, background and picture-in-picture, and real accounts. See [docs/STATUS.en.md](STATUS.en.md); the parts that need your device or account are listed in [docs/HANDOFF.en.md](HANDOFF.en.md). Every change still goes through `scripts/check-swift.sh`, which parses all Swift files.

Using it: on the "AI providers" tab tap "Install package" and pick either an extracted folder or the `.zip`/`.tar.gz` you downloaded. The plugin declares how it signs in — a device code means opening the page it names and typing the code, an API key means filling in a form in the app (password fields are not shown in clear). After signing in you can read usage, fetch the model list, and pick a model on the chat screen. The stop button cancels the **request inside Core**, not just the view.

**Which AI provider packages install, up front:** of the community repository's 36 packages, the ones that actually run today are the original Copilot and `cloudflare-workers-ai`; most of the rest need Node built-ins and are refused with the reason named.

## Installing a provider package

The app ships no provider package. To try one, make your own: Core's `magpieplugin/testdata/openai-compatible/` and `anthropic-compatible/` are two packages that **run** (fetch only, no Node), and zipping either one is enough to install it from the AI providers screen. The contract and how to check your own are in Core's [docs/PROVIDER-TEMPLATE.en.md](https://github.com/laincat/VeneraCat-Core/blob/main/docs/PROVIDER-TEMPLATE.en.md). A package that is refused says why: TypeScript sources and packages needing Node built-ins get a sentence that tells you what to do, with Core's own text beside it; anything unrecognised is shown exactly as Core wrote it rather than guessed at.

## Network policy (for App Store review)

`App/Info.plist` sets `NSAllowsArbitraryLoads = true`. The reason is not convenience: comic sources are installed by the user, so their host names cannot be known, and a per-host exception list cannot be written; refusing plain http would make some working sources unusable. The four real sources checked use https only, so what this allows is **a future http source**, not a present failure. `ITSAppUsesNonExemptEncryption = false` sits in the same file — the app uses only the system's own transport encryption.
