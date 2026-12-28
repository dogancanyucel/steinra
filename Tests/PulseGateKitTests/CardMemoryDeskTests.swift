import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseGateKit

/// T357: the gate's look counts what each job holds of the graphics card's own memory; what the waiting agent and `steinra status` read of it, and what the ledger keeps.
@Suite struct CardMemoryDeskTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000), gb: UInt64 = 1 << 30, mb: UInt64 = 1 << 20
    let folder = TestFolder("gate-card")
    var files: GateFiles { GateFiles(root: folder.url) }

    func ask(_ id: String, gpu: Bool = true, child: Int32? = nil, needCard: UInt64? = nil) throws {
        var r = GateRequest(id: id, name: id, folder: "/p/game", command: ["true"], needRAM: 2 * Self.gb, gpu: gpu, client: JobKey(pid: 100, started: Self.t0), askedAt: Self.t0,
                            child: child.map { JobKey(pid: $0, started: Self.t0) }, via: "cli")
        r.needCard = needCard
        try files.ask(r)
    }
    /// The windows of that morning, let run at `t0`.
    func windowsRun() throws {
        try ask("windows", child: 7)
        try files.write(grant: GateGrant(id: "windows", grantedAt: Self.t0))
    }
    static func own(_ mb: UInt64) -> PastRuns.OnCard { .init(own: mb * Self.mb) }

    /// - free: of a card of 4,000 MB; nil on a machine without one. - holds: what the windows' programs hold there now and held at the most.
    func look(free: UInt64?, holds: (now: UInt64, most: UInt64)? = nil, past: [String: PastRuns.OnCard] = [:], after seconds: TimeInterval = 900) -> GateDesk.Look {
        var reading = GateReading(availableRAM: 24 * Self.gb, pressure: .normal, gpuBusy: 24, totalRAM: 32 * Self.gb)
        reading.card = free.map { CardMemory(total: 4_000 * Self.mb, free: $0 * Self.mb) }
        return GateDesk.look(files: files, reading: reading, now: Self.t0 + seconds, paused: [],
                             onCard: { pid in pid == 7 ? holds.map { .init(now: $0.now * Self.mb, most: $0.most * Self.mb) } : nil }, card: { past[$0.name] ?? .init() }) { _ in true }
    }

    @Test func theSecondJobWaitsForTheCardAndIsToldWhy() throws {
        try windowsRun()
        try ask("game")
        let past = ["game": Self.own(3_463)], look = look(free: 1_800, holds: (1_700, 1_900), past: past), s = look.state, w = try #require(s.waiting.first)
        #expect(look.granted.isEmpty && w.wait == .card(need: 3_463 * Self.mb, free: 1_600 * Self.mb), "two hundred it held a moment ago are kept for the windows")
        #expect(look.stuck == ["game"], "the windows hold what it waits for: slowed for it they would hold it longer")
        #expect(s.card == CardMemory(total: 4_000 * Self.mb, free: 1_800 * Self.mb) && s.running.first?.card == 1_700 * Self.mb && s.running.first?.mostCard == 1_900 * Self.mb)
        #expect(files.state()?.waiting.first == w && files.state()?.card == s.card && files.state()?.running.first?.mostCard == 1_900 * Self.mb, "the file says it too")
        #expect(GateText.describe(w, in: s, now: s.time) == "the graphics card has 1.6 GB of its own memory left beside the jobs on it, and this one is counted with 3.4 GB — starts once there is room for both; "
                + "on it now windows with 1.7 GB; no time can be said: nobody knows how long windows still takes — keep waiting, do not start it a second time")
        let status = GateText.status(s, running: true, now: s.time)
        #expect(status.contains("\nGPU: 24 % busy · 1.8 GB free of the card's own 3.9 GB of memory\n") && status.contains("\n  windows [GPU] · pid 7 · needs 2.0 GB · 1.7 GB on the card · from "))
        // Until that morning, and on a machine whose GPU works in the one memory.
        let blind = self.look(free: nil, holds: (1_700, 1_900), past: past)
        #expect(blind.granted == ["game"] && blind.state.card == nil && blind.state.running.allSatisfy { $0.card == nil && $0.mostCard == nil })
        #expect(GateText.status(blind.state, running: true, now: s.time).contains("\nGPU: 24 % busy\n") && !GateText.status(blind.state, running: true, now: s.time).contains("card"))
    }

    @Test func aStrangerIsCountedByItsProjectElseWaitsForAnEmptyCard() throws {
        try windowsRun()
        try ask("new")
        func need(free: UInt64, _ past: PastRuns.OnCard) -> UInt64? {
            guard case .card(let need, _)? = look(free: free, holds: (1_800, 1_800), past: ["new": past, "windows": Self.own(1_800)]).state.waiting.first?.wait else { return nil }
            return need / Self.mb
        }
        #expect(need(free: 1_900, .init(project: 3_400 * Self.mb)) == 3_400)
        #expect(need(free: 1_900, .init()) == 4_000 && need(free: 3_800, .init()) == 4_000, "nobody knows what it takes: on the first day that is every job")
        #expect(need(free: 1_900, .init(project: 900 * Self.mb)) == nil, "it fits beside them, and starts")
        for id in ["windows", "new"] { files.withdraw(id) }
        try ask("other")
        #expect(look(free: 500).granted == ["other"], "with nobody of the gate's there it starts, whatever the owner's own programs hold")
    }

    /// Nobody has measured the windows yet: the card is theirs while they open, not for as long as they run.
    @Test func aGuessIsKeptForAYoungJobAlone() throws {
        try windowsRun()
        try ask("clip")
        let clip = Self.own(1_443)
        #expect(look(free: 3_000, holds: (100, 100), past: ["clip": clip], after: 300).state.waiting.first?.wait == .card(need: 1_443 * Self.mb, free: 0))
        #expect(look(free: 3_000, holds: (100, 100), past: ["clip": clip, "windows": Self.own(1_800)], after: 660).state.waiting.first?.wait == .card(need: 1_443 * Self.mb, free: 1_300 * Self.mb), "what earlier runs held is kept to its end")
        #expect(look(free: 3_000, holds: (100, 100), past: ["clip": clip], after: 660).granted == ["clip"])
    }

    /// A request is another program's file: what it says of the card is not asked.
    @Test func theCardIsCountedByTheGateAlone() throws {
        try windowsRun()
        try ask("small", needCard: 1)
        #expect(look(free: 1_800, holds: (1_800, 1_800), past: ["small": Self.own(3_463)]).state.waiting.first?.wait == .card(need: 3_463 * Self.mb, free: 1_800 * Self.mb))
        try ask("small", needCard: .max)
        #expect(look(free: nil).granted == ["small"], "nor where there is none")
    }

    /// Two that asked at once: the second is judged with the first one's part gone, in the very look that lets it run.
    @Test func oneJustLetRunIsOnTheCardAlready() throws {
        try ask("a", gpu: false)
        try ask("b", gpu: false)
        let look = look(free: 3_900, past: ["a": Self.own(2_500), "b": Self.own(2_500)])
        #expect(look.granted == ["a"] && look.state.waiting.first?.wait == .card(need: 2_500 * Self.mb, free: 1_400 * Self.mb))
    }

    @Test func theLedgerKeepsTheMostEachRunHeldThere() throws {
        var book = GateBook(), job = GateState.Job(id: "x", name: "game", pid: 7, gpu: true, needRAM: 1, grantedAt: Self.t0, paused: false, folder: "/p/game")
        let request = GateRequest(id: "y", name: "game", folder: "/p/game", command: ["true"], needRAM: nil, gpu: true, client: JobKey(pid: 1, started: nil), askedAt: Self.t0, via: "cli")
        #expect(book.onCard(request) == .init(), "nobody has read the ledger yet")
        book.take(PastRuns())
        (job.card, job.mostCard) = (900 * Self.mb, 3_463 * Self.mb)
        _ = book.look([job], now: Self.t0 + 1) { _ in nil }
        let run = try #require(book.look([], now: Self.t0 + 60) { _ in .init(id: "x", exitCode: 3, endedAt: Self.t0 + 59) }.first)
        #expect(run.card == 3_463 * Self.mb && book.onCard(request) == .init(own: 3_463 * Self.mb, project: 3_463 * Self.mb), "the next one is known by it, though it ended with an error")
        #expect(try JSONDecoder().decode(JobRun.self, from: JSONEncoder().encode(run)) == run)
        let old = try JSONDecoder().decode(JobRun.self, from: Data(#"{"name":"game","folder":"/p/game","seconds":60,"exit":0,"ended":1}"#.utf8))
        #expect(old.card == nil, "a line of an older Steinra")
    }

    /// The laptop's keeper reads the card before the gate judges, and hands over what each job holds and what the ledger knows.
    @Test func theLaptopsKeeperHandsItOver() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let keeper = try String(contentsOf: repo.appendingPathComponent("Sources/PulseWin/GateKeeper.swift"), encoding: .utf8)
        let judge = try #require(keeper.range(of: "func lookAtGate(").flatMap { from in keeper.range(of: "alive: WorkProbe.alive)", range: from.upperBound..<keeper.endIndex).map { keeper[from.lowerBound..<$0.upperBound] } })
        #expect(judge.contains("    countGateCard()\n    reading.card = gateCard.memory\n") && judge.contains("onCard: { gateCard.jobs[$0] }, card: { gateBook.onCard($0) }, alive:"))
        #expect(keeper.contains("max(gateCard.jobs[pid]?.most ?? 0, job.mostCard ?? 0)"), "a Steinra that was opened anew goes on from what the one before it saw")
    }
}
