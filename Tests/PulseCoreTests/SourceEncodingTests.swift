import Foundation
import Testing

/// A file saved through a Windows tool that reads UTF-8 as the ANSI code page turns every non-ASCII letter into two or
/// three Latin-1 ones: "…" became a-circumflex, euro sign, broken bar on the leftovers page's "more pieces" line (T113,
/// 2026-12-05), drawn as it was. The sources, tests and catalogs are read as UTF-8 text and none may hold that pattern
/// (`isMisread`; written here only as escapes, or this file would hold it).
@Suite struct SourceEncodingTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Whether `line` holds UTF-8 read back as Windows-1252.
    static func isMisread(_ line: Substring) -> Bool {
        let scalars = Array(line.unicodeScalars)
        for (index, scalar) in scalars.enumerated() where index + 1 < scalars.count {
            let next = scalars[index + 1].value
            if scalar.value == 0xE2 && next == 0x20AC { return true }
            if (scalar.value == 0xC3 || scalar.value == 0xC2) && (0xA0...0xBF).contains(next) { return true }
        }
        return false
    }

    @Test func theCheckKnowsAMisreadLetterFromARealOne() {
        #expect(Self.isMisread("Bin\u{E2}\u{20AC}\u{A6}"))
        #expect(Self.isMisread("S\u{C3}\u{A9}lectionn\u{C3}\u{A9}"))
        #expect(!Self.isMisread("Sélectionné\u{A0}: … – ’ İlaç ÃO"))
    }

    /// Every source, test and catalog, by its path under the repository.
    static func texts() throws -> [(path: String, text: String)] {
        var found: [(path: String, text: String)] = []
        for folder in ["Sources", "Tests", "Resources"] {
            guard let walk = FileManager.default.enumerator(atPath: root.appendingPathComponent(folder).path) else { continue }
            for case let path as String in walk where [".swift", ".json"].contains(where: path.hasSuffix) {
                found.append(("\(folder)/\(path)",
                              try String(contentsOf: root.appendingPathComponent(folder).appendingPathComponent(path), encoding: .utf8)))
            }
        }
        return found
    }

    @Test func noSourceTestOrCatalogHoldsMisreadText() throws {
        let files = try Self.texts()
        var misread: [String] = []
        for (path, text) in files {
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() where Self.isMisread(line) {
                misread.append("\(path):\(number + 1)")
            }
        }
        #expect(files.count > 300, "the walk found \(files.count) files")
        #expect(misread.isEmpty, "UTF-8 read back as Windows-1252: \(misread)")
    }

    /// A file a test writes for itself is written in place. An atomic write renames a second file over it, which Windows refuses now and then while its virus scanner holds the new one
    /// (LESSONS 2026-12-05): on 2026-12-25 such a refusal reddened a test in a red round and passed for the fault the round was after.
    @Test func noTestThatRunsOnWindowsWritesThroughARename() throws {
        let words = "atomically: " + "true", tests = try Self.texts().filter { $0.path.hasPrefix("Tests/") && !$0.path.contains("PulseProbesTests") }
        #expect(tests.count > 200, "\(tests.count)")
        #expect(tests.filter { $0.text.contains(words) }.map(\.path) == [], "write it in place")
    }

    /// Whether `text` holds a carriage return. Swift reads "\r\n" as one Character, so asking for the Character "\r"
    /// misses every Windows line end (measured 2026-12-06; the substring search finds it): the bytes are asked.
    static func holdsCarriageReturn(_ text: String) -> Bool { text.utf8.contains(13) }

    @Test func theCheckFindsAWindowsLineEnd() {
        #expect(Self.holdsCarriageReturn("// a\r\nlet b = 1"))
        #expect(Self.holdsCarriageReturn("// a\rlet b = 1"))
        #expect(!Self.holdsCarriageReturn("// a\nlet b = 1"))
    }

    /// The repository is LF only (`.gitattributes`), and the source scans split on "\n": a file saved with Windows line
    /// ends (a Python rewrite on the laptop, 2026-11-28) reads to them as one line, and one that starts with a comment
    /// is skipped whole - Foundation's `components(separatedBy: "\n")` leaves it whole too on Windows (measured
    /// 2026-12-06). So ThisAppTests, NoNetworkTests, LiveDrawingTests, WindowsTextTests, RogLookTests,
    /// MainWindowTimerTests and LaptopPowerSourceTests would pass on a file they never read; this fails first.
    @Test func noSourceTestOrCatalogHoldsWindowsLineEnds() throws {
        let windows = try Self.texts().filter { Self.holdsCarriageReturn($0.text) }.map(\.path)
        #expect(windows.isEmpty, "Windows line ends: save with LF (git add --renormalize, or the editor's LF): \(windows)")
    }
}
