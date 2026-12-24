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

    /// T245 (the laptop's e305402e): Claude Code writes down itself whether a chat works. Two chats in one folder are told apart by it, and one that thinks for five minutes
    /// is no idle one.
    @Test func whatClaudeCodeWritesDownItselfComesBeforeTheTranscripts() {
        let two = [Self.session(1, "/p/a"), Self.session(2, "/p/a")], quiet = ["/p/a": [Self.ago(900), Self.ago(2000)]], one = ["/p/a": [Self.ago(10), Self.ago(900)]]
        func told(_ rows: [WorkItem], busy: Set<Int32> = [], _ said: [Int32: SessionActivity.State], _ writes: [String: [Date]]) -> [Int32: SessionActivity.State] {
            SessionActivity.states(rows, busy: busy, now: Self.now, said: { said[$0] }) { writes[$0] }
        }
        #expect(told(two, [1: .working, 2: .idle(since: Self.ago(900))], one) == [1: .working, 2: .idle(since: Self.ago(900))])
        #expect(told([two[0]], [1: .working], quiet) == [1: .working] && told([two[0]], [1: .working], [:]) == [1: .working], "its transcripts are not asked")
        #expect(told([two[0]], busy: [1], [1: .idle(since: Self.ago(5))], quiet) == [1: .working], "its own job still works")
        // The other says neither: the one transcript that moves may be of the chat that has just finished.
        #expect(told(two, [1: .idle(since: Self.ago(10))], one) == [1: .idle(since: Self.ago(10))])
        #expect(told(two, [1: .working], quiet) == [1: .working, 2: .idle(since: Self.ago(900))])
    }

    @Test func aSessionsFileSaysWhetherItWorks() {
        func state(_ json: [String: Any]) -> SessionActivity.State? { .init(sessionFile: json) }
        #expect(state(["status": "busy", "statusUpdatedAt": 1_800_000_000_000]) == .working && state(["status": "busy"]) == .working)
        #expect(state(["status": "idle", "statusUpdatedAt": 1_800_000_000_000]) == .idle(since: Self.now))
        #expect(state(["status": "idle"]) == nil && state(["status": "waiting", "statusUpdatedAt": 1]) == nil && state([:]) == nil, "nobody can say")
    }

    /// A render that outlived its shell has launchd above it: the chat it names itself works, one its folder tells may not be its own.
    @Test func aJobThatNamesItsChatMakesThatChatBusy() {
        var job = WorkItem(kind: .render, name: "x", detail: "", cpuPercent: 90, bytes: 0, started: nil, pid: 1)
        job.owner = JobOwner(name: "a", chat: 10)
        #expect(SessionActivity.busySessions([job]).isEmpty)
        job.isOwnerSure = true
        #expect(SessionActivity.busySessions([job]) == [10])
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

    /// T258: on the first read after the page opened no CPU is known, and a chat whose turn had ended with its game left running read "idle since" over it.
    @Test func aChatIsNotCalledIdleBeforeItsJobsCPUIsRead() {
        func work(_ kind: WorkItem.Kind, _ pid: Int32, cpu: Double?, session: Int32, between: Bool = false) -> WorkItem {
            var w = WorkItem(kind: kind, name: "x", detail: "", cpuPercent: cpu, bytes: 0, started: nil, pid: pid, session: session)
            w.isBetweenRenders = between
            return w
        }
        let jobs = [work(.command, 1, cpu: nil, session: 10), work(.command, 2, cpu: 0, session: 20), work(.command, 3, cpu: 85, session: 30), work(.render, 4, cpu: nil, session: 40),
                    work(.render, 5, cpu: nil, session: 50, between: true), Self.session(60, "/p/f")]
        #expect(SessionActivity.unreadSessions(jobs) == [10, 50])
        // 10's own word is idle, 20 has none and its transcript stands still, 30 says that it works.
        let idle = SessionActivity.State.idle(since: Self.ago(720)), chats = [Self.session(10, "/p/a"), Self.session(20, "/p/b"), Self.session(30, "/p/c")]
        func states(unread: Set<Int32>) -> [Int32: SessionActivity.State] {
            SessionActivity.states(chats, busy: [], unread: unread, now: Self.now, said: { [10: idle, 30: .working][$0] }) { _ in [Self.ago(720)] }
        }
        #expect(states(unread: [10, 20, 30]) == [30: .working], "of the others nobody can say")
        #expect(states(unread: []) == [10: idle, 20: idle, 30: .working])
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

    static func item(_ kind: WorkItem.Kind, _ pid: Int32, paused: Bool = false) -> WorkItem {
        var w = WorkItem(kind: kind, name: "x", detail: "", cpuPercent: 0, bytes: 0, started: nil, pid: pid)
        w.isPaused = paused
        return w
    }
}
