import Foundation
import PulseCore
import Testing
@testable import PulseWinProbes

/// T202 group 2: rules of the Windows pages, read from the PulseWin sources (the app target has no test module), each
/// window ending at a structural marker (`MeasuringCopyTests.window`).
@Suite struct WindowPagesTests {
    static func body(_ file: String, _ head: String) throws -> Substring {
        try MeasuringCopyTests.window(try MeasuringCopyTests.source(file), from: head, to: "\n}\n")
    }

    /// G5-3: the battery row goes once a PC is known to have none; a press before the next paint opened its
    /// neighbour's page.
    @Test func aHealthPressActsOnTheRowAsDrawn() throws {
        let run = try Self.body("HealthPage.swift", "func runHealthAction(")
        #expect(run.contains("switch drawnHealthRows[index]") && run.contains("index < drawnHealthRows.count"))
        #expect(!run.contains("visibleHealthRows"), "a press reads the rows as they are now")
        #expect(try Self.body("HealthPage.swift", "func drawHealth(").contains("drawnHealthRows = rows"))
    }

    /// G7-3, T203: Free up memory and game mode's frame both leave out what a job runs in, and "Saved" is said only when it is.
    @Test func whatAJobRunsInIsLeftOutEverywhere() throws {
        #expect(try Self.body("MainWindow.swift", "func refreshMain()").contains("hosts: jobHostPIDs())"))
        let gamer = try MeasuringCopyTests.source("GamerFrame.swift")
        #expect(gamer.components(separatedBy: "jobPIDs: jobHostPIDs()").count == 3 && gamer.contains("guard let jobItems else { return nil }"))
        #expect(try Self.body("GameMode.swift", "func toggleGameMode(").contains("if gameModeOn { gamerStarted() }"), "a measuring copy turns nothing on")
        #expect(try Self.body("GamerFrame.swift", "func saveGamerChoice(").contains("gamerNews = refusal?.text ?? t(.gamerSaved)"))
        #expect(try MeasuringCopyTests.source("JobsControl.swift").contains("return Refusal(error)"))
    }

