import Foundation
import Testing
@testable import PulseCore

/// T205: what render-run's renders really do, on the tree of the owner's Mac on 2026-12-22 at 11:51: `ep10_finals` renders a shot
/// through the gate, `ep10_finals2` has waited for it for 1 h 50 min, and an agent's own shell waits for that one.
@Suite struct RenderRunsTests {
    typealias T = ActiveWorkTests
    static let hook = "/Users/o/.claude/hooks/render-run.sh"
    static let rows: [ProcessRow] = [
        T.row(37778, 1, "/bin/bash"), T.row(37939, 37778, "/bin/zsh"), T.row(83138, 37939, "/Users/o/.local/bin/steinra"),
        T.row(83209, 83138, "/bin/bash"), T.row(83234, 83209, "/Applications/Blender.app/Contents/MacOS/Blender", cpu: 9000, mb: 5000),
        T.row(58344, 1, "/bin/bash"), T.row(58428, 58344, "/bin/zsh"), T.row(58429, 58428, "/bin/bash"), T.row(58500, 58429, "/bin/sleep"),
        T.row(26535, 1, T.cli), T.row(68289, 26535, "/bin/zsh"), T.row(68312, 68289, "/bin/bash"), T.row(68313, 68312, "/bin/sleep"),
    ]
    static let arguments: [Int32: [String]] = [
        37778: ["bash", hook, "run", "--name", "ep10_finals", "--", "zsh", "finals.sh"], 37939: ["zsh", "finals.sh"],
        83138: ["steinra", "run", "--name", "eye_final", "--gpu", "--", "bash", "eye.sh"], 83209: ["bash", "eye.sh"],
        58344: ["bash", hook, "run", "--name", "ep10_finals2", "--", "zsh", "finals2.sh"], 58428: ["zsh", "finals2.sh"],
        58429: ["bash", hook, "wait", "--name", "ep10_finals"], 68312: ["bash", hook, "wait", "--name", "ep10_finals2"],
    ]
    static func read(_ rows: [ProcessRow]) -> (RenderRuns, [WorkItem]) {
        let work = ActiveWork.find(rows, previous: [83234: 8980 * T.s], interval: 5, myUID: T.me, wrapped: [37778, 58344], gateNames: [83209: "eye_final"], cwd: { _ in nil },
                                   arguments: { arguments[$0] })
        return (RenderRuns.read([37778, 58344], rows: rows, work: work, arguments: { arguments[$0] }), work)
    }

    @Test func aRenderThatWaitsForAnotherOneRendersNothing() {
        let (runs, work) = Self.read(Self.rows)
        #expect(runs.waiting == [58344] && runs.inGateJob == [37778], "\(runs) \(work.map(\.name))")
        #expect(!runs.isOwn(58344) && !runs.isOwn(37778))
        #expect(runs.clients == [83138: 37778], "the gate's client under it: a render that waits in the line has its row there (T226)")
        #expect(!ActiveWork.renderRunning([], renderRunPIDs: [58344], waiting: runs.waiting) { _ in false }, "the gate's stricter limit is not for it")
        #expect(ActiveWork.renderRunning([], renderRunPIDs: [37778], waiting: runs.waiting) { _ in false })
    }

    /// T337, 06:27 on 2026-12-27: a recorder of a day and three scripts ran through render-run, nothing rendered, the Mac stood at 13 % and 43 °C; and a job of 9.9 GB waited beside 11.3 free
    /// ones for the reserve that an idle Mac does not ask for (T105).
    @Test func aJobOfRenderRunsThatRendersNothingIsNoRender() {
        let rows = [T.row(50, 1, "/bin/bash"), T.row(51, 50, "/usr/bin/python3", cpu: 9), T.row(60, 1, "/bin/bash"), T.row(61, 60, "/opt/homebrew/bin/ffmpeg", cpu: 9), T.row(70, 1, "/bin/bash")]
        let runs = RenderRuns.read([50, 60, 70], rows: rows, work: [], engines: [50: "other", 60: "other", 70: "blender"], arguments: { _ in nil })
        #expect(runs.noRender == [50], "a script renders while a render program runs in it, and one that names its engine from its start")
        func renders(_ pid: Int32) -> Bool { ActiveWork.renderRunning([], renderRunPIDs: [pid], noRender: runs.noRender) { _ in false } }
        #expect(!renders(50) && renders(60) && renders(70))
        #expect(runs.isOwn(50), "it keeps its row and its buttons")
        #expect(RenderRuns.read([50], rows: rows, work: [], arguments: { _ in nil }).noRender.isEmpty, "of an engine nobody has read nothing is said")
    }

