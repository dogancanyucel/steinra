import Foundation
import Testing
#if canImport(PulseProbes)
import PulseProbes
#endif
import PulseCore
@testable import PulseText

/// Every sentence in every offered language (owner, 2026-11-14: the picker lists only languages whose every sentence is
/// translated — a missing translation fails here, never shows English on a translated screen).
@Suite(.serialized) struct CatalogTests {
    static let folder = LanguageListTests.repo.appendingPathComponent("Resources/Strings")

    init() { Strings.directory = Self.folder }

    static func file(_ name: String) throws -> [String: String] {
        let data = try Data(contentsOf: folder.appendingPathComponent(name + ".json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: String], "\(name).json is not flat")
    }

    /// en.json's keys in their order — the order is the file's, so read it as text, not as a dictionary.
    static func englishKeys() throws -> [String] {
        let text = try String(contentsOf: folder.appendingPathComponent("en.json"), encoding: .utf8)
        return text.matches(of: /\n  "([A-Za-z0-9]+)":/).map { String($0.output.1) }
    }

    @Test func theKeysAreEnglishsInItsOrder() throws {
        let keys = try Self.englishKeys()
        #expect(keys.count == (try Self.file("en")).count, "a key twice in en.json, or not on its own line")
        #expect(StringKey.allCases.map(\.rawValue) == keys, "run python3 -I scripts/strings.py keys")
    }

    /// A count never stands in front of a word in English (`Strings`' own rule: 106 languages inflect a noun by its
    /// number): "Disable 1 background items?", "In use: 1 files" and "1 of them need" showed where one was enough. A
    /// sentence whose caller passes only 2 or more says so in its translator note; "{count} of {n}" and "{count} of
    /// your …" stand as values.
    @Test func noCountStandsInFrontOfAWordInEnglish() throws {
        let english = try Self.file("en"), notes = try Self.file("notes")
        let faults = english.filter { key, sentence in
            sentence.contains(/\{count\} (?!of \{|of your )[^\W\d_]/) && notes[key]?.contains("{count} is 2 or more") != true
        }.keys.sorted()
        #expect(faults == [], "write the count as a value (\"Files: {count}\"), or note \"{count} is 2 or more\" when the caller ensures it")
    }

    /// The app's name has one source, `ThisApp.name`, and a sentence passes it as {app}: six sentences typed "Steinra"
    /// in every language, and in six languages an ending glued to it ("Steinra-ի", "Steinra를") slipped past the rule
    /// that refuses one after {app} (T113 part 14, 2026-12-06).
    @Test func noSentenceTypesTheAppsName() throws {
        var typed: [String] = []
        for language in Language.offered {
            for (key, sentence) in try Self.file(language.rawValue) where sentence.contains(ThisApp.name) {
                typed.append("\(language.rawValue).\(key)")
            }
        }
        #expect(typed.isEmpty, "write {app} and pass ThisApp.name: \(typed.count) sentences, first \(typed.sorted().prefix(6))")
    }

    @Test func everyOfferedLanguageHasEverySentenceWithEnglishsArguments() throws {
        let english = try Self.file("en")
        for language in Language.offered where language != .en {
            let own = try Self.file(language.rawValue)
            #expect(Set(own.keys).subtracting(english.keys).isEmpty, "\(language.rawValue): a key English lacks")
            if language.base == language {
                let missing = Set(english.keys).subtracting(own.keys)
                #expect(missing.isEmpty, "\(language.rawValue) misses \(missing.sorted().prefix(5))")
            }
            for (key, sentence) in own {
                #expect(!sentence.trimmingCharacters(in: .whitespaces).isEmpty, "\(language.rawValue).\(key) is empty")
                #expect(Strings.argumentNames(in: sentence) == Strings.argumentNames(in: english[key] ?? ""),
                        "\(language.rawValue).\(key) changes the {names}")
            }
        }
    }

    /// A catalog file is English, an offered language, or the translators' notes — a complete one not offered, or a
    /// partial one committed, is neither.
    @Test func everyCatalogFileIsOffered() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: Self.folder.path)
            .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }
        #expect(Set(names) == Set(Language.offered.map(\.rawValue) + ["notes"]))
        let english = try Self.file("en")
        let notes = try Self.file("notes")
        #expect(Set(notes.keys).subtracting(english.keys).isEmpty, "a note for a sentence that is gone")
    }

    @Test func aMissingSentenceFallsBackToEnglishAndNeverToNothing() throws {
        #expect(Strings.text(.languageTitle, language: .en) == "Language")
        // A real partial catalog: British English holds only what it spells its own way, so the rest reads English's.
        #expect(try Self.file("en-GB")["languageTitle"] == nil)
        #expect(Strings.text(.languageTitle, language: .enGB) == "Language")
        // A catalog missing or broken on disk reads as empty (`Strings.read`); every language now has a file, so the
        // chain is handed that state directly.
        let english = ["languageTitle": "Language"]
        #expect(Strings.pick("languageTitle", own: [:], base: [:], english: english) == "Language")
        #expect(Strings.pick("languageTitle", own: [:], base: ["languageTitle": "Wika"], english: english) == "Wika")
        #expect(Strings.pick("languageTitle", own: ["languageTitle": "Èdè"], base: [:], english: english) == "Èdè")
        #expect(Strings.pick("languageTitle", own: [:], base: [:], english: [:]) == "languageTitle")
        #expect(Strings.format(.languageMac, ["language": "Deutsch"], language: .en) == "Same as the Mac — Deutsch")
    }

    /// A partial catalog leans on a complete one: Tagalog shows Filipino's sentences, not English's.
    @Test func tagalogReadsFilipinosSentences() throws {
        let filipino = try Self.file("fil")
        #expect(Strings.text(.commonCancel, language: .tl) == filipino["commonCancel"])
        #expect(Strings.text(.commonCancel, language: .tl) != Strings.text(.commonCancel, language: .en))
        for language in Language.offered where language.base != language {
            #expect(language.base.base == language.base, "\(language.rawValue)'s base is itself partial")
            #expect(Language.offered.contains(language.base), "\(language.rawValue)'s base is not offered")
        }
    }

    // These two run Python from /usr/bin and wait through PulseProbes' Subprocess: Mac tooling, run by the Mac's suite
    // (on Windows the catalogs are the same files, read by the tests above; check-all runs there in CatalogRulesTests).
    #if canImport(PulseProbes)
    /// The app reads what `strings.py bundle` really writes (T38): every catalog packed, none left plain, and each one
    /// unpacking to exactly the repository's sentences, less those only Windows' sources name — Python's xz and Apple's
    /// `.lzma` must agree, so the real writer runs here rather than a Swift copy of it.
    @Test func theBundledCatalogsUnpackToTheRepositorysSentences() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("catalogs-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let resources = app.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleName": "Steinra"], format: .xml,
                                                      options: 0)
        try info.write(to: app.appendingPathComponent("Contents/Info.plist"))

        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        let script = LanguageListTests.repo.appendingPathComponent("scripts/strings.py")
        python.arguments = ["-I", script.path, "bundle", app.path]
        python.standardOutput = FileHandle.nullDevice
        try python.run()
        try #require(Subprocess.waitForExit(python, seconds: 60), "strings.py bundle ended")
        #expect(python.terminationStatus == 0)

        let bundled = resources.appendingPathComponent("Strings")
        let names = try FileManager.default.contentsOfDirectory(atPath: bundled.path)
        #expect(Set(names) == Set(Language.offered.map { $0.rawValue + ".json.xz" }),
                "a catalog left plain or missing")
        // Read here by itself: a key left out that any Mac source names would show as a raw key on screen.
        var windows = "", rest = ""
        let sources = LanguageListTests.repo.appendingPathComponent("Sources")
        for case let file as URL in try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        where file.pathExtension == "swift" && file.lastPathComponent != "StringKey.swift" {
            let target = file.path.dropFirst(sources.path.count + 1).prefix { $0 != "/" }
            let text = try String(contentsOf: file, encoding: .utf8)
            if target.contains("Win") { windows += text } else { rest += text }
        }
        func words(_ text: String) -> Set<Substring> { Set(text.split { !($0.isLetter || $0.isNumber || $0 == "_") }) }
        let named = words(rest), onWindows = words(windows)
        let out = Set(StringKey.allCases.map(\.rawValue).filter { onWindows.contains($0[...]) && !named.contains($0[...]) })
        #expect(out.contains("gameModeHelp") && !out.contains("workBackground") && !out.contains("widgetNoData"))
        for language in Language.offered {
            // Equal, not merely non-empty: Tagalog's catalog is `{}` on purpose (it reads Filipino's sentences).
            #expect(Strings.read(language, in: bundled) == (try Self.file(language.rawValue).filter { !out.contains($0.key) }),
                    "\(language.rawValue) does not unpack to the repository's sentences")
        }
    }

    /// `strings.py check-all` holds each language's own rules (French spacing, endings glued to a name, macOS's own
    /// names, Uzbek's letters…). It ran only by hand "before each commit"; a translation that broke one would have
    /// passed the suite (T39 section 11, 2026-11-20).
    @Test func everyCatalogPassesItsLanguagesRules() throws {
        try Self.stringsTool(["check-all"])
    }

    /// Six sentences no page showed any more stood translated in 105 catalogs, three of them for six weeks (2026-12-24). A file a sentence names is one the code
    /// knows: My jobs went on naming each project's notes file once nothing read it any more (T295).
    @Test func everySentenceIsShownSomewhere() throws {
        try Self.stringsTool(["unused"])
    }

    private static func stringsTool(_ arguments: [String]) throws {
        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        python.arguments = ["-I", LanguageListTests.repo.appendingPathComponent("scripts/strings.py").path] + arguments
        // A file, not a pipe: check-all prints ~60 KB (measured 2026-11-20), and a pipe's 64 KB buffer would stop
        // python mid-write once a few more languages report their identical sentences.
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("check-all-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: log) }
        python.standardOutput = try FileHandle(forWritingTo: log)
        try python.run()
        try #require(Subprocess.waitForExit(python, seconds: 120), "strings.py check-all ended")
        let said = try String(contentsOf: log, encoding: .utf8)
        let faults = said.split(separator: "\n").filter { $0.hasPrefix("FAULT") || $0.hasPrefix("check-all") || $0.hasPrefix("unused") }
        #expect(python.terminationStatus == 0, "\(faults.prefix(10))")
    }
    #endif

    /// No sentence of any offered language is its own key's name: Yiddish showed 22 raw keys ("laptopVisualNote")
    /// from 2026-11-29 to 2026-12-05, while `strings.py check-all` ran in the suite only on the Mac.
    @Test func noSentenceIsItsOwnKeysName() {
        for language in Language.offered {
            let raw = StringKey.allCases.filter { Strings.text($0, language: language) == $0.rawValue }
            #expect(raw.isEmpty, "\(language): \(raw.prefix(5))")
        }
    }

    /// T92: the scan that replaced the regex fills every sentence of every language exactly as the regex did.
    @Test func theScanFillsEverySentenceAsTheRegexDid() {
        let regex = /\{([a-zA-Z][a-zA-Z0-9]*)\}/
        var compared = 0
        for language in Language.offered {
            for key in StringKey.allCases {
                let sentence = Strings.text(key, language: language)
                let names = Set(sentence.matches(of: regex).map { String($0.output.1) })
                // Every name but one filled, so a kept placeholder is compared too.
                let arguments = Dictionary(uniqueKeysWithValues: names.sorted().dropFirst().map { ($0, "<\($0)>") })
                let byRegex = sentence.replacing(regex) { arguments[String($0.output.1)] ?? String($0.output.0) }
                #expect(Strings.fill(sentence, arguments) == byRegex, "\(language) \(key)")
                #expect(Strings.argumentNames(in: sentence) == names, "\(language) \(key)")
                compared += 1
            }
        }
        #expect(compared > 10_000)
    }

    @Test func argumentsAreFilledOnceAndUnknownNamesStay() {
        #expect(Strings.fill("{a} and {b}", ["a": "{b}", "b": "x"]) == "{b} and x")
        #expect(Strings.fill("{a} {missing}", ["a": "1"]) == "1 {missing}")
        // A value with its own full stop ends the sentence (Bulgarian's "18.12.2026 г."); an ellipsis stays whole.
        #expect(Strings.fill("On {d}.", ["d": "18.12.2026 г."]) == "On 18.12.2026 г.")
        #expect(Strings.fill("{d}. Next", ["d": "2026 г."]) == "2026 г. Next")
        #expect(Strings.fill("{a}...", ["a": "x."]) == "x...." && Strings.fill("{a}.", ["a": "x..."]) == "x....")
        // T92's scan, as the regex read it: a brace that opens no name stays, a name starts with a letter, and the
        // name nearest its closing brace is the one filled ("{{a}" → "{1").
        #expect(Strings.fill("{{a}} {1a} { a} {a_b} {é} {}", ["a": "1", "1a": "x", "a_b": "x", "é": "x"]) == "{1} {1a} { a} {a_b} {é} {}")
        #expect(Strings.argumentNames(in: "{a} {b2} {2b} {a}") == ["a", "b2"])
        #expect(Strings.argumentNames(in: "Move {size} of {app}") == ["size", "app"])
    }
}
