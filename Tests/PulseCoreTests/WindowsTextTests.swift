import Foundation
import Testing

/// Windows draws `&` in a text as an underline under the next letter unless the call says DT_NOPREFIX; Steinra draws no
/// keyboard mnemonics, and program names carry `&` ("Delphi 2021.10b Cars & Trucks" read "Cars _Trucks" on Uninstall
/// apps, 2026-11-28). The Windows app has no test target, so its sources are read as text: every text call says it.
@Suite struct WindowsTextTests {
    @Test func everyWindowsTextCallDrawsAmpersandsAsTheyAre() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        var calls = 0
        var missing: [String] = []
        for folder in ["PulseWin", "PulseWinProbes"] {
            let files = try FileManager.default.contentsOfDirectory(atPath: sources.appendingPathComponent(folder).path)
                .filter { $0.hasSuffix(".swift") }
            for name in files {
                let text = try String(contentsOf: sources.appendingPathComponent(folder).appendingPathComponent(name), encoding: .utf8)
                for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                    guard line.contains("DrawThemeTextEx(") || line.contains("DrawTextW(") || line.contains("DrawTextExW(") else { continue }
                    calls += 1
                    if !line.contains("DT_NOPREFIX") { missing.append("\(name): \(line.trimmingCharacters(in: .whitespaces))") }
                }
            }
        }
        #expect(calls >= 3, "the text calls moved: \(calls) found")
        #expect(missing.isEmpty, "a text call without DT_NOPREFIX draws & as an underline: \(missing)")
    }

    /// A catalog sentence across a page's width wraps (`p.state` / `p.wrapped`): one drawn with `p.text` on one line was
    /// cut at its end in a long language, and the fit check meets a list's empty or reading state only when the machine
    /// is in it (Tamil's nothing-to-close, 42 pt past 820, T186).
    @Test func noPageDrawsAWholeWidthSentenceOnOneLine() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin")
        var states = 0
        var cut: [String] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".swift") {
            let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                if line.contains("p.state(") { states += 1 }
                if (line.contains("p.text(t(") || line.contains("p.text(tf(")) && line.contains("inner, 20)") {
                    cut.append("\(name): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        #expect(states >= 10, "the state lines moved: \(states) found")
        #expect(cut.isEmpty, "a sentence on one line is cut in long languages: \(cut)")
    }

    /// T200: a tracked caption drawn letter by letter broke Hindi's, Bengali's, Tamil's and Thai's shaping, so
    /// `drawTracked` and the width it is laid out by ask `captionDrawnWhole` before spacing letters; each function's
    /// window ends at its closing brace in the first column.
    @Test func everyTrackedCaptionAsksWhetherItIsDrawnWhole() throws {
        let glass = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/PulseWin/Glass.swift"), encoding: .utf8)
        func body(_ head: String) throws -> String {
            let start = try #require(glass.range(of: head), "\(head) moved")
            return String(glass[start.upperBound..<(try #require(glass.range(of: "\n}\n", range: start.upperBound..<glass.endIndex))).lowerBound])
        }
        for head in ["func drawTracked(", "func trackedTextWidth(_ context: HDC?"] {
            let text = try body(head)
            let asks = text.range(of: "captionDrawnWhole(")?.lowerBound, spaces = text.range(of: "text.map")?.lowerBound
            #expect(asks != nil && spaces != nil && asks! < spaces!, "\(head) spaces letters before asking captionDrawnWhole")
        }
    }

    /// T200: short facts on one line go through `factLine`, which isolates each fact on a mirrored page; facts joined by
    /// hand with " · " read in each other's place in Arabic (the Mac's b134e0ca). Check lines say `not words`.
    @Test func noWindowsPageJoinsFactsByHand() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let files = try FileManager.default.contentsOfDirectory(atPath: sources.appendingPathComponent("PulseWin").path)
            .filter { $0.hasSuffix(".swift") }.map { "PulseWin/" + $0 } + ["PulseText/WinDiskWords.swift"]
        var joined: [String] = []
        for name in files {
            let text = try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8)
            for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                if line.contains("\" · \"") && !line.contains("not words") { joined.append("\(name): \(line.trimmingCharacters(in: .whitespaces))") }
            }
        }
        #expect(joined.isEmpty, "facts joined by hand; use factLine: \(joined)")
    }

    /// A sentence the Windows app names must not name a Mac-only thing: Settings and the panel said "Menu bar" on
    /// Windows, which has none (2026-12-06; now "Top bar"), and T116 nearly said "the SoC" for a laptop's hottest sensor.
    /// "SSD" is every Mac's disk, not every PC's: the disk temperature read "SSD" on a PC that may have a hard disk (T113
    /// part 14). Every `.key` in the Windows sources that is a catalog key is checked against its English sentence.
    @Test func noWindowsSentenceNamesAMacOnlyThing() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let english = try JSONSerialization.jsonObject(
            with: Data(contentsOf: root.appendingPathComponent("Resources/Strings/en.json"))) as? [String: String] ?? [:]
        let folder = root.appendingPathComponent("Sources/PulseWin")
        let names = try NSRegularExpression(pattern: #"\.([a-z][A-Za-z0-9]+)\b"#)
        let mac = try NSRegularExpression(
            pattern: #"\b(menu bar|startup disk|SoC|SSD|Mac|macOS|Finder|Dock|Trash|Spotlight|Activity Monitor|System Settings|Apple|Homebrew|App Store|iCloud|Xcode|keychain)\b"#,
            options: .caseInsensitive)
        var named = Set<String>()
        for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) where file.hasSuffix(".swift") {
            let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                let s = String(line)
                for m in names.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                    if let r = Range(m.range(at: 1), in: s), english[String(s[r])] != nil { named.insert(String(s[r])) }
                }
            }
        }
        let macWords = named.filter { key in
            let sentence = english[key] ?? ""
            return mac.firstMatch(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)) != nil
        }
        #expect(named.count > 300, "the Windows sources' keys moved: \(named.count) found")
        #expect(macWords.isEmpty, "Windows names a Mac-only thing; give it a ...Windows sentence: \(macWords.sorted())")
    }
}
