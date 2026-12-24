import Foundation
import Testing
@testable import PulseCore
@testable import PulseText

/// The About window's privacy paragraph names both things that go online: Steinra's own updates and Homebrew.
@Suite struct AboutWordsTests {
    init() { English.use() }

    @Test func privacyNamesEveryWayOnline() {
        let text = AboutWords.privacy(folder: "~/Library/Application Support/com.dogancanyucel.steinra")
        #expect(text.hasPrefix("What Steinra measures and keeps — the minute log, alerts, disk scans, job times and weekly reports — stays on this Mac"))
        #expect(text.contains("in ~/Library/Application Support/com.dogancanyucel.steinra"))
        // Update apps' Check for updates and Update run Homebrew, which downloads (DECISIONS 2026-12-05), and Steinra fetches its
        // own updates (2026-12-22): a release that said only "no network connections" would claim more than the app holds.
        #expect(text.hasSuffix("no crash reports. Steinra goes online only to get its own updates from GitHub, which you can turn off in Settings. "
                + "Homebrew goes online only when you press a button on the Update apps page."))
        #expect(!text.contains("\n"), "one paragraph")
        // A developer's build never looks for its own updates and has no switch for them (T206).
        let own = AboutWords.privacy(folder: "~/x", updatesItself: false)
        #expect(own.hasSuffix("no crash reports. Only Homebrew goes online, and only when you press a button on the Update apps page.") && !own.contains("Settings"))
    }

    /// T206: the paragraph grew with every version until the studio's links were seen only by who scrolled.
    @Test func thePanelsLinksStandAboveTheParagraph() throws {
        let panel = try JobsRedrawTests.source("Sources/Pulse/AboutPanel.swift")
        let links = try #require(panel.range(of: "ThisApp.website")), text = try #require(panel.range(of: "AboutWords.privacy(folder: folder, updatesItself: SelfUpdater.shared.place != .developmentBuild)"))
        #expect(links.upperBound < text.lowerBound)
    }

    /// T206: Install now failed and the line went on saying the version waits for a quiet moment, as if nothing had been pressed.
    @Test func anInstallThatCameToNothingIsSaid() {
        var record = UpdateRecord()
        record.ready = .init(version: "0.1.7", bytes: 1, since: Date(timeIntervalSince1970: 0))
        #expect(UpdateWords.line(doing: nil, record: record) == "Version 0.1.7 is downloaded and waits for a quiet moment.")
        #expect(UpdateWords.line(doing: nil, record: record, notInstalled: true) == "Version 0.1.7 could not be installed this time. Press Install now to try again.")
        #expect(UpdateWords.line(doing: .installing("0.1.7"), record: record, notInstalled: true)?.contains("could not") == false, "it is being tried again")
        #expect(UpdateWords.line(doing: nil, record: record, notInstalled: true, diskFull: true)?.hasSuffix("try again. Not saved: the disk is full") == true, "T223: his press alone changes nothing")
        #expect(UpdateWords.line(doing: nil, record: record, diskFull: true) == "Version 0.1.7 is downloaded and waits for a quiet moment.")
        record.ready = nil
        #expect(UpdateWords.line(doing: nil, record: record, notInstalled: true) == nil && UpdateWords.button(record: record) == .check)
    }

    @Test func aFullWidthStopTakesNoSpace() {
        #expect(AboutWords.sentences("A.", "B.") == "A. B.")
        #expect(AboutWords.sentences("甲。", "乙。") == "甲。乙。")
    }
}
