import PulseCore
import Testing
@testable import PulseWinProbes

/// T287: read on this very PC, and the wait for Windows to begin.
@Suite struct MemoryCompressionTests {
    /// Windows' list names its own process as `tasklist` does, with no `.exe`: a name read otherwise would say off on every PC.
    @Test func thisPCsStateIsReadAsWindowsOwnListHasIt() throws {
        let run = InstalledApps.captured(RunningPrograms.windowsFolder() + #"\System32\tasklist.exe"#, "/fo csv /nh", tool: "tasklist", seconds: 60)
        guard case .success(let result) = run, result.output.contains("\"System\"") else {
            Issue.record("tasklist said \(run)")
            return
        }
        #expect(MemoryCompression.read() == (result.output.contains("\"Memory Compression\"") ? .on : .off))
    }

    @Test func windowsIsGivenTimeToBegin() {
        var looks = 0
        #expect(MemoryCompression.wait(read: { looks += 1; return looks < 4 ? .off : .on }, pause: {}, tries: 40) == .on)
        #expect(looks == 4, "it stops at the first look that finds it")
        var pauses = 0
        #expect(MemoryCompression.wait(read: { .off }, pause: { pauses += 1 }, tries: 5) == .afterRestart)
        #expect(pauses == 5)
        #expect(MemoryCompression.wait(read: { nil }, pause: {}, tries: 2) == .afterRestart, "an unread list is no yes")
    }
}
