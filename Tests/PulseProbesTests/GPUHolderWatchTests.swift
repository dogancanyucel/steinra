import Foundation
import Testing
@testable import PulseCore
@testable import PulseProbes

/// T82: the gate names who holds the GPU only for a GPU job that has waited 10 min for it, from two looks' reads.
@Suite struct GPUHolderWatchTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let files = GateFiles(root: FileManager.default.temporaryDirectory.appendingPathComponent("gate-\(UUID().uuidString)"))
    let busy = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 97)

    func gpuRequest(askedAt: Date) -> GateRequest {
        GateRequest(id: "gg", name: "render", folder: "/tmp", command: ["true"], needRAM: 1 << 30, gpu: true,
                    client: JobKey(pid: 101, started: Self.t0), askedAt: askedAt, via: "cli")
    }

    @Test func aLongGPUWaitPublishesItsHoldersAndAShortOneReadsNothing() throws {
        let holders = [GPUHolder(pid: 4120, name: "Blender", percent: 82)]
        try files.ask(gpuRequest(askedAt: Self.t0))
        var reads = 0
        _ = GateDesk.look(files: files, reading: busy, now: Self.t0 + 599, paused: [],
                          gpuHolders: { reads += 1; return holders }) { _ in true }
        #expect(reads == 0, "a 10-minute-old GPU wait is the only one that pays for a read")
        #expect(try #require(files.state()).gpuHolders == nil)
        _ = GateDesk.look(files: files, reading: busy, now: Self.t0 + 600, paused: [],
                          gpuHolders: { reads += 1; return holders }) { _ in true }
        #expect(reads == 1)
        #expect(try #require(files.state()).gpuHolders == holders)
    }

    @Test func theWatchAnswersFromItsSecondReadAndForgetsAnOldOne() {
        let box = Box()
        let watch = GPUHolderWatch { at in box.next(at) }
        #expect(watch.holders(now: Self.t0) == nil, "one read compares with nothing")
        #expect(watch.holders(now: Self.t0 + 5)?.map(\.name) == ["Blender"])
        #expect(watch.holders(now: Self.t0 + 5 + GPUHolders.maxGap + 1) == nil, "an old read is not the last 5 s")
    }

    final class Box: @unchecked Sendable {
        var total: UInt64 = 0
        func next(_ at: Date) -> GPUHolders.Reading {
            defer { total += 4_000_000_000 }
            return GPUHolders.Reading(at: at, gpuNanos: [4120: total], names: [4120: "Blender"])
        }
    }

    @Test func theCreatorsTextGivesPidAndName() {
        #expect(GPUHolderWatch.parseCreator("pid 168, WindowServer")! == (168, "WindowServer"))
        #expect(GPUHolderWatch.parseCreator("pid 22140, burn")! == (22140, "burn"))
        #expect(GPUHolderWatch.parseCreator("kernel") == nil && GPUHolderWatch.parseCreator("pid x, y") == nil)
    }

    /// This Mac's own GPU clients: WindowServer draws the screen, so it has one with GPU time.
    @Test func aLiveReadFindsWindowServersGPUTime() {
        let r = GPUHolderWatch.readNow(Date())
        let ws = r.names.first { $0.value == "WindowServer" }
        #expect(ws != nil, "names: \(r.names.values.sorted())")
        #expect((ws.flatMap { r.gpuNanos[$0.key] } ?? 0) > 0)
    }
}
