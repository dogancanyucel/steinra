import Foundation
import Testing
import PulseCore
@testable import PulseProbes

/// The render ETA's frame count (`JobsProbe.countFrames`) against a real folder tree: frames one and two levels down,
/// deeper files beside them, and a frame older than the run's stamp.
@Suite struct FrameCountTests {
    @Test func everyNewFrameTwoLevelsDownIsCountedWhateverLiesDeeper() throws {
        let fm = FileManager.default
        let out = fm.temporaryDirectory.appendingPathComponent("pulse-frames-\(UUID().uuidString)").path
        defer { try? fm.removeItem(atPath: out) }
        func file(_ rel: String) throws {
            try fm.createDirectory(atPath: (out + "/" + rel as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            fm.createFile(atPath: out + "/" + rel, contents: Data([1]))
        }
        let stamp = out + "/.stamp"
        try file("old.png")
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-3_600)], ofItemAtPath: out + "/old.png")
        try file(".stamp")
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: stamp)
        // Passes and their deeper files (a cache, a mask folder) sit beside the frames, as a render's output does.
        var expected = 0
        for shot in ["a", "m", "z"] {
            for deep in ["cache/x.png", "cache/y.png", "masks/m.exr"] { try file(shot + "/" + deep) }
            for f in 1...20 { try file(String(format: "%@/frame_%04d.png", shot, f)); expected += 1 }
        }
        for f in 1...5 { try file(String(format: "top_%04d.exr", f)); expected += 1 }
        #expect(JobsProbe.countFrames(out, newerThan: stamp) == expected)
        // The stamp gone (the run is ending): new since the run started, not every image ever written there.
        #expect(JobsProbe.countFrames(out, newerThan: out + "/none", started: Date().addingTimeInterval(-60)) == expected)
    }

    /// T148: `--out still.png` is one frame once written, as render-run counts it.
    @Test func anOutputThatIsOneFileIsOneFrameOnceWritten() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("pulse-still-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: dir) }
        fm.createFile(atPath: dir + "/stamp", contents: nil)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: dir + "/stamp")
        #expect(JobsProbe.countFrames(dir + "/still.png", newerThan: dir + "/stamp") == 0)
        fm.createFile(atPath: dir + "/still.png", contents: Data([1]))
        #expect(JobsProbe.countFrames(dir + "/still.png", newerThan: dir + "/stamp") == 1)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-120)], ofItemAtPath: dir + "/still.png")
        #expect(JobsProbe.countFrames(dir + "/still.png", newerThan: dir + "/stamp") == 0, "the one of the run before")
    }

    /// T148: render-run writes `--out` as given; a relative one is in its own folder, not in Steinra's.
    @Test func aRelativeOutputIsFoundFromTheRunsOwnFolder() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["20"]
        p.currentDirectoryURL = URL(fileURLWithPath: "/usr/share")
        try p.run()
        defer { p.terminate() }
        func out(_ o: String) -> String { JobsProbe.outFolder(RenderState(text: "pid=\(p.processIdentifier)\nstart=1\nout=\(o)\n")!) }
        #expect(out("renders/a") == "/usr/share/renders/a" && out("/abs/b") == "/abs/b" && out("") == "")
    }

    /// T148: a file left by a killed heavy-run names a pid macOS gave to another process since.
    @Test func aHeavyRunFileOlderThanItsProcessIsNotThatProcesss() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("pulse-heavy-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: dir) }
        let pid = getpid(), file = dir + "/x.json"
        try Data(#"{"pid": \#(pid), "name": "x", "need_gb": 8, "t": 1, "phase": "running"}"#.utf8).write(to: URL(fileURLWithPath: file))
        let lock = JobsProbe.heavyLock(file)
        #expect(JobsProbe.pausedSessions(in: dir, lock: lock).count == 1 && JobsProbe.pausedSessions(in: dir, lock: nil).isEmpty,
                "sessions are paused only while the job runs")
        #expect(JobsProbe.heavyLock(file)?.name == "x" && JobsProbe.reservations(in: dir).map(\.pid) == [pid])
        let before = try #require(ProcessProbe.started(pid)).addingTimeInterval(-60)
        try fm.setAttributes([.modificationDate: before], ofItemAtPath: file)
        #expect(JobsProbe.heavyLock(file) == nil && JobsProbe.reservations(in: dir).isEmpty)
        // T196: a root process holds the pid now, and macOS does not tell when it started: heavy-run is never root's.
        #expect(JobsProbe.isAlive(1) && ProcessProbe.started(1) == nil, "set up")
        #expect(!JobsProbe.wrote(1, by: Date()))
    }
}
