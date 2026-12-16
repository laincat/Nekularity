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

    @Test func desktopWindowControlsReserveTopClearance() {
        #expect(TideLayout.windowChromeClearance(topSafeArea: 0, hasWindowControls: true) == 32)
        #expect(TideLayout.windowChromeClearance(topSafeArea: 24, hasWindowControls: true) == 8)
        #expect(TideLayout.windowChromeClearance(topSafeArea: 47, hasWindowControls: true) == 0)
        #expect(TideLayout.windowChromeClearance(topSafeArea: 24, hasWindowControls: false) == 0)
        #expect(TideLayout.windowChromeClearance(topSafeArea: 0, hasWindowControls: false) == 0)
        #expect(TideLayout.windowChromeClearance(topSafeArea: 59, hasWindowControls: false) == 0)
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
