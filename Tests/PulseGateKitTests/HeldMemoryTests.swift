import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseGateKit

/// T271 (owner, 2026-12-24: too much goes to swap): an agent's ask is a guess. A film's render asked 6 GB and held 14 each time, and the gate let others in beside it as if it held six.
@Suite struct HeldMemoryTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000), gb: UInt64 = 1 << 30
    let folder = TestFolder("gate-held")
    var files: GateFiles { GateFiles(root: folder.url) }

    func row(_ pid: Int32, _ ppid: Int32, gb: UInt64, path: String = "/x", uid: UInt32 = 501) -> ProcessRow { ProcessRow(pid: pid, path: path, uid: uid, footprint: gb << 30, ppid: ppid) }

    @Test func aJobsWholeTreeCountsAtItsMost() {
        var most = MostMemory()
        let tree = [row(10, 1, gb: 1), row(11, 10, gb: 3), row(12, 11, gb: 9), row(20, 1, gb: 5), row(13, 10, gb: 7, uid: 0)]
        most.take([10], rows: tree, myUID: 501)
        #expect(most[10] == 13 * Self.gb && most[20] == nil, "its windows with it, no stranger's and no other user's")
        most.take([10, 20], rows: [row(10, 1, gb: 1), row(20, 1, gb: 5)], myUID: 501)
        #expect(most[10] == 13 * Self.gb && most[20] == 5 * Self.gb, "the most, not the last")
        // A step that asks for itself is a job of its own.
        most.take([30], rows: [row(30, 1, gb: 1), row(31, 30, gb: 0, path: "/Applications/Steinra.app/Contents/Helpers/steinra"), row(32, 31, gb: 8)], myUID: 501)
        #expect(most[30] == Self.gb && most[10] == nil, "and one that has ended is forgotten")
    }

    func run(_ name: String, _ gb: UInt64?, at folder: String = "/p/films", exit: Int32 = 0) -> JobRun {
        JobRun(name: name, folder: folder, seconds: 60, exit: exit, ended: Self.t0, memory: gb.map { $0 << 30 })
    }

    @Test func theEarlierRunsTellWhatAJobHolds() {
        #expect(PastRuns([run("film", 14)]).memory("film", in: "/p/films") == 14 * Self.gb, "one run is enough")
        #expect(PastRuns([run("film", 2), run("film", 14), run("film", 15), run("film", nil)]).memory("film", in: "/p/films") == 14 * Self.gb, "the middle one")
        #expect(PastRuns([run("film-3", 14)]).memory("film-4", in: "/p/films") == 14 * Self.gb, "another number of the same job")
        #expect(PastRuns([run("film-3", 14), run("film-4", 6)]).memory("film-4", in: "/p/films") == 6 * Self.gb, "its own word first")
        #expect(PastRuns([run("film", 14, at: "/p/other"), run("film", 14, exit: 1), run("film", nil)]).memory("film", in: "/p/films") == nil)
    }

    /// T303 (Cairn's report, 2026-12-25): `emu.sh`, no `--ram`, one run of 19.2 GB behind it, waited for 19.2 GB free and held 2.5.
    @Test func oneBigRunIsNoRule() {
        func counts(_ held: [UInt64], asked: UInt64?) -> UInt64? {
            PastRuns(held.map { run("emu", $0) }).counts(GateRequest(id: "a", name: "emu", folder: "/p/films", command: ["true"], needRAM: asked.map { $0 << 30 }, gpu: false,
                                                                     client: JobKey(pid: 1, started: nil), askedAt: Self.t0, via: "cli")).map { $0 >> 30 }
        }
        #expect(counts([19], asked: nil) == 8, "twice the 4 GB of a job that asked for nothing")
        #expect(counts([19], asked: 6) == 12 && counts([8], asked: 6) == 8)
        #expect(counts([19, 2], asked: nil) == nil && counts([19, 14], asked: 6) == 14, "of two the smaller: a job that needs it holds it twice")
        #expect(counts([19, 14, 15], asked: 6) == 15 && counts([19, 2, 3], asked: 6) == nil, "of three the middle")
        #expect(counts([], asked: nil) == nil)
        // Nobody asked, and three runs told: a suite of half a gigabyte waited for 8 GB free.
        #expect(counts([0, 0, 0], asked: nil) == 1 && counts([1, 3, 2], asked: nil) == 3, "the most of them, 1 GB at least")
        #expect(counts([2, 2], asked: nil) == nil && counts([1, 1, 5], asked: nil) == nil, "two are too few, and one that held more leaves the 4 GB")
        #expect(counts([1, 1, 1], asked: 4) == nil, "its agent's own word stands")
        // Its latest five: what it held in its youth is forgotten.
        #expect(counts([9, 1, 1, 1, 1, 1], asked: nil) == 1)
    }

    /// Asked at 6, held at 14: with 13 GB free beside the margin, the Mac's 4 GB or Windows' 2, there is no room for it any more, and its row says why.
    @Test func aJobIsCountedWithWhatItHeld() throws {
        func ask(_ id: String, _ name: String, child: Int32? = nil) throws {
            try files.ask(GateRequest(id: id, name: name, folder: "/p", command: ["true"], needRAM: 6 * Self.gb, gpu: false, client: JobKey(pid: 100, started: Self.t0), askedAt: Self.t0,
                                      child: child.map { JobKey(pid: $0, started: Self.t0) }, via: "cli"))
        }
        try ask("aa", "film")
        let reading = GateReading(availableRAM: 13 * Self.gb + Gate.margin, pressure: .normal, gpuBusy: 4, totalRAM: 32 * Self.gb)
        func look(_ held: UInt64?) -> GateDesk.Look {
            GateDesk.look(files: files, reading: reading, now: Self.t0 + 1, paused: [], held: { $0.name == "film" ? held.map { $0 << 30 } : nil }, mostOf: { $0 == 7 ? 5 * Self.gb : nil }) { _ in true }
        }
        let waits = look(14)
        #expect(waits.granted.isEmpty && waits.state.waiting.first?.need == 14 * Self.gb && files.request("aa")?.needRAM == 6 * Self.gb, "the agent's own word stays in its file")
        let less = look(3)
        #expect(less.granted == ["aa"] && less.state.running.first?.needRAM == 6 * Self.gb, "less than it asked: its agent may know better")
        try ask("aa", "film", child: 7)
        #expect(look(nil).state.running.first?.mostMemory == 5 * Self.gb && look(14).state.running.first?.needRAM == 14 * Self.gb)
        #expect(files.state()?.running.first?.mostMemory == 5 * Self.gb)
        // One that asked for nothing goes by what it holds.
        try files.ask(GateRequest(id: "bb", name: "film", folder: "/p", command: ["true"], needRAM: nil, gpu: false, client: JobKey(pid: 101, started: Self.t0), askedAt: Self.t0, via: "cli"))
        #expect(look(1).state.running.first { $0.id == "bb" }?.needRAM == Self.gb && look(nil).state.running.first { $0.id == "bb" }?.needRAM == Gate.defaultNeed)
        // The ledger takes Steinra's own number where the client wrote none.
        var runs = GateRuns()
        let job = GateState.Job(id: "x", name: "film", pid: 7, gpu: false, needRAM: 1, grantedAt: Self.t0, paused: false, mostMemory: 9 * Self.gb)
        _ = runs.look([job], awake: 0, now: Self.t0 + 1) { _ in nil }
        #expect(runs.look([], awake: 5, now: Self.t0 + 6) { _ in .init(id: "x", exitCode: 0, endedAt: Self.t0 + 5) }.first?.run.memory == 9 * Self.gb)
    }
}
