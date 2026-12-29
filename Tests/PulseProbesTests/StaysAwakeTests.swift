import Foundation
import PulseCore
import Testing
@testable import PulseProbes

/// T354: Steinra shared out the Mac at the lowest priority there is, and a client that may not see it took it for gone.
@Suite struct StaysAwakeTests {
    @MainActor @Test func itStaysAwakeOnlyWhileThereAreJobs() {
        var begun = 0, ended: [ObjectIdentifier] = []
        let token = NSObject(), stays = StaysAwake(begin: { begun += 1; return token }, end: { ended.append(ObjectIdentifier($0)) })
        stays.set(false)
        #expect(begun == 0 && ended.isEmpty)
        stays.set(true); stays.set(true)
        #expect(begun == 1 && ended.isEmpty, "one hold, however many looks")
        stays.set(false); stays.set(false)
        #expect(begun == 1 && ended == [ObjectIdentifier(token)], "with no job it naps as any app does")
        stays.set(true)
        #expect(begun == 2)
    }

    @Test func aJobSetForLaterIsNoWorkYet() {
        func state(waiting: [GateWait?], running: Int = 0) -> GateState {
            GateState(time: Date(), availableRAM: 1, pressure: .normal, gpuBusy: 0, waiting: waiting.enumerated().map { .init(id: "w\($0.offset)", name: "w", place: $0.offset + 1, wait: $0.element) },
                      running: (0..<running).map { .init(id: "r\($0)", name: "r", pid: 7, gpu: false, needRAM: 1, grantedAt: Date(), paused: false) })
        }
        let tomorrow = GateWait.timed(at: Date(timeIntervalSinceNow: 40_000))
        #expect(!StaysAwake.hasWork(state(waiting: [])) && !StaysAwake.hasWork(state(waiting: [tomorrow])))
        #expect(StaysAwake.hasWork(state(waiting: [tomorrow, .gpuJobStarting])) && StaysAwake.hasWork(state(waiting: [nil])) && StaysAwake.hasWork(state(waiting: [tomorrow], running: 1)))
    }

    /// The real call keeps the Mac's own sleep as he set it.
    @Test func theMacItselfMaySleep() throws {
        #expect(try Self.source("Sources/PulseProbes/StaysAwake.swift").contains("beginActivity(options: .userInitiatedAllowingIdleSystemSleep,"))
        let gate = try Self.source("Sources/Pulse/GateKeeper.swift")
        #expect(gate.contains("        state = look.state\n        stays.set(StaysAwake.hasWork(look.state))\n"))
        let asked = try #require(gate.range(of: "if !asked.isEmpty { stays.set(true) }")), read = try #require(gate.range(of: "await control.readAndObserve(step: step)"))
        #expect(asked.lowerBound < read.lowerBound, "before the first look at a new job, not after it")
    }
    static func source(_ path: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(path), encoding: .utf8)
    }

    @Test func aProgramThatIsHiddenIsNotGone() throws {
        #expect(ProcessProbe.isHidden(7) { _ in EPERM } && !ProcessProbe.isHidden(7) { _ in ESRCH } && !ProcessProbe.isHidden(7) { _ in 0 } && !ProcessProbe.isHidden(0) { _ in EPERM } && !ProcessProbe.isHidden(-1) { _ in EPERM })
        let mine = JobKey(pid: getpid(), started: ProcessProbe.started(getpid()))
        #expect(ProcessProbe.mayRun(mine) && ProcessProbe.alive(mine))
        #expect(!ProcessProbe.mayRun(JobKey(pid: getpid(), started: Date(timeIntervalSince1970: 1_000))), "another program with its number")
        #expect(!ProcessProbe.mayRun(JobKey(pid: 1_000_000, started: nil)), "no such process: macOS counts to 99,999")
        // launchd is root's: a signal to it is not permitted, as every program is to a command in the sandbox.
        #expect(ProcessProbe.isHidden(1))
    }
}
