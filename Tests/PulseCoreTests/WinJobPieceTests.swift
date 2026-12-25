import Foundation
import Testing
@testable import PulseCore

/// T229: what each row of Windows' My jobs offers. The new page draws other rows; nothing a job could be told before may be lost with it.
@Suite struct WinJobPieceTests {
    static let t0 = Date(timeIntervalSince1970: 1_798_000_000)
    static func item(_ pid: Int32, _ kind: WorkItem.Kind = .command, viaGate: Bool = false, began s: Double = -100) -> WorkItem {
        WorkItem(kind: kind, name: "job \(pid)", detail: "", cpuPercent: 1, bytes: 1, started: t0 + s, pid: pid, viaGate: viaGate)
    }
    /// - waits: as `WinJobs.isQueued` says it.
    static func beside(_ item: WorkItem, _ order: RunOrder = RunOrder(), waits: Bool = false, paused: Bool = false, slowed: Bool = false, force: Bool = false) -> [WinJobPiece] {
        let entry = RunOrder.Entry(key: item.key, name: item.name, gpu: false)
        return WinJobPiece.beside(item, order: order, places: item.canBePlaced ? OrderPlaces(entry, order: order, others: []) : nil, waits: waits, isPaused: paused, isSlowed: slowed,
                                  offersForce: force, now: t0)
    }
    /// The first one runs, the second waits, or runs too when there is room.
    static func order(room: Bool = false, arriving: WorkItem? = nil) -> RunOrder {
        var order = RunOrder()
        let all = [item(1), item(2)]
        for one in all { order.add(one.key, name: one.name, gpu: false, present: all.map(\.key)) }
        let reading = GateReading(availableRAM: (room ? 64 : 1) << 30, pressure: .normal, gpuBusy: 0, totalRAM: 64 << 30)
        let work = all + (arriving.map { [$0] } ?? [])
        for _ in 0..<2 { _ = order.step(living: Set(work.map(\.key)), work: work.map { ($0.key, $0.name, false) }, now: t0, reading: reading) }
        return order
    }

    @Test func aJobOutsideAnOrder() {
        #expect(Self.beside(Self.item(1)) == [.stop, .order(nil), .pause])
        #expect(Self.beside(Self.item(1, .render)) == [.stop, .order(nil), .pause])
        #expect(Self.beside(Self.item(3), Self.order()) == [.stop, .order(nil), .pause])
        // The gate's own job never joins by itself, and he may place it as any other (T299); a chat and the Claude app are no jobs to place.
        #expect(Self.beside(Self.item(1, viaGate: true)) == [.stop, .order(nil), .pause])
        for kind in [WorkItem.Kind.claudeSession, .claudeApp] { #expect(Self.beside(Self.item(1, kind), RunOrder()) == [.stop, .pause]) }
    }

    @Test func aJobInTheOrderSaysItsPlace() {
        #expect(Self.beside(Self.item(1), Self.order()) == [.stop, .order(1), .pause])
        // It stands still already: a Resume would take it out of the order behind his back.
        #expect(Self.beside(Self.item(2), Self.order(), waits: true, paused: true) == [.stop, .order(2), .waits])
        #expect(Self.beside(Self.item(2), Self.order(room: true)) == [.stop, .order(2), .pause])
        #expect(Self.beside(Self.item(1), Self.order(), paused: true) == [.stop, .order(1), .resume, .paused], "its turn, and somebody else has stopped it")
    }

    @Test func aJobThatHasJustBegunIsAskedAbout() {
        let new = Self.item(9, began: 0)
        #expect(Self.beside(new, Self.order(arriving: new)) == [.stop, .leaveRunning, .addNow, .joins(RunOrder.joinDelay)])
    }

    @Test func itsChipsAndForceQuit() {
        #expect(Self.beside(Self.item(1), slowed: true) == [.stop, .order(nil), .pause, .slowed])
        #expect(Self.beside(Self.item(1), paused: true, slowed: true) == [.stop, .order(nil), .resume, .slowed, .paused])
        #expect(Self.beside(Self.item(1, .claudeSession), force: true) == [.forceQuit, .pause])
    }
}
