import Foundation
import Testing

/// T148: the Mac's `WorkControl` follows the rules `WinJobsTests` runs on its Windows twin. The app target has no test
/// target of its own, so these read its source.
@Suite struct WorkControlRuleTests {
    static func body(_ start: String, to end: String) throws -> Substring {
        try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/WorkControl.swift"), from: start, to: end)
    }

    /// O1: skipped for a job with no place yet, the order took it in at 10 s and woke the owner's pause.
    @Test func theOwnersButtonsTakeAJobOutOfTheOrderEvenBeforeItHasAPlace() throws {
        for (button, end) in [("func pause(_ t: Target) {", "func resume("), ("func resume(_ t: Target) {", "func stop("),
                              ("func stop(_ t: Target) {", "func forceQuit(")] {
            let body = try Self.body(button, to: end)
            let line = try #require(body.split(separator: "\n").first { $0.contains("order.remove(t.key)") }, "\(button)")
            #expect(!line.contains("if "), "\(button) asks for a place first: \(line)")
        }
        let step = try Self.body("private func stepOrder(now: Date)", to: "return step")
        #expect(step.components(separatedBy: "paused: paused").count == 3, "both looks tell the order what is paused")
    }

    /// O2, B3: dropping the entry alone left processes in background mode that no list named any more.
    @Test func whatTheConductorSlowedIsSpedUpBeforeItIsForgotten() throws {
        let forget = try Self.body("private func forgetGone(readAt: ReadTime) {", to: "private func saveHeld()")
        #expect(forget.contains("where !alive.contains(key) { unslow(key) }") && !forget.contains("slowed[key] = nil"))
        #expect(forget.contains("\n            spare(key)") && !forget.contains("conductor.spare("))
    }

    /// B2, O7, O9: a job given back by the conductor goes through `wake`, and a step that reached nothing is taken back.
    @Test func whatTheConductorGivesBackAsksTheOrderFirst() throws {
        let conduct = try Self.body("func conduct(reading:", to: "private static func cause")
        #expect(!conduct.contains("release(key)") && conduct.components(separatedBy: "wake(key)").count == 4)
        #expect(conduct.components(separatedBy: "conductor.unreached(key)").count == 3)
        #expect(try Self.body("private func wake(_ key: JobKey) {", to: "release(key)").contains("!order.isRunning(key)"))
    }

