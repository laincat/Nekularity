# Using Nekularity

English | [简体中文](APP-GUIDE.md) · [Development guide](DEVELOPMENT.en.md)

## Start with an empty library

1. In Settings, check the current library name on the Switch library row. Open Comic and video sources → Add and use a trusted script link or enter a feed and read its index. Comic feeds include main, extension and MOD. Main takes precedence on duplicates. Third-party MOD entries start unchecked. Video uses a separate feed. Install only trusted code.
2. Enable the source. When required, sign in through its settings. Choose a scope in Search, submit a keyword and open a result and chapter. Categories, comments and remote favorites depend on the source. Library favorites and source favorites are separate.
3. Turn a page, leave and reopen from Activity or Continue Reading. Check the page number. For offline reading, download a chapter, wait for completion and open it from Downloads in Library. Retry failed images and confirm usability before deleting a previous copy. See Settings → Reading preferences for reading direction, paging and novel type size.

To read local files, import a folder or `.cbz` in Library → Local comics. Check page order and open a page. Local progress is stored separately from online sources.

## Novels, video and servers

- If Library → Novels has no source, add a novel source by script link. Browse or search, then open details and a chapter. Novel progress survives separately from favorites. Comic adaptation uses separate text and image settings, keys and budgets. Review content before sending it to a service.
- In Library → Video choose a source, line and episode, or import a file under Local. A `sniff` result without a media URL or a result marked encrypted cannot play directly. Check resume on the same line and episode after leaving.
- Library → Media servers connects to Jellyfin and Emby. Enter the server root including any proxy path, prefer HTTPS and enter credentials separately. Keep tokens out of URLs. On failure check the root and sign-in status. The native Plex protocol is not integrated.

## Accounts and extensions

- Activity → Bangumi offers the public airing calendar. Generate a personal access token through the page link and connect. It is saved after verification. Switch between watching, planned, completed, on hold and dropped. Rate or mark episodes watched in details. Updates can be queued. Sync reminders in Settings and check notification permission.
- Import service packages under Settings → Services. A single run and access by built-in features are separate decisions. Review account values, networking and credential access. Check grants again after replacement. See [extension contracts](KIT-EXTENSIONS.en.md).
- Under Settings → AI providers and standard APIs, select OpenAI Chat, OpenAI Responses or Anthropic Messages. Check the endpoint, enter a model and save the key. Protocols from one vendor share its key. Verify the recipient before changing the address. List models, send a message or stop a reply. Billing after cancellation depends on the provider.
- Install a Magpie provider from a directory, `.zip` or `.tar.gz` and follow its device-code or form sign-in. Models, usage, check-in and options depend on the package. For TypeScript or Node dependency errors, request a compatible build from the provider. Keep account data out of source scripts.

## Interface and profiles

**Switch interface** (切换界面) in Activity opens Interface Studio (界面主题与编排). Settings → Interface → Interface Studio opens the same editor. Going back without applying keeps the current interface. Applying an interface or restoring the original home changes only the display. The selected library, sources, plugins, accounts, shelf, downloads, updates and notifications stay unchanged.

Import a theme file or install over HTTPS in Settings → Appearance. App-wide themes can affect other profiles. When editing the home screen in Studio, you can save a draft before deciding whether to apply it. Review or revoke grants in Permissions and records. Regular preview uses sample data. Explicit AI generation sends the current text. See the [Studio guide](INTERFACE-PAGES.en.md).

**Switch library** (切换资料库) in Settings opens the Profiles page (环境). Select a library or tap New profile (新建环境). Switching leaves data in place without merging it.

If a service package is being installed or removed, the screen shows a waiting message and the target profile’s name. The app switches automatically when the operation succeeds. Tapping Cancel switch while waiting cancels only this switch. The package operation continues, and a newly created profile stays in the list for later selection.

If the package operation or the subsequent list refresh fails, the app stays in the original profile and explains why in an alert. Resolve the issue and select the target again. If saving fails, check available storage before retrying.

Accounts and storage remain separate for each library. Each profile manages its own sources and shelf. Some addresses and selections persist across them. Save important data before deleting a profile. Recreating its name cannot reclaim credentials.

## Backup and troubleshooting

Settings → Backup and restore exports `.venera`. The current exporter passes recent searches and stored comic-source values to Core. It includes source data and excludes the cookie jar. Private values may be sensitive. Protect the file. Do not rely on it to restore the entire shelf, downloads, media, Studio or Keychain. Keep important files separately and rehearse restoration in an isolated profile before upgrading.

Decide whether to restore sign-in state before picking a trusted backup. The switch starts off. Review sources, history, favorites, saved pages, searches and missing sources before importing. Preview alone does not merge. An external backup can restore cookies to target sources only when selected. Retry unfinished items on this results screen. Only pending installations, fields, shelf writes, searches, sign-in data or cleanup are retried. Session cookies last only for this session. After leaving, select the file again, installing any missing sources first. See [import results and retries](MIGRATION.en.md#backup-write-receipts-and-retries).

For empty results check profile, source type, enablement, query and sign-in. For network failures check HTTPS and verification prompts. Record version, build and Core from Settings → Diagnostics and include minimal reproduction steps. Redact accounts, tokens, cookies, private addresses and personal history before sharing.
