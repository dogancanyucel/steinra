import Foundation
import Testing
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

    let files = GateFiles(root: FileManager.default.temporaryDirectory.appendingPathComponent("gate-\(UUID().uuidString)"))
    let reading = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 4)

    func request(_ id: String, client: Int32, at offset: TimeInterval, gpu: Bool = false) -> GateRequest {
        GateRequest(id: id, name: "job-\(id)", folder: "/tmp", command: ["sleep", "1"], needRAM: 2 * Self.gb, gpu: gpu,
                    client: JobKey(pid: client, started: Self.t0), askedAt: Self.t0 + offset, via: "cli")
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
                                                    startsAt: 2 * Self.gb + Gate.margin, folder: "/tmp")])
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
        guard case .memory(_, _, let startsAt?) = row.wait else { Issue.record("bb waits for memory: \(String(describing: row.wait))"); return }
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
    /// that is handed the approach after `Gate.nearLineHold`.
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
        #expect(look.nearLine == Gate.NearLine(first: "head", since: Self.t0 + 60))
        #expect(look.state.waiting.first { $0.id == "small" }?.wait == .nearLine(first: "job-head", gap: gap * Self.gb))
        look = GateDesk.look(files: files, reading: nearReading, now: Self.t0 + 60 + Gate.nearLineHold, paused: [],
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
        let other = GateFiles(root: FileManager.default.temporaryDirectory.appendingPathComponent("gate-\(UUID().uuidString)"))
        try other.publish(GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: []))
        #expect(other.state() != nil)
    }

    /// My jobs' Cancel builds on the newest state on disk; after a quit that one carries the closing mark, which must
    /// not be written again by the running Steinra — the other waits would read it as the owner's Quit and end.
    @Test func aCancelBuildingOnAClosedStateWritesItAsRunning() throws {
        let closedOnDisk = GateFiles(root: FileManager.default.temporaryDirectory.appendingPathComponent("gate-\(UUID().uuidString)"))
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
}
