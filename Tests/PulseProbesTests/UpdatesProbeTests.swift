import Foundation
import Testing
@testable import PulseCore
@testable import PulseProbes

/// T79: brew is never run without its downloaded package list — it would fetch one, and Steinra has no network.
@Suite struct UpdatesProbeTests {
    @Test func homebrewIsNotAskedWithoutItsPackageList() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("updates-probe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Library/Caches/Homebrew/api/formula"),
                                                withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data("{}".utf8).write(to: home.appendingPathComponent("Library/Caches/Homebrew/api/formula/kotlin.json"))
        let hasBrew = UpdatesProbe.brewPaths.contains { FileManager.default.isExecutableFile(atPath: $0) }
        #expect(UpdatesProbe.homebrew(home: home.path) == (hasBrew ? .listMissing : .notInstalled))
    }

    @Test func brewRunsWithTheSwitchesThatKeepItOffline() {
        #expect(UpdatesProbe.offline["HOMEBREW_NO_AUTO_UPDATE"] == "1")
        // T242: Homebrew deletes the version there was right after an update; something that still runs from it later finds its own files gone.
        #expect(UpdatesProbe.environment(inUse: ["python@3.13", "uv"]) == UpdatesProbe.offline.merging(["HOMEBREW_NO_CLEANUP_FORMULAE": "python@3.13,uv"]) { a, _ in a } && UpdatesProbe.environment(inUse: []) == UpdatesProbe.offline)
    }

    /// The built-in newest major is a floor that ages: once this Mac runs or is offered a newer macOS, the suite says to
    /// raise it (a release with a stale floor reads an old macOS as nearer the newest than it is).
    @Test func newestKnownMajorIsRaisedWhenThisMacKnowsANewerOne() {
        let running = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let offered = HealthProbe.updates()?.upgradeMajors ?? []
        let seen = ([running] + offered).max() ?? running
        #expect(UpdateChannels.newestKnownMajor >= seen,
                "raise UpdateChannels.newestKnownMajor to \(seen): this Mac runs or is offered macOS \(seen)")
    }
}
