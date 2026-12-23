import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// Who holds the GPU on Windows (T103, the Mac's T82): PDH's 3D-engine running time per process.
@Suite struct GPUHolderReadsTests {
    @Test func theProcessIdComesFromTheEngineInstanceName() {
        #expect(WinGPUHolderWatch.pid(instance: "pid_1676_luid_0x00000000_0x0000ff52_phys_0_eng_0_engtype_3d") == 1676)
        #expect(WinGPUHolderWatch.pid(instance: "pid_0_luid_0x00000000_0x0000ff52_phys_0_eng_0_engtype_3d") == nil)
        #expect(WinGPUHolderWatch.pid(instance: "luid_0x00000000_0x0000ff52_phys_0_eng_0_engtype_3d") == nil)
    }

    /// A process's engines on both GPUs add up; 100 ns ticks become nanoseconds; a wrapped (negative) value is left out,
    /// as one instance read 18,446,744,070,882,871,571 on the owner's laptop.
    @Test func everyEngineOfAProcessAddsUpAndAWrappedValueIsLeftOut() {
        let nanos = WinGPUHolderWatch.gpuNanos([
            ("pid_20_luid_0x00000000_0x0000ff52_phys_0_eng_0_engtype_3d", 300),
            ("pid_20_luid_0x00000000_0x000102fb_phys_0_eng_0_engtype_3d", 200),
            ("pid_30_luid_0x00000000_0x000102fb_phys_0_eng_0_engtype_3d", -2_668_680_045),
            ("pid_40_luid_0x00000000_0x000102fb_phys_0_eng_0_engtype_3d", 7),
        ])
        #expect(nanos == [20: 50_000, 40: 700])
    }

    /// T202 (G3-6): two huge positive values on one process's engines trapped the sum; it stops at the most there is.
    @Test func hugeValuesOnTwoEnginesSaturate() {
        let nanos = WinGPUHolderWatch.gpuNanos([
            ("pid_5_luid_0x00000000_0x0000ff52_phys_0_eng_0_engtype_3d", 100_000_000_000_000_000),
            ("pid_5_luid_0x00000000_0x000102fb_phys_0_eng_0_engtype_3d", 100_000_000_000_000_000),
        ])
        #expect(nanos == [5: .max])
    }

    /// Two reads 5 s apart name the process whose 3D time grew by 4 s (80 %) and leave out one under 2 %.
    @Test func twoReadsNameTheBusiestProcess() {
        let at = Date(timeIntervalSince1970: 1_000)
        let first = GPUHolders.Reading(at: at, gpuNanos: WinGPUHolderWatch.gpuNanos([
            ("pid_4120_luid_0x0_0x1_phys_0_eng_0_engtype_3d", 1_000_000), ("pid_168_luid_0x0_0x1_phys_0_eng_0_engtype_3d", 0),
        ]), names: [:])
        let second = GPUHolders.Reading(at: at.addingTimeInterval(5), gpuNanos: WinGPUHolderWatch.gpuNanos([
            ("pid_4120_luid_0x0_0x1_phys_0_eng_0_engtype_3d", 41_000_000), ("pid_168_luid_0x0_0x1_phys_0_eng_0_engtype_3d", 500_000),
        ]), names: [4120: "blender.exe"])
        #expect(GPUHolders.between(first, second) == [GPUHolder(pid: 4120, name: "blender.exe", percent: 80)])
    }

    /// The real counter answers on this machine: the second call of a watch returns a list (empty when the GPU is idle),
    /// never "unknown".
    @Test func theRealCounterAnswers() {
        let watch = WinGPUHolderWatch()
        #expect(watch.holders(now: Date()) == nil)
        Sleep(1000)
        let holders = watch.holders(now: Date())
        #expect(holders != nil)
        #expect(holders?.allSatisfy { !$0.name.isEmpty && $0.percent >= GPUHolders.minPercent } ?? false)
    }

    /// T117: `reading` gives each process's GPU time since it started, unnamed (no path is read), and leaves the
    /// holders' previous read alone: the desktop window manager has drawn since sign-in, so it holds time.
    @Test func theReadingIsTheTotalSinceStartUnnamedAndKeepsTheHoldersRead() throws {
        let watch = WinGPUHolderWatch()
        let total = watch.reading(now: Date())
        #expect(total.names.isEmpty)
        let dwm = try #require(ProcessList.read()?.first { $0.name.lowercased() == "dwm.exe" })
        #expect((total.gpuNanos[Int32(dwm.pid)] ?? 0) > 0)
        #expect(watch.holders(now: Date()) == nil)
    }

    /// T205: a read that failed is none. Kept as one without processes, the next look took everybody's GPU time since their start for the
    /// last seconds' and told the agent that the wrong programs held the GPU.
    @Test func aFailedReadNamesNobody() {
        let t = Date()
        var reads: [GPUHolders.Reading?] = [.init(at: t, gpuNanos: [4: 1_000_000_000], names: [4: "dwm.exe"]), nil,
                                            .init(at: t + 8, gpuNanos: [4: 900_000_000_000], names: [4: "dwm.exe"]), .init(at: t + 12, gpuNanos: [4: 902_000_000_000], names: [4: "dwm.exe"])]
        let watch = WinGPUHolderWatch { _ in reads.removeFirst() }
        #expect(watch.holders(now: t) == nil && watch.holders(now: t + 4) == nil && watch.holders(now: t + 8) == nil)
        #expect(watch.holders(now: t + 12)?.first?.percent == 50)
    }
}
