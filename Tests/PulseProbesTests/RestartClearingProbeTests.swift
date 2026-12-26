import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseProbes

/// T311: a folder's link count tells how many things lie in it, a file as well as a folder, to whoever may not look into it.
@Suite struct RestartClearingProbeTests {
    @Test func aFolderWithSomethingInItIsBeingCleared() throws {
        let made = TestFolder("pulse-clearing"), probe = SystemProbe(), now = Date(), fm = FileManager.default
        try fm.createDirectory(atPath: made.path, withIntermediateDirectories: true)
        func on() -> Bool { probe.isClearing(folder: made.path, started: now - 60, now: now) }
        #expect(!on())
        try #require(fm.createFile(atPath: made.path + "/a", contents: nil))
        #expect(on())
        try fm.removeItem(atPath: made.path + "/a")
        try fm.createDirectory(atPath: made.path + "/b", withIntermediateDirectories: false)
        #expect(on() && !probe.isClearing(folder: made.path, started: now - 7_200, now: now))
        #expect(!probe.isClearing(folder: made.path + "/none", started: now - 60, now: now))
    }

    @Test func theStartOfThisMacIsRead() throws {
        let started = try #require(SystemProbe.started)
        #expect(Date().timeIntervalSince(started) >= ProcessInfo.processInfo.systemUptime - 5, "the uptime leaves sleep out, so the start lies as far back or further")
    }
}
