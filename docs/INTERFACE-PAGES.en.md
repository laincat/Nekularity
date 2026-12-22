# Declarative Interface Pages and Studio

[简体中文](INTERFACE-PAGES.md) | English

## Scope

The home screen can use a page described by a declarative protocol. The official 《汐页》 and user pages share one data format, one SwiftUI renderer, one snapshot of real local data and one set of motion settings. The protocol describes layout, data sources and whitelisted actions only: it never executes scripts, opens network connections, reads credentials or databases, or invokes arbitrary native calls.

## Protocol v1

A document is UTF-8 JSON up to 256 KB. `schemaVersion` must be `1`; unknown versions, unknown components, unknown actions, out-of-range fields and invalid colours are rejected on import, save, apply and launch. `pages` holds 1–12 screens, each with 1–64 top-level components, at most 256 total nodes and nesting depth 8.

| Item | Whitelist and limits |
|---|---|
| Components | `header`, `flipDeck`, `stackDeck`, `posterGrid`, `quickActions`, `actionButton`, `text`, `spacer`, `divider`, `vstack`, `hstack` |
| Data sources | `all`, `continueReading`, `continueWatching`, `favorites`, `history`, `library`; read-only views of existing shelf, novel, video history and search/download counts |
| Modules | `recommend`, `updated`, `following`, `favorite`, `history`, `resume`; modules form a union and completed works never enter “continue” sources |
| Actions | `openSelected`, `openSearch`, `openLibrary`, `openHistory`, `openStudio`, `goToPage`, `none` |
| Appearance | `accent` required, optional `background` and `surface`, each `#RRGGBB` or `#RRGGBBAA`; `radius` 0–40; `dark` follows the system or forces light/dark |
| Motion | `enabled` plus five switches `press`, `ribbon`, `split`, `morph`, `mist`; `pressDuration` and `pageDuration` 0.05–0.8 seconds each |
| Six-field card | `columns` 1–4, `span` 1–columns, `ratio` 0.6–2.6, `text` 0–2, `radius` 0–26, `gap` 4–20 |

The official 《汐页》 lives in the Kit's `TidePageCodec.official()`: screen one is the flip-select poster `flipDeck` with quick actions, screen two is the stacked `stackDeck`, and screen three is the `posterGrid`. It needs no network or built-in mock data; empty states point to search or connecting content sources.

## Saving, recovery and isolation

Pages live under the current profile directory in `Interface/`: `pages/<id>.json` stores user pages, `active.json` is the applied snapshot and `active.previous.json` is the last valid snapshot. Writes validate first and replace atomically; an imported id collision gets a fresh user id, so import never overwrites the official page or an installed page. If `active.json` is corrupt, launch falls back to the previous valid snapshot with a note; if both are corrupt, it returns to the original home and keeps installed files. `resetToOfficial()` restores the official 《汐页》 in one action, while `restoreLegacyHome()` returns to the original board without deleting user files.

A fresh profile applies no page, so the released original home stays as it is. Switching profiles rebuilds the page store, so user pages never cross profiles; the existing `HomeLayout` and theme files are unchanged.

## Entry and experience

The entry is “Settings → Interface → Interface themes and studio”: apply the official 《汐页》, copy it into an editable user page, import or export JSON, edit or delete user pages, and recover in one tap. In the editor “Arrange” and “Source” edit the same document and the preview above updates live; invalid source keeps the last valid preview and blocks applying. After applying, the home screen keeps an “Edit interface” button in the top-right corner to return to the studio or restore the original home.

The five liquid motions are: softening press stretch with drag-out cancel, ribbon page indicator, split arrows, preview panel morph and page-change mist. System Reduce Motion disables all five while keeping state changes; the flip poster and stacked deck follow horizontal drags and cancel when released below the threshold.

## Phase 2 linkage

The home search bar opens the existing search screen and shows real recent searches; leaving search and returning restores the last keyword, and returning from a detail page keeps the results and input. Cards can show a favourite toggle: comics write to the existing folders, novels to the novel shelf and videos to the current profile's watchlist; the next render still comes from real storage. The primary button of the flip poster and stacked deck uses `continueSelected`: with progress it opens the existing reader or video resume entry directly, and without progress it falls back to the detail screen. Finished works leave continue, favourites, library and the mixed source and remain only in the history source.

A whole document can be imported and exported; every screen can mix components, sources, modules, actions and the six-field card style. Visual arrangement and JSON source edit the same draft, and invalid source keeps the last valid preview. Applied pages still use semantic actions only, so a theme file has no credential, database, network or native-call capability.

## Verification and boundaries

Windows runs documentation checks and Swift syntax parsing; Kit unit tests, App builds and simulator runs are verified on macOS. The phase 2 interface case passed on an iPhone simulator for search, detail favourite, reading progress, the continue entry, search-state restoration and relaunch persistence; Kit cases cover finished works staying in history only. Phase 2 still has no per-item simulator measurement for Reduce Motion, landscape/320pt narrow widths, real touch cancellation or file-picker interaction.

Later phases remain: detail/reader/player presentation and navigation parameters, controlled code expressions with resource limits, and AI natural-language generation with preview before apply; the current protocol executes no scripts and contains no native-call, network or credential capability.
