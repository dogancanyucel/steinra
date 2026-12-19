import Foundation
import Testing
@testable import PulseCore

/// T28 (owner, 2026-11-16): My jobs' top numbers said 0 over two running commands and ten Claude Code sessions, and
/// the sessions gave no sign of which were working and which had finished.
@Suite struct SessionActivityTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static func ago(_ s: Double) -> Date { now.addingTimeInterval(-s) }

    static func session(_ pid: Int32, _ folder: String?, started: Double = 3600) -> WorkItem {
        WorkItem(kind: .claudeSession, name: "Claude Code", detail: "", cpuPercent: 0, bytes: 0, started: ago(started),
                 pid: pid, folder: folder)
    }

    static func states(_ rows: [WorkItem], busy: Set<Int32> = [], _ writes: [String: [Date]]) -> [Int32: SessionActivity.State] {
        SessionActivity.states(rows, busy: busy, now: now) { writes[$0] }
    }

    @Test func aSessionWhoseTranscriptMovedInTheLastMinutesIsWorking() {
        let s = Self.states([Self.session(1, "/p/a")], ["/p/a": [Self.ago(20), Self.ago(5000)]])
        #expect(s[1] == .working)
    }

    @Test func aSessionQuietForTwelveMinutesIsIdleSinceItsLastWrite() {
        let s = Self.states([Self.session(1, "/p/a")], ["/p/a": [Self.ago(720)]])
        #expect(s[1] == .idle(since: Self.ago(720)))
    }

    @Test func aSessionThatWroteNothingSinceItStartedIsIdleSinceItsStart() {
        // The desktop app restarts a session's process; its transcript is older than the process.
        let s = Self.states([Self.session(1, "/p/a", started: 600)], ["/p/a": [Self.ago(7200)]])
        #expect(s[1] == .idle(since: Self.ago(600)))
    }

    @Test func aSessionRunningALongCommandIsWorkingThoughItsTranscriptIsQuiet() {
        let s = Self.states([Self.session(1, "/p/a")], busy: [1], ["/p/a": [Self.ago(900)]])
        #expect(s[1] == .working)
    }

    @Test func twoSessionsInOneFolderWithOneTranscriptMovingAreNotGuessed() {
        let s = Self.states([Self.session(1, "/p/a"), Self.session(2, "/p/a")], ["/p/a": [Self.ago(10), Self.ago(900)]])
        #expect(s[1] == nil && s[2] == nil, "nothing says which of the two is working")
    }

    @Test func twoSessionsInOneFolderBothQuietAreBothIdle() {
        let s = Self.states([Self.session(1, "/p/a"), Self.session(2, "/p/a")], ["/p/a": [Self.ago(900), Self.ago(2000)]])
        #expect(s[1] == .idle(since: Self.ago(900)) && s[2] == .idle(since: Self.ago(900)))
    }

    @Test func aBusySessionBesideAQuietOneLeavesTheQuietOneUntold() {
        // The busy one may be quiet (a build) while the other writes, or the other way round.
        let s = Self.states([Self.session(1, "/p/a"), Self.session(2, "/p/a")], busy: [1], ["/p/a": [Self.ago(10), Self.ago(900)]])
        #expect(s[1] == .working && s[2] == nil)
    }

    @Test func anUnreadableTranscriptFolderIsUnknownNotIdle() {
        let s = Self.states([Self.session(1, "/p/a"), Self.session(2, nil)], [:])
        #expect(s.isEmpty)
    }

    @Test func claudeCodesFolderNameReplacesEveryOtherCharacterWithADash() {
        // Measured names in ~/.claude/projects on the owner's Mac.
        #expect(SessionActivity.transcriptFolderName("/Users/o/Desktop/Projects/Macos Optimization")
                == "-Users-o-Desktop-Projects-Macos-Optimization")
        #expect(SessionActivity.transcriptFolderName("/Users/o/Projects/Turquoise/turquoise_-ai-calorie-fitness")
                == "-Users-o-Projects-Turquoise-turquoise--ai-calorie-fitness")
        #expect(SessionActivity.transcriptFolderName("/Users/o/X/.claude/worktrees/bekle-1bbbb9")
                == "-Users-o-X--claude-worktrees-bekle-1bbbb9")
        // Not measured (no such folder here): a non-ASCII letter is a dash, as Claude Code's [^a-zA-Z0-9] rule makes it.
        #expect(SessionActivity.transcriptFolderName("/Users/o/Doğa") == "-Users-o-Do-a")
    }

    @Test func onlyARenderOrACommandUsingTheCPUMakesItsSessionBusy() {
        func command(_ pid: Int32, cpu: Double?, session: Int32) -> WorkItem {
            WorkItem(kind: .command, name: "x", detail: "", cpuPercent: cpu, bytes: 0, started: nil, pid: pid, session: session)
        }
        let daemon = command(1, cpu: 0, session: 10)  // the Gradle daemon left at 0 % for 24 minutes
        let build = command(2, cpu: 85, session: 20)
        let unread = command(3, cpu: nil, session: 30)
        var render = command(4, cpu: 0, session: 40)
        render.kind = .render  // a paused render uses no CPU and still holds its session
        #expect(SessionActivity.busySessions([daemon, build, unread, render]) == [20, 40])
    }

    // MARK: - The rows listed

    @Test func anIdleSessionIsNotListedAndAWorkingOrUnknownOneIs() {
        // Owner, 2026-11-16: "bos duran agentlar gozukmesin". Unknown (no tag) is not idle, so it stays.
        let work = [Self.item(.claudeSession, 1), Self.item(.claudeSession, 2), Self.item(.claudeSession, 3),
                    Self.item(.command, 4), Self.item(.claudeApp, 99)]
        let listed = SessionActivity.listed(work, states: [1: .working, 2: .idle(since: Self.ago(600))])
        #expect(listed.map(\.pid) == [1, 3, 4, 99])
    }

    @Test func aPausedSessionStaysListedThoughItsTranscriptIsQuiet() {
        // A stopped process writes nothing, so it turns idle after three minutes; its Resume button is on its row.
        let listed = SessionActivity.listed([Self.item(.claudeSession, 1, paused: true)], states: [1: .idle(since: Self.ago(600))])
        #expect(listed.map(\.pid) == [1])
    }

    // MARK: - The tiles

    static func item(_ kind: WorkItem.Kind, _ pid: Int32, paused: Bool = false) -> WorkItem {
        var w = WorkItem(kind: kind, name: "x", detail: "", cpuPercent: 0, bytes: 0, started: nil, pid: pid)
        w.isPaused = paused
        return w
    }

    @Test func theTilesCountTheCommandsAndPausesListedBelowThem() {
        // The page measured on 2026-11-16: two commands, ten sessions, nothing under heavy-run → the tiles said 0.
        let work = [Self.item(.command, 1), Self.item(.command, 2)] + (10..<20).map { Self.item(.claudeSession, $0) }
            + [Self.item(.claudeApp, 99)]
        let c = JobTileCounts(reservations: [], wrapperRenders: [], pausedWrapperRenders: [], guardPaused: 0, work: work)
        #expect(c == JobTileCounts.make(running: 2, renders: 0, paused: 0))
    }

    static func gate(_ pid: Int32?, paused: Bool = false) -> GateState.Job {
        GateState.Job(id: "\(pid ?? -1)", name: "job", pid: pid, gpu: true, needRAM: 1 << 30, grantedAt: Date(), paused: paused)
    }

    @Test func aJobTheGateStartedForAnAgentCountsAsRunning() {
        // Started detached (no row of its own yet), or with its process not written yet.
        let c = JobTileCounts(reservations: [], gateRunning: [Self.gate(10), Self.gate(nil), Self.gate(11, paused: true)],
                              wrapperRenders: [], pausedWrapperRenders: [], guardPaused: 0, work: [])
        #expect(c.running == 2 && c.paused == 1)
    }

    @Test func oneJobSeenAsAReservationAGateJobAndACommandCountsOnce() {
        // The page measured on 2026-11-17: `steinra run … -- heavy-run.sh run … -- prefer.py` is heavy-run's process
        // 31369, the gate's job 31369 and a command row 31369 — "Jobs running" counted it three times.
        let work = [Self.item(.command, 31369), Self.item(.command, 2)]
        let c = JobTileCounts(reservations: [31369], gateRunning: [Self.gate(31369)], wrapperRenders: [],
                              pausedWrapperRenders: [], guardPaused: 0, work: work)
        #expect(c == JobTileCounts.make(running: 2, renders: 0, paused: 0))
    }

    @Test func aPausedGateJobCountsOnceAsPaused() {
        let work = [Self.item(.command, 31369, paused: true)]
        let c = JobTileCounts(reservations: [31369], gateRunning: [Self.gate(31369, paused: true)], wrapperRenders: [],
                              pausedWrapperRenders: [], guardPaused: 0, work: work)
        #expect(c == JobTileCounts.make(running: 0, renders: 0, paused: 1))
    }

    @Test func aReservationInsideAGateJobsTreeIsThatJob() {
        // MCP: `zsh -lc "cd x && heavy-run.sh run …"` → heavy-run's Python 303 under the gate's zsh 302.
        var row = Self.item(.command, 302)
        row.treePIDs = [302, 303, 304]
        let c = JobTileCounts(reservations: [303], gateRunning: [Self.gate(302)], wrapperRenders: [], pausedWrapperRenders: [],
                              guardPaused: 0, work: [row])
        #expect(c == JobTileCounts.make(running: 1, renders: 0, paused: 0))
    }

    /// T148 O5: `heavy-run … | tee log` is one job, held by whichever of its commands has the row.
    @Test func aReservationInsideAPipelineIsThatJob() {
        var row = Self.item(.command, 320)
        row.pipeline = [321]
        let c = JobTileCounts(reservations: [321], wrapperRenders: [], pausedWrapperRenders: [], guardPaused: 0, work: [row])
        #expect(c == JobTileCounts.make(running: 1, renders: 0, paused: 0))
    }

    /// T148: a gate job whose pid the gate has not written yet already has its row, and counted twice.
    @Test func aGateJobNotWrittenYetIsItsRow() {
        var row = Self.item(.command, 330), other = Self.item(.render, 331)
        row.viaGate = true; other.viaGate = true
        func count(_ gate: [GateState.Job], _ work: [WorkItem]) -> JobTileCounts {
            JobTileCounts(reservations: [], gateRunning: gate, wrapperRenders: [], pausedWrapperRenders: [], guardPaused: 0, work: work)
        }
        #expect(count([Self.gate(nil)], [row]) == .make(running: 1, renders: 0, paused: 0))
        #expect(count([Self.gate(nil)], [other]) == .make(running: 0, renders: 1, paused: 0))
        #expect(count([Self.gate(nil), Self.gate(331)], [other]) == .make(running: 1, renders: 1, paused: 0), "that row is the written one's")
        #expect(count([Self.gate(nil)], []) == .make(running: 1, renders: 0, paused: 0))
    }

    @Test func aGateJobRenderRunWrapsCountsOnlyAsItsRender() {
        let c = JobTileCounts(reservations: [], gateRunning: [Self.gate(600)], wrapperRenders: [600], pausedWrapperRenders: [],
                              guardPaused: 0, work: [])
        #expect(c == JobTileCounts.make(running: 0, renders: 1, paused: 0))
    }

    @Test func aGatePausedJobWithoutARowCountsAsPaused() {
        let c = JobTileCounts(reservations: [], gateRunning: [Self.gate(700, paused: true)], wrapperRenders: [],
                              pausedWrapperRenders: [], guardPaused: 0, work: [Self.item(.command, 1)])
        #expect(c == JobTileCounts.make(running: 1, renders: 0, paused: 1))
    }

    @Test func aGateJobThatIsARenderCountsOnlyAsARender() {
        let c = JobTileCounts(reservations: [], gateRunning: [Self.gate(40000)], wrapperRenders: [], pausedWrapperRenders: [],
                              guardPaused: 0, work: [Self.item(.render, 40000)])
        #expect(c == JobTileCounts.make(running: 0, renders: 1, paused: 0))
    }

    @Test func aJobPausedFromMyJobsCountsAsPausedNotRunning() {
        let work = [Self.item(.command, 1, paused: true), Self.item(.command, 2), Self.item(.render, 3, paused: true),
                    Self.item(.claudeSession, 4, paused: true)]
        let c = JobTileCounts(reservations: [500], wrapperRenders: [600, 601], pausedWrapperRenders: [601], guardPaused: 2, work: work)
        #expect(c == JobTileCounts.make(running: 2, renders: 3, paused: 6))
    }
}

extension JobTileCounts {
    static func make(running: Int, renders: Int, paused: Int) -> JobTileCounts {
        var c = JobTileCounts(reservations: [], wrapperRenders: [], pausedWrapperRenders: [], guardPaused: 0, work: [])
        c.running = running; c.renders = renders; c.paused = paused
        return c
    }
}
