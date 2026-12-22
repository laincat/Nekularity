# Architecture, interfaces and state ownership

English | [简体中文](ARCHITECTURE.md) · [Development guide](DEVELOPMENT.en.md)

## From launch to a decoded page

In [App/NekularityApp.swift](../App/NekularityApp.swift), `AppModel.start` opens the profile list. `build` uses a target directory and Keychain service to assemble a profile, create Core off the main thread and restore sources. `AppModel` publishes the current environment. `RootView` owns each window’s navigation. Follow a reading request through these calls.

1. `SearchView` submits a query and source scope. The screen model holds the generation, results and cursor. `ComicDetailView` looks up chapters by source and work ID. `ReaderView` selects the chapter and page.
2. [CoreClient](../Sources/NekularityKit/Core/CoreClient.swift) runs gomobile calls on a background queue and associates cancellable calls with Swift tasks through call IDs. Core runs scripts, builds requests and parses responses. Views consume Kit interfaces. Keep `Mobile*` in adapters and use `OrderedJSONDecoder` or `JSONValue.parse` to preserve key order and number spelling.
3. [CoreHost](../Sources/NekularityKit/Core/CoreHost.swift) receives Core callbacks and delegates HTTP to `URLSessionTransport`, source values to `SourceStore` and prompts to `SourceUI`. `CoreStreamHost` owns chunks, buffering and closure per stream. A blocking bridge can wait for a main-thread UI answer. Keep synchronous entry off the main thread.
4. `ImageLoader.forDownloads` connects `DownloadStore` to [ImageLoader](../Sources/NekularityKit/Library/ImageLoader.swift). For non-thumbnail requests the loader checks the archive index, reads the current file and computes its digest off the main actor before consulting decoded pixels. The cache key includes archive path and content digest. In-flight requests also distinguish network permission. Archived bytes have already passed through `onResponse`, so reads skip that transformation.
5. [ReaderPageState](../Sources/NekularityKit/Reader/ReaderPageState.swift) distinguishes requests by the chapter-specific image key, pixel width and retry attempt. Each `begin(_:)` issues a new identifier. Only the current, uncancelled request can publish a result. `close()` clears state on disappearance. `ShelfStore` saves the reading position separately.

## Build boundaries and dependencies

[SwiftPM](../Package.swift) uses Swift 6. `NekularityKit` depends on the local `VeneraCatCore` binary and `NekularityKitTests` depends on Kit. macOS supports host tests. There is no desktop app target. [XcodeGen](../project.yml) generates `Nekularity` for both iPhone and iPad, the embedded `TideWidgets` and `NekularityUITests` with complete concurrency checking. The extension compiles `TideSnapshot.swift` and `TideWidgets.swift` directly without linking all of Kit.

The [build script](../scripts/fetch-core.sh) follows Core `main` by default. The app tracks AetherEngine `main` in the project spec and SwiftPM resolves a revision. [Dependabot](../.github/dependabot.yml) manages Actions. Record the client, Core, engine and toolchain together. `CoreService` and `CoreMagpie` wrap separate bridges. Media servers, Bangumi and TMDB also have native protocol paths. Implement new shared rules in Core first.

## Feature interface index

Directories below are relative to [Sources/NekularityKit](../Sources/NekularityKit/). Views live in [App](../App/). Pass minimal values, read-only snapshots or commands. Each writer owns its own domain.

