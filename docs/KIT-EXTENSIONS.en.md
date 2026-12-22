# Source, service and AI extension contracts

English | [简体中文](KIT-EXTENSIONS.md) · [Development guide](DEVELOPMENT.en.md)

## Choose an entry point

Content sources use `SourceLibrary` and `CoreClient` for installation, restore, requests and parsing. [SourceAPI.level](../Sources/NekularityKit/Core/SourceAPI.swift) is `1.17.0` for `minAppVersion` and `getAppVersion()`. Keep the app marketing version separate. Test actual methods, stable chapter IDs, reading order and null episodes for compatibility. Run index, script and digest changes through production installation without directly editing records.

Change shared protocols in Core first. Update Kit adapters, contract tests and app callers. Check generated headers and Swift imports. `NSString*` bridges may retain `error:`. A `BOOL` plus error parameter can import as `throws` returning `Void`, as in `try magpie.loadPackage(json)`. Swift imports `cancelSignIn:error:` as `cancelSign(in:)`.

## Service packages and built-in calls

1. `ServicesView` delegates installation to [ServiceStore](../Sources/NekularityKit/Service/ServiceStore.swift). Core owns package data. `describe` grants nothing by default. For manual calls `ServiceRunSheet` validates JSON, normalizes empty input to `null` and runs `handle(method, payloadText)` with the permissions confirmed for that invocation.
2. Built-in features use `makeBridge()` to select a permitted package matching directory, package ID and archive digest. Default lookup skips unauthorized versions, allowing existing native adapters to use their own credentials. Once selected, missing permissions or credentials, execution failures and invalid responses are errors. A changed digest needs new approval.
3. [ServicePackageBridge.invokeIfInstalled](../Sources/NekularityKit/Service/ServiceBridge.swift) intersects grants and declarations. Structured calls require `network` plus `secrets` for account access. Borrow only named `secretKeys` and the first usable `oneOfSecretKeys` value from the profile’s `ServiceAccounts`. Keep keys out of payloads, errors and logs.
4. For an `{ok, service, method, data}` envelope, check service and method before decoding `data`. Direct results are also accepted. Distinguish outer `nil`, successful JSON `null` and `UNSUPPORTED_METHOD`. Reject results echoing supplied credentials.

| Adapter | Call shape and credentials | Integration boundary |
|---|---|---|
| `service.bangumi` | `account.me`, `metadata.search`, `metadata.detail`, `collection.get`, `collection.update`, `episode.update`. Account operations use `access_token` | Subjects use `subjectId`. Episode updates include `episodeIds` and `type`. The calendar uses the native client |
| `service.tmdb` | `metadata.search`, `metadata.detail`, `artwork.list` use `mediaType` set to `tv` and `language`, with `api_read_token` or `api_key` | Search takes `query`, details and artwork take `id`. Missing next-air dates cannot establish a scheduled reminder |
| `service.trakt` | `metadata.search` uses `client_id`. Account, watchlist, history and `scrobble` also require `access_token` | `TraktService` is a Kit API only. Writes and pause depend on the package. Callers supply a `TraktProvider` for fallback |

## Bangumi and reminders

[BangumiStore](../Sources/NekularityKit/Bangumi/BangumiStore.swift) verifies a personal token before storing it for the selected account. Package and native Keychain values are separate. Sign-out attempts to clear both. Refresh checks account generation, credentials and request across suspension. After filtering or sign-out stale success, failure and busy state must not overwrite a new request.

The [native client](../Sources/NekularityKit/Bangumi/BangumiClient.swift) verifies via `/v0/me`. `/calendar` is public. Store search defaults to animation and returns empty without credentials or a selectable package. Empty native v0 search can fall back to legacy search. Dates accept `date` and `air_date`. Episode pagination follows `total` up to 2000. Collections default to one page of 50. Distinguish list authentication failures from a 404 on a single token-bearing lookup. A 202 for watched status queues the write. Refresh to confirm.

`AiringPlan` combines anime and series dates. Check planned, accepted and delivered reminders separately and look for stale notifications after profile switches.

## Standard AI, provider packages and novel adaptation

- The [standard API](../Sources/NekularityKit/AI/StandardAI.swift) supports OpenAI Chat, OpenAI Responses and Anthropic Messages. The standard screen and Studio share [profile settings and key scope](MIGRATION.en.md). Use `models` for discovery, `replyStreaming` for incremental chat and `reply` in Studio. `StandardConversation` owns messages. Avoid duplicate final text and test late deltas, errors and completion after cancellation.
- [MagpieAccounts](../Sources/NekularityKit/Magpie/MagpieAccounts.swift) manages packages and runners by provider. Directories or archives pass through `CoreMagpie` validation. `MagpieRunner` uses host transport for sign-in, refresh, models, usage and chat. Keep original credential text in the profile Keychain and options separately. End login polling and event streams explicitly. Missing usage is unknown. Avoid automatic replay after text has been displayed.
- `NovelAdaptContext` injects separate settings, `.adapt` keys and project storage. Check budget, references, cancellation and checkpoint recovery. Never borrow standard AI or Magpie credentials.

## Kit reader modules

[VCModuleDocument.parse](../Sources/NekularityKit/Module/VCModule.swift) accepts this UTF-8 draft. The app has no management screen for these modules.

```ini
#!name=Paged
#!version=1
#!format=veneracat-module/1-draft
#!requires=settings-module.v1
[Reader]
layout=paged
page-gap=8
right-to-left=false
```

Require `name`, `version` and `format`. Optional headers are `id`, `desc` and `requires`. `layout` accepts `vertical` or `paged`, `page-gap` accepts 0–128, and `keep-screen-on`, `right-to-left` and `auto-next` take `true` or `false`. Require a setting and reject unknown or duplicate keys. The host supplies a stable ID to `VCModuleStore.install`. New modules start disabled. Updating the same ID preserves order and enablement. `effectiveSettings(over:)` overlays individual keys in installation order. Recompute after disabling.

Run `swift test --filter 'Service|Bangumi|Metadata|Magpie|StandardAI|VCModule'`, then follow the [test guide](TESTING.en.md) to exercise the real bridge and loopback transport.
