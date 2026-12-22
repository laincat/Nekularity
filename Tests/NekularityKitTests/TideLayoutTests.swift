import Testing
@testable import NekularityKit

@Suite struct TideLayoutTests {
    @Test func smallAndLargePhones() {
        for (width, height) in [(360, 780), (375, 667), (375, 812), (390, 844), (393, 852),
                                (402, 874), (414, 896), (420, 912), (428, 926), (430, 932), (440, 956)] {
            let portrait = TideLayout(width: Double(width), height: Double(height))
            #expect(!portrait.hasRail)
            #expect(portrait.columns(rail: 0) == 3)
            #expect(portrait.masthead < Double(height) - 240)
            let landscape = TideLayout(width: Double(height), height: Double(width))
            #expect(!landscape.hasRail)
            #expect(landscape.masthead <= Double(width) * 0.7)
        }
        #expect(TideLayout(width: 393, height: 852).masthead.rounded() == 469)
        #expect(TideLayout(width: 375, height: 667, accessible: true).columns(rail: 0) == 1)
    }

    @Test func onlyNarrowLandscapeArtMovesToTheReferenceFocus() {
        let phone = TideLayout(width: 393, height: 852)
        let height = phone.masthead
        let width = height * 1600 / 900
        let shift = phone.heroOffset(imageWidth: width, imageHeight: height, viewportWidth: 393)
        let lighthouse = 1150 * height / 900 - (width - 393) / 2 + shift
        #expect(abs(lighthouse - 280) < 3)
        #expect(phone.heroOffset(imageWidth: 393, imageHeight: 557, viewportWidth: 393) == 0)
        #expect(phone.heroOffset(imageWidth: 440, imageHeight: 520, viewportWidth: 393) == 0)
        let pad = TideLayout(width: 1376, height: 1032)
        #expect(pad.heroOffset(imageWidth: 1600, imageHeight: 900, viewportWidth: 1181) == 0)
    }

    @Test func mastheadTypographyFollowsAvailableWindow() {
        let m5 = TideLayout(width: 1376, height: 1032)
        #expect(abs(m5.heroTitleSize - 78.432) < 0.001)
        #expect(abs(m5.heroBottomInset - 69.3504) < 0.001)
        let portrait = TideLayout(width: 1032, height: 1376)
        #expect(abs(portrait.heroTitleSize - 68.112) < 0.001)
        #expect(portrait.heroBottomInset == portrait.masthead * 0.12)
        #expect(TideLayout(width: 375, height: 600).heroTitleSize == 46.875)
        #expect(TideLayout(width: 621, height: 531).heroTitleSize == 621 * 0.066)
        #expect(TideLayout(width: 852, height: 393).heroTitleSize == 34)
    }

    @Test func tabletAndSplitWindows() {
        for (width, height, home, open, closed) in [(1024, 768, 82, 4, 5), (1376, 1032, 195, 6, 7)] {
            let layout = TideLayout(width: Double(width), height: Double(height))
            #expect(layout.homeRail == Double(home))
            #expect(layout.columns(rail: layout.shelfRail(195)) == open)
            #expect(layout.columns(rail: layout.shelfRail(82)) == closed)
        }
        #expect(TideLayout(width: 1376, height: 1032).masthead.rounded() == 495)
        #expect(!TideLayout(width: 619, height: 810).hasRail)
        #expect(TideLayout(width: 620, height: 810).hasRail)
        #expect(!TideLayout(width: 768, height: 499).hasRail)
        #expect(TideLayout(width: 768, height: 500).hasRail)
        #expect(TideLayout(width: 1099, height: 810).homeRail == 82)
        #expect(TideLayout(width: 1100, height: 810).homeRail == 195)
    }

    @Test func railBoundariesAtRegularSize() {
        #expect(!TideLayout(width: 619, height: 499).hasRail)
        #expect(!TideLayout(width: 619, height: 500).hasRail)
        #expect(!TideLayout(width: 619, height: 639).hasRail)
        #expect(!TideLayout(width: 619, height: 640).hasRail)
        #expect(!TideLayout(width: 620, height: 499).hasRail)
        #expect(TideLayout(width: 620, height: 500).hasRail)
        #expect(TideLayout(width: 620, height: 639).hasRail)
        #expect(TideLayout(width: 620, height: 640).hasRail)
    }

