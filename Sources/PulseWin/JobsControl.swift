// What My jobs on Windows acts on (T51; owner 2026-11-28: all four parts of the Mac's My jobs, in order - this file holds
// parts 2 and 3; the gate, part 4, is GateKeeper.swift): the rows' processes, the owner's Pause / Resume / Stop…, the run order and the conductor (`WinJobs`,
// the Mac's `WorkControl`). Lives as long as Steinra: the order and the conductor go on with the window closed, on the
// strip's 2 s timer, and everything Steinra paused or slowed is undone when it quits, or at its next start after a crash.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// nil until the first read: unknown, never "nothing is running".
nonisolated(unsafe) var jobItems: [WorkItem]?
nonisolated(unsafe) var jobProcesses: [WinProcess] = []
/// What a row's CPU % is measured against: never a read milliseconds old (T165).
nonisolated(unsafe) var jobCPUBase = CPUBaseline()
nonisolated(unsafe) var jobReadAt: Date?
/// The answer to the last button, or the order's own news.
nonisolated(unsafe) var jobNews: String?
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

func readJobs() {
    let now = Date()
    // No process list from Windows (T108): the rows and the order stay as last read; an empty list would end every job.
    guard let processes = WorkProbe.read() else { return }
    let members = gateMembers
    let base = jobCPUBase.base(for: processes, now: now)
    let items = WinWork.find(processes, previous: base?.previous ?? [:], interval: base?.interval ?? 0,
                             now: now, ownPID: Int32(bitPattern: GetCurrentProcessId()), cwd: WorkProbe.folder,
                             arguments: WorkProbe.arguments, readsPipe: WorkProbe.readsPipe, isCygwin: WorkProbe.isCygwin,
                             gateNames: gateNames,
                             gateMembers: members)
    jobControl.gateMembers = members
    jobControl.gamerMode = gameModeOn
    jobCPUBase.add(processes, at: now)
    jobProcesses = processes
    jobItems = items
    jobReadAt = now
    let joined = jobControl.observe(processes: processes, work: items, readAt: now, reading: laptopRoom(items))
    jobControl.conduct(pressure: jobsPressure(), heat: readings.celsius, on: conductorOn, gameMode: gameModeOn, now: now)
    if joined > 0 { jobNews = tf(.orderJoined, ["count": numberText(joined)]) }
    // A stop that was asked and came true: its row is gone, and so is the offer.
    if let asked = jobAsked, !asked.tree.contains(where: WorkProbe.isRunning) { jobAsked = nil; jobNews = nil }
}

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
                    renderRunning: items.contains { $0.kind == .render && !jobControl.isPaused($0.key) },
                    cpuBusy: cpu, celsius: readings.celsius,
                    // T115 (the Mac's T101): while game mode is on no gate or run-order job starts.
                    gamerMode: gameModeOn)
}

/// The strip's 2 s timer: while an order is on, the conductor acts, memory is short or the laptop is at `Heat.hotAt`
/// (T116), or a stop waits for Force Quit…,
/// the processes are read with the window closed too (one read takes ~5 ms, PLAN.md "T51 My jobs on Windows");
/// otherwise nothing is read.
func tickJobs() {
    let pressing = conductorOn && (jobsPressure() == .critical || Heat.isHot(readings.celsius))
    guard jobControl.order.isOn || jobControl.conductor.isActing || !jobControl.slowed.isEmpty || jobAsked != nil || pressing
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
        jobNews = tf(.jobResumedNote, ["job": item.name])
    } else {
        // Reached nothing (the job ended, Windows refused): said so, never "Paused" over a job that runs on (T167).
        jobNews = jobControl.pause(item.key, now: Date()) ? tf(.jobPausedNote, ["job": item.name]) : notReached(item.name)
    }
    repaintJobs()
}

func stopDrawnJob(_ index: Int) {
    guard index < drawnJobs.count else { return }
    stopJob(drawnJobs[index])
}

/// Stop...: a job with a window is asked to close (Force Quit... offered later on its row); one without is ended
/// after a second confirmation. `parent`: the window the confirmations sit on (My jobs, or the preview's game frame).
func stopJob(_ item: WorkItem, parent: HWND? = mainWindow) {
    let tree = jobTree(item.key)
    if WorkProbe.windowed(tree.map(\.pid)) {
        guard confirm(title: tf(.stopTitle, ["job": item.name]), body: t(.jobsQuitBody), action: t(.stopButton),
                      parent: parent) else { return }
        // Awake and out of the order first: a suspended window cannot answer the close.
        jobControl.letGo(item.key)
        // No window asked (the job ended while the question was open): no Force Quit offer to wait for (T167).
        guard WorkProbe.askToClose(tree) > 0 else {
            jobNews = notReached(item.name)
            repaintJobs()
            return
        }
        jobAsked = AskedStop(key: item.key, name: item.name, tree: tree, at: Date())
        jobNews = tf(.jobStopAsked, ["job": item.name, "time": Format.duration(jobForceAfter)])
    } else {
        guard confirm(title: tf(.stopTitle, ["job": item.name]), body: tf(.jobStopNoWindowWindows, ["job": item.name]),
                      action: t(.stopButton), parent: parent),
              confirm(title: tf(.forceQuitTitle, ["job": item.name]), body: "", action: t(.forceQuitButton),
                      parent: parent) else { return }
        jobControl.letGo(item.key)
        endJob(name: item.name, tree: tree)
    }
    repaintJobs()
}

