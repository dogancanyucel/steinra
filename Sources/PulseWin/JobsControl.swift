// What My jobs on Windows acts on (T51; owner 2026-11-28: all four parts of the Mac's My jobs, in order - this file holds
// parts 2 and 3; the gate, part 4, is GateKeeper.swift): the rows' processes, the owner's Pause / Resume / Stop…, the run order and the conductor (`WinJobs`,
// the Mac's `WorkControl`). Lives as long as Steinra: the order and the conductor go on with the window closed, on the
// strip's 2 s timer, and everything Steinra paused or slowed is undone when it quits, or at its next start after a crash.
import Foundation
import PulseCore
import PulseGateKit
import PulseStore
import PulseText
import PulseWinProbes
import WinSDK

/// nil until the first read: unknown, never "nothing is running".
nonisolated(unsafe) var jobItems: [WorkItem]?
nonisolated(unsafe) var jobProcesses: [WinProcess] = []
/// What a row's CPU % is measured against: never a read milliseconds old (T165).
nonisolated(unsafe) var jobCPUBase = CPUBaseline()
/// The same for the gate's jobs by their job objects' own accounts, and what each used at the last read (`GateJobObject.use`, T277).
nonisolated(unsafe) private var gateCPUBase = CPUBaseline()
nonisolated(unsafe) var jobGateUse: (whole: [Int32: Double], own: [Int32: Double]) = ([:], [:])
nonisolated(unsafe) var jobReadAt: Date?
/// The answer to the last button, or the order's own news (`sayJobs`). It leaves by itself (T229, the Mac's T225): "Asked x to stop" stood there for hours.
nonisolated(unsafe) var jobNews: PageNews?

/// - stops: the job the sentence says was asked to stop: it goes with that job. - turn: the job whose turn it speaks of: it goes as soon as that has changed (T299). nil text:
///   nothing to say, and the sentence before goes.
func sayJobs(_ text: String?, stops: JobKey? = nil, turn: PageNews.Turn? = nil) { jobNews = text.map { PageNews($0, stops: stops, turn: turn) } }

/// The sentence the page shows now: asked as it is drawn too, for the laptop may have slept over the timer's last tick.
var shownJobNews: String? { jobNews.flatMap { isOldNews($0) ? nil : $0.text } }

private func isOldNews(_ news: PageNews) -> Bool { news.isOver(isStopping: { jobsAsked[$0] != nil }, isWaiting: { jobControl.isQueued($0) }) }

/// On the strip's timer and after each read; the page is drawn again as its sentence leaves, whoever read.
func dropOldNews() {
    guard let news = jobNews, isOldNews(news) else { return }
    jobNews = nil
    if currentPage == .jobs, let mainWindow, IsWindowVisible(mainWindow) { InvalidateRect(mainWindow, nil, false) }
}
nonisolated(unsafe) var jobControl = WinJobs(ownPID: Int32(bitPattern: GetCurrentProcessId()), hands: windowsHands)

/// A job with a window that was asked to close; Force Quit… is offered on its row once `jobForceAfter` has passed.
struct AskedStop {
    var item: WorkItem
    var tree: [WinProcess]
    var at: Date
}
/// Each job its own: with room for one, a second job's Stop took Force Quit… from the first, still at its "Save?" (T229).
nonisolated(unsafe) var jobsAsked: [JobKey: AskedStop] = [:]
/// The Mac's wait before Force Quit is offered (`jobStopAsked` names it).
let jobForceAfter: TimeInterval = 10
/// One that outlived its Stop this long goes on (its own question answered with Cancel): its row gets its Stop back, the reads every 2 s
/// end, and it no longer holds back an update of Steinra (T205); by then its end is its own for its agent too.
let jobAskedFor = GateFiles.stopHolds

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
    jobControl.conduct(pressure: jobsPressure(), heat: readings.celsius, on: conductorOn, gameMode: gameModeOn, isFull: WinWarnings.isFull(readings), now: Date())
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
/// Whose the waiting jobs are by who stands above their `steinra run`, as of the last read (`JobOwners`).
nonisolated(unsafe) var jobOwners = JobOwners()
/// The words each `steinra run`'s row would have said at the last read: its job's row takes them over (T223, G3-6).
nonisolated(unsafe) var jobAskerRows: [JobKey: String] = [:]

