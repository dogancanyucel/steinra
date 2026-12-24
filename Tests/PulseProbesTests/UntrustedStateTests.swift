import Darwin
import Foundation
import Testing
@testable import PulseCore
@testable import PulseProbes

/// render-run's folder is one a shell inside Claude Code's sandbox writes too: what stands there is untrusted (T150,
/// 2026-12-19). Steinra runs outside the sandbox and signals what a `.state` names, by the owner's click and, when the chip is hot, by itself.
@Suite struct UntrustedStateTests {
    /// A process of its own, as render-run's bash stands in the list: `bash <folder>/<script>`.
    static func script(_ name: String, in dir: String) throws -> Process {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try "sleep 30\nexit 0\n".write(toFile: dir + "/" + name, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [dir + "/" + name, "run"]
        try p.run()
        return p
    }

    static func folder() -> String { FileManager.default.temporaryDirectory.appendingPathComponent("untrusted-\(UUID().uuidString)").path }

    static func end(_ p: Process) {
        // The script's sleep is its child: both end.
        for child in (ProcessProbe().read() ?? []) where child.ppid == p.processIdentifier { kill(child.pid, SIGKILL) }
        p.terminate()
    }

    static func write(_ dir: String, _ id: String, pid: Int32, more: String = "") throws {
        let now = Int(Date().timeIntervalSince1970)
        try "name=\(id)\nengine=blender\npreset=final\nframes=10\nout=\nstamp=\nstart=\(now)\npid=\(pid)\n\(more)"
            .write(toFile: dir + "/\(id).state", atomically: true, encoding: .utf8)
    }

    @Test func aStateNamingAProcessThatIsNoRenderRunIsNoRender() throws {
        let dir = Self.folder()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let run = try Self.script("render-run.sh", in: dir), other = try Self.script("other.sh", in: dir)
        defer { Self.end(run); Self.end(other) }
        usleep(300_000)
        try Self.write(dir, "real", pid: run.processIdentifier)
        try Self.write(dir, "planted", pid: other.processIdentifier)
        #expect(JobsProbe.renders(in: [dir]).map(\.state.name) == ["real"])
    }

    /// T284: a record of 1 GB took 2 GB of memory and 27 s of a core at every look, and the gate's look waits for it.
    @Test func aRecordLargerThanOneIsIsNotRead() throws {
        let dir = Self.folder()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let run = try Self.script("render-run.sh", in: dir)
        defer { Self.end(run) }
        usleep(300_000)
        try Self.write(dir, "real", pid: run.processIdentifier, more: "note=" + String(repeating: "x", count: 60 << 10))
        try Self.write(dir, "large", pid: run.processIdentifier, more: "note=" + String(repeating: "x", count: 64 << 10))
        try FileManager.default.createSymbolicLink(atPath: dir + "/linked.state", withDestinationPath: dir + "/large.state")
        #expect(JobsProbe.renders(in: [dir]).map(\.state.name) == ["real"])
        // A device's folder is what a program called launchd_sim says it is.
        func device(_ more: Int) throws -> String? {
            #expect((["name": "iPhone", "more": String(repeating: "x", count: more)] as NSDictionary).write(toFile: dir + "/device.plist", atomically: true))
            return SimulatorProbe.record(dir)?.name
        }
        #expect(try device(10) == "iPhone" && device(64 << 10) == nil)
    }

    /// HyperFrames renders to one file render-run is not told of: "0/? frames" stood over a render at frame 883 (seen live
    /// 2026-12-19). Not counted is unknown, never 0.
    @Test func aRenderWithoutAnOutputFolderHasNoFrameCount() throws {
        let dir = Self.folder()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let run = try Self.script("render-run.sh", in: dir)
        defer { Self.end(run) }
        usleep(300_000)
        try Self.write(dir, "hyper", pid: run.processIdentifier)
        try Self.write(dir, "blender", pid: run.processIdentifier, more: "out=\(dir)/frames\n")
        let found = Dictionary(uniqueKeysWithValues: JobsProbe.renders(in: [dir]).map { ($0.state.name, $0.framesDone) })
        #expect(found.count == 2)
        #expect(found["hyper"] == .some(Int?.none) && found["blender"] == .some(0))
    }
}
