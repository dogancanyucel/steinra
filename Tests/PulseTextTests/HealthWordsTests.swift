import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// T33: what the health check's rows say. An unread fact says so, never the healthy sentence.
@Suite(.serialized) struct HealthWordsTests {
    init() { English.use() }

    @Test func unreadFactsSayTheyWereNotRead() {
        #expect(HealthWords.smart(nil) == "Could not be read.")
        #expect(HealthWords.backup(nil, now: Date()) == "Could not be read.")
        #expect(HealthWords.updates(nil) == "macOS's last update check could not be read.")
        #expect(HealthWords.battery(needsService: nil, health: nil, cycles: nil, designCycles: nil) == "Could not be read.")
        #expect(HealthWords.login(apps: nil, helpers: 7) == "Apps: — · Helpers: 7")
    }

    @Test func backupSaysWhenItIsOld() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        #expect(HealthWords.backup(.notSetUp, now: now).hasPrefix("Time Machine is not set up"))
        #expect(HealthWords.backup(.last(now.addingTimeInterval(-86_400)), now: now).hasPrefix("Last Time Machine backup: "))
        #expect(!HealthWords.backup(.last(now.addingTimeInterval(-86_400)), now: now).contains("days ago"))
        #expect(HealthWords.backup(.last(now.addingTimeInterval(-20 * 86_400)), now: now).hasSuffix("more than 10 days ago."))
    }

    @Test func updatesNameWhatIsWaitingAndWhatIsOnlyOffered() {
        let u = HealthCheck.Updates(waiting: ["Safari", "macOS Tahoe 26.7.3"], upgrades: ["macOS 27.2.1"], checked: nil)
        #expect(HealthWords.updates(u) == "Waiting: Safari and macOS Tahoe 26.7.3\nAlso offered, not required: macOS 27.2.1")
        #expect(HealthWords.updates(.init(waiting: [], upgrades: [], checked: nil)) == "No update is waiting.")
    }

    @Test func batteryGivesMacOSVerdictThenTheNumbers() {
        #expect(HealthWords.battery(needsService: false, health: 100, cycles: 13, designCycles: 1000)
                == "macOS reports the battery as normal.\nhealth 100% · cycles: 13 of 1,000")
        #expect(HealthWords.battery(needsService: true, health: 79, cycles: nil, designCycles: nil)
                == "macOS recommends service for the battery.\nhealth 79%")
    }

    @Test func summaryCountsOnlyWhatNeedsAttention() {
        #expect(HealthWords.summary(attention: 0) == "Nothing needs your attention.")
        #expect(HealthWords.summary(attention: 2) == "Needs your attention: 2")
        #expect(HealthWords.status(.info) == nil)
        #expect(HealthWords.status(.unknown) == "Not known")
    }

    @Test func appStoreRowSaysTheCountOrThatItWasNotRead() {
        #expect(HealthWords.appStore(nil) == "The App Store's update count could not be read.")
        #expect(HealthWords.appStore(.init(waiting: 0, checked: nil)) == "No update is waiting.")
        #expect(HealthWords.appStore(.init(waiting: 4, checked: nil)) == "Waiting in the App Store: 4")
    }

    @Test func homebrewRowListsEightNamesThenACountAndTheCommand() {
        let names = (1...11).map { "p\($0)" }
        let text = HealthWords.homebrew(.outdated(names))
        #expect(text.hasPrefix("Out of date: 11 — p1, p2, p3, p4, p5, p6, p7, and p8 +3\n"))
        #expect(text.hasSuffix("run it yourself: brew upgrade"))
        #expect(HealthWords.homebrew(.outdated([])) == "No update is waiting.")
        #expect(HealthWords.homebrew(.listMissing).contains("run brew update once"))
        #expect(HealthWords.homebrew(nil) == "Could not be read.")
    }

    @Test func supportRowSaysWhetherFixesLikelyContinueAndWhereToMove() {
        let current = UpdateChannels.Support(running: 26, newest: 27)
        #expect(HealthWords.support(current, upgrades: ["macOS 27.2.1"])
                == "macOS 26 still gets security fixes: Apple usually fixes the newest macOS and the two before it.\nThis Mac can move to macOS 27.2.1.")
        let ended = UpdateChannels.Support(running: 23, newest: 27)
        #expect(HealthWords.support(ended, upgrades: [])
                == "The newest is macOS 27; Apple has likely stopped security fixes for macOS 23.\nmacOS offers no newer version for this Mac; keep your browser up to date.")
        #expect(HealthWords.support(current, upgrades: []).components(separatedBy: "\n").count == 1)
    }
}
