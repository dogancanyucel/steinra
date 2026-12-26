import Foundation
import Testing
@testable import PulseCore

/// The process tree measured on the owner's Mac on 2026-11-14 while My jobs said "Nothing is running": the Claude app
/// → a Claude Code session → `zsh -c` → `bash chk.sh` → `Blender -b` at 473 % CPU.
@Suite struct ActiveWorkTests {
    static let me: UInt32 = 501
    static let cli = "/Users/o/Library/Application Support/Claude/claude-code/2.1.321/ddbdf2b334e1/claude.app/Contents/MacOS/claude"
    static let s: UInt64 = 1_000_000_000

    /// pid, ppid, path, uid, cpu seconds now.
    static func row(_ pid: Int32, _ ppid: Int32, _ path: String, uid: UInt32 = me, cpu: UInt64 = 0, mb: UInt64 = 100) -> ProcessRow {
        ProcessRow(pid: pid, path: path, uid: uid, footprint: mb << 20, ppid: ppid, cpuNanos: cpu * s)
    }

    static let tree: [ProcessRow] = [
        row(725, 1, "/Applications/Claude.app/Contents/MacOS/Claude", cpu: 100, mb: 480),
        row(851, 725, "/Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)", cpu: 50, mb: 1400),
        row(11211, 725, cli, cpu: 30, mb: 430),
        row(87768, 11211, "/bin/zsh", cpu: 0),
        row(87770, 87768, "/bin/bash", cpu: 0),
        row(87774, 87770, "/Applications/Blender.app/Contents/MacOS/Blender", cpu: 1000, mb: 2700),
        // An idle Blender the owner has open: not a render.
        row(900, 1, "/Applications/Blender.app/Contents/MacOS/Blender", cpu: 5, mb: 800),
        // A Terminal tab: Terminal → login (root, footprint unreadable) → zsh → python3.
        row(42821, 1, "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", cpu: 1),
        row(42900, 42821, "/usr/bin/login", uid: 0, mb: 0),
        row(42901, 42900, "/bin/zsh"),
        row(42950, 42901, "/opt/homebrew/bin/python3", cpu: 20, mb: 300),
        // A shell some service started: nobody's command, not listed.
        row(500, 1, "/bin/sh"),
        row(501, 500, "/usr/bin/sleep"),
    ]

    /// The same tree five seconds earlier: Blender used 23.65 s of CPU in 5 s (473 %), python3 1 s (20 %), and the idle
    /// Blender 1 s (20 %): open, busy below `ActiveWork.busyPercent`, so a render only by a wrong line.
    static let before: [Int32: UInt64] = [725: 99 * s, 851: 49 * s, 11211: 30 * s, 87774: 1000 * s - 23_650_000_000,
                                          900: 4 * s, 42950: 19 * s, 42821: 1 * s]

    static func find(_ rows: [ProcessRow] = tree, previous: [Int32: UInt64] = before, interval: Double = 5) -> [WorkItem] {
        ActiveWork.find(rows, previous: previous, interval: interval, myUID: me,
                        cwd: { $0 == 11211 ? "/Users/o/Desktop/Projects/noodlewhy" : nil })
    }

    @Test func aBlenderRenderStartedByAClaudeSessionIsListedWithItsProject() throws {
        let render = try #require(Self.find().first { $0.kind == .render })
        #expect(render.pid == 87774)
        #expect(render.name == "Blender")
        #expect(render.detail == "Claude Code · noodlewhy")
        #expect(abs((render.cpuPercent ?? 0) - 473) < 0.01)
        #expect(Self.find().filter { $0.kind == .render }.count == 1, "the idle Blender at 20 % is not a render")
    }

    /// T319: a gate job asked inside another job was offered places behind that very job, where each would have waited for the other's end.
    @Test func aStepAskedInsideAJobIsThatJobs() throws {
        let gate = "/Users/o/.local/bin/steinra"
        let rows = Self.tree + [Self.row(700, 87768, "/opt/homebrew/bin/node", cpu: 9), Self.row(701, 700, "/bin/bash"), Self.row(702, 701, gate),
                                Self.row(703, 702, "/opt/homebrew/bin/python3", cpu: 4), Self.row(704, 703, "/bin/zsh"), Self.row(705, 704, gate), Self.row(710, 87768, gate)]
        let work = Self.find(rows)
        #expect(Set(work.map(\.pid)).isSuperset(of: [700, 703]) && work.first { $0.pid == 703 }?.viaGate == true, "set up: the suite and the step the gate runs in it have rows")
        #expect([700, 702, 703, 705].map { ProcessTree.around($0, in: work, rows: rows)?.pid } == [700, 700, 700, 700], "the outermost")
        #expect(ProcessTree.around(710, in: work, rows: rows) == nil && ProcessTree.around(11211, in: work, rows: rows) == nil, "one asked by a chat is its own")
    }

    /// T150, seen live 2026-12-19: an agent's `while …; do …; sleep 30; done` was a running job named "sleep", with Pause
    /// and Start an order, and the newest one: the first red memory eases off.
    @Test func aScriptsSleepIsNoJobAndItsWorkIs() {
        let polling = Self.tree + [Self.row(600, 87768, "/bin/sleep"), Self.row(601, 87768, "/opt/homebrew/bin/gsleep"),
                                   Self.row(602, 87768, "/opt/homebrew/bin/python3", cpu: 3)]
        #expect(Set(Self.find(polling).map(\.pid)).subtracting(Self.find().map(\.pid)) == [602])
    }

    @Test func onlyRendersAndCommandsJoinTheRunOrder() {
        // T28: a Claude Code session, working or idle, is not a job to queue (owner: "bunlarda yazmasi sacma").
        #expect(WorkItem.Kind.allCases.filter(\.joinsOrder) == [.render, .command])
    }

    @Test func aSessionKeepsItsWholeFolderAndItsCommandsNameIt() throws {
        // T28: a session with a render or command under it is working even while its transcript is quiet.
        let work = Self.find()
        let session = try #require(work.first { $0.kind == .claudeSession })
        #expect(session.folder == "/Users/o/Desktop/Projects/noodlewhy")
        #expect(work.first { $0.kind == .render }?.session == 11211)
        #expect(work.first { $0.pid == 42950 }?.session == nil, "a Terminal tab's command belongs to no session")
    }

    @Test func eachClaudeCodeSessionIsListedWithItsProjectAndTheAppIsOneRow() throws {
        let work = Self.find()
        let session = try #require(work.first { $0.kind == .claudeSession })
        #expect(session.pid == 11211 && session.detail == "noodlewhy")
        let app = try #require(work.first { $0.kind == .claudeApp })
        #expect(work.filter { $0.kind == .claudeApp }.count == 1)
        #expect(app.pid == 725)
        #expect(app.bytes == (480 + 1400) << 20, "the helpers count under the app")
        #expect(abs((app.cpuPercent ?? 0) - 40) < 0.01)
    }

    @Test func aTerminalTabsCommandIsFoundThroughTheRootLogin() throws {
        let commands = Self.find().filter { $0.kind == .command }
        #expect(commands.map(\.pid) == [42950], "the service's sleep and the shells themselves are not listed")
        #expect(commands.first?.name == "python3" && commands.first?.detail == "Terminal")
    }

    /// Logged in from another machine: macOS's own programs alone stand above that shell, so its jobs had no row (T232). Root's half of the login comes first.
    @Test func aCommandStartedOverSSHHasItsRow() throws {
        let login = Self.tree + [Self.row(700, 1, "/usr/libexec/sshd-session", uid: 0, mb: 0), Self.row(701, 700, "/usr/libexec/sshd-session"), Self.row(702, 701, "/bin/zsh"),
                                 Self.row(703, 702, "/opt/homebrew/bin/python3", cpu: 20)]
        let work = Self.find(login)
        let job = try #require(work.first { $0.pid == 703 })
        #expect(job.kind == .command && job.detail == "ssh" && job.session == nil && !job.isLeftBehind)
        #expect(Set(work.map(\.pid)) == Set(Self.find().map(\.pid)).union([703]), "neither the login nor its shell is a job")
        // The older macOS's one program for both halves.
        let older = Self.tree + [Self.row(710, 1, "/usr/sbin/sshd"), Self.row(711, 710, "/bin/bash"), Self.row(712, 711, "/opt/homebrew/bin/ffmpeg", cpu: 20)]
        #expect(Self.find(older).first { $0.pid == 712 }?.detail == "ssh")
    }

    /// One command under a login from another computer: under its shell, or right under the login, for a shell becomes its last command.
    static func overSSH(_ path: String, _ words: [String], shell: String? = nil, terminal: Bool = false) -> [WorkItem] {
        let login = [row(720, 1, "/usr/libexec/sshd-session", uid: 0, mb: 0), row(721, 720, "/usr/libexec/sshd-session")] + (shell.map { [row(723, 721, $0)] } ?? [])
        return ActiveWork.find(tree + login + [row(722, shell == nil ? 721 : 723, path, cpu: 20)], previous: [:], interval: 5, myUID: me,
                               atTerminal: { terminal && $0 == (shell == nil ? 722 : 723) }, cwd: { _ in nil }, arguments: { $0 == 722 ? words : nil }).filter { 720...723 ~= $0.pid }
    }

    /// A copy's or a fetch's other end is no job of this Mac's (T233); the `git` and the `scp` he types into such a login are (T235).
    @Test func theOtherHalfOfACopyOverSSHIsNoJobAndHisOwnIs() {
        let git = "/Applications/Xcode.app/Contents/Developer/usr/bin/git"
        for shell in [nil, "/bin/bash", "/opt/homebrew/bin/fish"] {
            for (path, words) in [("/usr/libexec/sftp-server", ["/usr/libexec/sftp-server"]), ("/usr/bin/scp", ["scp", "-r", "-t", "."]), ("/usr/bin/scp", ["scp", "-f", "x"]),
                                  ("/usr/bin/rsync", ["rsync", "--server", "-logDtpr", "."]), ("/usr/libexec/rsync/rsync.samba", ["rsync", "--server", "."]), ("/opt/homebrew/bin/mosh-server", ["mosh-server", "new"]),
                                  (git, [git + "-upload-pack", "x"]), (git, ["git-receive-pack", "x"]), (git, ["git", "upload-pack", "x"])] {
                #expect(Self.overSSH(path, words, shell: shell).isEmpty, "\(words)")
            }
            #expect(Self.overSSH("/usr/bin/rsync", ["rsync", "-a", "/a", "/b"], shell: shell).map(\.detail) == ["ssh"])
        }
        for (path, words) in [(git, [git, "gc", "--aggressive"]), (git, ["git", "clone", "https://x/y"]), (git, ["git"]), ("/usr/bin/scp", ["scp", "film.mov", "nas:"])] {
            #expect(Self.overSSH(path, words, shell: "/bin/zsh", terminal: true).map(\.detail) == ["ssh"], "\(words)")
        }
    }

    /// T235: a backup that ran through this Mac (`ssh mac 'borg serve'`), a login (`nc` of a ProxyCommand): each joined his run order by itself and was held there, and the other
    /// computer's end broke off. What has no terminal talks over the connection; what he types into a login is a job like in a tab.
    @Test func whatAnotherComputerRunsHereIsHisToAdd() throws {
        func managed(_ work: [WorkItem], added: Bool = false) -> Bool { !ActiveWork.autoManaged(work) { _ in added }.isEmpty }
        for (path, words) in [("/usr/bin/nc", ["nc", "nas", "22"]), ("/opt/homebrew/bin/borg", ["borg", "serve"]), ("/opt/homebrew/bin/python3", ["python3", "train.py"]), ("/bin/cat", ["cat"])] {
            for shell in [nil, "/bin/bash"] {
                let work = Self.overSSH(path, words, shell: shell)
                #expect(work.map(\.detail) == ["ssh"] && !managed(work) && managed(work, added: true), "\(words): it has its row and its buttons")
            }
            #expect(managed(Self.overSSH(path, words, shell: "/bin/zsh", terminal: true)) && managed(Self.overSSH(path, words, terminal: true)), "\(words): typed, or `ssh -t`")
        }
    }

    @Test func onlyTheOwnersProcessesAreListed() {
        #expect(!Self.find().contains { $0.pid == 42900 }, "root's login is only a link in the chain")
    }

    @Test func theFirstReadHasNoCPUAndListsNoBusyEditorYet() {
        let work = Self.find(previous: [:], interval: 0)
        #expect(work.allSatisfy { $0.cpuPercent == nil })
        #expect(!work.contains { $0.kind == .render }, "an editor is a render only once CPU shows it busy")
        #expect(work.contains { $0.kind == .claudeSession } && work.contains { $0.kind == .command })
    }

    @Test func ffmpegCountsAsARenderAtAnyCPU() {
        let rows = Self.tree + [Self.row(60, 87768, "/opt/homebrew/bin/ffmpeg")]
        #expect(Self.find(rows, previous: [:], interval: 0).contains { $0.kind == .render && $0.pid == 60 })
    }

    @Test func aRenderUnderRenderRunIsNotListedTwice() {
        // render-run's state names the bash wrapper (87770); the Blender under it is already on the page.
        let work = ActiveWork.find(Self.tree, previous: Self.before, interval: 5, myUID: Self.me, wrapped: [87770], cwd: { _ in nil })
        #expect(!work.contains { $0.kind == .render })
    }

