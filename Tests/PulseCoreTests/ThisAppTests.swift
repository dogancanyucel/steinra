import Foundation
import Testing
@testable import PulseCore

/// The product name has one source (owner, 2026-11-14: "Steinra" replaced the working name "Pulse"). These scans catch a
/// string a user would see that still carries the old name, and a script that types the name or ID itself.
@Suite struct ThisAppTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Every string literal on code lines (comments may keep the code name).
    static func literals(in text: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: #""(?:[^"\\]|\\.)*""#)
        return text.split(separator: "\n", omittingEmptySubsequences: false).flatMap { line -> [String] in
            let s = String(line)
            if s.trimmingCharacters(in: .whitespaces).hasPrefix("//") { return [] }
            return pattern.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { (s as NSString).substring(with: $0.range) }
        }
    }

    @Test func noStringInTheSourcesSaysTheWorkingName() throws {
        let root = Self.repo.appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" && $0.lastPathComponent != "ThisApp.swift" }
        #expect(files.count >= 10)
        let word = try NSRegularExpression(pattern: #"\bpulse\b"#, options: .caseInsensitive)
        var hits: [String] = []
        for f in files {
            for lit in Self.literals(in: try String(contentsOf: f, encoding: .utf8))
            where word.firstMatch(in: lit, range: NSRange(lit.startIndex..., in: lit)) != nil {
                hits.append("\(f.lastPathComponent): \(lit)")
            }
        }
        #expect(hits.isEmpty, "the old name in a string: \(hits)")
    }

    @Test func theScanSeesAStringButNotAComment() {
        #expect(Self.literals(in: #"Text("PULSE")"#) == [#""PULSE""#])
        #expect(Self.literals(in: #"    // "Pulse" in a comment"#).isEmpty)
    }

    /// `scripts/bundle.sh`, `scripts/budget.sh`, `scripts/release.sh` and `scripts/public.py` read the name and ID out of ThisApp.swift with
    /// sed; this pins the line shape they read and that they type neither themselves.
    @Test func scriptsTakeTheNameFromThisApp() throws {
        let this = try String(contentsOf: Self.repo.appendingPathComponent("Sources/PulseCore/ThisApp.swift"), encoding: .utf8)
        #expect(this.contains("static let name = \"\(ThisApp.name)\""))
        #expect(this.contains("static let bundleID = \"\(ThisApp.bundleID)\""))
        for script in ["scripts/bundle.sh", "scripts/budget.sh", "scripts/release.sh", "scripts/public.py"] {
            let text = try String(contentsOf: Self.repo.appendingPathComponent(script), encoding: .utf8)
            #expect(text.contains("ThisApp.swift"), "\(script) does not read ThisApp.swift")
            #expect(!text.contains("com.dogancanyucel."), "\(script) types a bundle ID")
            #expect(!text.contains("pgrep -x Pulse") && !text.contains("<string>Pulse</string>"), "\(script) types the old name")
            #expect(!text.contains("dist/Steinra") && !text.contains("\"Steinra-"), "\(script) types the name in a file name")
        }
    }

    /// T21: the About panel and the bundle's copyright line name one maker. bundle.sh reads it from ThisApp like the
    /// name, so the two cannot drift (BRAND.md decides the wording; a second typed copy would miss the next change).
    @Test func theCopyrightTakesTheMakerFromThisApp() throws {
        let this = try String(contentsOf: Self.repo.appendingPathComponent("Sources/PulseCore/ThisApp.swift"), encoding: .utf8)
        #expect(this.contains("static let maker = \"\(ThisApp.maker)\""))
        let bundle = try String(contentsOf: Self.repo.appendingPathComponent("scripts/bundle.sh"), encoding: .utf8)
        #expect(bundle.contains("static let maker"), "bundle.sh does not read the maker")
        #expect(bundle.contains("<string>© 2026 $MAKER</string>"), "the copyright line does not use the maker")
        #expect(!bundle.contains("Stonefold"), "bundle.sh types the maker itself")
        #expect(ThisApp.maker.hasPrefix("Stonefold Studio"))   // BRAND.md: never "Ltd" or "Inc." before the company exists
        #expect(!ThisApp.maker.contains("Ltd") && !ThisApp.maker.contains("Inc."))
    }

    @Test func theNewIDIsNotTheOldOne() {
        #expect(ThisApp.bundleID != ThisApp.legacyBundleID)
        #expect(ThisApp.bundleID.hasPrefix("com.dogancanyucel."))
    }
}

