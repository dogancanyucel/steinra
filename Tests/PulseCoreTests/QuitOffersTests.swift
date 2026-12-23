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

    /// T242: every Unreal version has the same bundle id. Quit on the idle 5.8's card closed the 5.9 a job ran in too, and only one of the two had a card.
    @Test func twoVersionsWithOneIDAreTwoCards() {
        let old = RunningApp(bundleID: "com.epicgames.UnrealEditor", path: "/UE_5.8/UnrealEditor.app", name: "UnrealEditor 5.8")
        let new = RunningApp(bundleID: old.bundleID, path: "/UE_5.9/UnrealEditor.app", name: "UnrealEditor 5.9")
        var q = QuitOffers()
        q.offer([old, new])
        #expect(q.apps == [old, new])
        _ = q.asked(old)
        #expect(q.isQuitting(old) && !q.isQuitting(new))
        q.keepOnly(running: [old])
        #expect(q.apps == [old], "the other one was quit by hand")
        q.offer([new])
        _ = q.settled(old, .gone)
        #expect(q.apps == [new] && q.quitting.isEmpty)
    }

    /// Both cards read "UnrealEditor": which one a Quit closes stood on neither.
    @Test func twoCardsOfOneNameSayWhereEachLies() {
        let old = RunningApp(bundleID: "com.epicgames.UnrealEditor", path: "/UE_5.8/UnrealEditor.app", name: "UnrealEditor"), new = RunningApp(bundleID: old.bundleID, path: "/UE_5.9/UnrealEditor.app", name: "UnrealEditor")
        var q = QuitOffers()
        q.offer([old, docker])
        #expect(q.place(of: old) == nil && q.place(of: docker) == nil)
        q.offer([new])
        #expect(q.place(of: old) == old.path && q.place(of: new) == new.path && q.place(of: docker) == nil)
    }

    @Test func aRefreshDropsTheCardOfAnAppAlreadyGone() {
        var q = QuitOffers()
        q.offer([docker, slack])
        _ = q.asked(slack)
        q.keepOnly(running: [])
        #expect(q.apps == [slack], "Docker was quit by hand; Slack's answer is still out")
    }
}
