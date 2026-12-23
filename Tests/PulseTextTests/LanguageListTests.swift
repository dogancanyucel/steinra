import Foundation
import Testing
@testable import PulseText

/// The 106 interface languages are the shared brain's list (PATTERNS §8), in its order and with its labels, and the app
/// speaks only the ones it has whole (owner, 2026-11-14, DECISIONS).
@Suite struct LanguageListTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    static func list(at url: URL) throws -> [(code: String, label: String)] {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let languages = try #require(json?["languages"] as? [[String: String]])
        return languages.map { ($0["code"] ?? "", $0["label"] ?? "") }
    }

    @Test func theLanguagesAreTheSharedListInItsOrder() throws {
        let shared = try Self.list(at: Self.repo.appendingPathComponent("shared-vectors/app-languages.json"))
        #expect(shared.count == 106)
        #expect(Language.allCases.map(\.rawValue) == shared.map(\.code))
        #expect(Language.allCases.map(\.label) == shared.map(\.label))
    }

    static let sharedBrainList = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Desktop/Projects/shared-brain/lists/app-languages.json")

    /// The repository's copy is the maintainer's shared list. Runs only where that folder exists: a public clone has
    /// no such folder and skips it, while the maintainer's suite counts skipped tests and must show 0 there.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: sharedBrainList.path),
                   "the maintainer's shared language list is not on this machine"))
    func theCopyIsTheSharedBrainsList() throws {
        #expect(try Data(contentsOf: Self.repo.appendingPathComponent("shared-vectors/app-languages.json"))
                == Data(contentsOf: Self.sharedBrainList), "the shared list changed: copy it into shared-vectors")
    }

    @Test func englishIsSpokenAndTheOfferedRunInTheListsOrder() {
        #expect(Language.offered.contains(.en))
        #expect(Language.offered == Language.allCases.filter(Language.offered.contains))
    }

    /// The Mac's list is matched onto what Steinra speaks, never onto a language with no words yet.
    @Test func theMacsLanguagesMatchOnlyWhatIsSpoken() {
        let unspoken = Language.allCases.last { !Language.offered.contains($0) && $0 != .enGB }
        if let unspoken {
            #expect(Language.resolve(from: [unspoken.rawValue]) == .en)
            #expect(Language.forced(by: ["STEINRA_LANGUAGE": unspoken.rawValue]) == nil)
        }
        #expect(Language.resolve(from: ["xx-YY"]) == .en)
        #expect(Language.forced(by: ["STEINRA_LANGUAGE": "EN"]) == .en)
        #expect(Language.forced(by: [:]) == nil)
    }

    /// shared-brain §8's matching rules, over every language of the list.
    @Test func theSharedMatchingRules() {
        let all = Language.allCases
        #expect(Language.match("zh-Hans-CN", among: all) == .zhHans)
        #expect(Language.match("zh-Hant-TW", among: all) == .zhHant)
        #expect(Language.match("zh-TW", among: all) == .zhHant)
        #expect(Language.match("zh-HK", among: all) == .zhHant)
        #expect(Language.match("zh-CN", among: all) == .zhHans)
        #expect(Language.match("zh", among: all) == .zhHans)
        #expect(Language.match("yue", among: all) == .zhHant)
        #expect(Language.match("no", among: all) == .nb)
        #expect(Language.match("nn-NO", among: all) == .nb)
        #expect(Language.match("de-AT", among: all) == .de)
        #expect(Language.match("pt-BR", among: all) == .pt)
        #expect(Language.match("en-US", among: all) == .en)
        #expect(Language.match("en-AU", among: all) == .enGB, "Australia reads British, as Apple picks it")
        #expect(Language.match("fil-PH", among: all) == .fil)
        #expect(Language.match("", among: all) == nil)
    }

    /// The owner's pick wins over the Mac; the environment wins over both; an unspoken pick is never kept.
    @Test func theOrderOfChoice() {
        #expect(Language.chosen(choice: nil, environment: [:], system: ["en-US"]) == .en)
        #expect(Language.chosen(choice: .en, environment: [:], system: ["xx"]) == .en)
        #expect(Language.chosen(choice: nil, environment: ["STEINRA_LANGUAGE": "en"], system: ["xx"]) == .en)
    }

    /// T206: a language given to Steinra in System Settings changed its menus and not its pages.
    @Test func theLanguageMacOSKeepsForSteinraIsThePick() {
        #expect(Language.startingPick(kept: nil, list: ["de-PL"]) == .de)
        #expect(Language.startingPick(kept: .de, list: ["fr-FR", "de"]) == .fr, "set after Steinra wrote its own pick there")
        #expect(Language.startingPick(kept: .fr, list: nil) == nil && Language.startingPick(kept: .fr, list: []) == nil, "he took Steinra out of that list: the Mac's again")
        #expect(Language.startingPick(kept: .fr, list: ["xx-YY", "de"]) == .fr, "one Steinra does not speak leaves its own pick")
        #expect(Language.startingPick(kept: nil, list: nil) == nil && Language.startingPick(kept: nil, list: ["xx"]) == nil)
        // Steinra writes its pick there as its code: each must come back as itself at the next start.
        let changed = Language.offered.filter { Language.startingPick(kept: $0, list: [$0.rawValue]) != $0 }
        #expect(changed.isEmpty, "\(changed.map(\.rawValue))")
    }

    /// T53: every sentence asked `chosen`, which reads the whole environment and the global defaults — 9 % of History's
    /// busy time. A thousand sentences resolve the language once; a new pick is resolved again, at once.
    @Test func sentencesDoNotResolveTheLanguageAgain() {
        var pick = Language.Pick()
        var asked: [Language?] = []
        func resolve(_ choice: Language?) -> Language { asked.append(choice); return choice ?? .en }
        for _ in 0..<1000 { #expect(pick.current(resolve: resolve) == .en) }
        #expect(asked.count == 1)
        pick.pick(.de)
        #expect(pick.current(resolve: resolve) == .de)
        #expect(pick.current(resolve: resolve) == .de)
        #expect(asked == [nil, .de])
    }

    @Test func rightToLeftComesFromFoundation() throws {
        let rtl = Language.allCases.filter(\.writesRightToLeft).map(\.rawValue).sorted()
        #expect(rtl == ["ar", "fa", "he", "sd", "ug", "ur", "yi"])
        // strings.py's arrow rule keeps its own copy of the set (a script cannot ask Foundation); the two must agree.
        let script = try String(contentsOf: Self.repo.appendingPathComponent("scripts/strings.py"), encoding: .utf8)
        #expect(script.contains("RIGHT_TO_LEFT = {" + rtl.map { "\"\($0)\"" }.joined(separator: ", ") + "}"))
    }
}