    @Test func oneThatRendersBesideItsWaitOrByItselfIsAnOrdinaryRender() {
        let beside = Self.rows + [T.row(58600, 58428, "/opt/homebrew/bin/ffmpeg", cpu: 9)]
        #expect(Self.read(beside).0.waiting == [])
        let plain = [T.row(50, 1, "/bin/bash"), T.row(51, 50, "/Applications/Blender.app/Contents/MacOS/Blender", cpu: 9)]
        #expect(RenderRuns.read([50], rows: plain, work: [], arguments: { _ in nil }).isOwn(50))
        #expect(!ActiveWork.isRenderWait(["bash", Self.hook, "run", "--name", "wait"]) && !ActiveWork.isRenderWait(["bash", "wait"]) && !ActiveWork.isRenderWait(nil))
        #expect(ActiveWork.isRenderWait(["/bin/bash", "-e", Self.hook, "wait"]))
    }

    /// T206: one that renders beside its own wait, paused: it is still a render of its own, or gamer mode lost its Resume and the
    /// conductor gave it back and took it away in turns.
    @Test func aPausedRenderIsNotOneThatWaits() throws {
        let i = try #require((Self.rows + [T.row(58600, 58428, "/opt/homebrew/bin/ffmpeg", cpu: 9)]).firstIndex { $0.pid == 58600 })
        var paused = Self.rows + [T.row(58600, 58428, "/opt/homebrew/bin/ffmpeg", cpu: 9)]
        paused[i].isStopped = true
        #expect(Self.read(paused).0.isOwn(58344))
        #expect(ActiveWork.waitingAtGate(paused, renderRuns: [58344], arguments: { Self.arguments[$0] }).contains(58344), "for the gate it renders nothing")
    }

    /// The step at the gate is paused: the script around it held the next GPU job to the stricter limit for the whole pause (T206).
    @Test func aScriptWhoseStepIsPausedAtTheGateIsNoRender() {
        var rows = Self.rows
        for i in rows.indices where [83209, 83234].contains(rows[i].pid) { rows[i].isStopped = true }
        let (runs, work) = Self.read(rows)
        #expect(!ActiveWork.renderRunning(work, renderRunPIDs: [37778], waiting: runs.waiting, inGateJob: runs.inGateJob) { [83209, 83234].contains($0) })
        let (now, running) = Self.read(Self.rows)
        #expect(ActiveWork.renderRunning(running, renderRunPIDs: [37778], waiting: now.waiting, inGateJob: now.inGateJob) { _ in false }, "it renders: the gate's row says so")
    }

    /// The menu bar's own look: My jobs may have been closed for hours (T206).
    @Test func theMenuBarSeesWhatWaitsAndWhatStandsNow() {
        let seen = RenderRuns.glance([37778, 58344], rows: Self.rows) { Self.arguments[$0] }
        #expect(seen.waiting == [58344] && seen.stopped == [])
        // The wait is over: it renders by itself now, and he has pressed Ctrl-Z on the other.
        var later = Self.rows.filter { ![58429, 58500].contains($0.pid) } + [T.row(58600, 58428, "/opt/homebrew/bin/ffmpeg", cpu: 9)]
        later[0].isStopped = true
        let now = RenderRuns.glance([37778, 58344], rows: later) { Self.arguments[$0] }
        #expect(now.waiting == [] && now.stopped == [37778])
        #expect(RenderRuns.glance([], rows: later) { _ in nil }.waiting == [])
    }

