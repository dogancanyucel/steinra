import Foundation
import Testing
import TestSupport
@testable import PulseCore
@testable import PulseGateKit

/// The `steinra` command's platform-free half (T51 part 4: shared by the Mac and Windows): its flags, the asks refused
/// before anything is queued, the wait for the grant, the MCP server's checks, and Windows' command-line rules.
@Suite struct GateClientTests {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let folder = TestFolder("gate")
    var files: GateFiles { GateFiles(root: folder.url) }

    // MARK: - Flags

    @Test func flagsReadAndStartTheSameRunAgainDetached() throws {
        let o = try #require(RunOptions(["--name", "shot-12", "--ram", "6", "--gpu", "--", "blender", "-b", "x.blend"]))
        #expect(o.name == "shot-12")
        #expect(o.ramGB == 6)
        #expect(o.gpu)
        #expect(o.command == ["blender", "-b", "x.blend"])
        #expect(o.via == "cli")
        let again = try #require(RunOptions(o.detachedArguments(id: "abc-1", at: Self.t0).dropFirst().map { $0 }))
        #expect(again.id == "abc-1")
        #expect(again.name == "shot-12")
        #expect(again.ramGB == 6)
        #expect(again.gpu)
        #expect(again.command == o.command)
        #expect(again.at == GateClock.stamp(Self.t0))
        #expect(RunOptions(["--ram", "x", "--", "a"]) == nil, "a memory ask that is not a number is a usage mistake")
        #expect(RunOptions(["--name", "a"]) == nil, "no command")
        #expect(RunOptions(["--id", "../x", "--", "a"]) == nil, "an id that could leave the folder")
    }

    @Test func aJobWithoutANameIsNamedAfterItsProgramOnEitherSlash() {
        #expect(RunOptions(["--", "C:\\Tools\\blender.exe"])?.jobName == "blender.exe")
        #expect(RunOptions(["--", "/usr/bin/python3", "a.py"])?.jobName == "python3")
    }

    /// T143 (2026-12-18): noodlewhy's `steinra run --ram 6 -- heavy-run.sh run --name nw-a3_lumi-export ...` read
    /// "heavy-run.sh" in My jobs' Heavy job tile and its row.
    @Test func aWrappedHeavyRunIsNamedByItsOwnNameUnlessTheAgentGaveOne() {
        let run = ["/Users/x/.claude/hooks/heavy-run.sh", "run", "--name", "nw-a3_lumi-export", "--need-default", "6", "--",
                   "/Applications/Blender.app/Contents/MacOS/Blender", "-b", "--name", "not-this"]
        #expect(RunOptions(["--ram", "6", "--"] + run)?.jobName == "nw-a3_lumi-export")
        #expect(RunOptions(["--name", "agents", "--"] + run)?.jobName == "agents", "the agent's own --name wins")
        #expect(RunOptions(["--name", "a\nrunning: 0", "--", "sleep"])?.jobName == "a running: 0", "one line (T150)")
        #expect(RunOptions(["--", "heavy-run.sh", "run", "--need", "4", "--", "c"])?.jobName == "heavy-run.sh", "no --name: the program")
    }

    @Test func anAskThatCanNeverFitOrATimeThatIsNotOneIsRefusedWithAUsageCode() throws {
        var said: [String] = []
        let big = try #require(RunOptions(["--ram", "40", "--", "a"]))
        #expect(GateClient.check(big, physical: 16 << 30, now: Self.t0) { said.append($0) } == .failure(GateExit(64)))
        #expect(said.last?.contains("this \(GateText.machine)'s 16.0 GB") == true)
        let late = try #require(RunOptions(["--at", "25:00", "--", "a"]))
        #expect(GateClient.check(late, physical: 16 << 30, now: Self.t0) { said.append($0) } == .failure(GateExit(64)))
        let fine = try #require(RunOptions(["--ram", "4", "--", "a"]))
        #expect(GateClient.check(fine, physical: 16 << 30, now: Self.t0) { _ in } == .success(nil))
    }

