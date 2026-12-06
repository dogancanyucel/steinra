import Testing
@testable import PulseCore

/// The "still running — Quit" cards (T14): a card stays until its app has really quit.
@Suite struct QuitOffersTests {
    let docker = RunningApp(bundleID: "com.docker.docker", path: "/Applications/Docker.app", name: "Docker")
    let slack = RunningApp(bundleID: "com.tinyspeck.slackmacgap", path: "/Applications/Slack.app", name: "Slack")

    @Test func aRefusedQuitKeepsTheCardAndSaysWhy() {
        var q = QuitOffers()
        q.offer([docker, slack])
        #expect(q.asked(docker) == .asking("Docker"))
        #expect(q.apps == [docker, slack] && q.isQuitting(docker))
        let said = q.settled(docker, .stillOpen)
        #expect(q.apps == [docker, slack], "the card left although Docker is still open")
        #expect(!q.isQuitting(docker))
        #expect(said == .stillOpen("Docker"))
    }

    @Test func aQuitThatEndsTheAppRemovesOnlyItsCard() {
        var q = QuitOffers()
        q.offer([docker, slack])
        _ = q.asked(docker)
        #expect(q.settled(docker, .gone) == .quit("Docker"))
        #expect(q.apps == [slack] && q.quitting.isEmpty)
    }

    /// T58: an app that ended and was opened again by its helper keeps its card and is not reported as quit.
    @Test func anAppThatCameBackKeepsItsCardAndSaysSo() {
        var q = QuitOffers()
        q.offer([docker, slack])
        _ = q.asked(docker)
        #expect(q.settled(docker, .cameBack) == .cameBack("Docker"))
        #expect(q.apps == [docker, slack], "the card left although Docker runs again")
        #expect(!q.isQuitting(docker), "its Quit must answer again")
    }

    @Test func offeringTheSameAppTwiceShowsOneCard() {
        var q = QuitOffers()
        q.offer([docker])
        q.offer([docker, slack])
        #expect(q.apps == [docker, slack])
    }

    @Test func aRefreshDropsTheCardOfAnAppAlreadyGone() {
        var q = QuitOffers()
        q.offer([docker, slack])
        _ = q.asked(slack)
        q.keepOnly(running: [])
        #expect(q.apps == [slack], "Docker was quit by hand; Slack's answer is still out")
    }
}
