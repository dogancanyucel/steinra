import Foundation
import Testing
@testable import PulseText

/// The About window's privacy paragraph names the one thing that goes online: Homebrew, from Update apps.
@Suite struct AboutWordsTests {
    init() { English.use() }

    @Test func privacyNamesHomebrewAsTheOnlyWayOnline() {
        let text = AboutWords.privacy(folder: "~/Library/Application Support/com.dogancanyucel.steinra")
        #expect(text.hasPrefix("Steinra makes no network connections."))
        #expect(text.contains("in ~/Library/Application Support/com.dogancanyucel.steinra"))
        // Update apps' Check for updates and Update run Homebrew, which downloads (DECISIONS 2026-12-05): a release that
        // said only "no network connections" would claim more than the app holds.
        #expect(text.hasSuffix("no crash reports. Only Homebrew goes online, and only when you press a button on the Update apps page."))
        #expect(!text.contains("\n"), "one paragraph, so the panel's links stay in view")
    }

    @Test func aFullWidthStopTakesNoSpace() {
        #expect(AboutWords.sentences("A.", "B.") == "A. B.")
        #expect(AboutWords.sentences("甲。", "乙。") == "甲。乙。")
    }
}