    @Test func aCommandYoungerThanTenSecondsIsLeftOutAndAnOlderOneListed() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var young = Self.row(70, 42901, "/usr/bin/grep"), old = Self.row(71, 42901, "/usr/bin/caffeinate-free-tool")
        young.started = now.addingTimeInterval(-3)
        old.started = now.addingTimeInterval(-ActiveWork.minCommandAge)
        let pids = ActiveWork.find(Self.tree + [young, old], previous: [:], interval: 0, myUID: Self.me, now: now, cwd: { _ in nil })
            .filter { $0.kind == .command }.map(\.pid)
        #expect(!pids.contains(70))
        #expect(pids.contains(71))
    }

    /// T196: after the clock is set back, every job started before that has its start ahead of now. Read as "younger than ten
    /// seconds", the running jobs left My jobs (and the run order) until the clock was back where it had been.
    @Test func aJobStartedBeforeTheClockWasSetBackKeepsItsRow() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var tool = Self.row(71, 42901, "/usr/bin/caffeinate-free-tool"), film = Self.row(72, 87770, "/opt/homebrew/bin/ffmpeg")
        tool.started = now.addingTimeInterval(3600)
        film.started = now.addingTimeInterval(3600)
        let work = ActiveWork.find(Self.tree + [tool, film], previous: [:], interval: 0, myUID: Self.me, now: now, cwd: { _ in nil })
        #expect(work.contains { $0.pid == 71 && $0.kind == .command })
        #expect(work.contains { $0.pid == 72 && $0.kind == .render })
    }

    /// A render Pulse paused uses no CPU; it must keep its row so the owner can resume it.
    @Test func aPausedRenderStaysListedAndShowsPaused() throws {
        var rows = Self.tree
        let i = try #require(rows.firstIndex { $0.pid == 87774 })
        rows[i].isStopped = true
        let paused = Self.find(rows, previous: [87774: rows[i].cpuNanos], interval: 5)  // 0 % since the last read
        let render = try #require(paused.first { $0.pid == 87774 })
        #expect(render.kind == .render && render.isPaused)
        #expect(!paused.contains { $0.pid == 900 }, "an idle editor that nobody paused is still not a render")
        #expect(Self.find().allSatisfy { !$0.isPaused })
    }

    // MARK: - The gate's jobs (measured 2026-11-17)

    static let steinra = "/Applications/Steinra.app/Contents/Helpers/steinra"
    static let unreal = "/Users/Shared/Epic Games/UE_5.8/Engine/Binaries/Mac/UnrealEditor.app/Contents/MacOS/UnrealEditor"

    /// The session's shell (87768) runs `bash` → `steinra run --name ue-py-Sinew … -- UnrealEditor …`.
    static func gateJob(granted: Bool) -> [ProcessRow] {
        [row(34601, 87768, "/bin/bash"), row(34689, 34601, steinra)]
            + (granted ? [row(40000, 34689, unreal, cpu: 0, mb: 2000)] : [])
    }

    @Test func aGateClientStillWaitingIsNotListedAsAJob() {
        // My jobs listed two waiting `steinra run` clients as running commands with Pause and "Start an order", beside
        // the gate's own "waiting" rows for the same jobs.
        let work = Self.find(Self.tree + Self.gateJob(granted: false))
        #expect(!work.contains { $0.pid == 34689 || $0.pid == 34601 })
        #expect(work.filter { $0.kind == .command }.map(\.pid) == [42950], "only the Terminal tab's python3 is a command")
    }

    @Test func aGrantedGateJobIsOneRowForItsOwnProcessNamedAsTheAgentNamedIt() throws {
        let rows = Self.tree + Self.gateJob(granted: true)
        let work = ActiveWork.find(rows, previous: Self.before, interval: 5, myUID: Self.me, gateNames: [40000: "ue-py-Sinew"],
                                   cwd: { $0 == 11211 ? "/Users/o/Desktop/Projects/noodlewhy" : nil })
        #expect(!work.contains { $0.pid == 34689 }, "the client is not a row: Pause on it would pause the job only by luck")
        let job = try #require(work.first { $0.pid == 40000 })
        #expect(job.kind == .command && job.name == "ue-py-Sinew" && job.detail == "Claude Code · noodlewhy")
        #expect(job.session == 11211)
        #expect(job.viaGate && !job.joinsOrder, "the gate queues it; the run order must not queue it a second time")
    }

    @Test func aGateJobWhoseNameIsNotKnownYetIsStillTheGatesAndKeepsOutOfTheOrder() throws {
        // The gate writes the job's pid a look after it starts; the row is the gate's from the first read.
        let work = Self.find(Self.tree + Self.gateJob(granted: true))
        let job = try #require(work.first { $0.pid == 40000 })
        #expect(job.name == "UnrealEditor" && job.viaGate && !job.joinsOrder)
    }

    /// T190, the laptop's edd3ddfd ticket: until the gate's state held the job's pid the row read "UnrealEditor" or "zsh".
    @Test func aGateJobIsNamedFromItsClientsArgumentsBeforeTheGatesStateHoldsItsPid() throws {
        func name(_ arguments: [String]?, gateNames: [Int32: String] = [:]) -> String? {
            ActiveWork.find(Self.tree + Self.gateJob(granted: true), previous: Self.before, interval: 5, myUID: Self.me,
                            gateNames: gateNames, cwd: { _ in nil }, arguments: { $0 == 34689 ? arguments : nil })
                .first { $0.pid == 40000 }?.name
        }
        #expect(name(["steinra", "run", "--name", "ue-py-Sinew", "--ram", "8", "--", "UnrealEditor", "x"]) == "ue-py-Sinew")
        #expect(name(["steinra", "run", "--", "UnrealEditor", "--name", "its own"]) == "UnrealEditor", "the job's own argument")
        #expect(name(["steinra", "run", "--name", "asked", "--", "x"], gateNames: [40000: "granted"]) == "granted")
    }

    @Test func aBusyGateRenderIsARenderNamedAsTheAgentNamedIt() throws {
        var rows = Self.tree + Self.gateJob(granted: true)
        rows[rows.count - 1].cpuNanos = 600 * Self.s
        let work = ActiveWork.find(rows, previous: Self.before.merging([40000: 590 * Self.s]) { a, _ in a }, interval: 5,
                                   myUID: Self.me, gateNames: [40000: "ue-py-Sinew"], cwd: { _ in nil })
        let job = try #require(work.first { $0.pid == 40000 })
        #expect(job.kind == .render && job.name == "ue-py-Sinew" && job.viaGate && !job.joinsOrder)
    }

    @Test func aJobAnAgentStartedThroughTheMCPServerIsOneRowForTheShellTheGateStarted() throws {
        // Claude Code → `steinra mcp` → `steinra run … -- /bin/zsh -lc "cd x && python3 y.py"` → python3 (GateMCP).
        let rows = Self.tree + [Self.row(300, 11211, Self.steinra), Self.row(301, 300, Self.steinra),
                                Self.row(302, 301, "/bin/zsh"), Self.row(303, 302, "/opt/homebrew/bin/python3", cpu: 10, mb: 900)]
        let work = ActiveWork.find(rows, previous: Self.before.merging([303: 5 * Self.s]) { a, _ in a }, interval: 5,
                                   myUID: Self.me, gateNames: [302: "trellis"], cwd: { _ in nil })
        #expect(!work.contains { [300, 301, 303].contains($0.pid) }, "the clients and the job's inner process are not rows")
        let job = try #require(work.first { $0.pid == 302 })
        #expect(job.kind == .command && job.name == "trellis" && job.viaGate && !job.joinsOrder && job.session == 11211)
        #expect(job.treePIDs == [302, 303] && job.bytes == 1000 << 20)
        #expect(abs((job.cpuPercent ?? 0) - 100) < 0.01, "the row shows its tree's CPU, not the idle shell's")
    }

    /// T207: the same job with its `steinra run` killed: launchd has it, the gate still counts it. Its row was the step of the moment, whose
    /// Stop ended that step while the script went on to the next, and an order could take it.
    @Test func aGateJobWhoseClientWasKilledKeepsItsRow() throws {
        let rows = Self.tree + [Self.row(302, 1, "/bin/zsh"), Self.row(303, 302, "/opt/homebrew/bin/python3", cpu: 10, mb: 900)]
        func find(_ gateNames: [Int32: String]) -> [WorkItem] {
            ActiveWork.find(rows, previous: Self.before.merging([303: 5 * Self.s]) { a, _ in a }, interval: 5, myUID: Self.me, gateNames: gateNames, underLaunchd: { $0.pid == 302 ? .leftBehind : nil }, cwd: { _ in nil })
        }
        #expect(find([:]).contains { $0.pid == 303 }, "set up: what its steps are to a list that does not know the job")
        let work = find([302: "trellis"]), job = try #require(work.first { $0.pid == 302 })
        #expect(job.name == "trellis" && job.viaGate && !job.joinsOrder && job.treePIDs == [302, 303] && !work.contains { $0.pid == 303 })
        #expect(!find([42950: "tab"]).contains { $0.pid == 42950 && $0.viaGate }, "a pid the gate named once and that is another tab's program now")
        #expect(ActiveWork.startedByGate(302, rows: rows, gateJobs: [302]) && ActiveWork.startedByGate(303, rows: rows, gateJobs: [302]))
        #expect(!ActiveWork.startedByGate(303, rows: rows) && !ActiveWork.startedByGate(42950, rows: rows, gateJobs: [302]))
    }

    /// T207: read right before the gate judges, the list still called a Blender begun since the read before no render: its processor time is
    /// known only at the second read, and a GPU job started beside it.
    @Test func aRenderBegunSinceTheLastReadCountsForTheGateAtOnce() {
        func began(_ arguments: [String]?, before: UInt64? = nil, uid: UInt32 = Self.me, _ path: String = "/Applications/Blender.app/Contents/MacOS/Blender") -> Bool {
            let rows = Self.tree + [Self.row(610, 87768, path, uid: uid, cpu: 12)]
            let previous = Dictionary(uniqueKeysWithValues: Self.tree.map { ($0.pid, $0.cpuNanos) }).merging(before.map { [610: $0] } ?? [:]) { a, _ in a }
            return ActiveWork.renderBegan(rows, previous: previous, myUID: Self.me) { $0 == 610 ? arguments : nil }
        }
        #expect(began(["blender", "-b", "x.blend", "-a"]) && began(nil, "/Users/Shared/Epic Games/UE_5.8/Engine/Binaries/Mac/UnrealEditor-Cmd"))
        #expect(!began(["blender"]) && !began(nil), "a window he opened, and one that says nothing of itself")
        #expect(!began(["blender", "-b", "x.blend"], before: 1), "once it was read, what it uses decides")
        #expect(!began(["blender", "-b", "x.blend"], uid: 0) && !began(["python3", "-b"], "/opt/homebrew/bin/python3"))
    }

    @Test func aRenderUnderHeavyRunUnderTheGateIsOneRenderRowNamedByTheGate() throws {
        // The owner's rule: `steinra run --gpu -- heavy-run.sh run … -- blender -b …` → heavy_run.py (exec'd) → Blender.
        let rows = Self.tree + [Self.row(31300, 87768, Self.steinra),
                                Self.row(31369, 31300, "/usr/bin/python3", cpu: 1),
                                Self.row(31376, 31369, "/Applications/Blender.app/Contents/MacOS/Blender", cpu: 600, mb: 3000)]
        let work = ActiveWork.find(rows, previous: Self.before.merging([31369: 1 * Self.s, 31376: 580 * Self.s]) { a, _ in a },
                                   interval: 5, myUID: Self.me, gateNames: [31369: "render-shot-12"], cwd: { _ in nil })
        #expect(!work.contains { $0.pid == 31376 || $0.pid == 31300 }, "Blender is inside the gate job's row")
        let job = try #require(work.first { $0.pid == 31369 })
        #expect(job.kind == .render && job.name == "render-shot-12" && job.viaGate && !job.joinsOrder)
    }

    @Test func aGateJobRenderRunWrapsIsLeftToRenderRunsOwnRow() {
        let rows = Self.tree + [Self.row(31300, 87768, Self.steinra), Self.row(5001, 31300, "/bin/bash"),
                                Self.row(5002, 5001, "/Applications/Blender.app/Contents/MacOS/Blender", cpu: 600)]
        let work = ActiveWork.find(rows, previous: Self.before.merging([5002: 580 * Self.s]) { a, _ in a }, interval: 5,
                                   myUID: Self.me, wrapped: [5001], cwd: { _ in nil })
        #expect(!work.contains { $0.pid == 5001 || $0.pid == 5002 || $0.pid == 31300 })
    }

    @Test func aGateJobWhoseAgentEndedStillHasItsRowAtOnce() throws {
        // `run_job` runs in its own session: once the MCP server exits, the client hangs under launchd. And a gate job
        // is never a quick check: it is listed from the first read, so Pause and Stop exist from the start.
        let now = Date(timeIntervalSince1970: 1_000_000)
        var job = Self.row(401, 400, "/opt/homebrew/bin/python3")
        job.started = now.addingTimeInterval(-1)
        let rows = Self.tree + [Self.row(400, 1, Self.steinra), job]
        let work = ActiveWork.find(rows, previous: [:], interval: 0, myUID: Self.me, now: now, cwd: { _ in nil })
        let row = try #require(work.first { $0.pid == 401 })
        #expect(row.detail == "" && row.viaGate && row.session == nil)
    }

    @Test func aGateJobStartedInsideAnotherIsARowOfItsOwnAndOutOfTheOuterTree() throws {
        // `steinra run -- pipeline.sh` whose step runs `steinra run -- blender …` (Fable review, round 2).
        let rows = Self.tree + [Self.row(800, 87768, Self.steinra), Self.row(801, 800, "/bin/bash"),
                                Self.row(802, 801, Self.steinra),
                                Self.row(803, 802, "/Applications/Blender.app/Contents/MacOS/Blender", cpu: 600)]
        let work = ActiveWork.find(rows, previous: Self.before.merging([803: 580 * Self.s]) { a, _ in a }, interval: 5,
                                   myUID: Self.me, gateNames: [801: "pipeline", 803: "step-blender"], cwd: { _ in nil })
        let outer = try #require(work.first { $0.pid == 801 })
        let inner = try #require(work.first { $0.pid == 803 })
        #expect(outer.kind == .command && outer.name == "pipeline" && outer.treePIDs == [801])
        #expect(inner.kind == .render && inner.name == "step-blender" && inner.viaGate)
        // The row's tree is exactly what its Pause and Stop reach.
        for job in [outer, inner] {
            let others = Set(work.map(\.pid)).subtracting([job.pid])
            let reached = ProcessTree.members(of: job.pid, rows: rows, myUID: Self.me, otherRoots: others, never: [])
            #expect(Set(job.treePIDs) == Set(reached.map(\.pid)))
        }
    }

    @Test func aGateJobUnderARenderRunWrapperKeepsItsOwnRow() throws {
        // `render-run.sh run -- steinra run -- blender …`: render-run's Pause stops at the client, so the job needs its row.
        let rows = Self.tree + [Self.row(5101, 87768, "/bin/bash"), Self.row(5102, 5101, Self.steinra),
                                Self.row(5103, 5102, "/Applications/Blender.app/Contents/MacOS/Blender", cpu: 600)]
        let work = ActiveWork.find(rows, previous: Self.before.merging([5103: 580 * Self.s]) { a, _ in a }, interval: 5,
                                   myUID: Self.me, wrapped: [5101], cwd: { _ in nil })
        let job = try #require(work.first { $0.pid == 5103 })
        #expect(job.kind == .render && job.viaGate && !job.joinsOrder)
        #expect(!work.contains { $0.pid == 5101 || $0.pid == 5102 })
        #expect(job.wrapper == 5101, "one render, one row of My jobs' card (`JobCardsTests`)")
    }

    @Test func aRowKeepsItsIdentityWhenItsKindFlips() {
        var job = WorkItem(kind: .command, name: "x", detail: "", cpuPercent: nil, bytes: 0, started: nil, pid: 7, viaGate: true)
        let before = job.id
        job.kind = .render
        #expect(job.id == before)
        job.started = Date(timeIntervalSince1970: 5)
        #expect(job.id != before, "a new process with the pid is another row")
    }

    @Test func theClientsOwnOpenHelperIsNotAJob() {
        let rows = Self.tree + [Self.row(950, 87768, Self.steinra), Self.row(951, 950, "/usr/bin/open")]
        #expect(!Self.find(rows).contains { $0.pid == 951 || $0.pid == 950 })
        #expect(!ActiveWork.startedByGate(951, rows: rows))
    }

    @Test func renderRunStartedByTheGateIsTheGatesFromTheFirstRead() {
        let rows = Self.tree + [Self.row(5101, 87768, Self.steinra), Self.row(5102, 5101, "/bin/bash")]
        #expect(ActiveWork.startedByGate(5102, rows: rows))
        #expect(!ActiveWork.startedByGate(87770, rows: rows), "a bash a session's shell started is not the gate's")
        #expect(!ActiveWork.startedByGate(4242, rows: rows), "an unknown pid is not the gate's")
    }

    /// A row that showed a render keeps its section while it lives, but the gate is told a render runs only while one does
    /// (T148 N3: a script that ran ffmpeg 15 s and then trained two hours held GPU jobs to the beside-a-render limit).
    @Test func aRowThatShowedARenderStaysInItsSectionButOnlyARunningRenderCounts() throws {
        let gate = [Self.row(7000, 87768, Self.steinra), Self.row(7001, 7000, "/bin/bash")]
        let ffmpeg = Self.row(7002, 7001, "/opt/homebrew/bin/ffmpeg"), python = Self.row(7003, 7001, "/opt/homebrew/bin/python3")
        func look(_ extra: [ProcessRow], last: [WorkItem]) -> [WorkItem] {
            ActiveWork.find(Self.tree.filter { $0.pid != 87774 } + gate + extra, previous: Self.before, interval: 5, myUID: Self.me,
                            last: last, cwd: { _ in nil })
        }
        let first = look([ffmpeg], last: [])
        #expect(first.first { $0.pid == 7001 }?.kind == .render && ActiveWork.renderRunning(first, renderRunPIDs: []) { _ in false })
        let between = look([python], last: first), job = try #require(between.first { $0.pid == 7001 })
        #expect(job.kind == .render && job.isBetweenRenders && job.id == first.first { $0.pid == 7001 }?.id)
        #expect(!ActiveWork.renderRunning(between, renderRunPIDs: []) { _ in false })
        #expect(!SessionActivity.busySessions(between).contains(11211), "an idle step does not keep its session working")
        #expect(look([ffmpeg], last: between).first { $0.pid == 7001 }?.isBetweenRenders == false)
        #expect(look([python], last: []).first { $0.pid == 7001 }?.kind == .command, "forgotten with its row")
        #expect(between.first { $0.pid == 42950 }?.kind == .command, "a plain command is never changed")
    }

    @Test func renderRunInsideAScriptTheGateStartedIsTheGates() {
        // `steinra run -- pipeline.sh` → the script's bash → render-run's bash.
        let rows = Self.tree + [Self.row(5201, 87768, Self.steinra), Self.row(5202, 5201, "/bin/bash"),
                                Self.row(5203, 5202, "/bin/bash")]
        #expect(ActiveWork.startedByGate(5203, rows: rows))
        #expect(!ActiveWork.startedByGate(5201, rows: rows), "the client itself is not a job")
    }

    // MARK: - Every agent's commands (owner, 2026-11-17: "every AI agent … will be seen from here")

    static func commands(_ extra: [ProcessRow]) -> [WorkItem] {
        find(tree + extra, previous: [:], interval: 0).filter { $0.kind == .command }
    }

    @Test func aCommandAntigravitysAgentStartedIsListedUnderAntigravity() throws {
        // Measured: Antigravity → its language_server (which also runs `steinra mcp`) → a shell → the command.
        let rows = [Self.row(83898, 1, "/Applications/Antigravity.app/Contents/MacOS/Antigravity"),
                    Self.row(84311, 83898, "/Applications/Antigravity.app/Contents/Resources/bin/language_server"),
                    Self.row(85000, 84311, "/bin/zsh"), Self.row(85001, 85000, "/opt/homebrew/bin/python3")]
        let job = try #require(Self.commands(rows).first { $0.pid == 85001 })
        #expect(job.detail == "Antigravity" && job.session == nil && job.joinsOrder && job.byAppOrAgent)
    }

    @Test func anEditorsTerminalCommandIsListedUnderTheEditor() throws {
        let helper = "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)"
        let rows = [Self.row(86000, 1, "/Applications/Visual Studio Code.app/Contents/MacOS/Electron"),
                    Self.row(86001, 86000, helper), Self.row(86002, 86001, "/bin/zsh"),
                    Self.row(86003, 86002, "/opt/homebrew/bin/node")]
        #expect(Self.commands(rows).first { $0.pid == 86003 }?.detail == "Visual Studio Code")
    }

    @Test func aCommandACLIAgentStartedIsListedUnderTheAgentsName() throws {
        // An agent run by launchd, with no app and no terminal above it.
        let rows = [Self.row(87000, 1, "/Users/o/.local/bin/hermes"), Self.row(87001, 87000, "/bin/bash"),
                    Self.row(87002, 87001, "/opt/homebrew/bin/python3")]
        #expect(Self.commands(rows).first { $0.pid == 87002 }?.detail == "hermes")
    }

    @Test func macOSsOwnShellsAndSteinrasOwnAreNotJobs() {
        let rows = [Self.row(88000, 1, "/usr/libexec/periodic-wrapper"), Self.row(88001, 88000, "/bin/sh"),
                    Self.row(88002, 88001, "/opt/homebrew/bin/brew"),
                    Self.row(88100, 1, "/Applications/Steinra.app/Contents/MacOS/Steinra"), Self.row(88101, 88100, "/bin/sh"),
                    Self.row(88102, 88101, "/usr/bin/tmutil")]
        #expect(!Self.commands(rows).contains { $0.pid == 88002 || $0.pid == 88102 })
    }

    @Test func aClaudeCodeSessionAboveStillNamesTheCommandNotTheScriptBetween() throws {
        // session → zsh → a Python script → zsh → the command: the session is who the owner talks to.
        let rows = [Self.row(89000, 87768, "/opt/homebrew/bin/python3"), Self.row(89001, 89000, "/bin/zsh"),
                    Self.row(89002, 89001, "/usr/bin/git")]
        // One job: the script's row, and what it runs is inside it (T148).
        let job = try #require(Self.commands(rows).first { $0.pid == 89000 })
        #expect(job.detail == "Claude Code · noodlewhy" && job.session == 11211 && job.treePIDs == [89000, 89001, 89002])
        #expect(!Self.commands(rows).contains { $0.pid == 89002 })
    }

    static func commands(_ extra: [ProcessRow], args: [Int32: [String]]) -> [WorkItem] {
        ActiveWork.find(tree + extra, previous: [:], interval: 0, myUID: me, cwd: { _ in nil }, arguments: { args[$0] })
            .filter { $0.kind == .command }
    }

    @Test func anAgentWrittenInPythonIsNamedByItsScript() throws {
        let rows = [Self.row(87100, 1, "/opt/homebrew/bin/python3.12"), Self.row(87101, 87100, "/bin/zsh"),
                    Self.row(87102, 87101, "/opt/homebrew/bin/rg"),
                    Self.row(87200, 1, "/usr/bin/python3"), Self.row(87201, 87200, "/bin/sh"), Self.row(87202, 87201, "/usr/bin/make"),
                    Self.row(87300, 1, "/opt/homebrew/bin/node"), Self.row(87301, 87300, "/bin/sh"), Self.row(87302, 87301, "/opt/homebrew/bin/git")]
        let work = Self.commands(rows, args: [87100: ["python3.12", "-u", "/Users/o/.local/bin/hermes", "chat"],
                                              87200: ["/usr/bin/python3", "-m", "hermes.cli"],
                                              87300: ["node", "/opt/homebrew/bin/gemini"]])
        #expect(work.first { $0.pid == 87102 }?.detail == "hermes")
        #expect(work.first { $0.pid == 87202 }?.detail == "hermes", "Apple's python running an agent's module")
        #expect(work.first { $0.pid == 87302 }?.detail == "gemini")
        #expect(work.filter { [87102, 87202, 87302].contains($0.pid) }.count == 3)
        let agents = work.filter { [87102, 87202, 87302].contains($0.pid) }
        #expect(agents.allSatisfy { $0.byAppOrAgent })
    }

    @Test func applesInterpreterRunningMacOSsOwnScriptIsNotAStarter() {
        let rows = [Self.row(87400, 1, "/usr/bin/python3"), Self.row(87401, 87400, "/bin/sh"), Self.row(87402, 87401, "/usr/bin/true")]
        #expect(!Self.commands(rows, args: [87400: ["/usr/bin/python3", "/usr/libexec/some-helper.py"]]).contains { $0.pid == 87402 })
    }

    @Test func theNearestAppWinsOverAProgramBetweenItAndTheCommand() throws {
        // Cursor → zsh → npm's node → sh → vite: vite is Cursor's work, not "node"'s.
        let helper = "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper (Plugin).app/Contents/MacOS/Cursor Helper (Plugin)"
        let rows = [Self.row(90000, 1, helper), Self.row(90001, 90000, "/bin/zsh"), Self.row(90002, 90001, "/opt/homebrew/bin/node"),
                    Self.row(90003, 90002, "/bin/sh"), Self.row(90004, 90003, "/Users/o/app/node_modules/.bin/vite")]
        let work = Self.commands(rows)
        #expect(work.first { $0.pid == 90002 }?.detail == "Cursor" && !work.contains { $0.pid == 90004 }, "vite is inside npm's row")
        // Bare programs between Cursor and the command, none of them started by a shell: Cursor is still its starter.
        let bare = [Self.row(90100, 90000, "/Users/o/.local/bin/agent"), Self.row(90101, 90100, "/bin/sh"),
                    Self.row(90102, 90101, "/opt/homebrew/bin/rg")]
        #expect(Self.commands(rows + bare).first { $0.pid == 90102 }?.detail == "Cursor")
    }

    @Test func xcodesToolsAnUnreadablePathAndTheClaudeAppAreNeverStarters() {
        let rows = [Self.row(91001, 1, "/Applications/Antigravity.app/Contents/MacOS/Antigravity"),
                    Self.row(91002, 91001, "/Applications/Xcode.app/Contents/Developer/usr/bin/make"), Self.row(91003, 91002, "/bin/sh"),
                    Self.row(91004, 91003, "/usr/bin/cc"),
                    Self.row(92000, 1, "pid 92000"), Self.row(92001, 92000, "/bin/sh"), Self.row(92002, 92001, "/opt/homebrew/bin/jq"),
                    Self.row(92100, 725, "/bin/sh"), Self.row(92101, 92100, "/opt/homebrew/bin/node")]
        let work = Self.commands(rows)
        #expect(work.first { $0.pid == 91004 }?.detail == "Antigravity", "make inside Xcode.app is not Xcode")
        #expect(!work.contains { $0.pid == 92002 }, "pid 92000 is an unread path, not a name")
        #expect(!work.contains { $0.pid == 92101 }, "the Claude app's own helper stays in its row")
    }

    @Test func aCommandATerminalOrClaudeCodeStartedIsTheOwnersAndJoinsByItself() {
        let work = Self.find()
        #expect(work.first { $0.pid == 42950 }?.byAppOrAgent == false)
        #expect(work.first { $0.pid == 87774 }?.byAppOrAgent == false)
    }

    @Test func aClaudeCodeSessionStartedFromATerminalIsRecognised() {
        // `~/.local/bin/claude` runs as `~/.local/share/claude/versions/2.1.325` (measured 2026-11-17).
        let rows = [Self.row(93000, 42901, "/Users/o/.local/share/claude/versions/2.1.325"), Self.row(93001, 93000, "/bin/zsh"),
                    Self.row(93002, 93001, "/opt/homebrew/bin/python3")]
        let work = ActiveWork.find(Self.tree + rows, previous: [:], interval: 0, myUID: Self.me,
                                   cwd: { $0 == 93000 ? "/Users/o/Desktop/Projects/cairn" : nil })
        #expect(work.first { $0.pid == 93000 }?.kind == .claudeSession)
        #expect(work.first { $0.pid == 93002 }?.detail == "Claude Code · cairn")
    }

    @Test func aScriptIsNamedRightHoweverItsInterpreterWasCalled() {
        func name(_ args: [String]) -> String? {
            ActiveWork.scriptName(args, runner: ActiveWork.runners.contains(args[0]))
        }
        #expect(name(["uv", "run", "agent.py"]) == "agent")
        #expect(name(["uv", "tool", "run", "hermes"]) == "hermes")
        #expect(name(["deno", "run", "-A", "/Users/o/bot/main.ts"]) == "bot")
        #expect(name(["python3", "-c", "import x; x.main()"]) == nil, "inline code has no script to name")
        #expect(name(["node", "-e", "require('x')"]) == nil)
        #expect(name(["python3", "-W", "ignore", "s.py"]) == "s")
        #expect(name(["python3", "-X", "dev", "s.py"]) == "s")
        #expect(name(["node", "--require", "./hook.js", "app.js"]) == "app")
        #expect(name(["ruby", "-I", "lib", "bin/foo"]) == "foo")
        // T228: seen on My jobs, 2026-12-23: a row named by the code of a one-liner. The e of `-pie` is a backup file's ending: what follows is a script.
        for code in [["perl", "-ne", "BEGIN{$|=1} print"], ["perl", "-lane", "print $F[0]"], ["perl", "-0777pe", "s/a/b/"], ["perl", "-nE", "say"], ["perl", "-neprint", "log.txt"], ["perl", "-w", "-pi", "-e", "s/a/b/", "x.txt"],
                     ["ruby", "-ne", "print"], ["ruby", "-lane", "p $F"]] { #expect(name(code) == nil, "\(code)") }
        #expect(name(["perl", "-CSD", "-ne", "print if /é/"]) == nil && name(["perl", "-CS", "bin/fix.pl"]) == "fix" && name(["perl", "-CIOE", "bin/fix.pl"]) == "fix" && name(["perl", "-lCSE", "bin/fix.pl"]) == "fix",
                "the rest of the word is -C's own: perl refuses any other letter there (T235)")
        #expect(name(["perl", "-pie", "bin/fix.pl"]) == "fix" && name(["perl", "-Mstrict", "-Ilib/e", "bin/fix.pl"]) == "fix" && name(["perl", "-w", "bin/gen.pl"]) == "gen")
        #expect(name(["ruby", "-pie", "bin/fix.rb"]) == "fix" && name(["ruby", "-W", "bin/gen.rb"]) == "gen")
        #expect(name(["node", "/opt/homebrew/lib/node_modules/@google/gemini-cli/dist/index.js"]) == "gemini-cli")
        #expect(name(["python3", "/Users/o/agents/coder/__main__.py"]) == "coder")
        #expect(name(["python3"]) == nil, "a REPL")
        // Flags are the interpreter's own (Fable review, round 3).
        #expect(name(["python3", "-I", "agent.py"]) == "agent", "Python's -I takes no value")
        #expect(name(["uv", "run", "--with", "rich", "agent.py"]) == "agent")
        #expect(name(["uv", "run", "-p", "3.12", "agent.py"]) == "agent", "uv's -p is a version, not inline code")
        #expect(name(["uv", "run", "--extra", "dev", "--group", "gpu", "-w", "rich", "train.py"]) == "train" && name(["bun", "run", "-i", "agent.ts"]) == "agent", "uv's flags with a value are uv's alone")
        #expect(name(["uv", "run", "python", "agent.py"]) == "agent")
        #expect(name(["node", "-p", "1+1"]) == nil, "Node's -p is inline code")
        #expect(name(["node", "/opt/homebrew/lib/node_modules/npm/bin/npm-cli.js", "run", "dev"]) == "npm")
    }

    @Test func aCommandUnderAClaudeCodeStartedInsideASessionBelongsToTheOuterSession() throws {
        let rows = [Self.row(95100, 87768, Self.cli), Self.row(95101, 95100, "/bin/zsh"), Self.row(95102, 95101, "/opt/homebrew/bin/rg")]
        let job = try #require(Self.find(Self.tree + rows).first { $0.pid == 95102 })
        #expect(job.session == 11211 && job.detail == "Claude Code · noodlewhy")
    }

    @Test func anInterpreterIsNeverTheAppAndTheClaudeAppsOwnNodeIsNotAStarter() {
        // Homebrew's Python runs from a Python.app: with no script, the Cursor above it is the starter.
        let helper = "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper (Plugin).app/Contents/MacOS/Cursor Helper (Plugin)"
        let python = "/opt/homebrew/Cellar/python@3.12/3.12.14/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python"
        let rows = [Self.row(94001, 1, helper), Self.row(94002, 94001, python),
                    Self.row(94003, 94002, "/bin/sh"), Self.row(94004, 94003, "/opt/homebrew/bin/rg"),
                    Self.row(94100, 725, "/Applications/Claude.app/Contents/Resources/node"), Self.row(94101, 94100, "/bin/sh"),
                    Self.row(94102, 94101, "/opt/homebrew/bin/git")]
        let work = Self.commands(rows, args: [94002: [python], 94100: ["node", "/Users/o/ext/server.js"]])
        #expect(work.first { $0.pid == 94004 }?.detail == "Cursor")
        #expect(!work.contains { $0.pid == 94102 }, "the Claude app's bundled node with a script is still the Claude app's")
    }

    @Test func aClaudeCodeProcessUnderASessionIsNotASessionOfItsOwn() {
        let rows = [Self.row(95000, 11211, Self.cli)]
        #expect(Self.find(Self.tree + rows).filter { $0.kind == .claudeSession }.map(\.pid) == [11211])
    }

    @Test func theOrderAndTheConductorTakeAnAppsCommandOnlyOnceTheOwnerAddsIt() {
        func item(_ pid: Int32, byApp: Bool, kind: WorkItem.Kind = .command, viaGate: Bool = false) -> WorkItem {
            WorkItem(kind: kind, name: "x", detail: "", cpuPercent: nil, bytes: 0, started: nil, pid: pid,
                     viaGate: viaGate, byAppOrAgent: byApp)
        }
        let work = [item(1, byApp: false), item(2, byApp: true), item(3, byApp: true), item(4, byApp: false, kind: .claudeSession),
                    item(5, byApp: false, viaGate: true)]
        let inOrder: Set<Int32> = [3]
        #expect(ActiveWork.autoManaged(work) { inOrder.contains($0.pid) }.map(\.pid) == [1, 3])
    }

    @Test func aCommandAShellStartedStillJoinsTheOrder() throws {
        let job = try #require(Self.find().first { $0.pid == 42950 })
        #expect(!job.viaGate && job.joinsOrder)
    }

    @Test func aParentLoopDoesNotHang() {
        let rows = [Self.row(10, 11, "/bin/zsh"), Self.row(11, 10, "/bin/zsh"), Self.row(12, 10, "/usr/bin/top")]
        #expect(Self.find(rows, previous: [:], interval: 0).isEmpty)
    }

    /// T37: the gate's stricter GPU limit holds while a render runs — one nobody queued (the history session's
    /// `ue.sh … render` at 307 % CPU, Gatherfall's report 2026-11-17) or render-run's — and not for a paused one.
    @Test func aRenderRunsUnlessEveryRenderIsPaused() {
        func item(_ kind: WorkItem.Kind, _ pid: Int32, paused: Bool = false) -> WorkItem {
            WorkItem(kind: kind, name: "x", detail: "", cpuPercent: 300, bytes: 0, started: nil, pid: pid, isPaused: paused)
        }
        let none: (Int32) -> Bool = { _ in false }
        #expect(ActiveWork.renderRunning([item(.render, 1)], renderRunPIDs: [], paused: none))
        #expect(!ActiveWork.renderRunning([item(.command, 2), item(.claudeSession, 3)], renderRunPIDs: [], paused: none))
        #expect(!ActiveWork.renderRunning([item(.render, 1, paused: true)], renderRunPIDs: [], paused: none))
        #expect(!ActiveWork.renderRunning([item(.render, 1)], renderRunPIDs: [], paused: { $0 == 1 }))
        #expect(ActiveWork.renderRunning([], renderRunPIDs: [9], paused: none))
        #expect(!ActiveWork.renderRunning([], renderRunPIDs: [9], paused: { $0 == 9 }))
        // The real tree: the session's Blender at 473 % is a render; the idle one beside it is not counted twice.
        let found = Self.find()
        #expect(ActiveWork.renderRunning(found, renderRunPIDs: [], paused: none))
    }

    /// Noodlewhy, 2026-11-28: render-run's `c2_split_1440` (marked running) wraps `ue.sh … render`, which waits at the
    /// gate in `steinra run`. The tree as `ps` showed it: that render is only waiting, so no render runs and the waiting
    /// job is held to the idle limit, not to the beside-a-render one against itself.
    @Test func aRenderWaitingAtTheGateIsNotARunningRender() {
        let none: (Int32) -> Bool = { _ in false }
        let waitingTree = [
            Self.row(21673, 1, "/bin/bash"),                       // render-run.sh run … -- ./ue.sh render
            Self.row(21735, 21673, "/bin/bash"),                   // ue.sh
            Self.row(21783, 21735, "/bin/bash"),                   // ue.sh
            Self.row(21794, 21783, "/Users/me/.local/bin/steinra"), // steinra run --gpu -- UnrealEditor …
        ]
        let waiting = ActiveWork.waitingAtGate(waitingTree)
        #expect(waiting.contains(21673))
        #expect(!ActiveWork.renderRunning([], renderRunPIDs: [21673], waiting: waiting, paused: none))
        // `steinra run` starting Steinra through `open` has not been granted yet either.
        let opening = waitingTree + [Self.row(21800, 21794, "/usr/bin/open")]
        #expect(!ActiveWork.renderRunning([], renderRunPIDs: [21673], waiting: ActiveWork.waitingAtGate(opening), paused: none))
        // Granted: the client's child is the render, so render-run's render runs and the stricter limit holds.
        let granted = waitingTree + [Self.row(21900, 21794, "/Users/Shared/Epic Games/UE_5.8/UnrealEditor")]
        #expect(ActiveWork.waitingAtGate(granted).isEmpty)
        #expect(ActiveWork.renderRunning([], renderRunPIDs: [21673], waiting: ActiveWork.waitingAtGate(granted), paused: none))
    }

    // MARK: - T143 (2026-12-18): what the owner's My jobs showed during noodlewhy's export

    static let hookPython = "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python"

    @Test func claudeCodesDeadlineHookIsNotAJobButTheCommandItWrapsIs() throws {
        // Measured: session → zsh → Python -I ~/.claude/hooks/bg_guard.py → bash -c → Blender, which read as "Python".
        let rows = [Self.row(21977, 87768, Self.hookPython), Self.row(21978, 21977, "/bin/bash"),
                    Self.row(21979, 21978, "/opt/homebrew/bin/ffmpeg", mb: 480)]
        let args: [Int32: [String]] = [21977: [Self.hookPython, "-I", "/Users/o/.claude/hooks/bg_guard.py", "--", "x"]]
        let work = ActiveWork.find(Self.tree + rows, previous: [:], interval: 0, myUID: Self.me, home: "/Users/o",
                                   cwd: { _ in nil }, arguments: { args[$0] })
        #expect(!work.contains { $0.pid == 21977 }, "the hook is the session's machinery")
        #expect(work.contains { $0.pid == 21979 }, "the job it guards keeps its row")
    }

    @Test func aHookThatExecdItsCommandLeavesTheCommandsRowAndAProjectsScriptStaysListed() throws {
        // Measured T144: bg_guard's bash exec'd `python -m http.server`, so the server is bg_guard's child, shown as "bg_guard".
        let guarded = [Self.row(22243, 87768, Self.hookPython), Self.row(22244, 22243, Self.hookPython, mb: 14)]
        // A project's worktree has a `.claude` folder too: its script is a real job.
        let project = [Self.row(23000, 87768, "/opt/homebrew/bin/python3"), Self.row(23001, 23000, "/bin/zsh")]
        let args: [Int32: [String]] = [22243: [Self.hookPython, "-I", "/Users/o/.claude/hooks/bg_guard.py", "--", "x"],
                                       22244: [Self.hookPython, "-m", "http.server", "8765"],
                                       23000: ["python3", "/Users/o/Desktop/Projects/n/.claude/worktrees/w/export.py"]]
        let work = ActiveWork.find(Self.tree + guarded + project, previous: [:], interval: 0, myUID: Self.me, home: "/Users/o",
                                   cwd: { _ in nil }, arguments: { args[$0] }).filter { $0.kind == .command }
        #expect(!work.contains { $0.pid == 22243 })
        #expect(work.first { $0.pid == 22244 }?.name == "http")
        #expect(work.contains { $0.pid == 23000 })
    }

    @Test func heavyRunsPythonHoldingAReservationIsItsJobsRow() throws {
        let heavy = [Self.row(22202, 87768, Self.hookPython), Self.row(22210, 22202, "/opt/homebrew/bin/ollama", mb: 6000)]
        let args: [Int32: [String]] = [22202: [Self.hookPython, "-I", "/Users/o/.claude/hooks/heavy_run.py", "run"]]
        let work = ActiveWork.find(Self.tree + heavy, previous: [:], interval: 0, myUID: Self.me, heavyNames: [22202: "llm"],
                                   home: "/Users/o", cwd: { _ in nil }, arguments: { args[$0] }).filter { $0.kind == .command }
        #expect(work.map(\.pid).filter { [22202, 22210].contains($0) } == [22202])
        #expect(work.first { $0.pid == 22202 }?.name == "llm")
    }

    @Test func aHeavyRunJobIsOneRowNamedByHeavyRunAndItsReservationIsNotShownAgain() throws {
        // `steinra run --ram 6 -- heavy-run.sh run --name nw-a3_lumi-export -- Blender`, from a client that sent the
        // gate "heavy-run.sh"; heavy-run reserved under its own pid 22202.
        let rows = Self.tree + [Self.row(22164, 87768, Self.steinra), Self.row(22202, 22164, Self.hookPython, cpu: 1),
                                Self.row(22210, 22202, "/Applications/Blender.app/Contents/MacOS/Blender", cpu: 600, mb: 5400)]
        let work = ActiveWork.find(rows, previous: Self.before.merging([22202: 1 * Self.s, 22210: 580 * Self.s]) { a, _ in a },
                                   interval: 5, myUID: Self.me, gateNames: [22202: "heavy-run.sh"],
                                   heavyNames: [22202: "nw-a3_lumi-export"], cwd: { _ in nil })
        let job = try #require(work.first { $0.pid == 22202 })
        #expect(job.name == "nw-a3_lumi-export" && job.kind == .render && job.viaGate)
        let reserved = try #require(Reservation(json: ["pid": 22202, "name": "nw-a3_lumi-export", "need_gb": 9.4, "used_gb": 2.7]))
        let elsewhere = try #require(Reservation(json: ["pid": 99999, "name": "other", "need_gb": 4, "used_gb": 1]))
        #expect(ActiveWork.unlisted([reserved, elsewhere], work: work) == [elsewhere],
                "held by a row: shown on that row; held by none: its own row")
    }

    @Test func aHeavyRunJobAShellStartedIsNamedByHeavyRunToo() throws {
        let rows = [Self.row(24000, 87768, Self.hookPython), Self.row(24001, 24000, "/opt/homebrew/bin/ollama")]
        let work = ActiveWork.find(Self.tree + rows, previous: [:], interval: 0, myUID: Self.me,
                                   heavyNames: [24000: "llm-batch"], cwd: { _ in nil })
        #expect(work.first { $0.pid == 24000 }?.name == "llm-batch")
    }

    // MARK: - T144 (2026-12-18): four more misreads seen on the owner's page

    @Test func aShortFFmpegCallIsNoRenderUntilItLastsAsLongAsACommand() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var young = Self.row(25000, 87770, "/opt/homebrew/bin/ffmpeg"), old = Self.row(25001, 87770, "/opt/homebrew/bin/ffmpeg")
        var paused = Self.row(25002, 87770, "/opt/homebrew/bin/ffmpeg")
        young.started = now.addingTimeInterval(-1)
        old.started = now.addingTimeInterval(-ActiveWork.minCommandAge)
        paused.started = now.addingTimeInterval(-1)
        paused.isStopped = true
        let renders = ActiveWork.find(Self.tree + [young, old, paused], previous: [:], interval: 0, myUID: Self.me, now: now,
                                      cwd: { _ in nil }).filter { $0.kind == .render }.map(\.pid)
        #expect(!renders.contains(25000), "a script's 0 s ffmpeg call: no render row, and the gate hears of no render")
        #expect(renders.contains(25001) && renders.contains(25002), "a lasting one and a paused one are renders")
    }

    @Test func aTimeoutWrapperIsNoRowAndTheScriptUnderItIsNamedByItsScript() throws {
        // Measured: session → zsh → `timeout 580 python3 tools/anim/trigger_finger.py ...`, shown as "timeout" or not at all.
        let rows = [Self.row(26000, 87768, "/opt/homebrew/bin/gtimeout"), Self.row(26001, 26000, "/opt/homebrew/bin/python3", cpu: 30)]
        let args: [Int32: [String]] = [26001: ["python3", "tools/anim/trigger_finger.py", "hold.json"]]
        let work = Self.commands(rows, args: args)
        #expect(!work.contains { $0.pid == 26000 })
        let job = try #require(work.first { $0.pid == 26001 })
        #expect(job.name == "trigger_finger", "the script, as the starter is named, not \"python3\"")
    }

    @Test func aPipelineIsOneRowNamedByTheCommandThatWorksAndCarryingTheRest() throws {
        // `python3 make.py 2>&1 | tail -15` under a session's `zsh -c`: one process group, both children of the shell.
        var py = Self.row(27001, 87768, "/opt/homebrew/bin/python3", cpu: 40, mb: 14)
        var tail = Self.row(27002, 87768, "/usr/bin/tail", cpu: 0, mb: 1)
        py.pgid = 87768; tail.pgid = 87768
        let work = Self.commands([py, tail], args: [27001: ["python3", "make.py"]])
        #expect(!work.contains { $0.pid == 27002 }, "the tail is not a job of its own")
        let job = try #require(work.first { $0.pid == 27001 })
        #expect(job.name == "make" && job.pipeline == [27002] && job.bytes == 15 << 20)
    }

    @Test func twoJobsOfATerminalTabOrOfUnreadGroupsStayTwoRows() {
        // A shell with job control gives each job its own group: `a &` and `b` in one tab are two jobs.
        var a = Self.row(28001, 42901, "/opt/homebrew/bin/node", cpu: 5), b = Self.row(28002, 42901, "/opt/homebrew/bin/ruby", cpu: 1)
        a.pgid = 28001; b.pgid = 28002
        let unreadA = Self.row(28101, 42901, "/opt/homebrew/bin/deno"), unreadB = Self.row(28102, 42901, "/usr/bin/tail")
        let pids = Set(Self.commands([a, b, unreadA, unreadB]).map(\.pid))
        #expect(pids.isSuperset(of: [28001, 28002, 28101, 28102]))
    }

    @Test func pauseAndStopOnAPipelineRowReachEveryCommandInIt() {
        let rows = [Self.row(29000, 1, "/bin/zsh"), Self.row(29001, 29000, "/opt/homebrew/bin/python3"),
                    Self.row(29003, 29001, "/opt/homebrew/bin/ffmpeg"), Self.row(29002, 29000, "/usr/bin/tail")]
        let pids = ProcessTree.members(of: 29001, pipeline: [29002], rows: rows, myUID: Self.me, otherRoots: [], never: [])
            .map(\.pid)
        #expect(pids == [29001, 29003, 29002])
        #expect(ProcessTree.members(of: 29999, pipeline: [29002], rows: rows, myUID: Self.me, otherRoots: [], never: []).isEmpty,
                "an ended lead takes nothing with it")
    }

    // MARK: - T146 (2026-12-18): a script's render is one row

    @Test func aRenderAScriptStartedIsTheScriptsRowARenderAndNotASecondJob() throws {
        // Measured: session → zsh → `python3 drift_preview.py` (command) → ffmpeg (render): two rows, two jobs.
        var script = Self.row(31001, 87768, "/opt/homebrew/bin/python3", cpu: 50, mb: 200)
        var ffmpeg = Self.row(31002, 31001, "/opt/homebrew/bin/ffmpeg", cpu: 10, mb: 570)
        let now = Date(timeIntervalSince1970: 1_000_000)
        script.started = now.addingTimeInterval(-60); ffmpeg.started = now.addingTimeInterval(-50)
        let work = ActiveWork.find(Self.tree + [script, ffmpeg], previous: [:], interval: 0, myUID: Self.me, now: now,
                                   cwd: { _ in nil }, arguments: { $0 == 31001 ? ["python3", "drift_preview.py"] : nil })
        #expect(!work.contains { $0.pid == 31002 }, "ffmpeg is inside the script's row")
        let job = try #require(work.first { $0.pid == 31001 })
        #expect(job.kind == .render && job.name == "drift_preview" && job.bytes == 770 << 20)
        #expect(ProcessTree.members(of: 31001, rows: Self.tree + [script, ffmpeg], myUID: Self.me,
                                    otherRoots: Set(work.map(\.pid)).subtracting([31001]), never: []).map(\.pid) == [31001, 31002],
                "Pause and Stop on the script reach ffmpeg")
    }

    @Test func aRenderWithNoListedCommandAboveKeepsItsOwnRow() {
        // session → zsh → bash chk.sh → Blender (the tree's own): bash is a shell, so Blender is the job.
        #expect(Self.find().contains { $0.pid == 87774 && $0.kind == .render })
        // A young script (under 10 s) is no command yet: its ffmpeg is listed alone meanwhile.
        let now = Date(timeIntervalSince1970: 1_000_000)
        var script = Self.row(32001, 87768, "/opt/homebrew/bin/python3"), ffmpeg = Self.row(32002, 32001, "/opt/homebrew/bin/ffmpeg")
        script.started = now.addingTimeInterval(-3); ffmpeg.started = now.addingTimeInterval(-20)
        let work = ActiveWork.find(Self.tree + [script, ffmpeg], previous: [:], interval: 0, myUID: Self.me, now: now, cwd: { _ in nil })
        #expect(work.contains { $0.pid == 32002 && $0.kind == .render } && !work.contains { $0.pid == 32001 })
    }

    // MARK: - T148 (2026-12-19): the owner's "look again for bugs in My jobs"

    static let now = Date(timeIntervalSince1970: 1_000_000)
    static func old(_ r: ProcessRow, _ age: TimeInterval = 600, pgid: Int32 = 0) -> ProcessRow {
        var r = r
        r.started = now.addingTimeInterval(-age)
        r.pgid = pgid
        return r
    }
    static let blender = "/Applications/Blender.app/Contents/MacOS/Blender"

    /// AW1: `zsh -c "blender -b x.blend | tail -20"` was a render row and a "tail" job that joined the run order.
    @Test func aPipelineARenderLeadsIsOneRow() throws {
        let rows = [Self.old(Self.row(33001, 87768, Self.blender, cpu: 600, mb: 2000), pgid: 87768),
                    Self.old(Self.row(33002, 87768, "/usr/bin/tail", mb: 1), pgid: 87768)]
        let work = ActiveWork.find(Self.tree + rows, previous: [33001: 580 * Self.s], interval: 5, myUID: Self.me, now: Self.now,
                                   pipes: { [33001: PipeEnds(input: nil, output: 9), 33002: PipeEnds(input: 9, output: nil)][$0] }, cwd: { _ in nil })
        let job = try #require(work.first { $0.pid == 33001 })
        #expect(job.kind == .render && job.pipeline == [33002] && job.bytes == 2001 << 20)
        #expect(!work.contains { $0.pid == 33002 })
    }

    /// N4: two jobs of one script share shell and process group as a pipeline does; only the pipe tells them apart.
    @Test func twoJobsOfOneScriptAreTwoRowsAndAPipelineOfThreeIsOne() {
        let names = ["python3", "tee", "tail", "node"]
        let rows = names.enumerated().map { i, n in
            Self.old(Self.row(Int32(33101 + i), 87768, "/opt/homebrew/bin/" + n, cpu: UInt64(9 - i)), pgid: 87768)
        }
        // python3 | tee | tail, and node & on its own
        let ends: [Int32: PipeEnds] = [33101: .init(input: nil, output: 7), 33102: .init(input: 7, output: 8),
                                       33103: .init(input: 8, output: nil), 33104: .init(input: nil, output: nil)]
        func look(_ pipes: @escaping (Int32) -> PipeEnds?) -> [Int32: [Int32]] {
            let work = ActiveWork.find(Self.tree + rows, previous: [:], interval: 0, myUID: Self.me, now: Self.now, pipes: pipes, cwd: { _ in nil })
            return Dictionary(uniqueKeysWithValues: work.filter { (33101...33104).contains($0.pid) }.map { ($0.pid, $0.pipeline) })
        }
        #expect(look { ends[$0] } == [33101: [33102, 33103], 33104: []])
        #expect(look { _ in nil } == [33101: [33102, 33103, 33104]], "unread pipes: together, as before")
    }

    /// Seen live on 2026-12-19: `bash tests/run.sh | tail -1 | grep -q …` and a `tee` of its errors stood as two jobs.
    @Test func whatOnlyPassesAScriptsOutputOnIsNoJob() {
        let rows = [Self.old(Self.row(33150, 87768, "/usr/bin/tail", mb: 1), pgid: 87768), Self.old(Self.row(33151, 87768, "/usr/bin/grep", mb: 1), pgid: 87768),
                    Self.old(Self.row(33152, 87770, "/usr/bin/tee", mb: 1), pgid: 87768), Self.old(Self.row(33153, 42901, "/usr/bin/tail", mb: 1), pgid: 33153)]
        let ends: [Int32: PipeEnds] = [33150: .init(input: 5, output: 6), 33151: .init(input: 6, output: nil),
                                       33152: .init(input: 4, output: nil), 33153: .init(input: nil, output: nil)]
        let pids = ActiveWork.find(Self.tree + rows, previous: [:], interval: 0, myUID: Self.me, now: Self.now,
                                   pipes: { ends[$0] }, cwd: { _ in nil }).map(\.pid)
        #expect(!pids.contains { (33150...33153).contains($0) }, "`tail -f log` reads no pipe and waits")
        // `tail -f log | grep x` waits as well; a `grep` over a folder reads no pipe and is work, and so is a `tail` that keeps a core busy.
        let follow = [Self.old(Self.row(33154, 87768, "/usr/bin/tail", mb: 1), pgid: 87768), Self.old(Self.row(33155, 87768, "/usr/bin/grep", mb: 1), pgid: 87768)]
        func listed(_ rows: [ProcessRow], _ ends: [Int32: PipeEnds], before: [Int32: UInt64] = [:]) -> [Int32] {
            ActiveWork.find(Self.tree + rows, previous: before, interval: before.isEmpty ? 0 : 5, myUID: Self.me, now: Self.now, pipes: { ends[$0] }, cwd: { _ in nil })
                .map(\.pid).filter { (33154...33156).contains($0) }
        }
        #expect(listed(follow, [33154: .init(input: nil, output: 3), 33155: .init(input: 3, output: nil)]).isEmpty)
        #expect(listed([follow[1]], [33155: .init(input: nil, output: nil)]) == [33155])
        #expect(listed([Self.old(Self.row(33156, 87768, "/usr/bin/tail", cpu: 50, mb: 1), pgid: 87768)], [33156: .init(input: nil, output: nil)], before: [33156: 45 * Self.s]) == [33156])
        // `bash gen.sh | sort`: the sort is the work.
        let sort = Self.old(Self.row(33160, 87768, "/usr/bin/sort", cpu: 50, mb: 3000), pgid: 87768)
        #expect(ActiveWork.find(Self.tree + [sort], previous: [33160: 45 * Self.s], interval: 5, myUID: Self.me, now: Self.now,
                                pipes: { _ in .init(input: 5, output: nil) }, cwd: { _ in nil }).contains { $0.pid == 33160 })
    }

    /// AW7: the pipeline's row changed its pid when another of its commands had used more CPU, and the order kept the old one.
    @Test func aPipelineKeepsTheCommandThatStoodForIt() throws {
        func look(_ a: UInt64, _ b: UInt64, last: [WorkItem]) -> [WorkItem] {
            let rows = [Self.old(Self.row(33201, 87768, "/opt/homebrew/bin/python3", cpu: a), pgid: 87768),
                        Self.old(Self.row(33202, 87768, "/opt/homebrew/bin/zstd", cpu: b), pgid: 87768)]
            return ActiveWork.find(Self.tree + rows, previous: [:], interval: 0, myUID: Self.me, now: Self.now, last: last, cwd: { _ in nil })
        }
        let first = look(5, 1, last: [])
        #expect(first.contains { $0.pid == 33201 && $0.pipeline == [33202] })
        #expect(look(6, 60, last: first).contains { $0.pid == 33201 && $0.pipeline == [33202] })
        #expect(look(6, 60, last: []).contains { $0.pid == 33202 }, "first seen: the one that works")
    }

    /// AW3, N7: an editor only standing open is never taken by the order or the conductor by itself, and one opened from
    /// Dock not at all (owner, 2026-12-19); a headless one a shell started is work.
    @Test func anOpenEditorIsNotManagedByItselfAndTheOwnersNever() throws {
        func look(_ ppid: Int32, _ path: String, cpu: UInt64, args: [String]?) -> WorkItem? {
            ActiveWork.find(Self.tree + [Self.old(Self.row(33301, ppid, path, cpu: 100 + cpu))], previous: [33301: 100 * Self.s], interval: 5,
                            myUID: Self.me, now: Self.now, cwd: { _ in nil }, arguments: { $0 == 33301 ? args : nil }).first { $0.pid == 33301 }
        }
        func managed(_ w: WorkItem, added: Bool = false) -> Bool { !ActiveWork.autoManaged([w]) { _ in added }.isEmpty }
        for path in [Self.blender, Self.unreal] {
            let dockBusy = try #require(look(1, path, cpu: 20, args: [path]))
            #expect(dockBusy.kind == .render && !managed(dockBusy) && !managed(dockBusy, added: true) && !dockBusy.joinsOrder)
            #expect(look(1, path, cpu: 0, args: [path]) == nil, "idle from Dock: an open app, not a job")
            let idle = try #require(look(87768, path, cpu: 0, args: [path, "x.blend"]))
            #expect(idle.kind == .command && !managed(idle) && managed(idle, added: true), "an agent's editor for MCP")
            #expect(managed(try #require(look(87768, path, cpu: 20, args: [path, "x.blend"]))), "it renders now")
        }
        #expect(managed(try #require(look(87768, Self.blender, cpu: 0, args: ["blender", "-b", "x.blend"]))))
        let orphan = try #require(look(1, Self.blender, cpu: 20, args: ["blender", "--background", "x.blend"]))
        #expect(!orphan.isOwnersEditor && orphan.joinsOrder, "a headless render is never the owner's window")
        #expect(managed(try #require(look(87768, Self.unreal + "-Cmd", cpu: 0, args: nil))))
    }

    /// AW4: `uv run train.py` showed uv's own 20 MB and 0 %, not the training under it.
    @Test func aCommandsRowCarriesEverythingItStarted() throws {
        let rows = [Self.old(Self.row(33401, 87768, "/opt/homebrew/bin/uv", cpu: 1, mb: 20)),
                    Self.old(Self.row(33402, 33401, "/opt/homebrew/bin/python3", cpu: 50, mb: 6000)),
                    Self.old(Self.row(33403, 33402, "/opt/homebrew/bin/python3", cpu: 25, mb: 500))]
        let work = ActiveWork.find(Self.tree + rows, previous: [33401: 1 * Self.s, 33402: 40 * Self.s, 33403: 20 * Self.s], interval: 5,
                                   myUID: Self.me, now: Self.now, cwd: { _ in nil })
        let job = try #require(work.first { $0.pid == 33401 })
        #expect(job.bytes == 6520 << 20 && abs((job.cpuPercent ?? 0) - 300) < 0.01 && job.treePIDs == [33401, 33402, 33403])
    }

    /// AW5, N5, N6: a job inside a job is one row, and its Pause reaches all of it.
    @Test func whatAListedJobStartedIsInsideItsRow() throws {
        let rows = [
            // npm → sh → vite
            Self.old(Self.row(33501, 87768, "/opt/homebrew/bin/node")), Self.old(Self.row(33502, 33501, "/bin/sh")),
            Self.old(Self.row(33503, 33502, "/opt/homebrew/bin/vite")),
            // Unreal rendering, and the ffmpeg it started
            Self.old(Self.row(33511, 87768, Self.unreal, cpu: 600)), Self.old(Self.row(33512, 33511, "/opt/homebrew/bin/ffmpeg")),
            // an idle Unreal from Dock and the ffmpeg of its render queue: the editor's, however busy it is
            Self.old(Self.row(33521, 1, Self.unreal)), Self.old(Self.row(33522, 33521, "/opt/homebrew/bin/ffmpeg")),
        ]
        let all = Self.tree + rows
        let work = ActiveWork.find(all, previous: [33511: 580 * Self.s, 33521: 1], interval: 5, myUID: Self.me, now: Self.now, cwd: { _ in nil })
            .filter { (33501...33522).contains($0.pid) }
        #expect(Set(work.map(\.pid)) == [33501, 33511, 33521])
        for job in work {
            let others = Set(work.map(\.pid)).subtracting([job.pid])
            let reached = ProcessTree.members(of: job.pid, rows: all, myUID: Self.me, otherRoots: others, never: []).map(\.pid)
            #expect(Set(reached) == Set(job.treePIDs), "the row's numbers are over what its Pause reaches")
        }
        #expect(work.first { $0.pid == 33521 }.map { $0.kind == .render && !$0.joinsOrder } == true)
    }

    /// Seen by `--order-selftest`: Steinra started from a shell is no job, and what runs under it keeps its own rows.
    @Test func steinraStartedFromAShellIsNoJob() {
        let rows = [Self.old(Self.row(33551, 87768, "/Users/o/dist/Steinra.app/Contents/MacOS/Steinra")), Self.old(Self.row(33552, 33551, "/bin/sh")),
                    Self.old(Self.row(33553, 33552, "/usr/bin/tail"))]
        let work = ActiveWork.find(Self.tree + rows, previous: [:], interval: 0, myUID: Self.me, now: Self.now, cwd: { _ in nil })
        #expect(work.map(\.pid).filter { (33551...33553).contains($0) } == [33553])
    }

    /// N1: a command under render-run is render-run's job: listed again, the order could pause half of it.
    @Test func aCommandUnderRenderRunIsNotListedTwice() {
        let rows = [Self.old(Self.row(33601, 87770, "/opt/homebrew/bin/python3", cpu: 5)), Self.old(Self.row(33602, 87770, Self.blender, cpu: 10))]
        let work = ActiveWork.find(Self.tree + rows, previous: Self.before, interval: 5, myUID: Self.me, wrapped: [87770], now: Self.now,
                                   cwd: { _ in nil })
        #expect(!work.contains { [87774, 33601, 33602].contains($0.pid) })
    }

    /// N2, AW9: no percent from an hour-long gap, from a reading that failed (0), or from the process that had the pid before.
    @Test func cpuIsUnknownRatherThanWrong() throws {
        let key = JobKey(pid: 87774, started: nil)
        func cpu(_ rows: [ProcessRow], previous: [Int32: UInt64], interval: Double, last: [WorkItem] = []) -> WorkItem? {
            ActiveWork.find(rows, previous: previous, interval: interval, myUID: Self.me, now: Self.now, last: last, cwd: { _ in nil })
                .first { $0.pid == 87774 }
        }
        #expect(cpu(Self.tree, previous: [87774: 0], interval: 5)?.cpuPercent == nil)
        #expect(cpu(Self.tree, previous: Self.before, interval: 3600)?.cpuPercent == nil)
        let was = WorkItem(kind: .render, name: "Blender", detail: "", cpuPercent: 600, bytes: 0, started: nil, pid: key.pid)
        #expect(cpu(Self.tree, previous: Self.before, interval: 3600, last: [was])?.kind == .render, "its row stays meanwhile")
        var reused = Self.tree
        let i = try #require(reused.firstIndex { $0.pid == 87774 })
        reused[i].started = Self.now.addingTimeInterval(-2)
        #expect(cpu(reused, previous: Self.before, interval: 5)?.cpuPercent == nil)
    }

    /// S3: a render under render-run has no row here, and with no CPU known heat never eased it off.
    @Test func aWrappedRendersCPUIsItsTreesOwn() {
        let use = ActiveWork.use(under: [87770, 4242], rows: Self.tree, previous: Self.before, interval: 5, now: Self.now)
        #expect(use.keys.sorted() == [87770] && abs((use[87770]?.cpuPercent ?? 0) - 473) < 0.01)
        #expect(use[87770]?.bytes == ProcessTree.members(of: 87770, rows: Self.tree, myUID: Self.me, otherRoots: [], never: []).reduce(0) { $0 + $1.footprint })
        // T224: one render-run inside another: the Blender under both is the inner one's.
        let nested = ActiveWork.use(under: [11211, 87770], rows: Self.tree, previous: Self.before, interval: 5, now: Self.now)
        #expect(nested[87770]?.bytes == use[87770]?.bytes && (nested[11211]?.bytes ?? 0) < 1 << 30)
        let late = ActiveWork.use(under: [87770], rows: Self.tree, previous: Self.before, interval: 60, now: Self.now)
        #expect(late[87770]?.cpuPercent == nil && late[87770]?.bytes == use[87770]?.bytes, "its memory is known without a read before")
    }

    @Test func blendersOfAnyNameAndClaudeCodeFromNpmAreRecognised() {
        let rows = [Self.old(Self.row(33701, 87768, "/Applications/Blender 4.5.app/Contents/MacOS/Blender", cpu: 600)),
                    Self.old(Self.row(33711, 42901, "/opt/homebrew/bin/node")), Self.old(Self.row(33712, 33711, "/bin/zsh")),
                    Self.old(Self.row(33713, 33712, "/opt/homebrew/bin/rg"))]
        let args: [Int32: [String]] = [33711: ["node", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js"]]
        let work = ActiveWork.find(Self.tree + rows, previous: [33701: 580 * Self.s], interval: 5, myUID: Self.me, now: Self.now,
                                   cwd: { _ in nil }, arguments: { args[$0] })
        #expect(work.first { $0.pid == 33701 }?.kind == .render)
        #expect(work.first { $0.pid == 33711 }?.kind == .claudeSession && work.first { $0.pid == 33713 }?.session == 33711)
    }

    // The second scan (T192, 2026-12-20).

    /// `timeout 600 python3 gen.py | ffmpeg …`: python's parent is timeout, ffmpeg's the shell.
    @Test func aPipelineWhoseEndsHaveTwoParentsIsOneJob() throws {
        let rows = Self.tree + [Self.old(Self.row(34000, 87768, "/opt/homebrew/bin/gtimeout"), pgid: 34000),
                                Self.old(Self.row(34001, 34000, "/opt/homebrew/bin/python3", cpu: 9), pgid: 34000),
                                Self.old(Self.row(34002, 87768, "/opt/homebrew/bin/ffmpeg", cpu: 5), pgid: 87768),
                                Self.old(Self.row(34003, 87768, "/opt/homebrew/bin/node", cpu: 5), pgid: 87768)]
        let ends: [Int32: PipeEnds] = [34001: PipeEnds(input: nil, output: 7), 34002: PipeEnds(input: 7, output: nil), 34003: PipeEnds(input: nil, output: 8)]
        let work = ActiveWork.find(rows, previous: [:], interval: 5, myUID: Self.me, now: Self.now, pipes: { ends[$0] }, cwd: { _ in nil })
        let mine = work.filter { [34001, 34002, 34003].contains($0.pid) }
        #expect(mine.count == 2, "\(mine.map(\.pid))")
        let job = try #require(mine.first { $0.pid != 34003 })
        #expect(job.kind == .render && Set([job.pid] + job.pipeline) == [34001, 34002])
        // Unread pipes join nothing across two parents.
        let unread = ActiveWork.find(rows, previous: [:], interval: 5, myUID: Self.me, now: Self.now, cwd: { _ in nil })
        #expect(unread.first { $0.pid == 34001 }?.pipeline == [])
    }

    /// Another maker's agent in a Terminal tab was queued and paused like a batch job while he talked to it.
    @Test func anAgentInATerminalTabIsManagedOnlyOnceTheOwnerAddsIt() throws {
        let codex = Self.old(Self.row(34101, 42901, "/opt/homebrew/bin/codex", cpu: 9)), hermes = Self.old(Self.row(34102, 42901, "/opt/homebrew/bin/python3", cpu: 9))
        let batch = Self.old(Self.row(34103, 42901, "/opt/homebrew/bin/python3", cpu: 9)), prompt = Self.old(Self.row(34104, 42901, "/opt/homebrew/bin/python3"))
        let arguments: [Int32: [String]] = [34102: ["python3", "/Users/o/bin/hermes"], 34103: ["python3", "train.py"], 34104: ["python3"]]
        let work = ActiveWork.find(Self.tree + [codex, hermes, batch, prompt], previous: [:], interval: 5, myUID: Self.me, now: Self.now,
                                   atTerminal: { $0 == 34104 }, cwd: { _ in nil }, arguments: { arguments[$0] })
        func managed(_ added: Set<Int32> = []) -> Set<Int32> { Set(ActiveWork.autoManaged(work) { added.contains($0.pid) }.map(\.pid)) }
        #expect(Set(work.map(\.pid)).isSuperset(of: [34101, 34102, 34103]), "all are listed, with their buttons")
        #expect(!work.contains { $0.pid == 34104 }, "a bare prompt is no job")
        #expect(managed().contains(34103) && managed().isDisjoint(with: [34101, 34102]))
        #expect(managed([34101]).contains(34101))
    }

    /// T236: an agent whose name Steinra does not know (`ollama run`), an editor that `git commit` opened: batch jobs by their names, paused in the middle of a talk.
    @Test func aProgramThatReadsTheKeysItselfIsTalkedTo() throws {
        let ollama = Self.row(34201, 42901, "/opt/homebrew/bin/ollama", cpu: 9), git = Self.row(34202, 42901, "/usr/bin/git"), vim = Self.row(34203, 34202, "/usr/bin/vim", cpu: 9)
        let build = Self.row(34204, 42901, "/usr/bin/make", cpu: 9), film = Self.row(34205, 42901, "/opt/homebrew/bin/python3", cpu: 9), ffmpeg = Self.row(34206, 34205, "/opt/homebrew/bin/ffmpeg", cpu: 9)
        let session = Self.row(34207, 87768, "/opt/homebrew/bin/node", cpu: 9), jobs: Set<Int32> = [34201, 34202, 34204, 34205, 34207]
        /// - at: seconds after the first look. - piped: programs whose input is no terminal. - renders: ffmpeg runs under the film's script, for this many seconds.
        func look(_ keys: Set<Int32>, last: [WorkItem] = [], at s: Double, piped: Set<Int32> = [], renders: Double? = 600) -> [WorkItem] {
            let rows = [ollama, git, vim, build, film, session].map { Self.old($0) } + (renders.map { [Self.old(ffmpeg, $0 - s)] } ?? [])
            return ActiveWork.find(Self.tree + rows, previous: [:], interval: 5, myUID: Self.me, now: Self.now + s, last: last, atTerminal: { !piped.contains($0) }, readsKeys: { keys.contains($0) }, cwd: { _ in nil })
        }
        func talks(_ work: [WorkItem]) -> Set<Int32> { Set(work.filter(\.isTalk).map(\.pid)) }
        func managed(_ work: [WorkItem]) -> Set<Int32> { Set(ActiveWork.autoManaged(work) { _ in false }.map(\.pid)).intersection(jobs) }
        let first = look(jobs, at: 0), second = look(jobs.subtracting([34204]), last: first, at: 5)
        #expect(talks(first).isEmpty && managed(first) == jobs, "one look alone says nothing: a build that asked y or n")
        #expect(talks(second) == [34201, 34202] && managed(second) == [34204, 34205, 34207], "ffmpeg's q is no talk, and a session's command has no terminal of his")
        #expect(talks(look(jobs, last: first, at: 5, piped: [34201])) == [34202, 34204], "the reader of a pipe only shares the terminal")
        // ffmpeg may begin between the list and the question, or be gone by then: the script is a film's all the same.
        let short = look([34205], at: 0, renders: 2), after = look([34205], last: short, at: 5, renders: nil)
        #expect(talks(look([34205], last: after, at: 10, renders: nil)).isEmpty)
        // Some agents give the terminal back while they answer; ten minutes later it is a job again.
        let answers = look([], last: second, at: 400), over = look([], last: answers, at: 700)
        #expect(talks(answers) == [34201, 34202] && talks(over).isEmpty && managed(over) == jobs)
        #expect(ActiveWork.autoManaged(second) { $0.pid == 34201 }.contains { $0.pid == 34201 }, "he may add it")
    }

    /// T240: `make chat` starts codex. One ffmpeg under it, or ten minutes in line mode, ended the talk, and the order held it in the middle of an answer.
    @Test func aKnownAgentUnderAWrapperIsTalkedToWhateverItRuns() throws {
        let make = Self.row(34221, 42901, "/usr/bin/make"), codex = Self.row(34222, 34221, "/opt/homebrew/bin/node", cpu: 9), ffmpeg = Self.row(34223, 34222, "/opt/homebrew/bin/ffmpeg", cpu: 9)
        let label = Self.row(34224, 42901, "/opt/homebrew/bin/python3", cpu: 9), gemini = Self.row(34225, 34224, "/opt/homebrew/bin/node", cpu: 9), clip = Self.row(34226, 34224, "/opt/homebrew/bin/ffmpeg", cpu: 9)
        let arguments: [Int32: [String]] = [34222: ["node", "/x/bin/codex"], 34224: ["python3", "label.py"], 34225: ["node", "/x/bin/gemini", "-p", "?"]]
        func look(_ rows: [ProcessRow], keys: Bool, last: [WorkItem], at s: Double) -> [WorkItem] {
            ActiveWork.find(Self.tree + rows.map { Self.old($0) }, previous: [:], interval: 5, myUID: Self.me, now: Self.now + s, last: last, atTerminal: { _ in true },
                            readsKeys: { $0 == 34221 && keys }, cwd: { _ in nil }, arguments: { arguments[$0] })
        }
        func talks(_ work: [WorkItem]) throws -> Bool {
            let row = try #require(work.first { $0.pid == 34221 }), managed = !ActiveWork.autoManaged([row]) { _ in false }.isEmpty
            #expect(row.isTalk != managed)
            return row.isTalk
        }
        var work = look([make, codex], keys: true, last: [], at: 0)
        #expect(try !talks(work), "its name alone begins none")
        let looks: [(Double, [ProcessRow], Bool)] = [(5, [make, codex], true), (10, [make, codex, ffmpeg], true), (15, [make, codex], true), (700, [make, codex], false), (705, [make, codex, ffmpeg], false)]
        for (s, rows, keys) in looks {
            work = look(rows, keys: keys, last: work, at: s)
            #expect(try talks(work), "at \(s) s")
        }
        // Codex starts itself anew: gone for one look, there at the next; the ten minutes count from the last keys.
        let again = look([make, codex], keys: true, last: work, at: 710)
        #expect(try talks(look([make], keys: false, last: again, at: 715)) && talks(look([make], keys: false, last: again, at: 1_300)))
        #expect(try !talks(look([make], keys: false, last: again, at: 710 + 601)), "it is gone: a job again")
        #expect(try !talks(look([make, Self.row(34227, 34221, "/opt/homebrew/bin/ffmpeg", cpu: 9)], keys: true, last: again, at: 715)), "a film make itself cuts once codex is gone")
        // Steinra began while the film ran: the keys count all the same.
        let begun = look([make, codex, ffmpeg], keys: true, last: [], at: 0)
        #expect(try !talks(begun) && talks(look([make, codex, ffmpeg], keys: true, last: begun, at: 5)))
        // Make cut a film itself first: that counts no more once codex runs.
        let own = Self.row(34223, 34221, "/opt/homebrew/bin/ffmpeg", cpu: 9), cut = look([make, own], keys: true, last: look([make, own], keys: true, last: [], at: 0), at: 5)
        #expect(try !talks(cut) && !talks(look([make], keys: true, last: look([make], keys: true, last: cut, at: 10), at: 15)))
        #expect(try talks(look([make, codex], keys: true, last: look([make, codex], keys: true, last: cut, at: 10), at: 15)))
        // A script of his with an agent and a film in it, and nobody at the keys.
        var batch = look([label, gemini, clip], keys: false, last: [], at: 0)
        for s in [5.0, 10, 700] { batch = look([label, gemini, clip], keys: false, last: batch, at: s) }
        let row = try #require(batch.first { $0.pid == 34224 })
        #expect(!row.isTalk && row.runsAgent && !ActiveWork.autoManaged([row]) { _ in false }.isEmpty)
    }

    /// T240: `codex | tee log` is a talk by codex's name; a render in the pipeline ends only one that was told by the keys.
    @Test func aPipelineLedByAnAgentStaysATalk() throws {
        let codex = Self.old(Self.row(34231, 42901, "/opt/homebrew/bin/codex", cpu: 90), pgid: 7), tee = Self.old(Self.row(34232, 42901, "/usr/bin/tee"), pgid: 7)
        let film = Self.old(Self.row(34234, 42901, "/opt/homebrew/bin/python3", cpu: 9), pgid: 7)
        for (other, parent) in [(tee, codex.pid), (film, film.pid)] {
            let work = ActiveWork.find(Self.tree + [codex, other, Self.old(Self.row(34233, parent, "/opt/homebrew/bin/ffmpeg", cpu: 9))], previous: [:], interval: 5, myUID: Self.me, now: Self.now,
                                       pipes: { [codex.pid: PipeEnds(input: nil, output: 9), other.pid: PipeEnds(input: 9, output: nil)][$0] }, atTerminal: { _ in true }, cwd: { _ in nil })
            let line = try #require(work.first { $0.pid == codex.pid })
            #expect(line.pipeline == [other.pid] && line.treePIDs.contains(34233) && line.isTalk && ActiveWork.autoManaged([line]) { _ in false }.isEmpty)
        }
    }

    /// T239: a script of his that calls an agent is no talk, nor is one that runs under `script`, which gives its command a terminal of its own; a pipeline with a render in it is a render.
    @Test func aJobThatOnlyUsesAnAgentOrATerminalStaysAJob() throws {
        let label = Self.row(34211, 42901, "/opt/homebrew/bin/python3", cpu: 9), gemini = Self.row(34212, 34211, "/opt/homebrew/bin/node", cpu: 9)
        let script = Self.row(34213, 42901, "/usr/bin/script"), train = Self.row(34214, 34213, "/opt/homebrew/bin/python3", cpu: 9), claude = Self.row(34215, 34213, Self.cli)
        let work = ActiveWork.find(Self.tree + [label, gemini, script, train, claude].map { Self.old($0) }, previous: [:], interval: 5, myUID: Self.me, now: Self.now, atTerminal: { _ in true }, readsKeys: { $0 == 34213 },
                                   cwd: { _ in nil }, arguments: { [34211: ["python3", "label.py"], 34212: ["node", "/x/bin/gemini", "-p", "?"], 34214: ["python3", "train.py"]][$0] })
        #expect(work.first { $0.pid == 34211 }?.isTalk == false && Set(ActiveWork.autoManaged(work) { _ in false }.map(\.pid)).isSuperset(of: [34211, 34214]))
        #expect(!work.contains { $0.pid == 34213 } && work.first { $0.pid == 34214 }?.detail == "Terminal" && work.first { $0.pid == 34215 }?.kind == .claudeSession)
        let line = [Self.old(Self.row(34216, 42901, "/opt/homebrew/bin/python3", cpu: 90), pgid: 7), Self.old(Self.row(34217, 42901, "/opt/homebrew/bin/ffmpeg", cpu: 9), pgid: 7)]
        func film(_ last: [WorkItem], _ s: Double) throws -> WorkItem {
            try #require(ActiveWork.find(Self.tree + line, previous: [:], interval: 5, myUID: Self.me, now: Self.now + s, last: last, pipes: { [34216: PipeEnds(input: nil, output: 9), 34217: PipeEnds(input: 9, output: nil)][$0] },
                                         atTerminal: { _ in true }, readsKeys: { $0 == 34216 }, cwd: { _ in nil }).first { $0.pid == 34216 })
        }
        let one = try film([], 0), two = try film([one], 5)
        #expect(two.pipeline == [34217] && two.hasRendered && !two.isTalk && !ActiveWork.autoManaged([two]) { _ in false }.isEmpty)
    }

    /// T224: eight chats, and "Stop Claude Code?" for each of them.
    @Test func aChatIsCalledByItsOwnNameInAQuestion() {
        func item(_ kind: WorkItem.Kind, _ detail: String) -> WorkItem { WorkItem(kind: kind, name: "Claude Code", detail: detail, cpuPercent: nil, bytes: 0, started: nil, pid: 1) }
        #expect(item(.claudeSession, "Cairn").called == "Claude Code · Cairn" && item(.claudeSession, "").called == "Claude Code" && item(.command, "Terminal").called == "Claude Code")
    }

    /// T224: heavy-run waited an hour for memory. Its command, the first process it started, tells when the work began; its later looks at the memory do not.
    @Test func aHeavyJobKnowsWhenItsCommandBegan() throws {
        let holder = Self.old(Self.row(34161, 87768, Self.python, cpu: 9), 3_660), command = Self.old(Self.row(34162, 34161, Self.blender, cpu: 9), 60), look = Self.old(Self.row(34163, 34161, "/usr/bin/vm_stat"), 1)
        func hold(_ rows: [ProcessRow]) throws -> HeavyHold? {
            try #require(ActiveWork.find(Self.tree + rows, previous: [:], interval: 5, myUID: Self.me, heavyNames: [34161: "trellis"], now: Self.now, cwd: { _ in nil }).first { $0.pid == 34161 }).heavy
        }
        #expect(try hold([holder, command, look]) == HeavyHold(name: "trellis", began: Self.now.addingTimeInterval(-60)))
        #expect(try hold([holder]) == HeavyHold(name: "trellis", began: nil))
        // render-run around it, under the render's own name; a hold of another name is one of its steps.
        let script = Self.old(Self.row(34160, 1, "/bin/bash"), 4_000), under = Self.old(Self.row(34161, 34160, Self.python), 3_660)
        func runs(_ name: String) -> [Int32: HeavyHold] {
            RenderRuns.read([34160], rows: [script, under, command], work: [], heavyNames: [34161: "trellis"], names: [34160: name], arguments: { _ in nil }).heavy
        }
        #expect(runs("trellis") == [34160: HeavyHold(name: "trellis", began: Self.now.addingTimeInterval(-60))] && runs("film").isEmpty)
    }

    /// `npx @openai/codex` and `uvx aider`: the agent is a child of the program that fetched it, whose row stands for both.
    @Test func anAgentStartedByAPackageRunnerIsHisToo() throws {
        let node = "/opt/homebrew/bin/node", python = "/opt/homebrew/bin/python3"
        let rows = [Self.row(34121, 42901, node), Self.row(34122, 34121, node), Self.row(34123, 34122, "/Users/o/.npm/_npx/1/node_modules/@openai/codex/vendor/codex", cpu: 9),
                    Self.row(34131, 42901, "/opt/homebrew/bin/uvx"), Self.row(34132, 34131, python, cpu: 9), Self.row(34141, 42901, node), Self.row(34142, 34141, node, cpu: 9)].map { Self.old($0) }
        // npm names its process itself: one word, and empty ones after it.
        let arguments: [Int32: [String]] = [34121: ["npm exec @openai/codex", "", ""], 34122: ["node", "/Users/o/.npm/_npx/1/node_modules/.bin/codex"], 34131: ["uvx", "aider"],
                                            34132: ["python", "/Users/o/.cache/uv/x/bin/aider"], 34141: ["npm exec vite", "", ""], 34142: ["node", "/Users/o/web/node_modules/.bin/vite"]]
        let work = ActiveWork.find(Self.tree + rows, previous: [:], interval: 5, myUID: Self.me, now: Self.now, cwd: { _ in nil }, arguments: { arguments[$0] })
        #expect(Set(work.map(\.pid)).isSuperset(of: [34121, 34131, 34141]) && !work.contains { [34122, 34123, 34132, 34142].contains($0.pid) }, "set up: one row each")
        #expect(Set(ActiveWork.autoManaged(work) { _ in false }.map(\.pid)).intersection([34121, 34131, 34141]) == [34141])
        #expect(Set(work.filter(\.isTalk).map(\.pid)) == [34121, 34131], "and the order lets go of a row that had joined before (`RunOrder.letGo`)")
        // npm still fetches it, or waits for "Ok to proceed?": the row joined his order by itself, and the talk that followed was paused (T233).
        for (words, his) in [(["npm exec @openai/codex@latest", "", ""], true), (["node", "/opt/homebrew/bin/npx", "--yes", "@google/gemini-cli"], true), (["npm exec @anthropic-ai/claude-code", "", ""], true),
                             (["npm exec vite", "", ""], false), (["node", "/x/server.js", "codex"], false)] {
            let alone = ActiveWork.find(Self.tree + [Self.old(Self.row(34161, 42901, node))], previous: [:], interval: 5, myUID: Self.me, now: Self.now, cwd: { _ in nil }, arguments: { $0 == 34161 ? words : nil })
            #expect(try #require(alone.first { $0.pid == 34161 }).isTalk == his, "\(words)")
        }
        // The program it was asked for and its packages say so, under the names npm and PyPI have them by.
        for words in [["uvx", "--from", "aider-chat", "aider"], ["bun", "x", "opencode"], ["npm exec opencode-ai", "", ""], ["npm exec @openai/codex exec fix the vite build", "", ""], ["bunx", "@factory/cli@latest"],
                      ["/opt/homebrew/bin/uv", "tool", "uvx", "--python", "3.12", "--from=open-interpreter", "interpreter"], ["uv", "tool", "run", "--with", "x", "aider-chat[browser]==0.86"], ["uv", "run", "aider"],
                      ["node", "/x/lib/node_modules/npm/bin/npx-cli.js", "-p", "@google/gemini-cli", "sh"], ["node", "/x/yarn-4.5.0.cjs", "dlx", "cline"], ["npm exec @github/copilot", "", ""],
                      ["node", "/x/bin/npm", "--loglevel", "error", "exec", "opencode-ai"]] {
            #expect(ActiveWork.fetchesAgent(words), "\(words)")
        }
        // An agent's name behind it is that program's own word: such a job stood outside his order (T235).
        for words in [["npm exec tsx bench.ts gemini", "", ""], ["npm exec eslint src/interpreter", "", ""], ["npm exec vite build apps/copilot", "", ""], ["npm exec vitest run claude", "", ""],
                      ["uv", "run", "train.py", "--model", "x", "qwen"], ["uv", "run", "train.py"], ["uvx", "--with", "aider-chat", "ruff"], ["npm run gemini", "", ""], ["npm install codex", "", ""], ["npm exec", "", ""], ["uvx", "--from"], []] {
            #expect(!ActiveWork.fetchesAgent(words), "\(words)")
        }
        // Under a Claude Code session it is that session's job, managed like its others.
        let inSession = ActiveWork.find(Self.tree + [Self.old(Self.row(34151, 87768, node)), Self.old(Self.row(34152, 34151, node, cpu: 9))], previous: [:], interval: 5, myUID: Self.me,
                                        now: Self.now, cwd: { _ in nil }, arguments: { [34151: ["npm exec codex", ""], 34152: ["node", "/x/bin/codex"]][$0] })
        #expect(ActiveWork.autoManaged(inSession) { _ in false }.contains { $0.pid == 34151 })
    }

    /// `python3 <<EOF`, `python3 < x.py` and `… | python3` have no arguments either, but their program comes from a file or a
    /// pipe: agents run long jobs so, and in 0.1.5 none had a row (T194, seen live 2026-12-20).
    @Test func aPythonFedItsProgramWithoutArgumentsIsAJob() {
        let fed = Self.old(Self.row(34111, 42901, "/opt/homebrew/bin/python3", cpu: 9)), inSession = Self.old(Self.row(34112, 87768, "/opt/homebrew/bin/python3", cpu: 9))
        let work = ActiveWork.find(Self.tree + [fed, inSession], previous: [:], interval: 5, myUID: Self.me, now: Self.now,
                                   cwd: { _ in nil }, arguments: { [34111, 34112].contains($0) ? ["python3"] : nil })
        #expect(Set(work.map(\.pid)).isSuperset(of: [34111, 34112]))
        #expect(Set(ActiveWork.autoManaged(work) { _ in false }.map(\.pid)).isSuperset(of: [34111, 34112]))
    }

    /// render-run's script renders while another of its steps waits at the gate: a render does run.
    @Test func aRenderBesideAWaitingStepIsARunningRender() {
        let script = [Self.row(34201, 1, "/bin/bash"), Self.row(34202, 34201, "/bin/bash"), Self.row(34203, 34202, Self.steinra)]
        #expect(ActiveWork.waitingAtGate(script).contains(34201), "set up")
        let busy = script + [Self.row(34204, 34201, Self.blender)]
        #expect(ActiveWork.renderRunning([], renderRunPIDs: [34201], waiting: ActiveWork.waitingAtGate(busy)) { _ in false })
    }

    /// Stop or Pause on a session stops at render-run's wrapper: its render has a row of its own.
    @Test func aSignalToASessionLeavesARenderRunRenderAlone() {
        let session = JobKey(pid: 11211, started: nil), work = Self.find()
        let roots = ProcessTree.otherRoots(work, wrapped: [87770], than: session)
        let reached = ProcessTree.members(of: 11211, rows: Self.tree, myUID: Self.me, otherRoots: roots, never: []).map(\.pid)
        #expect(reached.contains(87768) && !reached.contains(87770) && !reached.contains(87774))
    }

    @Test func anAgentsMCPServerWaitsForNothing() {
        let rows = [Self.row(1, 0, "/sbin/launchd"), Self.row(40, 1, "/opt/homebrew/bin/hermes"), Self.row(41, 40, Self.steinra)]
        #expect(ActiveWork.waitingAtGate(rows) { _ in ["steinra", "run", "--", "x"] } == [40])
        #expect(ActiveWork.waitingAtGate(rows) { _ in ["steinra", "mcp"] }.isEmpty)
    }

    // The review of T148's own change (2026-12-19).

    @Test func aSignalToASessionLeavesAnotherRowsWholePipelineAlone() {
        let rows = Self.tree + [Self.old(Self.row(33801, 87768, Self.blender, cpu: 600), pgid: 87768),
                                Self.old(Self.row(33802, 87768, "/usr/bin/tail"), pgid: 87768)]
        let work = ActiveWork.find(rows, previous: [33801: 580 * Self.s], interval: 5, myUID: Self.me, now: Self.now, cwd: { _ in nil })
        #expect(work.first { $0.pid == 33801 }?.pipeline == [33802], "set up")
        let session = JobKey(pid: 11211, started: nil)
        let reached = ProcessTree.members(of: 11211, rows: rows, myUID: Self.me,
                                          otherRoots: ProcessTree.otherRoots(work, wrapped: [], than: session), never: []).map(\.pid)
        #expect(reached.contains(87768) && !reached.contains(33801) && !reached.contains(33802))
    }

    @Test func anEditorThatRenderedOnceIsNotManagedAfterAGap() throws {
        let rows = Self.tree + [Self.old(Self.row(33811, 87768, Self.blender, cpu: 100))]
        func look(_ interval: Double, was: UInt64, last: [WorkItem]) -> [WorkItem] {
            ActiveWork.find(rows, previous: [33811: was * Self.s], interval: interval, myUID: Self.me, now: Self.now, last: last, cwd: { _ in nil })
        }
        let rendered = look(5, was: 80, last: []), idle = look(5, was: 100, last: rendered), gap = look(60, was: 100, last: idle)
        for work in [idle, gap] {
            let row = try #require(work.first { $0.pid == 33811 })
            #expect(row.kind == .render && row.isBetweenRenders && row.isOpenEditor)
            #expect(!ActiveWork.autoManaged(work) { _ in false }.contains { $0.pid == 33811 })
        }
    }

    @Test func aSessionInsideAGateJobIsThatJobs() throws {
        let rows = [Self.row(33821, 1, Self.steinra), Self.row(33822, 33821, "/bin/bash"), Self.row(33823, 33822, Self.cli, mb: 400),
                    Self.row(33824, 33823, "/bin/zsh"), Self.row(33825, 33824, Self.blender, cpu: 600, mb: 2000)]
        let work = ActiveWork.find(rows, previous: [33825: 580 * Self.s], interval: 5, myUID: Self.me, now: Self.now, cwd: { _ in nil })
        let job = try #require(work.first { $0.pid == 33822 })
        #expect(work.count == 1 && job.kind == .render && job.treePIDs.count == 4 && job.bytes > 2400 << 20)
    }

    @Test func aRenderCountsThoughItsRowAlsoHoldsAClientWaitingAtTheGate() {
        let rows = [Self.old(Self.row(33831, 87768, "/opt/homebrew/bin/python3")), Self.old(Self.row(33832, 33831, Self.blender, cpu: 600)),
                    Self.old(Self.row(33833, 33831, Self.steinra))]
        let all = Self.tree.filter { $0.pid != 87774 } + rows
        let work = ActiveWork.find(all, previous: [33832: 580 * Self.s], interval: 5, myUID: Self.me, now: Self.now, cwd: { _ in nil })
        #expect(!ActiveWork.waitingAtGate(all).contains(33831), "a wrapper that renders is not only waiting")
        #expect(ActiveWork.renderRunning(work, renderRunPIDs: [], waiting: [33831]) { _ in false })
    }

    @Test func aHeavyRunJobInsideAScriptNamesTheScriptsRow() {
        let rows = [Self.old(Self.row(33841, 87768, "/opt/homebrew/bin/python3")), Self.old(Self.row(33842, 33841, Self.hookPython))]
        let work = ActiveWork.find(Self.tree + rows, previous: [:], interval: 0, myUID: Self.me, heavyNames: [33842: "llm"], now: Self.now,
                                   cwd: { _ in nil }, arguments: { $0 == 33841 ? ["python3", "batch.py"] : nil })
        #expect(work.first { $0.pid == 33841 }?.name == "llm")
    }

    // MARK: - T149 (owner, 2026-12-19): jobs in tmux or screen, and ones left behind by their session

    static func look(_ rows: [ProcessRow], launchd: [Int32: UnderLaunchd] = [:], args: [Int32: [String]] = [:], previous: [Int32: UInt64] = [:],
                     chats: [Int32: String] = [:], folders: [Int32: String] = [:]) -> [WorkItem] {
        ActiveWork.find(tree + rows.map { old($0) }, previous: previous, interval: previous.isEmpty ? 0 : 5, myUID: me, home: "/Users/o",
                        now: now, underLaunchd: { launchd[$0.pid] }, chatName: { chats[$0] }, cwd: { folders[$0] }, arguments: { args[$0] })
    }
    static let python = "/opt/homebrew/Cellar/python@3.14/3.14.2/Frameworks/Python.framework/Versions/3.14/Resources/Python.app/Contents/MacOS/Python"
    static func managed(_ w: WorkItem, added: Bool = false) -> Bool { !ActiveWork.autoManaged([w]) { _ in added }.isEmpty }

    @Test func aJobInTmuxOrScreenIsListedUnderItsName() throws {
        // tmux's server hangs under launchd; screen puts a root `login` between itself and the pane's shell, and
        // Homebrew's runs as screen-5.0.1.
        for (server, name) in [("/opt/homebrew/Cellar/tmux/3.6/bin/tmux", "tmux"), ("/usr/bin/screen", "screen"),
                               ("/opt/homebrew/Cellar/screen/5.0.1/bin/screen-5.0.1", "screen")] {
            let rows = [Self.row(34000, 1, server), Self.row(34007, 34000, "/bin/zsh"), Self.row(34006, 34007, "/usr/bin/tail"), Self.row(34001, 34000, "/usr/bin/login", uid: 0), Self.row(34002, 34001, "/bin/zsh"),
                        Self.row(34003, 34002, "/opt/homebrew/bin/node"), Self.row(34004, 34003, "/bin/sh"),
                        Self.row(34005, 34004, "/Users/o/app/node_modules/.bin/vite")]
            let work = Self.look(rows, launchd: [34000: .detached]).filter { (34000...34007).contains($0.pid) }
            #expect(work.map(\.pid).sorted() == [34003, 34006], "one row per job, none for the server")
            for job in work {
                #expect(job.detail == name && !job.isLeftBehind && job.joinsOrder)
                #expect(!Self.managed(job) && Self.managed(job, added: true))
            }
        }
    }

    /// An editor, a pager or an ssh session in a tab or a pane is the owner's, not a job red memory may freeze.
    @Test func whatTheOwnerSitsInFrontOfIsNoJob() {
        let names = ["vim", "ssh", "less", "htop", "emacs-30.1", "gitstatusd-darwin-arm64", "psql", "lldb", "make"]
        let rows = names.enumerated().map { Self.row(34200 + Int32($0.offset), 42901, "/opt/homebrew/bin/" + $0.element) }
        #expect(Self.look(rows).filter { (34200..<34300).contains($0.pid) }.map(\.name) == ["make"])
    }

    /// tmux wakes what it started itself the moment it stops (measured on tmux 3.7c, 2026-12-19): no Pause and no place in
    /// the order for it, or the order would count a running job as held. macOS's screen starts a `login`, which does not.
    @Test func whatTmuxStartedItselfIsNeverPausedNorOrdered() throws {
        let rows = [Self.row(34100, 1, "/opt/homebrew/bin/tmux"), Self.row(34101, 34100, "/opt/homebrew/bin/node"),
                    Self.row(34102, 34100, Self.cli), Self.row(34103, 34100, "/bin/zsh"), Self.row(34104, 34103, "/opt/homebrew/bin/node"),
                    Self.row(34110, 1, "/usr/bin/screen"), Self.row(34111, 34110, "/usr/bin/login", uid: 0), Self.row(34112, 34111, "/opt/homebrew/bin/node")]
        let work = Self.look(rows)
        func item(_ pid: Int32) throws -> WorkItem { try #require(work.first { $0.pid == pid }) }
        #expect(try item(34101).wokenBy == "tmux" && !item(34101).joinsOrder && !Self.managed(item(34101), added: true))
        #expect(try item(34102).wokenBy == "tmux", "a session started as tmux's own command too")
        for pid: Int32 in [34104, 34112, 42950] { #expect(try item(pid).wokenBy == nil && item(pid).joinsOrder) }
    }

    @Test func aClaudeCodeSessionInTmuxStaysASessionAndNamesItsCommands() {
        let rows = [Self.row(34010, 1, "/opt/homebrew/bin/tmux"), Self.row(34011, 34010, "/bin/zsh"), Self.row(34012, 34011, Self.cli),
                    Self.row(34013, 34012, "/bin/zsh"), Self.row(34014, 34013, "/opt/homebrew/bin/node")]
        let work = Self.look(rows)
        #expect(work.first { $0.pid == 34012 }?.kind == .claudeSession)
        #expect(work.first { $0.pid == 34014 }?.session == 34012)
    }

    @Test func aJobWhoseSessionEndedIsListedAsLeftBehindAndNotManagedByItself() throws {
        // `bash gen.sh` whose session ended, with and without a login session of its own; its Python is the job.
        for said in [UnderLaunchd.leftBehind, .detached] {
            let rows = [Self.row(34020, 1, "/bin/bash"), Self.row(34021, 34020, Self.python), Self.row(34022, 34021, "/opt/homebrew/bin/rg")]
            let job = try #require(Self.look(rows, launchd: [34020: said]).first { $0.pid == 34021 })
            #expect(job.isLeftBehind && job.detail.isEmpty && job.session == nil && job.treePIDs == [34021, 34022])
            #expect(!Self.managed(job) && Self.managed(job, added: true))
        }
        // The deadline hook is machinery, not the name of who started it.
        let guarded = [Self.row(34030, 1, Self.hookPython), Self.row(34031, 34030, "/bin/bash"), Self.row(34032, 34031, "/opt/homebrew/bin/node")]
        let job = try #require(Self.look(guarded, launchd: [34030: .leftBehind],
                                         args: [34030: [Self.hookPython, "/Users/o/.claude/hooks/bg_guard.py"]]).first { $0.pid == 34032 })
        #expect(job.isLeftBehind && job.detail.isEmpty)
    }

    @Test func aJobWhoseShellEndedHangsUnderLaunchdItselfAndIsListed() {
        // `nohup python3 x.py &` from a session's `zsh -c`: the shell ends and launchd is the parent.
        let rows = [Self.row(34040, 1, Self.python), Self.row(34041, 1, "/usr/bin/rsync"), Self.row(34042, 1, "/opt/homebrew/bin/node"),
                    Self.row(34043, 1, "/Applications/Xcode.app/Contents/Developer/usr/bin/make"), Self.row(34044, 34043, "/bin/sh"),
                    Self.row(34045, 34044, "/usr/bin/cc")]
        let work = Self.look(rows, launchd: [34040: .detached, 34041: .leftBehind, 34042: .leftBehind, 34043: .leftBehind])
            .filter { (34040...34045).contains($0.pid) }
        #expect(work.map(\.pid).sorted() == [34040, 34041, 34042, 34043] && work.allSatisfy(\.isLeftBehind))
        #expect(work.first { $0.pid == 34043 }?.treePIDs == [34043, 34044, 34045], "what make runs is inside its row")
    }

    @Test func whatLivesUnderLaunchdByItselfIsNoJob() {
        // Login items and services (launchd's own), programs that made themselves services, apps' helpers, macOS's, an
        // unread path, a wait, and everything launchd gave no answer for.
        let rows = [Self.row(34050, 1, "/bin/sh"), Self.row(34051, 34050, "/opt/homebrew/bin/syncthing"), Self.row(34052, 1, Self.python),
                    Self.row(34053, 1, "/Users/o/.gradle/jdks/17/bin/java"),
                    Self.row(34054, 1, "/Applications/Google Chrome.app/Contents/Frameworks/Helpers/chrome_crashpad_handler"),
                    Self.row(34055, 1, "/usr/libexec/helper"), Self.row(34056, 1, "pid 34056"), Self.row(34057, 1, "/bin/sleep"),
                    Self.row(34058, 1, "/bin/bash"), Self.row(34059, 34058, "/opt/homebrew/bin/node"),
                    Self.row(34060, 1, "/Applications/Cursor.app/Contents/Resources/node"),
                    Self.row(34061, 1, "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/launchd_sim"),
                    Self.row(34062, 1, "/usr/sbin/cron", uid: 0), Self.row(34063, 34062, "/bin/sh"), Self.row(34064, 34063, "/opt/homebrew/bin/node")]
        let left: [Int32: UnderLaunchd] = [34050: .launchdJob, 34052: .launchdJob, 34053: .detached, 34054: .leftBehind, 34055: .leftBehind,
                                           34056: .leftBehind, 34057: .leftBehind, 34060: .leftBehind, 34061: .leftBehind, 34062: .leftBehind]
        #expect(Self.look(rows, launchd: left).filter { (34050...34064).contains($0.pid) }.isEmpty)
    }

    @Test func launchdIsAskedOnlyAboutWhatCouldBeAJob() {
        var asked: [Int32] = []
        let rows = [Self.row(34070, 1, "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"), Self.row(34071, 1, "/usr/libexec/x"),
                    Self.row(34072, 1, "/Applications/Cairn.app/Contents/MacOS/Cairn"), Self.row(34073, 1, "/usr/bin/rsync", uid: 0),
                    Self.row(34074, 1, "/opt/homebrew/bin/node")]
        _ = ActiveWork.find(Self.tree + rows, previous: [:], interval: 0, myUID: Self.me, underLaunchd: { asked.append($0.pid); return nil }, cwd: { _ in nil })
        // 500: the fixture's shell under launchd, whose `sleep` is no command, so nothing asks about it.
        #expect(Set(asked).isSubset(of: [34074, 900]) && asked.contains(34074))
    }

    @Test func aRenderLeftBehindIsTheOwnersToAddAndAnEditorFromDockStaysHis() throws {
        let args: [Int32: [String]] = [34080: ["blender", "-b", "x.blend"], 34081: ["Blender"], 34082: ["Blender"]]
        let rows = [34080, 34081, 34082].map { Self.row($0, 1, Self.blender, cpu: 120) }
        let work = Self.look(rows, launchd: [34080: .detached, 34081: .leftBehind, 34082: .launchdJob], args: args,
                             previous: [34080: 100 * Self.s, 34081: 100 * Self.s, 34082: 100 * Self.s])
        func item(_ pid: Int32) throws -> WorkItem { try #require(work.first { $0.pid == pid }) }
        for pid: Int32 in [34080, 34081] {
            let job = try item(pid)
            #expect(job.kind == .render && job.isLeftBehind && !job.isOwnersEditor && !Self.managed(job) && Self.managed(job, added: true))
        }
        let docks = try item(34082)
        #expect(docks.isOwnersEditor && !docks.isLeftBehind && !Self.managed(docks, added: true))
    }

    @Test func aGateJobWhoseAgentEndedSaysSoAndStaysTheGates() throws {
        let job = try #require(Self.look([Self.row(34090, 1, Self.steinra), Self.row(34091, 34090, "/bin/bash"), Self.row(34092, 34091, Self.python)],
                                         launchd: [34090: .leftBehind]).first { $0.pid == 34091 })
        #expect(job.viaGate && job.isLeftBehind && !job.joinsOrder)
    }

    /// T210 (owner, 2026-12-22: which agent renders, its name is not written). The chain that ran: render-run's `start` → the render's script →
    /// `steinra run` → heavy-run → Blender, launchd above it all, the session that started it at work beside it.
    @Test func aRenderStartedApartFromItsSessionNamesItsAgent() throws {
        let history = "/Users/o/Desktop/Projects/youtube-history"
        let rows = [Self.row(35000, 1, "/bin/bash"), Self.row(35001, 35000, "/bin/zsh"), Self.row(35002, 35001, Self.steinra),
                    Self.row(35003, 35002, Self.python), Self.row(35004, 35003, Self.blender, cpu: 120)]
        func job(chats: [Int32: String], folders: [Int32: String], session: Bool = true) throws -> WorkItem {
            try #require(Self.look(rows + (session ? [Self.row(35010, 725, Self.cli)] : []), launchd: [35000: .detached], previous: [35004: 100 * Self.s],
                                   chats: chats, folders: folders).first { $0.pid == 35003 })
        }
        let named = try job(chats: [35010: "dogancanyucelhistory"], folders: [35000: history, 35010: history])
        #expect(named.detail == "dogancanyucelhistory" && named.isLeftBehind && named.viaGate && named.kind == .render && named.session == nil)
        #expect(try job(chats: [:], folders: [35000: history], session: false).detail == "youtube-history", "its session is gone: the project")
        #expect(try job(chats: [:], folders: [35000: "/", 35003: history]).detail == "youtube-history", "the script went to / first: the job's own folder")
        #expect(try job(chats: [35010: "x"], folders: [35000: "/private/tmp", 35010: history]).detail.isEmpty, "nobody's folder names nobody")
        // Nobody asked the gate for it: the same.
        let alone = try #require(Self.look([Self.row(35020, 1, Self.python), Self.row(35010, 725, Self.cli)], launchd: [35020: .detached],
                                           chats: [35010: "Noodlewhy"], folders: [35020: history + "/tools", 35010: history]).first { $0.pid == 35020 })
        #expect(alone.detail == "Noodlewhy" && alone.isLeftBehind && !Self.managed(alone), "a name makes it nobody's to manage")
    }

    /// T221: a render one agent runs in another project's folder. Its row says who started it; its card, asked by the folder, named the other's chat.
    @Test func aJobWithoutARowIsNamedByWhoStandsAboveIt() {
        let nw = "/Users/o/Desktop/Projects/noodlewhy", here = "/Users/o/Desktop/Projects/Macos Optimization"
        let rows = [Self.row(35040, 725, Self.cli), Self.row(35041, 725, Self.cli), Self.row(35042, 35040, "/bin/zsh"), Self.row(35043, 35042, "/bin/bash"),
                    Self.row(35044, 42901, "/bin/bash"), Self.row(35045, 1, "/bin/bash"), Self.row(35046, 35042, Self.steinra)]
        var found: [JobOwners.Found] = []
        _ = ActiveWork.find(Self.tree + rows.map { Self.old($0) }, previous: [:], interval: 0, myUID: Self.me, wrapped: [35043, 35044, 35045], home: "/Users/o", now: Self.now,
                            chatName: { [35040: "steinra-agent", 35041: "Noodlewhy"][$0] }, asked: [35043, 35044, 35045, 35046, 99], owner: { found.append($0) },
                            cwd: { [35040: here, 35041: nw, 35043: nw, 35044: nw, 35045: nw, 35046: nw][$0] })
        let names = Dictionary(uniqueKeysWithValues: found.map { ($0.key.pid, $0.name) })
        #expect(names == [35043: "Claude Code · steinra-agent", 35044: "Terminal", 35045: "Noodlewhy", 35046: "Claude Code · steinra-agent"])
        #expect(found.filter { !$0.isAbove }.map(\.key.pid) == [35045], "only that one by its folder")
        // T226: whose card each stands on.
        let mine = JobOwner(name: "steinra-agent", chat: 35040)
        #expect(Dictionary(uniqueKeysWithValues: found.map { ($0.key.pid, $0.owner) }) == [35043: mine, 35044: nil, 35045: JobOwner(name: "Noodlewhy", chat: 35041), 35046: mine])
    }

    /// T226: a row's card is its chat's, by the chat's own process; a job whose chat has closed keeps the name, and is that chat's again once it is open.
    @Test func aRowKnowsWhoseCardItStandsOn() throws {
        let nw = "/Users/o/Desktop/Projects/noodlewhy", script = Self.row(35060, 1, Self.python), chat = Self.row(35061, 725, Self.cli), other = Self.row(35062, 725, Self.cli)
        let names: [Int32: String] = [35061: "Noodlewhy", 35062: "Shorts", 35063: "Noodlewhy"]
        func look(_ rows: [ProcessRow], last: [WorkItem] = []) -> [WorkItem] {
            ActiveWork.find(Self.tree + rows.map { Self.old($0) }, previous: [:], interval: 0, myUID: Self.me, home: "/Users/o", now: Self.now, last: last,
                            underLaunchd: { _ in .detached }, chatName: { names[$0] }, cwd: { [35060, 35061, 35062, 35063].contains($0) ? nw : nil })
        }
        func owner(_ work: [WorkItem]) throws -> JobOwner? { try #require(work.first { $0.pid == 35060 }).owner }
        let first = look([script, chat])
        #expect(try owner(first) == JobOwner(name: "Noodlewhy", chat: 35061))
        let closed = look([script, other], last: first)
        #expect(try owner(closed) == JobOwner(name: "Noodlewhy", chat: 35061), "not the one beside it")
        #expect(try owner(look([script, Self.row(35063, 725, Self.cli)], last: closed)) == JobOwner(name: "Noodlewhy", chat: 35063), "opened again")
        // Under a session, from a terminal, and from an app.
        let under = look([chat, Self.row(35064, 35061, "/bin/zsh"), Self.row(35065, 35064, "/opt/homebrew/bin/node"), Self.row(35066, 42901, "/opt/homebrew/bin/node")])
        #expect(try #require(under.first { $0.pid == 35065 }).owner == JobOwner(name: "Noodlewhy", chat: 35061))
        #expect(try #require(under.first { $0.pid == 35066 }).owner == nil && under.first { $0.pid == 35066 }?.detail == "Terminal")
    }

    /// T224: a chat closes, another opens in its folder, and My jobs is read for the first time: the render stood on the new chat's card. The job itself
    /// says who started it: `bash` hides that on macOS, what it runs does not.
    @Test func aJobSaysItselfWhichChatStartedIt() throws {
        let nw = "/Users/o/Desktop/Projects/noodlewhy", script = Self.row(35070, 1, "/bin/bash"), blender = Self.row(35071, 35070, Self.blender, cpu: 9)
        let mine = Self.row(35072, 725, Self.cli), other = Self.row(35073, 725, Self.cli), bare = Self.row(35074, 1, Self.python)
        let folders: [Int32: String] = [35070: nw, 35071: nw, 35072: "/Users/o/elsewhere", 35073: nw, 35074: nw]
        func owner(_ chats: [ProcessRow], said: StartedBy?, name: String = "Noodlewhy", of pid: Int32 = 35070, last: [WorkItem] = []) throws -> JobOwners.Found {
            var found: [JobOwners.Found] = []
            _ = ActiveWork.find(Self.tree + ([script, blender, bare] + chats).map { Self.old($0) }, previous: [:], interval: 0, myUID: Self.me, home: "/Users/o", now: Self.now, last: last,
                                underLaunchd: { _ in .detached }, chatName: { [35072: name, 35073: "Shorts"][$0] }, chatIDs: { [35072: ["local_1", "s1"], 35073: ["local_2"]][$0] ?? [] },
                                startedBy: { [35071, 35074].contains($0.pid) ? said : nil }, asked: [pid], owner: { found.append($0) }, cwd: { folders[$0] })
            return try #require(found.first)
        }
        let its = try owner([mine, other], said: .chat(["local_1", "old session"]))
        #expect(its.owner == JobOwner(name: "Noodlewhy", chat: 35072) && its.isAbove, "wherever that chat works, and through a /clear")
        #expect(try owner([mine, other], said: .chat(["local_1"]), name: "Film").name == "Film", "renamed since")
        // Its chat is closed: its project, never the chat beside it.
        let closed = try owner([other], said: .chat(["local_1"]))
        #expect(closed.owner == JobOwner(name: "noodlewhy") && !closed.isAbove)
        // From a terminal whose tab is closed: his own.
        #expect(try owner([other], said: .noChat).owner == JobOwner(name: "noodlewhy"))
        // Hidden: the folder, as before.
        #expect(try owner([other], said: nil).owner == JobOwner(name: "Shorts", chat: 35073))
        #expect(try owner([mine, other], said: .chat(["s1"]), of: 35074).owner?.chat == 35072)
    }

    /// T249, found on Windows: a chat's script goes on after its shell has ended. What it asked for or ran stood on Other, under the script's name, though it says
    /// itself which chat started it.
    @Test func whatAChatsScriptStartsIsThatChatsToo() throws {
        let nw = "/Users/o/Desktop/Projects/noodlewhy", cursor = "/Applications/Cursor.app/Contents/MacOS/Cursor"
        let chat = Self.row(35090, 725, Self.cli), shell = Self.row(35092, 35091, "/bin/zsh"), client = Self.row(35093, 35092, Self.steinra), job = Self.row(35094, 35093, "/opt/homebrew/bin/node")
        func look(said: StartedBy?, chats: [ProcessRow]? = nil, under parent: Int32 = 1, last: [WorkItem] = []) throws -> (asked: JobOwners.Found, row: WorkItem) {
            var found: [JobOwners.Found] = []
            let rows = (chats ?? [chat]) + [Self.row(35091, parent, Self.python), shell, client, job, Self.row(35095, 1, cursor)]
            let work = ActiveWork.find(Self.tree + rows.map { Self.old($0) }, previous: [:], interval: 0, myUID: Self.me, gateNames: [35094: "nw-render"], home: "/Users/o", now: Self.now, last: last,
                                       underLaunchd: { _ in .detached }, chatName: { [35090: "Noodlewhy"][$0] }, chatIDs: { [35090: ["local_1"]][$0] ?? [] },
                                       startedBy: { [35093, 35094].contains($0.pid) ? said : nil }, asked: [35093], owner: { found.append($0) }, cwd: { _ in nw },
                                       arguments: { $0 == 35091 ? ["python3", "pipeline.py"] : nil })
            return (try #require(found.first), try #require(work.first { $0.pid == 35094 }))
        }
        let mine = JobOwner(name: "Noodlewhy", chat: 35090), its = try look(said: .chat(["local_1"]))
        #expect(its.asked.owner == mine && its.asked.name == "Noodlewhy" && its.asked.isAbove, "the one that waits")
        #expect(its.row.owner == mine && its.row.detail == "Noodlewhy" && its.row.byAppOrAgent == false, "the one that runs")
        // Its chat is closed: its project.
        #expect(try look(said: .chat(["local_1"]), chats: []).asked.owner == JobOwner(name: "noodlewhy"))
        // His own script, or one macOS keeps silent about: by its name, on Other.
        for said in [StartedBy.noChat, nil] {
            let his = try look(said: said)
            #expect(his.asked.name == "pipeline" && his.asked.owner == nil && his.row.detail == "pipeline" && his.row.owner == nil)
        }
        // Hidden at the first look, as a shell's is, and said at the next.
        #expect(try look(said: .chat(["local_1"]), last: [try look(said: nil).row]).row.owner == mine)
        // Under an app of his, which a chat may have opened, it is the app's.
        let apps = try look(said: .chat(["local_1"]), under: 35095)
        #expect(apps.asked.name == "Cursor" && apps.asked.owner == nil && apps.row.detail == "Cursor")
    }

    /// T250, what a fresh reader found in T249: a daemon that a chat once started runs the jobs he gives it from his own Terminal; a closed chat's job in nobody's folder.
    @Test func theNearestIsAskedFirstAndAScriptIsNamedWhenNothingElseIs() throws {
        let nw = "/Users/o/Desktop/Projects/noodlewhy", ffmpeg = "/opt/homebrew/bin/ffmpeg"
        func look(_ said: [Int32: StartedBy], chat: String? = "Noodlewhy", folder: String? = nw, last: [WorkItem] = [], isRunningFFmpeg: Bool = true) throws -> (asked: JobOwners.Found, row: WorkItem) {
            var found: [JobOwners.Found] = []
            // launchd > pueued > zsh > steinra run > bash render.sh > ffmpeg
            let rows = [Self.row(35101, 1, "/opt/homebrew/bin/pueued"), Self.row(35102, 35101, "/bin/zsh"), Self.row(35103, 35102, Self.steinra), Self.row(35104, 35103, "/bin/bash")]
                + (isRunningFFmpeg ? [Self.row(35105, 35104, ffmpeg)] : []) + (chat == nil ? [] : [Self.row(35100, 725, Self.cli)])
            let work = ActiveWork.find(Self.tree + rows.map { Self.old($0) }, previous: [:], interval: 0, myUID: Self.me, gateNames: [35104: "film"], home: "/Users/o", now: Self.now, last: last,
                                       underLaunchd: { _ in .detached }, chatName: { $0 == 35100 ? chat : nil }, chatIDs: { $0 == 35100 ? ["local_1"] : [] },
                                       startedBy: { said[$0.pid] }, asked: [35103], owner: { found.append($0) }, cwd: { $0 == 35100 ? nw : folder })
            return (try #require(found.first), try #require(work.first { $0.pid == 35104 }))
        }
        let its = StartedBy.chat(["local_1"])
        for (said, isRunning) in [([35101: its, 35103: .noChat, 35105: .noChat], true), ([35101: its, 35103: .noChat], false)] as [([Int32: StartedBy], Bool)] {
            let his = try look(said, isRunningFFmpeg: isRunning)
            #expect(his.asked.owner == nil && his.row.owner == nil && his.row.detail == "pueued", "his own, before and after the grant")
        }
        #expect(try look([35101: .noChat, 35103: its, 35105: its]).row.owner?.chat == 35100, "a chat's job in a daemon of his")
        // Closed, in a folder that is no project's: "pueued" is more than an empty name.
        let lost = try look([35103: its, 35105: its], chat: nil, folder: nil)
        #expect(lost.asked.name == "pueued" && lost.row.detail == "pueued" && lost.row.owner == nil)
        // A chat of the script's own name keeps its job once it is closed.
        let row = try look([35103: its, 35105: its], chat: "pueued").row
        #expect(row.owner == JobOwner(name: "pueued", chat: 35100))
        #expect(try look([35103: its, 35105: its], chat: nil, last: [row]).row.owner == row.owner)
    }

    /// T250: a job that waits has no row to be remembered by. One an app had asked for stays the app's once that has quit, whatever chat its script names.
    @Test func aWaitingJobOfAnAppStaysTheApps() {
        let key = JobKey(pid: 7, started: Self.now), chat = JobOwner(name: "Noodlewhy", chat: 35090)
        let now = JobOwners.Found(key: key, name: "Noodlewhy", isAbove: true, owner: chat, script: "pipeline")
        for (before, stays) in [("Cursor", true), ("pipeline", false)] {
            var owners = JobOwners()
            owners.take([.init(key: key, name: before, isAbove: true, script: before == "pipeline" ? before : nil)])
            owners.take([now])
            #expect((owners.found(7)?.owner == nil) == stays && owners[7] == (stays ? "Cursor" : "Noodlewhy"))
        }
    }

    /// T224: a render he had typed in a terminal, and one whose chat was renamed, on their own rows.
    @Test func aRowKeepsATerminalsJobHisAndFollowsAChatsNewName() throws {
        let nw = "/Users/o/Desktop/Projects/noodlewhy", script = Self.row(35080, 1, Self.python), chat = Self.row(35081, 725, Self.cli)
        func look(_ name: String, last: [WorkItem]) throws -> WorkItem {
            try #require(ActiveWork.find(Self.tree + [script, chat].map { Self.old($0) }, previous: [:], interval: 0, myUID: Self.me, home: "/Users/o", now: Self.now, last: last,
                                         underLaunchd: { _ in .detached }, chatName: { [35081: name][$0] }, cwd: { [35080: nw, 35081: nw][$0] }).first { $0.pid == 35080 })
        }
        var typed = WorkItem(kind: .command, name: "x", detail: "Terminal", cpuPercent: nil, bytes: 1, started: Self.old(script).started, pid: 35080)
        let his = try look("Film", last: [typed])
        #expect(his.owner == nil && his.detail == "Terminal")
        typed.detail = "Film"
        typed.owner = JobOwner(name: "Film", chat: 35081)
        let renamed = try look("Film 2", last: [typed])
        #expect(renamed.owner == JobOwner(name: "Film 2", chat: 35081) && renamed.detail == "Film 2")
    }

    /// T221: two chats in one folder, one closes: the render it left behind keeps the name it had.
    @Test func aJobKeepsItsNameWhenAChatOfItsFolderCloses() throws {
        let nw = "/Users/o/Desktop/Projects/noodlewhy", script = Self.row(35050, 1, Self.python), other = Self.row(35051, 725, Self.cli)
        func look(_ rows: [ProcessRow], last: [WorkItem] = []) throws -> WorkItem {
            try #require(ActiveWork.find(Self.tree + rows.map { Self.old($0) }, previous: [:], interval: 0, myUID: Self.me, home: "/Users/o", now: Self.now, last: last,
                                         underLaunchd: { _ in .detached }, chatName: { [35051: "Shorts", 35052: "Noodlewhy"][$0] }, cwd: { [35050: nw, 35051: nw, 35052: nw][$0] })
                .first { $0.pid == 35050 })
        }
        let both = try look([script, other, Self.row(35052, 725, Self.cli)])
        let alone = try look([script, other])
        #expect(both.detail == "noodlewhy" && alone.detail == "Shorts")
        #expect(try look([script, other], last: [both]).detail == "noodlewhy")
    }

    /// T210: the owner named his chats; the folder's name ("ios -android games") did not tell him which one it was.
    @Test func aSessionAndItsCommandsCarryTheChatsOwnName() {
        let work = Self.look([Self.row(35030, 725, Self.cli), Self.row(35031, 35030, "/bin/zsh"), Self.row(35032, 35031, "/opt/homebrew/bin/node")],
                             chats: [35030: "Gnomando"], folders: [35030: "/Users/o/Desktop/Projects/ios -android games", 11211: "/Users/o/noodlewhy"])
        #expect(work.first { $0.pid == 35030 }?.detail == "Gnomando" && work.first { $0.pid == 35032 }?.detail == "Claude Code · Gnomando")
        #expect(work.first { $0.pid == 35030 }?.folder == "/Users/o/Desktop/Projects/ios -android games", "its folder still finds its transcript")
        #expect(work.first { $0.pid == 11211 }?.detail == "noodlewhy", "a chat with no name keeps its folder's")
    }
}
