import Foundation
import Testing
@testable import PulseCore

/// T47: "Report a bug" opens GitHub's issue form with three facts filled in. GitHub fills a field from the query
/// parameter named like its `id`, so a renamed id on either side would leave the form empty without any error.
@Suite struct BugReportTests {
    static let form = ThisAppTests.repo.appendingPathComponent(".github/ISSUE_TEMPLATE/\(BugReport.template)")

    private func query(_ url: URL?) throws -> [String: String] {
        let address = try #require(url)
        let parts = try #require(URLComponents(url: address, resolvingAgainstBaseURL: false))
        return Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    @Test func theAddressOpensTheFormWithEachFactInItsField() throws {
        let url = BugReport.url(version: "0.1.0 (431)", macOS: "26.6.2 (25G83)", mac: "Apple M5 · 32 GB")
        #expect(url?.absoluteString.hasPrefix(ThisApp.newIssue + "?") == true)
        let q = try query(url)
        #expect(q == ["template": "bug_report.yml", "version": "0.1.0 (431)", "macos": "26.6.2 (25G83)",
                      "mac": "Apple M5 · 32 GB"])
    }

    /// T81: the Crashes page adds its line in the form's crash field.
    @Test func aCrashLineGoesInItsOwnField() throws {
        let q = try query(BugReport.url(version: "0.1.0", macOS: nil, mac: nil, crash: "2026-11-22 00:25 +01:00 · app"))
        #expect(q["crash"] == "2026-11-22 00:25 +01:00 · app")
    }

    /// "+" reads as a space in a form query and "&" "=" would cut a value in two: each arrives as it was typed.
    @Test func aValueWithQuerySignsArrivesWhole() throws {
        let q = try query(BugReport.url(version: "1.0+beta&x=1", macOS: "26.1", mac: nil))
        #expect(q["version"] == "1.0+beta&x=1")
        #expect(BugReport.url(version: "1.0+beta", macOS: nil, mac: nil)?.absoluteString.contains("1.0%2Bbeta") == true)
    }

    /// Unknown is left out, so its field stays empty for the person, not filled with a made-up value.
    @Test func anUnknownFactLeavesItsFieldEmpty() throws {
        let q = try query(BugReport.url(version: nil, macOS: "  ", mac: nil))
        #expect(q == ["template": "bug_report.yml"])
    }

    @Test func theFormHasAFieldForEveryFactFilled() throws {
        let yaml = try String(contentsOf: Self.form, encoding: .utf8)
        for field in BugReport.Field.allCases {
            #expect(yaml.contains("\n    id: \(field.rawValue)\n"), "no field id \(field.rawValue) in \(BugReport.template)")
        }
    }

    @Test func theIssuesAreInTheRepositoryThatPublishes() {
        let repository = ThisApp.releases.replacingOccurrences(of: "/releases", with: "")
        #expect(ThisApp.newIssue == repository + "/issues/new")
    }

    /// Windows 11 still reports 10.0, so the build names it; the form's system field takes this line on Windows.
    @Test func theWindowsLineNamesTheReleaseByItsBuild() {
        #expect(BugReport.windowsLine(build: 26200, revision: 7171) == "Windows 11 (26200.7171)")
        #expect(BugReport.windowsLine(build: 22000, revision: nil) == "Windows 11 (22000)")
        #expect(BugReport.windowsLine(build: 19045, revision: 5371) == "Windows 10 (19045.5371)")
        #expect(BugReport.windowsLine(build: nil, revision: 1) == nil)
        #expect(BugReport.windowsLine(build: 0, revision: nil) == nil)
    }

    /// The form a Windows user opens asks for their system, not only a Mac's: a required "macOS version" field alone
    /// would stop a Windows report from being sent.
    @Test func theFormAsksForWindowsToo() throws {
        let yaml = try String(contentsOf: Self.form, encoding: .utf8)
        #expect(yaml.contains("label: macOS or Windows version"))
        #expect(yaml.contains("Settings → System → About"))
    }

    @Test func theMacLineNamesChipAndMemory() {
        #expect(BugReport.macLine(chip: "Apple M5", memoryBytes: 34_359_738_368) == "Apple M5 · 32 GB")
        #expect(BugReport.macLine(chip: nil, memoryBytes: 17_179_869_184) == "16 GB")
        #expect(BugReport.macLine(chip: " ", memoryBytes: 0) == nil)
    }

    @Test func theMacOSLineDropsFoundationsWords() {
        #expect(BugReport.macOSLine("Version 26.6.2 (Build 25G83)") == "26.6.2 (25G83)")
        #expect(BugReport.macOSLine("26.1") == "26.1")
        #expect(BugReport.macOSLine("") == nil)
    }
}