    /// heavy-run waits for memory or for its turn with nothing under it: a render-run around it renders nothing yet.
    @Test func aStepThatWaitsInHeavyRunWaits() {
        let words = ["Python", "-I", "/Users/o/.claude/hooks/heavy_run.py", "run", "--name", "x", "--", "blender"], python = "/opt/homebrew/bin/python3"
        let rows = [T.row(50, 1, "/bin/bash"), T.row(51, 50, "/bin/bash"), T.row(52, 51, python)]
        #expect(RenderRuns.read([50], rows: rows, work: [], arguments: { $0 == 52 ? words : nil }).waiting == [50])
        let busy = rows + [T.row(53, 52, "/Applications/Blender.app/Contents/MacOS/Blender", cpu: 9)]
        #expect(RenderRuns.read([50], rows: busy, work: [], arguments: { $0 == 52 ? words : nil }).waiting == [])
        #expect(RenderRuns.read([50], rows: rows, work: [], arguments: { $0 == 52 ? ["Python", "train.py"] : nil }).waiting == [])
    }

    /// Ctrl-Z stops the gate's client with its job; Resume woke the job alone, and the client never saw it end (T206).
    @Test func theClientsOfAStoppedJobAreWokenWithIt() {
        let relay = "/Users/o/.local/bin/steinra"
        let tab = [T.row(10, 1, "/bin/zsh"), T.row(11, 10, relay), T.row(12, 11, "/Applications/Blender.app/Contents/MacOS/Blender"), T.row(13, 10, relay)]
        #expect(ProcessTree.clients(of: 12, rows: tab, myUID: T.me).map(\.pid) == [11])
        let script = [T.row(20, 1, "/opt/homebrew/bin/python3"), T.row(21, 20, relay), T.row(22, 21, "/bin/sh")]
        #expect(ProcessTree.clients(of: 20, rows: script, myUID: T.me).map(\.pid) == [21])
        #expect(ProcessTree.clients(of: 10, rows: [T.row(10, 1, "/bin/zsh")], myUID: T.me).isEmpty)
    }

    /// T206: Ctrl-Z stops the tab's whole process group. Resume left the script around the job stopped, so its next step never came, and
    /// the `tee` a render writes to, so its full pipe froze the render.
    @Test func theRestOfAStoppedTabIsWokenWithTheJob() {
        func stopped(_ pid: Int32, _ ppid: Int32, _ path: String, group: Int32) -> ProcessRow {
            var r = T.row(pid, ppid, path); (r.isStopped, r.pgid) = (true, group); return r
        }
        let relay = "/Users/o/.local/bin/steinra", zsh = T.row(10, 1, "/bin/zsh")
        func woken(_ job: Int32, _ rows: [ProcessRow], others: Set<Int32> = [], held: Set<Int32> = []) -> [Int32] {
            ProcessTree.stoppedGroup(of: job, rows: [zsh] + rows, myUID: T.me, otherRoots: others, never: held).map(\.pid)
        }
        let script = [stopped(20, 10, "/bin/bash", group: 20), stopped(21, 20, "/opt/homebrew/bin/python3", group: 20)]
        #expect(woken(21, script) == [20, 21])
        let gate = [stopped(11, 10, relay, group: 11), stopped(12, 11, "/Applications/Blender.app/Contents/MacOS/Blender", group: 11), stopped(13, 10, "/usr/bin/tee", group: 11)]
        #expect(woken(12, gate) == [11, 12, 13])
        // Another row's job has a Resume of its own, and what Steinra paused is the order's; a session this job runs under is a row too.
        #expect(woken(21, script + [stopped(22, 20, "/opt/homebrew/bin/node", group: 20), stopped(23, 22, "/opt/homebrew/bin/node", group: 20)], others: [22]) == [20, 21])
        #expect(woken(21, script, held: [20]) == [21] && woken(21, script, others: [20]) == [21])
        // Not another tab's, and nothing of a job whose group was not read.
        #expect(woken(21, script + [stopped(30, 10, "/usr/bin/vim", group: 30)]) == [20, 21] && woken(40, [stopped(40, 10, "/usr/bin/ruby", group: 0)]) == [])
    }

