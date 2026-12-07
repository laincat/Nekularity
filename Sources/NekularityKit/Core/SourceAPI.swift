import Foundation

/// The source API level this client implements.
///
/// A source declares `minAppVersion`, and Core compares it with the value the
/// client passes to `CoreConfig`. That value is *not* the app's own version:
/// every official source requires 1.0.0 or higher, so reporting 0.1.0 made Core
/// refuse all of them with `minAppVersion 1.0.0 is required` and the app showed an
/// empty source list.
///
/// It follows the official client's release, now 1.16.0. The desktop client
/// names the same number in `internal/sourceapi`. The claim is only as wide as
/// the evidence: two sources that declared 1.16.0, jm 1.9.4 and copy_web_routes
/// 2.3.2, ran anonymously through install, search, details, chapters and a
/// first-image decode against the shared engine. Everything else 1.16.0 adds is
/// unverified, so this is not a claim of complete 1.16.0 compatibility. A source
/// that needs an interface this client lacks still fails at the call that needs
/// it, which is what its own error says.
public enum SourceAPI {
    /// What sources see through `getAppVersion()` and what `minAppVersion` is
    /// compared with.
    public static let level = "1.16.0"
}
