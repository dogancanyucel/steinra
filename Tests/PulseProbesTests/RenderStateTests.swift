import Foundation
import Testing
@testable import PulseCore
@testable import PulseProbes

/// render-run's `.state` files as My jobs reads them (JobsProbe.renders), in a temporary folder.
@Suite struct RenderStateTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("renders-\(UUID().uuidString)")

    func state(_ id: String, pid: Int32, start: Date) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let text = "name=\(id)\npreset=final\nengine=blender\nframes=10\nout=\nstamp=\nstart=\(Int(start.timeIntervalSince1970))\npid=\(pid)\n"
        try Data(text.utf8).write(to: dir.appendingPathComponent(id + ".state"))
    }

    @Test func aStateLeftByAKilledRenderRunIsNoRenderOnceItsPidIsReused() throws {
        // T39 (2026-11-18): a render-run killed hard leaves its `.state`; when its pid is reused, the newer process
        // read as the render, and the row's Stop and Pause reached it. render-run writes `start` just after its own
        // process starts, so a process that started later is not that run.
        defer { try? FileManager.default.removeItem(at: dir) }
        let run = try UntrustedStateTests.script("render-run.sh", in: dir.path), me = run.processIdentifier
        defer { UntrustedStateTests.end(run) }
        usleep(300_000)
        let started = try #require(ProcessProbe.started(me))
        try state("live", pid: me, start: started + 1)
        try state("stale", pid: me, start: started - 3600)
        let names = JobsProbe.renders(in: [dir.path]).map(\.state.name)
        #expect(names == ["live"])
    }
}