    @Test func railBoundariesAtAccessibilitySize() {
        #expect(!TideLayout(width: 619, height: 499, accessible: true).hasRail)
        #expect(!TideLayout(width: 619, height: 500, accessible: true).hasRail)
        #expect(!TideLayout(width: 619, height: 639, accessible: true).hasRail)
        #expect(!TideLayout(width: 619, height: 640, accessible: true).hasRail)
        #expect(!TideLayout(width: 620, height: 499, accessible: true).hasRail)
        #expect(!TideLayout(width: 620, height: 500, accessible: true).hasRail)
        #expect(!TideLayout(width: 620, height: 639, accessible: true).hasRail)
        #expect(TideLayout(width: 620, height: 640, accessible: true).hasRail)
    }

    @Test func desktopWindowControlsReserveTopClearance() {
        func inset(_ safe: Double, controls: Bool = false, tablet: Bool = true,
                   _ width: Double, _ height: Double, _ screenWidth: Double = 1376, _ screenHeight: Double = 1032) -> Double {
            TideLayout.windowChromeClearance(topSafeArea: safe, hasWindowControls: controls, isTablet: tablet,
                                             windowWidth: width, windowHeight: height,
                                             screenWidth: screenWidth, screenHeight: screenHeight)
        }
        // Observed M5 floating windows: real native bounds differ from screen and safeTop=10.
        #expect(inset(10, 375, 600) == 22)
        #expect(inset(10, 621, 531) == 22)
        #expect(inset(24, 678, 1024) == 0) // reduced-size split window with normal status inset is untouched
        #expect(inset(10, 375, 600, 0, 0) == 0)
        #expect(inset(10, 0, 0) == 0)
        // Full-screen portrait and landscape match the screen and keep their native safe area.
        #expect(inset(32, 1376, 1032) == 0)
        #expect(inset(32, 1032, 1376) == 0)
        #expect(inset(10, 1376, 1032) == 0)
        #expect(inset(10, 1032, 1376) == 0)
        #expect(inset(32, 744, 1133, 744, 1133) == 0)
        // Phone idioms and full-screen Duo matches never receive tablet window clearance.
        #expect(inset(10, tablet: false, 382, 678, 466, 678) == 0)
        #expect(inset(10, tablet: false, 375, 600) == 0)
        #expect(inset(24, 375, 600) == 0)
        #expect(inset(0, controls: true, 0, 0) == 32) // explicit Mac signal does not need scene geometry
        #expect(inset(0, controls: true, 375, 600) == 32)
        #expect(inset(24, controls: true, 1376, 1032) == 8)
        #expect(inset(47, controls: true, 1376, 1032) == 0)
    }

    @Test func foldAndRotateAcrossSystemInsets() {
        let folded = TideLayout(width: 466 - 84, height: 678)
        #expect(!folded.hasRail)
        #expect(folded.columns(rail: 0) == 3)
        #expect(!TideLayout(width: 678, height: 466).hasRail)
        let vertical = TideLayout(width: 669, height: 951)
        #expect(vertical.columns(rail: 195) == 2)
        #expect(vertical.columns(rail: 82) == 3)
        let open = TideLayout(width: 951, height: 669)
        #expect(open.columns(rail: 195) == 4)
        #expect(open.columns(rail: 82) == 5)
        // The same scene can lose space to system controls after tab layout.
        let safeContent = 951.0 - 84 - 195 - 2 * open.inset
        #expect(open.columns(contentWidth: safeContent) == 3)
        #expect(open.columns(contentWidth: safeContent + 113) == 4)
        #expect(TideLayout(width: 951 - 84, height: 669).columns(rail: 195) == 3)
    }

    @Test func continuousResizeProtectsContent() {
        for width in 320...1440 {
            let layout = TideLayout(width: Double(width), height: 780)
            for request: Double in [0, 131, 132, 195, 300, 500] {
                let rail = layout.shelfRail(request)
                let columns = layout.columns(rail: rail)
                let available = Double(width) - rail - 2 * layout.inset - Double(columns - 1) * layout.gap
                #expect(columns >= 1)
                #expect(available >= Double(columns) * 94)
                #expect(rail <= 300)
                #expect(layout.hasRail || rail == 0)
            }
        }
    }
}
