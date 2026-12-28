import Foundation
import Testing
@testable import PulseCore

/// T306 (owner, 2026-12-25): the laptop's agents start their renders through render-run too, and My jobs there showed none.
@Suite struct WinRendersTests {
    static let t0 = Date(timeIntervalSince1970: 1_798_160_000)
    static func run(_ id: Int32, _ name: String, engine: String = "other", frames: Int? = nil, began s: Double = -100, done: Int? = nil, gated: Bool = false) -> RenderRun {
        let text = "name=\(name)\nengine=\(engine)\npreset=final\nframes=\(frames.map(String.init) ?? "")\npid=7\nwinpid=\(id)\nstart=\(Int(t0.timeIntervalSince1970 + s))\ngated=\(gated ? 1 : 0)\n"
        var state = RenderState(text: text)!
        state.pid = state.winpid!
        return RenderRun(state: state, framesDone: done)
    }
    static func job(_ pid: Int32, _ name: String, began s: Double = -60, viaGate: Bool = true) -> WorkItem {
        WorkItem(kind: .command, name: name, detail: "", cpuPercent: 214, bytes: 3 << 30, started: t0 + s, pid: pid, owner: JobOwner(name: "clips"), viaGate: viaGate)
    }
    static func asked(_ jobs: [WorkItem]) -> [WinRenders.Job] { jobs.map { .init(pid: $0.pid, name: $0.name, started: $0.started) } }

