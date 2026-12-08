import Foundation

/// The source API level this client implements.
///
/// A source declares `minAppVersion`, and Core compares it with the value the
/// client passes to `CoreConfig`. That value is *not* the app's own version:
/// every official source requires 1.0.0 or higher, so reporting 0.1.0 made Core
/// refuse all of them with `minAppVersion 1.0.0 is required` and the app showed an
/// empty source list.
///
/// It follows the level the other two clients report, now 1.17.0. `1.17.0` adds
/// no source interface: the runtime a source runs against, Venera-Next's
/// `assets/init.js`, is byte-identical at v1.16.0 and v1.17.0 and its newest API
/// is marked `@since 1.5.0`, so what the release changes is the app version a
/// source reads plus the reading-order, stable-id and null-episode rules the
/// shared engine already keeps (VeneraCat Core, `docs/SOURCE-API-LEVELS.md`).
/// The desktop client names the same number in `internal/sourceapi`.
///
/// The claim is only as wide as the evidence. At 1.16.0 it was two sources that
/// declared it, jm 1.9.4 and copy_web_routes 2.3.2, run anonymously through
/// install, search, details, chapters and a first-image decode against the shared
/// engine. At 1.17.0 the floor is set by the three `photo_deck` sources that
/// declare it — `photo_deck_geinou_nude` 0.1.4, `photo_deck_gravia` 0.1.4 and
/// `photo_deck_idol_area` 0.1.3 — and the kit tests below hold this client to the
/// rules they rely on. Everything else is unverified, so this is not a claim of
/// complete 1.17.0 compatibility. A source that needs an interface this client
/// lacks still fails at the call that needs it, which is what its own error says.
public enum SourceAPI {
    /// What sources see through `getAppVersion()` and what `minAppVersion` is
    /// compared with.
    public static let level = "1.17.0"
}
