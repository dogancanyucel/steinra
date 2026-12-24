import Foundation
import Testing

/// What both platforms build names a module of only one of them behind `#if`. The Mac's suite cannot build Windows, so this scan tells a Mac session before its push, as
/// `HomePathTests` does of path calls: one test of the words with a bare `import PulseProbes` stopped the laptop's whole suite after a merge (2026-12-24).
@Suite struct SharedImportsTests {
    static let onBoth: Set<String> = ["Foundation", "Synchronization", "Testing", "PulseWidgetData", "PulseCore", "PulseText", "PulseGateKit", "PulseStore", "TestSupport"]
    static let folders = HomePathTests.sharedModules.map { "Sources/" + $0 }
        + ["PulseCoreTests", "PulseTextTests", "PulseGateKitTests", "PulseStoreTests", "TestSupport"].map { "Tests/" + $0 }

    /// The modules a file imports outside every `#if`.
    static func bare(_ text: String) -> [String] {
        var depth = 0, found: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let word = line.drop { $0 == " " }
            if word.hasPrefix("#if") { depth += 1 } else if word.hasPrefix("#endif") { depth -= 1 }
            // At the line's start only: a script that a test writes out is indented.
            guard depth == 0, line.first != " " else { continue }
            let parts = line.split(separator: " ")
            guard let at = parts.firstIndex(of: "import"), at == 0 || at == 1 && parts[0].hasPrefix("@"), at + 1 < parts.count else { continue }
            found.append(String(parts[at + 1]))
        }
        return found
    }

    @Test func aModuleOfOnePlatformStandsBehindIf() {
        #expect(Self.bare("import Foundation\n@testable import PulseCore\n#if canImport(PulseProbes)\nimport PulseProbes\n#endif\nimport AppKit") == ["Foundation", "PulseCore", "AppKit"])
        #expect(Self.bare("#if os(Windows)\nimport WinSDK\n#else\nimport Darwin\n#endif\nlet a = 1  // import nothing\n        import os") == [])
    }

    @Test func whatBothPlatformsBuildImportsOnlyWhatBothHave() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var hits: [String] = [], count = 0
        for folder in Self.folders {
            let files = try #require(FileManager.default.enumerator(at: repo.appendingPathComponent(folder), includingPropertiesForKeys: nil), "\(folder)")
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            #expect(!files.isEmpty, "\(folder)")
            count += files.count
            for f in files {
                hits += Self.bare(try String(contentsOf: f, encoding: .utf8)).filter { !Self.onBoth.contains($0) }.map { "\(folder)/\(f.lastPathComponent): import \($0)" }
            }
        }
        #expect(count >= 250)
        #expect(hits.isEmpty, "behind #if canImport(...): \(hits)")
    }
}
