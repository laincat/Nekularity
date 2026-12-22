/// Reinsert only missing items next to an original survivor, leaving newer
/// metadata and additions in place. New novels and videos arrive at the front.
public enum ShelfUndo {
    /// A receipt owns the ticket. Stores keep only the latest live removal
    /// for each missing item, so discarding an undo does not retain its data.
    final class Ticket: Sendable {}

    struct Tickets {
        private struct Reference { weak var ticket: Ticket? }
        private var latest: [String: Reference] = [:]

        mutating func record(_ keys: [String], ticket: Ticket) {
            latest = latest.filter { $0.value.ticket != nil }
            for key in keys { latest[key] = Reference(ticket: ticket) }
        }

        func accepts(_ key: String, ticket: Ticket) -> Bool { latest[key]?.ticket === ticket }
        mutating func invalidate(_ key: String) { latest[key] = nil }
    }

    public struct RetryOrder {
        private var blocked: Set<Kind> = []
        public enum Kind: Hashable { case comics, novels, videos }
        public init() {}
        public mutating func attempt(_ kind: Kind, _ work: () throws -> Void) -> (any Error)? {
            guard !blocked.contains(kind) else { return nil }
            do { try work(); return nil }
            catch { blocked.insert(kind); return error }
        }
    }

    public static func restore<Item>(original: [String], removed: [Item], current: [Item],
                                     additionsAtFront: Bool, key: (Item) -> String) -> [Item] {
        let selected = Set(removed.map(key))
        let present = Set(current.map(key))
        var missing: [String: Item] = [:]
        for item in removed where !present.contains(key(item)) { missing[key(item)] = item }
        var before: [String: [Item]] = [:]
        var pending: [Item] = []
        var last: String?
        for id in original {
            if let item = missing.removeValue(forKey: id) { pending.append(item) }
            if !selected.contains(id), present.contains(id) {
                before[id] = pending
                pending = []
                last = id
            }
        }
        guard let last else { return additionsAtFront ? current + pending : pending + current }
        var result: [Item] = []
        for item in current {
            let id = key(item)
            result += before.removeValue(forKey: id) ?? []
            result.append(item)
            if id == last { result += pending; pending = [] }
        }
        return result
    }
}
