import Foundation
import Testing
@testable import PulseCore

/// The home folder as `~` in shared code (`HomePath`), and no Apple-only path call in the modules both platforms build:
/// the Mac's suite cannot build Windows, so this scan is what tells a Mac session before its push (the Your folders
/// sentence's `abbreviatingWithTildeInPath` stopped the laptop's build, 2026-12-15).
@Suite struct HomePathTests {
    @Test func theHomeFolderReadsAsTilde() {
        #expect(HomePath.tilde("/Users/me/Documents", home: "/Users/me") == "~/Documents")
        #expect(HomePath.tilde("/Users/me", home: "/Users/me") == "~")
        #expect(HomePath.tilde(#"C:\Users\me\Desktop\x"#, home: #"C:\Users\me"#) == #"~\Desktop\x"#)
        #expect(HomePath.tilde("/Users/me.other/Documents", home: "/Users/me") == "/Users/me.other/Documents", "another user's home")
        #expect(HomePath.tilde("/Volumes/Big/work", home: "/Users/me") == "/Volumes/Big/work")
        #expect(HomePath.tilde("/Users/me/x", home: "") == "/Users/me/x")
    }

    static let windowsMissing = ["abbreviatingWithTildeInPath"]
    static let sharedModules = ["PulseWidgetData", "PulseCore", "PulseText", "PulseGateKit", "PulseStore"]

    @Test func sharedModulesUseNoPathCallFoundationLacksOnWindows() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        var hits: [String] = []
        var count = 0
        for module in Self.sharedModules {
            let files = try #require(FileManager.default.enumerator(at: sources.appendingPathComponent(module), includingPropertiesForKeys: nil))
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            count += files.count
            for f in files {
                let text = try String(contentsOf: f, encoding: .utf8)
                for word in Self.windowsMissing where text.contains(word) { hits.append("\(module)/\(f.lastPathComponent): \(word)") }
            }
        }
        #expect(count >= 50)
        #expect(hits.isEmpty, "use HomePath.tilde: \(hits)")
    }
}
