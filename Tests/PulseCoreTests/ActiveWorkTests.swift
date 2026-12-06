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
    }

    @Test func aGateRowKeepsItsIdentityWhenItsKindFlips() {
        var job = WorkItem(kind: .command, name: "x", detail: "", cpuPercent: nil, bytes: 0, started: nil, pid: 7, viaGate: true)
        let before = job.id
        job.kind = .render
        #expect(job.id == before)
        #expect(WorkItem(kind: .render, name: "x", detail: "", cpuPercent: nil, bytes: 0, started: nil, pid: 7).id != before)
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

    @Test func aGateJobThatShowedARenderStaysARenderWhileItLives() {
        func gate(_ pid: Int32, _ kind: WorkItem.Kind) -> WorkItem {
            WorkItem(kind: kind, name: "x", detail: "", cpuPercent: nil, bytes: 0, started: nil, pid: pid, viaGate: true)
        }
        let plain = WorkItem(kind: .command, name: "y", detail: "", cpuPercent: nil, bytes: 0, started: nil, pid: 9)
        let first = ActiveWork.keepGateRenders([gate(7, .render), plain], rendered: [])
        // Its ffmpeg step ended: still a render; a plain command is never changed.
        let second = ActiveWork.keepGateRenders([gate(7, .command), plain], rendered: first.rendered)
        #expect(second.items.map(\.kind) == [.render, .command])
        // Once it is gone its key is forgotten, so a new job reusing the pid starts as what it is.
        let third = ActiveWork.keepGateRenders([plain], rendered: second.rendered)
        #expect(third.rendered.isEmpty)
        #expect(ActiveWork.keepGateRenders([gate(7, .command)], rendered: third.rendered).items[0].kind == .command)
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
        let job = try #require(Self.commands(rows).first { $0.pid == 89002 })
        #expect(job.detail == "Claude Code · noodlewhy" && job.session == 11211)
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
        #expect(work.first { $0.pid == 90004 }?.detail == "Cursor")
        #expect(work.first { $0.pid == 90002 }?.detail == "Cursor")
    }

    @Test func xcodesToolsAnUnreadablePathAndTheClaudeAppAreNeverStarters() {
        let rows = [Self.row(91000, 1, "/Applications/Antigravity.app/Contents/MacOS/Antigravity"), Self.row(91001, 91000, "/bin/zsh"),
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
        #expect(name(["node", "/opt/homebrew/lib/node_modules/@google/gemini-cli/dist/index.js"]) == "gemini-cli")
        #expect(name(["python3", "/Users/o/agents/coder/__main__.py"]) == "coder")
        #expect(name(["python3"]) == nil, "a REPL")
        // Flags are the interpreter's own (Fable review, round 3).
        #expect(name(["python3", "-I", "agent.py"]) == "agent", "Python's -I takes no value")
        #expect(name(["uv", "run", "--with", "rich", "agent.py"]) == "agent")
        #expect(name(["uv", "run", "-p", "3.12", "agent.py"]) == "agent", "uv's -p is a version, not inline code")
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
        let rows = [Self.row(94000, 1, helper), Self.row(94001, 94000, "/bin/zsh"), Self.row(94002, 94001, python),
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
}
