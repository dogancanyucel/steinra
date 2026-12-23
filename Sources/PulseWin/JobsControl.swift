// What My jobs on Windows acts on (T51; owner 2026-11-28: all four parts of the Mac's My jobs, in order - this file holds
// parts 2 and 3; the gate, part 4, is GateKeeper.swift): the rows' processes, the owner's Pause / Resume / Stop…, the run order and the conductor (`WinJobs`,
// the Mac's `WorkControl`). Lives as long as Steinra: the order and the conductor go on with the window closed, on the
// strip's 2 s timer, and everything Steinra paused or slowed is undone when it quits, or at its next start after a crash.
import Foundation
import PulseCore
import PulseStore
import PulseText
import PulseWinProbes
import WinSDK

/// nil until the first read: unknown, never "nothing is running".
nonisolated(unsafe) var jobItems: [WorkItem]?
nonisolated(unsafe) var jobProcesses: [WinProcess] = []
/// What a row's CPU % is measured against: never a read milliseconds old (T165).
nonisolated(unsafe) var jobCPUBase = CPUBaseline()
nonisolated(unsafe) var jobReadAt: Date?
/// The answer to the last button, or the order's own news (`sayJobs`). It leaves by itself (T229, the Mac's T225): "Asked x to stop" stood there for hours.
nonisolated(unsafe) var jobNews: PageNews?

/// - stops: the job the sentence says was asked to stop: it goes with that job. nil text: nothing to say, and the sentence before goes.
func sayJobs(_ text: String?, stops: JobKey? = nil) { jobNews = text.map { PageNews($0, stops: stops) } }

/// The sentence the page shows now: asked as it is drawn too, for the laptop may have slept over the timer's last tick.
var shownJobNews: String? { jobNews.flatMap { isOldNews($0) ? nil : $0.text } }

private func isOldNews(_ news: PageNews) -> Bool { news.isOver(isStopping: { jobAsked?.key == $0 }) }

/// On the strip's timer and after each read; the page is drawn again as its sentence leaves, whoever read.
func dropOldNews() {
    guard let news = jobNews, isOldNews(news) else { return }
    jobNews = nil
    if currentPage == .jobs, let mainWindow, IsWindowVisible(mainWindow) { InvalidateRect(mainWindow, nil, false) }
}
nonisolated(unsafe) var jobControl = WinJobs(ownPID: Int32(bitPattern: GetCurrentProcessId()), hands: windowsHands)

/// A job with a window that was asked to close; Force Quit… is offered on its row once `jobForceAfter` has passed.
struct AskedStop {
    var key: JobKey
    var name: String
    var tree: [WinProcess]
    var at: Date
}
nonisolated(unsafe) var jobAsked: AskedStop?
/// The Mac's wait before Force Quit is offered (`jobStopAsked` names it).
let jobForceAfter: TimeInterval = 10
/// One that outlived its Stop this long goes on (its own question answered with Cancel): its row gets its Stop back, the reads every 2 s
/// end, and it no longer holds back an update of Steinra (T205).
let jobAskedFor: TimeInterval = 600

/// The owner's switch (the Mac's Settings › "Ease off jobs when memory is red or the SoC is hot"), on unless he turned it
/// off; drawn on Settings and at the foot of My jobs, where it acts.
let conductorKey = "conductor"  // not words: a settings file's name, the Mac's UserDefaults key
var conductorOn: Bool { Settings.read(conductorKey) != "off" }

/// `--force-memory-short` reads memory as short for the conductor only, and `--jobs-only <program.exe>` keeps the
/// order's arrivals and the conductor to that program's jobs: a check of the conductor on throwaway jobs, never a
/// setting (forcing real red would slow the owner's and other sessions' work).
let forceMemoryShort = arguments.contains("--force-memory-short")
func jobsPressure() -> PressureLevel { forceMemoryShort ? .critical : WinWarnings.pressure(readings) }
func limitJobsForCheck() {
    guard let program = argument("--jobs-only")?.lowercased() else { return }
    jobControl.only = { key in
        jobProcesses.contains { $0.pid == key.pid && $0.path.lowercased().hasSuffix("\\" + program) }
    }
}

