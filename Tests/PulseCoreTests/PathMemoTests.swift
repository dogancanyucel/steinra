import Foundation
import Testing
@testable import PulseCore

/// T145b (2026-12-19): the process list asked macOS for every process's path on every read, 2.2 of 5.5 ms per read.
@Suite struct PathMemoTests {
    let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func theSameProcessIsNotAskedAgain() {
        var memo = PathMemo(), asked = 0
        #expect(memo.path(pid: 42, started: start, name: 1) { asked += 1; return "/bin/a" } == "/bin/a")
        memo.endRead()
        #expect(memo.path(pid: 42, started: start, name: 1) { asked += 1; return "/bin/other" } == "/bin/a")
        #expect(asked == 1)
    }

    @Test func aNewerProcessOnTheSamePidIsAsked() {
        var memo = PathMemo()
        _ = memo.path(pid: 42, started: start, name: 1) { "/bin/a" }
        memo.endRead()
        #expect(memo.path(pid: 42, started: start.addingTimeInterval(1), name: 1) { "/bin/b" } == "/bin/b")
    }

    @Test func aProcessThatExecdAnotherProgramIsAsked() {
        var memo = PathMemo()
        _ = memo.path(pid: 42, started: start, name: 1) { "/bin/zsh" }
        memo.endRead()
        #expect(memo.path(pid: 42, started: start, name: 2) { "/opt/homebrew/bin/python3" } == "/opt/homebrew/bin/python3")
    }

    /// `/usr/bin/git` becomes Xcode's git with the same name, pid and start (the full suite, 2026-12-19).
    @Test func aProcessInItsFirstMomentsIsNotRemembered() {
        var memo = PathMemo()
        _ = memo.path(pid: 42, started: start, name: 1, now: start + 0.01) { "/usr/bin/git" }
        memo.endRead()
        #expect(memo.path(pid: 42, started: start, name: 1, now: start + 5) { "/Xcode/git" } == "/Xcode/git")
        memo.endRead()
        #expect(memo.path(pid: 42, started: start, name: 1, now: start + 10) { "/other" } == "/Xcode/git", "settled: remembered")
    }

    @Test func aProcessNotSeenInAReadIsForgotten() {
        var memo = PathMemo()
        _ = memo.path(pid: 1, started: start, name: 1) { "/bin/a" }
        _ = memo.path(pid: 2, started: start, name: 1) { "/bin/b" }
        memo.endRead()
        _ = memo.path(pid: 2, started: start, name: 1) { "/bin/b" }
        memo.endRead()
        #expect(memo.count == 1)
        var asked = false
        _ = memo.path(pid: 1, started: start, name: 1) { asked = true; return "/bin/a" }
        #expect(asked, "pid 1 ended and was not kept")
    }

    @Test func anUnnamedProcessIsAskedAgainNextRead() {
        var memo = PathMemo()
        #expect(memo.path(pid: 7, started: start, name: 1) { nil } == nil)
        memo.endRead()
        #expect(memo.path(pid: 7, started: start, name: 1) { "/bin/late" } == "/bin/late")
    }

    @Test func aProcessListedButNotNamedKeepsItsPath() {
        var memo = PathMemo(), asked = 0
        _ = memo.path(pid: 0, started: start, name: 1) { "/sbin/launchd" }
        memo.endRead()
        memo.keep(pid: 0)  // a read without root's processes
        memo.endRead()
        _ = memo.path(pid: 0, started: start, name: 1) { asked += 1; return "/sbin/launchd" }
        #expect(asked == 0, "the next read that names it finds it")
    }
}
