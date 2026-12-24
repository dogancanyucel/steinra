#if !os(Windows)
import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseGateKit

/// T270: an agent's commands run in a sandbox that lets them write their own temporary folder alone. `steinra run` ended there with "could not write the request",
/// and the job was started without a turn. What Steinra's folder refuses goes into a second one, and Steinra reads both.
@Suite struct SandboxedAskTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let folder = TestFolder("gate-side")
    var root: URL { folder.url.appendingPathComponent("support/gate") }
    /// By its real path, as the Mac's own is: a link on the way to it closes it.
    var side: URL { URL(fileURLWithPath: Self.temporary).appendingPathComponent(folder.url.lastPathComponent).appendingPathComponent("tmp/claude/steinra-gate") }
    static let temporary = realpath(FileManager.default.temporaryDirectory.path, nil).map { p in defer { free(p) }; return String(cString: p) }!
    var files: GateFiles { GateFiles(root: root, side: side) }
    let room = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 4)

    func request(_ id: String, at offset: TimeInterval = 0, child: Int32? = nil) -> GateRequest {
        GateRequest(id: id, name: "job-" + id, folder: "/p", command: ["true"], needRAM: 1 << 30, gpu: false, client: JobKey(pid: 100, started: Self.t0),
                    askedAt: Self.t0 + offset, child: child.map { JobKey(pid: $0, started: Self.t0) }, via: "cli")
    }
    /// Steinra's own folder, which the sandbox lets its commands read and not write.
    func locked<T>(_ body: () throws -> T) throws -> T {
        let fm = FileManager.default, dirs = ["requests", "done", ""].map { root.appendingPathComponent($0).path }
        for d in dirs { try fm.createDirectory(atPath: d, withIntermediateDirectories: true) }
        for d in dirs { try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: d) }
        defer { for d in dirs.reversed() { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: d) } }
        return try body()
    }
    func names(_ dir: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() }

    @Test func aJobAskedFromASandboxRunsItsWholeWay() throws {
        try locked { try files.ask(request("aa")) }
        #expect(names(side.appendingPathComponent("requests")) == ["aa.json"], "and no half of one beside it")
        #expect(names(root.appendingPathComponent("requests")).isEmpty)
        #expect(files.request("aa")?.name == "job-aa" && files.listedRequests() == ["aa"])
        let look = GateDesk.look(files: files, reading: room, now: Self.t0 + 1, paused: []) { _ in true }
        #expect(look.granted == ["aa"] && files.grant("aa") != nil)
        // The job began: its pid is written into the same file, also once Steinra's folder could be written.
        try files.ask(request("aa", child: 7))
        #expect(names(root.appendingPathComponent("requests")).isEmpty && files.request("aa")?.child?.pid == 7)
        #expect(GateDesk.look(files: files, reading: room, now: Self.t0 + 2, paused: []) { _ in true }.state.running.first?.pid == 7)
        try locked { files.end(.init(id: "aa", exitCode: 3, endedAt: Self.t0 + 9)) }
        #expect(files.done("aa")?.exitCode == 3 && files.request("aa") == nil && files.listedRequests().isEmpty)
        #expect(files.stage("aa", now: Self.t0 + 10) == .ended(.init(id: "aa", exitCode: 3, endedAt: Self.t0 + 9)))
        files.pruneDone(now: Self.t0 + 9 + GateFiles.keepDone + 60)
        #expect(files.done("aa") == nil, "a week later it goes like any other record")
    }

    @Test func withSteinrasFolderOpenNothingIsWrittenBesideIt() throws {
        try files.ask(request("aa"))
        files.end(.init(id: "aa", exitCode: 0, endedAt: Self.t0))
        #expect(!FileManager.default.fileExists(atPath: side.path) && files.done("aa") != nil)
    }

    /// The agent hears why Steinra's folder refused it, not of a second folder it knows nothing of.
    @Test func whereNeitherCanBeWrittenTheFirstRefusalIsSaid() throws {
        #expect(throws: CocoaError.self) { try locked { try GateFiles(root: root).ask(request("aa")) } }
        let deaf = GateFiles(root: root, side: URL(fileURLWithPath: "/dev/null/steinra-gate"))
        #expect(throws: CocoaError.self) { try locked { try deaf.ask(request("aa")) } }
        // Its own folder is there and full, or closed too: what is said is still Steinra's folder's.
        let fm = FileManager.default
        try fm.createDirectory(atPath: side.path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o500])
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: side.path) }
        do { try locked { try files.ask(request("aa")) }; Issue.record("neither took it") } catch {
            #expect("\((error as NSError).userInfo)".contains("support/gate/requests"), "\(error)")
        }
    }

    /// The second folder lies where every account of this Mac can make one: only the user's own, which nobody else can write, is read or written.
    @Test func afolderSomeoneElseCouldWriteIsNotTaken() throws {
        let fm = FileManager.default, there = side.appendingPathComponent("requests")
        try locked { try files.ask(request("aa")) }
        #expect((try fm.attributesOfItem(atPath: side.path)[.posixPermissions] as? Int) == 0o700)
        try fm.setAttributes([.posixPermissions: 0o777], ofItemAtPath: side.path)
        #expect(files.requests().isEmpty && files.request("aa") == nil && files.listedRequests().isEmpty)
        #expect(throws: CocoaError.self) { try locked { try files.ask(request("bb")) } }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: side.path)
        #expect(files.requests().map(\.id) == ["aa"] && names(there) == ["aa.json"])
        // Nor one that is a link to somewhere else.
        let moved = folder.url.appendingPathComponent("elsewhere")
        try fm.moveItem(at: side, to: moved)
        try fm.createSymbolicLink(at: side, withDestinationURL: moved)
        #expect(files.requests().isEmpty)
    }

    @Test func aSecondFileOfAJobsNameIsNoSecondJob() throws {
        try locked { try files.ask(request("aa")) }
        var own = request("aa")
        own.name = "the first"
        try GateFiles(root: root).ask(own)
        #expect(files.requests().map(\.name) == ["the first"] && files.request("aa")?.name == "the first")
        files.withdraw("aa")
        #expect(files.listedRequests().isEmpty, "both go with the job")
    }

    /// T284: every program in an agent's sandbox can write the second folder, and what Steinra does there it does outside that sandbox. `done` there was a link to a folder of his:
    /// the record of a request nobody stood behind was written over the file of its name in it. A half written file that was a link was written through, over any file of his.
    @Test func aLinkInTheSecondFolderLeadsToNoFileOfHis() throws {
        let fm = FileManager.default, his = folder.url.appendingPathComponent("his"), file = his.appendingPathComponent("settings.json")
        let asked = side.appendingPathComponent("requests"), done = side.appendingPathComponent("done"), nothing = Data("{}".utf8)
        try fm.createDirectory(at: his, withIntermediateDirectories: true)
        /// Whether it is as he left it; it is put back for the next step.
        func isHis() -> Bool {
            defer { try? Data("his".utf8).write(to: file) }
            return (try? Data(contentsOf: file)) == Data("his".utf8) && names(his) == ["settings.json"]
        }
        _ = isHis()
        func look() -> GateDesk.Look { GateDesk.look(files: files, reading: room, now: Self.t0 + 1, paused: []) { _ in false } }

        try locked { try files.ask(request("settings")) }
        try fm.createSymbolicLink(at: done, withDestinationURL: his)
        #expect(look().dropped == ["settings"] && isHis(), "the folder is a link")
        #expect(files.done("settings")?.waitEnd == .stoppedWhileWaiting && files.listedRequests().isEmpty, "told in Steinra's own")
        try locked { files.end(.init(id: "settings", exitCode: 0, endedAt: Self.t0 + 2)) }
        #expect(isHis(), "nor by its client, whose files stand there")

        try fm.removeItem(at: done)
        try fm.createDirectory(at: done, withIntermediateDirectories: true)
        try locked { try files.ask(request("bb")) }
        try nothing.write(to: done.appendingPathComponent("bb.json"))
        try fm.createSymbolicLink(at: done.appendingPathComponent("bb.half"), withDestinationURL: file)
        #expect(look().dropped == ["bb"] && isHis(), "the half written record is one")
        try locked { files.end(.init(id: "bb", exitCode: 0, endedAt: Self.t0 + 2)) }
        #expect(isHis() && names(done) == ["bb.json"], "nor written through by its client")

        // A `steinra run` outside the sandbox, whose job's name stands in Steinra's folder for everybody to read.
        try files.ask(request("cc"))
        for dir in [asked, done] {
            try nothing.write(to: dir.appendingPathComponent("cc.json"))
            try fm.createSymbolicLink(at: dir.appendingPathComponent("cc.half"), withDestinationURL: file)
        }
        try files.ask(request("cc", child: 7))
        #expect(files.request("cc")?.child?.pid == 7 && isHis(), "its next word")
        files.end(.init(id: "cc", exitCode: 0, endedAt: Self.t0 + 2))
        #expect(files.done("cc")?.exitCode == 0 && isHis(), "its last")

        try fm.removeItem(at: asked)
        try fm.createSymbolicLink(at: asked, withDestinationURL: his)
        files.withdraw("settings")
        #expect(isHis(), "a request that goes takes no file of his")
        #expect(files.listedRequests().isEmpty && files.requests().isEmpty)
        #expect(throws: CocoaError.self) { try locked { try files.ask(request("dd")) } }
        #expect(isHis())
        // The way to it is one.
        try fm.removeItem(at: asked)
        let claude = side.deletingLastPathComponent(), moved = folder.url.appendingPathComponent("moved")
        try fm.moveItem(at: claude, to: moved)
        try fm.createSymbolicLink(at: claude, withDestinationURL: moved)
        #expect(throws: CocoaError.self) { try locked { try files.ask(request("ee")) } }
        #expect(names(moved.appendingPathComponent("steinra-gate")) == ["done"])
    }

    /// T284: a request that led by a link to a file of 1 GB was read whole at every look; one no look can read held each look up for a quarter of a second.
    @Test func whatIsNoSmallPlainFileThereIsNoRequest() throws {
        let fm = FileManager.default, asked = side.appendingPathComponent("requests"), elsewhere = folder.url.appendingPathComponent("real.json")
        try locked { try files.ask(request("aa")) }
        // A whole request, but for where it stands: under a link, in Steinra's own folder too it may be no larger than one is.
        var one = request("bb")
        try GateFiles.encoder.encode(one).write(to: folder.url.appendingPathComponent("small.json"))
        try fm.createSymbolicLink(at: asked.appendingPathComponent("bb.json"), withDestinationURL: folder.url.appendingPathComponent("small.json"))
        (one.id, one.command) = ("cc", [String(repeating: "x", count: GateFiles.largest)])
        try GateFiles.encoder.encode(one).write(to: elsewhere)
        try fm.moveItem(at: elsewhere, to: asked.appendingPathComponent("cc.json"))
        try fm.createDirectory(at: root.appendingPathComponent("requests"), withIntermediateDirectories: true)
        (one.id, one.name) = ("dd", "large")
        try GateFiles.encoder.encode(one).write(to: elsewhere)
        try fm.createSymbolicLink(at: root.appendingPathComponent("requests/dd.json"), withDestinationURL: elsewhere)
        #expect(mkfifo(asked.appendingPathComponent("ee.json").path, 0o600) == 0)
        for i in 0..<40 { try Data("{}".utf8).write(to: asked.appendingPathComponent("broken\(i).json")) }
        let began = ContinuousClock.now
        #expect(files.requests().map(\.id) == ["aa"])
        #expect(ContinuousClock.now - began < .seconds(5), "40 of them waited for were ten seconds")
        #expect(["bb", "cc", "dd", "ee"].allSatisfy { files.request($0) == nil })
        #expect(GateFiles.broken.withLock { $0[root.appendingPathComponent("requests/dd.json").path] } != nil, "not waited for again until it changes")
        #expect(GateFiles.broken.withLock { known in known.keys.contains { $0.hasPrefix(side.path) } })
        try fm.removeItem(at: root.appendingPathComponent("requests/dd.json"))
        try fm.removeItem(at: side)
        #expect(files.requests().isEmpty)
        #expect(GateFiles.broken.withLock { known in known.keys.allSatisfy { !$0.hasPrefix(side.path) && !$0.hasPrefix(root.path) } }, "nor remembered once they are gone")
    }

    @Test func aFloodOfRequestsThereIsNotReadWhole() throws {
        try locked { try files.ask(request("first")) }
        let asked = side.appendingPathComponent("requests")
        for i in 0..<600 { try GateFiles.encoder.encode(request("r\(i)")).write(to: asked.appendingPathComponent("r\(i).json")) }
        try files.ask(request("own"))
        let seen = files.requests()
        #expect(seen.first?.id == "own" && (100...300).contains(seen.count))
        #expect(files.listedRequests() == Set(seen.map(\.id)))
    }

    /// T287: with an old date it had Steinra delete the log of another agent's job of that id.
    @Test func anOldRecordThereTakesNoLogAway() throws {
        let fm = FileManager.default, there = side.appendingPathComponent("done"), record = there.appendingPathComponent("aa.json"), log = files.logsDir.appendingPathComponent("aa.log")
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        for d in [there, files.logsDir] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: side.path)
        try Data("its log".utf8).write(to: log)
        try GateFiles.encoder.encode(GateFiles.Done(id: "aa", exitCode: 0, endedAt: old)).write(to: record)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: record.path)
        files.pruneDone(now: Date())
        #expect(!fm.fileExists(atPath: record.path) && fm.fileExists(atPath: log.path))
    }

    /// Any program in a sandbox can write there that a job of another agent's has ended.
    @Test func aJobAskedInSteinrasFolderDoesNotEndBesideIt() throws {
        let there = side.appendingPathComponent("done"), said = GateFiles.Done(id: "aa", exitCode: 0, endedAt: Self.t0)
        try FileManager.default.createDirectory(at: there, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: side.path)
        try GateFiles.encoder.encode(said).write(to: there.appendingPathComponent("aa.json"))
        #expect(files.done("aa") == said, "set up: read where nobody asked in Steinra's own")
        try files.ask(request("aa"))
        #expect(files.done("aa") == nil && files.stage("aa", now: Self.t0) == .steinraNotAnswering)
        files.end(.init(id: "aa", exitCode: 7, endedAt: Self.t0 + 5))
        #expect(files.done("aa")?.exitCode == 7)
    }
}
#endif