    /// T206: after Stop of a Ctrl-Z'd `steinra run … | tee log` the `tee` stood in the tab until `fg`.
    @Test func whatReadsAStoppedJobsOutputIsWokenOnceTheJobIsEnded() {
        func stopped(_ pid: Int32, _ ppid: Int32, _ path: String, group: Int32 = 11) -> ProcessRow {
            var r = T.row(pid, ppid, path); (r.isStopped, r.pgid) = (true, group); return r
        }
        let tab = [T.row(10, 1, "/bin/zsh"), stopped(11, 10, "/Users/o/.local/bin/steinra"), stopped(12, 11, "/usr/bin/python3"), stopped(13, 10, "/usr/bin/tee"),
                   stopped(14, 10, "/bin/bash"), stopped(15, 10, "/usr/bin/less"), stopped(16, 10, "/usr/bin/tail"), stopped(30, 10, "/usr/bin/tee", group: 30)]
        func woken(held: Set<Int32> = []) -> [Int32] {
            ProcessTree.stoppedReaders(of: 12, rows: tab, myUID: T.me, otherRoots: [], never: held) { $0 != 16 }.map(\.pid)
        }
        #expect(woken() == [13], "not a script, not a pager, not a tail that reads a file, not another tab's")
        #expect(woken(held: [13]) == [], "what Steinra itself holds is the order's")
    }

    /// T206: a script that renders by itself beside its step at the gate had no Pause, and the gate let a GPU job in beside it.
    @Test func aScriptThatRendersBesideItsStepAtTheGateIsARender() {
        var rows = Self.rows + [T.row(58600, 37939, "/opt/homebrew/bin/ffmpeg", cpu: 9)]
        for i in rows.indices where [83209, 83234].contains(rows[i].pid) { rows[i].isStopped = true }
        let (runs, work) = Self.read(rows)
        #expect(runs.isOwn(37778) && runs.inGateJob == [])
        // Its row shows its own pause then, not the gate job's.
        let own = JobKey(pid: 37778, started: nil), job = JobKey(pid: 83209, started: nil)
        #expect(runs.judged(37778, own: own, inside: [job]) == [own] && Self.read(Self.rows).0.judged(37778, own: own, inside: [job]) == [job])
        #expect(RenderRuns().judged(50, own: own, inside: []) == [own])
        #expect(ActiveWork.renderRunning(work, renderRunPIDs: [37778], waiting: runs.waiting, inGateJob: runs.inGateJob) { [83209, 83234].contains($0) })
    }

    /// Its Stop ended the script alone, and the shot at the gate rendered on; its Pause never reaches the gate's job, which has its own.
    @Test func aStopOfItEndsEveryStepUnderIt() {
        #expect(ProcessTree.everything(under: 37778, rows: Self.rows, myUID: T.me).map(\.pid) == [37778, 37939, 83138, 83209, 83234])
        #expect(ProcessTree.members(of: 37778, rows: Self.rows, myUID: T.me, otherRoots: [83209], never: []).map(\.pid) == [37778, 37939])
        #expect(ProcessTree.everything(under: 37778, rows: Self.rows, myUID: T.me, never: [83138]).map(\.pid) == [37778, 37939])
        #expect(ProcessTree.everything(under: 37778, rows: Self.rows, myUID: 502) == [] && ProcessTree.everything(under: 4, rows: Self.rows, myUID: T.me) == [])
    }

    /// Gamer mode offered to quit the Unreal a plain render-run render runs in: it is no work row.
    @Test func theAppARenderRunRendersInIsNeverOffered() {
        let rows = [T.row(50, 1, "/bin/bash"), T.row(51, 50, "/UE/UnrealEditor.app/Contents/MacOS/UnrealEditor")]
        #expect(RunningList.hosts([], rows: rows, renderRuns: [50]) == ["/UE/UnrealEditor.app"] && RunningList.hosts([], rows: rows).isEmpty)
        // Typed into an editor's terminal: quitting the editor ends it too (T206).
        let typed = [T.row(10, 1, "/Applications/Cursor.app/Contents/MacOS/Cursor"), T.row(11, 10, "/bin/zsh"), T.row(50, 11, "/bin/bash"), T.row(51, 50, "/opt/homebrew/bin/python3")]
        #expect(RunningList.hosts([], rows: typed, renderRuns: [50]) == ["/Applications/Cursor.app"])
    }

