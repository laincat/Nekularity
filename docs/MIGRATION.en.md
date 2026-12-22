# Public API and storage migration

English | [简体中文](MIGRATION.md) · [Development guide](DEVELOPMENT.en.md)

When upgrading Kit, search for the old calls below. Use separate copies to test old data, writes, relaunch and downgrade. Collect release evidence from the [same build](RELEASE.en.md).

## Media identity and authentication

| Previous usage | Current call | Caller obligations |
|---|---|---|
| Removed `MediaServerClient.imageURL(base:id:token:)` | `MediaServerStore.artwork(serverID:itemID:client:)` asynchronously returns `Data`. Views use `MediaServerArtwork(serverID:itemID:)` | The client produces a relative `MediaItem.poster` or `nil`. Scope images by profile instance, server session and item. Never assemble credential-bearing URLs |
| Removed `playURL(server:token:item:)` | `MediaServerStore.openPlayback(server:itemID:client:)` returns `Playback` via `MediaServerClient.play(server:token:itemID:)` | Keep the handle and pass the entire `playback.play` value to the player, including `X-Emby-Authorization` in `requestHeaders`. Omit this header for local files |
| Looking up, deleting or resuming server history by name | `ShelfStore.entry(serverID:id:)`, `forgetHistory(serverID:id:)`, `playbackStart(serverID:videoID:)` | Save `serverID`. Treat `ShelfHistory.key` as opaque. Ordinary source and work lookups exclude server rows |

The [media client](../Sources/NekularityKit/Media/MediaServer.swift) accepts an HTTP(S) root with a host and optional proxy path. A missing scheme defaults to HTTP. User information, query and fragment are rejected. Prefer explicit HTTPS. Only Jellyfin and Emby use this API. The native client follows redirects only for the same scheme, host and port without user information. `InsecureIfLocalDelegate` makes a server trust exception for local hosts. Verify the destination on a trusted network. Discard artwork and connection results from removed sessions or replaced credentials. Revalidate after 401/403 and separately check player header handling on redirects.

The [shelf](../Sources/NekularityKit/Shelf/ShelfStore.swift) retains existing JSON fields. Server entries deduplicate by `serverID` and item ID. Never infer missing IDs from matching names. On a readable shelf, unsafe server and recognizable legacy artwork references are removed. Unknown artwork may become a placeholder. On failure check `hasPendingWrites`, restore storage access, retry `flush()` and cold-start. Check old backups, rescue copies and unreadable files separately. Overwritten history cannot be reconstructed by inference.

Test two servers with identical names and item IDs, rename, removal, a matching ordinary source and relaunch. Verify that a dummy token occurs only in permitted headers. Run `swift test --filter 'ShelfServerHistory|MediaArtworkPrivacy|MediaSession|MediaServer'`. Roll back consumers first. If the player cannot forward headers safely, disable affected remote paths and retain local playback and cleanup.

The server paths in the [server browser](../App/MediaServersView.swift), [media hub](../App/MediaHubView.swift) and [Continue Watching](../App/RexContinueWatching.swift) bind the server, account, token and item at playback start. In the player callback check the handle with `isCurrentPlayback(_:)`, record local history and call `reportProgress(_:seconds:)` directly to enqueue the update. Avoid separate tasks that could reorder submissions. Never fetch a new token for an old callback.

Within one [MediaServerStore](../Sources/NekularityKit/Media/MediaServerStore.swift), reports serialize by server ID, kind, base URL, user ID and item ID. Callback order allows seeking backwards and replaying from zero. A failed report does not block its successor. Reopening the same item invalidates its old handle. New reports still wait for an already sent request to finish. The returned task reports `.sent`, `.failed` or `.discarded` locally. Discarding a late result cannot retract a sent request. Kit provides `retireProgressReports()` and `finishProgressReports()`. Profile switching in this version does not call them. Verify ordering across instances and actual server progress separately.

## Archive reads and cancellation

For a readable [archived page](../Sources/NekularityKit/Download/DownloadStore.swift), a digest mismatch or missing entry in a digest array causes a corruption error before cache lookup. Download again. Only an absent digest array denotes a legacy archive. Distinguish cached images by current bytes and check decodability. Missing or unreadable files count as misses. Normal reader requests may fetch over the network. Offline requests fail without a usable cache entry or copy. `bytes(for:)` maps read errors to `nil`, so its result alone cannot distinguish absence from corruption.

