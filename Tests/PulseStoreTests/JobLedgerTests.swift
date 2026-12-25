import Foundation
import Testing
@testable import PulseCore
@testable import PulseStore

/// T226: `job-runs.jsonl`, by which My jobs says when a job ends.
@Suite struct JobLedgerTests {
    static func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString)") }
    static func run(_ n: Int) -> JobRun { JobRun(name: "job \(n)", folder: "/p", seconds: Double(n), exit: 0, ended: Date(timeIntervalSince1970: 1_798_000_000 + Double(n))) }

    @Test func whatEndsIsReadByTheNextSteinra() async throws {
        let base = Self.folder()
        defer { try? FileManager.default.removeItem(at: base) }
        #expect(await JobLedger(base: base).runs().isEmpty)
        let ledger = JobLedger(base: base)
        for n in 1...3 { await ledger.append(Self.run(n)) }
        #expect(await JobLedger(base: base).runs() == (1...3).map(Self.run))
        // A line cut short by a crash costs itself only, the next one begins on its own.
        let url = base.appendingPathComponent("job-runs.jsonl")
        try (String(contentsOf: url, encoding: .utf8) + "{\"name\":\"torn").write(to: url, atomically: false, encoding: .utf8)
        await JobLedger(base: base).append(Self.run(4))
        #expect(await JobLedger(base: base).runs() == (1...4).map(Self.run))
    }

    /// T229: held by a virus scanner for a moment the ledger was taken for an empty one. A folder of its name is there too, and cannot be read as a file.
    @Test func aLedgerThatCannotBeReadIsNotAnEmptyOne() async throws {
        let base = Self.folder()
        defer { try? FileManager.default.removeItem(at: base) }
        #expect(await JobLedger(base: base).pastIfRead() != nil, "none yet is no runs")
        try FileManager.default.createDirectory(at: base.appendingPathComponent("job-runs.jsonl"), withIntermediateDirectories: true)
        #expect(await JobLedger(base: base).pastIfRead() == nil)
    }

    /// T238: a line of an older Steinra says nothing of memory, and one with it is read back whole.
    @Test func aLineMayLackTheMemory() async throws {
        let base = Self.folder(), url = base.appendingPathComponent("job-runs.jsonl")
        defer { try? FileManager.default.removeItem(at: base) }
        var most = Self.run(2)
        most.memory = 4 << 30
        await JobLedger(base: base).append(most)
        let line = try String(contentsOf: url, encoding: .utf8), old = "{\"ended\":1798000001,\"exit\":0,\"folder\":\"/p\",\"name\":\"job 1\",\"seconds\":1}\n"
        #expect(line.contains("\"memory\":4294967296"), "\(line)")
        try (old + line).write(to: url, atomically: false, encoding: .utf8)
        #expect(await JobLedger(base: base).runs() == [Self.run(1), most])
    }

    @Test func onlyTheNewestAreKept() async throws {
        let base = Self.folder(), url = base.appendingPathComponent("job-runs.jsonl"), most = JobLedger.keep + JobLedger.slack
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try (1...most).map { ActivityStore.encode(Self.run($0)) }.joined().write(to: url, atomically: false, encoding: .utf8)
        let ledger = JobLedger(base: base)
        #expect(await ledger.runs().count == most)
        await ledger.append(Self.run(most + 1))
        let kept = await ledger.runs()
        #expect(kept.count == JobLedger.keep && kept.last == Self.run(most + 1) && kept.first == Self.run(most + 2 - JobLedger.keep))
        await ledger.append(Self.run(most + 2))
        #expect(await ledger.runs().count == JobLedger.keep + 1, "cut once, not at every line")
    }
}
