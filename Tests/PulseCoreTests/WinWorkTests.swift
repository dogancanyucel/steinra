import Foundation
import Testing
@testable import PulseCore

/// My jobs on Windows (T51): the tree measured on the laptop on 2026-11-28 (PLAN.md "T51 My jobs on Windows"), cut down.
@Suite struct WinWorkTests {
    static let t0 = Date(timeIntervalSince1970: 1_000_000)
    static let app = "C:\\Program Files\\WindowsApps\\Claude_6.28899.6.0_x64__pzs8sxrjxfjjc\\app\\Claude.exe"
    static let code = "C:\\Users\\me\\AppData\\Local\\Claude-Data\\claude_pzs8sxrjxfjjc\\claude-code\\2.1.330\\9424831ad51c\\claude.exe"
    static let bash = "C:\\Program Files\\Git\\usr\\bin\\bash.exe"
    static let blender = "C:\\Users\\me\\AppData\\Local\\Programs\\Blender Foundation\\Blender 5.2\\blender.exe"
    static let clips = "C:\\Users\\me\\Desktop\\clips\\"

    static func p(_ pid: Int32, _ ppid: Int32, _ path: String, cpu: UInt64 = 0, bytes: UInt64 = 100, age: TimeInterval = 600,
                  suspended: Bool = false) -> WinProcess {
        WinProcess(pid: pid, ppid: ppid, path: path, cpuNanos: cpu, bytes: bytes, started: t0.addingTimeInterval(-age),
                   isSuspended: suspended)
    }

