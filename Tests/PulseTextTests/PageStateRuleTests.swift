import Foundation
import Testing

/// The sidebar rebuilds a page each time it switches to it. What a page's own work is doing now belongs in a store that outlives
/// the page (T39); Update apps, written later, kept it in the view (T196).
@Suite struct PageStateRuleTests {
    @Test func noPageKeepsItsRunningWorkInTheView() throws {
        let folder = LanguageListTests.repo.appendingPathComponent("Sources/Pulse")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        #expect(files.count > 30)
        for f in files {
            for line in try String(contentsOf: f, encoding: .utf8).split(separator: "\n") where line.contains("@State ") {
                let kept = line.contains(/var (busy|removing|scanning|checking|updating|banner|message)\b/)
                #expect(!kept, "\(f.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
    }

    /// The owner's rule (2026-11-12): nothing is quit without his yes. Overview's card quit the app its button named at once.
    @Test func overviewsQuitAsksFirst() throws {
        let card = try JobsRedrawTests.source("Sources/Pulse/WhySlowCard.swift")
        let run = try JobsRedrawTests.window(card, from: "private func run(_ action: SlowAction) {", to: "\n    }")
        #expect(run.contains("case .quit(let name, let appPath): confirmApp = ") && !run.contains("quitAndWait"))
        #expect(card.contains("if let a = confirmApp { quit(a) }"))
    }

    /// T196: the preview's own list of apps to quit stayed open behind a closed preview and came back hours later as it had been
    /// read then, every row ticked; and where macOS gave no process list its spinner turned for ever.
    @Test func thePreviewsListClosesWithItAndSaysWhenNothingWasRead() throws {
        let panel = try JobsRedrawTests.source("Sources/Pulse/MenuPanel.swift")
        let leaving = try JobsRedrawTests.window(panel, from: ".onDisappear {", to: "}")
        #expect(leaving.contains("monitor.viewerDisappeared()") && leaving.contains("closeOptimize()"))
        let close = try JobsRedrawTests.window(panel, from: "private func closeOptimize() {", to: "\n    }")
        for reset in ["optimizing = false", "result = nil", "listRead = nil"] { #expect(close.contains(reset), "\(reset)") }
        #expect(panel.contains("Button { closeOptimize() } label: { Image(systemName: \"xmark\")"))
        #expect(!panel.contains("openedAt"), "a read of its own is awaited, not compared by the clock, which can be set back")
        for (file, spinner) in [("MenuPanel", "listRead == nil"), ("GamerSection", "jobs.lastRead == nil"), ("JobsView", "store.lastRead == nil"), ("ChatCards", "store.lastRead == nil")] {
            let source = try JobsRedrawTests.source("Sources/Pulse/\(file).swift")
            #expect(source.contains(spinner) && source.contains("t(.refusalProcessesUnread)"), "\(file)")
        }
        let refresh = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/JobsView.swift"), from: "func refresh() async -> Bool {", to: "lastRead = Date()")
        #expect(refresh.contains("unread = true\n            return false"), "a list macOS did not give is said, not waited for")
    }

    /// T206: the rows of an old measurement stood beside today's free space and added up to more than the disk; and a category that
    /// could not be read once made his unticked rows new, and ticked, at the next scan.
    @Test func whatWasMeasuredOrReadTogetherStaysTogether() throws {
        let ssd = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/SSDView.swift"), from: "final class SSDStore {", to: "\n}")
        let refresh = try JobsRedrawTests.window(String(ssd), from: "func refresh() {", to: "\n    }")
        #expect(!refresh.contains("sections"), "today's volume never goes with an older walk")
        #expect(ssd.contains("(measuredVolume, measuredAt) = (v, Date())") && ssd.contains("sections = SSDRules.sections(volume: v, measure: m,"))
        let view = try JobsRedrawTests.source("Sources/Pulse/SSDView.swift")
        #expect(view.contains("bar(page.measuredVolume ?? v)") && view.contains("legend(page.measuredVolume ?? v)") && view.contains("page.measuredAt.map { Format.moment($0) }"))
        let disk = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/DiskView.swift"), from: "final class DiskStore {", to: "\n}")
        #expect(disk.contains("before: lastRead[c])\n                if !g.saysNothing { lastRead[c] = g }"))
        #expect(disk.contains("[(StringKey.diskResultPartly, out.partly), (.diskResultNotRemoved, out.failed)] where !stayed.isEmpty"), "what went in part is named with why the rest stayed")
    }

    /// T206: what the look at every page found: a row that said nothing of what waits, a button that could do nothing, an axis past today.
    @Test func theRowsSayWhatTheReadersFound() throws {
        let updates = try JobsRedrawTests.source("Sources/Pulse/UpdateAppsView.swift")
        #expect(updates.contains("if store.looked { Text(HealthWords.updates(store.system))"), "the row beside Health's own words")
        // Back from System Settings with the update installed, both pages went on naming it.
        let health = try JobsRedrawTests.source("Sources/Pulse/HealthView.swift"), back = ".onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in "
        #expect(updates.contains(back + "Task { await store.readWaiting() } }") && health.contains(back + "readWaiting() }"))
        #expect(health.contains("(try? LoginItems.read()).map(LoginItems.startingCount)"))
        let background = try JobsRedrawTests.source("Sources/Pulse/BackgroundView.swift"), login = try JobsRedrawTests.source("Sources/Pulse/LoginItemsView.swift")
        #expect(background.contains("&& !($0 == .enable && e.programGone)") && background.contains("if e.programGone { GoneNote() }"))
        #expect(login.contains("if item.isGone { GoneNote() }") && login.contains("if e.programGone { GoneNote() }") && login.contains("LoginItems.startingCount($0)"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/GroupHistoryCard.swift").contains("times: s.ticks(),"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/DashboardView.swift").contains("MemoryWords.byKind(sum: total, used: monitor.sample?.memory?.used)"))
        let uninstall = try JobsRedrawTests.source("Sources/Pulse/UninstallView.swift")
        #expect(uninstall.contains("let listed = Uninstaller.listed()"))
        #expect(uninstall.contains("if UninstallRules.canUninstall(id), !scanning || !found.isEmpty {\n                                    Text(tf(.unParts,"), "a scan that has read nothing yet counts nothing")
        #expect(try JobsRedrawTests.source("Sources/Pulse/SSDView.swift").contains("SSDProbe.measure(fullDiskAccess: access, granted: SSDProbe.grantedFolders())"))
    }

    /// T206: the fresh readers' second look at the removal pages: their rules are tested where they are, and used here.
    @Test func theRemovalPagesUseTheRulesForWhatChanged() throws {
        let add = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/DiskView.swift"), from: "func addFolders(", to: "\n    }")
        #expect(add.contains("OldFiles.outside(own, listed)") && add.contains("OwnFolderList.ownPlaces())\n            }.value") && add.contains("ticked.subtract("))
        let left = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/LeftoversView.swift"), from: "func scan(keepTicks: Bool = false) {", to: "\n    }")
        let ticks = try #require(left.range(of: "OrphanRules.ticks(ticked, before: found.map(\\.orphan)")), list = try #require(left.range(of: "found = f\n"))
        #expect(ticks.upperBound < list.lowerBound, "by the list before this one")
        let again = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/UninstallView.swift"), from: "private func scan(", to: "\n    }")
        let kept = try #require(again.range(of: "UninstallRules.ticks(ticked, before: found.map(\\.leftover)")), read = try #require(again.range(of: "found = f.found\n"))
        #expect(kept.upperBound < read.lowerBound, "by the list before this one")
        #expect(try JobsRedrawTests.source("Sources/Pulse/WorkControl.swift").contains("renderRuns.judged(r.state.pid, own: key, inside: inside)"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/UninstallView.swift").contains("tf(.diskProblemTouchedSinceScan, [\"path\": res.changed.joined("))
        #expect(try JobsRedrawTests.source("Sources/PulseProbes/Uninstaller.swift").contains("pieces: { Uninstaller.pieces(of: $0, home: $1).all }"), "asked on the Mac, not only in a test")
    }

    /// T242: the laptop's findings that were true of the Mac's pages too; their rules are tested where they are, and used here.
    @Test func thePagesUseTheRulesOfTheLaptopsFindings() throws {
        // What the other sections hold is read once for a press, Ollama's logs too: never on the window's thread.
        let add = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/DiskView.swift"), from: "func addFolders(", to: "\n    }")
        let away = try JobsRedrawTests.window(String(add), from: "await Task.detached(", to: "}.value")
        #expect(away.contains("let offered = OwnFolderList.offeredElsewhere()\n") && away.contains("return (paths.compactMap { OwnFolderList.add($0, offered: offered) }, "))
        #expect(add.contains("        scanning = .ownFolders\n        Task {") && add.contains("}.value\n            scanning = nil"), "no scan and no clean-up meanwhile")
        // The agent's `--own-folder` with `--scan`: the page was still busy with the first when the second was asked for, and stayed empty.
        let disk = try JobsRedrawTests.source("Sources/Pulse/DiskView.swift")
        #expect(add.contains("if let then { then() } else { scan([.ownFolders]") && disk.contains("then: args.contains(\"--scan\") ? whole : nil)\n                return\n"))
        #expect(disk.contains("(groups[c], readAt[c]) = (g, Date())") && disk.contains("DiskProbe.remove(items, readAt: readAt)"), "an old list is measured again")
        // A card quits the copy at its place.
        for page in ["BackgroundView", "LoginItemsView"] { #expect(try JobsRedrawTests.source("Sources/Pulse/\(page).swift").contains("await ProcessControl.quitAndWait(appPath: app.path)"), "\(page)") }
        // "Not saved" stood beside "Saved to" once Sunday's own report was there.
        let loads = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/ReportView.swift"), from: "private func load() {", to: "\n    }")
        #expect(loads.contains("savedSince: before.flatMap { $0.week == w ? $0.at : nil }) && (failed.last.map { $0.at == before?.at } ?? true)\n            if isSaved { failed.last = nil }\n            savedURL = isSaved ?"), "nor by an older file, when the save failed while it was looked at")
        // T246: a wait after the answer let a Save end in between, and both sentences stood there.
        #expect(try !#require(loads.components(separatedBy: "store.hasReport(").last).contains("await "))
        // Kept outside the page: after a look at another one "Saved to" stood alone over the older file.
        let report = try JobsRedrawTests.source("Sources/Pulse/ReportView.swift")
        #expect(report.contains("private var failed: FailedSave { .shared }") && report.contains("failed.last = (week, Date(), PlainError.text(error))") && report.contains("if let last = failed.last, last.week == week {"))
        let uninstall = try JobsRedrawTests.source("Sources/Pulse/UninstallView.swift")
        #expect(uninstall.contains("if let who = f.user?.note {") && uninstall.contains("let saidUsed = Uninstaller.used(picked)") && uninstall.contains("said: Uninstaller.used(found), says: Uninstaller.used(f.found))"))
        // What runs from a program is read right before it is replaced; not known, nothing is.
        let update = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/UpdateAppsView.swift"), from: "func update(_ p: UpdateChannels.Package) {", to: "switch outcome {")
        let read = try #require(update.range(of: "await WorkControl.shared.readAndObserve()\n            guard let rows = WorkControl.shared.recentRows(within: 10) else {")), asked = try #require(update.range(of: "if open || !use.isEmpty {"))
        #expect(update.contains("renders: WorkControl.shared.renders, rows: rows)"))
        let upgrade = try #require(update.range(of: "UpdatesProbe.upgrade(p, inUse: UpdatesProbe.formulaeInUse(rows))"))
        #expect(read.upperBound < asked.lowerBound && asked.upperBound < upgrade.lowerBound)
        #expect(try JobsRedrawTests.window(String(update), from: "recentRows(within: 10) else {", to: "return").contains("t(.refusalProcessesUnread)"))
    }

    /// T206: a second click on the picked app's row scanned it again and ticked what he had unticked; of two scans under way the
    /// older could answer last.
    @Test func aSecondClickOnThePickedAppChangesNothing() throws {
        let store = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/UninstallView.swift"), from: "final class UninstallStore {", to: "extension Leftover.Kind {")
        let pick = try JobsRedrawTests.window(String(store), from: "func pick(_ path: String) {", to: "\n    }")
        #expect(pick.contains("guard !removing, path != selectedApp || showingLeftovers else { return }"))
        let scan = try JobsRedrawTests.window(String(store), from: "private func scan(", to: "\n    }")
        #expect(scan.contains("newestScan += 1") && scan.contains("guard identity == id, mine == newestScan else { return }"))
    }

    /// T196: the store outlives the page, so the page's look at the old list can cross a check or an update: ending after it, the
    /// look put the old list back, an updated app with its Update button under "updated". And with no word from Homebrew about
    /// the app's place nothing had begun, yet the page said the update did not finish.
    @Test func aLookAtTheOldListNeverReplacesANewerAnswer() throws {
        let store = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/UpdateAppsView.swift"), from: "final class UpdateAppsStore {", to: "/// For the log:")
        #expect(store.contains("var checking = false { didSet { turn += 1 } }") && store.contains("var busy: UpdateChannels.Package? { didSet { turn += 1 } }"))
        let look = try JobsRedrawTests.window(String(store), from: "func readOffline() async {", to: "\n    }")
        let began = try #require(look.range(of: "let began = turn")), read = try #require(look.range(of: "UpdatesProbe."))
        #expect(began.upperBound < read.lowerBound && look.contains("if turn == began, !checking, busy == nil { list = read }"))
        let place = try JobsRedrawTests.window(String(store), from: "UpdatesProbe.place(cask: p.name)", to: "let open = NSWorkspace")
        let unread = try JobsRedrawTests.window(String(place), from: "else {", to: "return")
        #expect(unread.contains("t(.updCheckFailedUnknown)") && !unread.contains("updNoAnswer"))
        // T206: a package's app has no place to look at, brew ends it while it updates, and its password is asked in vain here.
        let package = try JobsRedrawTests.window(String(place), from: "if place.hasInstaller {", to: "return")
        #expect(package.contains("busy = nil") && package.contains(".updNeedsPassword") && package.contains("command: UpdateChannels.upgradeCommand(p)"))
        let done = try JobsRedrawTests.window(String(store), from: "case .updated:", to: "case .needsPassword:")
        #expect(done.contains("await readOffline()"), "what brew updated with it leaves the list too")
        let probe = try JobsRedrawTests.source("Sources/PulseProbes/UpdatesProbe.swift")
        #expect(probe.contains("UpdateChannels.withoutOwn(") && probe.contains("own: Bundle.main.bundleURL.path") && probe.contains(".outdated(list.filter { !$0.pinned }"))
    }

    /// T206: "Disabled" stood where "running" belongs, so a job switched off for the next start looked stopped; a job Steinra may not
    /// touch had a button that did nothing; and the administrator's password came without a word before it.
    @Test func aSwitchedOffJobThatStillRunsSaysSo() throws {
        let page = try JobsRedrawTests.source("Sources/Pulse/BackgroundView.swift")
        #expect(page.contains("if e.disabled == true, e.state.isRunning { StateChip(text: t(.commonRunning), color: Neon.cyan) }"))
        #expect(page.contains("all.contains { $0.state == .unknown } ? \"—\""), "a list that was not read is no count")
        #expect(page.contains("offByMacOS: e.offByMacOS)") && page.contains("if actions.isEmpty, !e.offByMacOS {"), "a job macOS ships switched off is not \"protected\"")
        #expect(page.contains("BackgroundPolicy.isSafeLabel(e.item.label) ? .bgProtectedHelp : .refusalUnsafeLabel"))
        let login = try JobsRedrawTests.source("Sources/Pulse/LoginItemsView.swift")
        #expect(login.contains("if e.state.isRunning { StateChip(text: t(.commonRunning), color: Neon.cyan) }"))
        #expect(login.contains("BackgroundPolicy.actions(for: e.item, disabled: e.disabled).contains(.disable)") && login.contains("BackgroundPolicy.needsAdmin($0, .disable)"))
    }

    /// T206: gamer mode's section reads the store Optimize's list was drawn from every 5 s: an app that grew past the line came ticked under
    /// the pointer, and one press quit it with the rest. And after a read that failed, gamer mode offered the last opening's list.
    @Test func thePreviewQuitsOnlyWhatItsOwnReadListed() throws {
        let panel = try JobsRedrawTests.source("Sources/Pulse/MenuPanel.swift")
        let list = try JobsRedrawTests.window(panel, from: "var optimizeList: some View {", to: "/// The menu bar label's warning")
        #expect(!list.contains("candidates") && list.contains("let chosen = suggested.filter { !unticked.contains($0.id) }") && list.contains("ForEach(suggested)"))
        let start = try JobsRedrawTests.window(panel, from: "private func startOptimize() {", to: "\n    }")
        #expect(start.contains("suggested = read ? FreeUpPlanner.plan(jobs.candidates).suggestions : []\n            listRead = read"))
        // T272: every other row stands ticked, and one press quits them; an agent may come back to a simulator.
        #expect(start.contains("unticked = Set(suggested.filter { $0.simulator != nil }.map(\\.id))"))
        let gamer = try JobsRedrawTests.window(panel, from: "private func toggleGamer() {", to: "\n    }")
        #expect(gamer.contains("offer = await jobs.refresh() ? GamerPick.offer(saved, entries: jobs.running, hosts: jobs.hosts) : []"))
    }

    /// T272: every reader of the programs is told which stand in a simulator; left out of one, it named their 160 one by one again, or a job's memory was told without it.
    @Test func everyReaderKnowsTheSimulators() throws {
        let sampler = try JobsRedrawTests.source("Sources/Pulse/Sampler.swift"), page = try JobsRedrawTests.source("Sources/Pulse/JobsView.swift")
        #expect(sampler.contains("simulators = Simulators.names(SimulatorProbe.open(rows))") && sampler.components(separatedBy: "simulators: simulators").count == 3)
        #expect(page.contains("JobsProbe.candidates(processes: rows, simulators: simulators, now: readAt)") && page.contains("hosts: hosts, simulators: simulators, squeezed: SwapProbe.squeezed("))
        #expect(page.contains("SimulatorProbe.open(rows, previous: before, interval: interval, now: readAt)"), "an app open in one is told idle by two reads")
        let work = try JobsRedrawTests.source("Sources/Pulse/WorkControl.swift")
        #expect(work.contains("let simulators = SimulatorProbe.open(rows, previous: previous, interval: interval, now: now)") && work.contains("simulators: simulators, ended"))
        // T281: a job of many short programs, and a render's wrapper, with what came and went between two reads.
        #expect(work.contains("let ended = EndedUse.since(before, at: then, now: rows)") && work.components(separatedBy: "ended: ended").count == 3 && work.contains("before = self.rows, then = lastRead?.date ?? now"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/GateKeeper.swift").contains("simulators: { SimulatorProbe.open(rows) }, arguments: ProcessProbe.arguments)"))
        // A simulator that stays open says so wherever several are closed at once, and gamer mode's offer knows an idle app from a busy one.
        #expect(page.contains("if let why = answer.refusal(of: c) { news.wrappedValue = [news.wrappedValue, why].compactMap { $0 }.joined(separator: \"\\n\") }"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/MenuPanel.swift").contains("if saved.ids.contains(where: OpenSimulator.isID), await jobs.refresh() { try? await Task.sleep(for: .seconds(1)) }"))
        #expect(sampler.contains("simulators[r.pid].map { Simulators.leakName(r.path, in: $0) } ?? Grouper.leakName(r.path, shown: name)"))
        #expect(try JobsRedrawTests.source("Sources/PulseGate/KeepUp.swift").contains("if closedBy == nil, !isOpenAgain() {"), "a Steinra that runs again has taken his pauses up")
        // Under heat the conductor goes by what a slowing reaches: by `Conductor.jobs`, which ConductorTests hold to it.
        let conduct = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/WorkControl.swift"), from: "func conduct(reading: GateReading", to: "\n    }\n")
        #expect(conduct.contains("Conductor.jobs(managed(), work: work, uses: renderUse,") && !conduct.contains("cpuPercent"))
    }

    /// T206: "no battery" stood on a MacBook whose battery macOS had not read; the slow card said "quit" of an app that was not open; a
    /// click on an old alert started Steinra and opened nothing; and after a crash macOS picked which copy of Steinra came back.
    @Test func whatIsNotKnownOrNotThereIsNotSaid() throws {
        #expect(try JobsRedrawTests.source("Sources/Pulse/MenuPanel.swift").contains("s?.hasNoBattery == true ? t(.batteryNone) : \"—\""))
        #expect(try JobsRedrawTests.source("Sources/Pulse/DashboardView.swift").contains("?? (none ? t(.batteryNone) : nil)"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/HealthView.swift").contains("case .battery: !facts.hasNoBattery"))
        let card = try JobsRedrawTests.source("Sources/Pulse/WhySlowCard.swift")
        #expect(card.contains("WhySlow.action(for: cause).flatMap { Self.mayAsk($0) ? $0 : nil }"))
        let opener = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/MainWindow.swift"), from: "enum MainWindowOpener {", to: "static func hideToMenuBar")
        #expect(opener.contains("didSet { if waiting { waiting = false; show(Navigation.shared.section) } }") && opener.contains("if let openWindow { openWindow(id: \"main\") } else { waiting = true }"))
        let gate = LanguageListTests.repo.appendingPathComponent("Sources/PulseGate")
        for f in try FileManager.default.contentsOfDirectory(at: gate, includingPropertiesForKeys: nil) where f.pathExtension == "swift" && f.lastPathComponent != "OwnApp.swift" {
            #expect(try !String(contentsOf: f, encoding: .utf8).contains("\"-b\""), "\(f.lastPathComponent) opens Steinra by its identifier")
        }
    }

    /// T206: History showed a sensor's last number as now, 50 minutes after it was last read; the report's 21st alert was left out without a
    /// word, and Sunday's file was offered on no page from Monday on.
    @Test func whatStandsOnHistoryAndTheReportIsWholeAndOfNow() throws {
        let history = try JobsRedrawTests.source("Sources/Pulse/HistoryView.swift")
        #expect(history.contains("let current = monitor.sample.flatMap { m.value(in: $0) }") && history.contains("Text(current.map { fmt($0, m) } ?? \"—\")") && !history.contains("fmt($0.last"))
        let report = try JobsRedrawTests.source("Sources/Pulse/ReportView.swift")
        #expect(report.contains("ForEach(showsAllAlerts ? recent[...] : recent.prefix(Self.alertsShown))") && report.contains("if !showsAllAlerts, recent.count > Self.alertsShown {"))
        let load = try JobsRedrawTests.window(report, from: "private func load() {", to: "\n    }")
        #expect(load.contains("last = await store.lastReport(before: w)") && load.contains("earlier = if !isSaved, let last, let lastURL { (last, lastURL) } else { nil }") && report.contains("activateFileViewerSelecting([earlier.url])"))
        let sunday = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/Monitor.swift"), from: "private func saveSundayReportIfDue(_ now: Date) {", to: "\n    }")
        #expect(sunday.contains("made: UserDefaults.standard.string(forKey: Self.reportMadeKey)") && sunday.contains("UserDefaults.standard.set(week, forKey: Self.reportMadeKey)"))
    }

    /// T206: the widget and "Get Mac status" named the gate's jobs alone, and said "none" before anything was read.
    @Test func theWidgetAndShortcutsReadMyJobsList() throws {
        let feed = try JobsRedrawTests.source("Sources/Pulse/WidgetFeed.swift")
        #expect(feed.contains("isOld = control.readOlder(than: Self.listAge * 2)") && feed.contains("listed: isOld ? [] : control.listed") && feed.contains("known: gate != nil && !isOld"), "an old list names nothing")
        let fresh = try JobsRedrawTests.window(feed, from: "private func keepListFresh() {", to: "\n    }")
        #expect(fresh.contains("WorkControl.shared.readOlder(than: Self.listAge)") && fresh.contains("WidgetCenter.shared.currentConfigurations()"), "no list is read for a widget that is not placed")
        let status = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/Intents.swift"), from: "struct GetStatusIntent: AppIntent {", to: "\n}")
        #expect(status.contains("IntentHub.monitor?.sample == nil || GateKeeper.shared.state == nil") && status.contains("if WorkControl.shared.readOlder(than: 10) { await WorkControl.shared.readAndObserve() }"))
    }

    /// T206: a press on Install now that came to nothing left the line as it had been.
    @Test func aFailedInstallIsToldToTheCard() throws {
        let updater = try JobsRedrawTests.source("Sources/Pulse/SelfUpdater.swift")
        let later = try JobsRedrawTests.window(updater, from: "private func later(diskFull: Bool = false) {", to: "\n    }")
        #expect(later.contains("notInstalled = true\n        self.diskFull = diskFull") && updater.contains("return later(diskFull: trouble == .diskFull)"))
        #expect(try JobsRedrawTests.window(updater, from: "private func run(", to: "\n    }").contains("doing = first\n        notInstalled = false"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/UpdatesCard.swift").contains("notInstalled: updater.notInstalled, diskFull: updater.diskFull"))
        // T224: a close that came to nothing leaves ⌘Q as it was, and one that came after the helper's minute has Steinra opened again.
        #expect(updater.contains("DockDelegate.staysOpen()\n        record.installing = nil"))
        // T235: the helper that was ended had not cleared the copy beside the app when the Mac had slept meanwhile.
        #expect(updater.contains("        UpdateInstall.clear(beside: app)\n        DockDelegate.staysOpen()"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/PulseApp.swift").contains("static func staysOpen() { (quitForReal, closedByScript) = (false, false) }"))
        #expect(try JobsRedrawTests.source("Sources/PulseGate/UpdateSwap.swift").contains("closedLate: { KeepUp.waitForExit(pid, seconds: 600) && files.state()?.closedBy == .backSoon && running().isEmpty }"))
        let choice = try JobsRedrawTests.source("Sources/Pulse/LanguageChoice.swift")
        #expect(choice.contains("persistentDomain(forName: ThisApp.bundleID)?[\"AppleLanguages\"]") && choice.contains("Language.choice = Language.startingPick(kept: stored, list: own)") && choice.contains("if picked?.rawValue != UserDefaults.standard.string(forKey: Self.storageKey) { Self.keep(picked) }"))
    }

    /// T230: a helper that waited for his answer to a question of macOS's, or that never ran, left him without a Steinra: it had closed first.
    @Test func steinraClosesForAnUpdateOnlyOnceItsHelperStandsReady() throws {
        let install = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/SelfUpdater.swift"), from: "private func install(", to: "\n    }")
        let steps = ["UpdateInstall.prepare(", "HelperProcess.startReady(words)", "moment.allows(pressed: pressed)", "record.closes(for:", "guard save() else {", "DockDelegate.closeForUpdate()"]
        let places = try steps.map { try #require(install.range(of: $0), "\($0) is gone").lowerBound }
        #expect(places == places.sorted())
        #expect(install.components(separatedBy: "HelperProcess.end(helper)").count == 4, "ended where the install stops after all, and where Steinra stayed open (T233)")
        let ended = try #require(install.range(of: "HelperProcess.end(helper)", options: .backwards)), goesOn = try #require(install.range(of: "DockDelegate.staysOpen()"))
        #expect(ended.upperBound < goesOn.lowerBound && !install[ended.upperBound..<goesOn.lowerBound].contains("return"))
        // T233: a version that waits is installed only where Steinra may replace itself, and his own Quit in that moment stays one.
        let updater = try JobsRedrawTests.source("Sources/Pulse/SelfUpdater.swift")
        #expect(updater.contains("let ready = record.ready, place == .replaceable, !onTrial") && updater.contains("if self.record.ready == nil, await !self.look("))
        // T235, T239, T240: the folder is asked about anew at his press and at every look, and only a plain no throws the download away: an answer that was wrong for a moment at the start had done so.
        #expect(updater.contains("if let ready = await self.toInstall() { await self.install(ready, pressed: true) }") && updater.components(separatedBy: "self.install(").count == 3)
        let asks = try JobsRedrawTests.window(updater, from: "private func toInstall() async -> UpdateRecord.Ready? {", to: "\n    }")
        #expect(asks.contains("let now = await readPlace()\n        guard now == .notReplaceable else { return now == .replaceable ? record.ready : nil }\n        _ = record.toInstall(replaceable: false)"))
        let reads = try JobsRedrawTests.window(updater, from: "private func readPlace() async -> UpdateInstall.Place {", to: "\n    }")
        #expect(reads.contains("Task.detached(priority: .utility) { UpdateInstall.place(of: app) }.value\n        place = now\n        return now") && updater.components(separatedBy: "UpdateInstall.place(of:").count == 2)
        let look = try JobsRedrawTests.window(updater, from: "private func look(pressed: Bool", to: "\n    }")
        let read = try #require(look.range(of: "let now = await readPlace()")).upperBound, says = try #require(look.range(of: "record.looked(")).lowerBound
        #expect(read < says && look[read..<says].contains("guard !Task.isCancelled else { return false }") && !look[read..<says].contains("await"), "nothing slow between the answer and its use")
        #expect(look[says...].contains("replaceable: now == .replaceable)") && !look.contains("place =="))
        #expect(updater.components(separatedBy: "toInstall()").count == 3, "nowhere else")
        #expect(try JobsRedrawTests.source("Sources/Pulse/PulseApp.swift").contains("closedByScript = true\n        closedBy = .backSoon\n        terminate()"))
        let helper = try JobsRedrawTests.source("Sources/PulseGate/UpdateSwap.swift")
        #expect(helper.contains("guard KeepUp.waitForExit(pid, seconds: 60), files.state()?.closedBy != .owner else { return false }"))
        let ready = try #require(helper.range(of: "guard UpdateInstall.readsBoth(app) else { return 1 }\n        HelperProcess.sayReady()")).lowerBound
        #expect(ready < (try #require(helper.range(of: "UpdateInstall.swap(app")).lowerBound))
    }

    /// T206: a power cut and a Force Quit counted as Steinra's own crash, and an install could begin while the copy before this one still
    /// stood by.
    @Test func onlyACrashHurriesAnUpdateAndNoneBeginsOnTrial() throws {
        let updater = try JobsRedrawTests.source("Sources/Pulse/SelfUpdater.swift")
        let start = try JobsRedrawTests.window(updater, from: "func start(arguments: [String]) {", to: "private func noteCrash")
        #expect(start.contains("if let last, last.closedBy == nil { Task { await noteCrash(after: last.time) } }") && !start.contains("afterCrash = "))
        let note = try JobsRedrawTests.window(updater, from: "private func noteCrash", to: "\n    }")
        #expect(note.contains("UpdateRecord.followsCrash(") && note.contains("$0.part == .app") && note.contains("[0, CrashRestart.reportWait]"))
        // The trial is remembered from the start: a look writes its own news over the record's (T206).
        #expect(updater.contains("private var onTrial: Bool { isNew && !cleared }") && start.contains("if case .updated(_, let to) = record.news { isNew = to == version }"))
        let install = try JobsRedrawTests.window(updater, from: "private func install(", to: "let trouble =")
        #expect(install.contains("record.news = .out(ready.version)"), "a file that changed here is said to be out, and offered")
        #expect(updater.contains("else if let ready = record.ready, place == .replaceable, !onTrial, let idleSince") && updater.contains("var mayInstall: Bool { doing == nil && !moment.busy && !onTrial }"))
    }

    /// T199 (the laptop's 0309062a, bcce94ff): a read of the report begun before a tick put the tick back, two quick ticks were saved as
    /// whole sets in either order, and Sunday's report that could not be saved was built again at every look all evening.
    @Test func theReportKeepsATickAndSundaysFailedSaveWaits() throws {
        let view = try JobsRedrawTests.source("Sources/Pulse/ReportView.swift")
        let load = try JobsRedrawTests.window(view, from: "private func load() {", to: "savedURL =")
        #expect(load.contains("let began = tickEdits") && load.contains("if tickEdits == began || report.map({ WeeklyReport.weekID($0.to) }) != w { ticked = kept }"))
        let tick = try JobsRedrawTests.window(view, from: "private func setTick(_ id: String, _ on: Bool) {", to: "\n    }")
        #expect(tick.contains("tickEdits += 1") && tick.contains("tickSave = Task { await before?.value; await store.setTick(id, on, week: week) }"))
        let sunday = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/Monitor.swift"), from: "private func saveSundayReportIfDue(_ now: Date) {", to: "\n    }")
        #expect(sunday.contains("WeeklyReport.mayTryAgain(failedAt: reportFailedAt, now: now)") && sunday.contains("reportFailedAt = now") && sunday.contains("reportFailedAt = nil"))
    }

    /// T196: gamer mode's lists are read again every 5 s, also under its open question: its button quit the apps ticked by then,
    /// not the ones the question had named.
    @Test func gamerModeQuitsWhatItsQuestionNamed() throws {
        let section = try JobsRedrawTests.source("Sources/Pulse/GamerSection.swift")
        #expect(section.contains("Button { asking = chosen } label: {"))
        let dialog = try JobsRedrawTests.window(section, from: ".confirmationDialog(tf(.gamerQuitTicked", to: "/// The usable height")
        #expect(dialog.contains("let asked = asking ?? []") && dialog.contains("Task { await quit(asked); quitting = false }") && !dialog.contains("chosen"))
    }

    /// T282: a job begins while a question stands, or a list he ticked on: his yes quit the app with it, and Optimize's one press did minutes after its list was read. Every Quit of
    /// these pages goes through the store, which reads the jobs first.
    @Test func aYesIsHeldAgainstTheJobsOfNow() throws {
        let folder = LanguageListTests.repo.appendingPathComponent("Sources/Pulse")
        let callers = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter {
            try $0.pathExtension == "swift" && String(contentsOf: $0, encoding: .utf8).contains("JobsProbe.quit(")
        }
        #expect(callers.map(\.lastPathComponent) == ["JobsView.swift"])
        let store = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/JobsView.swift"), from: "final class JobsStore {", to: "/// A list of apps Pulse suggests closing")
        let one = try JobsRedrawTests.window(String(store), from: "func quit(_ c: Candidate,", to: "return\n        }"), held = try JobsRedrawTests.window(String(store), from: "private func isStillFree(", to: "\n    }")
        #expect(one.contains("Task {\n                guard await isStillFree(c, told: note) else { message = c.jobBegan; return }\n                JobsProbe.quit(c)"))
        #expect(held.contains("case .mayRunAJob: return true") && held.contains("default: return await !control.appsWithJobs().contains(c.appPath)"))
        // A build tool's daemon has its Quit for being idle: a build that has begun since uses it.
        #expect(held.contains("case .buildHelper: return await Task.detached(priority: .userInitiated) { !JobsProbe.isWorking(c) }.value"))
        let several = try JobsRedrawTests.window(String(store), from: "func quit(_ all: [Candidate], news:", to: "\n    }")
        #expect(several.contains("let held = await control.appsWithJobs()\n        let asked = all.filter { !held.contains($0.appPath) }") && several.contains("for c in asked {\n            JobsProbe.quit(c)"))
        #expect(several.contains("Candidate.quitNews(asked, stay: all.filter { held.contains($0.appPath) })"))
        let now = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/WorkControl.swift"), from: "func appsWithJobs() async -> Set<String> {", to: "\n    }")
        #expect(now.contains("await readKnowingUse()\n        return RunningList.hosts(work, rows: rows, renderRuns: renders.map(\\.state.pid))"))
        let read = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/WorkControl.swift"), from: "private func readKnowingUse() async {", to: "\n    }")
        #expect(read.components(separatedBy: "await readAndObserve()").count == 3 && read.contains("guard !cpuKnown else { return }"), "a Blender he opened renders by its CPU alone")
        // The slow card names an app that holds no work; the full list says of each row whether one may run in it.
        let slow = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/WhySlowCard.swift"), from: "private func quit(_ a: AppToQuit) {", to: "ProcessControl.quitAndWait(")
        #expect(slow.contains("guard !(await WorkControl.shared.appsWithJobs().contains(a.path)) else {"))
        #expect(try JobsRedrawTests.source("Sources/Pulse/JobsView.swift").contains("store.quit(c, note: pendingNote)"))
    }

    /// T285: Open at login and Background items quit at one press, with a job in the app too.
    @Test func aPageThatQuitsAtOnePressLooksForAJobFirst() throws {
        for (file, quits) in [("BackgroundView", "quits"), ("LoginItemsView", "page.quits")] {
            let quit = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/\(file).swift"), from: "func quit(_ app: RunningApp) {", to: "ProcessControl.quitAndWait(appPath: app.path)")
            #expect(quit.contains("let hosts = await WorkControl.shared.appsWithJobs()\n            if let why = \(quits).held(app, hosts: hosts) { ") && quit.contains("; return }\n"), "\(file)")
        }
        // Whoever else comes to quit an app stands here first.
        let folder = LanguageListTests.repo.appendingPathComponent("Sources/Pulse")
        let callers = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter {
            try $0.pathExtension == "swift" && String(contentsOf: $0, encoding: .utf8).contains("ProcessControl.quitAndWait(")
        }
        #expect(Set(callers.map(\.lastPathComponent)) == ["BackgroundView.swift", "LoginItemsView.swift", "WhySlowCard.swift"])
    }

    /// T282: the preview closes at each click beside it, on the "Save?" of an app it has just asked to quit too. Opened again it had the saved ticks in place of his.
    @Test func hisTicksInGamerModeOutliveOneOpeningOfThePreview() throws {
        let section = try JobsRedrawTests.source("Sources/Pulse/GamerSection.swift"), panel = try JobsRedrawTests.source("Sources/Pulse/MenuPanel.swift")
        #expect(section.contains("@Binding var choice: GamerPick.Choice") && !section.contains(".onAppear") && section.contains("try Self.saved.save(choice.saved)"))
        #expect(section.contains("GamerPick.lists(jobs.running, hosts: jobs.hosts, named: choice.named)") && section.contains("Button { choice.toggle(e.id) } label: {"))
        #expect(panel.contains("GamerSection(jobs: jobs, choice: $gamerChoice, quit: quitForGame)"))
        #expect(panel.components(separatedBy: "gamerChoice = GamerPick.Choice(").count == 3, "its first value, and the press that turns gamer mode on")
        let on = try JobsRedrawTests.window(panel, from: "private func toggleGamer() {", to: "\n    }")
        #expect(on.contains("guard gate.gamerMode else { return }\n        let saved = GamerSection.saved.current()\n        gamerChoice = GamerPick.Choice(saved)"))
        // The saved choice's question and Quit ticked's end alike.
        let quit = try JobsRedrawTests.window(panel, from: "private func quitForGame(_ asked: [RunningEntry]) async {", to: "\n    }")
        #expect(quit.contains("let went = await jobs.quit(asked.compactMap(\\.quit), news: $jobs.message)\n        gamerChoice.quit(asked.filter { e in went.contains { $0 == e.quit } }.map(\\.id))"))
        let offer = try JobsRedrawTests.window(panel, from: "private func actOnOffer() {", to: "\n    }")
        #expect(offer.contains("let asked = offer, pause = offerPause") && offer.contains("if !asked.isEmpty { await quitForGame(asked) }\n            if pause { _ = await WorkControl.shared.pauseAll() }"))
    }

    /// T196: macOS refused, the owner allowed Steinra in System Settings and came back: the row went on saying it was refused.
    @Test func openAtLoginForgetsARefusalTheOwnerSettled() throws {
        let row = try JobsRedrawTests.window(JobsRedrawTests.source("Sources/Pulse/SettingsView.swift"), from: "private struct OpenAtLoginRow", to: "private var noteText")
        let back = try JobsRedrawTests.window(String(row), from: "NSApplication.didBecomeActiveNotification)) { _ in", to: "\n        }")
        #expect(back.contains("if now != state { refused = false }"))
    }

    /// T196: a time kept from before the clock was set back is later than now. Compared as "so long ago" it froze what waited on
    /// it until the clock was back where it had been; `Date.isWithin` reads it as an age nobody knows.
    @Test func noPageMeasuresAWaitByAClockThatCanBeSetBack() throws {
        let folder = LanguageListTests.repo.appendingPathComponent("Sources/Pulse")
        for f in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where f.pathExtension == "swift" {
            for line in try String(contentsOf: f, encoding: .utf8).split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                #expect(!line.contains(/timeIntervalSince\([^()]*(\([^()]*\))?[^()]*\)\s*[<>]/), "\(f.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
    }
}
