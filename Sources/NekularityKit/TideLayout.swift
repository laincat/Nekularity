/// Window geometry in points. Width is the proposed content width inside horizontal safe areas.
public struct TideLayout: Sendable, Equatable {
    public let width: Double
    public let height: Double
    public let accessible: Bool

    /// Resizable iPad windows draw traffic-light controls outside an UIKit safe
    /// area that shrinks to 10pt. Identify them with the real native window and
    /// screen bounds plus that reduced top inset. Full-screen scenes have matching
    /// bounds and a normal inset. Hosted Mac scenes explicitly report controls
    /// even when their inset is zero and do not depend on window geometry.
    public static func windowChromeClearance(topSafeArea: Double, hasWindowControls: Bool,
                                             isTablet: Bool,
                                             windowWidth: Double, windowHeight: Double,
                                             screenWidth: Double, screenHeight: Double) -> Double {
        // Hosted Mac windows explicitly report controls, so they still work if
        // geometry is temporarily unavailable. Other scenes need real bounds.
        if hasWindowControls { return max(0, 32 - max(0, topSafeArea)) }
        guard windowWidth > 0, windowHeight > 0, screenWidth > 0, screenHeight > 0 else { return 0 }
        let screen = max(screenWidth, screenHeight)
        let other = min(screenWidth, screenHeight)
        let windowLong = max(windowWidth, windowHeight)
        let windowShort = min(windowWidth, windowHeight)
        let matchesScreen = abs(windowLong - screen) <= 2 && abs(windowShort - other) <= 2
        let smallerThanScreen = !matchesScreen
        let floatingTabletWindow = isTablet && topSafeArea < 20 && smallerThanScreen
        guard floatingTabletWindow else { return 0 }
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
    /// Base size before Dynamic Type. Short landscape windows need room for actions.
    public var heroTitleSize: Double {
        if height < 500 { return 34 }
        if !hasRail { return min(60, max(43, width * 0.125)) }
        return min(96, width * (width >= 1100 ? 0.057 : 0.066))
    }

    /// The reference positions landscape art at 72% on a portrait masthead.
    /// Only shift the excess width, leaving ordinary posters and wide layouts centered.
    public func heroOffset(imageWidth: Double, imageHeight: Double, viewportWidth: Double) -> Double {
        guard !hasRail, imageWidth > imageHeight, imageHeight > 0, viewportWidth > 0 else { return 0 }
        return -0.22 * max(0, imageWidth - viewportWidth)
    }

    public var heroBottomInset: Double {
        if !hasRail { return height < 500 ? 12 : 28 }
        return masthead * (width >= 1100 ? 0.14 : 0.12)
    }

    public var masthead: Double {
        if height < 500 { return max(190, height * 0.66) }
        if width >= 1100 { return min(height * 0.69, 640, max(410, width * 0.36)) }
        if hasRail { return min(height * 0.69, 550, max(380, width * 0.47)) }
        return min(550, max(310, height * 0.55))
    }
}
