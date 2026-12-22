import Foundation

/// Selects the shelf at app startup. Only Debug UI tests have a reason to
/// choose a different file inside the active profile.
public enum ShelfLaunch {
    public static func filename(environment: () -> [String: String] = { ProcessInfo.processInfo.environment }) -> String {
        #if DEBUG
        let prefixes = ["search-", "tide-", "discover-", "uitest-resume-", "uitest-hls30-", "interface-"]
        if let name = environment()["NK_SHELF_FILE"], let prefix = prefixes.first(where: { name.hasPrefix($0) }),
           name.hasSuffix(".json"), name.utf8.count == prefix.utf8.count + 36 + 5 {
            let raw = String(name.dropFirst(prefix.count).dropLast(5))
            if let id = UUID(uuidString: raw), id.uuidString == raw.uppercased() { return name }
        }
        #endif
        return "shelf.json"
    }
}
