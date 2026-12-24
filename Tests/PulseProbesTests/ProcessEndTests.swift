import Darwin
import Dispatch
import Foundation
import Testing
import PulseCore
@testable import PulseProbes

/// T292: how macOS tells a process's end, as the sound at a job's end needs it.
@Suite struct ProcessEndTests {
    /// Not reaped yet it still answers `kill(pid, 0)`; to `alive` it is over, so its end is believed at once.
    @Test func oneThatHasEndedIsNotAliveBeforeItsParentHasTakenNote() throws {
        var pid: pid_t = 0
        let argv: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sleep"), strdup("30"), nil]
        defer { argv.forEach { free($0) } }
        try #require(posix_spawn(&pid, "/bin/sleep", nil, nil, argv, nil) == 0)
        let key = JobKey(pid: pid, started: try #require(ProcessProbe.started(pid)))
        #expect(ProcessProbe.alive(key))
        let told = DispatchSemaphore(value: 0), source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
        source.setEventHandler { told.signal() }
        source.activate()
        #expect(told.wait(timeout: .now() + 0.3) == .timedOut, "it runs")
        kill(pid, SIGKILL)
        #expect(told.wait(timeout: .now() + 10) == .success)
        #expect(kill(pid, 0) == 0 && !ProcessProbe.alive(key))
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        source.cancel()
    }
}
