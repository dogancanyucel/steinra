import Foundation
import Testing
@testable import PulseCore
@testable import PulseGateKit

/// T238: the most memory a job held, from its client to the ledger, and what is said of the ask.
@Suite struct MostMemoryTests {
    static let gb: UInt64 = 1 << 30

    static func bytes(_ x: Double) -> UInt64 { UInt64(x * Double(gb)) }
    static func note(_ most: Double, of asked: Double?, exit: Int32 = 0, physical: Double = 64) -> String? {
        GateText.askNote(most: bytes(most), asked: asked.map(bytes), exit: exit, physical: bytes(physical))
    }

    /// One line at every end would stand where `2>&1 | tail -1` looks for the job's own.
    @Test func onlyAnAskThatWasOffIsSpokenOf() {
        #expect(Self.note(4, of: 3) == "most memory 4.0 GB, asked 3.0 GB: next time --ram 4")
        #expect(Self.note(6.3, of: 2) == "most memory 6.3 GB, asked 2.0 GB: next time --ram 6.5", "rounded up, never down")
        #expect(Self.note(5, of: nil) == "most memory 5.0 GB, asked 4.0 GB: next time --ram 5", "no --ram asks for the default")
        #expect(Self.note(1, of: 6) == "most memory 1.0 GB, asked 6.0 GB: next time --ram 1", "it waited for room it did not need")
        #expect(Self.note(0.01, of: 4)?.hasSuffix("next time --ram 0.5") == true)
        for (most, asked) in [(3.0, 3.0), (2.0, 4.0), (0.1, 1.0)] { #expect(Self.note(most, of: asked) == nil, "\(most) of \(asked)") }
        #expect(Self.note(4.01, of: 4) == nil, "4.0 GB, asked 4.0 GB is no miss")
    }

    @Test func aJobThatFailedIsNotToldToAskForLess() {
        #expect(Self.note(1, of: 6, exit: 1) == nil, "a build that failed at once had not come to its most")
        #expect(Self.note(4, of: 3, exit: 1) != nil, "what it held it held")
    }

    /// A job may hold more than can be asked for beside the margin, and such an ask is refused.
    @Test func theNextAskIsOneThatIsTaken() throws {
        let physical = 15.7, ask = ((physical - Double(Gate.margin >> 30)) * 2).rounded(.down) / 2
        let said = try #require(Self.note(20, of: 3, physical: physical))
        #expect(said == "most memory 20.0 GB, asked 3.0 GB: next time --ram \(ask), the most this \(GateText.machine) can be asked for")
        #expect(Gate.ramProblem(gb: ask, physical: Self.bytes(physical)) == nil && Gate.ramProblem(gb: ask + 0.5, physical: Self.bytes(physical)) != nil)
    }

    /// T266: what the agent of a paused job is told, and that ending it is spoken of only where the job may be what fills the memory.
    @Test func aPausedJobsAgentHearsWhy() {
        func says(_ pressure: PressureLevel, heat: Double? = nil, most: Double?, of asked: Double?) -> String {
            let state = GateState(time: Date(), availableRAM: 1 << 30, pressure: pressure, gpuBusy: 1, waiting: [], running: [], hottestSoC: heat)
            return GateText.stands(true, in: state, most: most.map(Self.bytes), asked: asked.map(Self.bytes))
        }
        #expect(says(.critical, most: 14.3, of: 3) == "the job is paused: memory is red, and it has held 14.3 GB where it asked 3.0 GB. Paused it gives nothing back: "
                + "if it is what fills the memory, end it and run it with less")
        #expect(says(.critical, most: 5, of: nil).contains("held 5.0 GB where it asked 4.0 GB"), "no --ram asks for the default")
        for (most, asked) in [(2.9, 3.0), (3.01, 3.0), (nil, 3.0)] as [(Double?, Double?)] {
            #expect(says(.critical, most: most, of: asked) == "the job is paused: memory is red; it goes on by itself once that is over")
        }
        #expect(says(.normal, heat: 100, most: 14.3, of: 3) == "the job is paused: the \(GateText.machine) is too hot; it goes on by itself once that is over")
        #expect(says(.normal, heat: 60, most: 14.3, of: 3) == "the job is paused, by the owner or by Steinra for a while")
        #expect(GateText.stands(false, in: GateState(time: Date(), availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: []), most: nil, asked: nil) == "the job goes on")
    }

    /// MCP's job_status says it at every end, and nothing where nobody counted.
    @Test func jobStatusSaysItAtEveryEnd() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("most-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = GateFiles(root: folder)
        files.end(.init(id: "aa", exitCode: 1, endedAt: Date(), mostMemory: 3 * Self.gb))
        files.end(.init(id: "bb", exitCode: 0, endedAt: Date()))
        let mcp = GateMCP(files: files, host: GateMCPHost(ensureRunning: { _ in true }, me: nil, shell: { [$0] }, isFolder: { _ in true },
                                                          detach: { _, _, _, _ in .failure(GateDetachError(text: "")) }, stop: { _ in false }, physical: 16 * Self.gb))
        #expect(mcp.call("job_status", ["id": "aa"]).0.contains("ended · exit code 1 · most memory 3.0 GB"))
        let old = mcp.call("job_status", ["id": "bb"]).0
        #expect(old.contains("ended · exit code 0") && !old.contains("most memory"), "\(old)")
    }

    @Test func itGoesFromTheClientIntoTheLedgersLine() throws {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        var runs = GateRuns()
        let job = GateState.Job(id: "a", name: "suite", pid: 7, gpu: false, needRAM: Self.gb, grantedAt: now, paused: false)
        let done = GateFiles.Done(id: "a", exitCode: 0, endedAt: now + 60, mostMemory: 4 * Self.gb)
        _ = runs.look([job], awake: 0, now: now, done: { _ in nil })
        #expect(runs.look([], awake: 60, now: now + 60, done: { _ in done }).map(\.run.memory) == [4 * Self.gb])
    }

    /// An older client's record has no such field, and an older Steinra finds one it does not know.
    @Test func recordsOfAnotherVersionAreRead() throws {
        struct Before: Codable { var id: String, exitCode: Int32?, endedAt: Date, waitEnd: GateWaitEnd?, stopped: Bool? }
        let now = Date(timeIntervalSince1970: 1_798_000_000), done = GateFiles.Done(id: "a", exitCode: 0, endedAt: now, mostMemory: 4 * Self.gb)
        let coder = JSONEncoder(), reader = JSONDecoder()
        #expect(try reader.decode(Before.self, from: coder.encode(done)).exitCode == 0)
        let old = try reader.decode(GateFiles.Done.self, from: coder.encode(Before(id: "a", exitCode: 0, endedAt: now, waitEnd: nil, stopped: nil)))
        #expect(old == GateFiles.Done(id: "a", exitCode: 0, endedAt: now))
        #expect(try reader.decode(GateFiles.Done.self, from: coder.encode(done)) == done)
    }
}