    /// An agent's job stood 10 levels under its session on 2026-12-22; three wrappers more and it had no row at all.
    @Test func aJobFarUnderItsSessionKeepsItsRow() {
        var rows = [T.row(725, 1, "/Applications/Claude.app/Contents/MacOS/Claude"), T.row(100, 725, T.cli)]
        for i in 0..<14 { rows.append(T.row(Int32(101 + i), Int32(100 + i), "/bin/bash")) }
        rows.append(T.row(200, 114, "/opt/homebrew/bin/python3", cpu: 20))
        let work = ActiveWork.find(rows, previous: [200: 10 * T.s], interval: 5, myUID: T.me, cwd: { _ in nil }, arguments: { $0 == 200 ? ["python3", "train.py"] : ["bash", "x.sh"] })
        #expect(work.first { $0.pid == 200 }?.session == 100, "\(work.map { ($0.pid, $0.name) })")
    }
}

/// T205: which programs are jobs of the owner's, on trees and arguments measured on 2026-12-22.
@Suite struct WhatIsAJobTests {
    typealias T = ActiveWorkTests
    static let tab: [ProcessRow] = [T.row(42821, 1, "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"), T.row(42900, 42821, "/usr/bin/login", uid: 0, mb: 0), T.row(42901, 42900, "/bin/zsh")]
    /// The rows of one program under a Terminal tab's shell.
    static func inTab(_ program: String, _ arguments: [String]) -> [WorkItem] {
        ActiveWork.find(tab + [T.row(43000, 42901, program, cpu: 20)], previous: [43000: 19 * T.s], interval: 5, myUID: T.me, atTerminal: { _ in true }, cwd: { _ in nil },
                        arguments: { $0 == 43000 ? arguments : ["zsh"] })
    }

    /// Red memory froze an irb the owner typed in: its program is `ruby`, its name only a title written over the arguments.
    @Test func aConsoleHeTypesIntoIsNoJobWhateverItsProgram() {
        for (program, arguments) in [("/usr/bin/ruby", ["irb", "", ""]), ("/opt/homebrew/bin/python3", ["python3", "/opt/homebrew/bin/ipython"]), ("/opt/homebrew/bin/python3", ["python3", "-i"]),
                                     ("/opt/homebrew/bin/python3", ["python3", "-q"]), ("/opt/homebrew/bin/node", ["node"]),
                                     // T206: as they are started in a virtual environment and by uv.
                                     ("/opt/homebrew/bin/python3", ["python3", "-m", "IPython"]), ("/opt/homebrew/bin/python3", ["python3", "-m", "pdb", "x.py"]),
                                     ("/opt/homebrew/bin/uv", ["uv", "run", "python"]), ("/opt/homebrew/bin/uv", ["uv", "run", "-q", "ipython"]), ("/opt/homebrew/bin/uv", ["uv", "tool", "run", "bpython"]),
                                     // A flag with its value before it, a module glued to its flag.
                                     ("/opt/homebrew/bin/uv", ["uv", "run", "--with", "pandas", "ipython"]), ("/opt/homebrew/bin/uv", ["uv", "run", "--python", "3.12", "python"]),
                                     ("/opt/homebrew/bin/python3", ["python3", "-mIPython"]), ("/opt/homebrew/bin/python3", ["python3", "-mpdb", "x.py"]), ("/opt/homebrew/bin/python3", ["python3", "-W", "ignore"])] {
            #expect(Self.inTab(program, arguments).isEmpty, "\(arguments)")
        }
        for arguments in [["python3", "train.py"], ["python3", "-u", "train.py"], ["python3", "-m", "http.server"]] {
            #expect(Self.inTab("/opt/homebrew/bin/python3", arguments).count == 1, "\(arguments)")
        }
        // T206: a flag that runs something is no prompt; these had lost their row, and with it Pause and Stop.
        for (program, arguments) in [("/opt/homebrew/bin/node", ["node", "--test"]), ("/opt/homebrew/bin/node", ["node", "--watch-path=src", "--test"]), ("/opt/homebrew/bin/python3", ["python3", "-mhttp.server"]),
                                     ("/opt/homebrew/bin/python3", ["python3", "-mpytest"]), ("/opt/homebrew/bin/uv", ["uv", "run", "train.py"]), ("/opt/homebrew/bin/uv", ["uv", "run", "python", "train.py"]),
                                     // A script of the name a console has.
                                     ("/opt/homebrew/bin/python3", ["python3", "mc.py"]), ("/opt/homebrew/bin/node", ["node", "tools/view.js"]), ("/opt/homebrew/bin/uv", ["uv", "run", "--with", "pandas", "train.py"])] {
            #expect(Self.inTab(program, arguments).count == 1, "\(arguments)")
        }
    }

