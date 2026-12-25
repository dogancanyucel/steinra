import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T306: render-run's records on Windows, read from a folder of the test's own.
@Suite struct RenderFilesTests {
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("render-files-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("claude-1/claude-renders"), withIntermediateDirectories: true)
        return url
    }
    static func windows(_ url: URL) -> String { url.path.replacingOccurrences(of: "/", with: "\\").trimmingCharacters(in: ["\\"]) }

    @Test func aRecordIsARunOnlyWhileItsOwnProcessLives() throws {
        let root = try Self.folder(), temp = Self.windows(root), dir = root.appendingPathComponent("claude-1/claude-renders"), me = Int32(bitPattern: GetCurrentProcessId())
        defer { try? FileManager.default.removeItem(at: root) }
        let frames = root.appendingPathComponent("frames/deep/deeper")
        try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        func put(_ name: String, in folder: URL) throws { try Data([1]).write(to: folder.appendingPathComponent(name)) }
        try put("old.png", in: root.appendingPathComponent("frames"))
        Thread.sleep(forTimeInterval: 0.05)
        try put("a.stamp", in: dir)
        Thread.sleep(forTimeInterval: 0.05)
        for name in ["0001.png", "0002.EXR", "notes.txt"] { try put(name, in: root.appendingPathComponent("frames")) }
        try put("0003.png", in: root.appendingPathComponent("frames/deep"))
        try put("0004.png", in: frames)
        func record(_ file: String, pid: Int32, start: Double = Date().timeIntervalSince1970, more: String = "") throws {
            try "name=clip\nengine=blender\npreset=final\nframes=9\nout=/tmp/frames\nstamp=/tmp/claude-1/claude-renders/a.stamp\nstart=\(Int(start))\npid=77\nwinpid=\(pid)\ngated=0\n\(more)"
                .write(to: dir.appendingPathComponent(file), atomically: false, encoding: .utf8)
        }
        try record("a.state", pid: me)
        try record("gone.state", pid: 4_242_424)
        try record("reused.state", pid: me, start: 1_000)
        try record("large.state", pid: me, more: String(repeating: "x", count: 70_000))
        let words = ["bash.exe", "/c/x/render-run.sh", "run", "--name", "clip", "--", "blender -b"]
        let found = RenderFiles.runs(in: temp, countsFrames: true) { $0 == me ? words : nil }
        #expect(found.runs.map(\.id) == [me] && found.commands == [me: "blender -b"], "\(found)")
        #expect(found.runs.first?.framesDone == 3, "two levels deep, pictures alone, none from before the run")
        #expect(RenderFiles.runs(in: temp, countsFrames: false) { _ in words }.runs.first?.framesDone == nil, "not counted is not none")
        #expect(RenderFiles.runs(in: temp, countsFrames: true) { _ in ["notepad.exe", "x"] }.runs.isEmpty, "another program's number in a record")
        #expect(RenderFiles.count(temp + "\\nowhere", since: .distantPast) == 0 && RenderFiles.count(temp + "\\frames\\old.png", since: .distantPast) == 1)
    }

    /// F8132: counted on the window's thread, frames on a server that does not answer held My jobs still at each read.
    @Test func aRenderThatWritesAcrossTheNetworkIsNotCounted() throws {
        let root = try Self.folder(), temp = Self.windows(root), me = Int32(bitPattern: GetCurrentProcessId())
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(RenderFiles.isHere(temp) && RenderFiles.isHere("c:\\x"))
        for other in ["\\\\no-such-server\\share\\frames", "frames\\a", "", ":", "1:\\x"] { #expect(!RenderFiles.isHere(other), "\(other)") }
        try "name=clip\nengine=blender\npreset=final\nframes=9\nout=\\\\no-such-server\\share\\frames\nstart=\(Int(Date().timeIntervalSince1970))\npid=77\nwinpid=\(me)\ngated=0\n"
            .write(to: root.appendingPathComponent("claude-1/claude-renders/a.state"), atomically: false, encoding: .utf8)
        let began = Date(), found = RenderFiles.runs(in: temp, countsFrames: true) { _ in ["bash.exe", "/c/x/render-run.sh", "run", "--name", "clip", "--", "blender -b"] }
        #expect(found.runs.map(\.id) == [me] && found.runs.first?.framesDone == nil, "it is a render all the same, its frames not known")
        #expect(Date().timeIntervalSince(began) < 1, "nobody was asked")
    }

    /// The line bash hands on to a Windows program, by which a job with another name is known as its render-run's.
    @Test func theWatchdogsLineIsReadFromTheProgramsOwnBlock() throws {
        func start(_ more: [String: String]) throws -> Process {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\findstr.exe")
            p.arguments = ["x"]
            p.environment = ProcessInfo.processInfo.environment.merging(more) { _, new in new }.filter { $0.key != "BG_GUARD_CMD" || more["BG_GUARD_CMD"] != nil }
            (p.standardInput, p.standardOutput) = (Pipe(), FileHandle.nullDevice)
            try p.run()
            return p
        }
        let told = try start(["BG_GUARD_CMD": "cd C:/x && bash suite.sh a=b"]), plain = try start([:])
        defer { told.terminate(); plain.terminate() }
        #expect(WorkProbe.guardLine(Int32(told.processIdentifier)) == "cd C:/x && bash suite.sh a=b")
        #expect(WorkProbe.guardLine(Int32(plain.processIdentifier)) == nil && WorkProbe.guardLine(4_242_424) == nil)
    }

    /// The page hands over what was read, with each job's run; the frames are counted only while he looks.
    @Test func thePageIsToldOfTheRenders() throws {
        let control = try MeasuringCopyTests.source("JobsControl.swift"), page = try MeasuringCopyTests.source("JobsPage.swift")
        #expect(control.contains("RenderFiles.runs(countsFrames: currentPage == .jobs && mainSeen)") && control.contains("jobItems = withRenders(items, processes)"))
        #expect(control.contains("asked: { WorkProbe.guardLine(clients[$0] ?? $0) }"), "bash hands it to the `steinra run`, which hands it on to a program of Git Bash's no more")
        #expect(page.contains("renders: jobRenders, runs: jobRenderRuns, owners: jobOwners"))
    }
}
