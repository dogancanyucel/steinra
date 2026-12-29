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
        #expect(PastRuns([run("film", 14, at: "/p/other"), run("film", nil)]).memory("film", in: "/p/films") == nil)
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

    /// T350 (Cairn's report, 2026-12-28): a suite asked with one emulator, 7 GB, waited for the 13.4 of its runs with two, and "asks 13.4 GB" did not say whose number that was.
    @Test func aRaisedAskSaysBothNumbers() throws {
        func ask(_ id: String, _ ram: UInt64?) throws {
            try files.ask(GateRequest(id: id, name: "suite-" + id, folder: "/p", command: ["true"], needRAM: ram.map { $0 * Self.gb }, gpu: false, client: JobKey(pid: 100, started: Self.t0), askedAt: Self.t0, via: "cli"))
        }
        try ask("aa", 7); try ask("bb", 14); try ask("cc", nil)
        let reading = GateReading(availableRAM: 8 * Self.gb, pressure: .normal, gpuBusy: 0, totalRAM: 32 * Self.gb)
        let look = GateDesk.look(files: files, reading: reading, now: Self.t0 + 1, paused: [], held: { _ in 13 * Self.gb }) { _ in true }
        let rows = Dictionary(uniqueKeysWithValues: look.state.waiting.map { ($0.id, $0) })
        #expect(rows["aa"]?.asked == 7 * Self.gb && rows["aa"]?.need == 13 * Self.gb)
        #expect(rows["bb"]?.asked == nil && rows["cc"]?.asked == nil && rows["cc"]?.need == 13 * Self.gb, "the ask stands; nobody asked")
        let told = "it waits for the 13.0 GB its earlier runs held, not for the 7.0 GB asked — a run of another kind gets a --name of its own"
        let status = GateText.status(look.state, running: true, now: Self.t0 + 1).split(separator: "\n").filter { $0.contains("suite-") }
        #expect(status.first { $0.contains("suite-aa") }.map { $0.contains(" — asks 7.0 GB, counts with 13.0 GB, starts at ") && $0.contains(told) } == true, "\(status)")
        #expect(status.filter { !$0.contains("suite-aa") }.allSatisfy { !$0.contains("counts with") && !$0.contains("earlier runs held") } && status.count == 3, "\(status)")
        // Its own `steinra run` and job_status read the same row; no other wait is told of the memory.
        var row = try #require(rows["aa"])
        #expect(GateText.describe(row, in: look.state, now: Self.t0 + 1).contains(told))
        row.wait = .gpuJobStarting
        #expect(!GateText.describe(row, now: Self.t0 + 1).contains("earlier runs held"))
        // "For the 7.0 GB its earlier runs held, not for the 7.0 GB asked" reads as a fault.
        let near = GateDesk.look(files: files, reading: reading, now: Self.t0 + 1, paused: [], held: { _ in 7 * Self.gb + (20 << 20) }) { _ in true }
        #expect(near.state.waiting.first { $0.id == "aa" }.map { $0.asked == nil && $0.need == 7 * Self.gb + (20 << 20) } == true)
        // An older `steinra` and an older state do without it.
        let data = try JSONEncoder().encode(rows["bb"])
        #expect(try JSONDecoder().decode(GateState.Waiting.self, from: data) == rows["bb"] && !String(decoding: data, as: UTF8.self).contains("asked"))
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

    /// T315, T316 (owner, 2026-12-26): what the look writes down, and what a waiting agent and `steinra status` read of it.
    @Test func aWaitingAgentIsToldWhenItsJobStarts() throws {
        func ask(_ id: String, _ name: String, _ need: UInt64, child: Int32? = nil) throws {
            try files.ask(GateRequest(id: id, name: name, folder: "/p", command: ["true"], needRAM: need * Self.gb, gpu: false, client: JobKey(pid: 100, started: Self.t0), askedAt: Self.t0,
                                      child: child.map { JobKey(pid: $0, started: Self.t0) }, via: "cli"))
        }
        try ask("aa", "film", 7, child: 7)
        try files.write(grant: GateGrant(id: "aa", grantedAt: Self.t0))
        try ask("bb", "suite", 7)
        func look(free: UInt64, spilled: UInt64? = nil, takes: TimeInterval? = 600, worked: TimeInterval? = nil, came: UInt64? = 7) -> GateState {
            var reading = GateReading(availableRAM: free * Self.gb, pressure: .normal, gpuBusy: 4, totalRAM: 32 * Self.gb, cpuBusy: 50)
            reading.isSpilling = spilled != nil
            return GateDesk.look(files: files, reading: reading, now: Self.t0 + 120, paused: [], runs: { $0.name == "film" ? takes.map { [$0] } ?? [] : [] }, worked: { $0 == 7 ? worked : nil }, mostOf: { $0 == 7 ? 2 * Self.gb : nil },
                                 took: { $0.name == "film" ? came.map { $0 * Self.gb } : nil }, spilled: spilled ?? 0) { _ in true }.state
        }
        let now = Self.t0 + 120, s = look(free: 12), w = try #require(s.waiting.first)
        #expect(s.running.first?.stillGrows == 5 * Self.gb && w.wait == .memory(need: 7 * Self.gb, available: 7 * Self.gb, startsAt: 7 * Self.gb + Gate.margin))
        #expect(w.expectedAt == Self.t0 + 600 && w.expectedAfter == "film")
        #expect(files.state()?.waiting.first == w && files.state()?.running.first?.stillGrows == 5 * Self.gb, "the file says it too")
        #expect(GateText.describe(w, in: s, now: now) == "7.0 GB free, short of its start — waiting for memory; expected to start within about 8 min, once film ends — keep waiting, do not start it a second time")
        let status = GateText.status(s, running: true, now: now)
        #expect(status.contains("memory: 12.0 GB free · pressure normal · 5.0 GB of it kept for running jobs that still grow\n") && status.contains("expected to start within about 8 min, once film ends"))
        #expect(GateText.describe(w, in: s, now: Self.t0 + 700).contains("within about 1 min"), "never none")
        #expect(look(free: 12, worked: 300).waiting.first?.expectedAt == now + 300, "by what it has worked, as My jobs counts it, not by when it was let run (T347)")
        // A few megabytes are nothing to tell: "0.0 GB of it kept" stood there for minutes (T353).
        var little = s
        little.running[0].stillGrows = 40 << 20
        #expect(GateText.status(little, running: true, now: now).contains("memory: 12.0 GB free · pressure normal\n"))
        little.running[0].stillGrows = 60 << 20
        #expect(GateText.status(little, running: true, now: now).contains(" · 0.1 GB of it kept for running jobs that still grow\n"))
        // Nobody knows how long the film takes.
        let blind = look(free: 12, takes: nil), b = try #require(blind.waiting.first)
        #expect(b.expectedAt == nil && GateText.describe(b, in: blind, now: now).hasSuffix("; no time can be said: nobody knows how long film still takes — keep waiting, do not start it a second time"))
        // The agent's own ask stands for a job without a past.
        #expect(look(free: 12, came: nil).running.first?.stillGrows == 5 * Self.gb)
        // Before the ledger is read Windows' book says "nobody is small" of it: the ask stands, and nothing is added up past its end (T318).
        #expect(look(free: 12, came: .max >> 30).running.first?.stillGrows == 5 * Self.gb)
        // Memory runs over to the SSD: room or not, nothing new starts, and it says why.
        let spill = look(free: 28, spilled: 3 * Self.gb), x = try #require(spill.waiting.first)
        #expect(spill.spilling == 3 * Self.gb && x.wait == .pressure(.warning))
        #expect(GateText.describe(x, in: spill, now: now).hasPrefix("memory runs over: \(GateText.system) moved 3.0 GB of it to the SSD in the last minute — nothing new starts until that stops; "))
        #expect(GateText.status(spill, running: true, now: now).contains("\nmemory runs over to the SSD: 3.0 GB in the last minute"))
        #if os(Windows)
        #expect(GateText.system == "Windows")
        #else
        #expect(GateText.system == "macOS")
        #endif
        #expect(s.spilling == nil && !GateText.status(s, running: true, now: now).contains("runs over"))
    }

    /// The words an older state was written with are still read, and one written now by an older `steinra`: every new field may be missing.
    @Test func aStateWithoutTheNewWordsIsRead() throws {
        let w = try JSONDecoder().decode(GateState.Waiting.self, from: Data(#"{"id":"a","name":"n","place":1}"#.utf8))
        #expect(w.expectedAt == nil && w.expectedAfter == nil && !GateText.describe(w).contains("no time can be said"))
    }

    /// The Mac's keeper hands all of it over.
    @Test func theMacsKeeperTellsTheGateOfSwapAndOfEarlierRuns() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let keeper = try String(contentsOf: repo.appendingPathComponent("Sources/Pulse/GateKeeper.swift"), encoding: .utf8)
        #expect(keeper.contains("        reading.isSpilling = s.swap.isSpilling\n") && keeper.contains("GateDesk.look(files: files, reading: read,") && keeper.contains("pressed: order.pressed, spilled: spilled, holds: holds, outside: { outside },") && keeper.contains("holds = control.holds(state)\n"))
        #expect(keeper.contains("control.readOlder(than: Self.renderReadMaxAge) ? [] : control.outside(state)\n"), "never by an old list")
        let control = try String(contentsOf: repo.appendingPathComponent("Sources/Pulse/WorkControl.swift"), encoding: .utf8)
        #expect(control.contains("let atGate = Set((state?.running ?? []).flatMap { [$0.pid, $0.client].compactMap { $0 } }), table"), "a job is known by its command before its process (T341)")
        #expect(keeper.contains("took: { past.memory($0.name, in: $0.folder) },") && keeper.contains(": j.stillGrows.map { Gate.Loading(need: $0, gpu: false) }"))
        let sampler = try String(contentsOf: repo.appendingPathComponent("Sources/Pulse/Sampler.swift"), encoding: .utf8)
        #expect(sampler.contains("        swap.take(memory?.swapUsed, at: now)\n") && sampler.contains("writer: whoWrites, isClearing: system.isClearing(now: now), swap: swap,"))
    }

    /// T314 (fault report of 2026-12-25): a suite that waited for a job Steinra had stopped looked hung, and `steinra status` named nobody.
    @Test func theStatusNamesWhatSteinraHolds() throws {
        let reading = GateReading(availableRAM: 12 * Self.gb, pressure: .normal, gpuBusy: 4, totalRAM: 32 * Self.gb)
        func state(_ holds: [GateState.Hold]) -> GateState { GateDesk.look(files: files, reading: reading, now: Self.t0, paused: [], holds: holds) { _ in true }.state }
        let two = [GateState.Hold(name: "bench", pid: 7, isPaused: true, why: .behind, since: Self.t0, behind: "film"), GateState.Hold(name: "build", pid: 8, isPaused: false, why: .first)]
        let s = state(two)
        #expect(files.state()?.holds == two && state([]).holds == nil)
        let text = GateText.status(s, running: true, now: Self.t0)
        #expect(text.contains("\nheld by Steinra: 2\n  bench · pid 7 · stands still since \(GateClock.local(Self.t0)): the owner put it behind film — goes on by itself once that has ended; it does not hang, do not start it a second time\n"))
        #expect(text.contains("\n  build · pid 8 · runs slowed: the owner put another project first") && !GateText.status(state([]), running: true, now: Self.t0).contains("held by"))
        #expect(!GateText.status(s, running: false, now: Self.t0).contains("held by"), "closed, it woke them")
    }

    /// T340, 2026-12-27 18:52: two emulators had held 13.4 GB in a run with one test red, were let in as the 5 GB asked, and memory ran over beside a build.
    @Test func aRunThatEndedRedTellsWhatTheJobHolds() {
        func run(_ gb: UInt64?, _ exit: Int32?, at: TimeInterval) -> JobRun {
            JobRun(name: "emulators", folder: "/p/cairn", seconds: 1500, exit: exit, ended: Self.t0 + at, memory: gb.map { $0 * Self.gb })
        }
        func counts(_ runs: [JobRun], asked: UInt64? = 5) -> UInt64? {
            PastRuns(runs).counts(GateRequest(id: "a", name: "emulators", folder: "/p/cairn", command: ["true"], needRAM: asked.map { $0 * Self.gb }, gpu: false,
                                              client: JobKey(pid: 100, started: Self.t0), askedAt: Self.t0, via: "cli")).map { $0 / Self.gb }
        }
        #expect(counts([run(13, 1, at: 0)]) == 10, "one run is trusted to twice the ask, red as green")
        #expect(counts([run(13, 1, at: 0), run(14, nil, at: 9), run(13, 1, at: 20)]) == 13)
        // One that broke off early held less: it does not bring down what the good ones told.
        #expect(counts([run(8, 0, at: 0), run(1, 1, at: 9), run(1, 1, at: 20)]) == 8)
        #expect(counts([run(6, 0, at: 0), run(9, 1, at: 9), run(9, 1, at: 20)]) == 9)
        #expect(counts([run(nil, 1, at: 0)]) == nil)
        // Less than the 4 GB of a job that asked for nothing is told by good runs alone.
        #expect(counts([run(1, 1, at: 0), run(1, 1, at: 9), run(1, 1, at: 20)], asked: nil) == nil && counts([run(1, 0, at: 0), run(1, 0, at: 9), run(1, 0, at: 20)], asked: nil) == 1)
        let red = PastRuns([run(13, 1, at: 0), run(13, 1, at: 9), run(13, 1, at: 20)])
        #expect(red.of("emulators", in: "/p/cairn").isEmpty && red.memory("emulators", in: "/p/cairn") == 13 * Self.gb, "no time is told by them")
    }

    /// T334, 2026-12-27: two emulators held 4 GB beside the line, and the job that lacked 5 was told only that no job here gives it the room.
    @Test func aJobThatWaitsForMemoryIsToldWhoHoldsItOutsideTheLine() throws {
        let client = JobKey(pid: 4_100, started: Self.t0)
        try files.ask(GateRequest(id: "stills", name: "sinew-stills", folder: "/tmp", command: ["true"], needRAM: 10 * Self.gb, gpu: false, client: client, askedAt: Self.t0, via: "cli"))
        let two = [GateState.Outside(name: "cairn-\nemulator", bytes: 5 * Self.gb / 2, of: "Cairn"), GateState.Outside(name: "ffmpeg", bytes: Self.gb)]
        var asked = 0
        func state(free: UInt64, _ outside: [GateState.Outside]) -> GateState {
            let reading = GateReading(availableRAM: free * Self.gb, pressure: .normal, gpuBusy: 4, totalRAM: 32 * Self.gb)
            return GateDesk.look(files: files, reading: reading, now: Self.t0, paused: [], outside: { asked += 1; return outside }) { _ in true }.state
        }
        let s = state(free: 8, two), row = GateText.describe(try #require(s.waiting.first), in: s, now: Self.t0), line = "cairn- emulator holds 2.5 GB (Cairn), ffmpeg holds 1.0 GB"
        #expect(files.state()?.outside == two)
        #expect(row.hasSuffix("no job here gives it the room by ending; outside the line \(line) — keep waiting, do not start it a second time"), "\(row)")
        #expect(GateText.status(s, running: true, now: Self.t0).contains("\noutside the line: \(line)\n"))
        let four = GateText.outsideLine((1...4).map { GateState.Outside(name: "j\($0)", bytes: Self.gb) })
        #expect(four.hasSuffix("j3 holds 1.0 GB and 1 more"))
        let none = state(free: 8, [])
        #expect(none.outside == nil && !GateText.status(none, running: true, now: Self.t0).contains("outside the line") && asked == 2)
        #expect(state(free: 20, two).outside == nil && asked == 2, "it starts: nobody asks")
    }

    @Test func whoHoldsAJob() {
        typealias H = GateState.Hold
        func why(_ paused: Bool, _ level: Conductor.Level? = nil, heat: Bool = false, behind: String? = nil, order: Bool = false, yields: Bool = false) -> H.Why? {
            H.why(isPaused: paused, level: level, forHeat: heat, behind: behind, inOrder: order, yields: yields)
        }
        #expect(why(true) == .owner && why(true, order: true) == .order && why(true, behind: "a", order: true) == .behind)
        #expect(why(true, .paused, order: true) == .memory && why(true, .paused, heat: true, order: true) == .heat, "the conductor wakes it, not the order")
        #expect(why(true, .slowed) == .owner, "slowed for memory, and paused by him since")
        #expect(why(false, .slowed) == .memory && why(false, .slowed, heat: true, yields: true) == .heat && why(false, yields: true) == .first && why(false) == nil)
    }
}