/// Whether each chat works now, by its process, as of the last read (T229): a job of its own at work, else what Claude Code writes down of it.
nonisolated(unsafe) var jobStates: [Int32: SessionActivity.State] = [:]

/// His Desktop, Documents and Downloads, asked of Windows once.
let personalFolders = WorkProbe.personalFolders()

/// render-run's jobs and which of the page's each is, as of the last read (T306).
nonisolated(unsafe) var jobRenders: [RenderRun] = []
nonisolated(unsafe) var jobRenderRuns = RenderRuns()

/// The rows with the render-run each stands in.
private func withRenders(_ items: [WorkItem], _ processes: [WinProcess]) -> [WorkItem] {
    let found = RenderFiles.runs(countsFrames: currentPage == .jobs && mainSeen)
    guard !found.runs.isEmpty else {
        (jobRenders, jobRenderRuns) = ([], RenderRuns())
        return items
    }
    let began = Dictionary(processes.map { ($0.pid, $0.started) }, uniquingKeysWith: { a, _ in a })
    let waiting = (gateState?.waiting ?? []).compactMap { w in w.client.map { WinRenders.Job(pid: $0, name: w.name, started: began[$0] ?? nil) } }
    let clients = Dictionary((gateState?.running ?? []).compactMap { j in j.pid.flatMap { pid in j.client.map { (pid, $0) } } }, uniquingKeysWith: { a, _ in a })
    let links = WinRenders.link(found.runs, commands: found.commands, jobs: items.filter(\.kind.joinsOrder).map { WinRenders.Job(pid: $0.pid, name: $0.name, started: $0.started) } + waiting,
                                asked: { WorkProbe.guardLine(clients[$0] ?? $0) })
    let shown = WinRenders.shown(found.runs, links: links, work: items, clients: Set(waiting.map(\.pid)))
    (jobRenders, jobRenderRuns) = (shown.renders, shown.runs)
    return shown.work
}

/// The folders the gate's jobs were asked from.
private var askedFolders: [String] { (gateState?.running.compactMap(\.folder) ?? []) + (gateState?.waiting.compactMap(\.folder) ?? []) }

/// The rows of My jobs in this list and whose the `nameless` are: one way of asking, whoever reads.
private func findJobs(_ processes: [WinProcess], previous: [Int32: UInt64] = [:], interval: TimeInterval = 0, now: Date, members: [Int32: Set<Int32>], gateUse: [Int32: Double] = [:],
                      asked: [String], nameless: Set<Int32>, owner: (JobOwners.Found, String) -> Void) -> [WorkItem] {
    var windows: Set<Int32>?
    return WinWork.find(processes, previous: previous, interval: interval,
                        now: now, ownPID: Int32(bitPattern: GetCurrentProcessId()), cwd: WorkProbe.folder,
                        arguments: WorkProbe.arguments, readsPipe: WorkProbe.readsPipe, isCygwin: WorkProbe.isCygwin,
                        hasWindow: { pid in
                            let owners = windows ?? WorkProbe.windowOwners()
                            windows = owners
                            return owners.contains(pid)
                        },
                        gateNames: gateNames,
                        gateMembers: members, gateUse: gateUse, chatName: { WinChatNames.shared.name($0) }, chatIDs: { WinChatNames.shared.ids($0) },
                        startedBy: WorkProbe.startedBy, personal: personalFolders, asked: asked, last: jobItems ?? [], askers: jobAskerRows,
                        askerOwners: Dictionary(uniqueKeysWithValues: jobAskerRows.keys.compactMap { k in jobOwners.found(k.pid)?.owner.map { (k, $0) } }), nameless: nameless, owner: owner)
}

