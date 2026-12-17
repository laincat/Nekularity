/// Position in a work, independent of the order in which chapters were opened.
public enum ShelfProgress {
    public static func fraction(index: Int, count: Int?, within: Double) -> Double {
        let part = within.isFinite ? min(1, max(0, within)) : 0
        guard let count, count > 0 else { return part }
        return min(1, (Double(max(0, index)) + part) / Double(count))
    }

    public static func average(_ fractions: [Double]) -> Int {
        guard !fractions.isEmpty else { return 0 }
        let sum = fractions.reduce(0.0) { $0 + fraction(index: 0, count: nil, within: $1) }
        return Int((sum * 100 / Double(fractions.count)).rounded())
    }
}

extension ShelfHistory {
    public var workFraction: Double {
        if chapterPositionUnknown == true { return 0 }
        let single = chapterIndex == 0 && chapterID == nil && chapter == "阅读"
        if !isVideo && !single && (unitCount ?? 0) <= 0 { return 0 }
        let part: Double
        if isVideo {
            part = (duration ?? 0) > 0 ? Double(seconds ?? 0) / Double(max(1, duration ?? 0)) : 0
        } else if let pageCount, pageCount > 0, let page {
            part = Double(page) / Double(pageCount)
        } else {
            part = Double(percent ?? 0) / 100
        }
        return ShelfProgress.fraction(index: chapterIndex, count: unitCount, within: part)
    }
}
