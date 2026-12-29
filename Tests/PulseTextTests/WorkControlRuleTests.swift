import Foundation
import Testing
@testable import PulseCore

/// T148: the Mac's `WorkControl` follows the rules `WinJobsTests` runs on its Windows twin. The app target has no test
/// target of its own, so these read its source.
@Suite struct WorkControlRuleTests {
    static func body(_ start: String, to end: String) throws -> Substring {
        try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/WorkControl.swift"), from: start, to: end)
    }

    /// T346: a read hung for 12 s at 18:53 on 2026-12-28 and the log said "jobs" alone, for four of its questions had no name. Each says which program it asks about.
    @Test func everyQuestionOfTheJobsReadHasAName() throws {
        let find = try JobsRedrawTests.window(String(Self.body("func observe(rows:", to: "step.now = .sessions")), from: "step.now = .simulators", to: "arguments: arguments)")
        for bare in ["ProcessProbe", "LaunchdProbe", "ChatNames"] {
            let asked = find.components(separatedBy: bare + ".").count - 1, named = find.matches(of: try Regex("step\\.asks\\(\\.\\w+, (pid|key\\.pid)\\) \\{ \(bare)\\.")).count
            #expect(asked > 0 && asked == named, "\(bare): \(named) of \(asked)")
        }
    }

    /// T194: without it every bare Python prompt is a job the order may pause.
    @Test func theProcessListSaysWhatReadsATerminal() throws {
        #expect(try Self.body("func observe(rows:", to: "SessionActivity.busySessions").contains("atTerminal: { pid in step.asks(.terminal, pid) { ProcessProbe.atTerminal(pid) } }, readsKeys: { pid in step.asks(.terminal, pid) { ProcessProbe.readsKeys(pid) } }"))
    }

    /// T245: whether a chat works is asked of Claude Code's own file first.
    @Test func aChatsStateIsAskedOfItsOwnFile() throws {
        #expect(try Self.body("func observe(rows:", to: "RenderRuns.read(").contains("SessionActivity.states(found, busy: busy, unread: SessionActivity.unreadSessions(found), now: now, said: ChatNames.shared.state)"))
    }

