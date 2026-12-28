import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseGateKit
#if os(Windows)
import WinSDK
#endif

/// T27: the gate's files between an agent's `steinra` command and Steinra, driven in a temporary folder. Shared by
/// the Mac and Windows (PulseGateKit, T51 part 4), so both run these.
@Suite struct GateFilesTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let gb: UInt64 = 1 << 30

    let folder = TestFolder("gate")
    var files: GateFiles { GateFiles(root: folder.url) }
    let reading = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 4)

    func request(_ id: String, client: Int32, at offset: TimeInterval, gpu: Bool = false) -> GateRequest {
        GateRequest(id: id, name: "job-\(id)", folder: "/tmp", command: ["sleep", "1"], needRAM: 2 * Self.gb, gpu: gpu,
                    client: JobKey(pid: client, started: Self.t0), askedAt: Self.t0 + offset, via: "cli")
    }

    /// A script handed over as one argument made a request no look opens: a job that waited for ever on no list (T205).
    @Test func aJobWithALongCommandIsAskedAndSeen() throws {
        let files = GateFiles(root: FileManager.default.temporaryDirectory.appendingPathComponent("gate-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: files.root) }
        func request(_ id: String, _ command: [String], name: String = "long") -> GateRequest {
            GateRequest(id: id, name: name, folder: "/tmp", command: command, needRAM: nil, gpu: false, client: JobKey(pid: 1, started: nil), askedAt: Date(timeIntervalSince1970: 1_800_000_000), via: "cli")
        }
        try files.ask(request("a", ["python3", "-c", String(repeating: "a", count: 70_000)]))
        try files.ask(request("b", (0..<9_000).map { "file-\($0).png" }))
        try files.ask(request("c", ["blender", "-b", "shot.blend"]))
        let seen = files.requests()
        #expect(Set(seen.map(\.id)) == ["a", "b", "c"])
        #expect(seen.first { $0.id == "c" }?.command == ["blender", "-b", "shot.blend"] && seen.first { $0.id == "a" }?.command.first == "python3")
        #expect(throws: (any Error).self, "too large even so: its agent hears of it") { try files.ask(request("d", ["x"], name: String(repeating: "n", count: 70_000))) }
    }

    /// T44: a timed request round-trips through its file, waits with its time as the reason, and is handed to the
    /// owner's notice — granted or not (one set for "now" may start at the very look that first sees it).
    @Test func aTimedRequestWaitsForItsTimeAndIsListedForTheNotice() throws {
        var timed = request("tt", client: 101, at: 0)
        timed.startAfter = Self.t0 + 3600
        try files.ask(timed)
        #expect(files.request("tt")?.startAfter == Self.t0 + 3600)
        let look = GateDesk.look(files: files, reading: reading, now: Self.t0 + 5, paused: []) { _ in true }
        #expect(look.granted.isEmpty)
        #expect(files.grant("tt") == nil)
        #expect(look.timed == [TimedJob(id: "tt", name: "job-tt", at: Self.t0 + 3600)])
        #expect(try #require(files.state()).waiting.first?.wait == .timed(at: Self.t0 + 3600))
        let due = GateDesk.look(files: files, reading: reading, now: Self.t0 + 3600, paused: []) { _ in true }
        #expect(due.granted == ["tt"])
        #expect(due.timed.map(\.id) == ["tt"])
    }

    /// T150: a request file is another program's. A need near UInt64.max plus the margin ended Steinra at every look.
    @Test func anAskAboveAllMemoryWaitsAndEndsNothing() throws {
        var huge = request("hh", client: 101, at: 0)
        huge.needRAM = .max
        try files.ask(huge)
        try files.ask(request("ii", client: 102, at: 1))
        let look = GateDesk.look(files: files, reading: reading, now: Self.t0 + 5, paused: []) { _ in true }
        #expect(look.granted == ["ii"] && files.grant("hh") == nil)
        #expect(try #require(files.state()).waiting.first?.need == Gate.mostNeed)
    }

    /// T280: a suite's first step stood behind the memory kept for the suite itself, "1.8 GB free, short of its start" with 5.8 free.
    @Test func aStepIsLetRunBesideTheSuiteItBelongsTo() throws {
        var suite = request("suite", client: 101, at: 0), step = request("step", client: 102, at: 2), other = request("other", client: 103, at: 1)
        (suite.needRAM, step.needRAM, other.needRAM, step.inside) = (4 * Self.gb, Self.gb, Self.gb, "suite")
        try files.ask(suite)
        let room = GateReading(availableRAM: 4 * Self.gb + Gate.margin, pressure: .normal, gpuBusy: 4)
        #expect(GateDesk.look(files: files, reading: room, now: Self.t0, paused: []) { _ in true }.granted == ["suite"])
        try files.ask(other)
        try files.ask(step)
        #expect(GateDesk.look(files: files, reading: room, now: Self.t0 + 5, paused: []) { _ in true }.granted == ["step"], "asked after the other, and let run before it")
        #expect(try #require(files.state()).waiting.map(\.id) == ["other"])
        // The line its row tells is the one it is judged by: beside its own suite alone the machine is idle.
        var idle = GateReading(availableRAM: Self.gb / 2, pressure: .normal, gpuBusy: 4, totalRAM: 32 * Self.gb, cpuBusy: 5, celsius: 50)
        try files.ask({ var two = step; two.id = "two"; return two }())
        files.withdraw("step")
        _ = GateDesk.look(files: files, reading: idle, now: Self.t0 + 10, paused: []) { _ in true }
        let waiting = try #require(files.state()).waiting
        #expect(waiting.first { $0.id == "two" }?.startsAt == Self.gb && waiting.first { $0.id == "other" }?.startsAt == Self.gb + Gate.margin)
        idle.availableRAM = Self.gb
        #expect(GateDesk.look(files: files, reading: idle, now: Self.t0 + 15, paused: []) { _ in true }.granted == ["two"])
    }

    @Test func theFirstRequestIsGrantedAndTheStateTellsTheSecondItsPlace() throws {
        try files.ask(request("aa", client: 101, at: 0))
        try files.ask(request("bb", client: 102, at: 1))
        let look = GateDesk.look(files: files, reading: reading, now: Self.t0 + 2, paused: []) { _ in true }
        #expect(look.granted == ["aa"])
        #expect(files.grant("aa") != nil)
        #expect(files.grant("bb") == nil)
        let state = try #require(files.state())
        #expect(state.running.map(\.id) == ["aa"])
        #expect(state.running.first?.folder == "/tmp", "the folder it was asked from (owner 2026-12-13)")
        // It fits and starts at the next look; its row says what it asked and the free memory it starts at (T36).
        #expect(state.waiting == [GateState.Waiting(id: "bb", name: "job-bb", place: 1, wait: nil, need: 2 * Self.gb,
                                                    startsAt: 2 * Self.gb + Gate.margin, folder: "/tmp", client: files.request("bb")?.client.pid)])
        #expect(state.isFresh(now: Self.t0 + 3))
    }

    /// T113: on an idle, cool machine a job starts once its own need is free (T105), but not while a job just granted
    /// still loads. The waiting row's "starts at" told `steinra status` the idle line (2 GB) while its own reason waited
    /// for need + margin: "asks 2.0 GB, starts at 2.0 GB free — 1.0 GB free, short of its start".
    @Test func aWaitingRowStartsAtTheLineItsOwnReasonWaitsFor() throws {
        try files.ask(request("aa", client: 101, at: 0))
        try files.ask(request("bb", client: 102, at: 1))
        let idle = GateReading(availableRAM: 3 * Self.gb, pressure: .normal, gpuBusy: 5, totalRAM: 32 * Self.gb,
                               cpuBusy: 5, celsius: 50)
        let look = GateDesk.look(files: files, reading: idle, now: Self.t0 + 2, paused: []) { _ in true }
        #expect(look.granted == ["aa"], "idle: its own 2 GB is free (setup)")
        let row = try #require(look.state.waiting.first)
        guard case .memory(_, _, let startsAt?, _) = row.wait else { Issue.record("bb waits for memory: \(String(describing: row.wait))"); return }
        #expect(startsAt == 2 * Self.gb + Gate.margin, "aa still loads: the margin holds (setup)")
        #expect(row.startsAt == startsAt)
    }

    @Test func aRequestWhoseClientDiedIsDroppedWithItsGrant() throws {
        try files.ask(request("aa", client: 101, at: 0))
        _ = GateDesk.look(files: files, reading: reading, now: Self.t0, paused: []) { _ in true }
        #expect(files.grant("aa") != nil)
        let look = GateDesk.look(files: files, reading: reading, now: Self.t0 + 5, paused: []) { $0.pid != 101 }
        #expect(look.dropped == ["aa"])
        #expect(files.request("aa") == nil)
        #expect(files.grant("aa") == nil)
    }

    /// T205: a client that was killed leaves its job running (it is on purpose no kill-on-close job). The job keeps its place while it runs,
    /// or the next render started beside it.
    @Test func aJobWhoseClientWasKilledKeepsItsPlaceUntilItEnds() throws {
        var r = request("aa", client: 101, at: 0, gpu: true)
        r.child = JobKey(pid: 201, started: Self.t0)
        try files.ask(r)
        _ = GateDesk.look(files: files, reading: reading, now: Self.t0, paused: []) { _ in true }
        var look = GateDesk.look(files: files, reading: reading, now: Self.t0 + 5, paused: []) { $0.pid != 101 }
        #expect(look.dropped.isEmpty && look.state.running.map(\.id) == ["aa"])
        look = GateDesk.look(files: files, reading: reading, now: Self.t0 + 10, paused: []) { ![101, 201].contains($0.pid) }
        #expect(look.dropped == ["aa"] && files.request("aa") == nil)
    }

    /// T205: a file that makes no request is not waited for at every look, a quarter of a second each on the window's thread; changed, it is
    /// read again.
    @Test func aBrokenRequestIsWaitedForOnce() throws {
        try FileManager.default.createDirectory(at: files.requestsDir, withIntermediateDirectories: true)
        let url = files.requestsDir.appendingPathComponent("bad.json")
        try Data("{".utf8).write(to: url)
        #expect(files.requests().isEmpty)
        // The quickest look, not their sum: a look that waits takes `stateWait` each time, however busy the machine is.
        let quickest = (0..<10).map { _ in
            let began = Date()
            #expect(files.requests().isEmpty)
            return Date().timeIntervalSince(began)
        }.min() ?? .infinity
        #expect(quickest < GateFiles.stateWait, "each look waited for it again")
        try FileManager.default.removeItem(at: url)
        try files.ask(request("bad", client: 1, at: 0))
        try FileManager.default.setAttributes([.modificationDate: Date() + 5], ofItemAtPath: url.path)
        #expect(files.requests().map(\.id) == ["bad"])
    }

    @Test func aGrantWithoutItsRequestIsRemoved() throws {
        try files.write(grant: GateGrant(id: "gone", grantedAt: Self.t0))
        _ = GateDesk.look(files: files, reading: reading, now: Self.t0, paused: []) { _ in true }
        #expect(files.grant("gone") == nil)
    }

    @Test func theSecondGPUJobWaitsUntilTheFirstEnds() throws {
        try files.ask(request("aa", client: 101, at: 0, gpu: true))
        try files.ask(request("bb", client: 102, at: 1, gpu: true))
        _ = GateDesk.look(files: files, reading: reading, now: Self.t0, paused: []) { _ in true }
        let busy = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 95)
        var look = GateDesk.look(files: files, reading: busy, now: Self.t0 + 120, paused: []) { _ in true }
        #expect(look.granted.isEmpty)
        #expect(look.state.waiting.first?.wait == .gpuBusy(percent: 95, limit: Gate.gpuLimitBesideRender))
        files.withdraw("aa")  // the first job ended: its client removes its request
        look = GateDesk.look(files: files, reading: reading, now: Self.t0 + 125, paused: []) { _ in true }
        #expect(look.granted == ["bb"])
    }

    /// T95: a running job asked without `--gpu`, found on the GPU while a `--gpu` job waits, holds that job to the limit
    /// beside a render, and stays a GPU job after its GPU time can no longer be read; nothing is read while no GPU job waits.
    @Test func aJobSeenOnTheGPUHoldsTheNextGPUJobAndStaysSeen() throws {
        var lora = request("lora", client: 101, at: 0)
        lora.child = JobKey(pid: 500, started: Self.t0)
        try files.ask(lora)
        var reads = 0
        var look = GateDesk.look(files: files, reading: reading, now: Self.t0, paused: [],
                                 gpuUse: { _ in reads += 1; return ["lora"] }) { _ in true }
        #expect(look.granted == ["lora"])
        #expect(reads == 0)
        try files.ask(request("perf", client: 102, at: 100, gpu: true))
        let busy = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 60)
        var asked: [String: Int32] = [:]
        look = GateDesk.look(files: files, reading: busy, now: Self.t0 + 120, paused: [],
                             gpuUse: { asked = $0; return ["lora"] }) { _ in true }
        #expect(asked == ["lora": 500])
        #expect(look.granted.isEmpty)
        #expect(look.gpuSeen == ["lora"])
        #expect(look.state.running.first?.gpuSeen == true)
        #expect(look.state.waiting.first?.wait == .gpuBusy(percent: 60, limit: Gate.gpuLimitBesideRender))
        look = GateDesk.look(files: files, reading: busy, now: Self.t0 + 125, paused: [], gpuSeen: look.gpuSeen,
                             gpuUse: { _ in [] }) { _ in true }
        #expect(look.granted.isEmpty)
        #expect(look.gpuSeen == ["lora"])
    }

    /// T133: the look begins the first's approach, publishes the held row's reason, and the job starts at the look
    /// that is handed the approach a minute later, for no job runs that holds what the first lacks (T332).
    @Test func aJobNearTheFirstsLineIsHeldUntilTheHoldEnds() throws {
        var head = request("head", client: 101, at: 0)
        head.needRAM = 20 * Self.gb
        var small = request("small", client: 102, at: 10)
        small.needRAM = 4 * Self.gb
        try files.ask(head)
        try files.ask(small)
        let gap: UInt64 = 3, nearReading = GateReading(availableRAM: 20 * Self.gb + Gate.margin - gap * Self.gb,
                                                       pressure: .normal, gpuBusy: 4)
        var look = GateDesk.look(files: files, reading: nearReading, now: Self.t0 + 60, paused: []) { _ in true }
        #expect(look.granted.isEmpty)
        #expect(look.nearLine == Gate.NearLine(first: "head", since: Self.t0 + 60, alone: Self.t0 + 60))
        #expect(look.state.waiting.first { $0.id == "small" }?.wait == .nearLine(first: "job-head", gap: gap * Self.gb))
        look = GateDesk.look(files: files, reading: nearReading, now: Self.t0 + 60 + Gate.roomComesBack, paused: [],
                             nearLine: look.nearLine) { _ in true }
        #expect(look.granted == ["small"])
    }

    @Test func anIDThatCouldLeaveTheFolderIsRefused() {
        #expect(!GateFiles.isValidID("../held"))
        #expect(!GateFiles.isValidID(""))
        #expect(GateFiles.isValidID(GateFiles.newID()))
        var bad = request("x", client: 1, at: 0)
        bad.id = "../../evil"
        #expect(throws: (any Error).self) { try files.ask(bad) }
    }

    // MARK: - The owner's Cancel (2026-11-17)

    /// Ctrl-Z on a waiting `steinra run`: let run, it would begin at some later `fg`, whatever room there is then (T231).
    @Test func aWaitingJobThatStandsStillKeepsItsPlaceAndIsNotLetRun() throws {
        try files.ask(request("aa", client: 101, at: 0))
        try files.ask(request("bb", client: 102, at: 1))
        let stands = GateDesk.look(files: files, reading: reading, now: Self.t0 + 2, paused: [], stopped: { $0.pid == 101 }) { _ in true }
        #expect(stands.granted == ["bb"] && files.grant("aa") == nil)
        let row = try #require(files.state()?.waiting.first)
        #expect(row.id == "aa" && row.place == 1 && row.wait == nil && row.isStopped == true)
        #expect(try #require(GateText.statusReply(files.state(), json: false, now: Self.t0 + 3).text.split(separator: "\n").last).contains("#1 job-aa — asks 2.0 GB, starts at " + GateText.gb(2 * Self.gb + Gate.margin) + " free — its steinra run is stopped (Ctrl-Z)"))
        #expect(try #require(files.state()).waitsForRoom == false, "it stands: the process list is not read for it, and an update need not wait (T233)")
        let goesOn = GateDesk.look(files: files, reading: reading, now: Self.t0 + 200, paused: []) { _ in true }
        #expect(goesOn.granted == ["aa"])
    }

    /// Its owner's Quit ends no timed job before its time, standing or not (T233).
    @Test func aTimedJobThatStandsStillStaysTimed() throws {
        var later = request("aa", client: 101, at: 0)
        later.startAfter = Self.t0 + 3_600
        try files.ask(later)
        let state = GateDesk.look(files: files, reading: reading, now: Self.t0 + 2, paused: [], stopped: { _ in true }) { _ in true }.state
        #expect(state.waiting.first?.isStopped == true && state.waiting.first?.wait == .timed(at: later.dueAt) && state.endedByOwnerQuit(cancelled: []) == 0)
        // It does not start when it goes on, but at its time (T235).
        #expect(GateText.describe(try #require(state.waiting.first)) == "its steinra run is stopped (Ctrl-Z) — timed: starts at \(GateClock.local(later.dueAt)) or later, once that goes on (fg)")
    }

    /// Nor does another wait for it: the first in line short of memory holds the small jobs behind it, unless it stands still.
    @Test func nobodyIsHeldForAJobThatStandsStill() throws {
        var big = request("aa", client: 101, at: 0)
        big.needRAM = 8 * Self.gb
        try files.ask(big)
        try files.ask(request("bb", client: 102, at: 1))
        let short = GateReading(availableRAM: 7 * Self.gb + Gate.margin, pressure: .normal, gpuBusy: 0, totalRAM: 32 * Self.gb)
        let held = GateDesk.look(files: files, reading: short, now: Self.t0 + 2, paused: []) { _ in true }
        let near = try #require(held.nearLine, "the first is 1 GB short, bb would take 2 (setup)")
        #expect(held.granted.isEmpty && near.first == "aa")
        let free = GateDesk.look(files: files, reading: short, now: Self.t0 + 4, paused: [], nearLine: near, stopped: { $0.pid == 101 }) { _ in true }
        #expect(free.granted == ["bb"])
    }

    /// The others run slowed only while the project he put first has work: a job of its own that stands still is none.
    @Test func aJobThatStandsStillIsNoWorkOfTheFirstProject() throws {
        try files.ask(request("aa", client: 101, at: 0))
        let project = FirstProject(folder: "/Users/me/film", now: Self.t0), hot = GateReading(availableRAM: 24 * Self.gb, pressure: .normal, gpuBusy: 0, hottestSoC: 101)
        for stands in [false, true] {
            let look = GateDesk.look(files: files, reading: hot, now: Self.t0 + 2, paused: [], first: project, place: { _ in "/Users/me/film" }, stopped: { _ in stands }) { _ in true }
            #expect(look.granted.isEmpty && look.firstHasWork == !stands)
        }
    }

    @Test func aCancelledJobIsNeverGrantedAndLeavesTheWaitingList() throws {
        try files.ask(request("aa", client: 101, at: 0))
        try files.ask(request("bb", client: 102, at: 1))
        let look = GateDesk.look(files: files, reading: reading, now: Self.t0 + 2, paused: [], cancelled: ["aa"]) { _ in true }
        #expect(look.granted == ["bb"])
        #expect(files.grant("aa") == nil)
        #expect(look.state.waiting.isEmpty)
        #expect(look.state.cancelled == ["aa"])
        #expect(look.state.wasCancelled("aa"))
        #expect(look.asked == ["aa", "bb"])
    }

    @Test func cancelLeavesAJobThatAlreadyStartedAlone() throws {
        try files.ask(request("aa", client: 101, at: 0))
        let look = GateDesk.look(files: files, reading: reading, now: Self.t0, paused: []) { _ in true }
        #expect(look.granted == ["aa"])
        #expect(GateDesk.cancel("aa", files: files, state: look.state, cancelled: ["aa"], send: { _ in [] }, alive: { _ in false }) == .alreadyStarted)
        #expect(files.state()?.wasCancelled("aa") == false, "nothing is published for a job that runs")
    }

    @Test func cancelOfARequestAlreadyGoneSendsNothing() throws {
        let state = GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: [])
        #expect(GateDesk.cancel("zz", files: files, state: state, cancelled: ["zz"], send: { _ in [] }, alive: { _ in false }) == .gone)
    }

    @Test func aStateWrittenBeforeCancelReadsAsNoneCancelled() throws {
        // The state file as Steinra wrote it before Cancel existed.
        let old = #"{"availableRAM":1,"pressure":1,"running":[],"time":1800000000,"waiting":[]}"#
        let state = try GateFiles.decoder.decode(GateState.self, from: Data(old.utf8))
        #expect(state.cancelled == nil)
        #expect(!state.wasCancelled("aa"))
    }

    /// T90: the closing write keeps the last rows, marks who closed and is never fresh; a state from before the mark
    /// reads as running.
    @Test func theClosingStateNamesWhoClosed() throws {
        try files.ask(request("aa", client: 101, at: 0))
        _ = GateDesk.look(files: files, reading: GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0),
                          now: Self.t0, paused: []) { _ in true }
        files.markClosed(.owner, now: Self.t0 + 1)
        let closed = try #require(files.state())
        #expect(closed.closedBy == .owner)
        #expect(closed.time == Self.t0 + 1)
        #expect(closed.waiting.map(\.id) == ["aa"], "the rows stay for `steinra status`")
        #expect(!closed.isFresh(now: Self.t0 + 1))
        let old = #"{"availableRAM":1,"pressure":1,"running":[],"time":1800000000,"waiting":[]}"#
        #expect(try GateFiles.decoder.decode(GateState.self, from: Data(old.utf8)).closedBy == nil)
    }

    /// T90-Mac: a look still running as Steinra quits finishes after the closing mark; its write would read as a crash,
    /// and every waiting job would open Steinra again after the owner's own Quit. The next Steinra is a new process,
    /// whose looks write again.
    @Test func aLookFinishingAfterTheClosingMarkDoesNotWriteOverIt() throws {
        try files.ask(request("aa", client: 101, at: 0))
        files.markClosed(.owner, now: Self.t0)
        _ = GateDesk.look(files: files, reading: GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0),
                          now: Self.t0 + 1, paused: []) { _ in true }
        #expect(files.state()?.closedBy == .owner)
        // Another gate folder in the same process is not held by this one's mark.
        let other = GateFiles(root: files.root.appendingPathComponent("other"))
        try other.publish(GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: []))
        #expect(other.state() != nil)
    }

    /// My jobs' Cancel builds on the newest state on disk; after a quit that one carries the closing mark, which must
    /// not be written again by the running Steinra — the other waits would read it as the owner's Quit and end.
    @Test func aCancelBuildingOnAClosedStateWritesItAsRunning() throws {
        let closedOnDisk = GateFiles(root: files.root.appendingPathComponent("closed"))
        try closedOnDisk.ask(request("aa", client: 101, at: 0))
        try closedOnDisk.ask(request("bb", client: 102, at: 1))
        var last = GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil,
                             waiting: [.init(id: "aa", name: "job-aa", place: 1, wait: nil), .init(id: "bb", name: "job-bb", place: 2, wait: nil)],
                             running: [])
        last.closedBy = .owner
        try closedOnDisk.write(last)
        _ = GateDesk.cancel("aa", files: closedOnDisk, state: last, cancelled: ["aa"], send: { _ in [] }, alive: { _ in false })
        let told = try #require(closedOnDisk.state())
        #expect(told.cancelled == ["aa"])
        #expect(told.closedBy == nil)
    }

    @Test func theStateIsPublishedBeforeTheClientIsSignalled() throws {
        // What the client would read at the moment the signal goes out must already name the job cancelled. A real
        // process reading it on SIGTERM is too slow to tell the order apart (it passed with the order reversed), so
        // the signal is recorded with the state as it stood when it was sent.
        try files.ask(request("aa", client: 101, at: 0))
        let look = GateDesk.look(files: files, reading: GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0),
                                 now: Self.t0, paused: []) { _ in true }
        var stateWhenSent: GateState?
        let outcome = GateDesk.cancel("aa", files: files, state: look.state, cancelled: ["aa"],
                                      send: { keys in stateWhenSent = files.state(); return keys }, alive: { _ in true })
        #expect(outcome == .cancelled)
        #expect(stateWhenSent?.wasCancelled("aa") == true)
    }

    @Test func aClientTheSignalCannotReachIsReportedAndKeepsWaiting() throws {
        // A client run by another user: alive, but the signal does not reach it.
        try files.ask(request("aa", client: 4242, at: 0))
        let state = GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: [])
        #expect(GateDesk.cancel("aa", files: files, state: state, cancelled: ["aa"], send: { _ in [] }, alive: { _ in true }) == .notStopped)
        // The same miss with the client gone: it left the line by itself.
        #expect(GateDesk.cancel("aa", files: files, state: state, cancelled: ["aa"], send: { _ in [] }, alive: { _ in false }) == .gone)
    }

    @Test func cancelBuildsOnTheNewestStateOnDisk() throws {
        // A look newer than the one the app last applied already wrote another job as running.
        try files.ask(request("bb", client: 102, at: 0))
        _ = GateDesk.look(files: files, reading: reading, now: Self.t0, paused: []) { _ in true }
        let stale = GateState(time: Self.t0 - 5, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: [])
        try files.ask(request("cc", client: 999_999, at: 1))
        _ = GateDesk.cancel("cc", files: files, state: stale, cancelled: ["cc"], send: { _ in [] }, alive: { _ in false })
        let told = try #require(files.state())
        #expect(told.running.map(\.id) == ["bb"], "the newer look's running job is kept")
        #expect(told.wasCancelled("cc"))
    }

    @Test func aDoneRecordWrittenBeforeWaitEndsReadsAsRan() throws {
        let old = #"{"endedAt":1800000000,"exitCode":0,"id":"aa"}"#
        let done = try GateFiles.decoder.decode(GateFiles.Done.self, from: Data(old.utf8))
        #expect(done.waitEnd == nil)
        try files.finish(.init(id: "bb", exitCode: 143, endedAt: Self.t0, waitEnd: .cancelledByOwner))
        #expect(files.done("bb")?.waitEnd == .cancelledByOwner)
    }

    @Test func doneFilesAreKeptAWeek() throws {
        try files.finish(.init(id: "old", exitCode: 0, endedAt: Self.t0))
        try files.finish(.init(id: "new", exitCode: 3, endedAt: Self.t0 + GateFiles.keepDone))
        // By the file's date first (T205: 1,431 records took 10.8 s to open on the laptop), so each file is as old as its record.
        for (id, at) in [("old", Self.t0), ("new", Self.t0 + GateFiles.keepDone)] {
            try FileManager.default.setAttributes([.modificationDate: at], ofItemAtPath: files.doneDir.appendingPathComponent(id + ".json").path)
        }
        files.pruneDone(now: Self.t0 + GateFiles.keepDone + 1)
        #expect(files.done("old") == nil)
        #expect(files.done("new")?.exitCode == 3)
    }

    // MARK: - What job_status reads (T39, 2026-11-18)

    func log(_ id: String, madeAt: Date) throws {
        try FileManager.default.createDirectory(at: files.logsDir, withIntermediateDirectories: true)
        let url = files.logsDir.appendingPathComponent(id + ".log")
        try Data("steinra: asked\n".utf8).write(to: url)
        try Self.setCreated(url, madeAt)
        let read = try #require(try url.resourceValues(forKeys: [.creationDateKey]).creationDate)
        #expect(abs(read.timeIntervalSince(madeAt)) < 1, "the log was backdated (setup)")
    }

    /// Windows' Foundation accepts `.creationDate` in setAttributes and changes nothing (measured 2026-11-28), so the
    /// test sets it with Windows' own call there.
    static func setCreated(_ url: URL, _ date: Date) throws {
        #if os(Windows)
        let ticks = UInt64((date.timeIntervalSince1970 * 10_000_000).rounded()) + 116_444_736_000_000_000
        var time = FILETIME(dwLowDateTime: DWORD(ticks & 0xFFFF_FFFF), dwHighDateTime: DWORD(ticks >> 32))
        let path = Array(url.withUnsafeFileSystemRepresentation { String(cString: $0!) }.utf16) + [0]
        let handle = CreateFileW(path, DWORD(FILE_WRITE_ATTRIBUTES), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil,
                                 DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        guard let handle, handle != INVALID_HANDLE_VALUE else { throw CocoaError(.fileWriteUnknown) }
        defer { CloseHandle(handle) }
        guard SetFileTime(handle, &time, nil, nil) else { throw CocoaError(.fileWriteUnknown) }
        #else
        try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: url.path)
        #endif
    }

    @Test func aJobWithOnlyItsLogIsStartingThenEndedWithoutARecord() throws {
        // MCP's run_job made the log; its `steinra run` was killed before it asked or before it wrote its end.
        let made = Date()
        try log("aa", madeAt: made)
        #expect(files.stage("aa", now: made + 5) == .starting)
        #expect(files.stage("aa", now: made + GateFiles.startGrace + 1) == .endedWithoutRecord)
        #expect(files.stage("zz", now: made) == .unknown)
        #expect(files.stage("../held", now: made) == .unknown)
    }

    /// T228 (laptop 2026-12-23): a build asking 4 GB started with 6 GB of memory free while Windows had about 5 left to promise; four minutes later 0.3 GB were, and
    /// its compiler could not go on. It waits for both, a job still loading counts against both, and `steinra status` prints both.
    @Test func aJobWaitsWhileWindowsCannotPromiseItsMemory() throws {
        try files.ask(request("build", client: 101, at: 0))
        let need = try #require(files.request("build")).need, starts = Gate.wanted(need: need, totalRAM: nil, idle: false), promised = need + Gate.promiseMargin
        func look(promise: UInt64?, at: TimeInterval) -> GateDesk.Look {
            GateDesk.look(files: files, reading: GateReading(availableRAM: starts + Self.gb, pressure: .normal, gpuBusy: 90, commitFree: promise), now: Self.t0 + at, paused: []) { _ in true }
        }
        let short = look(promise: promised - 1, at: 2)
        #expect(short.granted.isEmpty && short.state.waiting.first?.wait == .memory(need: need, available: promised - 1, startsAt: promised, promised: true))
        // T223, J7: that amount is not free memory, on the job's own line either.
        let line = "starts at " + GateText.gb(promised) + " left to commit \u{2014} " + GateText.gb(promised - (1 << 30) / 10) + " left to commit, short of its start"
        #expect(GateText.status(short.state, running: true, now: Self.t0).contains(line), "\(GateText.status(short.state, running: true, now: Self.t0))")
        let said = GateText.gb(starts + Self.gb) + " free, " + GateText.gb(promised - 1) + " left to commit"
        #expect(files.state()?.commitFree == promised - 1 && GateText.status(short.state, running: true, now: Self.t0).contains("memory: " + said + " \u{B7} pressure normal"))
        #expect(look(promise: promised, at: 4).granted == ["build"], "both are there")
        let loading = [Gate.Loading(need: Self.gb, gpu: false)]
        func room(_ promise: UInt64?) -> GateWait? { Gate.room(need: need, gpu: false, reading: GateReading(availableRAM: 90 * Self.gb, pressure: .normal, gpuBusy: nil, commitFree: promise), loading: loading) }
        #expect(room(promised) != nil && room(promised + Self.gb) == nil && room(nil) == nil, "the Mac has no such limit")
        // Free memory is the smaller one: said as before, and no word of the other in the file an older `steinra` reads.
        let free = Gate.room(need: need, gpu: false, reading: GateReading(availableRAM: starts - 1, pressure: .normal, gpuBusy: nil, commitFree: starts + Self.gb), loading: [])
        #expect(free == .memory(need: need, available: starts - 1, startsAt: starts) && GateText.describe(free).hasPrefix(GateText.gb(starts - (1 << 30) / 10) + " free, short of its start"))
        #expect(!String(decoding: try JSONEncoder().encode(free), as: UTF8.self).contains("promised"))
        // A state written before the field: nothing is said of it.
        let old = GateState(time: Self.t0, availableRAM: 8 << 30, pressure: .normal, gpuBusy: 12, waiting: [], running: [])
        #expect(GateText.status(old, running: true, now: Self.t0).contains("memory: 8.0 GB free \u{B7} pressure normal"))
    }

    /// T209: the project he put first is found by the folder its jobs were asked from, and `steinra status` says it to the agents that wait.
    @Test func theFirstProjectsJobGoesAheadAndTheStateSaysSo() throws {
        try files.ask(request("other", client: 101, at: 0))
        var mine = request("mine", client: 102, at: 1)
        mine.folder = "/work/game/tools"
        try files.ask(mine)
        let project = FirstProject(folder: "/work/game", now: Self.t0)
        func look(_ project: FirstProject?, celsius: Double? = nil, at: TimeInterval = 2) -> GateDesk.Look {
            GateDesk.look(files: files, reading: GateReading(availableRAM: 24 * Self.gb, pressure: .normal, gpuBusy: 0, hottestSoC: celsius), now: Self.t0 + at, paused: [], first: project) { _ in true }
        }
        let hot = look(project, celsius: 101)
        #expect(hot.firstHasWork && hot.firstWaitsForHeat && hot.granted.isEmpty && hot.state.waiting.first?.id == "mine")
        let cool = look(project)
        #expect(cool.granted == ["mine"] && cool.firstHasWork && !cool.firstWaitsForHeat)
        #expect(files.state()?.firstProject == "/work/game" && GateText.status(cool.state, running: true, now: Self.t0).contains("\nfirst: /work/game until \(GateClock.local(project.until)) — "))
        // Over: as if he had put none.
        let over = look(project, at: FirstProject.lasts + 1)
        #expect(!over.firstHasWork && over.state.firstProject == nil && !GateText.status(over.state, running: true, now: Self.t0).contains("first:"))
        #expect(!look(nil).firstHasWork)
        // One he paused and one timed for later are no work: the others stayed slowed for nothing, up to four hours.
        let paused = GateDesk.look(files: files, reading: GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0), now: Self.t0 + 3, paused: ["mine"], first: project) { _ in true }
        #expect(paused.state.running.contains { $0.id == "mine" && $0.paused } && !paused.firstHasWork)
        files.withdraw("mine")
        var later = request("later", client: 103, at: 2)
        (later.folder, later.startAfter) = ("/work/game", Self.t0 + 3600)
        try files.ask(later)
        #expect(!look(project, at: 4).firstHasWork)
    }

    /// T289: its job waited for memory the others held, and they ran some thirty times slower for it: put first, it waited the longer.
    @Test func whileItsJobIsShortOfMemoryTheOthersRunAtFullSpeed() throws {
        func ask(_ id: String, client: Int32) throws {
            var r = request(id, client: client, at: 0)
            (r.folder, r.needRAM) = ("/work/game", 8 * Self.gb)
            try files.ask(r)
        }
        func look(free: UInt64, _ pressure: PressureLevel = .normal, celsius: Double? = nil, paused: Set<String> = [], at: TimeInterval = 2) -> GateDesk.Look {
            GateDesk.look(files: files, reading: GateReading(availableRAM: free * Self.gb, pressure: pressure, gpuBusy: 0, hottestSoC: celsius), now: Self.t0 + at, paused: paused,
                          first: FirstProject(folder: "/work/game", now: Self.t0)) { _ in true }
        }
        try ask("mine", client: 101)
        #expect(!look(free: 4).firstHasWork && !look(free: 24, .warning).firstHasWork)
        let both = look(free: 4, celsius: 101)
        #expect(both.firstWaitsForHeat && !both.firstHasWork, "hot as well: cooler, it would not start either")
        #expect(look(free: 24, celsius: 101).firstHasWork, "for heat they are slowed: that is what cools the chip")
        #expect(look(free: 24).granted == ["mine"])
        try ask("next", client: 102)
        #expect(look(free: 4, at: 100).firstHasWork, "one of its runs")
        #expect(!look(free: 4, paused: ["mine"], at: 101).firstHasWork, "he paused that one")
    }

    /// T290: the look holds what his order has behind another, its steps too, and says which jobs could not start whoever stood still for them.
    @Test func whatHisOrderHoldsIsNotLetRun() throws {
        for (id, at) in [("aa", 0.0), ("bb", 1)] { try files.ask(request(id, client: Int32(100 + Int(at)), at: at)) }
        func look(free: UInt64, placed: [String] = [], behind: [String: String] = [:], at: TimeInterval) -> GateDesk.Look {
            GateDesk.look(files: files, reading: GateReading(availableRAM: free * Self.gb, pressure: .normal, gpuBusy: 0), now: Self.t0 + at, paused: [], placed: placed, behind: behind) { _ in true }
        }
        let short = look(free: 1, at: 2)
        #expect(short.granted.isEmpty && short.stuck == ["aa", "bb"])
        let held = look(free: 24, placed: ["aa"], behind: ["aa": "film"], at: 3)
        #expect(held.granted == ["bb"] && held.stuck.isEmpty && held.state.waiting.map(\.wait) == [.behind(job: "film")])
        #expect(GateText.status(held.state, running: true, now: Self.t0).contains("the owner put it behind film in Steinra"))
        #expect(look(free: 24, placed: ["aa"], at: 100).granted == ["aa"], "its turn")
    }

    /// T290: a step asked inside a job that stands still waits with it, and the others leave what he put first the memory for ten minutes from his press, not from their own asking.
    @Test func hisOrderHoldsTheStepsAndCountsFromHisPress() throws {
        var step = request("step", client: 103, at: 1), big = request("big", client: 102, at: 0)
        step.inside = "suite"
        big.needRAM = 20 * Self.gb
        func look(free: UInt64, placed: [String], behind: [String: String] = [:], pressed: Date, at: TimeInterval) -> GateDesk.Look {
            GateDesk.look(files: files, reading: GateReading(availableRAM: free * Self.gb, pressure: .normal, gpuBusy: 0), now: Self.t0 + at, paused: [], placed: placed, behind: behind, pressed: pressed) { _ in true }
        }
        try files.ask(step)
        let held = look(free: 24, placed: ["suite"], behind: ["suite": "film"], pressed: Self.t0, at: 2)
        #expect(held.granted.isEmpty && held.state.waiting.map(\.wait) == [.behind(job: "film")])
        try files.ask(big)
        let late = Gate.nearLineHold + 100
        #expect(look(free: 12, placed: ["big"], pressed: Self.t0 + late - 5, at: late).granted.isEmpty, "pressed five seconds ago")
        #expect(look(free: 12, placed: ["big"], pressed: Self.t0, at: late).granted == ["step"])
    }

    /// A press on a job of his order that is not at the gate had the first project's waiting job hold the others for ten minutes more.
    @Test func aPressOnAJobElsewhereDoesNotHoldTheLineAnew() throws {
        var mine = request("mine", client: 101, at: 0)
        (mine.folder, mine.needRAM) = ("/work/game", 20 * Self.gb)
        try files.ask(mine)
        try files.ask(request("other", client: 102, at: 1))
        let late = Gate.nearLineHold + 100
        func look(first at: TimeInterval) -> [String] {
            GateDesk.look(files: files, reading: GateReading(availableRAM: 12 * Self.gb, pressure: .normal, gpuBusy: 0), now: Self.t0 + late, paused: [],
                          first: FirstProject(folder: "/work/game", now: Self.t0 + at), pressed: Self.t0 + late - 5) { _ in true }.granted
        }
        #expect(look(first: late - 60).isEmpty, "put first a minute ago, it holds them")
        #expect(look(first: 0) == ["other"], "its ten minutes are over")
    }

    /// T221: an agent of the first project that asks from its scratch folder waited behind the others.
    @Test func aJobAskedFromATemporaryFolderIsItsSessions() throws {
        try files.ask(request("other", client: 101, at: 0))
        try files.ask(request("mine", client: 102, at: 1))
        let look = GateDesk.look(files: files, reading: GateReading(availableRAM: 24 * Self.gb, pressure: .normal, gpuBusy: 0), now: Self.t0 + 2, paused: [],
                                 first: FirstProject(folder: "/work/game", now: Self.t0), place: { $0.id == "mine" ? "/work/game" : $0.folder }) { _ in true }
        #expect(look.granted == ["mine"] && look.firstHasWork)
        #expect(look.state.waiting.map(\.folder) == ["/tmp"] && look.state.waiting.map(\.client) == [101], "what the state says of a job stays what was asked")
    }

    /// T208: an agent whose job waits for heat is told who uses the processor; nothing is read for a job that waits for memory.
    @Test func aWaitForHeatNamesWhoUsesTheProcessor() throws {
        try files.ask(request("aa", client: 101, at: 0))
        func look(_ celsius: Double, free: UInt64 = 24) -> GateState {
            GateDesk.look(files: files, reading: GateReading(availableRAM: free * Self.gb, pressure: .normal, gpuBusy: 0, hottestSoC: celsius), now: Self.t0 + 1, paused: [],
                          heatMakers: { [HeatMaker(name: "xctest", count: 8, percent: 744, folder: "/work/Cairn")] }) { _ in true }.state
        }
        let hot = look(101), said = "processor used most by"
        #expect(hot.heatMakers?.first?.name == "xctest" && files.state()?.heatMakers == hot.heatMakers)
        #expect(GateText.status(hot, running: true, now: Self.t0).contains("\n\(said): xctest ×8 744 % (from /work/Cairn)\n"))
        let waits = GateText.describe(try #require(hot.waiting.first).wait, in: hot)
        #expect(waits.hasSuffix("starts once it is under 99 °C; \(said) xctest ×8 744 % (from /work/Cairn)"), "\(waits)")
        #expect(GateText.describe(.memory(need: 1, available: 1, startsAt: 2), in: hot) == GateText.describe(.memory(need: 1, available: 1, startsAt: 2)))
        let short = look(60, free: 0)
        #expect(short.waiting.count == 1 && short.heatMakers == nil && !GateText.status(short, running: true, now: Self.t0).contains(said))
    }

    /// T207: a job nobody is left to write the end of read as "starting" for two minutes; what is known of it is said at once.
    @Test func aJobWhoseClientIsGoneLeavesARecordWhenItEnds() throws {
        for id in ["ran", "waits"] {
            try files.ask(request(id, client: id == "ran" ? 101 : 102, at: 0))
            try log(id, madeAt: Date())
        }
        var ran = try #require(files.request("ran"))
        ran.child = JobKey(pid: 103, started: Self.t0)
        try files.ask(ran)
        try files.write(grant: GateGrant(id: "ran", grantedAt: Self.t0))
        let look = GateDesk.look(files: files, reading: reading, now: Date(), paused: []) { $0.pid == 103 }
        #expect(look.running.map(\.request.id) == ["ran"] && look.dropped == ["waits"], "its client is gone, the job runs")
        #expect(files.stage("waits", now: Date()) == .ended(try #require(files.done("waits"))) && files.done("waits")?.waitEnd == .stoppedWhileWaiting)
        _ = GateDesk.look(files: files, reading: reading, now: Date(), paused: []) { _ in false }
        #expect(files.stage("ran", now: Date()) == .endedWithoutRecord && files.done("ran")?.exitCode == nil && files.done("ran") != nil)
        // A record its client did write is not written over.
        try files.ask(request("wrote", client: 104, at: 0))
        try files.finish(.init(id: "wrote", exitCode: 3, endedAt: Self.t0))
        files.dropOrphan(try #require(files.request("wrote")), now: Date())
        #expect(files.done("wrote")?.exitCode == 3 && files.request("wrote") == nil)
    }

    /// T207: after a restart of the computer, with Steinra not open yet, job_status told of a dead pid that "the job goes on".
    @Test func aJobThatIsGoneIsNotToldAsRunningWhileSteinraIsClosed() throws {
        var r = request("aa", client: 101, at: 0)
        r.child = JobKey(pid: 103, started: Self.t0)
        try files.ask(r)
        #expect(files.stage("aa", now: Self.t0 + 60) { $0.pid == 103 } == .runningUnseen(pid: 103))
        #expect(files.stage("aa", now: Self.t0 + 60) { _ in false } == .endedWithoutRecord)
        try files.ask(request("bb", client: 102, at: 0))
        #expect(files.stage("bb", now: Self.t0 + 60) { $0.pid == 102 } == .steinraNotAnswering)
        #expect(files.stage("bb", now: Self.t0 + 60) { _ in false } == .endedWithoutRecord)
    }

    /// T207: a run killed before it could read the stop left for it: nothing else ever removed that file.
    @Test func aStopNobodyReadGoesAfterAWeek() throws {
        for id in ["old", "new"] {
            try files.ask(request(id, client: 101, at: 0))
            try files.askToStop(id)
        }
        try FileManager.default.setAttributes([.modificationDate: Self.t0], ofItemAtPath: files.stopsDir.appendingPathComponent("old.json").path)
        try FileManager.default.setAttributes([.modificationDate: Self.t0 + 10], ofItemAtPath: files.stopsDir.appendingPathComponent("new.json").path)
        files.pruneDone(now: Self.t0 + GateFiles.keepDone + 5)
        #expect(!files.stopAsked("old") && files.stopAsked("new"))
    }

    @Test func endLeavesTheDoneRecordAndRemovesTheRequest() throws {
        try files.ask(request("aa", client: 101, at: 0))
        try log("aa", madeAt: Self.t0)
        #expect(files.stage("aa", now: Self.t0 + 1) == .steinraNotAnswering, "a request and no state")
        files.end(.init(id: "aa", exitCode: 127, endedAt: Self.t0 + 2))
        #expect(files.request("aa") == nil)
        #expect(files.stage("aa", now: Self.t0 + 3) == .ended(.init(id: "aa", exitCode: 127, endedAt: Self.t0 + 2)))
    }

    @Test func aRequestReadsAsWaitingOrRunningFromSteinrasState() throws {
        try files.ask(request("aa", client: 101, at: 0))
        try files.ask(request("bb", client: 102, at: 1))
        let look = GateDesk.look(files: files, reading: reading, now: Self.t0 + 2, paused: []) { _ in true }
        guard case .running(let j) = files.stage("aa", now: Self.t0 + 3) else { Issue.record("aa runs"); return }
        #expect(j.id == "aa")
        #expect(files.stage("bb", now: Self.t0 + 3) == .waiting(try #require(look.state.waiting.first)))
        #expect(files.stage("bb", now: Self.t0 + 2 + GateState.staleAfter) == .steinraNotAnswering)
        // T205: Steinra closed over a running job: "waiting" made its agent start the render again.
        #expect(files.stage("aa", now: Self.t0 + 2 + GateState.staleAfter) == .runningUnseen(pid: files.request("aa")?.child?.pid))
        // Its request there but unread, and a log of long ago: it did not end without a record.
        try Data("{".utf8).write(to: files.requestsDir.appendingPathComponent("bb.json"))
        #expect(files.stage("bb", now: Self.t0 + 3) == .asked(name: "bb"))
    }

    @Test func aLogWithoutADoneRecordIsPrunedAfterAWeekToo() throws {
        // T39: a killed MCP job leaves its log and no done record; pruning followed done records only.
        let now = Date()
        try log("lost", madeAt: now - GateFiles.keepDone - 60)
        try log("young", madeAt: now - 60)
        try log("asked", madeAt: now - GateFiles.keepDone - 60)
        try files.ask(request("asked", client: 101, at: 0))  // a job still waiting a week keeps its log
        files.pruneDone(now: now)
        let left = try FileManager.default.contentsOfDirectory(atPath: files.logsDir.path).sorted()
        #expect(left == ["asked.log", "young.log"])
    }

    /// T196: a request is a file any program can write; only a child its client started is the conductor's to pause.
    @Test func onlyAChildItsClientStartedIsTheConductorsToPause() {
        func running(_ id: String, client: Int32, child: Int32?) -> Gate.Running {
            let born = Date(timeIntervalSince1970: 1)
            return Gate.Running(request: GateRequest(id: id, name: id, folder: "/", command: ["x"], needRAM: nil, gpu: false,
                                                     client: JobKey(pid: client, started: born), askedAt: born,
                                                     child: child.map { JobKey(pid: $0, started: born) }, via: "cli"), grantedAt: born)
        }
        let parents: [Int32: Int32] = [101: 100, 300: 1]
        let jobs = [running("own", client: 100, child: 101), running("finder", client: 200, child: 300), running("none", client: 400, child: nil),
                    running("gone", client: 500, child: 501)]
        #expect(GateDesk.children(jobs) { parents[$0] }.map(\.pid) == [101])
    }

    /// T196: a request held at one look was left out of what is asked, and the owner's Cancel on it was forgotten.
    @Test func aRequestHeldAtALookIsStillAsked() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gate-held-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = GateFiles(root: root)
        try FileManager.default.createDirectory(at: files.requestsDir, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: files.requestsDir.appendingPathComponent("bb.json"))
        let look = GateDesk.look(files: files, reading: GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0), now: Date(), paused: []) { _ in true }
        #expect(look.asked == ["bb"])
        var cancels = GateCancels()
        _ = cancels.ask(.init(id: "bb", name: "job"))
        cancels.lookApplied(asked: look.asked)
        #expect(cancels.ids == ["bb"])
    }
}