Removing a chapter, clearing downloads and calling `DownloadStore.retire()` invalidate affected attempts, cancel in-flight image fetches and try to remove each attempt’s unpublished directory. Late results cannot replace a newer download. Cancelling one chapter leaves other jobs alone. Retirement clears the queue and retains completed chapters and saved failures. A failed manifest deletion keeps the original files. Check the error before retrying.

## Profiles, standard AI and pending requests

- `ProfileStore` checks the list, credential ownership and migration records. Reordering and renaming must preserve identity. Recreating a deleted profile, replaying a list or losing ownership evidence must not expose old credentials. Sign-in may be required. On `recoveryRequired`, keep originals and reopen with consistent list and ownership records. Never delete one record to force adoption.
- `StandardAIKeyStore(service:)` and `StandardAISettingsStore(defaults:key:)` now require the service and defaults explicitly. Production uses [StandardAIProfile](../Sources/NekularityKit/AI/StandardAIStore.swift) via `init(root:service:opening:)`. `ProfileEnvironment.standardAI` exposes its instance. The service and final profile directory component determine scope. Vendor configuration lives in `StandardAI/<scope>.json` and Keychain entries use scope and vendor. Legacy global `standardAI` settings and shared keys are not adopted automatically.
- Generate a fresh `opening` each time. Pass the current instance to `StandardAIRequest.start(in:operation:receive:failure:)` or `startStream(in:operation:receive:delta:failure:)`. Configuration changes, key changes and `retire()` invalidate registered requests. Repair unreadable settings before accessing credentials. Never copy scoped credentials back into shared storage on downgrade.
- `SourcePromptQueue.suspend()` closes admission before completing visible and queued requests. `resumeAfterFailedSwitch()` only admits new prompts. `BangumiStore.refresh(type:)` checks account and request identity. Run `swift test --filter 'ProfileStore|ProfileUpgrade|StandardAIProfile|SourcePromptQueue|BangumiRefreshIsolation'` for failed switches, queued prompts, sign-out and out-of-order callbacks.

## Service package callers

When adopting the asynchronous [ServiceStore](../Sources/NekularityKit/Service/ServiceStore.swift) API, replace synchronous refresh and removal with `await services.reload()` and `await services.remove(id)`. Before opening the run sheet check the Boolean from `await store.describe(record)`, store identity and task cancellation. A `true` result means the description is still applicable. The method list can be empty, so keep the `ping` fallback.

Calls for the same package in one directory are mutually exclusive. Installation and removal reserve the directory. After removal commits, account and runner cleanup still need to finish. Report cleanup failures separately so a removed package is not treated as installed. Update UI callers together before downgrading and preserve background execution and grant checks.

[SwitchProfileAction](../App/ProfileEnvironment.swift) changed from an asynchronous closure taking only the target ID to `@MainActor (String, @MainActor (Bool) -> Void) async throws -> Void`. Settings and Activity pass the same action to [ProfilesView](../App/ProfilesView.swift). Both selecting an existing profile and creating one successfully call `try await switchTo(profile.id) { ... }`. The callback marks only the cancellable wait. Ending the wait does not establish success. Check `activeID` before dismissing the screen.

[AppModel](../App/NekularityApp.swift) now calls `ServiceStore.prepareForSwitch(valid:waiting:)` first. Only an installation or removal in progress on the current instance triggers a wait for that specific write, related cleanup and list refresh. Show the target during the wait. Cancellation ends only the selection task, preserving the new profile and independent write. Failure displays the reason and leaves the original profile active. Neither outcome triggers an automatic switch on a later write.

After a successful wait, recheck the service instance, opening generation, write identity, original profile and target validity. With no service package write in progress, proceed directly. `prepareForSwitch` calls `suspendForSwitch()` internally to invalidate old service results.

On return, call `retire()` on [MagpieAccounts](../Sources/NekularityKit/Magpie/MagpieAccounts.swift), suspend source prompts and retire standard AI. Enter `.starting` and call `await env.magpie.finishWrites()`. Wait only for credential, option or package file writes already underway. Package discovery, engine calls and sign-in polling need not finish. This step does not invoke the cancellable service package wait callback. Once writes finish, suspend widget publication and call `ProfileStore.prepareSwitch`.

If the subsequent switch fails, the service and prompt queue resume admission via `resumeAfterFailedSwitch()`. Create a fresh Magpie instance with `makeMagpie(root:service:host:)` using the original profile directory, Keychain service name and `CoreHost`. Standard AI also gets a new `opening`. Never reuse old runners or option handles after rollback or reopening the same profile.