    /// T207 (the laptop's T205): judged by the page's last list, a GPU job started beside a render that had begun since.
    @Test func aLookThatDecidesReadsTheListFirst() throws {
        let judge = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/GateKeeper.swift"), from: "private func judge(_ s: Sample) async {", to: "GateDesk.look(")
        let read = try #require(judge.range(of: "wantsFreshList(asked: asked, now: now, listTellsPauses: false) ?? !asked.isEmpty, control.readOlder(than: Self.renderReadAge) {\n"))
        let judged = try #require(judge.range(of: "control.renderRunning(maxAge:"))
        #expect(read.upperBound < judged.lowerBound)
        // T346: macOS can hold the list for minutes. Both reads of it are waited for a while only, and what goes on without it takes a render for running and a job for as big as it was.
        let waited = "await list.run(within: Self.listPatience) {"
        #expect(judge[read.upperBound..<judged.lowerBound].contains("_ = \(waited) await control.readAndObserve(step: step) }"))
        #expect(judge.contains("let counted = running.isEmpty ? MostMemory() : \(waited)") && judge.contains("        } ?? held\n") && judge.contains("control.renderRunning(maxAge: Self.renderReadMaxAge) ?? true"))
        // The Mac asleep over a read is no hang, or the log would name an innocent question at each waking.
        #expect(try JobsRedrawTests.source("Sources/PulseCore/PatientRead.swift").contains("Task.sleep(for: limit, clock: .suspending)"))
        // A request file no look can read had the list read every 5 s for good.
        #expect(try Self.body("func renderRunning(maxAge: TimeInterval) -> Bool? {", to: "\n    }").contains("return renderBegan || ActiveWork.renderRunning("))
        #expect(try Self.body("func observe(rows:", to: "stepOrder(now: now)").contains("        renderBegan = began\n"))
        #expect(judge.contains("files.listedRequests() }.value.subtracting(looked)"))
        // T231: whether a waiting command stands still is asked of the kernel at each look.
        #expect(try JobsRedrawTests.source("Sources/Pulse/GateKeeper.swift").contains("stopped: { ProcessProbe.isStopped($0.pid) }, alive: ProcessProbe.alive)"))
        #expect(try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/GateKeeper.swift"), from: "private func apply(", to: "conduct(reading:").contains("looked = look.asked\n"))
    }

    /// T208: read with the list that is read anyway, and only while the chip is hot; an old list names nobody.
    @Test func whoUsesTheProcessorIsReadOnlyWhileTheChipIsHot() throws {
        let observe = try Self.body("func observe(rows:", to: "stepOrder(now: now)")
        #expect(observe.contains("hot = Heat.isHot(GateKeeper.shared.reading?.value.hottestSoC)") && observe.contains("hot ? HeatMakers.top(rows, previous: previous, interval: interval, now: now, folder: ProcessProbe.cwd) : []"))
        let judge = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/GateKeeper.swift"), from: "private func judge(_ s: Sample) async {", to: "private func apply(")
        #expect(judge.contains("makers = control.readOlder(than: Self.renderReadMaxAge) ? [] : control.heatMakers") && judge.contains("heatMakers: { makers }"))
    }

    /// T209: what is slowed for the project he put first is given back by the same hands as the conductor's slowing (calm, quit, a crash), and neither
    /// undoes the other's; a job he touched himself is left alone.
    @Test func theOthersRunSlowedWhileTheFirstProjectHasWork() throws {
        // `FirstYieldTests` runs the rule; here, that the class does what it says.
        let yield = try Self.body("func yield(to project: FirstProject?, gateWork: Bool", to: "/// Where a job works")
        #expect(yield.contains("guard let project, project.isOn(at: now) else { giveBack(firstYield.end()); return }"))
        #expect(yield.contains("known: orderable.map(\\.key), alive: living, gateWork: gateWork"))
        #expect(yield.contains("isOwn: { project.holds(folder(of: $0, asked: gateFolders, for: project)) }, cpu: { cpu[$0] ?? renderUse[$0.pid]?.cpuPercent }"))
        #expect(yield.contains("isPaused: { isPaused($0) }, isHeld: { conductor.levels[$0] == .paused })\n        giveBack(step.giveBack)"))
        #expect(yield.contains("ProcessControl.background(true, members(of: key))\n            guard !reached.isEmpty else { firstYield.refuse(key); continue }\n            noteSlowing()\n            slowed[key] = reached") && yield.contains("saveSlowed()"))
        #expect(yield.contains("for key in keys where conductor.levels[key] == nil { unslow(key) }"))
        // T218: a list read 15 s after the last one, at a look every 5 s, never knew what an idle server uses.
        #expect(yield.contains("readOlder(than: gateWork || !firstYield.behind.isEmpty ? 4 : 9)") && 9 + 5 < ActiveWork.maxInterval)
        #expect(try Self.body("private func folder(of key: JobKey, asked: [Int32: String], for project: FirstProject) -> String? {", to: "\n    }").contains("project.place(asked: asked[key.pid], session: ChatNames.shared.folder(of: key)"))
        // T237: kept as first told, also by the gate's look: the chat may have closed.
        #expect(try Self.body("func observe(rows:", to: "stepOrder(now: now)").contains("followChats(found, whose, folders: "))
        // T239: of a read that is not overtaken, and only what is sure: a chat guessed by the folder stood before the one the job names itself.
        let observe = try Self.body("func observe(rows:", to: "stepOrder(now: now)"), newer = try #require(observe.range(of: "isNewer(than: readAt) == false else { return }")), notes = try #require(observe.range(of: "followChats(found, whose"))
        #expect(newer.upperBound < notes.lowerBound)
        #expect(try Self.body("private func followChats(", to: "ChatNames.shared.follow(").contains("for w in work where w.isOwnerSure { found[w.key] = w.owner?.chat.flatMap { folders[$0] } }"))
        // T221: what a slowed job starts apart hangs under launchd, on no list, born slowed: it goes back too, after a crash as well.
        let follow = try Self.body("private func followSlowed() {", to: "private func apart(from known")
        #expect(follow.contains("var free = slowed.isEmpty ? apart : []") && follow.contains("(key == first ? apart.filter { !listed.contains($0) } : [])"))
        #expect(follow.contains("let still = known.filter { $0 == key || alive.contains($0) }"), "a slowed build's list only grew")
        let control = try JobsRedrawTests.source("Sources/Pulse/WorkControl.swift")
        #expect(control.components(separatedBy: "noteSlowing()\n            slowed[key] = reached").count == 3)
        // T224: not while given-back jobs wait for their last look, or what those had started was "from before" and stayed slowed.
        #expect(control.contains("private func noteSlowing() { if slowed.isEmpty, unslowed.isEmpty { slowedSince = Date() } }") && control.components(separatedBy: "slowedSince = Date()").count == 2)
        #expect(try Self.body("func recoverAfterCrash() {", to: "guard !keys.isEmpty").contains("let more = started(by: slowKeys, ProcessTree.children(rows), alive: living) + apart(from: slowKeys, since: nil)"))
        let conduct = try Self.body("func conduct(reading:", to: "private static func cause")
        #expect(conduct.contains("where conductor.levels[key] == nil && !firstYield.behind.contains(key) { unslow(key) }") && conduct.contains("if !firstYield.behind.contains(key) { unslow(key) }"))
        // T288: with what each job holds; the order's own check runs on shells of a few MB, and counts them.
        #expect(conduct.contains("Conductor.jobs(managed(), work: work, uses: renderUse, weighs: !byTest, place: { order.position(of: $0) }, isFirst: { firstYield.own.contains($0) },"))
        #expect(conduct.contains("isSlowed: { firstYield.behind.contains($0) })"))
        #expect(conduct.contains("slowed[key] = reached + (slowed[key] ?? []).filter { !known.contains($0) }"), "a helper whose parent has ended is on the list alone")
        #expect(try Self.body("private func spare(_ key: JobKey) {", to: "\n    }").contains("behind = firstYield.leave(key, stands: GateKeeper.shared.first != nil)"))
        // A `steinra run` born under a slowed script was left in background mode with it, and so was the job it started hours later.
        #expect(try Self.body("private func started(by known: [JobKey]", to: "private func followSlowed()").contains("let born = members.flatMap { table[$0.pid] ?? [] }.map(JobKey.init).filter(clients.contains)"))
        #expect(try Self.body("private func undoConductor() {", to: "unslow(key) }").contains("firstYield.startOver()"))
    }

    /// T209: put first by the owner's press only: a flag of the command would let every agent put its own project first.
    @Test func onlyTheOwnerPutsAProjectFirst() throws {
        let keeper = try JobsRedrawTests.source("Sources/Pulse/GateKeeper.swift")
        let apply = try JobsRedrawTests.window(keeper, from: "private func apply(", to: "/// My jobs' Cancel on a waiting job")
        let yields = try #require(apply.range(of: "WorkControl.shared.yield(to: first, gateWork: look.firstHasWork")), conducts = try #require(apply.range(of: "WorkControl.shared.conduct(reading: reading, now: now)"))
        #expect(yields.upperBound < conducts.lowerBound)
        #expect(apply.contains("if !look.firstHasWork || !Heat.isHot(reading.hottestSoC) { firstHeatSince = nil } else if firstHeatSince == nil, look.firstWaitsForHeat { firstHeatSince = now }"))
        #expect(keeper.contains("if let first, !first.isOn(at: s.time) { putFirst(nil) }") && keeper.contains("nearLine: near, first: first, ignoresHeat: ignoresHeat,"))
        #expect(keeper.contains("place: ChatNames.shared.place,"), "T221, T237: `ChatNamesTests` runs it")
        #expect(keeper.contains("first = firstFile.current().first { $0.isOn(at: s.time) }"), "kept over a restart of Steinra")
        let folder = JobsRedrawTests.repo.appendingPathComponent("Sources/Pulse")
        let pressed = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { try $0.hasSuffix(".swift") && JobsRedrawTests.source("Sources/Pulse/" + $0).contains(".putFirst(") }
        #expect(pressed == ["ChatCards.swift"], "a card's Put first and the band's Turn off alone")
        for folder in ["PulseGate", "PulseGateKit"] {
            for name in try FileManager.default.contentsOfDirectory(atPath: JobsRedrawTests.repo.appendingPathComponent("Sources/" + folder).path) where name.hasSuffix(".swift") {
                let source = try JobsRedrawTests.source("Sources/\(folder)/\(name)")
                #expect(!source.contains("first.json") && !source.contains("putFirst") && !source.contains("\"--first\""), "\(name)")
            }
        }
    }

    /// T269: the gate holds a job for the processor only when the app says what the running ones use of it, and a use is known from two reads near each other.
    @Test func theGateIsToldWhatItsJobsUseOfTheProcessor() throws {
        let keeper = try JobsRedrawTests.source("Sources/Pulse/GateKeeper.swift")
        let judge = try JobsRedrawTests.window(keeper, from: "private func judge(", to: "private func apply(")
        #expect(judge.contains("if let read = control.processorUse(of: running.map(\\.pid)) { recentUse.take(read.use, at: read.at) }"))
        #expect(judge.contains("cpuOf: { use.most($0) }, runs: { past.of($0.name, in: $0.folder) }, worked: { timed.worked($0) },"))
        let use = try Self.body("func processorUse(of pids: [Int32])", to: "\n    }")
        // T284: a step of a suite was logged with its own suite's loading against it.
        #expect(try JobsRedrawTests.source("Sources/Pulse/GateKeeper.swift").contains("let others = look.running.filter { $0.request.id != id }, usual = Gate.startsAt(r, reading: reading, running: others, now: now)\n"))
        #expect(use.contains("guard cpuKnown, let lastRead else { return nil }") && use.contains("rows[pid] ?? renderUse[pid]?.cpuPercent"))
    }

    /// T271, and the laptop's T258 and T266: what a job held is counted while one runs and handed to the gate; his Stop is written down before the job hears of it.
    @Test func theGateIsToldWhatItsJobsHoldAndWhomHeStopped() throws {
        let judge = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/GateKeeper.swift"), from: "private func judge(", to: "private func apply(")
        #expect(judge.contains("held: { past.counts($0) }, mostOf: { counted[$0] },") && judge.contains("mostMemory = most"))
        for (button, end, send) in [("func stop(_ t: Target) {", "func forceQuit(", "ProcessControl.send(.stop, to: members)"), ("func forceQuit(_ t: Target) {", "func addToOrder(", "ProcessControl.send(.forceQuit, to: members)")] {
            let body = try Self.body(button, to: end)
            let told = try #require(body.range(of: "GateKeeper.shared.markStopped(members, at: Date())")), sent = try #require(body.range(of: send)), taken = try #require(body.range(of: "GateKeeper.shared.markStopped(members, at: nil)"))
            #expect(told.upperBound < sent.lowerBound && sent.upperBound < taken.lowerBound, "\(button)")
        }
        #expect(try JobsRedrawTests.source("Sources/Pulse/Monitor.swift").contains("AlertEngine.wantsList(readAt: self.lastGroupRead, pressure: self.sample?.memory?.pressure ?? .unknown, now: Date())"))
    }

    /// O1: skipped for a job with no place yet, the order took it in at 10 s and woke the owner's pause.
    @Test func theOwnersButtonsTakeAJobOutOfTheOrderEvenBeforeItHasAPlace() throws {
        for (button, end) in [("func pause(_ t: Target) -> Bool {", "func resume("), ("func resume(_ t: Target) {", "func stop("),
                              ("func stop(_ t: Target) {", "func forceQuit(")] {
            let body = try Self.body(button, to: end)
            let line = try #require(body.split(separator: "\n").first { $0.contains("order.remove(t.key)") }, "\(button)")
            #expect(!line.contains("if "), "\(button) asks for a place first: \(line)")
        }
        let step = try Self.body("private func stepOrder(now: Date)", to: "return step")
        #expect(step.components(separatedBy: "paused: paused").count == 3, "both looks tell the order what is paused")
    }

    /// T313: the order is told at both looks which jobs a Claude Code session started, or an agent's command that joined by itself is stopped as his own later work
    /// is; `ProcessorTurnTests` runs the rule.
    @Test func theOrderIsToldWhichJobsASessionStarted() throws {
        let step = try Self.body("private func stepOrder(now: Date)", to: "return step")
        #expect(step.contains("let sessionJobs = Set(self.work.filter { $0.session != nil }.map(\\.key))\n"))
        #expect(step.components(separatedBy: "stuck: stuck, agents: sessionJobs)").count == 3, "both looks")
    }

    /// T235: an agent he talks to that stood in the order, or eased off, before anybody could tell is awake and at full speed at once; `RunOrderTests` runs the rule.
    @Test func aTalkIsLetGoBeforeTheOrderLooks() throws {
        #expect(try Self.body("func observe(rows:", to: "forgetGone(readAt: readAt)").contains("        followSlowed()\n        letTalksGo()\n        followGate()\n        apply(stepOrder(now: now))"))
        let go = try Self.body("private func letTalksGo() {", to: "\n    }")
        #expect(go.contains("let gone = next.letGo(agents)\n        if !gone.isEmpty { order = next }"))
        #expect(go.contains("Set(gone).union(agents.intersection(ownerOnly).filter { conductor.levels[$0] != nil }) {"))
        // Neither `spare`: both keep his own word on a job, and this one may be a job again (T239, T240).
        #expect(go.contains("if conductor.giveBack(key) != nil { unslow(key) }\n            release(key)") && !go.contains("spare(key)"))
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
        let hold = try Self.body("private func hold(_ key: JobKey, pressed: Bool = false, steps: [JobKey] = []) -> Bool {", to: "private func release(")
        let shell = try #require(hold.range(of: "tabShells(of: key")), job = try #require(hold.range(of: "to: ([key] + steps).flatMap { pressed ? membersNow(of: $0) : members(of: $0) }"))
        #expect(shell.upperBound < job.lowerBound)
        let release = try Self.body("private func release(_ key: JobKey) {", to: "private func wakeShell(")
        let woken = try #require(release.range(of: ".resume, to: members")), after = try #require(release.range(of: "wakeShell(of: key)"))
        #expect(woken.upperBound < after.lowerBound)
        for (start, end) in [("func wakeEverythingBeforeQuit(keepingOwnerPauses: Bool = false) {", "func recoverAfterCrash"), ("private func saveHeld() {", "to: heldFile)")] {
            #expect(try Self.body(start, to: end).contains("+ heldShells.values.flatMap { $0.reversed() }"), "\(start)")
        }
        #expect(try Self.body("private func schedule() {", to: "ticker?.cancel()").contains("!heldShells.isEmpty"),
                "a paused tab whose job is ended from elsewhere is looked at with the window closed")
        for (start, end) in [("func stop(_ t: Target) {", "func forceQuit("), ("func forceQuit(_ t: Target) {", "func addToOrder(")] {
            #expect(try Self.body(start, to: end).contains(/defer \{ [^\n]*wakeShell\(of: t\.key\) \}/), "\(start)")
        }
    }

    /// T191: only a close with another Steinra a moment later leaves the owner's pauses - a script's or an update's (T204) - never the
    /// session's end or his own quit; and held.json is written before kept.json, so a close cut between the two wakes everything.
    /// `WinJobsTests` runs the keep rules.
    @Test func onlyAScriptsCloseKeepsTheOwnersPauses() throws {
        let quit = try Self.body("func wakeEverythingBeforeQuit(keepingOwnerPauses: Bool = false) {", to: "func recoverAfterCrash")
        let held = try #require(quit.range(of: "heldFile.save(kept")), kept = try #require(quit.range(of: "keptFile.save(kept)"))
        #expect(held.upperBound < kept.lowerBound)
        let app = try String(contentsOf: LanguageListTests.repo.appendingPathComponent("Sources/Pulse/PulseApp.swift"), encoding: .utf8)
        #expect(app.contains("keepingOwnerPauses: Self.closedByScript && !Self.sessionEnding && control.arrivalFilter == nil"))
        #expect(app.components(separatedBy: "closedByScript = true").count == 3, "set by SIGTERM and an update alone")
        for place in ["term.setEventHandler {", "static func closeForUpdate() {"] {
            let from = try #require(app.range(of: place)).upperBound
            let to = try #require(app.range(of: "terminate()", range: from..<app.endIndex)).lowerBound
            #expect(app[from..<to].contains("closedByScript = true"), "\(place)")
        }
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
        for (start, end) in [("func wakeEverythingBeforeQuit(", "lastSave.last {"), ("private func write(_ keys: [JobKey], to file: StoredJSON<[JobKey]>) {", "saves.run")] {
            #expect(try Self.body(start, to: end).contains("guard ownsFiles else { return }"), "\(start)")
        }
        for save in ["saveHeld", "saveSlowed"] { #expect(try Self.body("private func \(save)() {", to: "\n    }").contains("        write("), "\(save)") }
        #expect(try JobsRedrawTests.source("Sources/Pulse/WorkControl.swift").components(separatedBy: "saves.run").count == 2, "nowhere else")
        #expect(try Self.body("func recoverAfterCrash() {", to: "// MARK: - Inside").contains("ownsFiles = true"))
    }

    /// T242: with the disk full for a moment, the list of paused jobs was not written until something else changed, and a crash left them frozen. `AskAgainTests` runs the rule.
    @Test func aListThatCouldNotBeWrittenIsWrittenAtALaterLook() throws {
        let write = try Self.body("private func write(_ keys: [JobKey], to file: StoredJSON<[JobKey]>) {", to: "private func writeAgain(")
        #expect(write.contains("isSaved = false\n") && write.contains("WorkControl.shared.unsaved.note(name, isSaved: done)"))
        let again = try Self.body("private func writeAgain(now: Date) {", to: "\n    }")
        #expect(again.contains("due.contains(heldFile.url.lastPathComponent) { saveHeld() }") && again.contains("due.contains(slowedFile.url.lastPathComponent) { saveSlowed() }"))
        #expect(try Self.body("func observe(rows:", to: "schedule()").contains("        writeAgain(now: now)\n"))
        // And whose group a slowed process led that has ended by now is still known (`FirstProjectTests` runs it).
        #expect(try Self.body("private func apart(from known: [JobKey], since: Date?) -> [JobKey] {", to: "\n    }").contains("groups: ProcessTree.groups(of: Set(known), rows: rows)"))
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
        #expect(try Self.body("func pause(_ t: Target) -> Bool {", to: "spare(t.key)").contains("guard t.wokenBy == nil, t.pausable else { return false }"))
        #expect(try Self.body("func pauseAll() async -> Int? {", to: "func resumeAll()").contains("for t in targets where t.wokenBy == nil"))
        // T284: a chat has its Pause in a menu, where it did nothing and said nothing.
        let menu = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/WorkRows.swift"), from: "                Menu {", to: "} label: {")
        let dimmed = try #require(menu.range(of: "if let app = target.wokenBy {")), pauses = try #require(menu.range(of: "} else {\n                        Button(t(.commonPause)) { control.pause(target) }"))
        #expect(menu[dimmed.upperBound..<pauses.lowerBound].contains("Button(t(.commonPause)) {}.disabled(true)\n                        Text(tf(.workCannotPause, [\"app\": app]))"))
        #expect(menu.components(separatedBy: "control.pause(").count == 2)
    }

    /// T284: of two reads that overlap, the older one ended last and put its projects, its owners and "a render began" back over the newer one's: the check stood below them.
    @Test func anOlderReadThatEndsLastChangesNothing() throws {
        let after = try Self.body("func observe(rows:", to: "private var living:").components(separatedBy: "        }.value\n")
        #expect(after.count == 2 && after[1].hasPrefix("        // A newer reading may have been applied while this one waited.\n        guard freshness.newest?.isNewer(than: readAt) == false else { return }\n"))
    }

    /// The review: "Pause all" takes the order's waiting jobs out of it too; `WinJobsTests` runs the rule.
    @Test func pauseAllLeavesNoJobForTheOrderToStart() throws {
        let body = try Self.body("func pauseAll() async -> Int? {", to: "func resumeAll()")
        #expect(body.contains("if held[t.key] != nil {") && body.contains("order.remove(t.key)"))
    }

    /// T205: a job stopped by somebody else (Ctrl-Z stops the tab's whole group) is woken whole, by Resume and by a place in the order.
    @Test func aJobSomebodyElseStoppedIsWokenWhole() throws {
        #expect(try Self.body("func resume(_ t: Target) {", to: "func stop(_ t: Target)").contains("if elsewhere { wakeStopped(t.key) }"))
        let add = try Self.body("func addToOrder(_ t: Target) {", to: "func removeFromOrder(")
        #expect(add.contains("if isStoppedElsewhere(t.key) { wakeStopped(t.key) }\n        apply(stepOrder("), "one that has to wait is woken too: the order pauses it alone")
        // With the gate's clients around it and the rest of its tab's group (T206; `RenderRunsTests` runs those rules).
        let wake = try Self.body("private func wakeStopped(_ key: JobKey) {", to: "\n    }")
        #expect(wake.contains("membersNow(of: key)") && wake.contains("ProcessTree.stoppedGroup(of: key.pid,") && wake.contains("Set(stoppedClients(of: key) + group)") && wake.contains("markAwake(all)"))
        #expect(try Self.body("private func stoppedClients(of key: JobKey) -> [JobKey] {", to: "\n    }").contains("ProcessTree.clients(of: key.pid,"))
    }

    /// T206: Stop ended a job Ctrl-Z had stopped and left its `steinra run` stopped: the gate counted the job until `fg`.
    @Test func aStopWakesTheClientThatWaitsForTheJob() throws {
        for (button, end) in [("func stop(_ t: Target) {", "func forceQuit("), ("func forceQuit(_ t: Target) {", "func addToOrder(")] {
            let body = try Self.body(button, to: end)
            let reach = try #require(body.range(of: "stopReach(of: t.key)")), waiting = try #require(body.range(of: "waiting = stoppedClients(of: t.key) + stoppedReaders(of: t.key)"))
            #expect(reach.upperBound < waiting.lowerBound, "in the list the stop has just read")
            #expect(body.contains("defer { ProcessControl.send(.resume, to: waiting); wakeShell(of: t.key) }"), "after the signal: \(button)")
        }
        #expect(try Self.body("private func stoppedReaders(of key: JobKey) -> [JobKey] {", to: "\n    }").contains("ProcessControl.stoppedReaders(of: key, rows: rows, otherRoots: roots, never: ours)"))
    }

    /// T206: the list read before the order woke a job said "stopped" for two seconds more: its row offered Resume, and the press took
    /// it out of the order. And the menu bar judged a render by a list hours old.
    @Test func whatWasJustWokenIsNotShownAsStopped() throws {
        #expect(try Self.body("private func release(_ key: JobKey) {", to: "\n    }").contains("markAwake(members)"))
        #expect(try Self.body("private func markAwake(_ members: [JobKey]) {", to: "\n    }").contains("stopped.subtract(members)"))
        let sampler = try JobsRedrawTests.source("Sources/Pulse/Sampler.swift")
        #expect(sampler.contains("let list = processes.read(includeUnreadable: true) ?? []\n            let seen = RenderRuns.glance(live.map(\\.state.pid), rows: list,") && !sampler.contains("facts?.waiting") && !sampler.contains("facts?.paused "))
        #expect(try Self.body("func renderRunning(maxAge: TimeInterval) -> Bool? {", to: "\n    }").contains("inGateJob: renderRuns.inGateJob, noRender: renderRuns.noRender)"))
        // T337: nor does it take the GPU's place in the run order.
        let control = try JobsRedrawTests.source("Sources/Pulse/WorkControl.swift")
        #expect(control.contains("engines: engines, arguments:") && control.contains("gpu: !runs.noRender.contains(r.state.pid),") && !control.contains("name: t.name, gpu: true)") && !control.contains("name: script.name, gpu: true)"))
    }

    /// T205: Stop and Force quit of a render-run render reach the steps it has at the gate; `RenderRunsTests` runs the rule. And one that
    /// outlives its Stop does not keep Steinra looking every 2 s for days.
    @Test func aStopReachesEveryStepAndIsNotAskedForEver() throws {
        #expect(try Self.body("func stop(_ t: Target) {", to: "func forceQuit(").contains("stopReach(of: t.key)"))
        #expect(try Self.body("func forceQuit(_ t: Target) {", to: "func addToOrder(").contains("stopReach(of: t.key)"))
        let reach = try Self.body("private func stopReach(of key: JobKey) -> [JobKey] {", to: "private func forgetGone(")
        #expect(reach.contains("let now = membersNow(of: key)"), "as it is now")
        #expect(reach.contains("guard atGate || renders.contains("), "a run inside a gate job goes with it (T206)")
        #expect(try Self.body("private func forgetGone(readAt: ReadTime) {", to: "private func saveHeld()").contains("$0.value.isWithin(600, of: readAt.date)"))
    }

    /// O3: a child of a slowed process is born slowed; without this it stayed at priority 4 after the job was given back.
    @Test func eachReadFollowsWhatSlowedJobsStarted() throws {
        let observe = try Self.body("func observe(rows:", to: "private var living")
        let rows = try #require(observe.range(of: "self.rows = rows")), follow = try #require(observe.range(of: "followSlowed()"))
        #expect(rows.upperBound < follow.lowerBound, "on the rows just read")
        let unslow = try Self.body("private func unslow(_ key: JobKey) {", to: "private func followSlowed()")
        #expect(unslow.contains("unslowed[key] = members"))
    }

    /// T286: Gradle's daemon is not born slowed, and serves the first project's build next; `BuildDaemonsTests` runs the rule. Read before the others are followed, or it stood on the list and ran on at full speed.
    @Test func aBuildToolsDaemonIsSlowedWithTheJobItBuildsFor() throws {
        let follow = try Self.body("private func followSlowed() {", to: "private func lendDaemons(")
        let lent = try #require(follow.range(of: "let lent = lendDaemons(table, alive: alive)\n")), known = try #require(follow.range(of: "let apart = apart(from: Array(slowed.values.joined())"))
        #expect(lent.upperBound == known.lowerBound || follow[lent.upperBound..<known.lowerBound].allSatisfy(\.isWhitespace))
        #expect(follow.contains("var found = lent\n") && follow.contains("if found { saveSlowed() }"))
        let lend = try Self.body("private func lendDaemons(", to: "/// `ProcessTree.leftBehind` for these")
        #expect(lend.contains("ProcessControl.background(false, Array(turns.back))") && lend.contains("slowed[key, default: []] += ProcessControl.background(true, new)"))
        // The gate counts what a job holds over the same list, also with My jobs closed.
        #expect(try JobsRedrawTests.source("Sources/Pulse/GateKeeper.swift").contains("recent ?? ProcessProbe.shared.read(includeUnreadable: true)"))
    }

    /// T196: what a job started since the last look ran on under "Paused" and survived its Stop.
    @Test func theOwnersPressReachesTheJobAsItIsNow() throws {
        #expect(try Self.body("func pause(_ t: Target) -> Bool {", to: "say(").contains("hold(t.key, pressed: true)"))
        for (button, end) in [("func stop(_ t: Target) {", "func forceQuit("), ("func forceQuit(_ t: Target) {", "func addToOrder(")] {
            let body = try Self.body(button, to: end)
            #expect((body.contains("membersNow(of: t.key)") || body.contains("stopReach(of: t.key)")) && !body.contains("members(of: t.key)"), "\(button)")
            // And says so only when a process was reached.
            #expect(body.contains("else { news = nil; refreshSoon(); return }"), "\(button)")
        }
        #expect(try Self.body("func stop(_ t: Target) {", to: "func forceQuit(").contains("let members = kept + stopReach(of: t.key)"),
                "what a pause missed ends with the paused ones")
        // A place in the order pauses the jobs that wait: a script's render started since the last read ran on.
        for (press, end) in [("func addToOrder(_ t: Target) {", "func removeFromOrder("), ("func move(_ key: JobKey, by offset: Int) {", "// MARK:"),
                             ("func place(_ job: RunOrder.Entry, at index: Int, before: [RunOrder.Entry]) {", "func gatePlaces("), ("func removeFromOrder(_ key: JobKey) {", "func move(")] {
            #expect(try Self.body(press, to: end).contains("apply(stepOrder(now: Date()), pressed: true)"), "\(press)")
        }
        #expect(try Self.body("private func apply(_ step: RunOrder.Step, pressed: Bool = false) {", to: "\n    }").contains("hold(key, pressed: pressed, steps: steps(of: key))"))
        let now = try Self.body("private func membersNow(of key: JobKey)", to: "\n    }")
        let before = try #require(now.range(of: "let before = members(of: key)")), read = try #require(now.range(of: "ProcessProbe.shared.read("))
        #expect(before.upperBound < read.lowerBound, "a root that ended since leaves its children to the list before")
    }

    /// T225: a stop's sentence is its job's, and each read takes one that is over off the page; so does a page opened again before its first read.
    @Test func whatThePageSaysOfAPressLeavesByItself() throws {
        #expect(try Self.body("func stop(_ t: Target) {", to: "func forceQuit(").contains("\"time\": Format.duration(Self.forceAfter)]), stops: t.key)"))
        let observe = try Self.body("func observe(rows:", to: "private var living")
        let gone = try #require(observe.range(of: "forgetGone(readAt: readAt)")), left = try #require(observe.range(of: "if let news, news.isOver(isStopping: { stopping[$0] != nil }, isWaiting: { isQueued($0) }) { self.news = nil }"))
        #expect(gone.upperBound < left.lowerBound, "after the jobs that have ended are off the list")
        #expect(try JobsRedrawTests.source("Sources/Pulse/ChatCards.swift").contains("if let news = control.news, !news.isOver(isStopping: { control.stopping[$0] != nil }, isWaiting: { control.isQueued($0) }) {"))
        // Each sentence on a turn names whose, or it stands for a minute whatever has become of it.
        let file = try JobsRedrawTests.source("Sources/Pulse/WorkControl.swift")
        let turns = file.split(separator: "\n").filter { $0.contains("PageNews(tf(.orderWaitsAs") || $0.contains("PageNews(tf(.orderRunsOn") }
        #expect(turns.count == 3 && turns.allSatisfy { $0.contains("turn: .init(") } && file.components(separatedBy: "tf(.orderWaitsAs").count == 3)
    }

    /// T224: a job he ended himself is no whole run; a list read before a render began is read again; a chat is asked about by its own name.
    @Test func thePageAsksAboutTheJobsAsTheyAre() throws {
        let control = try JobsRedrawTests.source("Sources/Pulse/WorkControl.swift"), page = try JobsRedrawTests.source("Sources/Pulse/JobsView.swift")
        #expect(control.components(separatedBy: "GateKeeper.shared.ended(byHim: members)").count == 3, "Stop and Force quit")
        #expect(control.contains("readOlder(than: age) || !pids.isSubset(of: rows.map(\\.pid)) ? nil : rows") && page.contains("control.recentRows(within: 4, holding: snap.pids)"))
        let read = try #require(page.range(of: "let snap = await Task.detached(priority: .utility) { JobsProbe.read() }.value")), stamped = try #require(page.range(of: "let read = ReadTime(), readAt = read.date"))
        #expect(read.upperBound < stamped.lowerBound, "the time is the list's own")
        #expect(control.contains("Target(key: w.key, name: w.called, isApp: "))
        let board = try JobsRedrawTests.source("Sources/Pulse/ChatCards.swift")
        #expect(board.contains("isStopping: { control.stopping[$0] != nil },") && board.contains("renderHolds: control.renderRuns.heavy") && board.contains("row.script.flatMap { control.target(render: $0) }"))
        #expect(board.contains("PutFirstMenu(projects: cards.rest, titles: control.agents.titles(cards.rest))"))
    }

    /// T226: what the gate's jobs took is written as each ends, and read again by the next Steinra.
    @Test func theLedgerIsFedByTheGatesOwnLook() throws {
        let keeper = try JobsRedrawTests.source("Sources/Pulse/GateKeeper.swift")
        let judge = try JobsRedrawTests.window(keeper, from: "private func judge(_ s: Sample) async {", to: "private func apply(")
        #expect(judge.contains("awake = lastLook.map { at.awakeSince($0) } ?? 0\n        lastLook = at"), "a lid closed for the night is no work")
        #expect(judge.contains("clocks.look(look.state.running, awake: awake, now: now, done: files.done)") && judge.contains("runs = clocks\n"))
        #expect(judge.contains("keep(whole)") && keeper.contains("for run in whole { past.add(run) }") && keeper.contains("for run in whole { await ledger.append(run) }"))
        #expect(judge.contains("let whole = GateRuns.whole(ended, stopped: endedByHim)\n        endedByHim.formIntersection(look.state.running.compactMap(\\.pid))"), "asked before the job that is over is forgotten (T224)")
        // T252: a file another program held at the start was taken for one without runs, and what ended meanwhile was forgotten by the read.
        #expect(keeper.contains("Task { await readPast() }") && keeper.contains("if let read = await ledger.pastIfRead() { past = read; break }") && !keeper.contains("ledger.past()"))
        #expect(keeper.contains("guard endedEarly == nil else { endedEarly?.append(contentsOf: whole); return }"))
    }

    /// T196: a job outside a Terminal tab, killed while paused, left what it had started stopped for good.
    @Test func aPausedJobIsLookedAtWithThePageClosed() throws {
        let body = try Self.body("private func schedule() {", to: "private func refreshSoon()")
        #expect(body.contains("held.isEmpty ? nil : Self.heldTick") && body.contains("Task.sleep(for: pace, tolerance: pace / 10)"))
    }

    /// T292: a job's end is judged before what he stopped is forgotten, his Stop is silent with the script around the job, and the list is read for new jobs with My jobs closed too.
    @Test func aJobsEndIsHeardWithThePageClosedAndHisStopIsNot() throws {
        #expect(try Self.body("func observe(rows:", to: "schedule()").contains("        hearEnds(now: now)\n        forgetGone(readAt: readAt)\n"))
        for (start, end) in [("func stop(_ t: Target) {", "func forceQuit("), ("func forceQuit(_ t: Target) {", "func addToOrder(")] {
            #expect(try Self.body(start, to: end).contains("        JobBell.shared.hush()\n"), "\(start)")
        }
        let hear = try Self.body("private func hearEnds(now: Date) {", to: "\n    }\n")
        #expect(hear.contains("$0.kind.joinsOrder && !$0.isOwnersEditor && !$0.isOpenEditor && !$0.isTalk") && hear.contains("isStopped: { stopping[$0] != nil }"))
        #expect(hear.contains("waits: renderRuns.waiting.contains($0.key.pid)") && hear.contains("isLeftBehind: $0.isLeftBehind"))
        #expect(try Self.body("private func schedule() {", to: "ticker?.cancel()").contains("JobBell.chosen.pace.map { .seconds($0) }"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/PulseApp.swift").contains("            WorkControl.shared.recoverAfterCrash()\n            WorkControl.shared.listen()\n"))
        let bell = try JobsRedrawTests.source("Sources/Pulse/JobBell.swift")
        #expect(bell.contains("self.watched[key] != nil, !ProcessProbe.alive(key) else { return }"), "one that cannot be watched is told as ended at once")
        #expect(bell.contains("eventMask: .exit") && bell.contains("isTold: { job in waitsNoMore || job.request.map { files.done($0) != nil || files.request($0) == nil } ?? true },"))
        #expect(bell.contains("isStopped: { key in isStopped(key) || known[key].flatMap(files.done).map { $0.stopped == true || $0.byOwner == true || $0.waitEnd != nil } ?? false })")
                && bell.contains("if owedSince != nil { again() }"), "a record that comes late is looked for again, by itself")
    }

    /// T319: a job inside another one has that one's place, at the gate as well; a job that has nothing at work but a step that cannot start holds nobody back.
    @Test func aStepOfAJobGoesByThatJobsPlace() throws {
        let entry = try Self.body("func entry(_ row: JobCards.Row)", to: "\n    }\n\n")
        #expect(entry.contains("w.canBePlaced ? entry(of: (w.viaGate ? around(w.pid) : nil) ?? w) : nil") && entry.contains("if let outer = w.client.flatMap(around) { return entry(of: outer) }"))
        #expect(try Self.body("private func asker(", to: "\n").contains("renderRuns.clients[client] ?? around(client)?.pid"))
        #expect(try Self.body("private func asked(by job: Int32", to: "\n    }\n").contains("$0.client.flatMap(asker) == job"))
        #expect(try Self.body("private var stuck: Set<JobKey> {", to: "\n    }\n").contains("return !work.contains { $0.viaGate && $0.key != e.key && around($0.pid)?.key == e.key }"))
    }

    /// T319: macOS drew its questions and menus from the left in every language written from the right. Its key is read as the app starts, so it is set before the first window.
    @Test func macOSIsToldTheDirectionAtEachStartAndAtHisPick() throws {
        let choice = try JobsRedrawTests.source("Sources/Pulse/LanguageChoice.swift")
        #expect(choice.components(separatedBy: "Self.tellDirection(language)\n").count == 3 && choice.contains("static let directionKey = \"AppleTextDirection\""))
        #expect(choice.contains("if language.writesRightToLeft { UserDefaults.standard.set(true, forKey: directionKey) } else if isSet { UserDefaults.standard.removeObject(forKey: directionKey) }"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/PulseApp.swift").contains("_ = MainActor.assumeIsolated { LanguageChoice.shared }"))
    }
}
