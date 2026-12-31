# Tide · Home data and state rules

English | [简体中文](DATA-CONTRACT.md) · [Offline guide](README.en.md) · [Simulator gallery](../README.en.md)

**Changing interfaces affects presentation only.** All 14 layouts share one catalog. Switching, filtering, searching and opening a preview leave shelf membership, following, completion and arrivals untouched. Only explicit page turns, fast-forward and favorite actions change in-memory examples. Reloading restores the initial state.

## Data sources

The [sample adapter](sample_data.js) adds providers, example dates and positions to the fictitious V3 catalog and introduces a same-title entry from another provider. The [layout script](layouts.js) handles presentation and interaction on this page. The [native presentation model](../../../Sources/NekularityKit/Interface/TideHomePresentation.swift) reads committed records in the active library. Field names below belong to the prototype. Actual availability depends on native inputs.

| Scope | Prototype fields and behavior | Presentation limits |
|---|---|---|
| Identity | `sourceId` and `externalId` form `key`. The page locates an item by `id` | Native identity also accounts for library, type and source. Matching titles keep separate progress |
| Filters | Intersect type with provider or collection. Favorites read `favorite` and following reads `follow` | Search examines all samples independently and filters by query and search type |
| Counts | Track total matches and visible results separately | With incomplete input, retain confirmed results and leave the total unknown. Neither zero nor page length establishes a total |
| Progress | `progressInfo` stores position and total in pages, seconds or sample steps | Require a reliable denominator. Finishing a chapter or episode or reaching 100% cannot establish whole-work completion |
| Time | `updatedAt` is a sample update time. `nextUpdateAt` is an optional independent schedule | Preserve missing times as unknown. Reading time, future schedules and shelf arrivals are independent |
| Position | Save selection, scroll, group, volume, column and sort per layout, type and source filter | Restore within this page. Position changes leave work records untouched |

## Board membership

- **Active and following**　Samples with activity take priority in the active lane. Inactive followed works appear in the following lane. The following filter reads all existing follow flags. There is no follow or unfollow action here.
- **New arrivals**　The whole shelf is eligible, including comic favorites, shelved novels and the video watchlist. Following is optional. History alone does not qualify a work. Filters restrict visibility. In the demo `favorite` denotes membership, `arrival` true confirms an arrival, false confirms no change and a missing value means unknown. Active works can also appear in arrivals, so lane counts cannot be summed to obtain the total.
- **Unknown and zero**　Incomplete evidence displays unknown (未知) or a confirmed subtotal (已确认 N · 部分未知). Show zero only with complete coverage and no arrivals. Count affected works separately from new chapters or episodes. See the [three native board states](../README.en.md).
- **Finished**　Display only independent whole-work records. The 岛上图书 entry for 零点放映 has an explicit `finished` record. Native capture builds preserve unknown when this information is unavailable.

## Layout inputs and actions

| Number and name | Main inputs | Actions and counts |
|---|---|---|
| 01 Cinema poster | Poster, title, page or time, progress | Swipe or use left and right keys to select, tap the center to preview. One visible work represents the selection |
| 02 Stacked deck | Cover, title, position, progress | Swipe or tap a neighbor to select, tap the center to open. Only nearby cards render |
| 03 Waterfall | Cover, ratio, title, position | Fill the shorter column, scroll vertically and tap cards. Count each work once |
| 04 Comic panels | Cover, title, position | Tap a panel to preview. Number panels in filtered order |
| 05 Timeline | Date, time, thumbnail, position | Sort by sample update time descending. Label each date once |
| 06 Magazine | Hero, covers, titles, positions | Tap the hero, main feature or short item. Scroll for the rest |
| 07 Filmstrips | Covers, titles, positions | Up to four titles per reel. Drag or step each reel independently |
| 08 Calendar | Date, time, cover, position | Group by date. Each card in the two-column grid retains its time |
| 09 Book spines | Spine color and size, title, cover, progress | Scroll the shelf, select a spine to lift it and tap the cover to open |
| 10 Cover ring | Cover, position, progress | Drag to snap or select a side card. Open the center. Show index and matches |
| 11 Hardcover album | Cover, title, position, progress | Drag a corner 56 px or use a quick swipe to turn. Corner and arrow taps also work |
| 12 Photo wall | Cover, title, position, progress | Up to four works per group. Swipe between groups, select then open |
| 13 Index | Initial, update time, progress | Sort by update or progress. Jump to initials present in the results |
| 14 Series board | Activity, following, shelf, arrivals, completion and schedule | Swipe between four lanes, scroll each, select to expand and count works per lane |
| Shared search | Title, author, keywords, type, provider and position | Match while typing. Show up to six initially, reveal more and locate a result |

Offline examples have no account, remote search, real playback or sync integration. The production data layer owns pagination, permissions, source failures and persistence. Example dates and records imply no service or data availability guarantees.