/// The chat or the project each of these works for, by the rows' own rule (T308); what a terminal or an app of his started has none.
func chats(of pids: [Int32], in processes: [WinProcess]) -> [Int32: String] {
    guard !pids.isEmpty else { return [:] }
    var out: [Int32: String] = [:]
    let items = findJobs(processes, now: Date(), members: BuildDaemons.withDaemons(gateMembers, in: processes), asked: askedFolders, nameless: Set(pids)) { found, _ in
        if found.owner != nil { out[found.key.pid] = found.name }
    }
    // One of them may be a chat itself.
    for chat in items where chat.kind == .claudeSession && pids.contains(chat.pid) { out[chat.pid] = chat.detail }
    return out
}

func readJobs() {
    let now = Date()
    // No process list from Windows (T108): the rows and the order stay as last read; an empty list would end every job.
    guard let processes = WorkProbe.read() else { return }
    // With the daemon that builds for one of them now (T303): Windows has it in no job object.
    let inObjects = gateMembers, members = BuildDaemons.withDaemons(inObjects, in: processes), askers = gateAsked
    let asked = askedFolders
    let base = jobCPUBase.base(for: processes, now: now)
    let accounts = processes.filter { members[$0.pid] != nil }.compactMap { p in
        WorkProbe.gateJobCPU(p.pid).map { WinProcess(pid: p.pid, ppid: 0, path: p.path, cpuNanos: $0, started: p.started) }
    }
    let gateBase = gateCPUBase.base(for: accounts, now: now)
    jobGateUse = BuildDaemons.added(to: GateJobObject.use(accounts, previous: gateBase?.previous ?? [:], interval: gateBase?.interval ?? 0, now: now, members: inObjects),
                                    members: members, inObjects: inObjects, in: processes, previous: base?.previous ?? [:], interval: base?.interval ?? 0)
    gateCPUBase.add(accounts, at: now)
    let gateUse = (gateState?.running ?? []).compactMap { j in
        j.pid.flatMap { pid in jobGateUse.own[pid].map { WinWork.GateUse(name: j.name, percent: $0, members: members[pid] ?? [], folder: j.folder) } }
    }
    jobMayRender = WinWork.mayRender(processes, previous: base?.previous ?? [:], interval: base?.interval ?? 0)
    jobHeatMakers = Heat.isHot(readings.celsius)
        ? WinWork.heatMakers(processes, previous: base?.previous ?? [:], interval: base?.interval ?? 0, now: now, gate: gateUse, folder: WorkProbe.folder) : []
    var owners: [JobOwners.Found] = [], rows: [JobKey: String] = [:]
    let items = findJobs(processes, previous: base?.previous ?? [:], interval: base?.interval ?? 0, now: now, members: members, gateUse: jobGateUse.own, asked: asked,
                         nameless: Set(askers.map(\.client))) { owners.append($0); rows[$0.key] = $1 }
    jobOwners.take(owners)
    jobAskerRows = rows
    jobControl.gateMembers = members
    jobControl.gateAsked = askers
    jobControl.personal = personalFolders
    jobControl.gamerMode = gameModeOn
    jobCPUBase.add(processes, at: now)
    jobProcesses = processes
    jobItems = withRenders(items, processes)
    jobReadAt = now
    let sessions = items.filter { $0.kind == .claudeSession }.compactMap { item in item.folder.map { AgentNames.Session(folder: $0, name: item.detail, pid: item.pid) } }
    jobStates = WinWork.states(items) { WinChatNames.shared.state($0) }
    jobProjects = FirstProject.choices(sessions.map(\.folder) + asked, personal: personalFolders)
    jobAgents = AgentNames(sessions: sessions, folders: asked, personal: personalFolders)
    let joined = jobControl.observe(processes: processes, work: items, readAt: now, reading: orderRoom(items))
    jobControl.conduct(pressure: jobsPressure(), heat: readings.celsius, on: conductorOn, gameMode: gameModeOn, isFull: WinWarnings.isFull(readings), now: now)
    if joined > 0 { sayJobs(tf(.orderJoined, ["count": numberText(joined)])) }
    // Before what he asked to stop is forgotten below: its end is his doing, not heard.
    hearJobs(now: now)
    // A stop that was asked and came true: its row is gone, and so are the offer and the sentence.
    jobsAsked = jobsAsked.filter { _, asked in asked.at.isWithin(jobAskedFor, of: now) && asked.tree.contains(where: WorkProbe.isRunning) }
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
    var room = GateReading.windows(availableRAM: readings.free, pressure: WinWarnings.pressure(readings), gpuBusy: gpu,
                    totalRAM: readings.total,
                    renderRunning: jobMayRender || items.contains { $0.kind == .render && !jobControl.isPaused($0.key) },
                    cpuBusy: cpu, celsius: readings.celsius,
                    // T115 (the Mac's T101): while game mode is on no gate or run-order job starts.
                    // T286: with the conductor off nobody would ease the small job off again, should memory strain.
                    gamerMode: gameModeOn, commitFree: readings.commitFree, takesSmall: conductorOn && WinWarnings.takesSmall(readings, shortAt: memoryShortAt, now: Date()))
    room.isSpilling = pageFileWatch.isSpilling
    return room
}

