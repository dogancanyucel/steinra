import Testing
@testable import PulseCore

@Suite struct PageScrollTests {
    @Test func aPageThatGrewShorterComesBackIntoView() {
        // Settings scrolled 1,400 pt down its open language list; closed, the page is 520 pt in a 700 pt view.
        #expect(PageScroll.clamped(1_400, content: 520, view: 700) == 0)
        #expect(PageScroll.clamped(1_400, content: 1_500, view: 700) == 800)
    }

    @Test func scrollStaysBetweenTheTopAndTheEnd() {
        #expect(PageScroll.clamped(-30, content: 2_000, view: 700) == 0)
        #expect(PageScroll.clamped(300, content: 2_000, view: 700) == 300)
        #expect(PageScroll.clamped(5_000, content: 2_000, view: 700) == 1_300)
    }
}