| Entry and module | Input → result | State and effects |
|---|---|---|
| `SourcesView` · `Library/` `Storage/` | Feeds, scripts, choices → plugin records and install errors | `SourceLibrary` serializes mutations and publishes the list. `SourceStore` separates records, settings and private values. Verify the original survives failed replacement |
| `DiscoverView` · `Home/` `Search/` | Block order, filters, query or link → board, results or destination | `HomeLayout` manages only the [original home layout](MIGRATION.en.md#original-home-layout) and reuses existing catalog results. `SearchHistoryStore` owns profile history. Drafts and link resolution must not trigger a broadcast search |
| `ReaderView` · `Reader/` `Shelf/` | Chapter ID, direction, position → displayed page, resume, calendar | The view owns scrolling. `ShelfStore` batches writes and calls `flush()`. Confirm local and remote favorites independently |
| `DownloadsView` · `Download/` `Local/` | Page requests or local archive → verified chapter or local book | `DownloadStore` owns each attempt’s task and staging directory. A failed replacement keeps the previous copy. See [archive reads and cancellation](MIGRATION.en.md#archive-reads-and-cancellation). `LocalComicStore` owns imports and local position |
| `NovelView` · `Novel/` | Source, chapter, paragraph → catalog, text and resume | `NovelCatalogCoordinator` and `NovelReaderCoordinator` own requests. `NovelShelfStore` owns progress. `NovelAdaptCoordinator` schedules adaptation and `NovelAdaptStore` writes assets and checkpoints with separate credentials |
| `TideCollection` · `Profile/` `Shelf/` | Selection, removal, undo → per-domain results | Comics and novels use their own shelves. `ProfileStore.commitWatchlist` writes video watchlist data before updating its mirror. Retry only failed items |
| `VideoView` `MediaHubView` · `Video/` `Media/` | Line and episode, local file or server item → `VideoPlay` and start | `VideoPlayerModel` owns AetherEngine. `VideoLibraryStore` owns local files and positions. `MediaServerStore` binds the account at playback start and reports in callback order. Callers check [playback identity](MIGRATION.en.md#media-identity-and-authentication) before recording history |
| `BackupView` · `Backup/` | `.venera`, known sources, selection → Core plan and item results | `BackupImporter` coordinates installation and merging. Stores write their own data. Core owns archive and database formats |
| `ServicesView` · `Service/` `Metadata/` `Bangumi/` | Method, account, series → typed result and airing plan | `ServiceStore` manages package calls and access. `MetadataStore` owns caches, `BangumiStore` owns account and collections, and `AiringReminders` schedules notifications only in response to [explicit reminder actions](MIGRATION.en.md#airing-reminders) |
| `StandardAIView` · `AI/` `Magpie/` `Module/` | Configuration and messages → models and replies. Reader module text → effective settings | `StandardAIProfile` and `MagpieAccounts` are separate. `VCModuleStore` is a Kit API. See [extension contracts](KIT-EXTENSIONS.en.md) |
| `TideInterfaceStudioView` · `Interface/` `Theme/` | Text and actions → preview, diff or applied version | The editor owns temporary input, `TideInterfaceStore` owns versions, `TideAuthorizationStore` owns grants and `ThemeStore` owns app appearance. See [Studio](INTERFACE-PAGES.en.md) |
| `TideWidgetBridge` · `Widgets/` | Progress, count, time and random token → snapshot, activity and shortcut | The app writes shared files and grants. The extension only reads. Resolve shortcuts in the current profile. See the [device checklist](DEVICE-ACCEPTANCE.en.md) |

## Profile switch commit point

Profile directories and Keychain services isolate data and credentials. Home display mode, column visibility, order and width affect layout only. Hiding a column preserves records, installed sources and plugins, their enabled states, and update and notification settings.

`ProfileStore` owns `profiles.json`, credential ownership and `Profiles/<id>/` resolution. `AppModel.switchProfile` first calls `ServiceStore.prepareForSwitch(valid:waiting:)`. If a package installation or removal is in progress, it waits for that write, related cleanup and the list refresh, then rechecks the original and target profiles. With no write in progress, it proceeds as soon as validation succeeds. Cancelling the wait cancels only the switch. The package operation continues. If the operation fails, the app explains why. In either case the original profile stays active with Magpie, source prompts, standard AI and widget publication uninterrupted. See [migration for service package callers](MIGRATION.en.md#service-package-callers).

Once ready, `prepareForSwitch` calls `suspendForSwitch()` before returning to stop the old service from accepting new operations and invalidate stale results. The app then calls `env.magpie.retire()` to revoke the old instance’s write access, suspends source prompts, retires the standard AI instance and enters `.starting`. `await env.magpie.finishWrites()` waits only for persistent writes already underway at retirement. Cancel switch is unavailable during this step.

Once those writes finish, the app suspends widget publication. `prepareSwitch` flushes the old shelf, novels and adaptation, builds with the candidate directory and service, checks cancellation and identity, flushes again and saves the selection. Candidate layouts are read-only. After initial assembly or a successful switch, the app calls `ready.home.activate()` to enable layout writes, then `bindReminderActions` to bind the next manual action. Startup and switching do not check notification permission, enumerate requests, reschedule or cancel notifications. Only a successful switch retires old download and adaptation writers and publishes the new environment.

If suspending widget publication or `prepareSwitch` fails, the app rolls back widget publication, resumes service and prompt intake in the original profile and creates fresh `MagpieAccounts` and `StandardAIProfile` instances for that profile. Retired instances cannot write again and old requests remain invalid. `ProfileStore.activate(_:)` updates profile selection and the watchlist snapshot without activating layout writes. Kit’s `ProfileEnvironment` reads the active profile, which still identifies the old one during candidate construction. Test production assembly, switch failure and A → B → A. Check identity on success, failure, progress and cleanup. The main actor allows replacement across suspension.

## Source partitions and networking

`Platform/CookieJars` uses Core partitions and generations. Comics and novels use `comic:<key>`, videos use `video:<key>`. Use `restore(source:cookies:)` for general restore and `restoreForBackup` for backup receipts. Assert presence in the right partition and absence under the bare key and other sources. Test late responses after disable, deletion or reinstall. Verification and sign-in use nonpersistent web views and return answers only to the target partition. `PromptCenter` uses `SourcePromptQueue` for queuing, cancellation and single completion.

[ATS](../App/Info.plist) disables arbitrary loads, permits local networking and lists `lrr.tvc-16.science` and subdomains as an exception. Where applied, [CleartextPolicy](../Sources/NekularityKit/Platform/CleartextPolicy.swift) also checks locality and restricts the public HTTP exception to content partitions and the exact listed host. Theme downloads require HTTPS throughout. Review redirects and credentials separately in native media, the player and the interface gate. One path cannot establish another’s safety.