    /// T223, F2-1, F2-9: a list the start could not read is asked again before the start says there is nothing to do, and one way gives back what a dead
    /// Steinra had slowed, read at the start or later.
    @Test func aStartComesBackToWhatItCouldNotRead() throws {
        let jobs = try MeasuringCopyTests.source("JobsControl.swift"), recover = try Self.body("JobsControl.swift", "func recoverJobs() {")
        #expect(MeasuringCopyTests.before("if [JobsFile.held, .slowed].contains(where: \\.isUnread) { jobControl.listsUnread() }", "else { return }", in: recover))
        #expect(jobs.contains("var isUnread: Bool { url.map(Self.unread.holds) ?? false }"))
        #expect(jobs.contains("JobsFile.slowed.save(slowed, late: { giveBackSlowed($0, but: slowed) })") && recover.contains("JobsFile.slowed.save([SlowedProcess](), late: { giveBackSlowed($0) })"))
        #expect(recover.contains("    giveBackSlowed(slowed)\n"))
        let give = try Self.body("JobsControl.swift", "func giveBackSlowed(")
        for part in ["WorkProbe.unslow(old)", "WinJobs.heirs(of: old,", "WinJobs.strays(of: old,", ".filter { !kept.contains($0.key) })"] { #expect(give.contains(part), "\(part)") }
    }

    /// T223, G3-2: whom an app's update may end is asked of the processes as they are at the press, not at the last read of My jobs.
    @Test func anAppsUpdateAsksWhoRunsInIt() throws {
        let press = try Self.body("UpdatesApps.swift", "func installDrawnApp(")
        #expect(MeasuringCopyTests.before("readJobs()", "sessions = sessionHostPIDs()", in: press) && press.contains("sessions: sessions, jobs: jobHostPIDs())"))
        // What to quit, and that a session goes with it.
        #expect(press.contains(#"tf(.updAppOpenWindows, ["program": app.name]) + (WinApps.holdsSession(running, sessions) ? " " + t(.updAppHasSessionWindows) : "")"#))
        #expect(press.contains("rows.map { labelledText($0.program.name, ($0.note ?? .noWindow).text) }"))
        #expect(try Self.body("GamerFrame.swift", "func sessionHostPIDs()").contains("$0.kind == .claudeSession"))
    }

    /// T304: the number had half the card whatever MIN AVG MAX took of it. The text check measures each text against its own room, so two that lie over each other passed.
    @Test func historysNumberHasWhatItsThreeReadingsLeave() throws {
        let page = try Self.body("HistoryPage.swift", "func drawHistory(")
        #expect(page.contains("let left = cardWidth - 32 - (numbersBeside ? stats.reduce(0) { $0 + $1.width + 14 } : 0)") && page.contains("headTop + 16 + 18, left, 32)") && !page.contains("cardWidth / 2"))
        #expect(page.contains("let cardHeight = 16 + lift + 50 + under + 12 + 120 + 16.0") && page.contains("let chartTop = headTop + 16 + 50 + under + 12"))
        #expect(page.contains("p.width(FontFit.widestDigits(number(metric)), FontFit.smallest(of: 26), FW_BOLD) <= cardWidth - 32 - three"))
    }

    /// T303: the daemon that builds for a gate job stands in no job object of Windows'; what the row counts, what heat goes by and what Pause reaches all go by the members with it.
    @Test func aGateJobIsReadWithTheDaemonThatBuildsForIt() throws {
        let read = try Self.body("JobsControl.swift", "func readJobs() {")
        #expect(MeasuringCopyTests.before("guard let processes = WorkProbe.read() else { return }", "members = BuildDaemons.withDaemons(inObjects, in: processes)", in: read))
        #expect(read.contains("now: now, members: inObjects),\n") && read.contains("members: members, inObjects: inObjects, in: processes, previous: base?.previous ?? [:], interval: base?.interval ?? 0)"))
        #expect(read.contains("members: members, gateUse: jobGateUse.own") && read.contains("jobControl.gateMembers = members"))
        #expect(try Self.body("JobsControl.swift", "private func findJobs(").contains("gateMembers: members, gateUse: gateUse"))
    }

    /// T302: Open at login, Background items and Update apps asked "Quit?" and said nothing of the job in the program; one that began while a question stood went with it on every page.
    @Test func everyQuitSaysWhatRunsInTheProgramAndAsksOnceMoreAfterTheYes() throws {
        let page = "FreeUpMemoryPage.swift", ask = try Self.body(page, "func mayGo(")
        #expect(MeasuringCopyTests.before("let told = workNow(in: program)", "guard confirm(", in: ask) && ask.contains("body: [told?.text, body]"))
        #expect(ask.contains("guard let now = workNow(in: program), now != told else { return true }"), "after the yes")
        #expect(MeasuringCopyTests.before("readJobs()", "WinFreeUp.work(in: program, sessions: sessionHostPIDs(), jobs: jobHostPIDs())", in: try Self.body(page, "func workNow(")))
        for (head, act) in [("func quit(_ row", "ProgramControl.askToClose("), ("func forceQuitOffered(", "ProgramControl.forceEnd(")] {
            let body = try Self.body(page, head)
            #expect(MeasuringCopyTests.before("guard mayGo(", act, in: body) && !body.contains("confirm("), "\(head)")
        }
        // Every page's Quit goes that way.
        for (file, head) in [("LoginPage.swift", "func quitDrawnLogin("), ("BackgroundPage.swift", "func quitStillOpen("), ("UpdatesApps.swift", "func quitAppStillOpen("), (page, "func quitDrawnRow("),
                             (page, "func quitSuggestion("), (page, "func quitPagedRow(")] {
            #expect(try Self.body(file, head).contains("quit(row)"), "\(head)")
        }
        let others = try FileManager.default.contentsOfDirectory(atPath: MainIDBandTests.window.deletingLastPathComponent().path).filter { $0.hasSuffix(".swift") && ![page, "GamerFrame.swift"].contains($0) }
        #expect(others.count > 30)
        for file in others { #expect(try !MeasuringCopyTests.source(file).contains("ProgramControl.askToClose("), "\(file) asks a program to close past the question") }
    }

    /// T204: the update is his Steinra's, never a measuring copy's nor one built here; off means nothing is asked; nothing is fetched on
    /// the window's thread; a Setup is run only at an idle moment that lasted, written down first, by a copy that starts before the
    /// one-Steinra mutex.
    @Test func theSelfUpdateKeepsToItsRules() throws {
        let refresh = try Self.body("Strip.swift", "func refresh() {")
        #expect(MeasuringCopyTests.before("guard !measuringCopy else {", "lookAtGate()", in: refresh) && MeasuringCopyTests.before("lookAtGate()", "stepSelfUpdate()", in: refresh))
        let update = try MeasuringCopyTests.source("SelfUpdate.swift")
        #expect(update.contains("private let canUpdate = releasedCopy && installedVersion != nil && !NewVersion.makersKey.isEmpty && updateSwap != nil"))
        for press in ["startSelfUpdate", "toggleSelfUpdate", "lookForUpdateNow", "installUpdateNow"] {
            #expect(try Self.body("SelfUpdate.swift", "func \(press)(").contains("guard canUpdate, !measuringCopy, "), "\(press): a copy beside his acts on his update")
        }
        let step = try Self.body("SelfUpdate.swift", "func stepSelfUpdate(")
        #expect(MeasuringCopyTests.before("guard updateOn, updateDoing == nil, updateSteps > ", "if updateRecord.isDue(now: now) { look(pressed: false) } else", in: step))
        #expect(MeasuringCopyTests.before("updateIdle = momentNow().allows(pressed: false) ? updateIdle + 1 : 0", "if updateIdle >= WinUpdate.steps(in: ", in: step))
        #expect(update.components(separatedBy: "install(ready, pressed: ").count == 4, "a Setup is run at the idle moment and on his press only")
        #expect(try Self.body("Strip.swift", "case UINT(WM_CLOSE):").contains("guard mayCloseForUpdate() else { return WinUpdateSwap.staysOpen }"), "what he began since is lost")
        #expect(try Self.body("SelfUpdate.swift", "func mayCloseForUpdate(").contains("return momentNow().allows(pressed: updatePressed)"))
        #expect(try Self.body("SelfUpdate.swift", "func installUpdateNow(").contains("momentNow().allows(pressed: true) else { return }"))
        #expect(try Self.body("SelfUpdate.swift", "private func take(").contains("if let ready = updateRecord.ready, momentNow().allows(pressed: true) { install(ready, pressed: true) }"))
        let look = try Self.body("SelfUpdate.swift", "private func look(")
        #expect(MeasuringCopyTests.before("Thread {", "MeteredConnection.isInUse()", in: look) && MeasuringCopyTests.before("MeteredConnection.isInUse()", "lookAtReleases(", in: look))
        let install = try Self.body("SelfUpdate.swift", "private func install(")
        #expect(MeasuringCopyTests.before("guard saveUpdateRecord() else {", "Thread {", in: install) && MeasuringCopyTests.before("Thread {", "updateSwap.start()", in: install))
        let main = try MeasuringCopyTests.source("main.swift")
        #expect(MeasuringCopyTests.before("startSelfUpdate()", "lookAtGateAtStart()", in: main[...]), "the gate's first state hides the last Steinra's crash")
        #expect(MeasuringCopyTests.before("argument(WinUpdateSwap.flag)", "OneSteinra.claim(", in: main[...]))
    }

    /// A file that did not carry the maker's signature came down again every day, 20 MB each time (found by the Mac's reader, 2026-12-22):
    /// the signature is asked for first, and one refused before ends it.
    @Test func aRefusedSetupIsNotDownloadedAgain() throws {
        let fetch = try Self.body("SelfUpdate.swift", "private func fetch(")
        #expect(MeasuringCopyTests.before("record.hasRefused(offer, signature: signature)", "WinUpdateFetch.save(offer.file", in: fetch))
        #expect(MeasuringCopyTests.before("guard swap.isReady(offer) else { swap.clean(); return .unsigned(signature) }", "return .whole", in: fetch))
        #expect(try Self.body("SelfUpdate.swift", "private func take(").contains("case .unsigned(let signature): updateRecord.refuse(offer, signature: signature)"))
    }

    @Test func aQuestionOnTheScreenHoldsAnUpdate() throws {
        #expect(try MeasuringCopyTests.source("FreeUpMemoryPage.swift").contains("questionsOpen += 1"), "an update could close Steinra under a question")
    }

    /// T205: pages are checked on copies beside his Steinra: a press there froze his job for good. And a start that finds no catalogs still
    /// wakes what the last Steinra held.
    @Test func aCopyTouchesNoJobAndAStartWithoutWordsStillWakes() throws {
        let jobs = try MeasuringCopyTests.source("JobsControl.swift")
        #expect(jobs.contains("let windowsHands = measuringCopy ? JobHands.none : JobHands("))
        #expect(jobs.contains("guard !measuringCopy, let file = file(value) else { return .notPermitted }"))
        #expect(try Self.body("GameMode.swift", "func startGameMode(").contains("guard !gameModeOn, !measuringCopy else { return }"))
        let main = try MeasuringCopyTests.source("main.swift")
        #expect(MeasuringCopyTests.before("_ = jobControl.wakeAll()", "Catalogs.missing()", in: main[...]))
        #expect(try Self.body("JobsControl.swift", "func recoverJobs(").contains("giveBackSlowed(slowed)"))
    }

    /// T205: the last Steinra's state is read before this one's first look writes over it; the order judges the GPU as the gate does; a
    /// job told as paused is read again, and an unanswered Stop does not stand for ever.
    @Test func theGateAndTheOrderReadWhatIsTrueNow() throws {
        let look = try Self.body("GateKeeper.swift", "func lookAtGate(")
        #expect(MeasuringCopyTests.before("TimedNotices(last: gateFiles.state())", "GateDesk.look(", in: look))
        #expect(MeasuringCopyTests.before("if readsOld, gateState?.wantsFreshList(asked: gateFiles.listedRequests().subtracting(gateLooked), now: now) ?? true { readJobs() }", "let paused = Set(", in: look))
        let read = try Self.body("JobsControl.swift", "func readJobs(")
        let jobs = try MeasuringCopyTests.source("JobsControl.swift")
        #expect(jobs.contains("func orderRoom(_ items: [WorkItem]) -> GateReading? { laptopRoom(items).map { gateState?.beside($0) ?? $0 } }"))
        #expect(jobs.components(separatedBy: "reading: orderRoom(").count == 5 && !jobs.contains("reading: laptopRoom("), "a press or a read judges the GPU by the bare reading")
        #expect(read.contains("asked in asked.at.isWithin(jobAskedFor, of: now) && "))
    }

    /// T269: the keeper hands the shared rule what it judges the turns by. Without `cpuOf` no job waited for the processor on Windows, and nothing said so.
    @Test func theGateKnowsWhoWorksOnTheProcessor() throws {
        let look = try Self.body("GateKeeper.swift", "func lookAtGate(")
        #expect(look.contains("held: { r in gateBook.held(r, runs: gateState?.running.contains { $0.id == r.id } ?? false) },"), "T276: what a job that loads held before is kept from the others")
        #expect(look.contains("cpuOf: { gateRecentUse.most($0) }, runs: { gateBook.past?.of($0.name, in: $0.folder) ?? [] }, worked: { gateBook.worked($0) },"))
        #expect(MeasuringCopyTests.before("readJobs()", "gateRecentUse.take(gateProcessorUse(), at: jobReadAt)", in: look) && MeasuringCopyTests.before("gateRecentUse.take(", "GateDesk.look(", in: look))
        #expect(try Self.body("GateKeeper.swift", "func gateProcessorUse()").contains("jobControl.gateMembers[pid, default: []].union([pid])"), "a job whose steps work under other rows reads as idle")
        #expect(try Self.body("GateKeeper.swift", "func gateProcessorUse()").contains("if let used = jobGateUse.whole[pid] ?? "), "T277: the job object's own account first")
        let read = try Self.body("JobsControl.swift", "func readJobs()")
        #expect(MeasuringCopyTests.before("jobGateUse = BuildDaemons.added(to: GateJobObject.use(accounts,", "findJobs(processes,", in: read) && read.contains("gateUse: jobGateUse.own,") && read.contains("gate: gateUse,"))
    }

    /// T266: while memory is red the groups are read between the minutes, and only they: the stuck reporters are judged from one minute's walk to the next, and the
    /// battery is asked once a minute.
    @Test func redMemoryReadsTheGroupsBetweenTheMinutes() throws {
        let record = try Self.body("HistoryRecording.swift", "func recordHistory(")
        #expect(record.contains("if isMinute || AlertEngine.wantsList(readAt: groupListedAt, pressure: WinWarnings.pressure(readings), now: now), groupInbox.begin() {\n        if isMinute { groupReadAt = now }\n        groupListedAt = now\n"))
        #expect(record.contains("switch isMinute ? HealthReadings.battery() : nil {") && record.contains("let processes = isMinute ? WorkProbe.read(closed: { closed.append($0) }) : nil"))
    }

    /// T309: an Arabic question stood from left to right. GDI's older marks for its words too: a list of names comes with isolates.
    @Test func aQuestionAndTheStripsMenuRunAsTheirLanguageDoes() throws {
        let ask = try Self.body("FreeUpMemoryPage.swift", "func confirm(")
        #expect(ask.contains("withWide(OlderMarks.forGDI(title)) { instruction in withWide(OlderMarks.forGDI(body)) { content in"))
        #expect(MeasuringCopyTests.before("if Language.current.writesRightToLeft { config.dwFlags |= 0x2000 }", "TaskDialogIndirect(&config,", in: ask))
        #expect(try MeasuringCopyTests.source("Strip.swift").contains("TrackPopupMenu(menu, UINT(TPM_RIGHTBUTTON) | (Language.current.writesRightToLeft ? 0x8000 : 0), cursor.x"), "and the strip's menu")
    }

    /// T267: the strip is made with the style the test of it uses, and its menu gives the front back.
    @Test func theStripGivesTheKeysBack() throws {
        #expect(try MeasuringCopyTests.source("main.swift").contains("strip = CreateWindowExW(WindowOrder.stripStyle, stripClass,"))
        let menu = try MeasuringCopyTests.window(try MeasuringCopyTests.source("Strip.swift"), from: "case UINT(WM_RBUTTONUP):", to: "case UINT(WM_COMMAND):")
        #expect(MeasuringCopyTests.before("closePreviewAtClick()", "let before = GetForegroundWindow()", in: menu), "the closed preview would get the front")
        #expect(try MeasuringCopyTests.source("Strip.swift").contains("case UINT(WM_LBUTTONDOWN):\n        closePreviewAtClick()\n        return 0\n"), "a click beside the label leaves the preview open")
        #expect(try MeasuringCopyTests.source("Strip.swift").contains("return LRESULT(MA_NOACTIVATE)\n    case UINT(WM_LBUTTONDOWN):"), "with the preview in front a click makes the strip the active window")
        #expect(try MeasuringCopyTests.source("Reachable.swift").contains("guard let button, WindowOrder.staysBehind(GetParent(button)) else { return DefSubclassProc(button, message, wParam, lParam) }\n        return WindowOrder.quietClick(button, message, lParam)"))
        #expect(MeasuringCopyTests.before("previewCameFrom = GetForegroundWindow()", "ShowWindow(window, SW_SHOW)", in: try Self.body("Preview.swift", "func togglePreview()")))
        let hide = try Self.body("Preview.swift", "func hidePreview(")
        #expect(MeasuringCopyTests.before("let hadFront = GetForegroundWindow() == window", "ShowWindow(window, SW_HIDE)", in: hide), "one that a click elsewhere had closed would take the front from it")
        #expect(hide.contains("if hadFront, let from = previewCameFrom, IsWindowVisible(from), GetForegroundWindow() != from { SetForegroundWindow(from) }"))
        #expect(try Self.body("Preview.swift", "func closePreviewAtClick()").contains("if let preview, IsWindowVisible(preview), !previewAsking { hidePreview(preview) }"))
        #expect(MeasuringCopyTests.before("let before = GetForegroundWindow()", "SetForegroundWindow(window)", in: menu)
                && MeasuringCopyTests.before("DestroyMenu(menu)", "if let before, before != window, GetForegroundWindow() == window { SetForegroundWindow(before) }", in: menu))
    }

    /// T262: for 16 s and more after a start `steinra status` said that no Steinra runs. The first look came with the first tick, and behind the dates of every
    /// record there is.
    @Test func aStartingSteinraAnswersItsAgentsAtOnce() throws {
        let main = try MeasuringCopyTests.source("main.swift")[...], first = "if !measuringCopy { lookAtGateAtStart() }"
        #expect(main.contains("ShowWindow(stripWindow, SW_SHOWNOACTIVATE)\n\nUpdateWindow(stripWindow)\n\nlet stateBefore = measuringCopy ? nil : gateFiles.state()\n" + first + "\n"),
                "the strip waits for the look, or the look for more than the state it would write over (T361)")
        for later in ["startCrashRead(", "listenForToastClicks()", "SetTimer(stripWindow, refreshTimer,"] {
            #expect(MeasuringCopyTests.before(first, later, in: main), "the agents wait for \(later)")
        }
        #expect(MeasuringCopyTests.before("lookAtGate()", "gateLookedAt = .distantPast", in: try Self.body("GateKeeper.swift", "func lookAtGateAtStart(")),
                "a job that wants the GPU waits out the pace once more")
        let look = try Self.body("GateKeeper.swift", "func lookAtGate("), prune = try Self.body("GateKeeper.swift", "func pruneGate(")
        #expect(look.contains("    pruneGate(now: now)\n") && !look.contains("pruneDone("), "the window's thread reads the date of every record")
        #expect(prune.contains("Thread { gateFiles.pruneDone(now: now) }.start()"))
    }

    /// The text check measures the widest a size gets: with this PC's own numbers a cut showed only when 1,000 MB were in use (2026-12-22).
    @Test func theTextCheckMeasuresTheWidestSizes() throws {
        let page = try Self.body("FreeUpMemoryPage.swift", "func drawFreeUp(")
        #expect(page.contains("--fit-check\") ? 1_072_693_248 : b)") && page.contains("size(r.used)") && page.contains("pageFileUsed.map(size)"))
    }

    /// G5-14: each paint asked the disk up to four times a row for a report file.
    @Test func paintingTheCrashesAsksNoDisk() throws {
        #expect(!(try Self.body("CrashesPage.swift", "func drawCrashes(").contains("reportPath")), "a paint asks the disk")
        #expect(try Self.body("CrashesPage.swift", "func startCrashRead(").contains("CrashEvents.reportPath"))
        #expect(try Self.body("CrashesPage.swift", "func takeCrashNews(").contains("crashesWithReport = news.reports"))
    }

    /// G5-2: a read begun before the owner's tick does not put it back, and ticks are saved one by one in order.
    @Test func aReadBegunBeforeATickDoesNotUndoIt() throws {
        #expect(try Self.body("ReportPage.swift", "func takeReportNews(").contains("if l.edits == reportTickEdits || !sameWeek { reportTicked = l.ticked }"))
        let read = try Self.body("ReportPage.swift", "func startReportRead(")
        #expect(MeasuringCopyTests.before("let edits = reportTickEdits", "Task {", in: read), "the count is taken after the read began")
        let toggle = try Self.body("ReportPage.swift", "func toggleDrawnIdea(")
        #expect(toggle.contains("reportTickEdits += 1"))
        #expect(MeasuringCopyTests.before("await before?.value", "await store.setTick(", in: toggle), "two saves may land in either order")
        #expect(!toggle.contains("setTicked("), "a tick saves the whole set")
    }

    /// G5-12: a failed Sunday save rebuilt the week every 2 s.
    @Test func aFailedSundaySaveWaits() throws {
        let save = try Self.body("ReportPage.swift", "func saveSundayReportIfDue(")
        #expect(save.contains("autoSaveFailedAt = ended.week == nil ? now : nil"))
        #expect(MeasuringCopyTests.before("WeeklyReport.mayTryAgain(failedAt: autoSaveFailedAt, now: now)", "autoSaving = true", in: save))
    }

    /// G5-8: explorer.exe by its bare name may be one planted in the current folder.
    @Test func explorerIsStartedByItsFullPath() throws {
        #expect(try Self.body("MainWindow.swift", "func openExplorer(").contains(#"withWide(windowsFolder + "\\explorer.exe")"#))
        #expect(try MeasuringCopyTests.source("MainWindow.swift").contains("func selectInExplorer(_ path: String) { openExplorer("))
        #expect(try Self.body("GonePage.swift", "func showGoneFolder(").contains("openExplorer("))
        // T223, D1: that was the rule of one button; its twin on Leftovers kept the bare name.
        for file in try FileManager.default.contentsOfDirectory(at: MainWindowTimerTests.sources, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            #expect(try !String(contentsOf: file, encoding: .utf8).contains(#"withWide("explorer.exe")"#), "\(file.lastPathComponent)")
        }
    }

    /// T223, D2: the shell says no to a strip it knows already (measured), and it was taken for no band at all. D4: no glass from a film's pixels.
    @Test func theStripIsRegisteredAnewAndLeavesAFilmAlone() throws {
        let register = try Self.body("Strip.swift", "func registerAppBar(")
        #expect(MeasuringCopyTests.before("if anew { SHAppBarMessage(DWORD(ABM_REMOVE), &registration) }", "SHAppBarMessage(DWORD(ABM_NEW), &registration)", in: register))
        let strip = try MeasuringCopyTests.source("Strip.swift")
        #expect(strip.components(separatedBy: "registerAppBar(anew: true)").count == 2)
        #expect(try Self.body("Strip.swift", "func updateStripGlass()").contains("guard let window = strip, !fullScreenOpen || WindowOrder.isInSight(window, at: labelScreenRect()) else { return }"))
        #expect(strip.contains("if !open { updateStripGlass(); refreshLabel() }"), "it stood in the film's colours until the next look")
        // A new Explorer says nothing of a film that ended while there was none.
        #expect(strip.contains("registerAppBar(anew: true)\n        askFullScreen()\n        sweepBand()") && strip.contains("setFullScreen(lParam != 0)"))
    }

    /// T229: a line of facts in Arabic, Hebrew or Persian was drawn with an empty box for each of its isolates (`OlderMarks`): no text goes to GDI as it is,
    /// to be measured or to be drawn, and no page draws by itself.
    @Test func everyTextGoesToGDIWithTheMarksItKnows() throws {
        let glass = try MeasuringCopyTests.source("Glass.swift")
        #expect(!glass.contains("text.utf16") && glass.components(separatedBy: "gdiUnits(text)").count == 5)
        #expect(glass.contains("func gdiUnits(_ text: String) -> [UInt16] { Array(OlderMarks.forGDI(text).utf16) }"))
        for file in try FileManager.default.contentsOfDirectory(atPath: PauseReadsFirstTests.folder.path) where file.hasSuffix(".swift") && file != "Glass.swift" {
            let source = try MeasuringCopyTests.source(file)
            for call in ["DrawThemeTextEx(", "DrawTextW(", "GetTextExtentPoint32W("] { #expect(!source.contains(call), "\(file) draws by itself") }
        }
    }

    /// T223, D3: the page's own read took the made-up jobs' place, and "0 cuts" said nothing of the order's card.
    @Test func theFitCheckMeasuresItsMadeUpJobs() throws {
        let fit = Substring(try MeasuringCopyTests.source("FitCheck.swift"))
        let jobs = try MeasuringCopyTests.window(String(fit), from: "let controlBefore = jobControl", to: "turnTo(.report)")
        #expect(MeasuringCopyTests.before("turnTo(.jobs)", "(jobsSample, jobControl, placesOpen) = (sample.page, sample.order, sample.page.open)", in: jobs) && jobs.contains("for isFirst in [true, false] {"))
        #expect(MeasuringCopyTests.before("measureShownPage(", "if jobControl.order.entries.count != 3 || jobControl.order.arriving.count != 1 || drawnJobs.isEmpty || drawnPlaces.isEmpty != isFirst { lines.append(", in: jobs))
    }

    /// T260: each language opened every page anew. That began all its reads again, whose answers nobody took in, and Health check forgets the ones it has as it
    /// is opened: it stood empty in all 106 languages, and "0 cuts" said nothing of its sentences.
    @Test func theFitCheckReadsThePCOnceAndMeasuresHealthChecksSentences() throws {
        let fit = try MeasuringCopyTests.source("FitCheck.swift")
        let each = try MeasuringCopyTests.window(fit, from: "for language in mine {", to: "(fitCuts, measuredOnce) = (nil, nil)")
        // Each sentence is measured once a language (T261), and only here: a normal paint keeps nothing.
        #expect(MeasuringCopyTests.before("measuredOnce = [:]", "Language.choice = language", in: each))
        let glass = try MeasuringCopyTests.source("Glass.swift")
        #expect(glass.contains("nonisolated(unsafe) var measuredOnce: [MeasuredText: (w: Double, h: Double)]?\n"))
        // What is known already selects no letters, so each text that is drawn selects its own, after it was measured.
        let wrapped = try MeasuringCopyTests.window(glass, from: "func drawWrapped(", to: "\n}"), line = try MeasuringCopyTests.window(glass, from: "func drawText(", to: "\n}")
        #expect(MeasuringCopyTests.before("wrappedHeight(context, text, chosen", "SelectObject(context, chosen)", in: wrapped) && MeasuringCopyTests.before("SelectObject(context, chosen)", "DrawThemeTextEx(", in: wrapped))
        #expect(MeasuringCopyTests.before("SelectObject(context, chosen)", "DrawThemeTextEx(", in: line))
        #expect(!each.contains("showPage(") && !each.contains("Read()") && !each.contains("serve("), "a language reads the PC again")
        #expect(MeasuringCopyTests.before("healthFacts = sample", "measureShownPage(language, \"health+sample", in: each) && each.contains("healthFacts = healthBefore"))
        let turn = try MeasuringCopyTests.window(fit, from: "func turnTo(", to: "\n    }")
        #expect(turn.contains("currentPage = page") && turn.contains("scrollY = 0") && !turn.contains("showPage") && !turn.contains("read"))
        // Shapes, letters and the buttons' twins are left out by one word, which no normal run says.
        let main = try MeasuringCopyTests.source("MainWindow.swift")
        #expect(fit.contains("drawsNothing = !arguments.contains(\"--fit-draw\")") && main.contains("mainDrawn = drawn\n    \n    guard !drawsNothing else { return }"))
        #expect(try MeasuringCopyTests.source("Glass.swift").contains("nonisolated(unsafe) var drawsNothing = false"))
        for file in try FileManager.default.contentsOfDirectory(atPath: PauseReadsFirstTests.folder.path) where file.hasSuffix(".swift") && file != "FitCheck.swift" {
            let source = try MeasuringCopyTests.source(file).replacingOccurrences(of: "var drawsNothing = false", with: "")
            #expect(!source.contains("drawsNothing ="), "\(file) turns the drawing off")
        }
        // What had not come in is no pass.
        #expect(MeasuringCopyTests.before("while !missing().isEmpty", "var lines = missing().map", in: Substring(fit)))
        for flag in ["loginReading", "uninstallReading", "bgReading", "crashReading", "reportLoading"] {
            #expect(try MeasuringCopyTests.window(fit, from: "func missing()", to: "\n    }").contains(flag), "\(flag) is not waited for")
        }
        // Nothing is painted with its pixels before the reads either: 28 s of a debug copy's time went there (T261).
        #expect(MeasuringCopyTests.before("drawsNothing = !arguments", "showPage(page)", in: Substring(fit)))
    }

    /// T261: the open rail is measured before it is drawn, with the bold the shown page's title has; the check opens it on every page.
    @Test func theOpenRailTakesWhatItsTitlesNeed() throws {
        let main = try MeasuringCopyTests.source("MainWindow.swift")
        let rail = try MeasuringCopyTests.window(main, from: "func drawRail(", to: "\n}")
        #expect(MeasuringCopyTests.before("rail.opensTo = railOpens(p)", "let width = rail.width", in: rail) && !rail.contains("RailMotion.openWidth"))
        let opens = try MeasuringCopyTests.window(main, from: "func railOpens(", to: "\n}")
        #expect(opens.contains("RailPage.allCases.map(\\.title) + RailLink.allCases.map(\\.title)") && opens.contains("p.width($0, 13, FW_SEMIBOLD)") && opens.contains("RailFit.open(widest:"))
        #expect(try MeasuringCopyTests.source("FitStates.swift").contains("RailPage.allCases.map { page in FitState(page, \"rail open\", isFirstScreen: true) { rail = open } }"))
    }

    /// T265: the marks are in before the first sentence is read.
    @Test func khmerAndLaoAreMarkedBeforeASentenceIsRead() throws {
        let main = Substring(try MeasuringCopyTests.source("main.swift"))
        #expect(MeasuringCopyTests.before("Strings.directory = catalogs", "Strings.prepare = ", in: main) && MeasuringCopyTests.before("Strings.prepare = ", "loadLanguagePick()", in: main))
    }

    /// T261: a state changes a page's own values: what one sets and `keepPages` does not keep would stand in every page and language after it.
    @Test func whatAStateOfTheFitCheckSetsIsPutBack() throws {
        let fit = try MeasuringCopyTests.source("FitCheck.swift"), states = try MeasuringCopyTests.source("FitStates.swift")
        let loop = try MeasuringCopyTests.window(fit, from: "for state in states {", to: "fitCuts = FitCuts(")
        for measured in ["measureScreen(", "measureShownPage(", "measurePreview("] {
            #expect(MeasuringCopyTests.before("state.set()", measured, in: loop) && MeasuringCopyTests.before(measured, "putBack()", in: loop))
        }
        #expect(MeasuringCopyTests.before("fitWords(window, k)", "note(language, \"words\", k)", in: Substring(fit)))
        // Every value a page keeps (`nonisolated(unsafe) var`) that stands on the left of a "=" in a state.
        var values = Set<String>()
        for file in try FileManager.default.contentsOfDirectory(atPath: PauseReadsFirstTests.folder.path) where file.hasSuffix(".swift") {
            for found in try MeasuringCopyTests.source(file).matches(of: /(?m)^nonisolated\(unsafe\) (?:private )?var (\w+)/) { values.insert(String(found.output.1)) }
        }
        let kept = try MeasuringCopyTests.window(states, from: "func keepPages()", to: "\n}")
        let made = String(states[try #require(states.range(of: "func fitStates(")).lowerBound...])
        var set = Set<String>()
        for line in made.components(separatedBy: "\n") {
            for one in line.matches(of: #/\(((?:\w+(?:\.\w+)*, )+\w+(?:\.\w+)*)\) = |\b(\w+)(?:\.\w+)* = /#) {
                set.formUnion((one.output.1 ?? one.output.2 ?? "").components(separatedBy: ", ").map { $0.components(separatedBy: ".")[0] })
            }
        }
        set.formIntersection(values)
        #expect(set.count >= 60, "\(set.count) values found")
        for name in set.sorted() { #expect(kept.matches(of: try Regex("\\b\(name)\\b")).count == 2, "\(name) is set and not put back") }
    }

    /// T223: which Disable is in doubt, and that Leftovers' rows are asked as its scan asked them, Uninstall apps' as their rows said.
    @Test func thePagesHandOverWhatTheirRowsSaid() throws {
        let news = try Self.body("BackgroundPage.swift", "func takeBackgroundNews(")
        #expect(news.contains("!WinBackground.isSurelyRefused(refusal) { bgUnsure.insert(item.key) }") && news.contains("!WinBackground.isSurelyRefused($0.1) }.map(\\.0.key))"))
        #expect(MeasuringCopyTests.before("bgUnsure.subtract(", "forgetStarts(after: read.items)", in: news))
        #expect(try Self.body("BackgroundPage.swift", "func forgetStarts(").components(separatedBy: "unsure: bgUnsure").count == 3)
        #expect(try MeasuringCopyTests.source("GonePage.swift").contains("GoneLeftovers.removeOwn(pieces, places: places, asScanned: true)"))
        #expect(try MeasuringCopyTests.source("UninstallPage.swift").contains(#"saidUsed: Set(chosen.filter { $0.startedBy != nil }.map(\.id))"#))
        // Add folder…: the rules are read by the worker, once.
        let pick = try Self.body("OwnFoldersPage.swift", "func pickOwnFolders()")
        #expect(MeasuringCopyTests.before("Thread {", "DiskFolders.ownFolderPlaces(places)", in: pick) && !pick.contains("addOwnFolders("))
        #expect(try Self.body("DiskPage.swift", "func takeDiskNews()").contains("if let picked = news.picked { addPicked(picked.folders, picked.rules) }"))
    }

    /// T223, W2: the heirs of a lowered program are told by Windows' numbers, and the end of game mode hands them on by name: by their start alone one born
    /// after the clock was set back stayed below normal.
    @Test func theEndOfGameModeNamesTheHeirsToo() throws {
        let end = try Self.body("GameMode.swift", "func endGameMode(")
        #expect(MeasuringCopyTests.before("let raised = state.toRaise(WorkProbe.read() ?? [])", "jobControl.gameModeEnded(lowered: Set(raised.map(\\.key)), since: state.since)", in: end))
    }

    /// T223: game.json held as Steinra started was never asked again, and the next press wrote over it.
    @Test func aGameModeTheStartCouldNotReadIsAskedAgain() throws {
        let again = try Self.body("GameMode.swift", "func readGameModeAgain("), start = try Self.body("GameMode.swift", "func startGameMode(")
        #expect(again.contains("guard !gameModeOn, JobsFile.game.isUnread, gameModeUnread.isDue(now) else { return }") && MeasuringCopyTests.before("gameModeUnread.tried(now)", "recoverGameMode(tries: 1)", in: again))
        #expect(MeasuringCopyTests.before("guard !measuringCopy else {", "    readGameModeAgain()\n", in: try Self.body("Strip.swift", "func refresh()")), "a copy undoes nothing")
        #expect(MeasuringCopyTests.before("if JobsFile.game.isUnread { recoverGameMode(tries: 1) }", "guard !JobsFile.game.isUnread else {", in: start) && MeasuringCopyTests.before("guard !JobsFile.game.isUnread else {", "WinGameMode.start(", in: start))
        #expect(try MeasuringCopyTests.source("JobsControl.swift").contains("Self.unread.current($0, tries: tries, wait: 0.2)"))
        #expect(try MeasuringCopyTests.source("SelfUpdate.swift").contains("jobControl.isActing || gameModeOn"), "an unread list held every update back")
    }

    /// T223, D7: a start without words woke his jobs and left the programs a game had lowered slow, until a whole install.
    @Test func aStartWithoutWordsGivesBackWhatAGameHadLowered() throws {
        let main = Substring(try MeasuringCopyTests.source("main.swift"))
        #expect(MeasuringCopyTests.before("_ = jobControl.wakeAll()\n        giveBackGameMode()", "Catalogs.missing()", in: main))
        let give = try Self.body("GameMode.swift", "func giveBackGameMode()")
        #expect(give.contains("GameModeProbe.raise(state.toRaise(") && give.contains("AsusLaptop.setOverlay(before)"))
        #expect(MeasuringCopyTests.before("(left.lowered, left.heirs, left.overlayBefore) = ([], nil, nil)", "JobsFile.game.save(left)", in: give), "the next start would undo it again over his later picks")
        #expect(!give.contains("gpuEcoBefore"), "the laptop's part is the next whole start's")
    }

    /// G5-9: an installed copy walked up to C:\Resources\Strings, which any account may make.
    @Test func onlyABuildWalksUpForItsCatalogs() throws {
        let folder = try MeasuringCopyTests.window(try MeasuringCopyTests.source("Catalogs.swift"), from: "static func folder()", to: "\n    }\n")
        #expect(MeasuringCopyTests.before(#"guard folder.pathComponents.contains(".build") else { return nil }"#, "for _ in 0..<6", in: folder))
    }

    /// G6-5: one refusal flag for every write was cleared by the next part's success. Only `laptopTook` changes what
    /// was refused.
    @Test func eachLaptopPartKeepsItsOwnRefusal() throws {
        for file in ["LaptopPage.swift", "LaptopVisualCard.swift"] {
            let code = try MeasuringCopyTests.source(file)
            #expect(!code.contains("laptopRefused ="), "\(file) writes one flag for every part")
        }
        let took = try MeasuringCopyTests.source("LaptopPage.swift")
        #expect(took.contains("if taken { laptopRefusals.remove(part) } else { laptopRefusals.insert(part) }"))
        #expect(took.contains("laptopTook(.limit, AsusLaptop.setChargeLimit(limit))"))
        #expect(try MeasuringCopyTests.source("LaptopVisualCard.swift").contains("if let dimming { laptopTook(.dimming, dimming != .refused) }"))
    }

    /// T223: a refusal's line goes when that part is as he wants it, and only then.
    @Test func aRefusalStandsUntilItsOwnPartIsRight() throws {
        let news = try Self.body("LaptopVisualCard.swift", "func takeSplendidNews(")
        #expect(news.contains("if let gamut { laptopTook(.gamut, gamut != .refused) }"), "a refused gamut lost its line to the next mode")
        let apply = try Self.body("LaptopPage.swift", "func applyLaptop(")
        #expect(apply.contains("if plan.screenRate != nil || plan.overdrive != nil { laptopTook(.screen,"), "nothing written took a refused rate's line away")
        #expect(apply.contains("} else { laptopTook(.mode, true) }") && apply.contains("laptopTook(.keyboard, plan.keyboard.map { AsusLaptop.setKeyboardLevel($0, on: model) } ?? true)"))
        let gpu = try Self.body("LaptopPage.swift", "func switchGPU(")
        let already = try MeasuringCopyTests.window(String(gpu), from: "if gpuEcoNow == toEco {", to: "return\n")
        #expect(already.contains("laptopTook(.gpu, true)") && already.contains("if !gameModeOn { gpuPick.ended() }"))
        #expect(try Self.body("LaptopPage.swift", "func lookAtLaptop(").contains("if let eco, eco == wantedEco(pluggedIn: laptopPluggedIn) { laptopTook(.gpu, true) }"))
        // Game mode holds a pick back: only what settles it ends it.
        #expect(try !Self.body("LaptopPage.swift", "func endGPUSwitch(").contains("gpuPick.ended()"))
        #expect(try Self.body("LaptopPage.swift", "func takeLaptopNews(").contains("laptopTook(.gpu, taken)\n            gpuPick.ended()"))
        #expect(try Self.body("LaptopPage.swift", "func lookAtScreen(").contains("highRate: high) == rate { laptopTook(.screen, true) }"))
        #expect(try Self.body("LaptopPage.swift", "func takeLaptopNews(").contains("if kept.waits { gpuWaitingSince = GetTickCount64() }"))
    }

    /// T223: the list of parts that do nothing when pressed is one list, and those never lie over a button.
    @Test func whatIsOnlyReadIsOneList() throws {
        let window = try MeasuringCopyTests.source("MainWindow.swift")
        let read = try MeasuringCopyTests.window(window, from: "var isOnlyRead: Bool {", to: ": true"), list = try #require(read.range(of: "case ")).upperBound
        #expect(window.contains("case " + read[list...] + ": break"), "activateMain leaves other parts alone than isOnlyRead says")
        #expect(window.contains("WindowOrder.Part(id: part.target.id, place: $0.place, pressable: !part.target.isOnlyRead)"))
        #expect(try MeasuringCopyTests.source("Reachable.swift").contains("WindowOrder.passesOn(button, lParam, parts) { return LRESULT(HTTRANSPARENT) }"))
    }

    /// T223: "none offered" only over a whole answer of Windows Update, as the Health check's row.
    @Test func aPartlyReadDriverSearchIsNotNone() throws {
        #expect(try MeasuringCopyTests.source("UpdatesPage.swift").contains("found.isEmpty ? (partly ? (t(.healthNotRead), Ink.amber) : (t(.updNoneWindows), Graphite.dim)) : nil"))
        let search = try MeasuringCopyTests.source("../PulseWinProbes/DriverUpdates.swift")
        #expect(search.contains("partly = code == 3") && search.contains("partly: partly || count == nil || rows.contains { $0 == nil }"))
    }

    /// T223: "not saved" goes once the week has its file, a failure takes no file off the page, and a read begun before a save knows nothing of it.
    @Test func theReportsSaveLineFollowsTheFile() throws {
        let news = try Self.body("ReportPage.swift", "func takeReportNews(")
        #expect(news.contains("if l.savedSince && l.saves == reportSaves || !sameWeek { (reportSaveError, reportSaveFailedAt) = (nil, nil) }"), "an older read wiped a newer failure")
        #expect(news.contains("if let s = news.saved, s.week == weeklyReport.map({ WeeklyReport.weekID($0.to) }) ?? s.week {"))
        #expect(news.contains("if l.saves == reportSaves || !sameWeek { (reportSavedPath, reportEarlier) = (l.savedPath, l.earlier) }"))
        #expect(news.contains("if let path = s.path { (reportSavedPath, reportEarlier) = (path, nil) }"))
        #expect(try Self.body("ReportPage.swift", "func startReportRead(").contains("savedSince = await store.hasReport(week, savedSince: failed)"))
    }

    /// G6-9: up to 1,024 keyboard requests froze the window at the first Gradient.
    @Test func theLampsAreReadOffTheWindowsThread() throws {
        #expect(try Self.body("LaptopPage.swift", "func startLaptop(").contains("Thread { lamps.readLamps() }.start()"))
        // The kept Gradient at a start waited for the same requests (T223): the worker reads and never writes, what is chosen by then is written.
        let writer = try Self.body("LaptopPage.swift", "func writeLighting("), news = try Self.body("LaptopPage.swift", "func takeLaptopNews(")
        #expect(writer.contains("!lamps.isRead") && writer.contains("Thread {") && !writer.contains("AsusLaptop.setColour("))
        #expect(news.contains("let lighting = laptopChoices.lighting, lighting.effect == .gradient { lightNow(lighting, on: model) }"))
    }

    /// G6-8: a program Windows started without a process to wait for was told as done; then as never begun, which took a service's way back (T223).
    @Test func anElevatedStartWithoutAProcessIsNotDone() throws {
        let root = MainWindowTimerTests.sources.deletingLastPathComponent()
        let code = try String(contentsOf: root.appendingPathComponent("PulseWinProbes/Elevated.swift"), encoding: .utf8)
        #expect(code.contains("guard let process = info.hProcess else { return .unwatched }"))
        #expect(!WinBackground.isSurelyRefused(.outputUnread(tool: "sc.exe")), "what such a run did is unknown")
        #expect(!code.contains("return .exited(0)"))
    }

    /// G6-11: a driver path in a form not known left a relative one, which starts from the current folder.
    @Test func theColourToolIsOnlyStartedByAFullPath() {
        func path(_ image: String) -> String? { SplendidTool.toolPath(image: image, windows: #"C:\Windows"#) }
        #expect(path(#"\SystemRoot\System32\DriverStore\asus\atk.sys"#)?.hasPrefix(#"C:\Windows\System32\DriverStore\asus\"#) == true)
        #expect(path(#"System32\drivers\atk.sys"#)?.hasPrefix(#"C:\Windows\System32\drivers\"#) == true)
        #expect(path(#"\??\D:\asus\atk.sys"#)?.hasPrefix(#"D:\asus\"#) == true)
        for odd in ["atk.sys", #"drivers\atk.sys"#, #"%SystemRoot%\atk.sys"#, #"\Device\HarddiskVolume3\atk.sys"#, #"\\server\share\atk.sys"#, ""] {
            #expect(path(odd) == nil, "\(odd)")
        }
    }

    /// G6-7: schtasks exits 1 for a missing task and for a stopped Task Scheduler alike.
    @Test func windowsOwnListTellsAMissingTask() throws {
        let name = "SteinraProbe-" + UUID().uuidString
        let root = MainWindowTimerTests.sources.deletingLastPathComponent()
        let code = try String(contentsOf: root.appendingPathComponent("PulseWinProbes/StartupItems.swift"), encoding: .utf8)
        #expect(code.contains("switch BackgroundItems.taskXML(\"\\\\\" + name) {\n        case .failure(let why): return .failure(why)"), "a scheduler that does not run is no missing task")
        #expect(!StartupItems.taskIsListed(name) && !StartupItems.taskIsListed("\\" + name))
        #expect(TaskFixture.schtasks(["/Create", "/TN", name, "/TR", "cmd.exe /c exit", "/SC", "ONCE", "/ST", "23:59",
                                      "/SD", TaskFixture.yearAway(), "/F"]) == 0)
        defer { _ = TaskFixture.schtasks(["/Delete", "/TN", name, "/F"]) }
        #expect(StartupItems.taskIsListed(name) && StartupItems.taskIsListed("\\" + name))
    }
}