    /// One read 2 s after `previous`: a process given `busy` used that share of a core.
    static func find(_ ps: [WinProcess], busy: [Int32: Double] = [:], cwd: [Int32: String] = [:], own: Int32 = -1,
                     args: [Int32: [String]] = [:], pipes: Set<Int32> = []) -> [WorkItem] {
        let previous = Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, $0.cpuNanos) })
        let now = ps.map { q -> WinProcess in
            var q = q
            q.cpuNanos += UInt64((busy[q.pid] ?? 0) / 100 * 2e9)
            return q
        }
        return WinWork.find(now, previous: previous, interval: 2, now: t0, ownPID: own, cwd: { cwd[$0] }, arguments: { args[$0] },
                            readsPipe: { pipes.contains($0) }, isCygwin: { $0.lowercased().hasPrefix(gitBin.lowercased()) },
                            home: "C:\\Users\\me")
    }
    static let gitBin = "C:\\Program Files\\Git\\usr\\bin\\"

    /// The Mac's 2026-12-18 My jobs fixes, as the laptop's live probe of the same day found them on Windows: one Bash
    /// tool session (5904 -> bash 13584) running each shape. `cwd` puts every process in the session's folder.
    static let session = [p(5904, 11564, code, age: 2000), p(13584, 5904, bash, age: 700)]
    static let steinra = "C:\\Users\\me\\Desktop\\steinra\\"
    static let python = "C:\\Users\\me\\AppData\\Local\\Python\\bin\\python.exe"
    static let ffmpeg = "C:\\Users\\me\\AppData\\Local\\Microsoft\\WinGet\\Packages\\Gyan.FFmpeg\\bin\\ffmpeg.exe"
    static func inSession(_ ps: [WinProcess], busy: [Int32: Double] = [:], args: [Int32: [String]] = [:],
                          pipes: Set<Int32> = []) -> [WorkItem] {
        let all = session + ps
        return find(all, busy: busy, cwd: Dictionary(uniqueKeysWithValues: all.map { ($0.pid, steinra) }), args: args, pipes: pipes)
    }

    /// T183 (the Mac's cc0839e7): what only passes a job's output on is no job. Seen live 2026-12-19: Git Bash's
    /// `python x | findstr` (each side under a forked bash that stays while a Windows program runs) and cmd's
    /// `ping | findstr` stood as `findstr` rows beside their writers. A `rg` or `tail` reading no pipe stays a command.
    @Test func whatOnlyPassesAJobsOutputOnIsNoJob() {
        let win = "C:\\WINDOWS\\system32\\", rg = "C:\\Users\\me\\.cargo\\bin\\rg.exe"
        let items = Self.inSession([Self.p(50, 13584, Self.bash, age: 60), Self.p(51, 50, Self.python, age: 60),
                                    Self.p(52, 13584, Self.bash, age: 60), Self.p(53, 52, win + "findstr.exe", age: 60),
                                    Self.p(54, 13584, Self.bash, age: 60), Self.p(55, 54, rg, age: 60),
                                    Self.p(56, 13584, win + "cmd.exe", age: 60), Self.p(57, 56, win + "PING.EXE", age: 60),
                                    Self.p(58, 56, win + "findstr.exe", age: 60), Self.p(59, 13584, rg, age: 60),
                                    Self.p(60, 13584, "C:\\Program Files\\Git\\usr\\bin\\tail.exe", age: 60)],
                                   args: [51: ["python", "C:/Users/me/Desktop/steinra/train.py"]], pipes: [53, 55, 58])
        #expect(items.filter { $0.kind == .command }.map { "\($0.pid) \($0.name)" }.sorted()
                == ["51 train", "57 PING", "59 rg", "60 tail"])
    }

    /// T189, measured 2026-12-19: every Git Bash program (`usr\bin`) has a dead Windows parent - the bash it forked
    /// exits at once - in all 11 shapes tried (`&`, pipeline, `exec`, subshell, `timeout`, `nohup`), so `tail -f log &`
    /// and msys `make` had no row. Such a program inside a session's folder is that session's command; outside every
    /// session's folder, too young, a filter on a pipe, a `sleep`, or a Windows program whose parent is gone it is none.
    @Test func gitBashsOwnProgramsWithAGoneParentAreTheirSessionsCommands() throws {
        let documents = "C:\\Users\\me\\Documents\\"
        let ps = Self.session + [Self.p(70, 9070, Self.gitBin + "tail.exe", age: 60),
                                 Self.p(71, 9071, Self.gitBin + "cat.exe", age: 60),
                                 Self.p(72, 9072, Self.gitBin + "sleep.exe", age: 60),
                                 Self.p(73, 9073, Self.gitBin + "make.exe", age: 60),
                                 Self.p(74, 9074, Self.gitBin + "tail.exe", age: 60),
                                 Self.p(75, 9075, "C:\\tools\\worker.exe", age: 60),
                                 Self.p(76, 9076, Self.gitBin + "tail.exe", age: 3),
                                 Self.p(77, 13584, Self.gitBin + "sleep.exe", age: 60)]
        var cwd = Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, Self.steinra) })
        cwd[74] = documents
        let items = Self.find(ps, cwd: cwd, pipes: [71])
        #expect(items.filter { $0.kind == .command }.map { "\($0.pid) \($0.name)" }.sorted() == ["70 tail", "73 make"])
        let tail = try #require(items.first { $0.pid == 70 })
        #expect(tail.session == 5904 && tail.detail == "Claude Code · steinra" && !tail.byAppOrAgent)
    }

    /// T154: a project's own `.claude` folder (Claude Code's worktrees) holds real jobs; only the home `.claude\hooks` is
    /// the session's machinery (a probe's exe in `.claude\worktrees\w\` was no row, 2026-12-18).
    @Test func aProjectsClaudeFolderHoldsRealJobs() {
        let tree = "C:\\Users\\me\\Desktop\\steinra\\.claude\\worktrees\\w\\"
        let items = Self.inSession([Self.p(20, 13584, tree + "build\\app.exe", age: 60),
                                    Self.p(21, 13584, Self.python, age: 60),
                                    Self.p(22, 13584, "C:\\Users\\me\\.claude\\hooks\\bin\\ckeep.exe", age: 60)],
                                   args: [21: ["python.exe", "C:/Users/me/Desktop/steinra/.claude/worktrees/w/make.py"]])
        #expect(items.filter { $0.kind == .command }.map { "\($0.pid) \($0.name)" }.sorted() == ["20 app", "21 make"])
    }

    /// T155: Git Bash's `timeout` starts itself again and then the command (bash -> timeout -> timeout -> PING, measured):
    /// the wrappers are no rows and the command under them is listed as a shell's (another session's `timeout 580
    /// ./r2-dogrula.sh` was not listed at all).
    @Test func aWrappedCommandIsTheRowNotItsWrapper() {
        let timeout = "C:\\Program Files\\Git\\usr\\bin\\timeout.exe"
        let items = Self.inSession([Self.p(30, 13584, timeout, age: 60), Self.p(31, 30, timeout, age: 60),
                                    Self.p(32, 31, "C:\\WINDOWS\\system32\\PING.EXE", age: 60)])
        #expect(items.filter { $0.kind == .command }.map { "\($0.pid) \($0.name) \($0.detail)" } == ["32 PING Claude Code · steinra"])
    }

    /// T156: an interpreter's row is named by its script ("napper", not "python"; the probe showed two "python" rows).
    @Test func aScriptsRowIsNamedByItsScript() {
        let items = Self.inSession([Self.p(40, 13584, Self.python, age: 60)],
                                   args: [40: ["python", "C:/Users/me/AppData/Local/Temp/napper.py"]])
        #expect(items.first { $0.pid == 40 }?.name == "napper")
    }

    /// T157 (the Mac's T146): a script driving ffmpeg is one job - one render row under the script's name, with both
    /// processes' memory and CPU; the probe showed a "python" command row and an "ffmpeg, feeder" render row.
    @Test func aScriptsRenderIsItsOneRenderRow() {
        let items = Self.inSession([Self.p(50, 13584, Self.python, bytes: 8, age: 60),
                                    Self.p(51, 50, Self.ffmpeg, bytes: 23, age: 59)],
                                   busy: [50: 1, 51: 80], args: [50: ["python", "C:/x/feeder.py"]])
        #expect(items.filter { $0.kind != .claudeSession }.map { "\($0.kind) \($0.pid) \($0.name) \($0.bytes)" } == ["render 50 feeder 31"])
        #expect(abs((items.first { $0.pid == 50 }?.cpuPercent ?? 0) - 81) < 0.01)
    }

    /// T168: a Blender held by a pause whose blocked threads keep their old wait reason (isSuspended false, isHeld true,
    /// 0 % CPU) is still a paused render row - read as running and idle it was no row at all.
    @Test func aHeldRenderIsAPausedRenderRow() {
        let held = WinProcess(pid: 70, ppid: 13584, path: Self.blender, bytes: 600, started: Self.t0.addingTimeInterval(-600),
                              isSuspended: false, isHeld: true)
        let row = Self.inSession([held]).first { $0.pid == 70 }
        #expect(row?.kind == .render)
        #expect(row?.isPaused == true)
    }

    /// T158: ffmpeg is a render once it has lasted `minCommandAge` or is paused: a script's 0.5 s calls were renders,
    /// counted in Renders and telling the gate a render ran.
    @Test func aShortFfmpegCallIsNoRender() {
        let items = Self.inSession([Self.p(60, 13584, Self.ffmpeg, age: 3), Self.p(61, 13584, Self.ffmpeg, age: 3, suspended: true),
                                    Self.p(62, 13584, Self.ffmpeg, age: 30)])
        #expect(items.filter { $0.kind == .render }.map(\.pid).sorted() == [61, 62])
    }

    static let laptop: [WinProcess] = [
        p(9996, 900, "C:\\Windows\\explorer.exe", age: 9000),
        p(14660, 9996, app, bytes: 300, age: 5000),
        p(16840, 14660, app, bytes: 200, age: 4900),
        p(11564, 14660, app, bytes: 50, age: 4900),
        p(2964, 11564, code, age: 3000),
        p(5904, 11564, code, age: 2000),
        p(4890, 2964, code, age: 2900),  // a Claude Code helper inside session 2964: not a session of its own
        p(13584, 2964, "C:\\Program Files\\Git\\bin\\bash.exe", age: 700),
        p(2500, 13584, bash, age: 700),
        // The detached Blender: bash -> bash -> a dead pid (4848), working inside the clips session's folder.
        p(5736, 4848, bash, age: 650),
        p(2396, 5736, bash, age: 640),
        p(3512, 2396, blender, bytes: 600, age: 600),
        p(6900, 5904, "C:\\WINDOWS\\System32\\cmd.exe", age: 300),
        p(15380, 6900, "C:\\WINDOWS\\System32\\WindowsPowerShell\\v1.0\\powershell.exe", age: 300),
        p(15381, 15380, "C:\\WINDOWS\\System32\\conhost.exe", age: 300),
        p(15382, 15380, "C:\\Python311\\python.exe", age: 200),
        p(15383, 2500, "C:\\Program Files\\Git\\usr\\bin\\grep.exe", age: 3),
    ]
    static let cwd: [Int32: String] = [2964: clips, 5904: "C:\\Users\\me\\Desktop\\steinra\\",
                                       3512: clips + "clips-app\\blender-poc\\pilot\\",
                                       2396: clips + "clips-app\\blender-poc\\pilot\\"]

    /// T173: a helper left by a Claude that quit or crashed has no Claude parent either; whichever outermost process the
    /// walk met last gave the row its pid, so Pause or Stop on "Claude" could reach that helper instead of the app. The
    /// app is the outermost process with helpers of its own, whatever order Windows lists them in.
    @Test func theClaudeRowIsTheAppNotAnOrphanedHelper() {
        let explorer = Self.p(9996, 900, "C:\\Windows\\explorer.exe", age: 9000)
        let main = Self.p(14660, 9996, Self.app, age: 5000)
        let helpers = [Self.p(16840, 14660, Self.app, age: 4900), Self.p(16841, 14660, Self.app, age: 4900)]
        let older = Self.p(7000, 4242, Self.app, age: 8000)   // its parent 4242 is gone
        let newer = Self.p(30000, 4243, Self.app, age: 100)
        for ps in [[explorer, older, main, newer] + helpers, [explorer] + helpers + [newer, main, older],
                   [explorer, newer] + helpers + [older, main]] {
            let row = Self.find(ps).first { $0.kind == .claudeApp }
            #expect(row?.pid == 14660 && row?.started == main.started)
            #expect(row?.bytes == 500, "the orphans' memory still counts for Claude")
        }
        let alone = Self.find([explorer, older]).first { $0.kind == .claudeApp }
        #expect(alone?.pid == 7000, "with no app left the orphan is the row")
    }

    @Test func theLaptopsTreeReadsAsTheMacsRows() {
        let items = Self.find(Self.laptop, busy: [3512: 990, 14660: 2, 16840: 1], cwd: Self.cwd,
                              args: [15382: ["C:\\Python311\\python.exe", "-I", "C:\\work\\agent.py"]])
        let rows = items.map { "\($0.kind) \($0.name) \($0.detail) \($0.pid)" }
        #expect(rows == [
            "render blender Claude Code · clips 3512",
            "command agent Claude Code · steinra 15382",  // named by its script (T156)
            "claudeSession Claude Code clips 2964",
            "claudeSession Claude Code steinra 5904",
            "claudeApp Claude  14660",
        ])
        let blender = items[0]
        #expect(blender.session == 2964)
        let app = items[4]
        #expect(app.bytes == 550)
        #expect(app.cpuPercent.map { abs($0 - 3) < 0.001 } == true)
    }

    /// A Blender under 50 % is open, not rendering: a command; paused (every thread suspended), a render again.
    @Test func blenderIsARenderWhenBusyOrPaused() {
        let idle = Self.find(Self.laptop, busy: [3512: 3], cwd: Self.cwd)
        #expect(idle.first { $0.pid == 3512 }?.kind == .command)
        var paused = Self.laptop
        paused[11] = Self.p(3512, 2396, Self.blender, age: 600, suspended: true)
        let row = Self.find(paused, cwd: Self.cwd).first { $0.pid == 3512 }
        #expect(row?.kind == .render)
        #expect(row?.isPaused == true)
    }

    /// A reused pid: a "parent" that started after its child is not its parent, so the child's chain is broken, not
    /// tied to whoever holds the pid now.
    @Test func aParentYoungerThanItsChildIsNotItsParent() {
        let ps = [Self.p(2964, 11564, Self.code, age: 3000), Self.p(13584, 2964, Self.bash, age: 50),
                  Self.p(77, 13584, "C:\\tools\\job.exe", age: 400)]
        let items = Self.find(ps, cwd: [2964: Self.clips])
        #expect(!items.contains { $0.pid == 77 })
        #expect(WinWork.tree(of: 13584, in: ps) == [13584])
    }

    /// Terminal: a shell the owner opened (under Windows Terminal or Explorer); an app's: the program above the shell.
    @Test func originIsTerminalOrTheStartingProgram() {
        let ps = [Self.p(10, 1, "C:\\Program Files\\WindowsApps\\Microsoft.WindowsTerminal_1\\WindowsTerminal.exe"),
                  Self.p(11, 10, "C:\\Program Files\\PowerShell\\7\\pwsh.exe"),
                  Self.p(12, 11, "C:\\tools\\ffmpeg.exe"),
                  Self.p(20, 1, "C:\\Users\\me\\AppData\\Local\\Programs\\Microsoft VS Code\\Code.exe"),
                  Self.p(21, 20, "C:\\WINDOWS\\System32\\cmd.exe"),
                  Self.p(22, 21, "C:\\tools\\node.exe"),
                  Self.p(30, 1, "C:\\WINDOWS\\System32\\svchost.exe"),
                  Self.p(31, 30, "C:\\WINDOWS\\System32\\cmd.exe"),
                  Self.p(32, 31, "C:\\tools\\job.exe")]
        let items = Self.find(ps)
        #expect(items.map { "\($0.kind) \($0.name) \($0.detail) \($0.byAppOrAgent)" } == [
            "render ffmpeg Terminal false", "command node Code true",
        ])
    }

    /// Claude Code's own hooks run a session's background jobs (bg-guard: bash -> python bg_guard.py -> bash -> bash ->
    /// the job, measured 2026-11-28) and detach from it, so the chain breaks above them: the wrapper is not the job's
    /// starter, and the job is tied to the session whose folder it works in.
    @Test func claudeCodesOwnWrapperIsNotTheStarter() {
        let ps = [Self.p(5904, 11564, Self.code, age: 2000),
                  Self.p(6888, 4380, "C:\\Program Files\\Git\\usr\\bin\\bash.exe", age: 30),
                  Self.p(6636, 6888, "C:\\Users\\me\\AppData\\Local\\Python\\bin\\python3.exe", age: 30),
                  Self.p(5800, 6636, Self.bash, age: 30),
                  Self.p(1632, 5800, Self.bash, age: 30),
                  Self.p(3644, 1632, "C:\\WINDOWS\\system32\\PING.EXE", age: 29)]
        let args: [Int32: [String]] = [6636: ["python3.exe", "-I", "C:/Users/me/.claude/hooks/bg_guard.py", "--limit", "600", "--",
                                              "ping -n 500 127.0.0.1"]]
        // The wrapper works in the session's folder too (seen on the laptop: it was listed as "python3 · Claude Code · steinra").
        let items = Self.find(ps, cwd: [5904: "C:\\Users\\me\\Desktop\\steinra\\",
                                        3644: "C:\\Users\\me\\Desktop\\steinra\\Macos-Optimization\\",
                                        6636: "C:\\Users\\me\\Desktop\\steinra\\Macos-Optimization\\"], args: args)
        let ping = items.first { $0.pid == 3644 }
        #expect(ping?.detail == "Claude Code · steinra")
        #expect(ping?.session == 5904)
        #expect(ping?.byAppOrAgent == false)
        // The wrapper itself is the session's machinery, not a job: no row, no Pause, never joins an order.
        #expect(!items.contains { $0.pid == 6636 })
    }

    /// T153: Claude Code starts a stdio MCP server through Node's shell (claude -> cmd /d /s /c npx -> node npx-cli ->
    /// cmd /c -> node server, measured on the laptop 2026-12-18: 5 sessions gave 10 idle "node" rows and "Jobs running:
    /// 11" for one job). The server is the session's machinery, not a job; so are the Claude app's own MCP server and a
    /// browser's native messaging hosts (chrome -> cmd -> chrome-native-host, chrome -> cmd -> node; the three rows left
    /// on the first fix's build, the same day). The same session's PowerShell tool also runs under a cmd (claude -> cmd
    /// /q /d /s /c chcp & powershell, measured the same day), and its jobs stay rows, as do the Bash tool's.
    @Test func anAppsHelperServerIsNotAJobButASessionsToolJobIs() {
        let cmd = "C:\\WINDOWS\\system32\\cmd.exe", node = "C:\\Program Files\\nodejs\\node.exe"
        let chrome = "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe"
        let ps = [Self.p(14660, 9996, Self.app, age: 5000),
                  Self.p(13676, 14660, cmd, age: 4000), Self.p(13124, 13676, node, age: 4000),
                  Self.p(10484, 13124, cmd, age: 3990), Self.p(8576, 10484, node, age: 3990),
                  Self.p(17644, 9996, chrome, age: 3000),
                  Self.p(19780, 17644, cmd, age: 2000), Self.p(20164, 19780, "C:\\Users\\me\\Claude-NativeHost\\chrome-native-host.exe", age: 2000),
                  Self.p(19228, 17644, cmd, age: 2000), Self.p(19852, 19228, node, age: 2000),
                  Self.p(5904, 11564, Self.code, age: 2000),
                  // The MCP server's two Node processes.
                  Self.p(9196, 5904, cmd, age: 1900), Self.p(1352, 9196, node, age: 1900),
                  Self.p(6032, 1352, cmd, age: 1890), Self.p(11352, 6032, node, age: 1890),
                  // A job from the PowerShell tool, and one from the Bash tool.
                  Self.p(6552, 5904, cmd, age: 60),
                  Self.p(16780, 6552, "C:\\WINDOWS\\System32\\WindowsPowerShell\\v1.0\\powershell.exe", age: 60),
                  Self.p(4000, 16780, node, age: 59),
                  Self.p(13584, 5904, Self.bash, age: 60), Self.p(4100, 13584, "C:\\tools\\job.exe", age: 59)]
        let items = Self.find(ps, cwd: [5904: "C:\\Users\\me\\Desktop\\steinra\\"])
        #expect(!items.contains { [1352, 11352, 13124, 8576, 20164, 19852].contains($0.pid) })
        #expect(items.filter { $0.kind == .command }.map { "\($0.pid) \($0.detail)" }.sorted() == [
            "4000 Claude Code · steinra", "4100 Claude Code · steinra",
        ])
    }

    /// Two sessions in nested folders (the laptop's `steinra\` and `steinra\Macos-Optimization\`, 2026-12-06): a job
    /// whose chain broke belongs to the session whose folder is nearest to it, whichever session Windows lists first.
    @Test func aBrokenChainJobGoesToTheNearestSessionFolder() {
        let outer = "C:\\Users\\me\\Desktop\\steinra\\", inner = outer + "Macos-Optimization\\"
        let ps = [Self.p(5904, 11564, Self.code, age: 2000), Self.p(7000, 11564, Self.code, age: 1000),
                  Self.p(6888, 4380, Self.bash, age: 30), Self.p(3644, 6888, "C:\\tools\\job.exe", age: 29)]
        for (first, second) in [(5904, 7000), (7000, 5904)] as [(Int32, Int32)] {
            let ordered = ps.filter { $0.pid == first } + ps.filter { $0.pid == second } + ps.filter { $0.pid != first && $0.pid != second }
            let job = Self.find(ordered, cwd: [5904: outer, 7000: inner, 3644: inner + "Sources\\"]).first { $0.pid == 3644 }
            #expect(job?.session == 7000, "sessions listed \(first) first")
            #expect(job?.detail == "Claude Code · Macos-Optimization")
        }
    }

    /// Steinra's own processes are not the owner's work; neither is anything it starts.
    @Test func steinraAndItsChildrenAreNotJobs() {
        let ps = [Self.p(5, 1, "C:\\Users\\me\\AppData\\Local\\Programs\\Steinra\\Steinra.exe"),
                  Self.p(6, 5, "C:\\WINDOWS\\System32\\cmd.exe"), Self.p(7, 6, "C:\\tools\\job.exe")]
        #expect(Self.find(ps, own: 5).isEmpty)
    }

    @Test func treeReachesEveryDescendant() {
        #expect(WinWork.tree(of: 5904, in: Self.laptop) == [5904, 6900, 15380, 15381, 15382])
    }

    /// Pausing or stopping a session reaches its shells, never a job with a row of its own under it (python 15382 here,
    /// which may be first in the run order) nor Steinra.
    @Test func treeLeavesOtherRowsAndSteinraOut() {
        #expect(WinWork.tree(of: 5904, in: Self.laptop, otherRoots: [15382, 2964]) == [5904, 6900, 15380, 15381])
        #expect(WinWork.tree(of: 5904, in: Self.laptop, never: [15380]) == [5904, 6900])
        #expect(WinWork.tree(of: 5904, in: Self.laptop, never: [5904]).isEmpty)
    }

    @Test func claudeCodeIsTheCLINotTheApp() {
        #expect(WinWork.isClaudeCode(Self.code))
        #expect(WinWork.isClaudeCode("C:\\Users\\x\\.local\\bin\\claude.exe"))
        #expect(!WinWork.isClaudeCode(Self.app))
        #expect(WinWork.isClaudeApp("C:\\Users\\x\\AppData\\Local\\AnthropicClaude\\app-1.0.0\\claude.exe"))
        #expect(WinWork.normalisedFolder("C:\\A") == "c:\\a\\")
        #expect(!"c:\\ab\\".hasPrefix(WinWork.normalisedFolder("C:\\A")))
    }

    /// T117: a GPU user is traced up to the gate job it runs under through `parentPID`, and a parent pid that Windows
    /// reused for a younger process is no parent. 500 = a gate job (cmd) -> 510 python using the GPU; 900 = a GPU
    /// process whose own parent (pid 500 then) is gone, pid 500 taken by the job started after it.
    @Test func aGPUUserIsTracedToItsJobButNotThroughAReusedParentPID() {
        let s: UInt64 = 1_000_000_000
        let ps = [Self.p(400, 1, Self.bash, age: 900), Self.p(500, 400, "C:\\Windows\\System32\\cmd.exe", age: 60),
                  Self.p(510, 500, "C:\\Python315\\python.exe", age: 50), Self.p(900, 500, "C:\\msedge.exe", age: 300)]
        let parent = WinWork.parentPID(in: ps)
        #expect(parent(510) == 500)
        #expect(parent(900) == nil)
        #expect(parent(777) == nil)
        func seen(_ nanos: [Int32: UInt64]) -> Set<String> {
            GPUUse.seen(jobs: ["train": 500], reading: GPUHolders.Reading(at: Self.t0, gpuNanos: nanos, names: [:]), parent: parent)
        }
        #expect(seen([510: 4 * s]) == ["train"])
        #expect(seen([900: 40 * s]).isEmpty)
    }

    // MARK: - T182, the Mac's 9044c24d: one job, one row

    /// A command a listed command started, through a shell or not (`python train.py` -> `bash -c` -> `python worker.py`,
    /// `npm run dev` -> node), is inside the outer row: one row with every process's memory and CPU, and Pause and Stop
    /// on it reach all of it, since no other row's subtree stops the walk. Two rows paused only the outer one.
    @Test func whatACommandStartsIsInsideItsRow() {
        let node = "C:\\Program Files\\nodejs\\node.exe"
        let items = Self.inSession([Self.p(80, 13584, Self.python, bytes: 10, age: 60), Self.p(81, 80, Self.bash, bytes: 1, age: 59),
                                    Self.p(82, 81, Self.python, bytes: 20, age: 58), Self.p(83, 80, node, bytes: 40, age: 58)],
                                   busy: [80: 2, 82: 30, 83: 8],
                                   args: [80: ["python", "C:/x/train.py"], 82: ["python", "C:/x/worker.py"]])
        let rows = items.filter { $0.kind != .claudeSession }
        #expect(rows.map { "\($0.kind) \($0.pid) \($0.name) \($0.bytes)" } == ["command 80 train 71"])
        #expect(abs((rows.first?.cpuPercent ?? 0) - 40) < 0.01)
        let all = Self.session + [Self.p(80, 13584, Self.python), Self.p(81, 80, Self.bash), Self.p(82, 81, Self.python), Self.p(83, 80, node)]
        #expect(WinWork.tree(of: 80, in: all, otherRoots: Set(items.map(\.pid)).subtracting([80])) == [80, 81, 83, 82])
    }

    /// A render a render started (Unreal -> ffmpeg) is the outer render's row: Pause on Unreal left ffmpeg running.
    @Test func aRenderUnderARenderIsOneRow() {
        let unreal = "C:\\Program Files\\Epic Games\\UE_5.7\\Engine\\Binaries\\Win64\\UnrealEditor.exe"
        let items = Self.inSession([Self.p(100, 13584, unreal, bytes: 500, age: 120), Self.p(101, 100, Self.ffmpeg, bytes: 30, age: 30)],
                                   busy: [100: 300, 101: 90])
        #expect(items.filter { $0.kind == .render }.map { "\($0.pid) \($0.bytes)" } == ["100 530"])
    }

    /// A Blender or Unreal window the owner opened himself (from Start, Explorer above it) is never in the run order nor
    /// the conductor's, however busy (owner, 2026-12-19); a headless one an agent started is managed, and a window an
    /// agent opened that renders nothing now joins only once the owner adds it.
    @Test func theOwnersOwnEditorIsNeverManaged() {
        let explorer = Self.p(9996, 900, "C:\\Windows\\explorer.exe", age: 9000)
        // Only the session's folder is read: a window in that folder would be the session's (the broken-chain rule).
        let items = Self.find(Self.session + [explorer, Self.p(110, 9996, Self.blender, age: 600),
                                              Self.p(111, 13584, Self.blender, age: 300), Self.p(112, 13584, Self.blender, age: 300)],
                              busy: [110: 400, 111: 400, 112: 2], cwd: [5904: Self.steinra],
                              args: [111: ["blender.exe", "-b", "scene.blend", "-a"]])
        func row(_ pid: Int32) -> WorkItem? { items.first { $0.pid == pid } }
        #expect(row(110)?.kind == .render)
        #expect(row(110)?.isOwnersEditor == true)
        #expect(row(110)?.joinsOrder == false)
        #expect(row(111)?.isOwnersEditor == false)
        #expect(row(111)?.joinsOrder == true)
        #expect(row(112)?.kind == .command)
        #expect(row(112)?.isOpenEditor == true)
        #expect(ActiveWork.autoManaged(items) { _ in false }.map(\.pid) == [111])
    }

    /// CPU % over a gap longer than three refreshes (the laptop asleep, the page closed for an hour) says nothing about
    /// now: a render at 600 % read as 20 %. Such a read is no reading.
    @Test func aLongGapGivesNoCPUReading() {
        let ps = Self.session + [Self.p(120, 13584, Self.python, cpu: 1_000_000_000, age: 600)]
        var later = ps
        later[2].cpuNanos += 3600 * 6 * 1_000_000_000
        let cwd = Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, Self.steinra) })
        let previous = Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, $0.cpuNanos) })
        let row = WinWork.find(later, previous: previous, interval: 3600, now: Self.t0, cwd: { cwd[$0] }).first { $0.pid == 120 }
        #expect(row != nil)
        #expect(row?.cpuPercent == nil)
    }

    /// Claude Code installed by npm runs as `node ...\node_modules\@anthropic-ai\claude-code\cli.js`: a session, and
    /// what its shell starts is that session's job.
    @Test func claudeCodeFromNpmIsASession() {
        let node = "C:\\Program Files\\nodejs\\node.exe"
        let ps = [Self.p(130, 11564, node, age: 2000), Self.p(131, 130, Self.bash, age: 60), Self.p(132, 131, "C:\\tools\\job.exe", age: 59)]
        let items = Self.find(ps, cwd: [130: Self.steinra],
                              args: [130: [node, "C:\\Users\\me\\AppData\\Roaming\\npm\\node_modules\\@anthropic-ai\\claude-code\\cli.js"]])
        #expect(items.map { "\($0.kind) \($0.pid) \($0.detail)" } == ["command 132 Claude Code · steinra", "claudeSession 130 steinra"])
    }
}
