import Foundation
import NekularityKit

/// Shared App-layer adapter for decoding and appending `VideoRoute` entries
/// against `ProfileStore.WatchlistSnapshot`. Kept independent of `TidePageLiveData`
/// so Video, Shelf, Widget and Tide consumers do not couple to the home projection.
enum WatchlistSnapshotCodec {
    /// Decodes a `WatchlistSnapshot` strictly. Never treats a corrupt snapshot
    /// or schema-mismatched JSON as an empty list.
    static func decode(_ snapshot: ProfileStore.WatchlistSnapshot) throws -> [VideoRoute] {
        if let reason = snapshot.error {
            throw CoreError(reason)
        }
        guard let data = snapshot.data else { return [] }
        do {
            return try JSONDecoder().decode([VideoRoute].self, from: data)
        } catch {
            throw CoreError("待看列表格式无效，未更改原文件。")
        }
    }

    /// Appends one `VideoRoute` via `JSONValue` so unknown fields on every other
    /// row stay byte-preserved. Rejects damaged or schema-mismatched snapshots
    /// before any write.
    static func appending(_ route: VideoRoute,
                          to snapshot: ProfileStore.WatchlistSnapshot) throws -> Data {
        _ = try decode(snapshot)
        var rows: [JSONValue]
        if let data = snapshot.data {
            guard let text = String(data: data, encoding: .utf8),
                  let parsed = try JSONValue.parse(text).array else {
                throw CoreError("待看列表格式无效，未更改原文件。")
            }
            rows = parsed
        } else {
            rows = []
        }
        let targetKey = route.key + "/" + route.id
        let alreadyPresent = rows.contains { row in
            guard case .string(let k)? = row["key"], case .string(let id)? = row["id"] else { return false }
            return k + "/" + id == targetKey
        }
        if !alreadyPresent {
            let encoded = try JSONEncoder().encode(route)
            guard let jsonText = String(data: encoded, encoding: .utf8) else {
                throw CoreError("待看条目编码失败。")
            }
            rows.insert(try JSONValue.parse(jsonText), at: 0)
        }
        return Data(JSONValue.array(rows).jsonText.utf8)
    }
}
