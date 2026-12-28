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

    /// Finder learns of a disk a moment after `hdiutil attach`: asked at once it said "no such disk", and the first run for 0.1.6 stopped
    /// there, after Apple had taken the app (2026-12-23).
    @Test func theReleaseWaitsUntilFinderKnowsItsDisk() throws {
        let script = try String(contentsOf: Self.repo.appendingPathComponent("scripts/release.sh"), encoding: .utf8)
        let layout = try #require(script.components(separatedBy: "<<'APPLESCRIPT'").last?.components(separatedBy: "\nAPPLESCRIPT\n").first)
        let wait = try #require(layout.range(of: "if exists disk volName then exit repeat")), use = try #require(layout.range(of: "tell disk volName"))
        #expect(wait.lowerBound < use.lowerBound && layout[..<wait.lowerBound].contains("repeat 150 times"))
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

    /// T144 (ticket 20d8d31f): a Windows build takes the top version whose section does not open with "Mac only", as
    /// public.py's windows_version; both scripts ask common.ps1 for it, none reads the first version line itself.
    @Test func aWindowsBuildSkipsAMacOnlyTopVersion() throws {
        for script in ["install.ps1", "make-installer.ps1"] {
            let text = try String(contentsOf: ThisAppTests.repo.appendingPathComponent("scripts/windows/" + script), encoding: .utf8)
            #expect(text.contains("$version = Get-WindowsVersion (Join-Path $repo 'CHANGELOG.md')"), "\(script)")
            #expect(text.contains(". (Join-Path $PSScriptRoot 'common.ps1')"), "\(script)")
        }
        #if os(Windows)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("t144-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func version(_ log: String) throws -> String {
            let file = folder.appendingPathComponent("CHANGELOG.md")
            try Data(log.utf8).write(to: file)
            return try Self.common("Get-WindowsVersion '\(file.path)'", in: folder)
        }
        let log = "# Changelog\n\n## [Unreleased]\n- x\n\n## 9.8.8 — 2026-12-13\nMac only; Windows stays on 9.8.7.\n- y\n\n## 9.8.7 — 2026-12-12\nWindows only.\n"
        #expect(try version(log) == "9.8.7")
        #expect(try version(log.replacingOccurrences(of: "Mac only;", with: "Both;")) == "9.8.8")
        #endif
    }

    #if os(Windows)
    /// What a function of common.ps1, asked in a folder, prints.
    static func common(_ command: String, in folder: URL) throws -> String {
        let common = ThisAppTests.repo.appendingPathComponent("scripts/windows/common.ps1").path
        let run = Process()
        run.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
        run.currentDirectoryURL = folder
        run.arguments = ["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ". '\(common)'; \(command)"]
        let out = Pipe()
        run.standardOutput = out
        try run.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        run.waitUntilExit()
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// T345: 20,641 empty folders of SwiftPM's in the temporary folder after five weeks of builds. Only an empty one of its own kind goes, and not one that a build beside this may still use.
    @Test func whatSwiftLeavesInTheTemporaryFolderGoes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("t345-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["TemporaryDirectory.aB3dE1", "TemporaryDirectory.kept01", "TemporaryDirectory.full01", "TemporaryDirectory.young1", "TemporaryDirectory.longer01", "Other.aB3dE1"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data().write(to: folder.appendingPathComponent("TemporaryDirectory.kept01/.keep-directory"))
        try Data("x".utf8).write(to: folder.appendingPathComponent("TemporaryDirectory.full01/manifest.swift"))
        let old = "Get-ChildItem . | Where-Object { $_.Name -notlike '*young1' } | ForEach-Object { $_.LastWriteTime = (Get-Date).AddHours(-2) }"
        let left = try Self.common("\(old); Clear-SwiftLeftovers (Get-Location).Path; (Get-ChildItem . | Sort-Object Name).Name", in: folder).split(whereSeparator: \.isNewline).map(String.init)
        #expect(left == ["Other.aB3dE1", "TemporaryDirectory.full01", "TemporaryDirectory.longer01", "TemporaryDirectory.young1"], "\(left)")
        for script in ["test.ps1", "build.ps1"] {
            let text = try String(contentsOf: ThisAppTests.repo.appendingPathComponent("scripts/windows/" + script), encoding: .utf8)
            #expect(text.contains("} finally {\n    Pop-Location\n    Clear-SwiftLeftovers\n}") || text.contains("} finally {\r\n    Pop-Location\r\n    Clear-SwiftLeftovers\r\n}"), "\(script): whatever its end")
        }
    }

    /// T285: a red check's copy of the package, written while the suite ran, read as one of its sources: the whole result was thrown away.
    @Test func aCopyOfThePackageBelowIsNoSourceOfTheBuild() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("t285-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        for file in ["Package.swift", "Sources/A/a.swift", "Tests/T/t.swift", "build/red/Package.swift", "build/red/Sources/A/a.swift"] {
            let at = folder.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: at.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: at)
        }
        let list = "ForEach-Object { $_.FullName.Substring((Get-Location).Path.Length + 1) }"
        let read = try Self.common("Get-BuildSources | \(list); '--'; Test-SourcesChanged ((Get-Date).AddHours(-1)) | \(list)", in: folder)
            .split(whereSeparator: \.isNewline).map(String.init)
        let ours: Set = ["Package.swift", "Sources\\A\\a.swift", "Tests\\T\\t.swift"], parts = read.split(separator: "--")
        #expect(parts.map { Set($0) } == [ours, ours], "\(read)")
    }
    #endif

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
