import Foundation
import Testing
@testable import PulseText

/// T51 Settings on Windows: the language list, what its first choice says on each system, and the stored pick.
@Suite(.serialized) struct LanguageMenuTests {
    init() { English.use() }

    @Test func followingTheSystemComesFirstThenEveryLanguageSpoken() {
        let choices = LanguageMenu.choices
        #expect(choices.first == .some(nil))
        #expect(choices.count == Language.offered.count + 1)
        #expect(Array(choices.dropFirst()) == Language.offered.map(Optional.some))
    }

    @Test func theFirstChoiceNamesItsOwnSystem() {
        let name = Language.mac.ownName
        #expect(LanguageMenu.title(nil, host: .windows) == "Same as Windows — \(name)")
        #expect(LanguageMenu.title(nil, host: .mac) == "Same as the Mac — \(name)")
        #expect(LanguageMenu.title(.de, host: .windows) == Language.de.ownName)
    }

    @Test func aPickIsStoredAndReadBack() {
        #expect(LanguageMenu.stored(.tr) == "tr")
        #expect(LanguageMenu.choice(stored: "tr") == .tr)
        #expect(LanguageMenu.choice(stored: LanguageMenu.stored(.zhHant)) == .zhHant)
    }

    @Test func noPickFollowsTheSystem() {
        #expect(LanguageMenu.stored(nil) == "")
        #expect(LanguageMenu.choice(stored: "") == nil)
        #expect(LanguageMenu.choice(stored: nil) == nil)
        #expect(LanguageMenu.choice(stored: "xx") == nil)
    }

    @Test func columnsFitTheWidthAndNeverDropToZero() {
        #expect(LanguageMenu.columns(width: 592, minimum: 180, gap: 8) == 3)
        #expect(LanguageMenu.columns(width: 380, minimum: 180, gap: 8) == 2)
        #expect(LanguageMenu.columns(width: 100, minimum: 180, gap: 8) == 1)
    }
}
