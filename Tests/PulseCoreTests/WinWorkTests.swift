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
                     args: [Int32: [String]] = [:], pipes: Set<Int32> = [], gateNames: [Int32: String] = [:], chats: [Int32: String] = [:], asked: [String] = []) -> [WorkItem] {
        let previous = Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, $0.cpuNanos) })
        let now = ps.map { q -> WinProcess in
            var q = q
            q.cpuNanos += UInt64((busy[q.pid] ?? 0) / 100 * 2e9)
            return q
        }
        return WinWork.find(now, previous: previous, interval: 2, now: t0, ownPID: own, cwd: { cwd[$0] }, arguments: { args[$0] },
                            readsPipe: { pipes.contains($0) }, isCygwin: { $0.lowercased().hasPrefix(gitBin.lowercased()) },
                            gateNames: gateNames, chatName: { chats[$0] }, asked: asked, home: "C:\\Users\\me")
    }

    /// T222 (the Mac's T210, the owner over a render: which agent renders, its name is not written): a session and what it started carry the
    /// name he gave the chat.
    @Test func aJobCarriesItsChatsName() {
        let ps = Self.session + [Self.p(70, 13584, Self.python, age: 60)]
        let folders = Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, Self.steinra) }), args: [Int32: [String]] = [70: ["python.exe", "render.py"]]
        let named = Self.find(ps, cwd: folders, args: args, chats: [5904: "steinra-agent w11"])
        #expect(named.first { $0.kind == .claudeSession }?.detail == "steinra-agent w11")
        #expect(named.first { $0.pid == 70 }?.detail == "Claude Code · steinra-agent w11", "\(named)")
        #expect(Self.find(ps, cwd: folders, args: args).first { $0.pid == 70 }?.detail == "Claude Code · steinra", "without one, its folder")
    }

    /// A job whose starter is gone belongs to the chat at work in its folder; with two there nobody can say which, and the folder is named.
    @Test func aJobWithNobodyAboveItIsNamedByItsFolder() {
        let other = Self.p(5905, 11564, Self.code, age: 1900), alone = Self.p(71, 6666, Self.python, age: 60), away = Self.p(72, 6667, Self.python, age: 60)
        let args: [Int32: [String]] = [71: ["python.exe", "a.py"], 72: ["python.exe", "b.py"]], chats: [Int32: String] = [5904: "one", 5905: "two"]
        let film = "C:\\Users\\me\\Desktop\\film\\shots\\"
        func detail(_ ps: [WinProcess], _ pid: Int32) -> WorkItem? {
            Self.find(ps, cwd: [5904: Self.steinra, 5905: Self.steinra, 71: Self.steinra + "sub\\", 72: film], args: args, chats: chats).first { $0.pid == pid }
        }
        #expect(detail(Self.session + [alone], 71)?.detail == "Claude Code · one")
        #expect(detail(Self.session + [other, alone], 71)?.detail == "Claude Code · steinra")
        // No chat works there: left behind, and its project says whose it was.
        let left = detail(Self.session + [away], 72)
        #expect(left?.isLeftBehind == true && left?.detail == "shots" && left?.session == nil && left?.byAppOrAgent == false, "\(String(describing: left))")
    }

    /// T223 (the Mac's T221): two chats in one folder, one of them closes: the render it left behind keeps the name it had.
    @Test func aJobKeepsItsNameWhenAChatOfItsFolderCloses() {
        let other = Self.p(5905, 11564, Self.code, age: 1900), left = Self.p(71, 6666, Self.python, age: 60), chats: [Int32: String] = [5904: "one", 5905: "two"]
        let job = Self.p(73, 6668, Self.steinraExe, age: 60), step = Self.p(74, 73, Self.python, age: 59)
        var lastRows: [WorkItem] = []
        func look(_ ps: [WinProcess], last: [WorkItem] = []) -> [Int32: String] {
            let rows = WinWork.find(ps + [left, job, step], previous: [:], interval: 0, now: Self.t0, cwd: { _ in Self.steinra },
                                    arguments: { [71: ["python.exe", "a.py"], 74: ["python.exe", "b.py"]][$0] }, chatName: { chats[$0] }, last: last, home: "C:\\Users\\me")
            lastRows = rows
            return Dictionary(uniqueKeysWithValues: rows.filter { [71, 74].contains($0.pid) }.map { ($0.pid, $0.detail) })
        }
        let both = look(Self.session + [other]), rows = lastRows, alone = look(Self.session)
        #expect(both == [71: "Claude Code · steinra", 74: "Claude Code · steinra"] && alone == [71: "Claude Code · one", 74: "Claude Code · one"], "\(both) \(alone)")
        #expect(look(Self.session, last: rows) == both, "the chat beside it took them over")
        #expect(look([], last: rows) == both, "the last chat closed too")
    }

    /// T223 (the Mac's T221): a job that waits is named by who stands above its `steinra run`, as its row once it starts. One he asked for in a
    /// terminal in an agent's folder carried that agent's name.
    @Test func aWaitingJobIsNamedByWhoStandsAboveIt() {
        let terminal = Self.p(900, 4, "C:\\Program Files\\WindowsApps\\WindowsTerminal.exe"), shell = Self.p(901, 900, "C:\\Windows\\System32\\cmd.exe")
        let clients = [Self.p(80, 13584, Self.steinraExe, age: 60), Self.p(81, 901, Self.steinraExe, age: 60), Self.p(82, 6666, Self.steinraExe, age: 60)]
        let film = "C:\\Users\\me\\Desktop\\film", other = Self.p(5905, 11564, Self.code, age: 1900)
        var found: [JobOwners.Found] = [], rows: [Int32: String] = [:]
        _ = WinWork.find(Self.session + [other, terminal, shell] + clients, previous: [:], interval: 0, now: Self.t0,
                         cwd: { [5904: Self.steinra, 5905: film, 80: film, 81: film, 82: film + "\\shots"][$0] }, chatName: { [5904: "steinra-agent w11", 5905: "Film"][$0] },
                         nameless: [80, 81, 82, 99], owner: { found.append($0); rows[$0.key.pid] = $1 }, home: "C:\\Users\\me")
        #expect(Dictionary(uniqueKeysWithValues: found.map { ($0.key.pid, $0.name) }) == [80: "steinra-agent w11", 81: "Terminal", 82: "Film"], "\(found)")
        #expect(found.filter { !$0.isAbove }.map(\.key.pid) == [82], "only that one by its folder: \(found)")
        #expect(rows == [80: "Claude Code · steinra-agent w11", 81: "Terminal", 82: "Claude Code · Film"], "\(rows)")
    }

    /// T229 (the Mac's T224): the job says itself which chat started it. Two chats at work in one folder: each has its own; a closed chat's is its project's, never the one's
    /// opened there since; his own, started without a parent, is no chat's either; and what Windows does not show goes by the folder as before.
    @Test func aJobIsTheChatsItNamesItself() {
        let other = Self.p(5905, 11564, Self.code, age: 1900), film = "C:\\Users\\me\\Desktop\\film"
        let jobs = (71...75).map { Self.p($0, 6600 + $0, Self.python, age: 60) }, client = Self.p(80, 6699, Self.steinraExe, age: 60)
        let said: [Int32: StartedBy] = [71: .chat(["a"]), 72: .chat(["b", "x"]), 73: .chat(["gone"]), 74: .noChat, 80: .chat(["b"])]
        var found: [JobOwners.Found] = []
        func look(_ ps: [WinProcess], last: [WorkItem] = []) -> [Int32: WorkItem] {
            let rows = WinWork.find(ps + jobs + [client], previous: [:], interval: 0, now: Self.t0, cwd: { $0 == 5904 || $0 == 5905 || $0 == 73 ? Self.steinra : $0 == 74 ? film : Self.steinra },
                                    arguments: { ["python.exe", "job\($0).py"] }, chatName: { [5904: "one", 5905: "two"][$0] }, chatIDs: { [5904: ["a"], 5905: ["b"]][$0] ?? [] },
                                    startedBy: { said[$0.pid] }, asked: [film], last: last, nameless: [80], owner: { f, _ in found.append(f) }, home: "C:\\Users\\me")
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.pid, $0) })
        }
        let rows = look(Self.session + [other])
        #expect(rows[71]?.owner == JobOwner(name: "one", chat: 5904) && rows[71]?.detail == "Claude Code · one" && rows[71]?.session == 5904)
        #expect(rows[72]?.owner == JobOwner(name: "two", chat: 5905) && rows[72]?.session == 5905 && rows[72]?.isLeftBehind == false)
        #expect(rows[73]?.owner == JobOwner(name: "steinra") && rows[73]?.session == nil && rows[73]?.isLeftBehind == true, "its chat is closed")
        #expect(rows[74]?.owner == JobOwner(name: "film") && rows[74]?.session == nil, "his own")
        #expect(rows[75]?.owner == JobOwner(name: "steinra") && rows[75]?.detail == "Claude Code · steinra", "by the folder, and nobody can say which of the two")
        #expect(found.map(\.owner) == [JobOwner(name: "two", chat: 5905)] && found.allSatisfy(\.isAbove), "a job that waits, by the same rule")
        // The chat it names is closed: what it was called stays, and it is on no other chat's card.
        let later = look(Self.session, last: Array(rows.values))
        #expect(later[72]?.detail == "Claude Code · two" && later[72]?.owner == JobOwner(name: "two", chat: 5905) && later[72]?.session == nil)
        #expect(later[71]?.owner == JobOwner(name: "one", chat: 5904))
    }

    /// T229: a job a terminal started is no chat's for good, whatever it carries; a Git Bash program of a closed chat keeps a row; a waiting job whose chat closed keeps
    /// the name without the tag; two chats of one name in one folder are still two.
    @Test func whatAJobSaysHasItsLimits() {
        let other = Self.p(5905, 11564, Self.code, age: 1900), job = Self.p(71, 6666, Self.python, age: 60), make = Self.p(72, 6667, Self.gitBin + "make.exe", age: 60)
        let client = Self.p(80, 6699, Self.steinraExe, age: 60)
        var names: [String] = [], owners = JobOwners(), asked: [JobKey: String] = [:]
        func look(_ ps: [WinProcess], said: StartedBy?, last: [WorkItem] = [], chats: [Int32: String] = [5904: "one", 5905: "two"]) -> [Int32: WorkItem] {
            var found: [JobOwners.Found] = [], now: [JobKey: String] = [:]
            let rows = WinWork.find(ps, previous: [:], interval: 0, now: Self.t0, cwd: { _ in Self.steinra }, arguments: { ["python.exe", "job\($0).py"] },
                                    isCygwin: { $0.hasPrefix(Self.gitBin) }, chatName: { chats[$0] }, chatIDs: { [5904: ["a"], 5905: ["b"]][$0] ?? [] },
                                    startedBy: { _ in said }, last: last, askers: asked,
                                    askerOwners: Dictionary(uniqueKeysWithValues: asked.keys.compactMap { k in owners.found(k.pid)?.owner.map { (k, $0) } }),
                                    nameless: [80], owner: { found.append($0); now[$0.key] = $1 }, home: "C:\\Users\\me")
            owners.take(found)
            asked = now
            names = found.map(\.name)
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.pid, $0) })
        }
        var his = WorkItem(kind: .command, name: "job71", detail: "Terminal", cpuPercent: nil, bytes: 0, started: job.started, pid: 71)
        his.owner = nil
        let kept = look(Self.session + [job], said: .chat(["a"]), last: [his])[71]
        #expect(kept?.detail == "Terminal" && kept?.owner == nil && kept?.session == nil, "\(String(describing: kept))")

        let closed = look(Self.session + [make], said: .chat(["gone"]))[72]
        #expect(closed?.owner == JobOwner(name: "steinra") && closed?.isLeftBehind == true && closed?.session == nil, "\(String(describing: closed))")
        #expect(look(Self.session + [make], said: .noChat)[72] == nil, "his own Git Bash window's")

        _ = look(Self.session + [other, client], said: .chat(["b"]))
        #expect(names == ["two"])
        _ = look(Self.session + [client], said: .chat(["b"]))
        #expect(names == ["two"] && owners[80] == "two" && owners.found(80)?.owner == JobOwner(name: "two", chat: 5905), "\(names)")
        _ = look(Self.session + [client], said: nil)
        #expect(names == ["two"] && owners[80] == "two", "the folder's chat did not take it over: \(names)")

        let twins = look(Self.session + [other, job], said: nil, chats: [5904: "same", 5905: "same"])[71]
        #expect(twins?.owner == JobOwner(name: "same"), "nobody can say which: \(String(describing: twins?.owner))")
        // The same in the home folder, which is no project.
        func atHome(_ ps: [WinProcess]) -> JobOwner? {
            WinWork.find(ps + [job], previous: [:], interval: 0, now: Self.t0, cwd: { _ in "C:\\Users\\me" }, chatName: { _ in "same" }, home: "C:\\Users\\me").first { $0.pid == 71 }?.owner
        }
        #expect(atHome(Self.session) == JobOwner(name: "same", chat: 5904) && atHome(Self.session + [other]) == JobOwner(name: "same"))
    }

    /// T229: `python red-check.py` runs on under a chat's bg-guard whose own shell is gone, and asks for a job (cairn's, 2026-12-23): the job is the chat's, as the script is.
    /// It stood on "Other" under the script's name. An editor the chat opened hands the chat's ids on too, but has a window: what runs in it is his.
    @Test func aScriptOfAChatHandsItsChatOn() throws {
        let script = Self.p(82, 6699, Self.python, age: 300), shell = Self.p(81, 82, Self.bash, age: 200)
        let client = Self.p(80, 81, Self.steinraExe, age: 60), step = Self.p(84, 80, Self.python, age: 50)
        var waiting: JobOwners.Found?
        func look(_ ps: [WinProcess], said: StartedBy?, window: Bool = false, last: [WorkItem] = []) throws -> WorkItem {
            let rows = WinWork.find(ps + [script, shell, client, step], previous: [:], interval: 0, now: Self.t0, cwd: { _ in Self.steinra },
                                    arguments: { [82: ["python.exe", "tools\\red-check.py"], 84: ["python.exe", "step.py"]][$0] }, hasWindow: { window && $0 == 82 },
                                    chatName: { $0 == 5904 ? "one" : nil }, chatIDs: { $0 == 5904 ? ["a"] : [] }, startedBy: { _ in said }, last: last,
                                    nameless: [80], owner: { found, _ in waiting = found }, home: "C:\\Users\\me")
            return try #require(rows.first { $0.pid == 84 })
        }
        let one = JobOwner(name: "one", chat: 5904), session = Self.session + [Self.p(5905, 11564, Self.code, age: 1900)]
        let ours = try look(session, said: .chat(["a"]))
        #expect(ours.owner == one && ours.detail == "Claude Code · one" && ours.session == 5904, "\(ours)")
        #expect(waiting?.owner == one && waiting?.isAbove == true, "while it waits: \(String(describing: waiting))")
        let closed = try look([], said: .chat(["a"]), last: [ours])
        #expect(closed.owner == one && closed.detail == "Claude Code · one" && closed.session == nil, "its chat closed, the name stays: \(closed)")

        let his = try look(session, said: .chat(["a"]), window: true)
        #expect(his.owner == nil && his.detail == "red-check" && his.session == nil && waiting?.name == "red-check", "in a window of his: \(his)")
        #expect(try look(session, said: .noChat).detail == "red-check", "no chat stands behind the script")
        let late = try look([], said: .chat(["a"]))
        #expect(late.owner == JobOwner(name: "steinra") && late.detail == "steinra" && waiting?.owner == late.owner, "its chat had closed before it was first seen: its project (the Mac's T249)")
        #expect(try look([], said: .chat(["a"]), last: [late]).owner == late.owner)
        // The first read came before Windows showed what the job says: not his for good.
        let early = try look(session, said: nil)
        #expect(early.owner == nil && early.detail == "red-check")
        #expect(try look(session, said: .chat(["a"]), last: [early]).owner == one)
        // A terminal had started the script, and has closed since: his.
        var typed = early
        typed.detail = "Terminal"
        #expect(try look(session, said: .chat(["a"]), last: [typed]).owner == nil)
    }

    /// T251 (the Mac's T250): a daemon a chat once started carries that chat for good; a job he gives it from his own terminal is his. Windows does not show what a Git
    /// Bash program carries, so the job's own steps are asked, then what stands above it, the nearest first.
    @Test func theNearestSaysWhoStartedAJob() throws {
        let pueued = Self.p(90, 6700, "C:\\Tools\\pueued.exe", age: 900), shell = Self.p(91, 90, Self.bash, age: 200), client = Self.p(92, 91, Self.steinraExe, age: 60), step = Self.p(93, 92, Self.python, age: 50)
        func look(_ said: [Int32: StartedBy], steps: [WinProcess]) throws -> (row: WorkItem, waiting: JobOwners.Found) {
            var found: JobOwners.Found?
            let rows = WinWork.find(Self.session + [pueued, shell, client] + steps, previous: [:], interval: 0, now: Self.t0, cwd: { _ in Self.steinra }, chatName: { $0 == 5904 ? "one" : nil },
                                    chatIDs: { $0 == 5904 ? ["a"] : [] }, startedBy: { said[$0.pid] }, nameless: [92], owner: { f, _ in found = f }, home: "C:\\Users\\me")
            return (try #require(rows.first { $0.pid == 93 }), try #require(found))
        }
        let its = StartedBy.chat(["a"])
        for said in [[90: its, 93: .noChat], [90: its, 91: .noChat]] as [[Int32: StartedBy]] {
            let his = try look(said, steps: [step])
            #expect(his.row.owner == nil && his.row.detail == "pueued" && his.waiting.owner == nil && his.waiting.name == "pueued", "\(said): \(his)")
        }
        let chats = try look([90: .noChat, 93: its], steps: [step])
        #expect(chats.row.owner?.chat == 5904 && chats.waiting.owner?.chat == 5904, "a chat's job in a daemon of his")
        #expect(try look([90: its], steps: [step]).row.owner?.chat == 5904, "nobody nearer says anything")
    }

    /// T251 (the Mac's T250): a script in a window of his names the chat that opened the window. It is the window's, and stays so once that has closed: the script alone
    /// was named, and the next read gave its job to the chat.
    @Test func aJobOfAnAppStaysTheAppsOnceThatHasClosed() throws {
        let cursor = Self.p(95, 6701, "C:\\Users\\me\\AppData\\Local\\Programs\\cursor\\Cursor.exe", age: 900), tmux = Self.p(95, 6701, "C:\\msys64\\usr\\bin\\tmux.exe", age: 900)
        let terminal = Self.p(95, 6701, "C:\\Program Files\\WindowsApps\\WindowsTerminal.exe", age: 900)
        let script = Self.p(96, 95, Self.python, age: 300), shell = Self.p(97, 96, Self.bash, age: 200), client = Self.p(98, 97, Self.steinraExe, age: 60), step = Self.p(99, 98, Self.python, age: 50)
        for (above, windows, name) in [(cursor, [95], "Cursor"), (tmux, [], "tmux"), (terminal, [95], "Terminal")] as [(WinProcess, Set<Int32>, String)] {
            var last: [WorkItem] = [], askers: [JobKey: String] = [:]
            for (n, ps) in [[above], [], []].enumerated() as EnumeratedSequence<[[WinProcess]]> {
                var found: JobOwners.Found?, asked: [JobKey: String] = [:]
                last = WinWork.find(Self.session + ps + [script, shell, client, step], previous: [:], interval: 0, now: Self.t0, cwd: { _ in Self.steinra },
                                    arguments: { [96: ["python.exe", "pipeline.py"], 99: ["python.exe", "step.py"]][$0] }, hasWindow: { windows.contains($0) }, chatName: { $0 == 5904 ? "one" : nil },
                                    chatIDs: { $0 == 5904 ? ["a"] : [] }, startedBy: { _ in .chat(["a"]) }, last: last, askers: askers, nameless: [98],
                                    owner: { f, row in found = f; asked[f.key] = row }, home: "C:\\Users\\me")
                askers = asked
                let row = try #require(last.first { $0.pid == 99 })
                #expect(row.owner == nil && row.detail == name && found?.owner == nil && found?.name == name, "read \(n): \(row) \(String(describing: found))")
            }
        }
    }

    /// T229: a chat works while a job of its own does; else what Claude Code says. A job only the folder gives to one of two chats says nothing of either.
    @Test func aChatWorksWhileItsJobDoes() {
        func item(_ kind: WorkItem.Kind, _ pid: Int32, session: Int32? = nil, owner: JobOwner? = nil) -> WorkItem {
            WorkItem(kind: kind, name: "x", detail: "", cpuPercent: 50, bytes: 0, started: nil, pid: pid, session: session, owner: owner)
        }
        let idle = SessionActivity.State.idle(since: Self.t0)
        let items = [item(.claudeSession, 1), item(.claudeSession, 2), item(.claudeSession, 3), item(.claudeSession, 4),
                     item(.command, 11, session: 1, owner: JobOwner(name: "one", chat: 1)), item(.command, 12, session: 2, owner: JobOwner(name: "steinra"))]
        #expect(WinWork.states(items) { [1: idle, 2: idle, 3: .working][$0] } == [1: .working, 2: idle, 3: .working], "the fourth: nobody can say")
    }

    /// T258: before its job's CPU is read nobody can say whether a chat works, and its card says neither.
    @Test func aChatIsNotIdleWhileItsJobsCPUIsUnread() {
        let idle = SessionActivity.State.idle(since: Self.t0)
        func state(_ cpu: Double?, said: SessionActivity.State?, owner: JobOwner = JobOwner(name: "one", chat: 1)) -> SessionActivity.State? {
            WinWork.states([WorkItem(kind: .claudeSession, name: "Claude Code", detail: "one", cpuPercent: nil, bytes: 0, started: nil, pid: 1),
                            WorkItem(kind: .command, name: "game", detail: "", cpuPercent: cpu, bytes: 0, started: nil, pid: 11, session: 1, owner: owner)]) { _ in said }[1]
        }
        #expect(state(nil, said: idle) == nil && state(0, said: idle) == idle && state(20, said: idle) == .working && state(nil, said: .working) == .working)
        #expect(state(nil, said: idle, owner: JobOwner(name: "steinra")) == idle, "one only the folder gives to it says nothing of it")
    }

    /// T229: under a session its chat's card, under a terminal none.
    @Test func whatStandsAboveAJobGivesItsCard() {
        let terminal = Self.p(900, 4, "C:\\Program Files\\WindowsApps\\WindowsTerminal.exe"), shell = Self.p(901, 900, "C:\\Windows\\System32\\cmd.exe")
        let mine = Self.p(71, 13584, Self.python, age: 60), his = Self.p(72, 901, Self.python, age: 60)
        let rows = WinWork.find(Self.session + [terminal, shell, mine, his], previous: [:], interval: 0, now: Self.t0, cwd: { _ in Self.steinra },
                                arguments: { ["python.exe", "job\($0).py"] }, chatName: { $0 == 5904 ? "one" : nil }, startedBy: { _ in .chat(["else"]) }, home: "C:\\Users\\me")
        #expect(rows.first { $0.pid == 71 }?.owner == JobOwner(name: "one", chat: 5904))
        let one = rows.first { $0.pid == 72 }
        #expect(one?.detail == "Terminal" && one?.owner == nil)
    }

    /// T223, G3-6: two chats in one folder, one of them closes while a job waits: its row said the chat left over from the moment it started, and for good.
    @Test func aJobThatWaitedKeepsItsNameOnceItRuns() {
        let other = Self.p(5905, 11564, Self.code, age: 1900), client = Self.p(73, 6668, Self.steinraExe, age: 60), step = Self.p(74, 73, Self.python, age: 5)
        var said: [JobKey: String] = [:], shown: [String] = []
        func look(_ ps: [WinProcess], folder: String = Self.steinra, last: [WorkItem] = []) -> [WorkItem] {
            var now: [JobKey: String] = [:]
            let rows = WinWork.find(ps, previous: [:], interval: 0, now: Self.t0, cwd: { $0 == 5904 || $0 == 5905 ? Self.steinra : folder },
                                    arguments: { [74: ["python.exe", "b.py"]][$0] }, chatName: { [5904: "one", 5905: "two"][$0] }, last: last, askers: said,
                                    nameless: [73], owner: { shown.append($0.name); now[$0.key] = $1 }, home: "C:\\Users\\me")
            said = now
            return rows
        }
        func detail(_ rows: [WorkItem]) -> String? { rows.first { $0.pid == 74 }?.detail }
        _ = look(Self.session + [other, client])
        #expect(said.values.sorted() == ["Claude Code · steinra"] && shown == ["steinra"], "nobody can say which of the two: \(said)")
        _ = look(Self.session + [client])
        #expect(said.values.sorted() == ["Claude Code · steinra"], "\(said)")
        let started = look(Self.session + [client, step])
        #expect(detail(started) == "Claude Code · steinra", "the chat beside it took it over")
        #expect(detail(look(Self.session + [client, step], last: started)) == "Claude Code · steinra", "and it stays")
        // Nobody works in its folder any more: it is still the one's it waited as.
        said = [JobKey(pid: 73, started: client.started): "Claude Code · one"]
        #expect(detail(look([client, step], folder: "C:\\Users\\me\\Desktop\\film")) == "Claude Code · one")
        said = [:]
        #expect(detail(look([client, step], folder: "C:\\Users\\me\\Desktop\\film")) == "film")
    }

    /// Q1: a chat in the home folder gave its name to every job without a parent, whatever project it worked in.
    @Test func aChatInTheHomeFolderNamesNoOthersJob() {
        let job = Self.p(71, 6666, Self.python, age: 60), args: [Int32: [String]] = [71: ["python.exe", "a.py"]]
        let row = Self.find(Self.session + [job], cwd: [5904: "C:\\Users\\me\\", 71: Self.steinra + "sub\\"], args: args, chats: [5904: "everything"], asked: [Self.steinra]).first { $0.pid == 71 }
        #expect(row?.detail == "Claude Code · steinra" && row?.session == 5904, "\(String(describing: row))")
    }

    /// Q2: an editor opened from its shortcut works in its program's folder, which is nobody's project.
    @Test func hisOwnEditorIsNoProjectsJob() {
        let blender = Self.p(80, 4, "C:\\Users\\me\\AppData\\Local\\Programs\\Blender Foundation\\Blender 5.2\\blender.exe", age: 60)
        func detail(_ folder: String) -> String? { Self.find([blender], busy: [80: 300], cwd: [80: folder]).first { $0.pid == 80 }?.detail }
        #expect(detail("C:\\Users\\me\\AppData\\Local\\Programs\\Blender Foundation\\Blender 5.2\\") == "")
        #expect(detail("C:\\Program Files\\Some Launcher") == "" && detail("C:\\Users\\me\\Desktop\\film") == "film")
    }

    /// Q3: a waiting job is its asker's, whatever folder it was asked from.
    @Test func theSessionAboveAWaitingJobIsFound() {
        let ps = Self.session + [Self.p(90, 13584, "C:\\Users\\me\\.local\\bin\\steinra.exe", age: 5), Self.p(91, 6666, Self.python, age: 5)]
        #expect(WinWork.session(above: 90, among: [5904], in: ps) == 5904 && WinWork.session(above: 91, among: [5904], in: ps) == nil)
        #expect(WinWork.session(above: 90, among: [], in: ps) == nil)
    }
    static let gitBin = "C:\\Program Files\\Git\\usr\\bin\\"

    /// The Mac's 2026-12-18 My jobs fixes, as the laptop's live probe of the same day found them on Windows: one Bash
    /// tool session (5904 -> bash 13584) running each shape. `cwd` puts every process in the session's folder.
    static let session = [p(5904, 11564, code, age: 2000), p(13584, 5904, bash, age: 700)]
    static let steinra = "C:\\Users\\me\\Desktop\\steinra\\"
    static let python = "C:\\Users\\me\\AppData\\Local\\Python\\bin\\python.exe"
    static let steinraExe = "C:\\Users\\me\\.local\\bin\\steinra.exe"
    static let ffmpeg = "C:\\Users\\me\\AppData\\Local\\Microsoft\\WinGet\\Packages\\Gyan.FFmpeg\\bin\\ffmpeg.exe"
    static func inSession(_ ps: [WinProcess], busy: [Int32: Double] = [:], args: [Int32: [String]] = [:],
                          pipes: Set<Int32> = []) -> [WorkItem] {
        let all = session + ps
        return find(all, busy: busy, cwd: Dictionary(uniqueKeysWithValues: all.map { ($0.pid, steinra) }), args: args, pipes: pipes)
    }

    /// T183 (the Mac's cc0839e7): what only passes a job's output on is no job. Seen live 2026-12-19: Git Bash's
    /// `python x | findstr` (each side under a forked bash that stays while a Windows program runs) and cmd's
    /// `ping | findstr` stood as `findstr` rows beside their writers. A `rg` reading no pipe stays a command.
    @Test func whatOnlyPassesAJobsOutputOnIsNoJob() {
        let win = "C:\\WINDOWS\\system32\\", rg = "C:\\Users\\me\\.cargo\\bin\\rg.exe"
        let items = Self.inSession([Self.p(50, 13584, Self.bash, age: 60), Self.p(51, 50, Self.python, age: 60),
                                    Self.p(52, 13584, Self.bash, age: 60), Self.p(53, 52, win + "findstr.exe", age: 60),
                                    Self.p(54, 13584, Self.bash, age: 60), Self.p(55, 54, rg, age: 60),
                                    Self.p(56, 13584, win + "cmd.exe", age: 60), Self.p(57, 56, win + "PING.EXE", age: 60),
                                    Self.p(58, 56, win + "findstr.exe", age: 60), Self.p(59, 13584, rg, age: 60)],
                                   args: [51: ["python", "C:/Users/me/Desktop/steinra/train.py"]], pipes: [53, 55, 58])
        #expect(items.filter { $0.kind == .command }.map { "\($0.pid) \($0.name)" }.sorted()
                == ["51 train", "57 PING", "59 rg"])
    }

    /// T306: his page had a card with nothing but "tail · CPU 0% · 0 MB · 5h 29m so far · end not known yet", left by a chat closed hours before. It waits for a file's next line as
    /// `sleep` waits for the clock: from a chat's shell, under `timeout` and left behind by its shell alike.
    @Test func aTailThatFollowsAFileIsNoJob() {
        let places: [(pid: Int32, parent: Int32)] = [(40, 13584), (42, 41), (43, 9043)]
        func listed(_ program: String) -> [Int32] {
            let ps = [Self.p(41, 13584, Self.gitBin + "timeout.exe", age: 60)] + places.map { Self.p($0.pid, $0.parent, Self.gitBin + program, age: 20_000) }
            return Self.inSession(ps).filter { $0.kind == .command }.map(\.pid).sorted()
        }
        #expect(listed("make.exe") == [40, 42, 43], "set up: a job in each of the places has a row")
        #expect(listed("tail.exe").isEmpty && listed("sleep.exe").isEmpty)
    }

    /// T189, measured 2026-12-19: every Git Bash program (`usr\bin`) has a dead Windows parent - the bash it forked
    /// exits at once - in all 11 shapes tried (`&`, pipeline, `exec`, subshell, `timeout`, `nohup`), so `rsync a b &`
    /// and msys `make` had no row. Such a program inside a session's folder is that session's command; outside every
    /// session's folder, too young, a filter on a pipe, a `sleep`, or a Windows program whose parent is gone it is none.
    @Test func gitBashsOwnProgramsWithAGoneParentAreTheirSessionsCommands() throws {
        let documents = "C:\\Users\\me\\Documents\\"
        let ps = Self.session + [Self.p(70, 9070, Self.gitBin + "rsync.exe", age: 60),
                                 Self.p(71, 9071, Self.gitBin + "cat.exe", age: 60),
                                 Self.p(72, 9072, Self.gitBin + "sleep.exe", age: 60),
                                 Self.p(73, 9073, Self.gitBin + "make.exe", age: 60),
                                 Self.p(74, 9074, Self.gitBin + "rsync.exe", age: 60),
                                 Self.p(75, 9075, "C:\\tools\\worker.exe", age: 60),
                                 Self.p(76, 9076, Self.gitBin + "rsync.exe", age: 3),
                                 Self.p(77, 13584, Self.gitBin + "sleep.exe", age: 60)]
        var cwd = Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, Self.steinra) })
        cwd[74] = documents
        let items = Self.find(ps, cwd: cwd, pipes: [71])
        #expect(items.filter { $0.kind == .command }.map { "\($0.pid) \($0.name)" }.sorted() == ["70 rsync", "73 make"])
        let copy = try #require(items.first { $0.pid == 70 })
        #expect(copy.session == 5904 && copy.detail == "Claude Code · steinra" && !copy.byAppOrAgent)
    }

    /// T188, measured 2026-12-20 on build 1254: Python jobs whose starting shell exited at once, in a folder no session
    /// works in, had no row - `nohup python x &` (python under Git Bash's nohup stub, whose parent is gone), `bash -c
    /// "python x" &` from a subshell that exited, `cmd /c start /b`, `cmd /c start /min` and PowerShell's `Start-Process`
    /// (python's own parent gone); only the one in the session's folder was listed. Now each is "in the background":
    /// listed, and never taken by the run order or the conductor until the owner adds it (the Mac's T149). A compiled
    /// program whose parent is gone (Gradle's daemon), a Git Bash program outside every session's folder (T189), an
    /// editor's window and a job younger than a command stay as they were.
    @Test func aJobWhoseStarterIsGoneIsLeftBehind() throws {
        let out = "C:\\Users\\me\\AppData\\Local\\Temp\\lbout\\"
        let java = "C:\\Program Files\\Eclipse Adoptium\\jdk-21\\bin\\java.exe"
        let ps = Self.session + [Self.p(80, 9080, Self.gitBin + "nohup.exe", age: 60), Self.p(81, 80, Self.python, age: 60),
                                 Self.p(82, 9082, Self.bash, age: 60), Self.p(83, 82, Self.python, age: 60),
                                 Self.p(84, 9084, Self.python, age: 60), Self.p(85, 9085, Self.python, age: 60),
                                 Self.p(86, 9086, Self.gitBin + "nohup.exe", age: 60), Self.p(87, 86, Self.python, age: 60),
                                 Self.p(88, 9088, java, age: 600), Self.p(89, 9089, Self.blender, age: 60),
                                 Self.p(90, 9090, Self.blender, age: 60), Self.p(91, 9091, Self.python, age: 3),
                                 Self.p(92, 9092, Self.gitBin + "make.exe", age: 60)]
        var cwd = Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, out) })
        cwd[5904] = Self.steinra
        cwd[87] = Self.steinra
        let args: [Int32: [String]] = [81: ["python", out + "lbnohup.py"], 83: ["python", out + "lbalive.py"],
                                       84: ["python", out + "lbpsstart.py"], 85: ["python", out + "lbcmdstart.py"],
                                       87: ["python", out + "lbinproj.py"], 89: ["blender.exe", "-b", "shot.blend", "-a"],
                                       90: ["blender.exe", "shot.blend"], 91: ["python", out + "young.py"]]
        let items = Self.find(ps, busy: [89: 300, 90: 300], cwd: cwd, args: args)
        #expect(items.filter { $0.isLeftBehind }.map { "\($0.pid) \($0.kind) \($0.name)" }.sorted() == [
            "81 command lbnohup", "83 command lbalive", "84 command lbpsstart", "85 command lbcmdstart", "89 render blender",
        ])
        for left in items where left.isLeftBehind {
            #expect(left.detail.isEmpty && left.session == nil && !left.byAppOrAgent && !left.isOwnersEditor, "\(left.pid)")
        }
        let inProject = try #require(items.first { $0.pid == 87 })
        #expect(inProject.detail == "Claude Code · steinra" && !inProject.isLeftBehind)
        let window = try #require(items.first { $0.pid == 90 })
        #expect(window.isOwnersEditor && !window.isLeftBehind)
        #expect(!items.contains { [80, 82, 86, 88, 91, 92].contains($0.pid) })
        // The order and the conductor take a job left behind only once the owner has put it in the order.
        #expect(ActiveWork.autoManaged(items) { _ in false }.map(\.pid) == [87])
        #expect(ActiveWork.autoManaged(items) { $0.pid == 81 }.map(\.pid).sorted() == [81, 87])
    }

    /// Windows' Python launcher waits for the python.exe it starts (bash -> py.exe -> python.exe, seen live 2026-12-20):
    /// the row is the script, as `python train.py`'s is, never "py"; left behind the same way when its shell is gone.
    @Test func pythonsLauncherIsAShellNotTheJob() {
        let py = "C:\\WINDOWS\\py.exe", core = "C:\\Users\\me\\AppData\\Local\\Python\\pythoncore-3.15-64\\python.exe"
        let out = "C:\\Users\\me\\AppData\\Local\\Temp\\"
        let ps = Self.session + [Self.p(30, 13584, py, age: 60), Self.p(31, 30, core, age: 60),
                                 Self.p(32, 9032, py, age: 60), Self.p(33, 32, core, age: 60)]
        var cwd = Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, Self.steinra) })
        cwd[32] = out
        cwd[33] = out
        let items = Self.find(ps, cwd: cwd, args: [30: ["py", "train.py"], 31: ["python.exe", "train.py"],
                                                   32: ["py", out + "night.py"], 33: ["python.exe", out + "night.py"]])
        #expect(items.filter { $0.kind == .command }.map { "\($0.pid) \($0.name) \($0.detail) \($0.isLeftBehind)" }.sorted() == [
            "31 train Claude Code · steinra false", "33 night  true",
        ])
    }

    /// T188 with the Mac's T149: what the owner sits in front of - `ssh` in Windows Terminal, Git Bash's `vim` and
    /// `less` in a session's folder (listable since T189) - waits on him, not on the machine, and is no job; red memory
    /// would have frozen it. A job beside them stays a row.
    @Test func whatTheOwnerSitsInFrontOfIsNoJob() {
        let terminal = "C:\\Program Files\\WindowsApps\\Microsoft.WindowsTerminal_1\\WindowsTerminal.exe"
        let pwsh = "C:\\Program Files\\PowerShell\\7\\pwsh.exe"
        let ps = Self.session + [Self.p(10, 1, terminal), Self.p(11, 10, pwsh),
                                 Self.p(12, 11, "C:\\WINDOWS\\System32\\OpenSSH\\ssh.exe"),
                                 Self.p(13, 11, "C:\\tools\\job.exe"),
                                 Self.p(14, 13584, Self.gitBin + "vim.exe", age: 60),
                                 Self.p(15, 9015, Self.gitBin + "less.exe", age: 60),
                                 Self.p(16, 13584, Self.gitBin + "make.exe", age: 60),
                                 Self.p(17, 11, "C:\\tools\\psql.exe"), Self.p(18, 11, "C:\\tools\\gdb.exe")]
        let items = Self.find(ps, cwd: Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, Self.steinra) }))
        #expect(items.filter { $0.kind == .command }.map { "\($0.pid) \($0.name)" }.sorted() == ["13 job", "16 make"])
    }

    /// T203: what a job runs in - its session, the shell, the terminal over them - and nothing beside it; a parent whose
    /// number a younger process took is a stranger.
    @Test func aJobsHostsAreEverythingAboveIt() {
        let ps = [Self.p(1, 0, "C:\\WINDOWS\\explorer.exe", age: 9000), Self.p(10, 1, "C:\\tools\\Term.exe", age: 900),
                  Self.p(11, 10, Self.bash, age: 800), Self.p(12, 11, Self.python, age: 60), Self.p(13, 10, Self.bash, age: 800),
                  Self.p(20, 99, Self.python, age: 60), Self.p(99, 1, "C:\\tools\\late.exe", age: 5)]
        #expect(WinWork.hosts([12], in: ps) == [12, 11, 10, 1])
        #expect(WinWork.hosts([20], in: ps) == [20])
        #expect(WinWork.hosts([], in: ps).isEmpty)
    }

    /// T203 (the Mac's c67750b5): another maker's agent typed into a terminal is the owner's to add, and a bare interpreter
    /// there is a prompt; both in a session's shell stay jobs.
    @Test func anAgentOrAPromptInTheOwnersTerminalIsNotTakenByItself() throws {
        let terminal = "C:\\Program Files\\WindowsApps\\Microsoft.WindowsTerminal_1\\WindowsTerminal.exe"
        let pwsh = "C:\\Program Files\\PowerShell\\7\\pwsh.exe"
        let ps = Self.session + [Self.p(10, 1, terminal), Self.p(11, 10, pwsh),
                                 Self.p(12, 11, "C:\\tools\\codex.exe"), Self.p(13, 11, "C:\\tools\\job.exe"),
                                 Self.p(14, 11, Self.python), Self.p(15, 11, Self.python),
                                 Self.p(16, 13584, Self.python, age: 60)]
        let items = Self.find(ps, cwd: Dictionary(uniqueKeysWithValues: ps.map { ($0.pid, Self.steinra) }),
                              args: [14: ["python"], 15: ["python", "train.py"], 16: ["python"]]).filter { $0.kind == .command }
        #expect(items.map(\.pid).sorted() == [12, 13, 15, 16], "14 is a prompt; 16 is fed through a pipe by a session")
        #expect(try #require(items.first { $0.pid == 12 }).byAppOrAgent)
        #expect(try #require(items.first { $0.pid == 13 }).byAppOrAgent == false)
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

    /// T187, measured 2026-12-19: Windows' own `timeout /t` (System32) lives only with a console - with piped input, as
    /// an agent's Bash tool gives it, it exits at once, and from Git Bash `timeout` is Git's - and then sits under the
    /// script's cmd beside the script's real steps. A wait between two steps is no job: the live page showed the PING
    /// row and none for timeout.
    @Test func windowsOwnTimeoutWaitIsNoRow() {
        let win = "C:\\Windows\\System32\\"
        let items = Self.inSession([Self.p(80, 13584, win + "cmd.exe", age: 60), Self.p(81, 80, win + "timeout.exe", age: 30),
                                    Self.p(82, 13584, win + "cmd.exe", age: 60), Self.p(83, 82, win + "PING.EXE", age: 30)])
        #expect(items.filter { $0.kind == .command }.map { "\($0.pid) \($0.name)" } == ["83 PING"])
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

    /// T196 (the Mac's): a job started before the clock was set back has its start ahead of now and stays a job.
    @Test func aJobStartedBeforeTheClockWasSetBackKeepsItsRow() {
        let items = Self.inSession([Self.p(63, 13584, Self.ffmpeg, age: -3600), Self.p(64, 13584, Self.python, age: -3600)],
                                   args: [64: ["python", "C:/Users/me/Desktop/steinra/train.py"]])
        #expect(items.contains { $0.pid == 63 && $0.kind == .render } && items.contains { $0.pid == 64 && $0.kind == .command })
    }

    /// T205: his shell, or a script, was started before the clock was set back, and what it starts later has an earlier start time. Windows'
    /// own number of the start tells that from a reused pid, which still is no parent.
    @Test func whatAShellStartsAfterTheClockWasSetBackIsItsOwn() {
        func numbered(_ p: WinProcess, _ order: UInt64) -> WinProcess {
            var p = p
            p.order = order
            return p
        }
        let shell = numbered(Self.p(13584, 5904, Self.bash, age: -3600), 10), script = numbered(Self.p(64, 13584, Self.python, age: -3500), 11)
        let ps = [Self.p(5904, 11564, Self.code, age: 2000), shell, script, numbered(Self.p(65, 64, Self.ffmpeg, age: 60), 12), numbered(Self.p(66, 13584, "C:\\tools\\job.exe", age: 60), 13)]
        let items = Self.find(ps, args: [64: ["python", "train.py"]])
        #expect(items.first { $0.pid == 66 }?.session == 5904, "\(items.map(\.name))")
        #expect(WinWork.tree(of: 64, in: ps) == [64, 65])
        let reused = [numbered(Self.p(13584, 5904, Self.bash, age: 50), 20), numbered(Self.p(77, 13584, "C:\\tools\\job.exe", age: 400), 5)]
        #expect(WinWork.tree(of: 13584, in: reused) == [13584])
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
                  // A scheduled task: its svchost runs in session 0, which a read never holds (T205), so nobody is there to name.
                  Self.p(31, 30, "C:\\WINDOWS\\System32\\cmd.exe"),
                  Self.p(32, 31, "C:\\tools\\job.exe"),
                  Self.p(40, 1, "C:\\Program Files\\Alacritty\\alacritty.exe"), Self.p(41, 40, "C:\\Program Files\\PowerShell\\7\\pwsh.exe"),
                  Self.p(42, 41, "C:\\tools\\sync.exe")]
        let items = Self.find(ps)
        #expect(items.map { "\($0.kind) \($0.name) \($0.detail) \($0.byAppOrAgent) \($0.isLeftBehind)" } == [
            "render ffmpeg Terminal false false", "command node Code true false", "command job  false true", "command sync Terminal false false",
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

    /// T205: a console he types into is no job, whatever flags or script stand behind its interpreter; a script's own flags do not make one.
    @Test func aConsoleInTheOwnersTerminalIsNoJob() {
        let terminal = "C:\\Program Files\\WindowsApps\\Microsoft.WindowsTerminal_1\\WindowsTerminal.exe"
        let pwsh = "C:\\Program Files\\PowerShell\\7\\pwsh.exe", ruby = "C:\\Ruby33-x64\\bin\\ruby.exe"
        let ps = [Self.p(10, 1, terminal), Self.p(11, 10, pwsh)] + (12...17).map { Self.p($0, 11, $0 == 14 ? ruby : Self.python) }
        let items = Self.find(ps, args: [12: ["python", "-i", "-q"], 13: ["python.exe", "C:\\Python\\Scripts\\ipython.exe"], 14: ["ruby.exe", "C:/Ruby33-x64/bin/irb"],
                                         15: ["python", "-u", "train.py"], 16: ["python", "-m", "http.server"], 17: ["python", "tools\\sweep.py", "-i"]])
        #expect(items.filter { $0.kind == .command }.map(\.pid).sorted() == [15, 16, 17])
        let uv = "C:\\Users\\me\\.local\\bin\\uv.exe", win = "C:\\Windows\\System32\\"
        let more = [Self.p(10, 1, terminal), Self.p(11, 10, pwsh)] + (30...34).map { Self.p($0, 11, uv) } + (40...42).map { Self.p($0, 11, Self.python) }
            + [Self.p(50, 11, win + "wsl.exe"), Self.p(51, 11, win + "edit.exe"), Self.p(52, 11, win + "more.com")]
        let rows = Self.find(more, args: [30: ["uv", "run", "ipython"], 31: ["uv", "run", "python"], 32: ["uv", "run", "--with", "numpy", "python.exe"], 33: ["uv", "run", "train.py"],
                                          34: ["uv", "run", "python.exe", "agent.py"], 40: ["python", "-X", "utf8"], 41: ["python", "-X", "utf8", "train.py"],
                                          42: ["python", "-c", "import time; time.sleep(99)"]])
        #expect(rows.filter { $0.kind == .command }.map { "\($0.pid) \($0.name)" }.sorted() == ["33 train", "34 agent", "41 train", "42 python"])
        // T211 (the Mac's T206): a flag that runs something is no prompt; a console started as a module is one.
        let node = "C:\\Program Files\\nodejs\\node.exe"
        let flags = [Self.p(10, 1, terminal), Self.p(11, 10, pwsh)] + (70...75).map { Self.p($0, 11, $0 < 72 ? node : Self.python) } + [Self.p(76, 11, uv)]
        let left = Self.find(flags, args: [70: ["node", "--test"], 71: ["node", "--inspect"], 72: ["python", "-mhttp.server"], 73: ["python", "-m", "IPython"],
                                           74: ["python", "-cimport x"], 75: ["python", "-m", "pdb", "x.py"], 76: ["uv", "run", "-q", "python", "-mpytest"]])
        #expect(left.filter { $0.kind == .command }.map(\.pid).sorted() == [70, 72, 74, 76])
        // T213 (the Mac's T206): a file of a console's name is a script; a console behind a flag's value, or joined to -m, is a console.
        let named = [Self.p(10, 1, terminal), Self.p(11, 10, pwsh)] + (80...82).map { Self.p($0, 11, Self.python) } + (83...85).map { Self.p($0, 11, uv) }
        let kept = Self.find(named, args: [80: ["python", "mc.py"], 81: ["python", "-mIPython"], 82: ["python", "-mpdb", "x.py"], 83: ["uv", "run", "tools\\view.py"],
                                           84: ["uv", "run", "--with", "pandas", "ipython"], 85: ["uv", "run", "ipython.exe"]])
        #expect(kept.filter { $0.kind == .command }.map { "\($0.pid) \($0.name)" }.sorted() == ["80 mc", "83 view"])
        // In a session's shell a bare one is a program fed through a pipe, and wsl runs an agent's command.
        let session = Self.inSession([Self.p(60, 13584, Self.python, age: 60), Self.p(61, 13584, win + "wsl.exe", age: 60)], args: [60: ["python"]])
        #expect(session.filter { $0.kind == .command }.map(\.pid).sorted() == [60, 61])
    }

    /// T217 (the Mac's T207): the job's `steinra run` was killed and the gate still counts it: one row under the job's name, not its step of
    /// the moment, whose Stop ended the step while the script went on.
    @Test func aJobWhoseClientWasKilledKeepsItsOneRow() throws {
        let ps = [Self.p(300, 299, Self.bash, age: 90), Self.p(301, 300, Self.python, age: 80), Self.p(302, 301, "C:\\Blender\\blender.exe", age: 70),
                  Self.p(400, 399, Self.python, age: 60)]
        let jobs = Self.find(ps, busy: [302: 700], args: [301: ["python", "steps.py"], 400: ["python", "other.py"]], gateNames: [300: "shots"])
            .filter { $0.kind == .command || $0.kind == .render }
        let job = try #require(jobs.first { $0.pid == 300 })
        #expect(job.name == "shots" && job.viaGate && job.kind == .render && !job.joinsOrder && abs((job.cpuPercent ?? 0) - 700) < 1)
        #expect(!jobs.contains { [301, 302].contains($0.pid) }, "\(jobs.map(\.pid))")
        #expect(jobs.first { $0.pid == 400 }?.viaGate == false, "a job nobody asked the gate for stays what it is")
        // The gate no longer names it: its steps are rows again.
        #expect(!Self.find(ps, busy: [302: 700], args: [301: ["python", "steps.py"]]).contains { $0.pid == 300 })
    }

    /// T217 (the Mac's T208): who uses the processor, named as Windows names programs, with the project it works in.
    @Test func whoKeepsTheLaptopHotIsNamed() {
        let blender = "C:\\Blender\\blender.exe"
        func p(_ pid: Int32, _ path: String, _ seconds: Double) -> WinProcess { WinProcess(pid: pid, ppid: 1, path: path, cpuNanos: UInt64(seconds * 1e9), started: Self.t0.addingTimeInterval(-60)) }
        let ps = [p(1, blender, 14), p(2, blender, 4), p(3, Self.python, 5), p(4, "", 90), p(5, "C:\\x\\idle.exe", 0.1)]
        let top = WinWork.heatMakers(ps, previous: [1: 0, 2: 0, 3: 0, 4: 0, 5: 0], interval: 2, now: Self.t0) { [1: "C:\\Users\\me\\Cairn", 3: "C:\\Windows\\System32"][$0] }
        #expect(top == [HeatMaker(name: "blender", count: 2, percent: 900, folder: "C:\\Users\\me\\Cairn"), HeatMaker(name: "python", count: 1, percent: 250)])
        #expect(HeatMakers.line(top, home: "C:\\Users\\me") == "blender ×2 900 % (from ~\\Cairn), python 250 %")
    }

    /// T277: of a suite of short programs hardly one is there to be named: what runs in a job of the gate's goes by the job's name and its own account, once.
    @Test func aGateJobThatKeepsTheLaptopHotIsNamedAsOne() {
        func p(_ pid: Int32, _ path: String, _ seconds: Double) -> WinProcess { WinProcess(pid: pid, ppid: 1, path: path, cpuNanos: UInt64(seconds * 1e9), started: Self.t0.addingTimeInterval(-60)) }
        let ps = [p(1, Self.python, 6), p(6, Self.python, 5), p(7, "C:\\x\\git.exe", 3), p(8, "C:\\x\\tool.exe", 2)]
        let gate = [WinWork.GateUse(name: "kit-suite", percent: 512, members: [6, 7], folder: "C:\\Users\\me\\kit"), WinWork.GateUse(name: "waits", percent: 3, members: [9], folder: nil)]
        let top = WinWork.heatMakers(ps, previous: [1: 0, 6: 0, 7: 0, 8: 0], interval: 2, now: Self.t0, gate: gate) { _ in nil }
        #expect(HeatMakers.line(top, home: "C:\\Users\\me") == "kit-suite 512 % (from ~\\kit), python 300 %, tool 100 %")
    }

    /// T277: a compiler that lives for four seconds is at no two reads of the processes; what it has used since it began is its build's. A Blender window that opens is busy for a
    /// moment and no render for it.
    @Test func aProgramBegunSinceTheReadBeforeCountsForItsJob() throws {
        func begun(_ pid: Int32, _ ppid: Int32, _ path: String, used: Double, ago: TimeInterval) -> WinProcess {
            WinProcess(pid: pid, ppid: ppid, path: path, cpuNanos: UInt64(used * 1e9), started: Self.t0.addingTimeInterval(-ago))
        }
        let before = Self.session + [Self.p(70, 13584, Self.python, age: 60)]
        let now = before + [begun(71, 70, "C:\\x\\cl.exe", used: 1.2, ago: 1.5), begun(72, 70, "C:\\x\\cl.exe", used: 9, ago: 30), begun(73, 70, "C:\\x\\cl.exe", used: 9, ago: -5),
                            begun(80, 4, Self.blender, used: 1.9, ago: 1.5)]
        func rows(_ interval: TimeInterval) -> [WorkItem] {
            WinWork.find(now, previous: Dictionary(uniqueKeysWithValues: before.map { ($0.pid, $0.cpuNanos) }), interval: interval, now: Self.t0, cwd: { _ in Self.steinra },
                         arguments: { [70: ["python.exe", "build.py"]][$0] }, home: "C:\\Users\\me")
        }
        let job = try #require(rows(2).first { $0.pid == 70 })
        #expect(job.name == "build" && abs((job.cpuPercent ?? 0) - 60) < 0.01, "neither one that ran before and was not seen, nor one of a clock set back: \(job)")
        #expect(!rows(2).contains { $0.pid == 80 })
        #expect(rows(0).first { $0.pid == 70 }?.cpuPercent == nil, "the first read tells nothing")
    }

    /// T205: a recorder that starts with Windows (the Startup folder: Explorer starts it) is listed as a render, but only the owner puts it
    /// into the order; so with a scheduled task's, whose starter runs in session 0 and is on no list. One from a terminal is the order's.
    @Test func aRenderNobodyStartedIsTheOwnersToAdd() throws {
        let terminal = "C:\\Program Files\\WindowsApps\\Microsoft.WindowsTerminal_1\\WindowsTerminal.exe"
        let ps = [Self.p(5, 0, "C:\\Windows\\explorer.exe", age: 9000), Self.p(20, 5, Self.ffmpeg), Self.p(22, 4, Self.ffmpeg),
                  Self.p(10, 1, terminal), Self.p(11, 10, "C:\\Program Files\\PowerShell\\7\\pwsh.exe"), Self.p(21, 11, Self.ffmpeg)]
        let items = Self.find(ps)
        let alone = try #require(items.first { $0.pid == 20 }), his = try #require(items.first { $0.pid == 21 })
        #expect(alone.kind == .render && alone.byAppOrAgent && !alone.isLeftBehind && !his.byAppOrAgent)
        let task = try #require(items.first { $0.pid == 22 })
        #expect(task.kind == .render && task.isLeftBehind)
        #expect(ActiveWork.autoManaged([alone, his, task]) { _ in false }.map(\.pid) == [21])
    }

    /// T205: npm's Windows shims run the package's own file, so the agent is known by its package's name too.
    @Test func anAgentFromNpmIsTheOwnersToAdd() {
        let modules = "C:\\Users\\me\\AppData\\Roaming\\npm\\node_modules\\", node = "C:\\Program Files\\nodejs\\node.exe"
        let ps = [Self.p(10, 1, "C:\\Program Files\\WindowsApps\\Microsoft.WindowsTerminal_1\\WindowsTerminal.exe"), Self.p(11, 10, "C:\\Program Files\\PowerShell\\7\\pwsh.exe")]
            + (12...15).map { Self.p($0, 11, node) }
        let items = Self.find(ps, args: [12: ["node", modules + "@google\\gemini-cli\\dist\\index.js"], 13: ["node", modules + "@qwen-code\\qwen-code\\cli.js"],
                                         14: ["node", modules + "@github\\copilot\\npm-loader.js"], 15: ["node", "C:\\work\\server-code\\index.js"]])
        #expect(items.count == 4 && items.filter(\.byAppOrAgent).map(\.pid).sorted() == [12, 13, 14], "\(items.map { "\($0.pid) \($0.name)" })")
    }

    /// T205: a program with a window he opened from a terminal keeps its row, but nothing of his is frozen under red memory unless he adds
    /// it. What an agent opened, and a render, stay as they were.
    @Test func aWindowedProgramFromHisTerminalIsHisToAdd() throws {
        let ps = Self.session + [Self.p(10, 1, "C:\\Program Files\\WindowsApps\\Microsoft.WindowsTerminal_1\\WindowsTerminal.exe"), Self.p(11, 10, "C:\\Program Files\\PowerShell\\7\\pwsh.exe"),
                                 Self.p(12, 11, "C:\\Program Files\\Notepad++\\notepad++.exe"), Self.p(13, 11, "C:\\tools\\job.exe"), Self.p(14, 13584, "C:\\tools\\godot.exe"), Self.p(15, 11, Self.ffmpeg)]
        let items = WinWork.find(ps, previous: [:], interval: 0, now: Self.t0, cwd: { _ in nil }, hasWindow: { [12, 14, 15].contains($0) }, home: "C:\\Users\\me")
        #expect(items.contains { $0.pid == 12 })
        #expect(ActiveWork.autoManaged(items) { _ in false }.map(\.pid).sorted() == [13, 14, 15])
    }

    /// T223: a venv's python.exe starts the real one and waits, `uv run` and `npx` start theirs: the window, or the agent he talks to, is the child's.
    @Test func aWindowOrAnAgentOfAChildIsHisToAddToo() throws {
        let python = "C:\\Python\\python.exe", node = "C:\\Program Files\\nodejs\\node.exe"
        let ps = [Self.p(10, 1, "C:\\Program Files\\WindowsApps\\Microsoft.WindowsTerminal_1\\WindowsTerminal.exe"), Self.p(11, 10, "C:\\Program Files\\PowerShell\\7\\pwsh.exe"),
                  Self.p(16, 11, "D:\\work\\venv\\Scripts\\python.exe"), Self.p(17, 16, python),
                  Self.p(20, 11, node), Self.p(21, 20, "C:\\Windows\\System32\\cmd.exe"), Self.p(22, 21, node), Self.p(30, 11, "D:\\work\\venv\\Scripts\\python.exe"), Self.p(31, 30, python)]
        let args: [Int32: [String]] = [16: ["python", "editor.py"], 17: ["python", "editor.py"], 20: ["node", "C:\\Program Files\\nodejs\\node_modules\\npm\\bin\\npx-cli.js", "@openai/codex"],
                                       22: ["node", "C:\\npm\\node_modules\\@openai\\codex\\bin\\codex.js"], 30: ["python", "train.py"], 31: ["python", "train.py"]]
        let items = WinWork.find(ps, previous: [:], interval: 0, now: Self.t0, cwd: { _ in nil }, arguments: { args[$0] }, hasWindow: { $0 == 17 }, home: "C:\\Users\\me")
        #expect(Set(items.map(\.pid)) == [16, 20, 30], "set up: one row each")
        #expect(ActiveWork.autoManaged(items) { _ in false }.map(\.pid) == [30], "a job without either is still Steinra's to ease off")
        #expect(items.filter(\.isTalk).map(\.pid) == [20])
        // T243: npm still fetches the agent, nothing runs under it yet; and a script of his that calls one is no talk, only his to add.
        let script: [Int32: [String]] = [20: args[20]!, 30: ["python", "nightly.py"], 31: ["python", "nightly.py"], 32: ["node", "C:\\npm\\node_modules\\@google\\gemini-cli\\gemini.js", "-p", "x"]]
        let early = WinWork.find(ps.filter { [10, 11, 20, 30, 31].contains($0.pid) } + [Self.p(32, 31, node)], previous: [:], interval: 0, now: Self.t0, cwd: { _ in nil },
                                 arguments: { script[$0] }, home: "C:\\Users\\me")
        #expect(early.filter(\.isTalk).map(\.pid) == [20] && Set(early.map(\.pid)) == [20, 30])
        #expect(ActiveWork.autoManaged(early) { _ in false }.isEmpty)
    }

    /// T223: the clock went back an hour. By the clock the stranger that took pid 40 is older than the orphan, and the shell younger than its job.
    @Test func windowsNumbersSayWhoCameFirstWhateverTheClockSays() {
        func p(_ pid: Int32, _ ppid: Int32, at: Double, _ order: UInt64?) -> WinProcess {
            WinProcess(pid: pid, ppid: ppid, path: "C:\\tools\\a.exe", started: Self.t0.addingTimeInterval(at), order: order)
        }
        let stranger = p(40, 1, at: -3600, 90), orphan = p(41, 40, at: 0, 50), shell = p(42, 1, at: 3600, 60), job = p(43, 42, at: 0, 95)
        let byPID = Dictionary(uniqueKeysWithValues: [stranger, orphan, shell, job].map { ($0.pid, $0) })
        #expect(WinWork.parent(of: orphan, in: byPID) == nil && WinWork.parent(of: job, in: byPID)?.pid == 42)
        #expect(WinWork.tree(of: 40, in: [stranger, orphan, shell, job]) == [40] && WinWork.tree(of: 42, in: [stranger, orphan, shell, job]) == [42, 43])
        // Where Windows gave no number, the clock.
        #expect(WinWork.parent(of: p(41, 40, at: 0, nil), in: [40: p(40, 1, at: 5, 90)]) == nil)
        #expect(WinWork.parent(of: p(41, 40, at: 5, nil), in: [40: p(40, 1, at: 0, 90)])?.pid == 40)
    }

    /// T205: a Blender whose CPU a read cannot tell may render; the gate asks this before it lets a GPU job in.
    @Test func anEditorWithoutACPUReadingMayRender() {
        let ps = [Self.p(20, 1, Self.blender, cpu: 500), Self.p(21, 1, "C:\\tools\\job.exe")]
        #expect(WinWork.mayRender(ps, previous: [:], interval: 0) && WinWork.mayRender(ps, previous: [20: 1, 21: 1], interval: 3600))
        #expect(WinWork.mayRender(ps, previous: [21: 1], interval: 2), "started since the last read")
        #expect(!WinWork.mayRender(ps, previous: [20: 1], interval: 2) && !WinWork.mayRender([ps[1]], previous: [:], interval: 0))
        #expect(!WinWork.mayRender([Self.p(20, 1, Self.blender, suspended: true)], previous: [:], interval: 0))
    }

    /// T205: `pythonw.exe` is Python without a console: a job left behind has its row, named by its script.
    @Test func pythonWithoutAConsoleIsPython() {
        let items = Self.find([Self.p(70, 4848, "C:\\Python\\pythonw.exe", age: 60)], args: [70: ["pythonw", "C:\\work\\train.pyw"]])
        #expect(items.map(\.name) == ["train"] && items.first?.isLeftBehind == true)
        #expect(ActiveWork.isInterpreter("pythonw3.12.exe") && !ActiveWork.isInterpreter("pythonwin") && !ActiveWork.isInterpreter("nodew"))
    }

    /// T205: a job an agent started stood 10 levels under its session on 2026-12-22; past 12 it had no row.
    @Test func aJobDeepUnderItsSessionKeepsItsRow() {
        var all = Self.session, above: Int32 = 13584
        for pid: Int32 in 100..<118 {
            all.append(Self.p(pid, above, Self.bash, age: 500 - Double(pid)))
            above = pid
        }
        all.append(Self.p(200, above, "C:\\tools\\job.exe", age: 60))
        let job = Self.find(all).first { $0.pid == 200 }
        #expect(job?.session == 5904)
        #expect(WinWork.hosts([200], in: all).contains(5904))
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
        for path in ["AppData\\Local\\Microsoft\\WinGet\\Packages\\Anthropic.ClaudeCode_Microsoft.Winget.Source_8wekyb3d8bbwe", ".vscode\\extensions\\anthropic.claude-code-2.1.0-win32-x64\\resources\\native-binary",
                     "venv\\Lib\\site-packages\\claude_agent_sdk\\_bundled"] {
            #expect(WinWork.isClaudeCode("C:\\Users\\x\\" + path + "\\claude.exe"), "\(path)")
        }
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