/// T54: the sidebar shows the installed version, read from the bundle; and its two links name the same account and
/// repository as the files that publish the app.
@Suite struct AppVersionTests {
    @Test func readsTheShortVersionAndTheBuild() {
        let v = AppVersion(info: [AppVersion.shortKey: "0.1.0", AppVersion.buildKey: "398"])
        #expect(v?.short == "0.1.0")
        #expect(v?.full == "0.1.0 (398)")
    }

    /// `swift run` and the tests have no Info.plist: no number is better than an invented one.
    @Test func noBundleMeansNoVersion() {
        #expect(AppVersion(info: nil) == nil)
        #expect(AppVersion(info: [:]) == nil)
        #expect(AppVersion(info: [AppVersion.shortKey: "  "]) == nil)
        #expect(AppVersion(info: [AppVersion.buildKey: "398"]) == nil)
    }

    @Test func anUnknownBuildLeavesTheShortVersion() {
        #expect(AppVersion(info: [AppVersion.shortKey: "0.1.0"])?.full == "0.1.0")
        #expect(AppVersion(info: [AppVersion.shortKey: "0.1.0", AppVersion.buildKey: ""])?.full == "0.1.0")
    }

    /// bundle.sh writes the two keys AppVersion reads; a renamed key on either side would hide the version silently.
    @Test func theBundleWritesTheKeysTheSidebarReads() throws {
        let bundle = try String(contentsOf: ThisAppTests.repo.appendingPathComponent("scripts/bundle.sh"), encoding: .utf8)
        #expect(bundle.contains("<key>\(AppVersion.shortKey)</key><string>$VERSION</string>"))
        #expect(bundle.contains("<key>\(AppVersion.buildKey)</key><string>$BUILD</string>"))
    }

    /// Windows reads the same two keys from install.ps1's version.txt; a build run in place has none.
    @Test func windowsReadsTheVersionFileTheInstallWrites() throws {
        let v = AppVersion(lines: "CFBundleShortVersionString=0.1.0\r\nCFBundleVersion=463\r\n")
        #expect(v?.full == "0.1.0 (463)")
        #expect(AppVersion(lines: nil) == nil)
        #expect(AppVersion(lines: "") == nil)
        #expect(AppVersion(lines: "CFBundleVersion=463") == nil)
        let install = try String(contentsOf: ThisAppTests.repo.appendingPathComponent("scripts/windows/install.ps1"), encoding: .utf8)
        #expect(install.contains("\"\(AppVersion.shortKey)=$version\", \"\(AppVersion.buildKey)=$build\""))
        let setup = try String(contentsOf: ThisAppTests.repo.appendingPathComponent("scripts/windows/make-installer.ps1"), encoding: .utf8)
        #expect(setup.contains("\"\(AppVersion.shortKey)=$version\", \"\(AppVersion.buildKey)=$build\""))
    }

    /// Sponsor goes to the account FUNDING.yml names, Updates to the page public.py publishes downloads under.
    @Test func theLinksNameTheAccountAndRepositoryThatPublish() throws {
        let funding = try String(contentsOf: ThisAppTests.repo.appendingPathComponent(".github/FUNDING.yml"), encoding: .utf8)
        let handle = try #require(ThisApp.sponsors.split(separator: "/").last)
        #expect(ThisApp.sponsors == "https://github.com/sponsors/\(handle)")
        #expect(funding.contains("github: [\(handle)]"))
        let publicPy = try String(contentsOf: ThisAppTests.repo.appendingPathComponent("scripts/public.py"), encoding: .utf8)
        #expect(publicPy.contains("RELEASES = \"\(ThisApp.releases)/download\""))
    }
}
