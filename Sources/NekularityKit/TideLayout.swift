/// Window geometry in points. Width is the proposed content width inside horizontal safe areas.
public struct TideLayout: Sendable, Equatable {
    public let width: Double
    public let height: Double
    public let accessible: Bool

    /// Windowed scenes can have traffic-light controls outside the UIKit safe
    /// area. Reserve titlebar clearance only when the scene reports those controls.
    public static func windowChromeClearance(topSafeArea: Double, hasWindowControls: Bool) -> Double {
        guard hasWindowControls else { return 0 }
        return max(0, 32 - max(0, topSafeArea))
    }

    public init(width: Double, height: Double, accessible: Bool = false) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.accessible = accessible
    }

    public var hasRail: Bool { width >= 620 && height >= (accessible ? 640 : 500) }
    public var homeRail: Double { hasRail ? (width >= 1100 ? 195 : 82) : 0 }
    public func shelfRail(_ requested: Double) -> Double {
        guard hasRail else { return 0 }
        return requested < 132 ? 82 : min(300, width - 380, max(166, requested))
    }
    public var inset: Double { hasRail ? width * (width < 1100 ? 0.04 : 0.035) : (width < 360 ? 12 : 20) }
    public var gap: Double { hasRail ? 17 : 11 }
    public func columns(rail: Double) -> Int {
        let content = max(0, width - (hasRail ? rail : 0) - 2 * inset)
        return columns(contentWidth: content)
    }
    public func columns(contentWidth: Double) -> Int {
        let minimum: Double = accessible ? 254 : (hasRail || contentWidth >= 460 ? 142 : 94)
        return max(1, Int((contentWidth + gap) / (minimum + gap)))
    }
    public var masthead: Double {
        if height < 500 { return max(190, height * 0.66) }
        if width >= 1100 { return min(height * 0.69, 640, max(410, width * 0.36)) }
        if hasRail { return min(height * 0.69, 550, max(380, width * 0.47)) }
        return min(550, max(310, height * 0.55))
    }
}