    /// T206: an update removed the version a session runs: macOS then gives its file's bare name, and it stood as a command.
    @Test func aSessionWhoseVersionIsGoneIsStillASession() {
        #expect(Self.inTab("2.1.353", ["claude", "--resume"]).map(\.kind) == [.claudeSession])
        #expect(Self.inTab("2.1.353", ["other"]).map(\.kind) == [.command])
    }

    @Test func aProgramThatGaveItselfATitleKeepsItsName() {
        #expect(Self.inTab("/opt/homebrew/bin/node", ["npm run dev", "", "", ""]).map(\.name) == ["npm"])
        #expect(Self.inTab("/opt/homebrew/bin/node", ["claude", "", ""]).map(\.kind) == [.claudeSession])
        #expect(ActiveWork.withoutTitle(["python3", "a.py"]) == ["python3", "a.py"] && ActiveWork.withoutTitle(["", ""]) == ["", ""] && ActiveWork.withoutTitle(["x"]) == ["x"])
    }

    /// The camera recorder of a LaunchAgent: listed, and never paused by the order or the conductor by themselves.
    @Test func aRenderNobodyHereStartedIsNotManaged() {
        let rows = [T.row(700, 1, "/opt/homebrew/bin/ffmpeg", cpu: 50)]
        let work = ActiveWork.find(rows, previous: [700: 48 * T.s], interval: 5, myUID: T.me, underLaunchd: { _ in .launchdJob }, cwd: { _ in nil })
        #expect(work.map(\.pid) == [700] && ActiveWork.autoManaged(work) { _ in false }.isEmpty)
        #expect(ActiveWork.autoManaged(work) { _ in true }.count == 1, "until he adds it")
    }

    /// `python gen.py | tail &`, whose shell ended: one job, and no `tail` of its own.
    @Test func aPipelineLeftBehindIsOneJob() {
        func piece(_ pid: Int32, _ path: String, cpu: UInt64) -> ProcessRow { ProcessRow(pid: pid, path: path, uid: T.me, footprint: 2 << 20, ppid: 1, cpuNanos: cpu * T.s, pgid: 800) }
        let rows = [piece(800, "/opt/homebrew/bin/python3", cpu: 20), piece(801, "/usr/bin/tail", cpu: 19)]
        func find(_ rows: [ProcessRow]) -> [WorkItem] {
            ActiveWork.find(rows, previous: [800: 19 * T.s, 801: 19 * T.s], interval: 5, myUID: T.me, pipes: { $0 == 800 ? PipeEnds(input: nil, output: 7) : PipeEnds(input: 7, output: nil) },
                            underLaunchd: { _ in .leftBehind }, cwd: { _ in nil }, arguments: { $0 == 800 ? ["python3", "gen.py"] : ["tail", "-5"] })
        }
        #expect(find(rows).map(\.pid) == [800] && find(rows).first?.pipeline == [801], "\(find(rows).map { ($0.pid, $0.name) })")
        #expect(find([rows[1]]).isEmpty, "the tail alone is nobody's job")
    }

    /// The order judged by the bare reading and started a render the gate would have held beside a local model (T205).
    @Test func aGateJobOnTheGPUIsARenderForTheOrderToo() {
        func state(gpu: Bool, seen: Bool? = nil, paused: Bool = false) -> GateState {
            GateState(time: Date(), availableRAM: nil, pressure: .normal, gpuBusy: 60, waiting: [], running: [.init(id: "a", name: "lora", pid: 9, gpu: gpu, needRAM: 1, grantedAt: Date(), paused: paused, gpuSeen: seen)])
        }
        let bare = GateReading(availableRAM: 20 << 30, pressure: .normal, gpuBusy: 60, totalRAM: 32 << 30, renderRunning: false)
        #expect(state(gpu: true).beside(bare).renderRunning && state(gpu: false, seen: true).beside(bare).renderRunning)
        #expect(!state(gpu: false).beside(bare).renderRunning && !state(gpu: true, paused: true).beside(bare).renderRunning)
    }
}
