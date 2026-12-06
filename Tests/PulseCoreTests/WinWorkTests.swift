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
                     args: [Int32: [String]] = [:]) -> [WorkItem] {
        let previous = Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, $0.cpuNanos) })
        let now = ps.map { q -> WinProcess in
            var q = q
            q.cpuNanos += UInt64((busy[q.pid] ?? 0) / 100 * 2e9)
            return q
        }
        return WinWork.find(now, previous: previous, interval: 2, now: t0, ownPID: own, cwd: { cwd[$0] }, arguments: { args[$0] })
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

    @Test func theLaptopsTreeReadsAsTheMacsRows() {
        let items = Self.find(Self.laptop, busy: [3512: 990, 14660: 2, 16840: 1], cwd: Self.cwd,
                              args: [15382: ["C:\\Python311\\python.exe", "-I", "C:\\work\\agent.py"]])
        let rows = items.map { "\($0.kind) \($0.name) \($0.detail) \($0.pid)" }
        #expect(rows == [
            "render blender Claude Code · clips 3512",
            "command python Claude Code · steinra 15382",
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
}
