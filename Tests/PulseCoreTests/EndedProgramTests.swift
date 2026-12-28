import Foundation
import Testing
@testable import PulseCore

/// T341: a program that has given its exit code and hangs in its own exit is no work to anybody, however much of the processor its last thread takes. Gatherfall's Unreal span there for four hours on a
/// whole core, stood for a render at the gate, and an idle laptop kept a job of 4.7 GB waiting beside 5 free ones for three and a half.
@Suite struct EndedProgramTests {
    static let unreal = "C:\\Users\\me\\Epic Games\\UE_5.9\\Engine\\Binaries\\Win64\\UnrealEditor.exe"
    static let game: [Int32: [String]] = [70: ["UnrealEditor.exe", "C:\\Projects\\sinew\\Sinew.uproject", "-game", "-unattended"]]

    static func ended(_ p: WinProcess) -> WinProcess {
        var p = p
        p.hasEnded = true
        return p
    }
    static func key(_ p: WinProcess) -> JobKey { JobKey(pid: p.pid, started: p.started) }

    /// The very shape: started through a `steinra run` that was killed, so its parent is gone; the same process while its program still ran is a render.
    @Test func anUnrealThatHasEndedRendersNothingOnAWholeCore() {
        let runs = WinWorkTests.p(70, 7000, Self.unreal, cpu: 500, age: 900)
        let before = WinWorkTests.find([runs], busy: [70: 100], args: Self.game), after = WinWorkTests.find([Self.ended(runs)], busy: [70: 100], args: Self.game)
        #expect(before.map(\.kind) == [.render] && before.first?.hasEnded == false, "\(before)")
        // Its row stays, with what it takes: his Stop is what clears it away.
        #expect(after.map(\.kind) == [.command] && after.first?.hasEnded == true && after.first.map { abs(($0.cpuPercent ?? 0) - 100) < 0.01 } == true, "\(after)")
        #expect(before.first?.canBePlaced == true && after.first?.canBePlaced == false && after.first?.joinsOrder == false)
        // Nor may it render while a read cannot tell what it uses.
        #expect(WinWork.mayRender([runs], previous: [:], interval: 0) && !WinWork.mayRender([Self.ended(runs)], previous: [:], interval: 0))
    }

    /// Held by a pause it is no render either; an ffmpeg, which is one at any CPU, the same.
    @Test func noProgramRendersOnceItHasEnded() {
        let held = WinWorkTests.p(70, 7000, Self.unreal, age: 900, suspended: true), film = WinWorkTests.p(71, 13584, WinWorkTests.ffmpeg, age: 900)
        #expect(WinWorkTests.find([held], args: Self.game).map(\.kind) == [.render] && WinWorkTests.find([Self.ended(held)], args: Self.game).map(\.kind) == [.command])
        #expect(WinWorkTests.inSession([film]).contains { $0.kind == .render } && !WinWorkTests.inSession([Self.ended(film)]).contains { $0.kind == .render })
    }

    /// What it had started works on: that row is a job at work, whatever its first process did.
    @Test func aJobWhoseChildWorksOnIsNotOver() {
        let root = Self.ended(WinWorkTests.p(80, 13584, WinWorkTests.python, age: 900)), film = WinWorkTests.p(81, 80, WinWorkTests.ffmpeg, age: 800)
        let args: [Int32: [String]] = [80: ["python", "C:/x/feeder.py"]]
        let rows = WinWorkTests.inSession([root, film], busy: [81: 300], args: args).filter { $0.kind != .claudeSession }
        #expect(rows.map(\.pid) == [80] && rows.first?.kind == .render && rows.first?.hasEnded == false, "\(rows)")
        #expect(WinWorkTests.inSession([root, Self.ended(film)], args: args).first { $0.pid == 80 }?.hasEnded == true)
    }

    /// A job of the gate's whose `steinra run` still waits for it, and one whose script waits for an ended Blender.
    @Test func aGateJobsRowKnowsItToo() {
        let client = WinWorkTests.p(300, 13584, WinWorkTests.steinraExe, age: 900), game = WinWorkTests.p(70, 300, Self.unreal, age: 890)
        let row = WinWorkTests.inSession([client, Self.ended(game)], busy: [70: 100], args: Self.game).first { $0.pid == 70 }
        #expect(row?.viaGate == true && row?.kind == .command && row?.hasEnded == true, "\(String(describing: row))")
        let script = WinWorkTests.p(71, 300, WinWorkTests.python, age: 890), blender = WinWorkTests.p(72, 71, WinWorkTests.blender, age: 880)
        let waits = WinWorkTests.inSession([client, script, Self.ended(blender)], busy: [72: 100], args: [71: ["python", "shots.py"]]).first { $0.pid == 71 }
        #expect(waits?.viaGate == true && waits?.kind == .command && waits?.hasEnded == false, "the script lives: \(String(describing: waits))")
    }