Use `swift test --filter ServiceProfileSwitchTests` to check waiting, automatic switching, cancellation, target invalidation and retry after a failed build. Use `swift test --filter MagpieProfileLifecycleTests` to check completion of in-flight writes, rejection of late sign-in and refresh writes, and isolation after rollback and A → B → A. The target name, cancel button, failure alert and ability to select a newly created profile after cancellation still need device verification.

## Backup write receipts and retries

[BackupView](../App/BackupView.swift) passes only recent searches and comic-source keys to `CoreClient.exportBackup`, which uses `SourceStore.allValues` to merge settings and private data for Core. Private data wins on matching keys. The exporter receives neither the local `ShelfStore` nor the cookie jar. The importer can accept history, folders, saved pages and optional cookies from external archives. Export coverage is narrower.

1. `planBackup` creates a preview. Call [BackupImporter.apply](../Sources/NekularityKit/Backup/BackupImporter.swift) after confirmation. Preserve existing sources. Query setting declarations for newly installed comic sources with matching identities. A successful empty declaration permits private data writes. A failed lookup writes neither settings nor data. Retain only unfinished fields after partial failure.
2. Merge shelf changes in a batch. Retry pending writes with `flush()` and count after persistence. `SearchHistoryStore.mergeForBackup` returns saved count and queries to retry. Failure leaves the proposed list unpublished. Check storage instance and source generation for each cookie target. `cookiesAdded` includes `sessionCookiesAdded`, which never persists. When a snapshot succeeds but old revocation marker cleanup fails, retry cleanup alone without replaying cookies.
3. Read `Result.failures`, `canRetry` and cumulative counts. On the current results screen pass the previous result to `retry(_:library:shelf:searches:jars:progress:)` for the remaining subset. Sign-in retries still require opt-in. Retry belongs to the original service instances. Select the file again after leaving the page or reopening. Install missing sources and replan for `pendingRows`. Run `swift test --filter 'BackupRestoreFailure|BackupStorageReceipt|BackupCookieImport'` for failed writes, repeated retries and reinstallation.

## Interface and other stores

The [Studio storage contract](INTERFACE-PAGES.en.md) covers `DraftRevision`, record-specific revocation, legacy reads and recovery. Older clients may not understand the grant snapshot. Preserve denials across rollback. Test same-name server deduplication and draft retention on a copy before allowing an older writer.

### Original home layout

The app constructs [HomeLayout(directory:profiles:legacy:)](../Sources/NekularityKit/Home/HomeLayout.swift) with the candidate `root` and `legacy: .standard`. Kit’s `ProfileEnvironment` accepts `legacyHome`, defaulting to `nil`. Construction reads layout without writing or replacing the current writer. The host calls `home.activate()` once the profile opens. Activation checks the active directory, recovery state, cancellation and disk snapshot. Saving rechecks ownership and file contents. Publish changes only after the atomic write succeeds. A displaced instance cannot reclaim write access.

Read the profile’s `home-layout.json` first. If damaged, preserve the original, display defaults and set `lastError`. Reopen after repair. Only a missing file permits reading `homeBlocksV2` from the supplied defaults. Use built-in templates if no legacy layout is available. Preserve template order, visibility and column widths and append missing templates. Retain each legacy source column’s position, visibility, width and identity digest without copying its old source key, name or title into the placeholder. Leave the legacy value intact.

[Browse](../App/BrowseView.swift), [Featured](../App/DiscoverFeaturedView.swift) and the [source picker](../App/HomeEditorView.swift) use `beginCatalog(source:library:)` and `receive(_:for:)` to reuse successful results from existing `explorePages` calls. Accept only the latest request for a still-valid, enabled comic source in the current profile. Match source key, source name, column index and nonempty title. Failed, cancelled or stale responses do not replace prior results. A successful updated catalog can withdraw obsolete matches. Stage new matches for later display. Ordinary edits and restarts preserve temporarily hidden slots. Match them again after reopening. An explicitly added column takes precedence over its legacy counterpart. An explicit reset restores the built-in layout.

The [original home](../App/DiscoverView.swift) calls `presentVerifiedColumns()` on appearance or when editing ends, provided no custom interface is active and editing is off. Matching starts no plugin or additional request. During editing `HomeColumnContent` skips its content fetch closure. Existing catalog requests and a normally displayed `SourceStrip` may still use the network through Core. Column visibility leaves sources, plugins, business data, updates and notifications unchanged.

### Airing reminders