/// The strip's 2 s timer: while the jobs need a reading (an order, the conductor, a pause: `WinJobs.needsReading`),
/// memory is short or the laptop is at `Heat.hotAt` (T116), or a stop waits for Force Quit…,
/// the processes are read with the window closed too (one read takes ~5 ms, PLAN.md "T51 My jobs on Windows"); at a job's end
/// and every 42.5 s while he wants to hear one (`JobSound.pace`, T300); otherwise nothing is read.
func tickJobs() {
    dropOldNews()
    let pressing = conductorOn && (jobsPressure() == .critical || Heat.isHot(readings.celsius)), bell = bellWantsList(now: Date())
    guard jobControl.needsReading(at: Date()) || !jobsAsked.isEmpty || pressing || bell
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
    guard let item = drawnJobs[index] else { return }
    if jobControl.isPaused(item.key) {
        jobControl.resume(item.key)
        sayJobs(tf(.jobResumedNote, ["job": item.called]))
    } else {
        // Reached nothing (the job ended, Windows refused): said so, never "Paused" over a job that runs on (T167).
        sayJobs(pauseJob(item.key) ? tf(.jobPausedNote, ["job": item.called]) : notReached(item.called))
    }
    repaintJobs()
}

/// The owner's Pause, on the job's tree as it is now: the last read can be 2-5 s old, and a child started since ran on
/// while the row said Paused (T192 W5). Every Pause button comes here.
func pauseJob(_ key: JobKey) -> Bool {
    readJobs()
    return jobControl.pause(key, now: Date())
}

/// Ctrl+C on a paused job's `steinra run`, which can end no pause of Steinra's itself (T278): as his Resume, or the job never hears of its stop.
func wakeForItsStop(_ pid: Int32) {
    guard let key = jobControl.held.first(where: { $0.value.contains { $0.pid == pid } })?.key else { return }
    jobControl.resume(key)
    repaintJobs()
}

func stopDrawnJob(_ index: Int) {
    guard let item = drawnJobs[index] else { return }
    stopJob(item)
}