    /// O6: the tab's shell stops before its job and wakes after it, at quit and after a crash too (`held.json`).
    @Test func aTabsShellIsStoppedFirstAndWokenLast() throws {
        let hold = try Self.body("private func hold(_ key: JobKey) -> Bool {", to: "private func release(")
        let shell = try #require(hold.range(of: "tabShells(of: key")), job = try #require(hold.range(of: "to: members(of: key)"))
        #expect(shell.upperBound < job.lowerBound)
        let release = try Self.body("private func release(_ key: JobKey) {", to: "private func wakeShell(")
        let woken = try #require(release.range(of: ".resume, to: members")), after = try #require(release.range(of: "wakeShell(of: key)"))
        #expect(woken.upperBound < after.lowerBound)
        for (start, end) in [("func wakeEverythingBeforeQuit(keepingOwnerPauses: Bool = false) {", "func recoverAfterCrash"), ("private func saveHeld() {", "saves.run")] {
            #expect(try Self.body(start, to: end).contains("+ heldShells.values.flatMap { $0.reversed() }"), "\(start)")
        }
        #expect(try Self.body("private func schedule() {", to: "ticker?.cancel()").contains("!heldShells.isEmpty"),
                "a paused tab whose job is ended from elsewhere is looked at with the window closed")
        for (start, end) in [("func stop(_ t: Target) {", "func forceQuit("), ("func forceQuit(_ t: Target) {", "func addToOrder(")] {
            #expect(try Self.body(start, to: end).contains("defer { wakeShell(of: t.key) }"), "\(start)")
        }
    }

    /// T191: only a script's close leaves the owner's pauses, never the session's end or his own quit; and held.json is
    /// written before kept.json, so a close cut between the two wakes everything. `WinJobsTests` runs the keep rules.
    @Test func onlyAScriptsCloseKeepsTheOwnersPauses() throws {
        let quit = try Self.body("func wakeEverythingBeforeQuit(keepingOwnerPauses: Bool = false) {", to: "func recoverAfterCrash")
        let held = try #require(quit.range(of: "heldFile.save(kept")), kept = try #require(quit.range(of: "keptFile.save(kept)"))
        #expect(held.upperBound < kept.lowerBound)
        let app = try String(contentsOf: LanguageListTests.repo.appendingPathComponent("Sources/Pulse/PulseApp.swift"), encoding: .utf8)
        #expect(app.contains("keepingOwnerPauses: Self.closedByScript && !Self.sessionEnding && control.arrivalFilter == nil"))
        #expect(app.components(separatedBy: "closedByScript = true").count == 2, "set by SIGTERM alone")
    }

    /// A quit or a Pause before the files were read wrote over them, and a job he had paused was on no list (2026-12-20): they
    /// are read before the sampler starts, and no save or close touches them before that or in a copy that only prints.
    @Test func theJobsFilesAreReadBeforeAnythingCanWriteThem() throws {
        let app = try String(contentsOf: LanguageListTests.repo.appendingPathComponent("Sources/Pulse/PulseApp.swift"), encoding: .utf8)
        let recover = try #require(app.range(of: "WorkControl.shared.recoverAfterCrash()")), monitor = try #require(app.range(of: "m.start("))
        #expect(recover.upperBound < monitor.lowerBound)
        // SIGTERM is listened for before kept.json is emptied; a second copy has left by then, and one that prints never comes here.
        let term = try #require(app.range(of: "DockDelegate.listenForTerm()")), alone = try #require(app.range(of: "Self.leaveToTheOtherCopy()"))
        let prints = try #require(app.range(of: "RunLoop.main.run()"))
        #expect(prints.upperBound < term.lowerBound && term.upperBound < alone.lowerBound && alone.upperBound < recover.lowerBound)
        #expect(app.contains("exit(await Printer.run("))
        #expect(try Self.body("func wakeEverythingBeforeQuit(", to: "lastSave.last {").contains("keepingOwnerPauses && ownsFiles ?"),
                "a pause no file will name is woken")
        #expect(app.contains("if control.ownsFiles { GateFiles().markClosed(Self.closedBy) }"))
        for (start, end) in [("func wakeEverythingBeforeQuit(", "lastSave.last {"), ("private func saveHeld() {", "saves.run"), ("private func saveSlowed() {", "saves.run")] {
            #expect(try Self.body(start, to: end).contains("guard ownsFiles else { return }"), "\(start)")
        }
        #expect(try Self.body("func recoverAfterCrash() {", to: "// MARK: - Inside").contains("ownsFiles = true"))
    }

    /// AppKit refuses to quit while a window shows a sheet: an install ran on under a Steinra that had an open "Stop x?"
    /// (2026-12-19). Every quit goes through the one call that lets it.
    @Test func everyQuitLetsAnOpenQuestionGo() throws {
        let folder = LanguageListTests.repo.appendingPathComponent("Sources/Pulse")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        let calls = try files.flatMap { f in try String(contentsOf: f, encoding: .utf8).split(separator: "\n").filter { $0.contains("NSApp.terminate(") }.map { _ in f.lastPathComponent } }
        #expect(calls == ["PulseApp.swift"], "use DockDelegate.terminate()")
        let app = try String(contentsOf: folder.appendingPathComponent("PulseApp.swift"), encoding: .utf8)
        #expect(app.contains("letConfirmationsClose()\n        NSApp.terminate(nil)"))
    }

    /// T149: what tmux started itself it wakes at once, so no Pause reaches it: not its own button, not "Pause all".
    @Test func aJobTmuxWakesIsNeverPaused() throws {
        #expect(try Self.body("func pause(_ t: Target) {", to: "spare(t.key)").contains("guard t.wokenBy == nil else { return }"))
        #expect(try Self.body("func pauseAll() async -> Int {", to: "func resumeAll()").contains("for t in targets where t.wokenBy == nil"))
    }

    /// The review: "Pause all" takes the order's waiting jobs out of it too; `WinJobsTests` runs the rule.
    @Test func pauseAllLeavesNoJobForTheOrderToStart() throws {
        let body = try Self.body("func pauseAll() async -> Int {", to: "func resumeAll()")
        #expect(body.contains("if held[t.key] != nil {") && body.contains("order.remove(t.key)"))
    }

    /// O3: a child of a slowed process is born slowed; without this it stayed at priority 4 after the job was given back.
    @Test func eachReadFollowsWhatSlowedJobsStarted() throws {
        let observe = try Self.body("func observe(rows:", to: "private var living")
        let rows = try #require(observe.range(of: "self.rows = rows")), follow = try #require(observe.range(of: "followSlowed()"))
        #expect(rows.upperBound < follow.lowerBound, "on the rows just read")
        let unslow = try Self.body("private func unslow(_ key: JobKey) {", to: "private func followSlowed()")
        #expect(unslow.contains("unslowed[key] = members"))
    }
}