The [reminder coordinator](../Sources/NekularityKit/Metadata/AiringReminderSync.swift) shares the device toggle preference in `Application Support/Nekularity/airing-enabled.json`. Without a usable device preference it reads the profile’s previous choice as a fallback. Opening or switching binds actions without changing preferences or notifications. Enabling reminders in [Settings](../App/SettingsView.swift) saves the choice, requests permission and plans only if authorized. While enabled, Sync now rechecks permission. Planning can use local metadata and a signed-in Bangumi account, which may require network access. A failed preference write leaves the notification center untouched.

Sync adds or replaces reminders by stable ID. An empty or partial plan leaves omitted requests intact. Feedback counts requests accepted by the system and failures for this operation, including items skipped for lack of capacity.

When the user turns reminders off, the coordinator saves the device preference and registers cleanup for the original profile in the tap callback. Within the same process, switching the display leaves that cleanup in its original scope. Its result cannot update the new profile. Cleanup waits for in-flight writes to return, then lists, removes and rechecks pending requests. Re-enabling or syncing the same scope must wait for registered cleanup to finish its readback before writing new reminders, even after A → B → A.

Cleanup and counts recognize only complete IDs of the form `airing.v2:<profile>:tmdb/<id>` or `airing.v2:<profile>:bangumi/<id>`. The `<profile>` must exactly match the initiating profile. The `<id>` must be a positive decimal integer representable by Swift `Int`, with no sign or leading zeros. Preserve other profiles’ requests, legacy `airing:` IDs, unknown types, malformed IDs and unrelated requests.

After disabling, `remaining` counts the original target IDs still present on readback. `pending` counts all recognized pending requests in that scope at readback. Only the still-current session and action may display the receipt. If any targets remain, prompt for a retry. Otherwise report the original target count or that there was nothing to cancel. Cleanup registration lives in memory only. Restarting does not replay unfinished cleanup. Readback reflects the queue at that moment. Verify actual delivery separately.

### Shelf favorites and video watchlist

On the main actor, retain the snapshot behind the current selection. Pass that snapshot to `expecting:` at submission. Reading a fresh one just before writing would bypass conflict detection. For comics and novels, `setFavorite(_:kept:expecting:)` sets membership explicitly and checks the owning instance and membership revision. Progress alone changes the catalog snapshot but still allows the original membership command while preserving newer progress. If membership changed, refresh and confirm the selection again.

| Snapshot and contents | Removal command and receipt | Undo command |
|---|---|---|
| [ShelfStore.catalogSnapshot](../Sources/NekularityKit/Shelf/ShelfStore.swift) includes history and folders | `removeFromAllFolders(_:expecting:)` returns `[RemovedFavorite]` for entries actually removed from each folder | `restoreFavorites(_:)` |
| [NovelShelfStore.catalogSnapshot](../Sources/NekularityKit/Novel/NovelShelfStore.swift) includes novels and progress | `removeSelection(_:expecting:)` returns `SelectionRemoval` | `restoreSelection(_:)` |
| [ProfileStore.watchlistSnapshot](../Sources/NekularityKit/Profile/ProfileStore.swift) includes profile, data and read error | `removeWatchlist(_:expecting:)` takes source and item IDs as `key/id` and returns `WatchlistRemoval` | `restoreWatchlist(_:)` |

Read the current profile’s `video-watchlist.json` first. Only a missing file permits reading `videoWatchlist.<activeID>` from defaults. Reading the legacy value creates no file. On read or parse failure, check the snapshot’s `error`, preserve the original and reopen the profile after repair. Never overwrite it with an empty list or fall back to a stale mirror. `commitWatchlist(_:expecting:)` checks the profile, opening, revision and stored contents. It publishes a new snapshot and updates the mirror only after a successful write. Discard old snapshots and receipts after a successful switch or reopening, even if A → B → A yields identical data. A failed switch preserves the original watchlist snapshot.

The three stores commit independently. Offer undo only for actual removals confirmed by returned receipts. Empty receipts count as no removal. On partial failure keep successful receipts and retry only the failed part. If an undo write fails, retain that receipt for retry. Undo restores only missing entries, preserving additions and newer metadata. When an item is added back and removed again, only the latest removal receipt applies. Reject foreign or stale undo attempts. Use `swift test --filter 'ShelfCatalogTests|NovelShelfCatalogTests|WatchlistCatalogTests'` to check failed writes, stale receipts and reopening.

Subscription address `lastIndexURL`, search selection `searchSource`, novel selection `novelSource` and some presentation preferences still use app defaults. Check directories, credentials and displayed selections independently. Profile isolation does not cover every preference.