func toggleConductor() {
    Settings.write(conductorKey, conductorOn ? "off" : "on")
    jobControl.conduct(pressure: jobsPressure(), heat: readings.celsius, on: conductorOn, gameMode: gameModeOn, now: Date())
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

// MARK: - Reading

/// The last read could not tell whether a running Blender or Unreal renders (`WinWork.mayRender`).
nonisolated(unsafe) var jobMayRender = false
/// Who used the processor most at the last read, read only while the laptop is hot (T217).
nonisolated(unsafe) var jobHeatMakers: [HeatMaker] = []
/// The projects the owner may put first, as of the last read (T218).
nonisolated(unsafe) var jobProjects: [String] = []
/// Whose a folder's work is, by the chats at work now, as of the last read (T222).
nonisolated(unsafe) var jobAgents = AgentNames()
/// Whose each waiting job is, by its request's id (`nameGateAskers`). Never put in the gate's state: `steinra status` shows that to every agent.
nonisolated(unsafe) var gateAskers: [String: String] = [:]

/// Whose the waiting jobs are by who stands above their `steinra run`, as of the last read (`JobOwners`).
nonisolated(unsafe) var jobOwners = JobOwners()
/// The words each `steinra run`'s row would have said at the last read: its job's row takes them over (T223, G3-6).
nonisolated(unsafe) var jobAskerRows: [JobKey: String] = [:]

/// Whether each chat works now, by its process, as of the last read (T229): a job of its own at work, else what Claude Code writes down of it.
nonisolated(unsafe) var jobStates: [Int32: SessionActivity.State] = [:]

/// By who stands above its `steinra run`, as its row will say once it starts; else by the folder it was asked from: one he asked for in a
/// terminal, in an agent's folder, carried that agent's name while it waited (T223).
func nameGateAskers() {
    gateAskers = (gateState?.waiting ?? []).reduce(into: [:]) { names, job in
        names[job.id] = job.client.flatMap { jobOwners[$0] } ?? jobAgents.name(of: job.folder)
    }
}

/// His Desktop, Documents and Downloads, asked of Windows once.
let personalFolders = WorkProbe.personalFolders()

func readJobs() {
    let now = Date()
    // No process list from Windows (T108): the rows and the order stay as last read; an empty list would end every job.
    guard let processes = WorkProbe.read() else { return }
    let members = gateMembers, askers = gateAsked
    let asked = (gateState?.running.compactMap(\.folder) ?? []) + (gateState?.waiting.compactMap(\.folder) ?? [])
    let base = jobCPUBase.base(for: processes, now: now)
    jobMayRender = WinWork.mayRender(processes, previous: base?.previous ?? [:], interval: base?.interval ?? 0)
    jobHeatMakers = Heat.isHot(readings.celsius)
        ? WinWork.heatMakers(processes, previous: base?.previous ?? [:], interval: base?.interval ?? 0, now: now, folder: WorkProbe.folder) : []
    var windows: Set<Int32>?, owners: [JobOwners.Found] = [], rows: [JobKey: String] = [:]
    let items = WinWork.find(processes, previous: base?.previous ?? [:], interval: base?.interval ?? 0,
                             now: now, ownPID: Int32(bitPattern: GetCurrentProcessId()), cwd: WorkProbe.folder,
                             arguments: WorkProbe.arguments, readsPipe: WorkProbe.readsPipe, isCygwin: WorkProbe.isCygwin,
                             hasWindow: { pid in
                                 let owners = windows ?? WorkProbe.windowOwners()
                                 windows = owners
                                 return owners.contains(pid)
                             },
                             gateNames: gateNames,
                             gateMembers: members, chatName: { WinChatNames.shared.name($0) }, chatIDs: { WinChatNames.shared.ids($0) },
                             startedBy: WorkProbe.startedBy, personal: personalFolders, asked: asked, last: jobItems ?? [], askers: jobAskerRows,
                             askerOwners: Dictionary(uniqueKeysWithValues: jobAskerRows.keys.compactMap { k in jobOwners.found(k.pid)?.owner.map { (k, $0) } }), nameless: Set(askers.map(\.client)), owner: { owners.append($0); rows[$0.key] = $1 })
    jobOwners.take(owners)
    jobAskerRows = rows
    jobControl.gateMembers = members
    jobControl.gateAsked = askers
    jobControl.personal = personalFolders
    jobControl.gamerMode = gameModeOn
    jobCPUBase.add(processes, at: now)
    jobProcesses = processes
    jobItems = items
    jobReadAt = now
    let sessions = items.filter { $0.kind == .claudeSession }.compactMap { item in item.folder.map { AgentNames.Session(folder: $0, name: item.detail, pid: item.pid) } }
    jobStates = WinWork.states(items) { WinChatNames.shared.state($0) }
    jobProjects = FirstProject.choices(sessions.map(\.folder) + asked, personal: personalFolders)
    jobAgents = AgentNames(sessions: sessions, folders: asked, personal: personalFolders)
    nameGateAskers()
    let joined = jobControl.observe(processes: processes, work: items, readAt: now, reading: orderRoom(items))
    jobControl.conduct(pressure: jobsPressure(), heat: readings.celsius, on: conductorOn, gameMode: gameModeOn, now: now)
    if joined > 0 { sayJobs(tf(.orderJoined, ["count": numberText(joined)])) }
    // A stop that was asked and came true: its row is gone, and so are the offer and the sentence.
    if let asked = jobAsked, !asked.at.isWithin(jobAskedFor, of: now) || !asked.tree.contains(where: WorkProbe.isRunning) { jobAsked = nil }
    dropOldNews()
}

/// The run order's reading, judged as the gate judges a waiting job: a gate job of its own on the GPU counts as a render, or the order
/// started one beside it that the gate would have held (T205).
func orderRoom(_ items: [WorkItem]) -> GateReading? { laptopRoom(items).map { gateState?.beside($0) ?? $0 } }

/// The laptop's room by the Mac's gate rule (`Gate.room`): available memory (free + standby, what Windows can hand out
/// without paging), the memory rule's level, the GPU over the last three 2 s readings, and whether a render runs.
func laptopRoom(_ items: [WorkItem]) -> GateReading? {
    guard readings.total > 0 else { return nil }  // unread: nothing past #1 runs
    let recent = history.gpu.suffix(3)
    let gpu = readings.gpu == nil || recent.isEmpty ? nil : recent.reduce(0, +) / Double(recent.count)
    // T105: the CPU over the same three readings; T107: the hottest real sensor now, the board's zone or a GPU's own -
    // the idle start's cool line and, T116, `Heat`'s lines (the Mac's SoC die rule) alike.
    let recentCPU = history.cpu.suffix(3)
    let cpu = readings.cpu == nil || recentCPU.isEmpty ? nil : recentCPU.reduce(0, +) / Double(recentCPU.count)
    return .windows(availableRAM: readings.free, pressure: WinWarnings.pressure(readings), gpuBusy: gpu,
                    totalRAM: readings.total,
                    renderRunning: jobMayRender || items.contains { $0.kind == .render && !jobControl.isPaused($0.key) },
                    cpuBusy: cpu, celsius: readings.celsius,
                    // T115 (the Mac's T101): while game mode is on no gate or run-order job starts.
                    gamerMode: gameModeOn, commitFree: readings.commitFree)
}

/// The strip's 2 s timer: while the jobs need a reading (an order, the conductor, a pause: `WinJobs.needsReading`),
/// memory is short or the laptop is at `Heat.hotAt` (T116), or a stop waits for Force Quit…,
/// the processes are read with the window closed too (one read takes ~5 ms, PLAN.md "T51 My jobs on Windows");
/// otherwise nothing is read.
func tickJobs() {
    dropOldNews()
    let pressing = conductorOn && (jobsPressure() == .critical || Heat.isHot(readings.celsius))
    guard jobControl.needsReading(at: Date()) || jobAsked != nil || pressing
    else { return }
    readJobs()
    if currentPage == .jobs, let mainWindow, IsWindowVisible(mainWindow) { InvalidateRect(mainWindow, nil, false) }
}

/// The job's process and everything under it, as read, except what another row owns (its own buttons act on it).
/// By its key, whose start time a reused pid never matches: empty once the job is gone.
func jobTree(_ key: JobKey) -> [WinProcess] {
    let byPID = Dictionary(jobProcesses.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
    return jobControl.members(of: key).compactMap { byPID[$0.pid] }
}

// MARK: - The owner's buttons

func repaintJobs() {
    readJobs()
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func pauseDrawnJob(_ index: Int) {
    guard index < drawnJobs.count else { return }
    let item = drawnJobs[index]
    if jobControl.isPaused(item.key) {
        jobControl.resume(item.key)
        sayJobs(tf(.jobResumedNote, ["job": item.name]))
    } else {
        // Reached nothing (the job ended, Windows refused): said so, never "Paused" over a job that runs on (T167).
        sayJobs(pauseJob(item.key) ? tf(.jobPausedNote, ["job": item.name]) : notReached(item.name))
    }
    repaintJobs()
}

/// The owner's Pause, on the job's tree as it is now: the last read can be 2-5 s old, and a child started since ran on
/// while the row said Paused (T192 W5). Every Pause button comes here.
func pauseJob(_ key: JobKey) -> Bool {
    readJobs()
    return jobControl.pause(key, now: Date())
}

func stopDrawnJob(_ index: Int) {
    guard index < drawnJobs.count else { return }
    stopJob(drawnJobs[index])
}

/// Stop...: a job with a window is asked to close (Force Quit... offered later on its row); one without is ended
/// after a second confirmation. `parent`: the window the confirmations sit on (My jobs, or the preview's game frame).
func stopJob(_ item: WorkItem, parent: HWND? = mainWindow) {
    let before = jobTree(item.key)
    if WorkProbe.windowed(before.map(\.pid)) {
        guard confirm(title: tf(.stopTitle, ["job": item.name]), body: t(.jobsQuitBody), action: t(.stopButton),
                      parent: parent) else { return }
        let tree = stopTree(item.key, before: before)
        // Awake and out of the order first: a suspended window cannot answer the close.
        jobControl.letGo(item.key)
        // No window asked (the job ended while the question was open): no Force Quit offer to wait for (T167).
        guard WorkProbe.askToClose(tree) > 0 else {
            sayJobs(notReached(item.name))
            repaintJobs()
            return
        }
        gateBook.endedByHim(tree.map(\.pid))
        jobAsked = AskedStop(key: item.key, name: item.name, tree: tree, at: Date())
        sayJobs(tf(.jobStopAsked, ["job": item.name, "time": Format.duration(jobForceAfter)]), stops: item.key)
    } else {
        guard confirm(title: tf(.stopTitle, ["job": item.name]), body: tf(.jobStopNoWindowWindows, ["job": item.name]),
                      action: t(.stopButton), parent: parent),
              confirm(title: tf(.forceQuitTitle, ["job": item.name]), body: "", action: t(.forceQuitButton),
                      parent: parent) else { return }
        let tree = stopTree(item.key, before: before)
        jobControl.letGo(item.key)
        endJob(name: item.name, tree: tree)
    }
    repaintJobs()
}

/// What Stop... reaches, read once its questions are answered: they can stay open for minutes, and the tree read before
/// them missed a child started meanwhile, which ran on while the page said the job ended (T192 W2). The job's tree now,
/// plus what is left of `before` and what that started (`WinJobs.stopMembers`).
func stopTree(_ key: JobKey, before: [WinProcess]) -> [WinProcess] {
    readJobs()
    let byKey = Dictionary(jobProcesses.map { (JobKey(pid: $0.pid, started: $0.started), $0) }, uniquingKeysWith: { a, _ in a })
    return jobControl.stopMembers(of: key, before: before.map { JobKey(pid: $0.pid, started: $0.started) })
        .compactMap { byKey[$0] }
}

/// Force Quit… on the row of a job that did not close when asked.
func forceDrawnJob(_ index: Int) {
    guard index < drawnJobs.count, let asked = jobAsked, drawnJobs[index].key == asked.key else { return }
    guard confirm(title: tf(.forceQuitTitle, ["job": asked.name]), body: t(.forceQuitBody), action: t(.forceQuitButton)) else { return }
    // The dialog keeps the timer's repaints going: by now `drawnJobs` may hold another row at this index, or fewer rows
    // (T160, seen: the asked job closed while the dialog was open and Force Quit ended the next row's job). The asked
    // job's own key, read again now, is the only thing this button may end - with what is left of the tree it was asked
    // to close and what that started since (a root that closed leaves its children: T192 W2).
    let tree = stopTree(asked.key, before: asked.tree)
    jobControl.letGo(asked.key)
    endJob(name: asked.name, tree: tree)
    repaintJobs()
}

/// Ends the tree leaves first, so nothing it started lives on without it. "Force quit" only when none of it runs after:
/// ending nothing said nothing, and a tree whose root refused while its children ended said done (T167).
func endJob(name: String, tree: [WinProcess]) {
    jobAsked = nil
    let live = tree.filter(WorkProbe.isRunning)
    gateBook.endedByHim(live.map(\.pid))
    // Gone by itself while the questions stood: said so, not as out of reach.
    sayJobs(live.isEmpty ? tf(.quitDone, ["app": name])
        : WorkProbe.endAll(live.reversed()).isEmpty ? tf(.jobForceQuitDone, ["job": name]) : notReached(name))
}

/// A button that reached none (or not all) of its job's processes.
func notReached(_ job: String) -> String { tf(.jobNotReached, ["app": ThisApp.name, "job": job]) }

/// Start an order / Add to order / Add now.
func addDrawnJob(_ index: Int) {
    guard index < drawnJobs.count else { return }
    let item = drawnJobs[index]
    // The order pauses the ones that wait, so it takes their trees as they are now, as Pause does (`pauseJob`): a render
    // its script had started since the last read ran on (T210, the Mac's 3a43030e).
    readJobs()
    guard let place = jobControl.add(item.key, now: Date(), reading: orderRoom(jobItems ?? [])) else { return }
    let name = jobControl.order.entries[place - 1].name
    // "Waits as #2" only when it waits: a job the laptop had room for runs at once and its card row says "running"
    // (the Mac's note says "waits" for a job that runs, seen 2026-11-28).
    sayJobs(jobControl.order.isRunning(item.key) ? (place == 1 ? tf(.orderFirstNoteWindows, ["job": name]) : nil)
        : tf(.orderWaitsAs, ["job": name, "place": numberText(place)]))
    repaintJobs()
}

func leaveDrawnJob(_ index: Int) {
    guard index < drawnJobs.count else { return }
    jobControl.leaveRunning(drawnJobs[index].key)
    repaintJobs()
}

/// ↑ (-1), ↓ (+1) on the order card's entry.
func moveOrderEntry(_ index: Int, by offset: Int) {
    guard index < drawnOrderKeys.count else { return }
    let key = drawnOrderKeys[index]
    readJobs()  // the one that waits now is paused as it is now, as in `addDrawnJob`
    jobControl.move(key, by: offset, now: Date(), reading: orderRoom(jobItems ?? []))
    repaintJobs()
}

/// ✕: out of the order, running again.
func takeOutOrderEntry(_ index: Int) {
    guard index < drawnOrderKeys.count else { return }
    jobControl.remove(drawnOrderKeys[index])
    repaintJobs()
}

func resumeAllJobs() {
    jobControl.resumeAll()
    sayJobs(tf(.orderCleared, ["app": ThisApp.name]))
    repaintJobs()
}

// MARK: - Steinra's own life

/// Windows' calls for `WinJobs`; what Steinra paused or slowed is written down as it changes, so a crash leaves a list
/// the next start undoes (`recoverJobs`). Used on the one UI thread only, as every global here (State.swift).
let windowsHands = measuringCopy ? JobHands.none : JobHands(pause: WorkProbe.pause, resume: WorkProbe.resume, slow: WorkProbe.slow, unslow: WorkProbe.unslow,
                            save: { held, slowed in
                                // A dead Steinra's lists the start could not read (W9): woken now, except what this one holds.
                                let a = JobsFile.held.save(held, late: { old in WorkProbe.resume(old.filter { !held.contains($0) }) })
                                let b = JobsFile.slowed.save(slowed, late: { giveBackSlowed($0, but: slowed) })
                                return a == nil && b == nil
                            }, free: WorkProbe.free, look: WorkProbe.read, idle: WorkProbe.idle, folder: WorkProbe.folder)

/// `%LOCALAPPDATA%\Steinra\held.json` and `slowed.json`, the Mac's Application Support files of the same names.
/// Game mode's `game.json` (T114) is there only while game mode is on (`saveGameMode`).
/// Game mode's saved choice, `gamer.json` (T115, the Mac's name), stays until the owner saves another.
/// `kept.json`: the owner's pauses a back-soon close left paused (T174), read and emptied by the next start.
/// `first.json`: the project he put first (T218), so an update of Steinra in the middle of the evening does not end it unseen.
enum JobsFile: String {
    case held, slowed, game, gamer, kept, first

    var url: URL? { Settings.folder.map { URL(fileURLWithPath: $0).appendingPathComponent(rawValue + ".json") } }

    /// "Not there" is told from "there but unreadable" (`StoredJSON`); a list a start could not read is never
    /// overwritten (`UnreadLists`, W9).
    func file<T>(_ fresh: T) -> StoredJSON<T>? { url.map { StoredJSON(url: $0, fresh: fresh) } }
    static let unread = UnreadLists()
    /// The start could not read it, and no save has since.
    var isUnread: Bool { url.map(Self.unread.holds) ?? false }

    /// `late` gets a list the start could not read, once it reads, before it is replaced. Returns why it was not written.
    @discardableResult
    func save<T: Codable & Sendable & Equatable>(_ value: T, late: (T) -> Void = { _ in }) -> Refusal? {
        // His Steinra's files: a measuring copy beside it writes none (T205).
        guard !measuringCopy, let file = file(value) else { return .notPermitted }
        // Not written: the next start after a crash cannot wake what was paused - nothing else is lost.
        do { try Self.unread.save(value, to: file, late: late); return nil } catch {
            // Said to the debugger output, as the store's own failures are (StoreLog).
            let line = ThisApp.name + " files: " + rawValue + ".json not saved: " + PlainError.text(error) + "\n"  // not words: a debugger line, as StoreLog's
            line.withCString(encodedAs: UTF16.self) { OutputDebugStringW($0) }
            return Refusal(error)
        }
    }

    /// What was saved, or `fresh` when nothing was. A file another program holds is asked again for up to 2 s (10
    /// reads 0.2 s apart; a start waits only while one is held).
    func load<T: Codable & Sendable & Equatable>(fresh: T, tries: Int = 10) -> T {
        file(fresh).map { Self.unread.current($0, tries: tries, wait: 0.2) } ?? fresh
    }
}

/// What a dead Steinra had slowed, at its own speed again, with what those started while no Steinra ran: born slow, it stands on no list (T205). One way for
/// the start and for a list that reads only later, whose newcomers stayed slow (T223, F2-9).
/// - mine: what this Steinra has slowed itself by then.
func giveBackSlowed(_ list: [SlowedProcess], but mine: [SlowedProcess] = []) {
    let kept = Set(mine.map(\.key)), old = list.filter { !kept.contains($0.key) }
    guard !old.isEmpty else { return }
    WorkProbe.unslow(old)
    guard let now = WorkProbe.read() else { return }
    let own = Int32(bitPattern: GetCurrentProcessId())
    WorkProbe.free((WinJobs.heirs(of: old, in: now, ownPID: own) + WinJobs.strays(of: old, in: now, ownPID: own, hands: windowsHands)).filter { !kept.contains($0.key) })
}

/// At start: Steinra may have died (a crash, End task) holding jobs paused or slowed. Wake and speed them up; the
/// start-time check skips any pid a new process took meanwhile. The owner's pauses a back-soon close kept (T174) stay
/// paused and are his again on My jobs.
func recoverJobs() {
    let held = JobsFile.held.load(fresh: [JobKey]())
    let slowed = JobsFile.slowed.load(fresh: [SlowedProcess]())
    let kept = JobsFile.kept.load(fresh: [KeptPause]())
    if [JobsFile.held, .slowed].contains(where: \.isUnread) { jobControl.listsUnread() }
    guard !held.isEmpty || !slowed.isEmpty || !kept.isEmpty else { return }
    // Emptied before they are taken up: a crash from here on finds them only on held.json, which wakes them.
    if !kept.isEmpty { JobsFile.kept.save([KeptPause]()) }
    let recovery = KeptPause.recovery(held: held, kept: kept, alive: WorkProbe.alive)
    WorkProbe.resume(recovery.wake)
    giveBackSlowed(slowed)
    JobsFile.slowed.save([SlowedProcess](), late: { giveBackSlowed($0) })
    // Taking them up writes held.json with only their processes (and slowed.json empty).
    if recovery.adopt.isEmpty { JobsFile.held.save([JobKey](), late: WorkProbe.resume) } else { jobControl.adopt(recovery.adopt, at: Date()) }
}