    @Test func gitBashsPathsAreWindows() {
        let temp = "C:\\Users\\me\\AppData\\Local\\Temp"
        #expect(WinRenders.path("/c/Users/me/out", temp: temp) == "C:\\Users\\me\\out" && WinRenders.path("/d", temp: temp) == "D:\\")
        #expect(WinRenders.path("/tmp/claude-1/x.stamp", temp: temp) == temp + "\\claude-1\\x.stamp" && WinRenders.path("E:/frames/a", temp: temp) == "E:\\frames\\a")
        for other in ["", "/usr/share/x", "/", "/é/x"] { #expect(WinRenders.path(other, temp: temp) == nil, "\(other)") }
    }

    /// A record is a file any program can write: only render-run's own process is a run.
    @Test func onlyRenderRunItselfIsARun() {
        let bash = "C:\\Program Files\\Git\\usr\\bin\\bash.exe", script = "/c/Users/me/.claude/hooks/render-run.sh"
        #expect(WinRenders.command([bash, script, "run", "--name", "x", "--", "blender -b a.blend"]) == "blender -b a.blend")
        #expect(WinRenders.command([bash, "-x", script, "run", "--", "make"]) == "make")
        for other in [nil, [], [bash], [bash, script], [bash, script, "wait", "--name", "x"], [bash, "other.sh", "run", "y"], ["notepad.exe", "render-run.sh.txt", "run", "y"]] as [[String]?] {
            #expect(WinRenders.command(other) == nil, "\(String(describing: other))")
        }
    }

    @Test func aJobIsItsRunByNameOrByTheLineItsWatchdogRuns() {
        let runs = [Self.run(100, "clip"), Self.run(104, "clip", began: -5_000), Self.run(108, "suite"), Self.run(112, "late", began: 0)]
        let jobs = Self.asked([Self.job(1, "clip"), Self.job(2, "test-suite.sh"), Self.job(3, "late"), Self.job(4, "stranger")])
        var read: [Int32] = []
        let links = WinRenders.link(runs, commands: [100: "a", 108: "bash suite.sh", 112: "bash suite.sh"], jobs: jobs) { read.append($0); return $0 == 2 ? "bash suite.sh" : nil }
        #expect(links == [1: 100, 2: 108], "the newest of its name; never a run that began after it: \(links)")
        #expect(read == [2, 3, 4], "asked only of one whose name is no run's")
        #expect(WinRenders.link([], commands: [:], jobs: jobs) { _ in Issue.record("asked"); return nil }.isEmpty)
        #expect(WinRenders.link(runs, commands: [:], jobs: [.init(pid: 1, name: "clip", started: nil)]) { _ in nil }.isEmpty, "a start nobody has read")
    }

    /// The Mac's T337: every job of render-run's stood for a render at its gate, and an idle Mac was never idle. Windows' gate asks for a row's kind, and no run makes its job a render.
    @Test func aRunThatRendersNothingHoldsNoGate() throws {
        let shown = WinRenders.shown([Self.run(100, "suite"), Self.run(104, "clip", engine: "blender", frames: 200)], links: [1: 100, 2: 104], work: [Self.job(1, "suite"), Self.job(2, "clip")], clients: [])
        #expect(shown.work.map(\.kind) == [.command, .command] && shown.work.map(\.wrapper) == [100, 104])
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let room = try String(contentsOf: root.appendingPathComponent("Sources/PulseWin/JobsControl.swift"), encoding: .utf8)
        #expect(room.contains("renderRunning: jobMayRender || items.contains { $0.kind == .render && !jobControl.isPaused($0.key) },"))
    }

    static func cards(_ all: [RenderRun], _ links: [Int32: Int32], _ work: [WorkItem], waiting: [GateState.Waiting] = []) -> JobCards {
        let shown = WinRenders.shown(all, links: links, work: work, clients: Set(waiting.compactMap(\.client)))
        return JobCards(work: shown.work, waiting: waiting, renders: shown.renders, runs: shown.runs, now: t0, isPaused: { _ in false })
    }

    @Test func aRenderIsOneRowWithItsFramesAndItsJobsUse() throws {
        let render = Self.run(100, "clip", engine: "blender", frames: 200, done: 50), c = Self.cards([render], [1: 100], [Self.job(1, "clip"), Self.job(5, "npm")])
        let rows = c.cards.flatMap(\.rows)
        #expect(rows.count == 2 && c.running == 2 && c.cards.map(\.name) == ["clips"], "on its chat's card, and once")
        guard case .render(let r, let step?)? = rows.first(where: { $0.id == "render 100" })?.job else { Issue.record("no render: \(rows.map(\.id))"); return }
        #expect(r.framesDone == 50 && step.pid == 1 && c.cards[0].bytes == 6 << 30)
        // A server's script nobody's row stands for is no render; a render is shown all the same.
        #expect(Self.cards([Self.run(108, "room")], [:], [Self.job(5, "npm")]).cards.flatMap(\.rows).count == 1)
        #expect(Self.cards([render], [:], []).cards.flatMap(\.rows).map(\.id) == ["render 100"])
    }

    /// F84b2, seen live on 2026-12-25: a run (cairn-red) around a script with a row of its own (red-check) that asks for a job at the gate (cairn-some) was three rows, the third of them
    /// "cairn-red, 46s so far, end not known yet" without a button, on the card of what no chat started.
    @Test func aRunIsOneOfItsJobsAndTheOthersStandForThemselves() {
        let run = Self.run(100, "cairn-red"), script = Self.job(1, "red-check", began: -44, viaGate: false), step = Self.job(2, "cairn-some", began: -39), named = Self.job(3, "cairn-red", began: -10)
        func rows(_ work: [WorkItem], run: RenderRun = run) -> [String] {
            let c = Self.cards([run], Dictionary(uniqueKeysWithValues: work.map { ($0.pid, 100) }), work)
            #expect(c.cards.map(\.name) == ["clips"] && c.running == work.count, "all on its chat's card, each job once")
            return c.cards.flatMap(\.rows).map { row in
                if case .render(let r, let job) = row.job { "\(r.state.name) is \(job?.name ?? "nobody")" } else if case .work(let w) = row.job { w.name } else { row.id }
            }
        }
        #expect(rows([step, script]) == ["cairn-red is red-check", "cairn-some"], "the first to begin is the script around the others, whichever is listed first")
        #expect(rows([script, named]) == ["cairn-red is cairn-red", "red-check"], "the one of its own name before that")
        #expect(rows([script, step], run: Self.run(100, "cairn-red", engine: "blender", frames: 200, done: 50)) == ["cairn-red is red-check", "cairn-some"], "a render too")
    }

    /// It waits in the gate's line, whose row says why and where: not a second time as a render that writes nothing.
    @Test func oneThatWaitsAtTheGateHasItsRowThere() {
        let line = [GateState.Waiting(id: "w", name: "clip", place: 1, wait: nil, client: 9)]
        let c = Self.cards([Self.run(100, "clip", engine: "blender", frames: 200, gated: true)], [9: 100], [], waiting: line)
        #expect(c.cards.flatMap(\.rows).map(\.id) == ["w"] && c.waiting == 1 && c.running == 0)
    }

    @Test func theOrderButtonOfARenderIsItsJobs() {
        let w = WinJobsTests.laptop()
        var j = WinJobsTests.jobs(w)
        _ = WinJobsTests.look(&j, w, at: 0, WinJobsTests.room(8))
        let step = j.work.first { $0.pid == 20 }!
        let entry = j.entry(.init(job: .render(Self.run(100, "clip"), step: step), standing: .running))
        #expect(entry?.key == w.key(20) && entry?.name == "clip", "by the name its row has")
        #expect(j.entry(.init(job: .render(Self.run(100, "clip"), step: nil), standing: .running)) == nil)
    }
}
