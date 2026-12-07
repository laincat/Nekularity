import Foundation

/// Where a fresh install starts looking for comic sources.
///
/// The app reads the same legacy `index.json` the other clients do, and the
/// project publishes one from its own collection (VeneraCat-Sources), with
/// every entry pointing at a pinned script and carrying the requirement that
/// script declares. Prefilling that address is a convenience only: a source
/// whose requirement is above this client's level still gets refused, and the
/// list says so rather than hiding it.
public enum OfficialIndex {
    /// The comic index generated from the project's own collection.
    public static let comic = "https://raw.githubusercontent.com/laincat/VeneraCat-Sources/main/compat/comic-index.json"
}
