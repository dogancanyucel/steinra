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
        #expect(MeasuringCopyTests.before("startSelfUpdate()", "refreshLabel()", in: main[...]), "the gate's first state hides the last Steinra's crash")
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
        #expect(jobs.components(separatedBy: "reading: orderRoom(").count == 4 && !jobs.contains("reading: laptopRoom("), "a press or a read judges the GPU by the bare reading")
        #expect(read.contains("!asked.at.isWithin(jobAskedFor, of: now)"))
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

    /// T223, D3: the page's own read took the made-up jobs' place, and "0 cuts" said nothing of the order's card.
    @Test func theFitCheckMeasuresItsMadeUpJobs() throws {
        let fit = Substring(try MeasuringCopyTests.source("FitCheck.swift"))
        let jobs = try MeasuringCopyTests.window(String(fit), from: "let gateBefore = gateState", to: "showPage(.report)")
        #expect(MeasuringCopyTests.before("showPage(.jobs)", "jobControl = fitOrderSample(now: now)", in: jobs) && MeasuringCopyTests.before("showPage(.jobs)", "gateAskers = Dictionary(", in: jobs))
        #expect(MeasuringCopyTests.before("measureShownPage(", "if jobControl.order.entries.count != 2 || gateAskers.count != 20 { lines.append(", in: jobs))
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
        #expect(try MeasuringCopyTests.source("UpdatesPage.swift").contains("found.isEmpty ? (partly ? (t(.healthNotRead), Ink.amber) : (t(.updNoneWindows), Ink.dim)) : nil"))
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
