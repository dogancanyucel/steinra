import Foundation
import Testing

/// T277: the slow card's Quit answers on Overview for a minute. The time of an answer whose place another page's had taken stayed behind, and the next answer there was wiped by the walk after it.
@Suite struct StuckAnswerTests {
    @Test func onlyItsOwnAnswerLeavesWithItsMinute() throws {
        let walk = try GamerFramePressTests.body("StuckReporters.swift", of: "observeStuck")
        let over = try #require(walk.range(of: "if let news = stuckNews, news.isOver(isStopping: { _ in false }) {\n        stuckNews = nil\n"), "its time ends whatever page shows an answer")
        #expect(walk[over.upperBound...].contains("if pageMessagePage == .overview, pageMessage == news.text { (pageMessage, changed) = (nil, true) }"), "another answer stays")
        #expect(try GamerFramePressTests.body("StuckReporters.swift", of: "quitStuck").contains("stuckNews = pageMessage.map { PageNews($0) }"))
    }
}