/// Stop...: a job with a window is asked to close (Force Quit... offered later on its row); one without is ended
/// after a second confirmation. `parent`: the window the confirmations sit on (My jobs, or the preview's game frame).
/// Every sentence names the chat (`called`): the questions are the last guard against a wrong press, and eight chats' all said "Claude Code" (T229).
func stopJob(_ item: WorkItem, parent: HWND? = mainWindow) {
    let before = jobTree(item.key), name = item.called
    if WorkProbe.windowed(before.map(\.pid)) {
        guard confirm(title: tf(.stopTitle, ["job": name]), body: t(.jobsQuitBody), action: t(.stopButton),
                      parent: parent) else { return }
        let tree = stopTree(item, before: before)
        // Awake and out of the order first: a suspended window cannot answer the close.
        jobControl.letGo(item.key)
        tellGateHeStops(tree)
        // No window asked (the job ended while the question was open): no Force Quit offer to wait for (T167).
        guard WorkProbe.askToClose(tree) > 0 else {
            tellGateHeStops(tree, takeBack: true)
            sayJobs(notReached(name))
            repaintJobs()
            return
        }
        jobsAsked[item.key] = AskedStop(item: item, tree: tree, at: Date())
        sayJobs(tf(.jobStopAsked, ["job": name, "time": Format.duration(jobForceAfter)]), stops: item.key)
    } else {
        guard confirm(title: tf(.stopTitle, ["job": name]), body: StopWords.withoutWindow(item),
                      action: t(.stopButton), parent: parent),
              confirm(title: tf(.forceQuitTitle, ["job": name]), body: "", action: t(.forceQuitButton),
                      parent: parent) else { return }
        let tree = stopTree(item, before: before)
        jobControl.letGo(item.key)
        endJob(item, tree: tree)
    }
    repaintJobs()
}

/// What Stop... reaches, read once its questions are answered: they can stay open for minutes, and the tree read before
/// them missed a child started meanwhile, which ran on while the page said the job ended (T192 W2). The job's tree now,
/// plus what is left of `before` and what that started (`WinJobs.stopMembers`).
func stopTree(_ item: WorkItem, before: [WinProcess]) -> [WinProcess] {
    readJobs()
    let byKey = Dictionary(jobProcesses.map { (JobKey(pid: $0.pid, started: $0.started), $0) }, uniquingKeysWith: { a, _ in a })
    return jobControl.stopMembers(of: item.key, before: before.map { JobKey(pid: $0.pid, started: $0.started) }, ofChat: item.kind == .claudeSession)
        .compactMap { byKey[$0] }
}

/// Force Quit… on the row of a job that did not close when asked.
func forceDrawnJob(_ index: Int) {
    guard let item = drawnJobs[index], let asked = jobsAsked[item.key] else { return }
    guard confirm(title: tf(.forceQuitTitle, ["job": asked.item.called]), body: t(.forceQuitBody), action: t(.forceQuitButton)) else { return }
    // The dialog keeps the timer's repaints going: by now `drawnJobs` may hold another row at this index, or fewer rows
    // (T160, seen: the asked job closed while the dialog was open and Force Quit ended the next row's job). The asked
    // job's own key, read again now, is the only thing this button may end - with what is left of the tree it was asked
    // to close and what that started since (a root that closed leaves its children: T192 W2).
    let tree = stopTree(asked.item, before: asked.tree)
    jobControl.letGo(asked.item.key)
    endJob(asked.item, tree: tree)
    repaintJobs()
}

/// Ends the tree leaves first, so nothing it started lives on without it. "Force quit" only when none of it runs after:
/// ending nothing said nothing, and a tree whose root refused while its children ended said done (T167).
func endJob(_ item: WorkItem, tree: [WinProcess]) {
    jobsAsked[item.key] = nil
    // What has ended but hangs on its way out too: his Stop is what clears it away (T341).
    let live = tree.filter(WorkProbe.isHere), name = item.called
    tellGateHeStops(live)
    // Gone by itself while the questions stood: said so, not as out of reach.
    sayJobs(live.isEmpty ? tf(.quitDone, ["app": name])
        : WorkProbe.endAll(live.reversed()).isEmpty ? tf(.jobForceQuitDone, ["job": name]) : notReached(name))
}

/// A button that reached none (or not all) of its job's processes.
func notReached(_ job: String) -> String { tf(.jobNotReached, ["app": ThisApp.name, "job": job]) }