    /// T113: `steinra run --at` and MCP's run_job judge the time, answer "set" / "queued", then hand the run on with its
    /// id and the absolute time. "15:00" asked at 14:59:59.6 is 0.4 s ahead; the handed-on run started after it and
    /// refused it as past (exit 64), so a job the agent was told is set never ran. Its starter already judged it.
    @Test func aHandedOnRunWhoseTimeJustPassedStartsInsteadOfBeingRefused() throws {
        let stamp = GateClock.stamp(Self.t0 - 1)
        let handedOn = try #require(RunOptions(["--via", "mcp", "--id", "abc-1", "--at", stamp, "--", "a"]))
        #expect(GateClient.check(handedOn, physical: 16 << 30, now: Self.t0) { _ in } == .success(Self.t0 - 1))
        let asked = try #require(RunOptions(["--at", stamp, "--", "a"]))
        #expect(GateClient.check(asked, physical: 16 << 30, now: Self.t0) { _ in } == .failure(GateExit(64)),
                "an agent's own past time is still refused")
    }

    // MARK: - The wait for the grant

    /// A clock and a sleep the test owns: each sleep moves the clock, and `onSleep` plays Steinra between looks.
    final class FakeHost {
        var now = GateClientTests.t0
        var said: [String] = []
        var stop: Int32?
        var onSleep: (Date) -> Void = { _ in }
        var opened = 0
        func host(running: Bool = true) -> GateClientHost {
            GateClientHost(ensureRunning: { _ in self.opened += 1; return running }, stopped: { self.stop },
                           sleep: { self.now += $0; self.onSleep(self.now) }, say: { self.said.append($0) },
                           now: { self.now })
        }
    }

    func ask(_ id: String, at: Date, startAfter: Date? = nil) throws {
        try files.ask(GateRequest(id: id, name: "job-\(id)", folder: "C:\\work", command: ["a"], needRAM: 1 << 30, gpu: false,
                                  client: JobKey(pid: 7, started: Self.t0), askedAt: at, via: "cli", startAfter: startAfter))
    }

    /// T208: who uses the processor is known a look after the chip is hot: said then, not with the next minute's numbers.
    @Test func aWaitForHeatSaysWhoUsesTheProcessorAsSoonAsItIsKnown() throws {
        let fake = FakeHost()
        defer { fake.onSleep = { _ in } }
        try ask("aa", at: Self.t0)
        func state(_ at: Date, _ makers: [HeatMaker]?) -> GateState {
            GateState(time: at, availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0, waiting: [.init(id: "aa", name: "job-aa", place: 1, wait: .heat(celsius: 101))],
                      running: [], heatMakers: makers)
        }
        try files.write(state(Self.t0, nil))
        fake.onSleep = { at in
            if at > Self.t0 + 20 { fake.stop = 15 }
            try? self.files.write(state(at, at > Self.t0 + 5 ? [HeatMaker(name: "ffmpeg", count: 1, percent: 493)] : nil))
        }
        _ = GateClient.waitForGrant("aa", startAfter: nil, files: files, host: fake.host())
        let heat = fake.said.filter { $0.contains("°C") }
        #expect(heat.count == 2 && !heat[0].contains("ffmpeg") && heat[1].hasSuffix("; processor used most by ffmpeg 493 %"), "\(fake.said)")
    }

    @Test func theWaitEndsWhenSteinraGrantsAndSaysEachNewReasonOnce() throws {
        let fake = FakeHost()
        try ask("aa", at: Self.t0)
        let full = GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0)
        let room = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0)
        fake.onSleep = { now in
            _ = GateDesk.look(files: self.files, reading: now < Self.t0 + 10 ? full : room, now: now, paused: []) { _ in true }
        }
        _ = GateDesk.look(files: files, reading: full, now: Self.t0, paused: []) { _ in true }
        #expect(GateClient.waitForGrant("aa", startAfter: nil, files: files, host: fake.host()) == nil)
        #expect(files.grant("aa") != nil)
        #expect(fake.said.filter { $0.contains("short of its start") }.count == 1, "one line for one reason, not one a look")
        #expect(fake.said.last == "starting")
    }

    @Test func aStopWhileWaitingTellsTheAgentTheOwnerCancelledWhenTheStateSaysSo() throws {
        let fake = FakeHost()
        try ask("aa", at: Self.t0)
        let full = GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0)
        let state = GateDesk.look(files: files, reading: full, now: Self.t0, paused: [], cancelled: ["aa"]) { _ in true }.state
        #expect(state.wasCancelled("aa"))
        fake.stop = 15
        #expect(GateClient.waitForGrant("aa", startAfter: nil, files: files, host: fake.host()) == .cancelledByOwner)
        #expect(fake.said.last == GateWaitEnd.cancelledByOwner.note)
    }

    @Test func steinraThatNeverComesBackIsOpenedThreeTimesThenTheWaitEndsButATimedJobBeforeItsTimeKeepsWaiting() throws {
        let fake = FakeHost()
        try ask("aa", at: Self.t0)
        // No state at all, and opening it never brings a look: Steinra is gone.
        #expect(GateClient.waitForGrant("aa", startAfter: nil, files: files, host: fake.host()) == .steinraGone)
        #expect(fake.opened == Gate.maxReopens, "opened a few times, not on every look")
        #expect(fake.now.timeIntervalSince(Self.t0) > GateClient.giveUpAfter)
        // A timed job an hour away waits without Steinra and opens it only at its time.
        let timed = FakeHost()
        timed.onSleep = { now in
            #expect(timed.opened == 0 || now > Self.t0 + 3600, "not opened before its time")
            if now > Self.t0 + 3610 { timed.stop = 2 }
        }
        let end = GateClient.waitForGrant("aa", startAfter: Self.t0 + 3600, files: files, host: timed.host(running: false))
        #expect(end == .stoppedWhileWaiting)
        #expect(timed.opened == 1, "cannot be opened: tried again every ten seconds")
    }

    /// T196: a wait counts from times it keeps itself; the clock set back meanwhile put them later than now, and a wait whose
    /// Steinra was gone lasted until the clock was back where it had been, a waiting job's line stood still as long.
    @Test func aClockSetBackHoldsNeitherTheGivingUpNorTheMinutesLine() throws {
        let gone = FakeHost(), waiting = FakeHost()
        // Each closure holds its own host: let go, or the suite's folder outlives the test.
        defer { gone.onSleep = { _ in }; waiting.onSleep = { _ in } }
        try ask("aa", at: Self.t0)
        var isBack = false
        gone.onSleep = { now in
            if !isBack, now > Self.t0 + 10 { isBack = true; gone.now -= 7200 }
        }
        #expect(GateClient.waitForGrant("aa", startAfter: nil, files: files, host: gone.host()) == .steinraGone)
        #expect(gone.now < Self.t0 - 7200 + 10 + GateClient.giveUpAfter + 10, "\(gone.now.timeIntervalSince(Self.t0)) s")

        let full = GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0)
        _ = GateDesk.look(files: files, reading: full, now: Self.t0, paused: []) { _ in true }
        var back: Date?
        waiting.onSleep = { now in
            if back == nil, now >= Self.t0 + 5 { waiting.now -= 3600; back = waiting.now }
            _ = GateDesk.look(files: self.files, reading: full, now: waiting.now, paused: []) { _ in true }
            if let back, waiting.now > back + 70 { waiting.stop = 15 }
        }
        _ = GateClient.waitForGrant("aa", startAfter: nil, files: files, host: waiting.host())
        #expect(waiting.said.filter { $0.contains("short of its start") }.count == 3, "at first, once the clock changed, and a minute after: \(waiting.said)")
    }

    /// T90: Steinra crashes while a job waits for room; the job opens it again, the new Steinra grants it.
    @Test func aJobWaitingWhenSteinraCrashesOpensItAgainAndStarts() throws {
        let fake = FakeHost()
        try ask("aa", at: Self.t0)
        let full = GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0)
        let room = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0)
        _ = GateDesk.look(files: files, reading: full, now: Self.t0, paused: []) { _ in true }
        // The crashed Steinra wrote nothing more; the one the job opens looks at once and has room.
        let host = GateClientHost(ensureRunning: { files in
            fake.opened += 1
            _ = GateDesk.look(files: files, reading: room, now: fake.now, paused: []) { _ in true }
            return true
        }, stopped: { nil }, sleep: { fake.now += $0 }, say: { fake.said.append($0) }, now: { fake.now })
        #expect(GateClient.waitForGrant("aa", startAfter: nil, files: files, host: host) == nil)
        #expect(fake.opened == 1)
        #expect(fake.now.timeIntervalSince(Self.t0) >= GateState.staleAfter, "opened once the crashed state went stale")
    }

    /// T302: a stop that came while the client waited for Steinra to open was heard after the 30 s, by a job inside another after a minute and more.
    @Test func aStopEndsTheWaitForSteinraToOpen() throws {
        let fake = FakeHost()
        try ask("aa", at: Self.t0)
        try files.write(GateState(time: Self.t0 - 100, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: []))
        let host = GateClientHost(ensureRunning: { _ in fake.opened += 1; fake.stop = SIGTERM; return false }, stopped: { fake.stop },
                                  sleep: { fake.now += $0 }, say: { fake.said.append($0) }, now: { fake.now })
        #expect(GateClient.waitForGrant("aa", startAfter: nil, files: files, host: host) != nil)
        #expect(fake.opened == 1 && fake.now.timeIntervalSince(Self.t0) <= GateClient.nextLook, "at once: \(fake.now.timeIntervalSince(Self.t0)) s")
        #expect(!fake.said.contains { $0.contains("could not be opened") }, "it was stopped, not refused: \(fake.said)")
    }

    /// T343: asked while a look hangs, a job is queued and keeps its place; nobody opens Steinra a second time, and its agent hears why.
    @Test func aJobIsNotRefusedWhileSteinraRunsAndIsSlow() throws {
        let app = JobKey(pid: 61460, started: Self.t0), fake = FakeHost()
        defer { fake.onSleep = { _ in } }
        try files.publish(GateState(time: Self.t0 - 40, availableRAM: 1, pressure: .normal, gpuBusy: 1, waiting: [], running: []))
        #expect(!GateClient.reachable(files, now: Self.t0, isAlive: { $0 == app }) { _ in false }, "nobody knows who wrote it: as before")
        var state = GateState(time: Self.t0 - 40, availableRAM: 1, pressure: .normal, gpuBusy: 1, waiting: [], running: [])
        state.app = app
        try files.publish(state)
        #expect(GateClient.reachable(files, now: Self.t0, isAlive: { $0 == app }) { _ in false } && !GateClient.reachable(files, now: Self.t0, isAlive: { _ in false }) { _ in false })
        try ask("aa", at: Self.t0)
        fake.onSleep = { now in if now >= Self.t0 + 90 { try? self.files.write(grant: GateGrant(id: "aa", grantedAt: now)) } }
        var host = fake.host(running: false)
        host.isAlive = { $0 == app }
        #expect(GateClient.waitForGrant("aa", startAfter: nil, files: files, host: host) == nil && fake.opened == 0)
        let slow = fake.said.dropLast()
        #expect(fake.said.last == "starting" && slow.count == 2 && slow.allSatisfy { $0.hasPrefix("Steinra runs but has given no sign for ") && $0.hasSuffix("keep waiting, do not start it a second time") }, "\(fake.said)")
    }

    /// The Mac's halves: both ask macOS whether that Steinra runs, it signs what it writes, and names the step a look hangs at.
    @Test func theMacAsksWhetherItRuns() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) throws -> String { try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8) }
        let run = try source("Sources/PulseGate/GateRun.swift"), keeper = try source("Sources/Pulse/GateKeeper.swift")
        #expect(run.contains("now: Date(), isAlive: ProcessProbe.mayRun,") && run.contains("say: Steinra.say, isAlive: ProcessProbe.mayRun)"))
        #expect(try source("Sources/PulseGateKit/GateMCP.swift").contains("isAlive: host.alive ?? { _ in false },"))
        #expect(keeper.contains("outside: { outside }, app: Self.app,") && keeper.contains("if !toldSlow, !lookBegan.isWithin(Self.slowLook, of: Date()) {"))
        // Windows' halves (T359). Which step hangs is not told there: the look stands on the thread that would have to say it.
        #expect(try source("Sources/PulseWin/GateKeeper.swift").contains("jobControl.outside() : [] }, app: gateApp,\n") && source("Sources/PulseGateWin/GateWin.swift").contains("now: Date(), isAlive: WorkProbe.alive,"))
    }

    /// The Mac's own wait asks between its looks whether a stop came; the client hands it the question.
    @Test func theMacsWaitForSteinraAsksForAStop() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let run = try String(contentsOf: repo.appendingPathComponent("Sources/PulseGate/GateRun.swift"), encoding: .utf8)
        #expect(run.contains("            if fresh(files) != nil { return true }\n            if stopped() { return false }\n            usleep(500_000)\n"))
        #expect(run.contains("GateClientHost(ensureRunning: { Steinra.ensureRunning($0, stopped: { stopped() != nil }) }, stopped: stopped,"))
    }

    /// The owner's Quit, after Steinra asked, ends the wait at once with its own note; nothing is opened.
    @Test func theOwnersQuitEndsTheWaitAtOnceWithoutOpeningSteinra() throws {
        let fake = FakeHost()
        try ask("aa", at: Self.t0)
        // `write`, not `publish`: only `markClosed` publishes a closed state (T90-Mac), and it would hold this folder.
        try files.write(GateState(time: Self.t0, availableRAM: nil, pressure: .normal, gpuBusy: nil,
                                  waiting: [], running: [], closedBy: .owner))
        #expect(GateClient.waitForGrant("aa", startAfter: nil, files: files, host: fake.host()) == .steinraQuit)
        #expect(fake.opened == 0)
        #expect(fake.now == Self.t0, "at once, not after the stale time")
        #expect(fake.said.last == GateWaitEnd.steinraQuit.note)
    }

    // MARK: - The MCP server's checks

    func mcp(detached: @escaping ([String]) -> Void = { _ in }, stopReached: Bool = true,
             alive: ((JobKey) -> Bool)? = nil, end: ((JobKey) -> Bool)? = nil, opened: @escaping () -> Void = {}) -> GateMCP {
        GateMCP(files: files, host: GateMCPHost(
            ensureRunning: { _ in opened(); return true }, me: "steinra", shell: { ["sh", "-c", $0] }, isFolder: { $0 == "/work" },
            detach: { argv, _, _, files in detached(argv); return .success(files.logsDir.appendingPathComponent("x.log")) },
            stop: { _ in stopReached }, alive: alive, stopEarly: { (try? self.files.askToStop($0)) != nil }, end: end, physical: 16 << 30))
    }

    @Test func runJobRefusesTrueFalseAndOtherNonNumbersAsTheMemoryAsk() {
        let server = mcp()
        for bad: Any in [true, false, "4", [4]] {
            let (text, isError) = server.call("run_job", ["name": "a", "command": "x", "folder": "/work", "ram_gb": bad])
            #expect(isError, "\(bad)")
            #expect(text == "ram_gb must be a number of GB", "\(bad)")
        }
        #expect(GateMCP.number(6) == 6)
        #expect(GateMCP.number(2.5) == 2.5)
        #expect(GateMCP.number(true) == nil)
    }

    /// T205: "gpu": "true" started a render as no GPU job, beside another one.
    @Test func runJobTakesOnlyTrueOrFalseForTheGPU() throws {
        for bad: Any in ["true", 1, "no", [true]] {
            #expect(mcp().call("run_job", ["name": "a", "command": "x", "folder": "/work", "gpu": bad]) == ("gpu must be true or false", true), "\(bad)")
        }
        // As it comes over the wire, from JSON.
        for (text, asks) in [("true", true), ("false", false), ("null", false)] {
            var started: [String] = []
            let json = #"{"name":"a","command":"x","folder":"/work","gpu":"# + text + "}"
            let args = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            #expect(!mcp(detached: { started = $0 }).call("run_job", args).1)
            #expect(started.contains("--gpu") == asks, "\(text)")
        }
        let ram = try #require(try JSONSerialization.jsonObject(with: Data(#"{"name":"a","command":"x","folder":"/work","ram_gb":true}"#.utf8)) as? [String: Any])
        #expect(mcp().call("run_job", ram) == ("ram_gb must be a number of GB", true))
        let six = try #require(try JSONSerialization.jsonObject(with: Data(#"{"name":"a","command":"x","folder":"/work","ram_gb":6,"at":null}"#.utf8)) as? [String: Any])
        #expect(!mcp().call("run_job", six).1)
    }

    /// T205: a cancel right after run_job, before its `steinra run` has asked: "unknown id" was said, and the job ran.
    @Test func cancelJobReachesARunThatHasNotAskedYet() throws {
        try FileManager.default.createDirectory(at: files.logsDir, withIntermediateDirectories: true)
        try Data().write(to: files.logsDir.appendingPathComponent("ee.log"))
        #expect(mcp().call("cancel_job", ["id": "ee"]) == ("asked to stop", false))
        #expect(files.stopAsked("ee"))
        #expect(mcp().call("cancel_job", ["id": "ff"]) == ("unknown id", true) && !files.stopAsked("ff"))
    }

    /// T205: a job whose `steinra run` was killed runs on; its cancel said "it left the line" and left the render running.
    @Test func cancelJobEndsAJobWhoseClientWasKilled() throws {
        func killed(_ id: String) throws {
            try files.ask(GateRequest(id: id, name: "job", folder: "C:\\work", command: ["a"], needRAM: nil, gpu: true, client: JobKey(pid: 7, started: Self.t0),
                                      askedAt: Self.t0, child: JobKey(pid: 8, started: Self.t0), via: "mcp"))
        }
        try killed("aa")
        var ended: [Int32] = []
        #expect(mcp(stopReached: false, alive: { $0.pid == 8 }, end: { _ in false }).call("cancel_job", ["id": "aa"]).1, "not all of it ended")
        #expect(files.request("aa") != nil)
        let (text, isError) = mcp(stopReached: false, alive: { $0.pid == 8 }, end: { ended.append($0.pid); return true }).call("cancel_job", ["id": "aa"])
        #expect(!isError && text.contains("pid 8") && ended == [8] && files.request("aa") == nil, "\(text)")
        // T207: its end is known, so job_status says it at once and a second cancel leaves no stop for nobody to read.
        #expect(files.done("aa")?.exitCode == 143 && files.done("aa")?.stopped == true && mcp().call("cancel_job", ["id": "aa"]) == ("already ended", true) && !files.stopAsked("aa"))
        // T207: its shell went and a step of it still saves: the answer named the dead shell.
        try killed("bb")
        #expect(mcp(alive: { _ in false }).call("job_status", ["id": "bb"]).0.hasPrefix("ended without a record"), "Steinra is closed and nothing of it runs")
        let still = mcp(stopReached: false, alive: { $0.pid == 8 }, end: { _ in
            var r = self.files.request("bb")!
            r.child = JobKey(pid: 9, started: Self.t0)
            try? self.files.ask(r)
            return false
        }).call("cancel_job", ["id": "bb"])
        #expect(still.1 && still.0.contains("pid 9 has not ended") && files.request("bb") != nil, "\(still.0)")
    }

    /// T205: the request left the folder while Steinra goes on looking: no grant can come, and the client said "asked" for ever.
    @Test func aWaitWhoseRequestIsGoneEnds() throws {
        let fake = FakeHost()
        defer { fake.onSleep = { _ in } }
        try ask("aa", at: Self.t0)
        fake.onSleep = { now in _ = GateDesk.look(files: self.files, reading: GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0), now: now, paused: []) { _ in now < Self.t0 + 5 } }
        fake.onSleep(Self.t0)
        #expect(GateClient.waitForGrant("aa", startAfter: nil, files: files, host: fake.host()) == .dropped)
        #expect(fake.now < Self.t0 + 15 && fake.said.last == GateWaitEnd.dropped.note)
    }

    /// T205: Steinra cannot be opened for a while (its new version is being written): that is no opening used up, and the job gets its grant.
    /// Three of them went by in a millisecond, and the wait ended a minute later.
    @Test func aSteinraThatCannotBeOpenedYetIsTriedOn() throws {
        let fake = FakeHost()
        defer { fake.onSleep = { _ in } }
        try ask("aa", at: Self.t0)
        var isBack = false
        let host = GateClientHost(ensureRunning: { files in
            fake.opened += 1
            guard fake.now > Self.t0 + 240 else { return false }
            isBack = true
            _ = GateDesk.look(files: files, reading: GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0), now: fake.now, paused: []) { _ in true }
            return true
        }, stopped: { nil }, sleep: { fake.now += $0 }, say: { fake.said.append($0) }, now: { fake.now })
        #expect(GateClient.waitForGrant("aa", startAfter: nil, files: files, host: host) == nil && isBack)
        #expect(fake.said.filter { $0.contains("could not be opened") }.count == 1, "\(fake.said)")
        // One that never can be is given up, too.
        let never = FakeHost()
        files.removeGrant("aa")
        try FileManager.default.removeItem(at: files.stateURL)
        #expect(GateClient.waitForGrant("aa", startAfter: nil, files: files, host: never.host(running: false)) == .steinraGone)
        #expect(never.now > Self.t0 + 600 && never.now < Self.t0 + 700)
    }

    /// T205: the PC slept: the state is old when it wakes, and Steinra's next look is seconds away. No opening is spent on it.
    @Test func aWakeOpensNoSteinra() throws {
        let fake = FakeHost()
        defer { fake.onSleep = { _ in } }
        try ask("aa", at: Self.t0)
        let full = GateReading(availableRAM: 0, pressure: .normal, gpuBusy: 0), room = GateReading(availableRAM: 24 << 30, pressure: .normal, gpuBusy: 0)
        _ = GateDesk.look(files: files, reading: full, now: Self.t0, paused: []) { _ in true }
        fake.now += 8 * 3600
        fake.onSleep = { now in _ = GateDesk.look(files: self.files, reading: now < Self.t0 + 8 * 3600 + 20 ? full : room, now: now, paused: []) { _ in true } }
        #expect(GateClient.waitForGrant("aa", startAfter: nil, files: files, host: fake.host()) == nil)
        #expect(fake.opened == 0, "\(fake.said)")
    }

    @Test func runJobStartsTheShellInTheFolderAndAnswersAtOnce() {
        var started: [String] = []
        let server = mcp(detached: { started = $0 })
        let (text, isError) = server.call("run_job", ["name": "shot", "command": "make all", "folder": "/work", "ram_gb": 6, "gpu": true])
        #expect(!isError)
        #expect(text.hasPrefix("queued\nid: "))
        #expect(started.prefix(4) == ["steinra", "run", "--via", "mcp"])
        #expect(started.suffix(4) == ["--", "sh", "-c", "make all"])
        #expect(started.contains("--gpu"))
        #expect(started.contains("6.0"))
        #expect(server.call("run_job", ["name": "shot", "command": "x", "folder": "relative"]).1, "a folder that is not one")
    }

    /// T113: quit.ps1 before an install marks the state "back soon" (T90), and the waits already leave Steinra to the
    /// script for `Gate.backSoonGrace`; a job asked in that gap opened the old copy at once, which then held the files
    /// the install writes. It now queues without opening Steinra; its wait opens it after the grace (`whileStale`).
    @Test func aRunAskedWhileAScriptRestartsSteinraQueuesWithoutOpeningIt() throws {
        let now = Date()
        func closed(_ by: GateState.ClosedBy, ago: TimeInterval) throws {
            try files.write(GateState(time: now - ago, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [],
                                      running: [], closedBy: by))
        }
        var opened = 0
        let open: (GateFiles) -> Bool = { _ in opened += 1; return false }
        try closed(.backSoon, ago: 10)
        #expect(GateClient.reachable(files, now: now, ensureRunning: open))
        #expect(opened == 0)
        var mcpOpened = 0
        let (text, isError) = mcp(opened: { mcpOpened += 1 }).call("run_job", ["name": "a", "command": "x", "folder": "/work"])
        #expect(!isError && text.hasPrefix("queued"), "\(text)")
        #expect(mcpOpened == 0, "run_job left Steinra to the script")
        // Past the grace, after the owner's Quit, or with no state: opened as before.
        try closed(.backSoon, ago: Gate.backSoonGrace + 1)
        #expect(!GateClient.reachable(files, now: now, ensureRunning: open))
        try closed(.owner, ago: 10)
        #expect(!GateClient.reachable(files, now: now, ensureRunning: open))
        #expect(opened == 2)
    }

    /// T262: `steinra run` waits for a Steinra that is closed for an install, and `steinra status` said "not running" of it all the while.
    @Test func aSteinraClosedForAnInstallIsSaidToStartAgain() throws {
        var s = GateState(time: Self.t0, availableRAM: 8 << 30, pressure: .normal, gpuBusy: 12, waiting: [], running: [])
        func says(after: TimeInterval) -> String { String(GateText.statusReply(s, json: false, now: Self.t0 + after).text.prefix { $0 != "\n" }) }
        #expect(says(after: 3) == "Steinra: running" && says(after: 60) == "Steinra: not running (last look 60 s ago)")
        s.closedBy = .backSoon
        #expect(says(after: 29) == "Steinra: starting again (closed 29 s ago for an install or an update); `steinra run` waits for it")
        #expect(GateText.statusReply(s, json: false, now: Self.t0 + 29).code == 75, "nobody answers yet")
        #expect(says(after: Gate.backSoonGrace + 1) == "Steinra: not running (last look 121 s ago)", "nobody waits for it any more")
        s.closedBy = .owner
        #expect(says(after: 29) == "Steinra: not running (last look 29 s ago)")
        // A job that waits meanwhile is told the same by job_status.
        try ask("ab", at: Self.t0)
        for (by, said) in [(GateState.ClosedBy.backSoon, "waiting · Steinra is starting again"), (.owner, "waiting · Steinra is not answering")] {
            try files.write(GateState(time: Date() - 10, availableRAM: nil, pressure: .normal, gpuBusy: nil, waiting: [], running: [], closedBy: by))
            #expect(mcp().call("job_status", ["id": "ab"]).0 == said)
        }
    }

    @Test func cancelJobAnswersForAnUnknownAnEndedAndAWaitingJob() throws {
        #expect(mcp().call("cancel_job", ["id": "zz"]) == ("unknown id", true))
        try files.finish(.init(id: "dd", exitCode: 0, endedAt: Self.t0))
        #expect(mcp().call("cancel_job", ["id": "dd"]) == ("already ended", true))
        try ask("aa", at: Self.t0)
        #expect(mcp().call("cancel_job", ["id": "aa"]) == ("asked to stop", false))
        #expect(mcp(stopReached: false).call("cancel_job", ["id": "aa"]) == ("the job's process is already gone", true))
        #expect(mcp(stopReached: false, alive: { _ in true }).call("cancel_job", ["id": "aa"])
                == ("the job's process could not be asked to stop", true))
        #expect(files.request("aa") != nil, "a client still there keeps its place")
    }

    /// Laptop 2026-12-05: job 107's `steinra run` was killed while it waited and Steinra was closed with it; the
    /// request stayed first in line, `steinra status` kept showing it, and cancel_job refused it as already gone.
    @Test func cancelJobTakesAJobWhoseClientIsGoneOutOfTheLineAndTheState() throws {
        try ask("aa", at: Self.t0)
        try ask("bb", at: Self.t0)
        var state = GateState(time: Self.t0, availableRAM: 4 << 30, pressure: .normal, gpuBusy: 0,
                              waiting: [.init(id: "aa", name: "job-aa", place: 1, wait: nil),
                                        .init(id: "bb", name: "job-bb", place: 2, wait: nil)], running: [])
        state.closedBy = .owner
        try files.write(state)
        let answer = mcp(stopReached: false, alive: { $0.pid != 7 }).call("cancel_job", ["id": "aa"])
        #expect(answer == ("its process was already gone: it left the line", false))
        #expect(files.request("aa") == nil)
        let after = try #require(files.state())
        #expect(after.waiting.map(\.id) == ["bb"] && after.waiting.first?.place == 1)
        #expect(after.time == Self.t0 && after.closedBy == .owner, "Steinra's time and closing mark stay as they were")
        #expect(files.request("bb") != nil, "only the job asked about leaves")
    }

    /// T94 + T116: a hot machine's reason, for `steinra status` and the waiting agent: the Mac's chip, Windows' machine.
    @Test func aHotMachineSaysItsTemperatureAndItsLine() {
        #if os(Windows)
        #expect(GateText.describe(.heat(celsius: 99.4)) == "the machine is at 99 °C — starts once it is under 99 °C")
        #else
        #expect(GateText.describe(.heat(celsius: 99.4)) == "the chip is at 99 °C — starts once it is under 99 °C")
        #endif
    }

    /// T133: the waiting agent is told why a job that fits is held, and for how long at most.
    @Test func aJobHeldNearTheFirstsLineSaysForWhomAndHowLong() {
        #expect(GateText.describe(.nearLine(first: "nw-p2-export", gap: 3 << 30))
                == "fits, held so nw-p2-export can start first — it is 3.0 GB short; held at most 10 min")
        #expect(GateText.describe(.nearLine(first: "nw-p2-export", gap: 9 << 20)).contains(" — it is 0.1 GB short; "), "never 0.0 (T353)")
    }

    // MARK: - Windows' stop request

    @Test func aStopRequestIsOnlyForAnAskedJobAndLeavesWithItsEnd() throws {
        #expect(throws: (any Error).self) { try files.askToStop("aa") }
        try ask("aa", at: Self.t0)
        try files.askToStop("aa")
        #expect(files.stopAsked("aa"))
        #expect(!files.stopAsked("bb"))
        #expect(!files.stopAsked("../aa"))
        files.end(.init(id: "aa", exitCode: 143, endedAt: Self.t0))
        #expect(!files.stopAsked("aa"))
        try ask("bb", at: Self.t0)
        try files.askToStop("bb")
        files.dropOrphan(try #require(files.request("bb")), now: Self.t0)
        #expect(!files.stopAsked("bb"), "a client that died leaves no stop behind")
    }

    // MARK: - Windows' command line

    @Test func argumentsSurviveWindowsOneStringCommandLine() {
        #expect(WindowsCommandLine.join(["bash", "-lc", "echo hi"]) == #"bash -lc "echo hi""#)
        #expect(WindowsCommandLine.quote("") == #""""#)
        #expect(WindowsCommandLine.quote(#"say "hi""#) == #""say \"hi\"""#)
        #expect(WindowsCommandLine.quote(#"C:\Program Files\"#) == #""C:\Program Files\\""#, "a trailing backslash before the closing quote doubles")
        #expect(WindowsCommandLine.quote(#"C:\a\b"#) == #"C:\a\b"#, "backslashes alone stay as they are")
        #expect(WindowsCommandLine.quote(#"a\"b"#) == #""a\\\"b""#)
    }

    /// T205: cmd and the C runtime read code units. A lone line break passed (in Swift "\r\n" is one Character), and so did a sign before a
    /// combining mark.
    @Test func aBatchFilesArgumentsAreReadAsCmdReadsThem() {
        for bad in ["a\nb", "a\rb", "a\r\nb", "a&\u{301}b", "%\u{200D}x"] { #expect(WindowsCommandLine.batchRefusal(["x.cmd", bad]) == bad, "\(bad.debugDescription)") }
        #expect(WindowsCommandLine.batchRefusal(["x.cmd", "a b", "é"]) == nil)
        #expect(WindowsCommandLine.quote("a\"\u{301}b") == "\"a\\\"\u{301}b\"" && WindowsCommandLine.quote("a \u{301}b") == "\"a \u{301}b\"")
    }

    /// T202 (G4-5): which programs read their line by Git Bash's rules, and that line.
    @Test func gitBashsOwnProgramsAreToldApart() {
        let git = "C:\\Program Files\\Git"
        let exists = { (p: String) in p == git + "\\usr\\bin\\msys-2.0.dll" }
        for p in ["\\usr\\bin\\bash.exe", "\\usr\\bin\\make.exe", "\\bin\\bash.exe", "\\bin\\sh.exe"] {
            #expect(WindowsCommandLine.isMSYS(git + p, exists: exists), "\(p)")
        }
        #expect(WindowsCommandLine.isMSYS("C:/Program Files/Git/usr/bin/bash", exists: exists))
        for p in [git + "\\bin\\git.exe", git + "\\cmd\\git.exe", "C:\\Windows\\System32\\bash.exe", "bash", ""] {
            #expect(!WindowsCommandLine.isMSYS(p, exists: exists), "\(p)")
        }
        #expect(WindowsCommandLine.joinMSYS([git + "\\bin\\bash.exe", "-c", "a\\b \"c\"", "*"])
                == "\"C:\\Program Files\\Git\\bin\\bash.exe\" \"-c\" \"a\\\\b \\\"c\\\"\" \"*\"")
    }

    /// T223, F2-6: before a combining mark a quote or a backslash is one Character with it, went out as it was, and ended the argument.
    @Test func aQuoteBeforeACombiningMarkIsEscapedForGitBash() {
        #expect(WindowsCommandLine.joinMSYS(["C:\\Git\\bash.exe", "a\"\u{301} *", "b\\\u{301}"]) == "C:\\Git\\bash.exe \"a\\\"\u{301} *\" \"b\\\\\u{301}\"")
    }

    @Test func anEmptyArgumentKeepsItsPlaceInGitBash() {
        #expect(WindowsCommandLine.joinMSYS(["C:\\Git\\bash.exe", "", "a"]) == "C:\\Git\\bash.exe \"\" \"a\"")
    }

    /// T202 (G4-12): while Steinra runs, its own look publishes the state; one written from here could go over its closing.
    @Test func aRunningSteinrasStateIsLeftToIt() throws {
        try ask("aa", at: Self.t0)
        try files.write(GateState(time: Date(), availableRAM: 4 << 30, pressure: .normal, gpuBusy: 0,
                                  waiting: [.init(id: "aa", name: "job-aa", place: 1, wait: nil)], running: []))
        #expect(mcp(stopReached: false, alive: { $0.pid != 7 }).call("cancel_job", ["id": "aa"]).0.contains("left the line"))
        #expect(files.request("aa") == nil, "the request itself leaves at once")
        #expect(files.state()?.waiting.map(\.id) == ["aa"], "Steinra's own state was written over")
    }

    @Test func aGitBashFolderIsReadAsWindowsWritesIt() {
        #expect(WindowsCommandLine.nativeFolder("/c/Users/me/work") == #"C:\Users\me\work"#)
        #expect(WindowsCommandLine.nativeFolder("/d") == #"D:\"#)
        #expect(WindowsCommandLine.nativeFolder("C:/Users") == #"C:\Users"#)
        #expect(WindowsCommandLine.nativeFolder(#"\\nas\share"#) == #"\\nas\share"#)
        #expect(WindowsCommandLine.nativeFolder("/tmp") == nil)
        #expect(WindowsCommandLine.nativeFolder("work") == nil)
        #expect(WindowsCommandLine.nativeFolder("/cd/x") == nil, "a folder named cd is not a drive")
    }

    /// Owner 2026-12-13: two renders ran and steinra status did not say which agent asked them; each line names its
    /// folder, the home as ~, and a state written before the field shows none.
    @Test func eachJobLineNamesTheFolderItWasAskedFrom() {
        let home = NSHomeDirectory()
        let s = GateState(time: Self.t0, availableRAM: 8 << 30, pressure: .normal, gpuBusy: 12,
                          waiting: [.init(id: "a", name: "ue-render", place: 1, wait: .unread, folder: home + "/Desktop/Projects/noodlewhy")],
                          running: [.init(id: "b", name: "t248-final", pid: 47074, gpu: true, needRAM: 8 << 30,
                                          grantedAt: Self.t0, paused: false, folder: "/Volumes/Big/work"),
                                    .init(id: "c", name: "old", pid: 1, gpu: false, needRAM: 1 << 30, grantedAt: Self.t0, paused: false)])
        let text = GateText.status(s, running: true, now: Self.t0)
        #expect(text.contains("t248-final [GPU] · pid 47074 · needs 8.0 GB · from /Volumes/Big/work"))
        #expect(text.contains("#1 ue-render — Steinra has not read the \(GateText.machine) yet · from ~/Desktop/Projects/noodlewhy"))
        #expect(text.contains("  old · pid 1 · needs 1.0 GB\n"), "no folder, no from")
        let json = Data(GateText.statusReply(s, json: true, now: Self.t0).text.utf8)
        #expect(String(decoding: json, as: UTF8.self).contains("Big"), "the JSON form carries the folder too")
    }

    @Test func theStatusLinesNameThisMachine() {
        let s = GateState(time: Self.t0, availableRAM: 8 << 30, pressure: .normal, gpuBusy: 12,
                          waiting: [.init(id: "a", name: "shot", place: 1, wait: .unread)], running: [])
        let text = GateText.status(s, running: true, now: Self.t0)
        #expect(text.contains("memory: 8.0 GB free · pressure normal"))
        #expect(text.contains("#1 shot — Steinra has not read the \(GateText.machine) yet"))
        #expect(GateText.statusReply(nil, json: false).code == 75)
        #expect(GateText.statusReply(s, json: true, now: Self.t0).code == 0)
    }

    /// Seen live on the laptop: `steinra run -- bash …` ran WSL's System32\bash.exe. The lookup follows PATH as the
    /// agent's shell does.
    @Test func aProgramIsLookedUpAlongPathAsTheShellDoes() {
        let files: Set<String> = [#"C:\Program Files\Git\usr\bin\bash.exe"#, #"C:\WINDOWS\system32\bash.exe"#,
                                  #"C:\tools\run.cmd"#, #"C:\tools\x.y"#]
        let path = #"C:\Program Files\Git\usr\bin;C:\WINDOWS\system32;C:\tools\"#
        func find(_ name: String) -> String? {
            WindowsCommandLine.resolve(name, path: path, pathext: ".COM;.EXE;.BAT;.CMD", exists: { files.contains($0) })
        }
        #expect(find("bash") == #"C:\Program Files\Git\usr\bin\bash.exe"#, "PATH's first match, not System32's")
        #expect(find("run") == #"C:\tools\run.cmd"#)
        #expect(find("x.y") == #"C:\tools\x.y"#, "a name with an extension is looked up as written")
        #expect(find("nothing") == nil)
        // T205: a name with a dot is no extension, and a script needs none.
        let more = WindowsCommandLine.resolve("python3.11", path: path, pathext: ".COM;.EXE", exists: { $0 == #"C:\tools\python3.11.exe"# })
        #expect(more == #"C:\tools\python3.11.exe"#)
        let shot = #"C:\tools\render-shot"#
        #expect(WindowsCommandLine.resolve("render-shot", path: path, pathext: ".EXE", isScript: { $0 == shot }, exists: { $0 == shot }) == shot)
        #expect(WindowsCommandLine.resolve("render-shot", path: path, pathext: ".EXE", exists: { $0 == shot }) == nil, "a data file of that name")
        #expect(find(#"C:\other\bash.exe"#) == nil, "a path is used as written")
    }

    /// Seen live on the laptop: `steinra run -- ./probe.sh a` failed with "%1 is not a valid Win32 application", exit
    /// 127, where the Mac runs the script by its shebang. A `#!` file goes to Git Bash; programs start as before.
    @Test func aShebangScriptRunsThroughGitBashAndAProgramAsBefore() {
        let bash = #"C:\Program Files\Git\usr\bin\bash.exe"#
        let heads: [String: [UInt8]] = ["./batch.sh": Array("#!".utf8), #"C:\tools\deploy.sh"#: Array("#!".utf8),
                                        #"C:\c\x.sh"#: Array("#!".utf8), "./notes.txt": Array("hi".utf8),
                                        #"C:\tools\fake.exe"#: Array("#!".utf8)]
        func line(_ argv: [String], program: String? = nil, bash: String? = bash) -> [String] {
            WindowsCommandLine.launchLine(argv, program: program ?? argv[0], bash: bash, head: { heads[$0] })
        }
        let exec = "exec \"$0\" \"$@\""
        #expect(line(["./batch.sh", "k:ID", "a b"]) == [bash, "-c", exec, "./batch.sh", "k:ID", "a b"],
                "a written path stays as written, the arguments untouched")
        #expect(line(["deploy.sh", "x"], program: #"C:\tools\deploy.sh"#) == [bash, "-c", exec, "C:/tools/deploy.sh", "x"],
                "a path found along PATH goes over with forward slashes")
        #expect(line(["/c/c/x.sh"]) == [bash, "-c", exec, "/c/c/x.sh"], "a Git Bash path is read as Windows writes it")
        #expect(line(["bash", "-lc", "make"], program: bash) == [bash, "-lc", "make"], "a program starts as before")
        #expect(line(["fake.exe"], program: #"C:\tools\fake.exe"#) == [#"C:\tools\fake.exe"#],
                "an .exe is never handed to bash, whatever its bytes")
        #expect(line(["./notes.txt"]) == ["./notes.txt"], "no shebang: started as before, Windows says why it cannot")
        #expect(line(["./batch.sh"], bash: nil) == ["./batch.sh"], "no bash on PATH: started as before")
        #expect(line(["./missing.sh"]) == ["./missing.sh"], "an unreadable file: started as before")
    }

    /// T126, reported by the Cairn agent: `steinra run -- ./gradlew.bat ...` from Git Bash ran nothing - cmd.exe read the
    /// `/` as a switch ("'.' is not recognized", exit 1) - and `sub/tool.exe` was not found (exit 127). A Windows program
    /// written with forward slashes goes over with backslashes; one found along PATH, or with none, as before.
    @Test func aWindowsProgramWrittenWithForwardSlashesGoesOverWithBackslashes() {
        func line(_ argv: [String], program: String? = nil) -> [String] {
            WindowsCommandLine.launchLine(argv, program: program ?? argv[0], bash: #"C:\Git\bin\bash.exe"#, head: { _ in nil })
        }
        #expect(line(["./gradlew.bat", ":app:test", "--tests", "*Group*"]) == [#".\gradlew.bat"#, ":app:test", "--tests", "*Group*"],
                "the arguments stay untouched")
        #expect(line(["../w/run.CMD"]) == [#"..\w\run.CMD"#])
        #expect(line(["sub/tool.exe"]) == [#"sub\tool.exe"#])
        #expect(line(["C:/w/gradlew.bat"]) == [#"C:\w\gradlew.bat"#])
        #expect(line(["/c/w/gradlew.bat"]) == [#"C:\w\gradlew.bat"#], "a Git Bash path is read as Windows writes it")
        #expect(line(["gradlew.bat"], program: #"C:\w\gradlew.bat"#) == [#"C:\w\gradlew.bat"#])
        #expect(line([#".\gradlew.bat"#]) == [#".\gradlew.bat"#])
    }

    /// T307: an agent took a GB for 1,000 MB and asked 5.6 for a job that had held 5.2; what is asked is counted as what is said.
    @Test func theUsageSaysWhatAGigabyteIs() {
        #expect(GateText.usage.contains("1 GB = 1,024 MB\n") && GateText.gb(5_583_457_484) == "5.2 GB")
    }

    /// Seen live on the laptop: Git Bash turned `cmd /c` into `cmd C:/` and the job was a bare cmd. The usage says so.
    @Test func theUsageWarnsWindowsAgentsAboutGitBashRewritingSlashC() {
        #if os(Windows)
        #expect(GateText.usage.contains("write cmd's /c as //c"))
        #expect(GateText.usage.contains("the most memory it held is said on stderr when --ram was too small or more than twice too large"))
        #expect(GateText.usage.contains("a job the owner cancels or stops in Steinra ends with that on stderr and in job_status: do not run it again unless the owner asks"))
        #expect(GateText.usage.contains("only while Settings lets Steinra ease jobs off: a job of 2 GB at the most, by --ram and by what its earlier runs held, starts beside a big one even while memory is full"),
                "T286; with that switch off no job is small, and the sentence promised it all the same (T297)")
        // T113: run_job's description promised cmd /c without Git; the line always goes to bash.
        #expect(GateText.shellNote.contains("bash -lc") && !GateText.shellNote.contains("cmd"))
        #else
        #expect(!GateText.usage.contains("Git Bash"))
        #endif
    }
}
