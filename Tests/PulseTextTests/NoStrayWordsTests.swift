import Foundation
import Testing
@testable import PulseText

/// Every sentence a user sees comes from the catalog (T20): a literal of words typed into the code would be English on
/// every translated screen. The scan reads string literals on code lines (comments may say anything) and flags one
/// that holds two words of letters; what is not a sentence is skipped by its shape (a path, a log line, a symbol name).
@Suite struct NoStrayWordsTests {
    static let sources = LanguageListTests.repo.appendingPathComponent("Sources")

    /// Developer selftests print to the terminal for the agent, not to the owner's screen (`--order-selftest`,
    /// `--label-selftest`), and the language list's labels are each language's own name. The `steinra` command
    /// (Sources/PulseGate, T27; its shared half in Sources/PulseGateKit and Windows' in Sources/PulseGateWin, T51 part 4)
    /// talks to agents and terminals, in English like every developer tool. FormatTables.swift is Apple's own words in
    /// every language, written by scripts/format-tables.swift and held to Apple by FormatTableTests.
    static let notShown: Set<String> = ["OrderSelftest.swift", "LabelSelftest.swift", "Language.swift",
                                        "GateRun.swift", "GateMCP.swift", "GateDetach.swift", "GateStop.swift",
                                        "GateText.swift", "GateClient.swift", "GateWin.swift", "FormatTables.swift"]

    /// The gate's own main.swift is a terminal's; the app's is not (T202, G4-15: every main.swift was left out).
    static func isShown(_ file: URL) -> Bool {
        if file.lastPathComponent == "main.swift" { return !file.deletingLastPathComponent().lastPathComponent.hasPrefix("PulseGate") }
        return !notShown.contains(file.lastPathComponent)
    }

    /// A line that may carry words without them reaching the screen: a log, a terminal print, a shell or AppleScript
    /// line, a test of a tool's own output — or one marked `// not words: <why>` (a product's name, a key macOS uses).
    static func skipsLine(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("//") || t.contains("// not words") { return true }
        return ["log.", "logError(", "Logger(", "print(", "osascript", "tell application", "do shell script", "stderr.contains",
                "AppleScript", "NSPredicate", "dateFormat", "hasPrefix(\"## ", "fatalError("].contains { t.contains($0) }
    }

    static func isSentence(_ literal: String) -> Bool {
        let body = String(literal.dropFirst().dropLast())
        if body.contains("/") || body.hasPrefix("com.") || body.contains("\\(") && body.filter({ $0 == " " }).count < 2 {
            return false
        }
        // Two words of at least two letters each, separated by a space: "Clean up", "Not saved".
        return body.range(of: #"[A-Za-z]{2,}[ ][A-Za-z]{2,}"#, options: .regularExpression) != nil
    }

    @Test func noSentenceIsTypedIntoTheCode() throws {
        let files = try #require(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && Self.isShown($0) }
        #expect(files.contains { $0.path.hasSuffix("PulseWin/main.swift") } && !files.contains { $0.path.hasSuffix("PulseGateWin/main.swift") })
        #expect(files.count >= 40)
        let literal = try NSRegularExpression(pattern: #""(?:[^"\\]|\\.)*""#)
        var found: [String] = []
        for file in files {
            // Any line end: in a file saved with CRLF (a Python rewrite on Windows, 2026-11-28) each "\r\n" is one
            // Character, which a split on "\n" never meets, so the file read as one line and its first comment hid it all.
            let lines = try String(contentsOf: file, encoding: .utf8)
                .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            for (n, raw) in lines.enumerated() {
                var line = String(raw)
                if Self.skipsLine(line) { continue }
                // A trailing comment is not code: its quotes are not literals.
                if let c = line.range(of: " // ") { line = String(line[..<c.lowerBound]) }
                for m in literal.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    let lit = (line as NSString).substring(with: m.range)
                    if Self.isSentence(lit) { found.append("\(file.lastPathComponent):\(n + 1) \(lit)") }
                }
            }
        }
        #expect(found.isEmpty, "words typed into the code — put them in Resources/Strings/en.json: \(found)")
    }

    /// `t(.key)` fills nothing, so a sentence with an {argument} read through it shows the braces on screen: six
    /// sentences that typed the app's name became {app} (T113 part 14, 2026-12-06) and each caller had to pass it.
    @Test func noSentenceWithArgumentsIsReadWithoutThem() throws {
        let english = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: LanguageListTests.repo
            .appendingPathComponent("Resources/Strings/en.json")))
        let files = try #require(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        let call = try NSRegularExpression(pattern: #"(?<![A-Za-z0-9_.])t\(\.([a-zA-Z0-9]+)\)"#)
        var bare: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for m in call.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(m.range(at: 1), in: text), let sentence = english[String(text[r])] else { continue }
                if !Strings.argumentNames(in: sentence).isEmpty { bare.append("\(file.lastPathComponent): \(text[r])") }
            }
        }
        #expect(bare.isEmpty, "read with tf(.key, [...]) and its arguments: \(bare)")
    }
}