/// Force Quit… on the row of a job that did not close when asked.
func forceDrawnJob(_ index: Int) {
    guard index < drawnJobs.count, let asked = jobAsked, drawnJobs[index].key == asked.key else { return }
    guard confirm(title: tf(.forceQuitTitle, ["job": asked.name]), body: t(.forceQuitBody), action: t(.forceQuitButton)) else { return }
    // The dialog keeps the timer's repaints going: by now `drawnJobs` may hold another row at this index, or fewer rows
    // (T160, seen: the asked job closed while the dialog was open and Force Quit ended the next row's job). The asked
    // job's own key, read again now, is the only thing this button may end.
    readJobs()
    jobControl.letGo(asked.key)
    endJob(name: asked.name, tree: jobTree(asked.key))
    repaintJobs()
}

/// Ends the tree leaves first, so nothing it started lives on without it. "Force quit" only when none of it runs after:
/// ending nothing said nothing, and a tree whose root refused while its children ended said done (T167).
func endJob(name: String, tree: [WinProcess]) {
    jobAsked = nil
    // Counted against what still ran before: a process gone meanwhile is no refusal, and TerminateProcess returns before
    // the process is gone, so a read after it could still see it running.
    let live = tree.filter(WorkProbe.isRunning)
    let ended = WorkProbe.end(live.reversed())
    jobNews = ended > 0 && ended == live.count ? tf(.jobForceQuitDone, ["job": name]) : notReached(name)
}

/// A button that reached none (or not all) of its job's processes.
func notReached(_ job: String) -> String { tf(.jobNotReached, ["app": ThisApp.name, "job": job]) }

/// Start an order / Add to order / Add now.
func addDrawnJob(_ index: Int) {
    guard index < drawnJobs.count else { return }
    let item = drawnJobs[index]
    guard let place = jobControl.add(item.key, now: Date(), reading: laptopRoom(jobItems ?? [])) else { return }
    let name = jobControl.order.entries[place - 1].name
    // "Waits as #2" only when it waits: a job the laptop had room for runs at once and its card row says "running"
    // (the Mac's note says "waits" for a job that runs, seen 2026-11-28).
    jobNews = jobControl.order.isRunning(item.key) ? (place == 1 ? tf(.orderFirstNoteWindows, ["job": name]) : nil)
        : tf(.orderWaitsAs, ["job": name, "place": numberText(place)])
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
    jobControl.move(drawnOrderKeys[index], by: offset, now: Date(), reading: laptopRoom(jobItems ?? []))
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
    jobNews = tf(.orderCleared, ["app": ThisApp.name])
    repaintJobs()
}

// MARK: - Steinra's own life

/// Windows' calls for `WinJobs`; what Steinra paused or slowed is written down as it changes, so a crash leaves a list
/// the next start undoes (`recoverJobs`). Used on the one UI thread only, as every global here (State.swift).
nonisolated(unsafe) let windowsHands = JobHands(pause: WorkProbe.pause, resume: WorkProbe.resume, slow: WorkProbe.slow, unslow: WorkProbe.unslow,
                            save: { held, slowed in
                                JobsFile.held.save(held)
                                JobsFile.slowed.save(slowed)
                            })

/// `%LOCALAPPDATA%\Steinra\held.json` and `slowed.json`, the Mac's Application Support files of the same names.
/// Game mode's `game.json` (T114) is there only while game mode is on (`saveGameMode`).
/// Game mode's saved choice, `gamer.json` (T115, the Mac's name), stays until the owner saves another.
/// `kept.json`: the owner's pauses a back-soon close left paused (T174), read and emptied by the next start.
enum JobsFile: String {
    case held, slowed, game, gamer, kept

    var url: URL? { Settings.folder.map { URL(fileURLWithPath: $0).appendingPathComponent(rawValue + ".json") } }

    func save<T: Encodable>(_ value: T) {
        guard let url, let data = try? JSONEncoder().encode(value) else { return }
        if let folder = Settings.folder { _ = withWide(folder) { CreateDirectoryW($0, nil) } }
        // Not written: the next start after a crash cannot wake what was paused - nothing else is lost.
        try? data.write(to: url, options: .atomic)
    }

    func load<T: Decodable>(_ type: T.Type) -> T? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

/// At start: Steinra may have died (a crash, End task) holding jobs paused or slowed. Wake and speed them up; the
/// start-time check skips any pid a new process took meanwhile. The owner's pauses a back-soon close kept (T174) stay
/// paused and are his again on My jobs.
func recoverJobs() {
    let held = JobsFile.held.load([JobKey].self) ?? []
    let slowed = JobsFile.slowed.load([SlowedProcess].self) ?? []
    let kept = JobsFile.kept.load([KeptPause].self) ?? []
    guard !held.isEmpty || !slowed.isEmpty || !kept.isEmpty else { return }
    // Emptied before they are taken up: a crash from here on finds them only on held.json, which wakes them.
    if !kept.isEmpty { JobsFile.kept.save([KeptPause]()) }
    let recovery = KeptPause.recovery(held: held, kept: kept)
    WorkProbe.resume(recovery.wake)
    WorkProbe.unslow(slowed)
    JobsFile.slowed.save([SlowedProcess]())
    // Taking them up writes held.json with only their processes (and slowed.json empty).
    if recovery.adopt.isEmpty { JobsFile.held.save([JobKey]()) } else { jobControl.adopt(recovery.adopt, at: Date()) }
}
