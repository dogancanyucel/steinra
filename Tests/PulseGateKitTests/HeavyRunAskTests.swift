import Foundation
import Testing
@testable import PulseCore
@testable import PulseGateKit

/// T131 (Noodlewhy, 2026-12-14): `steinra run` draws a wrapped heavy-run's line on heavy-run's own figure, so the job
/// Steinra starts is not held again inside heavy-run for a bigger one.
@Suite struct HeavyRunAskTests {
    let gb = UInt64(1 << 30)

    @Test func theNeedCallIsFoundInEveryShapeARunArrivesIn() throws {
        let script = "/Users/x/.claude/hooks/heavy-run.sh"
        let direct = try #require(HeavyRunAsk.needCall([script, "run", "--name", "nw-p2-export", "--need-default", "18", "--",
                                                        "/Applications/Blender.app/Contents/MacOS/Blender", "-b", "--name", "x"],
                                                       folder: "/p"))
        #expect(direct.tool == script)
        #expect(direct.args == ["need", "--name", "nw-p2-export", "--need-default", "18"], "the job's own --name after -- is not heavy-run's")
        let shell = try #require(HeavyRunAsk.needCall(["bash", script, "run", "--name", "a", "--need", "9.5", "--", "cmd"], folder: "/p"))
        #expect(shell.tool == script && shell.args == ["need", "--name", "a", "--need", "9.5"])
        // MCP's run_job hands its line to `zsh -lc` as one string; the shell expands ~ there, so the call does too.
        let mcp = try #require(HeavyRunAsk.needCall(["/bin/zsh", "-lc", "~/.claude/hooks/heavy-run.sh run --name a -- blender -b x"],
                                                    folder: "/p", home: "/Users/x"))
        #expect(mcp.tool == script && mcp.args == ["need", "--name", "a"])
        let relative = try #require(HeavyRunAsk.needCall(["./hooks/heavy-run.sh", "run", "--name", "a", "--", "c"], folder: "/p"))
        #expect(relative.tool == "/p/hooks/heavy-run.sh")
    }

    @Test func theRunsOwnNameIsReadInEveryShapeAndNeverTheJobsAfterTheDashes() {
        #expect(HeavyRunAsk.runName(["bash", "heavy-run.sh", "run", "--need", "4", "--name", "a", "--", "c"]) == "a", "a bare script name too")
        #expect(HeavyRunAsk.runName(["/bin/zsh", "-lc", "~/.claude/hooks/heavy-run.sh run --name lumi -- blender -b x"]) == "lumi")
        #expect(HeavyRunAsk.runName(["/h/heavy-run.sh", "run", "--", "blender", "--name", "x"]) == nil)
        #expect(HeavyRunAsk.runName(["/h/heavy-run.sh", "status", "--name", "x"]) == nil, "not a run")
    }

    @Test func anythingElseIsLeftAlone() {
        #expect(HeavyRunAsk.needCall(["/Applications/Blender.app/Contents/MacOS/Blender", "-b", "x"], folder: "/p") == nil)
        #expect(HeavyRunAsk.needCall(["/h/heavy-run.sh", "status"], folder: "/p") == nil, "not a run")
        #expect(HeavyRunAsk.needCall(["heavy-run.sh", "run", "--name", "a", "--", "c"], folder: "/p") == nil, "a bare name is not guessed")
        #expect(HeavyRunAsk.needCall(["/h/heavy-run.sh", "run", "--", "c"], folder: "/p") == nil, "no --name: heavy-run has no ledger row to give")
        #expect(HeavyRunAsk.needCall(["/h/render-run.sh", "run", "--name", "a", "--", "c"], folder: "/p") == nil)
    }

    @Test func onlyThePrintedNumberIsTaken() {
        #expect(HeavyRunAsk.printedGB("heavy-run: nw-p2-export: ledger.csv gives 27.3 GB: median 22.31 GB ...\n27.3\n") == 27.3)
        #expect(HeavyRunAsk.printedGB("") == nil)
        #expect(HeavyRunAsk.printedGB("heavy-run: no measurement for 'x' yet — pass --need <GB> the first time\n") == nil)
        #expect(HeavyRunAsk.printedGB("0\n") == nil && HeavyRunAsk.printedGB("nan\n") == nil)
    }

    /// Noodlewhy's run: --ram 18 under a ledger that learnt 27.3 GB.
    @Test func theAskIsRaisedToHeavyRunsFigureButNeverPastWhatTheMacHolds() throws {
        let mac = 32 * gb
        #expect(HeavyRunAsk.raised(ram: 18, heavyRun: 27.3, physical: mac) == 27.3)
        #expect(HeavyRunAsk.raised(ram: 20, heavyRun: 9.5, physical: mac) == 20, "an agent's larger ask stays")
        #expect(HeavyRunAsk.raised(ram: nil, heavyRun: 9.5, physical: mac) == 9.5, "no --ram: heavy-run's figure")
        #expect(HeavyRunAsk.raised(ram: 18, heavyRun: nil, physical: mac) == 18, "heavy-run gave nothing: the agent's ask")
        let capped = try #require(HeavyRunAsk.raised(ram: 18, heavyRun: 40, physical: mac))
        // The margin is the platform's (4 GB on the Mac, 2 GB on Windows): 28 on the Mac, 30 on the laptop.
        #expect(capped == 32 - Double(Gate.margin) / Double(gb), "32 GB less the margin")
        #expect(Gate.ramProblem(gb: capped, physical: mac) == nil, "a raised ask is never refused as one that cannot fit")
        // The line both gates wait for is then the same: Steinra caps it at 60 % of the Mac, as heavy-run clips its own.
        #expect(Gate.wanted(need: UInt64(27.3 * Double(gb)), totalRAM: mac) == UInt64(Double(mac) * Gate.maxShareWaitedFor))
    }
}
