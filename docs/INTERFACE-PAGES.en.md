# Declarative Interface Pages and Studio

[简体中文](INTERFACE-PAGES.md) | English

## Scope

The home screen and later interfaces are described by one canonical text. The official 《汐页》 and user texts share one SwiftUI renderer, one snapshot of real local data and one set of motion settings. The text describes interfaces, nested references, internal links and controlled data settings only: it never executes scripts, opens network connections, reads credentials or databases, or invokes arbitrary native calls.

## Canonical text v3: main and look layers

A text is UTF-8 JSON up to 1 MB and `schemaVersion` must be `3`. Saving uses a compact form with sorted keys and no whitespace; editing and diffs may format it, but saving never loses semantics. First-generation page JSON is migrated to v2 on launch, import or apply, and the migrated text is the only source of truth.

| Item | Constraint |
|---|---|
| Interfaces | 1–64 stable ids; `root` names the entry; node ids are unique in the whole text |
| Main layer | Structure, node kinds, nested references, internal links and parameters, actions and features, data binding, restricted expressions and sandbox scripts, capability declarations, manifests |
| Look layer | Size, spacing, radius, font size and face, colours, light/dark, effects, the five motion switches and durations, transitions, delays, thresholds, per-node overrides |
| Nodes | `header`, `searchBar`, `flipDeck`, `stackDeck`, `posterGrid`, `quickActions`, `actionButton`, `text`, `spacer`, `divider`, `vstack`, `hstack`, `reference`, `list`, `tagGroup`, `progress`, `toggle`, `imagePlaceholder`, `chart`, `splitPane` |
| Nesting and links | `reference` names an interface id; `openInterface` links a target and may carry controlled parameters; cycles, duplicate ids, depth and node limits are checked |
| Data settings | Source, filters, sort, fields, count, six-field layout and visibility; sources are read-only views of existing shelf, novel, video history, search, download and local media counts |
| Quotas | 1 MB text, 128 interfaces, 2048 nodes, 24 levels of nesting, 16 levels of reference depth, 0–100 records per component |
| Parameters | Only `source`, `filter`, `sort`, `limit` and `field`; values must match controlled enums or a count of 1–100 |
| Actions | `openSelected`, `continueSelected`, `openSearch`, `openLibrary`, `openHistory`, `openStudio`, `openDownloads`, `openLocalComics`, `openLocalVideos`, `openSources`, `openInterface`, `none` |
| New parts | List, tag group, progress, toggle, image placeholder, chart, split pane |
| Capability requests | Each carries a purpose; network requests name a concrete domain; script bridges are declared one by one |
| Manifests | Sources, plugins, extensions and themes share one `TideManifest` shape with the same main/look split |
| Code expression | `cardScript` is parsed only by the Kit whitelist interpreter; sandbox JavaScript runs in JavaScriptCore under the same grant rules |


## Capability prompts

Every restriction, downgrade or requested capability produces a structured prompt: text name and id, interface id and name, node id and kind, field path, the intent, the impact and the choices (allow once / always for this text / deny / deny all).

- A grant is bound to the text's content hash: changing the main layer or a script invalidates it and asks again.
- Grants can be reviewed and revoked in "Settings → Interface → Permissions and records"; every grant, denial and downgrade is recorded.
- A denial degrades that node with a visible reason rather than showing nothing or failing.
- Never offered, with the reason stated: credentials, keys, cookies, databases, arbitrary native calls, arbitrary file paths, silent grants, grants shared across texts, and one-time grants that last forever.

Sandbox scripts run in JavaScriptCore with no network, file system, credentials, DOM or native bridge by default. Bridges are declared one by one and authorized one by one, and a script has a 32 KB size limit, a 250 ms time budget and a loop timeout check.

## Saving, drafts and diffs

The interface directory is isolated per profile: `texts/` stores user texts, `active.json` is the applied text, `active.previous.json` is the last valid text, `draft.json` is a draft, `versions/` stores rollback versions and `history/` stores diff records. Writes validate first and replace atomically; a corrupt active file falls back to the previous valid text, and a draft never changes the running interface. Only a confirmed save creates a new version and records a diff; cancel discards the draft. A diff shows line changes, semantic field changes and every affected interface. Diff records remain for 7 days and are then cleaned without deleting the current valid version.

Copying the official text creates a draft candidate and does not write it immediately. Import rejects by file size before reading and validating; an id collision gets a fresh user id and never overwrites the official or an installed text. Legacy `pages/` files remain readable through migration. The studio can also export only the entry interface and its referenced dependencies, and import by interface id into an existing text.

## Entry and experience

The entry is “Settings → Interface → Interface themes and studio”: apply the official 《汐页》, copy it as a draft, continue or discard a draft, import/export text and packages, inspect versions and recent diffs, and restore the official page or the original home in one action. The editor always shows canonical text, a live preview, text diff, semantic diff and affected interfaces; invalid text keeps the last valid preview and blocks saving. Visual selection and drag editing are paused; later operations must first produce a reviewable text diff.

The five liquid motions are press stretch, ribbon page indicator, split arrows, panel morph and page-change mist. System Reduce Motion disables all five while keeping state changes; the stacked deck can still change by horizontal drag under Reduce Motion, and the flip poster and stack cancel when released below the threshold.

## Phase 2 linkage

The search bar opens the existing search screen and shows real recent searches; leaving search and returning restores the last keyword, and returning from a detail page keeps input and results. Favourite buttons write to existing folders, the novel shelf or the current profile's watchlist. `continueSelected` opens the existing reader or video resume entry when progress exists and falls back to detail otherwise. Catching up is not finishing: only continue sources hide completed works, while history, favourites, library and the mixed source keep them; actually finishing never removes a favourite.

## Visual editing (text draft)

The studio's visual area edits only the v2 draft text: select interfaces and nodes, add/delete/move nodes, edit data source/filters/sort/fields/count/six-field layout/visibility, create or remove nested references, create openInterface links with controlled parameters, and adjust detail/reader/player presentation hints, navigation and the five motion parameters. Every operation immediately rewrites canonical text and updates the text diff, semantic diff and affected interfaces; active does not change until save, cancel or draft is chosen. Visual fields never overwrite `cardScript` source.

## AI generation

Studio generation is available only when the existing standard interface has a configured model and key; without them it explains the dependency and keeps the button disabled, sending no request. The prompt contains only the protocol description, the current text and the user's description, never shelf, history, cookies, credentials or databases. A generated result is an unsaved draft and must enter diff editing and be explicitly saved before it is written or applied.

## Verification and boundaries

Windows runs documentation checks and Swift syntax parsing; Kit unit tests, App builds and simulator runs are verified on macOS. Current Kit cases cover migration, normalization, cycles/links, parameters, drafts, confirm/cancel, seven-day cleanup, corrupt fallback, relaunch persistence, the restricted expression, data merging, cardScript preservation, gesture thresholds, 320pt geometry and completed-work semantics. Simulator cases cover text editing and diffs, visual add/move/delete/data/reference/link/presentation/motion operations, search state, favourites, continue, relaunch, the AI dependency message without a model, the real system Reduce Motion switch, file pickers, landscape and a below-threshold touch cancel; iPhone SE 3, iPad mini and iPad Pro 13 additionally run the visual path. A 320pt device cannot be created on the current iOS 27.3 runtime, so only the geometry test and a 375pt SE simulator are measured.

Later phases remain: broader detail/reader/player presentation parameters and AI natural-language generation with preview before apply. Third-party text still has no credentials, database, network, arbitrary native capability or unisolated script execution; the App keeps its open-source and subscription boundary.
