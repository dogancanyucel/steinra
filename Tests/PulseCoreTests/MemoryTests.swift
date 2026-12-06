import Foundation
import Testing
@testable import PulseCore

@Suite struct PressureTests {
    @Test func kernelLevelsMapToTheirNames() {
        #expect(PressureLevel(sysctlLevel: 1) == .normal)
        #expect(PressureLevel(sysctlLevel: 2) == .warning)
        #expect(PressureLevel(sysctlLevel: 4) == .critical)
    }

    /// A failed read must never look like a healthy Mac.
    @Test func failedOrUnexpectedReadIsUnknownNotNormal() {
        #expect(PressureLevel(sysctlLevel: nil) == .unknown)
        #expect(PressureLevel(sysctlLevel: 0) == .unknown)
        #expect(PressureLevel(sysctlLevel: 3) == .unknown)
    }
}

@Suite struct MemorySnapshotTests {
    @Test func usedIsAppPlusWiredPlusCompressedLikeActivityMonitor() {
        let pages = VMPages(internalPages: 1000, purgeable: 100, external: 50, wired: 200, compressor: 300, free: 10)
        let m = MemorySnapshot(pages: pages, pageSize: 16384, total: 1 << 35, swapUsed: 0, swapTotal: 0,
                               pressure: .normal, freePercent: 90)
        #expect(m.app == 900 * 16384)
        #expect(m.wired == 200 * 16384)
        #expect(m.compressed == 300 * 16384)
        #expect(m.used == 1400 * 16384)
        #expect(m.cached == 150 * 16384)
    }

    /// T36: the history session's vm_stat at 21:00 on 2026-11-17 (16 KiB pages): free 96,666, inactive 759,267, pressure
    /// normal. "Total minus used" read 9.1 GB and held a 6 GB job; free plus inactive reads 13.1 GB, and the job starts.
    @Test func forJobsIsFreePlusInactiveAndLetsTheHeldJobStart() {
        let pages = VMPages(internalPages: 900_000, purgeable: 14_852, external: 430_000, wired: 219_170, compressor: 300_000,
                            free: 96_666, inactive: 759_267)
        let m = MemorySnapshot(pages: pages, pageSize: 16384, total: 32 << 30, swapUsed: 0, swapTotal: 0,
                               pressure: .normal, freePercent: 79)
        #expect(m.forJobs == (96_666 + 759_267) * 16384)
        let job = GateRequest(id: "sinew-tests", name: "sinew-tests", folder: "/tmp", command: ["true"], needRAM: 6 << 30,
                              gpu: false, client: JobKey(pid: 1, started: Date()), askedAt: Date(), via: "cli")
        let reading = GateReading(availableRAM: m.forJobs, pressure: m.pressure, gpuBusy: 11, totalRAM: m.total)
        #expect(Gate.next(waiting: [job], running: [], reading: reading, now: Date()) == .grant("sinew-tests"))
    }

    @Test func morePurgeableThanInternalNeverUnderflows() {
        let pages = VMPages(internalPages: 10, purgeable: 20, external: 0, wired: 0, compressor: 0, free: 0)
        let m = MemorySnapshot(pages: pages, pageSize: 16384, total: 1, swapUsed: 0, swapTotal: 0, pressure: .normal, freePercent: nil)
        #expect(m.app == 0)
    }
}

@Suite struct CPULoadTests {
    @Test func busyShareAcrossCores() throws {
        let a = [CPUTicks(user: 100, system: 50, idle: 850, nice: 0), CPUTicks(user: 0, system: 0, idle: 1000, nice: 0)]
        let b = [CPUTicks(user: 200, system: 100, idle: 900, nice: 0), CPUTicks(user: 0, system: 0, idle: 1200, nice: 0)]
        // core 1: 150 busy of 200; core 2: 0 of 200 → 150 / 400
        #expect(try #require(CPULoad.percent(previous: a, current: b)) == 37.5)
    }

    /// "Not known yet" is nil, never 0 % — 0 % would claim an idle Mac.
    @Test func firstReadingChangedCoreCountWrappedCountersOrNoTimeAreNil() {
        let t = [CPUTicks(user: 10, system: 10, idle: 10, nice: 0)]
        #expect(CPULoad.percent(previous: [], current: t) == nil)
        #expect(CPULoad.percent(previous: t, current: t + t) == nil)
        #expect(CPULoad.percent(previous: [CPUTicks(user: 20, system: 10, idle: 10, nice: 0)], current: t) == nil)
        #expect(CPULoad.percent(previous: t, current: t) == nil)
    }
}
