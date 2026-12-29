# Interface Studio and text protocol

English | [简体中文](INTERFACE-PAGES.md) · [Development guide](DEVELOPMENT.en.md)

## Start with a reversible edit

Activity → Switch interface and Settings → Interface → Interface Studio open the same Studio. Going back without applying leaves the interface unchanged. Apply 汐页 and Restore original home change only how the current library is displayed. GitHub and AltStore use the same beta package. A new library, or a library upgraded from build 38 with no existing interface directory, opens the built-in 汐页 by default; stable builds ignore the beta default. An explicit interface choice or restore of the original home survives relaunch. To select another library, use [Switch library in Settings](APP-GUIDE.en.md#interface-and-profiles).

In Studio, copy the built-in 汐页 or save this example as UTF-8 JSON and import it as interface text. Copying opens an editing candidate. Importing writes a user entry. Neither replaces the home screen directly.

```json
{
  "schemaVersion": 3,
  "id": "sample-home",
  "name": "Sample",
  "main": {
    "root": "home",
    "interfaces": [{
      "id": "home",
      "name": "Home",
      "nodes": [{"id": "welcome", "kind": "text", "text": "Hello"}]
    }]
  }
}
```

Change the text of `welcome` in the [editor](../App/TideInterfaceStudioView.swift). Inspect the preview, text and semantic diffs and affected interfaces. Visual editing changes the same text. Break the root ID and verify the last valid preview remains while saving is blocked. Fix it, save a draft, reopen, review the diff and save and apply. Cancel abandons only unsaved edits. Restoring the original home removes current and previous active pointers and records the choice for this library. The built-in text remains available. Build 38 did not record the choice separately; an existing interface directory with no active text, even if empty or draft-only, is ambiguous. Keep the original home and existing files.

## Decode, validate and resolve

In the [protocol definition](../Sources/NekularityKit/Interface/TideInterfaceText.swift), `TideInterfaceCodec.decode` checks size and validates. `encode` produces compact sorted keys. Decoding v2 creates v3 and moves legacy node appearance to `look`. First-generation pages use `TidePageCodec` and `migrate`. Legacy `pages/` remains readable. A successful read does not prove an on-disk rewrite. Reject future versions and compare semantics after saving and decoding migrated data again.

| Field | Constraints and extension points |
|---|---|
| `main` | `root` names an existing interface. `interfaces`, `capabilities`, `scripts` and `manifests` carry structure and behavior; a single script’s `bridges` cannot repeat a bridge name. IDs use 1–64 ASCII letters, digits, dots, hyphens or underscores. Text limit 1 MiB, 1–128 interfaces, up to 2048 total nodes, node depth 24 and reference depth 16 |
| `nodes` | Unique interface IDs, document-wide unique node IDs and no duplicate bridge names within a single node’s `scriptBridges` (`script.bridge.duplicate`); separate scripts or nodes may still declare the same bridge name. `reference` embeds another interface with no cycles. `openInterface` navigates by target. See `TideNode.Kind` and validation branches for required fields |
| `data` and `params` | `data.limit` generally accepts 0–100, search bars 0–6, and flip decks, stack decks and poster grids 1–24. Link parameters accept only the `source`, `filter`, `sort`, `field` enums and `limit` as a string from 1–100. Links cannot raise rendering caps |
| `look` | `appearance`, `motion`, `presentation` and overrides keyed by node ID control presentation only. They cannot expand data or permissions. Preserve `cardScript` as a restricted layout expression evaluated by `TideStyleExpression` |
| `network` | Top-level declarations specify a unique ID, purpose, `domain` and optional path prefixes starting with `/`; duplicate `domain` values within one text are rejected case-insensitively, while multiple prefixes under one domain belong in that entry’s `paths`. They are checked separately from capability purposes in `main` and do not grant credentials, files, databases or arbitrary native calls |

For a new node check decoding, validation, `TideInterfaceResolve.swift`, diffs, visual editing and `TidePageRenderer`, then test large type and Reduce Motion. Partial export follows `reference` dependencies. Check link targets and styles separately. Export the whole text for a full round trip. Kit’s `importInterfaces(_:into:)` replaces or appends interfaces by ID, validates the complete graph and writes only the existing user target.

## Preview, generation and application

- **Preview** uses `interactive: false` and `TideRenderPolicy`. It may display static `previewSample`, placeholder artwork and read-only diagnostics. Rotation, redraws and node changes must not execute scripts, load live artwork, send requests, write data or consume one-time grants.
- **AI preview generation** is an explicit request requiring the profile’s [standard API](KIT-EXTENSIONS.en.md), model and key. `StandardAI.reply` sends protocol instructions, the applied text or built-in fallback, and the description to the selected endpoint. Check the text itself for sensitive data first. Validate the response, assign a new ID and review before saving. Prompt instructions cannot replace authorization checks.
- **Applied pages** use profile data and host actions for search, resume and favorites. Continue sources and the `resume` filter exclude finished works. Catching up differs from finishing. History and favorites may retain both. A legacy video percentage can be displayed, but cannot replace a valid position and duration when deciding whether to resume. `scriptValue` can run scripts without bridges. `TideScriptSandbox` creates a fresh JavaScriptCore context per run with a 32 KiB source limit. The renderer sets a 0.25 second budget. Loop instrumentation cannot guarantee interruption of arbitrary code. Current bridges have no handlers and reject invocation.

## Data in applied pages and previews

Applied declarative pages are not connected to the airing calendar. `upcoming` is a reserved protocol name and does not read the current library’s TMDB cache. Neither the home page nor linked pages show calendar entries or report zero for an unconnected feed. Previews still use samples. The native airing calendar operates independently. `upcoming` is not a following feed, a release date or a last-updated timestamp.

Applying an interface checks the capabilities declared by that version. At runtime the host checks individual domains and script bridges separately. Applying once, granting lasting access or revoking it does not connect a declarative page to the calendar. This change adds no permissions.

The [local catalog](../Sources/NekularityKit/Interface/TidePageCatalog.swift) intersects source and media type, takes the union of modules, then sorts, counts and slices. An unknown total does not mean a missing content source or zero results. Only complete data with no matches confirms zero. For example, an empty watchlist is known to be empty; a decoding failure leaves affected totals unknown. Each window holds at most 24 works. A grid counts only cards it fits; spanning cards consume multiple slots. Record windows hold at most 100 rows. The search bar shows three recent local queries by default and at most six; zero hides them. These are not search results.

## Authorization and revocation

[Grants](../Sources/NekularityKit/Interface/TideCapability.swift) are keyed by text ID, canonical full-text digest and capability ID. Style changes can change the digest. The prompt stages decisions. Cancel writes none, deny-all overrides staged choices in this batch and allow-all preserves staged one-time choices. Pending requirements block new application. An applied page can display degradation diagnostics.

One-time grants live in memory. Top-level and manifest declarations consume one-time grants after successful application. Claim runtime grants atomically before the first suspension. Kit’s `fetchNetwork(_:for:gate:)` verifies host, path and grant, rejects embedded user information and redirects, and rechecks the executing record on return. Two contenders send at most one request. Failure gives no refund. The app renderer does not call this method. A permission prompt proves no network access.

In Settings → Interface → Permissions and records, use `revoke(_:)` on a specific record. Legacy `revoke(textID:capabilityID:)` spans content versions. The versioned `authorizations/records.json` snapshot atomically saves persistent decisions and events and reads legacy arrays plus `events.json`. Failed writes add no grants. A failed revocation blocks the operation in this session, but reopening can restore old permissions. Check `hasPendingWrites` and `persistenceError`, use `retryPersistence()` and verify after relaunch. Unreadable records are preserved with capabilities disabled.

## Imports, drafts and crash recovery

`TideInterfaceStore` owns the [per-profile Interface directory](../Sources/NekularityKit/Interface/TideInterfaceStore.swift). Single texts and v1 interface packages default to `texts/`. Conflicts get new IDs. Validate a whole package before writing. Modern interface text and an entire interface package each have a 1 MiB import limit. If file size metadata already exceeds the limit, Studio reports “not read”. If the actual byte count exceeds the limit after reading, it reports “read but not imported”. Both size rejections preserve the current home, draft and user text list.

A v1 manifest package and a first-generation page each have a 256 KiB limit. For oversized manifests, Studio reports “清单文件超过 256 KiB 上限，未读取” before reading or “清单文件超过 256 KiB 上限，已读取但未导入” after reading without importing. Direct calls to `TideManifestPackageCodec.decode` retain the message “清单文件超过 256 KB 限制” for the same byte limit. Preview leaves drafts untouched. Confirming a manifest import creates a descriptive draft without installing sources or plugins or granting access.

Each profile has one `draft.json`. Keep the `DraftRevision` from opening or the last save. Update with `saveDraft(_:expecting:)`, discard with `discardDraft(expecting:)` and commit with `commit(_:expectingDraft:)`. Saving without a revision requires an empty slot. Independent application keeps existing drafts. Reopen on stale revisions, same-ID recreation or disk mismatch.

Publication prepares `application-v1.undo`, then updates user text, a valid previous copy, `versions/`, `history/`, a matching draft and `active.json` as applicable. Removing the journal commits. Startup verifies and undoes incomplete writes first. On conflict or corruption `recoveryRequired` blocks further writes. Preserve originals and journal, check storage and reopen. Corrupt active data falls back to `active.previous.json` and then the original home. First successful activation of the beta default writes to disk: it commits `home-selection-v1` in this library’s `Interface/` using the recovery transaction, before showing the default. It does not write `active.json`, versions or diffs, change drafts, imports or permissions, or grant access automatically. Subsequent launches read the marker and the validated built-in text from the package without rewriting the marker; saving a draft or importing without applying leaves it unchanged. Explicit applications take precedence, and stable ignores the beta default marker. Read or write failures do not let the default hide recovery. Older builds can still read committed active text; recover any unfinished transaction with a build that understands it before downgrading. If a library had the beta marker but no explicitly applied interface, restoring the original home in build 38 leaves the marker untouched and has no active pointer to remove. Re-upgrading cannot detect that action and uses the beta default again. To keep the original home, restore it in a build that records the choice. Diffs last 7 days. Versions are separate. Kit’s `rollback(to:)` reapplies a version with authorization checks.

Run `swift test --filter 'TideInterface|TideDraftRevision|TideAuthorizationIsolation'` (including `rejectsDuplicateNetworkDomainsAndDuplicateBridges`). Inject write and recovery failures step by step. Relaunch after applying B with draft A preserved and verify that revoking B leaves A’s script count and navigation unchanged. See the [test guide](TESTING.en.md) for UI cases.