/// Add now, on a job that has begun while the order is on.
func addDrawnJob(_ index: Int) {
    guard let item = drawnJobs[index] else { return }
    // The order pauses the ones that wait, so it takes their trees as they are now, as Pause does (`pauseJob`): a render
    // its script had started since the last read ran on (T210, the Mac's 3a43030e).
    readJobs()
    guard let place = jobControl.add(item.key, now: Date(), reading: orderRoom(jobItems ?? [])) else { return }
    let name = jobControl.order.entries[place - 1].name
    // "Waits as #2" only when it waits: a job the laptop had room for runs at once and its card row says "running"
    // (the Mac's note says "waits" for a job that runs, seen 2026-11-28).
    if jobControl.order.isRunning(item.key) { sayJobs(place == 1 ? tf(.orderFirstNoteWindows, ["job": name]) : nil) }
    else { sayJobs(tf(.orderWaitsAs, ["job": name, "place": numberText(place)]), turn: .init(item.key, waits: true)) }
    repaintJobs()
}

/// Order, on a running job and on one that waits at the gate: opens the list of places under its row, or closes it.
func showPlaces(ofDrawnJob index: Int) {
    guard let item = drawnJobs[index] else { return }
    showPlaces(of: item.id)
}

func showPlaces(ofDrawnWaiting index: Int) {
    guard let job = drawnGateWaiting[index] else { return }
    showPlaces(of: job.id)
}

private func showPlaces(of row: String) {
    placesOpen = placesOpen == row ? nil : row
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// A line of that list (T299, the Mac's T290): the job gets the place it names, or goes out of the order.
func placeDrawnJob(_ index: Int) {
    guard let line = drawnPlaces[index] else { return }
    placesOpen = nil
    readJobs()  // whom the press puts behind another is paused as it is now, as in `addDrawnJob`
    let job = line.job
    defer {
        // The gate's line is judged by it at once, as after "Put first".
        gateLookedAt = .distantPast
        repaintJobs()
    }
    guard let choice = line.choice else { return jobControl.remove(job.key) }
    guard let place = jobControl.place(job, at: choice.place - 1, before: choice.before, now: Date(), reading: orderRoom(jobItems ?? [])) else { return }
    // One that waits at the gate says there what for.
    if jobControl.order.waitsFor[job.key] != nil {
        sayJobs(tf(.orderWaitsAs, ["job": job.name, "place": numberText(place + 1)]), turn: .init(job.key, waits: true))
    } else if job.request == nil, let ahead = jobControl.order.entries.prefix(place).last?.name {
        sayJobs(tf(.orderRunsOn, ["job": job.name, "first": ahead]), turn: .init(job.key, waits: false))
    } else {
        sayJobs(nil)
    }
}

func leaveDrawnJob(_ index: Int) {
    guard let item = drawnJobs[index] else { return }
    jobControl.leaveRunning(item.key)
    repaintJobs()
}

/// ↑ (-1), ↓ (+1) on the order card's entry.
func moveOrderEntry(_ index: Int, by offset: Int) {
    guard let key = drawnOrderKeys[index] else { return }
    readJobs()  // the one that waits now is paused as it is now, as in `addDrawnJob`
    jobControl.move(key, by: offset, now: Date(), reading: orderRoom(jobItems ?? []))
    gateLookedAt = .distantPast
    repaintJobs()
}

/// ✕: out of the order, running again.
func takeOutOrderEntry(_ index: Int) {
    guard let key = drawnOrderKeys[index] else { return }
    jobControl.remove(key)
    gateLookedAt = .distantPast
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
                                let a = JobsFile.held.save(held, late: { old in WorkProbe.wakeLeft(old.filter { !held.contains($0) }) })
                                let b = JobsFile.slowed.save(slowed, late: { giveBackSlowed($0, but: slowed) })
                                return a == nil && b == nil
                            }, free: WorkProbe.free, look: { WorkProbe.read() }, idle: WorkProbe.idle, folder: WorkProbe.folder)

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
    WorkProbe.wakeLeft(recovery.wake)
    giveBackSlowed(slowed)
    JobsFile.slowed.save([SlowedProcess](), late: { giveBackSlowed($0) })
    // Taking them up writes held.json with only their processes (and slowed.json empty).
    if recovery.adopt.isEmpty { JobsFile.held.save([JobKey](), late: WorkProbe.wakeLeft) } else {
        jobControl.adopt(recovery.adopt, at: Date())
        WorkProbe.takeOver(recovery.adopt.flatMap(\.processes))
    }
}