    /// Its chat's card said "working" for as long as it span.
    @Test func itsChatIsNotAtWorkForIt() {
        let runs = WinWorkTests.p(70, 13584, Self.unreal, age: 900)
        let before = WinWorkTests.inSession([runs], busy: [70: 100], args: Self.game), after = WinWorkTests.inSession([Self.ended(runs)], busy: [70: 100], args: Self.game)
        #expect(after.first { $0.pid == 70 }?.session == 5904, "set up: it is that chat's: \(after)")
        #expect(SessionActivity.busySessions(before) == [5904] && SessionActivity.busySessions(after).isEmpty)
        // Nor "nobody can say" while its CPU is unread.
        let unread = WinWork.find(WinWorkTests.session + [Self.ended(runs)], previous: [:], interval: 0, now: WinWorkTests.t0, cwd: { _ in WinWorkTests.steinra }, arguments: { Self.game[$0] })
        #expect(unread.contains { $0.pid == 70 && $0.cpuPercent == nil } && SessionActivity.unreadSessions(unread).isEmpty)
    }

    /// The order's own shape of it: the job behind stood paused until the ended one had left Windows' list.
    @Test func theOrderGoesOnToTheNext() throws {
        let w = WinJobsTests.laptop()
        var j = WinJobsTests.jobs(w)
        _ = WinJobsTests.look(&j, w, at: 0, WinJobsTests.room(0.5))
        j.add(w.key(20), now: WinJobsTests.t0, reading: WinJobsTests.room(0.5))
        j.add(w.key(30), now: WinJobsTests.t0, reading: WinJobsTests.room(0.5))
        try #require(j.held[w.key(30)] == [w.key(30)] && j.order.entries.map(\.key.pid) == [20, 30], "set up: it waits behind the first")
        // Its first process alone: what it had started works on, and so does the job.
        let first = try #require(w.processes.firstIndex { $0.pid == 20 }), helper = try #require(w.processes.firstIndex { $0.pid == 21 })
        w.processes[first].hasEnded = true
        _ = WinJobsTests.look(&j, w, at: 2, WinJobsTests.room(0.5))
        #expect(j.over.isEmpty && j.held[w.key(30)] != nil && j.order.entries.map(\.key.pid) == [20, 30])
        w.processes[helper].hasEnded = true
        _ = WinJobsTests.look(&j, w, at: 4, WinJobsTests.room(0.5))
        #expect(j.over == [w.key(20), w.key(21)] && j.living.contains(w.key(20)), "Windows has it still")
        #expect(j.held.isEmpty && j.order.entries.map(\.key.pid) == [30] && j.order.isRunning(w.key(30)), "\(w.log)")
        // It does not come back by itself, however long it hangs, and his Stop still reaches it.
        for s in stride(from: 6.0, through: 60, by: 6) { #expect(WinJobsTests.look(&j, w, at: s, WinJobsTests.room(0.5)) == 0) }
        #expect(j.order.entries.map(\.key.pid) == [30] && j.members(of: w.key(20)) == [w.key(20), w.key(21)])
    }

    /// An editor that an app opened has a row only while it renders: ended it has none, and the order's place of it goes all the same.
    @Test func anEntryWithoutARowOfItsOwnLeavesTheOrderToo() throws {
        let w = WinJobsTests.laptop()
        w.processes += [WinJobsTests.p(50, 1, "C:\\tools\\napp.exe", age: 700), WinJobsTests.p(51, 50, "C:\\tools\\blender.exe", age: 600)]
        var j = WinJobsTests.jobs(w), nanos: UInt64 = 0
        func look(at s: TimeInterval) {
            let i = w.processes.firstIndex { $0.pid == 51 }!, before = [Int32(51): nanos]
            nanos += 4_000_000_000
            w.processes[i].cpuNanos = nanos
            let now = WinJobsTests.t0.addingTimeInterval(s), rows = WinWork.find(w.processes, previous: before, interval: 2, now: now, ownPID: 99, cwd: { _ in nil })
            j.observe(processes: w.processes, work: rows, readAt: now, reading: WinJobsTests.room(0.5))
        }
        look(at: 0)
        j.add(w.key(51), now: WinJobsTests.t0, reading: WinJobsTests.room(0.5))
        j.add(w.key(30), now: WinJobsTests.t0, reading: WinJobsTests.room(0.5))
        try #require(j.order.entries.map(\.key.pid) == [51, 30] && j.held[w.key(30)] != nil, "set up: \(j.work)")
        w.processes[w.processes.firstIndex { $0.pid == 51 }!].hasEnded = true
        look(at: 2)
        #expect(!j.work.contains { $0.pid == 51 } && j.order.entries.map(\.key.pid) == [30] && j.held.isEmpty, "\(j.work)")
    }
}
