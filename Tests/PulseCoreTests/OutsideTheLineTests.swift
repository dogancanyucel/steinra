import Foundation
import Testing
@testable import PulseCore

/// T334: which jobs hold memory without having asked at the gate.
@Suite struct OutsideTheLineTests {
    static let gb: UInt64 = 1 << 30
    static func item(_ pid: Int32, _ kind: WorkItem.Kind = .command, gb: Double = 2, viaGate: Bool = false, detail: String = "") -> WorkItem {
        WorkItem(kind: kind, name: "p\(pid)", detail: detail, cpuPercent: nil, bytes: UInt64(gb * Double(Self.gb)), started: nil, pid: pid, viaGate: viaGate)
    }
    /// 10 a script of render-run's and 11 its emulator; 20 one around 21, a job of the gate's, that started 22; 30 a build, 40 a script that asked for its step 41.
    static func below(_ pid: Int32) -> Set<Int32> { [10: [10, 11], 20: [20, 21, 22], 21: [21, 22], 40: [40, 41]][pid] ?? [pid] }
    static func names(_ work: [WorkItem], renders: [(pid: Int32, name: String, of: String?, bytes: UInt64)] = []) -> [String] {
        GateState.Outside.list(work: work, renders: renders, atGate: [21, 41], below: below).map(\.name)
    }

    @Test func onlyWhatNeverAskedTheBiggestFirst() {
        #expect(Self.names([Self.item(30), Self.item(31, gb: 3), Self.item(32, .render, gb: 1)]) == ["p31", "p30", "p32"])
        #expect(Self.names([Self.item(30, gb: 0.99), Self.item(33, .claudeSession), Self.item(34, .claudeApp)]).isEmpty, "too little, and where he gives work")
        #expect(Self.names([Self.item(21, viaGate: true), Self.item(22), Self.item(40)]).isEmpty, "the gate's own, what it started, and the script around one")
    }

    @Test func aJobOfRenderRunsIsToldOnceByItsOwnName() {
        let emulator = (pid: Int32(10), name: "cairn-emulator", of: Optional("Cairn"), bytes: 2 * Self.gb), suite = (pid: Int32(20), name: "suite", of: String?.none, bytes: 4 * Self.gb)
        #expect(Self.names([Self.item(11)], renders: [emulator, suite]) == ["cairn-emulator"])
    }

    /// T341, 19:35 on 2026-12-27: "outside the line: red_check holds 1.8 GB" of a script whose step had just been let run, its process not known yet.
    @Test func aStepKnownByItsCommandAloneIsAtTheGate() {
        let script = (pid: Int32(20), name: "red_check", of: Optional("Gnomando"), bytes: 2 * Self.gb)
        func named(_ atGate: Set<Int32>) -> [String] { GateState.Outside.list(work: [Self.item(22)], renders: [script], atGate: atGate, below: Self.below).map(\.name) }
        #expect(named([21]).isEmpty && named([]) == ["red_check"], "21 is its `steinra run`")
    }

    @Test func whoseItIsGoesWithIt() {
        let list = GateState.Outside.list(work: [Self.item(30, detail: "Claude Code · Cairn"), Self.item(31)], renders: [], atGate: [], below: { [$0] })
        #expect(list.map(\.of) == ["Claude Code · Cairn", nil])
    }

    @Test func askedOnlyForAWaitForMemory() {
        #expect(GateState.Outside.wanted(["a": .memory(need: 1, available: 1, startsAt: 2)]) && !GateState.Outside.wanted(["a": .gamerMode]) && !GateState.Outside.wanted([:]))
    }
}
