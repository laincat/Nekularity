import Foundation

/// Where a fresh install starts looking for comic sources.
///
/// The app reads the same legacy `index.json` shape the other clients do, and a
/// publication may split its list into three addresses — a main list, an
/// extended list, and maintained MOD entries — which the add screen offers as the
/// three tracks it can read. Prefilling those addresses is a convenience only:
/// every one of them is editable, a source whose requirement is above this
/// client's level still gets refused, and the list says so rather than hiding it.
public enum OfficialIndex {
    /// The single comic index generated from the project's own collection. Still
    /// published for a reader who wants one list rather than three.
    public static let comic = "https://raw.githubusercontent.com/laincat/VeneraCat-Sources/main/compat/comic-index.json"

    // The three fixed addresses the vensrc publication keeps at its latest
    // release: curated main, extended, and the MOD list it maintains itself.

    public static let main = "https://github.com/laincat/vensrc/releases/latest/download/index.json"
    public static let extended = "https://github.com/laincat/vensrc/releases/latest/download/extended.json"
    public static let mods = "https://github.com/laincat/vensrc/releases/latest/download/mods.json"

    /// The video list the project's own collection publishes. It is a
    /// `vcvideo/1` document, not a comic index, so it has its own address rather
    /// than a track of the comic ones.
    public static let video = "https://raw.githubusercontent.com/laincat/VeneraCat-Sources/main/compat/vcvideo.json"
}
