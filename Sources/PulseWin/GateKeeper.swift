// Steinra's side of the gate on Windows (T51 part 4; owner 2026-11-28: all four parts of the Mac's My jobs, the gate
// for laptop agents last), the Mac's GateKeeper: on the strip's timer it drops requests whose `steinra.exe` is gone,
// starts the first waiting job when the laptop's GPU and memory are enough (`Gate`, the Mac's rule), and publishes
// the state `steinra status` reads. The conductor eases the gate's jobs off under red memory with every other job.
// The files are PulseGateKit's, shared with the Mac.
import Foundation
import PulseCore
import PulseGateKit
import PulseStore
import PulseText
import PulseWinProbes
import WinSDK

let gateFiles = GateFiles()
/// This Steinra, by which a `steinra run` that finds the state old tells one that is slow from one that is gone (the Mac's T343): asked meanwhile, a job was refused, or his window opened.
let gateApp = WorkProbe.key(Int32(bitPattern: GetCurrentProcessId()))
/// The last state published, for My jobs; nil until the first look.
nonisolated(unsafe) var gateState: GateState?
/// The owner's Cancels on waiting jobs; their rows leave the page at once.
nonisolated(unsafe) var gateCancels = GateCancels()
nonisolated(unsafe) var gateLookedAt = Date.distantPast
nonisolated(unsafe) var gatePrunedAt = Date.distantPast
/// The requests there were at the last look, those it could not read included: one of them is not new to the next, or a file that never
/// decodes had the process list read at every look for good (T217, the Mac's T207).
nonisolated(unsafe) var gateLooked: Set<String> = []
/// The Mac looks every 5 s (`Monitor.historyStep`); here every other 2 s tick. The state is stale after 20 s.
let gatePace: TimeInterval = 3.5
/// While a job waits, the process list is read again once it is older than this: whether a render runs sets the GPU
/// limit (T37), and only the list tells.
let gateRenderReadAge: TimeInterval = 4

/// Who holds the GPU, read only while a GPU job has waited long for it (T103, the Mac's T82).
nonisolated(unsafe) let gateGPUWatch = WinGPUHolderWatch()
/// T117 (the Mac's T95): running jobs asked without --gpu that were seen using the GPU; GPU jobs while they run.
nonisolated(unsafe) var gateGPUSeen: Set<String> = []
/// T44 on Windows: the timed jobs already told; each new one is told once as a toast, as the Mac's notification. nil until the first
/// look, which reads the last state of the Steinra before this one: a job set while Steinra was away for an update is told (T205).
nonisolated(unsafe) var gateTimedNotices: TimedNotices?
/// T133: the first's approach to its start, handed from look to look, and the long memory waits already told.
nonisolated(unsafe) var gateNearLine: Gate.NearLine?
nonisolated(unsafe) var gateMemoryWaitNotices = MemoryWaitNotices()

/// Since when a job of the first project waits on a hot laptop with the others slowed: after `Gate.First.heatWait` it starts all the same.
nonisolated(unsafe) var gateFirstHeatSince: Date?
/// first.json was read: the first look takes up what the Steinra before this one kept.
nonisolated(unsafe) var gateFirstRead = false

/// The most memory each running job has held, by its own process (T318, the Mac's T271 and T316): what one has not taken yet of what it is known to come to is kept for it.
nonisolated(unsafe) private var gateMost: [Int32: UInt64] = [:]
private func countGateMemory() {
    // Before the first look by what the Steinra before this one wrote: nothing was kept for a job that ran on beside its restart.
    let pids = ((gateState ?? gateFiles.state())?.running ?? []).compactMap(\.pid), now = WorkProbe.inMemory(gateJobs: pids)
    gateMost = Dictionary(pids.compactMap { pid in [gateMost[pid], now[pid]].compactMap { $0 }.max().map { (pid, $0) } }, uniquingKeysWith: { a, _ in a })
}

/// The graphics card's own memory, and what each running job holds of it now and has held at the most, by the job's own process (T357). Read only while a job of the gate's runs: with none
/// on the card nobody waits for it.
nonisolated(unsafe) private let gateCardWatch = WinCardWatch()
nonisolated(unsafe) private var gateCard: (memory: CardMemory?, jobs: [Int32: CardMemory.Use]) = (nil, [:])
private func countGateCard() {
    let running = (gateState ?? gateFiles.state())?.running ?? [], read = running.isEmpty ? nil : gateCardWatch.read()
    gateCard.memory = read?.memory
    gateCard.jobs = Dictionary(running.compactMap { job in
        guard let pid = job.pid else { return nil }
        // The Steinra before this one counted too: what it saw stands in the state it left.
        let most = max(gateCard.jobs[pid]?.most ?? 0, job.mostCard ?? 0)
        guard let read else { return (pid, CardMemory.Use(now: 0, most: most)) }
        let now = read.held(by: (WorkProbe.gateJobMembers(pid) ?? jobControl.gateMembers[pid] ?? []).union([pid]))
        return (pid, CardMemory.Use(now: now, most: max(most, now)))
    }, uniquingKeysWith: { a, _ in a })
}

/// What the gate's running jobs used of the processor over the last minute (T269, as on the Mac): while it is full a job waits for one of them that works on it.
nonisolated(unsafe) var gateRecentUse = Gate.RecentUse()

/// That use by the last read, in percent of a core, by the job's own process: its job object's own account (T277), without one its row and the rows of what runs in it. Left out: one no
/// two reads tell of yet.
private func gateProcessorUse() -> [Int32: Double] {
    var use: [Int32: Double] = [:]
    for pid in (gateState?.running ?? []).compactMap(\.pid) {
        let own = jobControl.gateMembers[pid, default: []].union([pid])
        let known = (jobItems ?? []).filter { own.contains($0.pid) }.compactMap(\.cpuPercent)
        if let used = jobGateUse.whole[pid] ?? (known.isEmpty ? nil : known.reduce(0, +)) { use[pid] = used }
    }
    return use
}

/// How long the gate's jobs work and what the earlier ones took, by which My jobs says when one ends (T229, the Mac's T226).
nonisolated(unsafe) var gateBook = GateBook()
/// `job-runs.jsonl` beside Steinra's other files: an actor, so neither its reading nor its writing runs on the UI thread.
let jobLedger: JobLedger? = Settings.folder.map { JobLedger(base: URL(fileURLWithPath: $0, isDirectory: true)) }
private let pastInbox = NewestInbox<PastRuns?>()
nonisolated(unsafe) private var pastAsked = false

/// The ledger is read at the first look; what it said is taken up by the first look after that, which asks again when it could not be read.
private func readPastRuns() {
    if let read = pastInbox.take() { pastAsked = !gateBook.take(read.answer) }
    guard !pastAsked, let jobLedger else { return }
    pastAsked = true
    Task { pastInbox.put(0, await jobLedger.pastIfRead()) }
}

/// The project he put first (T218, the Mac's T209), by his press in My jobs only. - folder: the project's own; nil ends it.
func putProjectFirst(_ folder: String?) {
    // His Steinra's to do: a copy shows what that one has.
    guard !measuringCopy else { return }
    gateFirstRead = true
    let project = folder.map { FirstProject(folder: $0, now: Date()) }
    jobControl.putFirst(project)
    gateFirstHeatSince = nil
    saveFirst()
    // The others are slowed at the next look, seconds from now; the gate's line is judged by it there too.
    gateLookedAt = .distantPast
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// first.json could not be written: tried again at the next look, or a project he had ended came back with the next Steinra.
nonisolated(unsafe) var gateFirstUnsaved = false
private func saveFirst() { gateFirstUnsaved = JobsFile.first.save(jobControl.first.map { [$0] } ?? []) != nil }

/// The first project as the card shows it; in a measuring copy the one his Steinra published.
var shownFirst: FirstProject? {
    guard measuringCopy else { return jobControl.first }
    return gateState.flatMap { s in s.firstProject.flatMap { f in s.firstUntil.map { FirstProject(folder: f, now: $0 - FirstProject.lasts) } } }
}

/// One look, on the strip's timer. Unknown is never room: an unread laptop holds every job. Every "how long ago" here
/// holds for a clock set back too (`Date.isWithin`): the last look then lay ahead of now, and the gate looked at nothing,
/// so no waiting job started, until the clock was back where it was (T210, the Mac's T196).
func lookAtGate(now: Date = Date()) {
    guard !gateLookedAt.isWithin(gatePace, of: now) else { return }
    gateLookedAt = now
    var timedNotices = gateTimedNotices ?? TimedNotices(last: gateFiles.state())
    if !gateFirstRead {
        gateFirstRead = true
        jobControl.putFirst(JobsFile.first.load(fresh: [FirstProject]()).first { $0.isOn(at: now) })
    }
    if let first = jobControl.first, !first.isOn(at: now) { putProjectFirst(nil) }
    if gateFirstUnsaved { saveFirst() }
    // With My jobs closed the last list may be hours old: a job somebody else had stopped then was told as PAUSED to every `steinra
    // status` while it ran again (T205).
    let readsOld = jobReadAt.map { !$0.isWithin(gateRenderReadAge, of: now) } ?? true
    if readsOld, gateState?.wantsFreshList(asked: gateFiles.listedRequests().subtracting(gateLooked), now: now) ?? true { readJobs() }
    // A list that could not be read now says nothing of now.
    let isFresh = jobReadAt.map { $0.isWithin(gateRenderReadAge, of: Date()) } ?? false
    let makers = isFresh ? jobHeatMakers : []
    var reading = laptopRoom(jobItems ?? []).map { r in
        var r = r
        // No process list read yet: the stricter GPU limit holds (the Mac's `renderRunning ?? true`).
        if jobItems == nil { r.renderRunning = true }
        return r
    } ?? GateReading(availableRAM: nil, pressure: .unknown, gpuBusy: nil)
    pruneGate(now: now)
    if let jobReadAt { gateRecentUse.take(gateProcessorUse(), at: jobReadAt) }
    countGateMemory()
    countGateCard()
    reading.card = gateCard.memory
    let paused = Set((gateState?.running ?? []).filter { j in
        guard let pid = j.pid else { return false }
        return (jobItems ?? []).contains { $0.pid == pid && jobControl.isPaused($0.key) }
    }.map(\.id))
    gateCancels.lookStarted()
    let first = jobControl.first, ignoresHeat = gateFirstHeatSince.map { !$0.isWithin(Gate.First.heatWait, of: now) } ?? false, order = jobControl.gatePlaces
    let look = GateDesk.look(files: gateFiles, reading: reading, now: now, paused: paused, cancelled: gateCancels.ids,
                             gpuHolders: { gateGPUWatch.holders(now: now) }, heatMakers: { makers }, gpuSeen: gateGPUSeen, nearLine: gateNearLine,
                             first: first, ignoresHeat: ignoresHeat,
                             place: { jobControl.place(of: $0) },
                             gpuUse: { gateGPUUse($0, now: now) },
                             cpuOf: { gateRecentUse.most($0) }, runs: { gateBook.past?.of($0.name, in: $0.folder) ?? [] }, worked: { gateBook.worked($0) },
                             held: { r in gateBook.held(r, runs: gateState?.running.contains { $0.id == r.id } ?? false) },
                             mostOf: { gateMost[$0] }, took: { gateBook.took($0) },
                             placed: order.placed, behind: order.behind, pressed: order.pressed, spilled: pageFileWatch.grown, holds: jobControl.holds(),
                             outside: { isFresh ? jobControl.outside() : [] }, app: gateApp,
                             crash: systemCrash, onCard: { gateCard.jobs[$0] }, card: { gateBook.onCard($0) }, alive: WorkProbe.alive)
    gateGPUSeen = look.gpuSeen
    gateNearLine = look.nearLine
    let changed = gateState.map { !sameRows($0, look.state) } ?? true
    gateState = look.state
    (jobControl.gate, jobControl.gateStuck) = (look.state, look.stuck)
    gateLooked = look.asked
    readPastRuns()
    let ended = gateBook.look(look.state.running, now: now, done: gateFiles.done)
    if !ended.isEmpty, let jobLedger { Task { for run in ended { await jobLedger.append(run) } } }
    tellJobEnds(ended)
    gateCancels.lookApplied(asked: look.asked)
    for job in timedNotices.toTell(look.timed) { raise(TimedNotices.alert(job, now: now)) }
    gateTimedNotices = timedNotices
    for alert in gateMemoryWaitNotices.toTell(look.state.waiting, now: now) { raise(alert) }
    jobControl.gateLoading = Gate.loading(look.running, now: now)
    sendGateCancels(gateCancels.lookFinished())
    let yielded = first != nil && yieldToFirst(look, now: now)
    // Counted from the look that slowed the others, for as long as the laptop stays hot: 30 s each time would hold it again and again.
    if !look.firstHasWork || !Heat.isHot(reading.hottestSoC) { gateFirstHeatSince = nil }
    else if gateFirstHeatSince == nil, look.firstWaitsForHeat { gateFirstHeatSince = now }
    // A job just granted shows as a row at the next read, and one that waits since now is named by it; a new waiting row or a new reason shows now.
    if changed || yielded || !look.granted.isEmpty, currentPage == .jobs, let mainWindow, IsWindowVisible(mainWindow) {
        if !look.granted.isEmpty || look.state.waiting.contains(where: { $0.client.map { jobOwners[$0] == nil } ?? false }) { readJobs() }
        InvalidateRect(mainWindow, nil, false)
    }
}

/// The first look, as soon as the strip stands (T262): it came with the first tick, two seconds after all the rest of the start, and an agent that asked
/// meanwhile was told that no Steinra runs. The GPU is not known yet, which holds every job that wants it: the first tick looks again.
func lookAtGateAtStart() {
    lookAtGate()
    gateLookedAt = .distantPast
}

/// The records of a week ago go once an hour, on a worker: the dates of all there are, 1,916 on 2026-12-24, were read on the window's thread, each hour and
/// before the first look had said that Steinra runs (T262).
private func pruneGate(now: Date) {
    guard !gatePrunedAt.isWithin(3600, of: now) else { return }
    gatePrunedAt = now
    Thread { gateFiles.pruneDone(now: now) }.start()
}

/// The others make room for the project he put first, on a list a few seconds old at most while there is something to slow or give back.
private func yieldToFirst(_ look: GateDesk.Look, now: Date) -> Bool {
    // The idle pace stays well under `ActiveWork.maxInterval`: a list read later than that knows no CPU.
    let atMost: TimeInterval = look.firstHasWork || !jobControl.behindFirst.isEmpty ? gateRenderReadAge : 9
    if jobReadAt.map({ !$0.isWithin(atMost, of: Date()) }) ?? true { readJobs() }
    let folders = look.state.running.compactMap { j in j.pid.flatMap { pid in j.folder.map { (pid, $0) } } }
    return jobControl.yieldToFirst(gateWork: look.firstHasWork, gateFolders: Dictionary(folders, uniquingKeysWith: { a, _ in a }), now: now)
}

/// Which of these jobs (id -> the job's own process) have used `GPUUse.seenAfter` of GPU time, each GPU user traced up
/// through a fresh list of parents (a GPU user may have started since My jobs last read). No list from Windows sees
/// none: the gate keeps the limit it had, and the next look (3.5 s) asks again - a sticky "seen" on a failed read would
/// hold every later GPU job to 50 % until that job ends.
private func gateGPUUse(_ jobs: [String: Int32], now: Date) -> Set<String> {
    guard let processes = WorkProbe.links() else { return [] }
    // A GPU user whose Git Bash parent ended is still its job's, by the job object (T123).
    let parent = GateJobObject.parent(WinWork.parentPID(in: processes), members: gateMembers)
    return GPUUse.seen(jobs: jobs, reading: gateGPUWatch.reading(now: now), parent: parent)
}

/// The page shows names, places, reasons and running jobs; the state's time and numbers change on every look.
private func sameRows(_ a: GateState, _ b: GateState) -> Bool {
    func said(_ s: GateState) -> [[String]] {
        // With how soon it starts, in the minutes its row says (T315).
        s.waiting.map { w in [w.id, "\(w.place)", GateWords.reason(w.wait) ?? "", w.expectedAt.map { "\(Int(($0.timeIntervalSince(s.time) / 60).rounded(.up)))" } ?? ""] }
    }
    return said(a) == said(b)
        && a.running.map(\.id) == b.running.map(\.id)
}

/// A measuring copy's look (State.swift `measuringCopy`), at the gate's pace: the state the owner's Steinra published,
/// read only; no request is served, pruned or cancelled from here.
func readPublishedGate(now: Date = Date()) {
    guard !gateLookedAt.isWithin(gatePace, of: now) else { return }
    gateLookedAt = now
    gateState = gateFiles.state()
    readPastRuns()
    // For its page alone: his Steinra writes the lines.
    if let gateState { _ = gateBook.look(gateState.running, now: now, done: gateFiles.done) }
}

/// He ends these himself. A gate job among them has no whole run for the ledger, and its `steinra run` hears of it before the job is asked to close or ended, or its agent
/// takes that for a failure and starts the job again (T258).
/// - takeBack: none of them could be asked, and the job runs on.
func tellGateHeStops(_ processes: [JobKey], takeBack: Bool = false) {
    // Nor is its end heard, or that of the script around it (T300).
    if !takeBack { jobBell.ends.hush(at: Date()) }
    gateBook.endedByHim(processes.map(\.pid), takeBack: takeBack)
    gateFiles.markStopped(processes, at: takeBack ? nil : Date())
}

func tellGateHeStops(_ tree: [WinProcess], takeBack: Bool = false) {
    tellGateHeStops(tree.map { JobKey(pid: $0.pid, started: $0.started) }, takeBack: takeBack)
}

/// A program he closes on Free up memory: `steinra run -- game.exe` is one, and its job.
func tellGateHeStops(_ program: WinProgram, takeBack: Bool = false) {
    tellGateHeStops(program.pids.map { pid in JobKey(pid: Int32(bitPattern: pid), started: program.starts[pid].map { Date(timeIntervalSince1970: $0) }) }, takeBack: takeBack)
}

/// The gate's running jobs by their process's pid, so their rows say which job each is.
var gateNames: [Int32: String] {
    Dictionary((gateState?.running ?? []).compactMap { j in j.pid.map { ($0, j.name) } }, uniquingKeysWith: { a, _ in a })
}

/// The gate's running jobs by their process's pid -> the processes in their job objects (T123); a job whose object
/// cannot be opened (started by an older gate) is left to its parent chain.
var gateMembers: [Int32: Set<Int32>] {
    var out: [Int32: Set<Int32>] = [:]
    for pid in (gateState?.running ?? []).compactMap(\.pid) {
        if let members = WorkProbe.gateJobMembers(pid) { out[pid] = members }
    }
    return out
}

/// The gate's requests by their processes: the `steinra run` that asked and, once it runs, the job.
var gateAsked: [(client: Int32, job: Int32?)] {
    (gateState?.waiting ?? []).compactMap { w in w.client.map { ($0, nil) } } + (gateState?.running ?? []).compactMap { j in j.client.map { ($0, j.pid) } }
}

/// My jobs' Cancel on a waiting job: it leaves the line and its agent is told the owner cancelled it.
func cancelGateJob(_ index: Int) {
    // The demo's waiting row is made up: its Cancel would reach the real job drawn nowhere at the same place.
    guard !demoJobsShown else { return }
    // The rows as drawn (T166), and only one still waiting: a granted job is no longer the owner's to cancel here.
    guard let job = drawnGateWaiting[index], shownGateWaiting.contains(where: { $0.id == job.id }) else { return }
    sendGateCancels(gateCancels.ask(.init(id: job.id, name: job.name)))
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// The waiting rows the page shows: a Cancel's row leaves at once, not at the next look.
var shownGateWaiting: [GateState.Waiting] { (gateState?.waiting ?? []).filter { !gateCancels.ids.contains($0.id) } }

/// Windows has no SIGTERM: the client, polling every 0.5 s, reads the state that `GateDesk.cancel` publishes naming the
/// job cancelled, and leaves the line. That publish is the whole "signal", so it always reaches a living client.
private func sendGateCancels(_ jobs: [GateCancels.Job]) {
    guard !jobs.isEmpty else { return }
    let base = gateState ?? GateState(time: Date(), availableRAM: nil, pressure: .unknown, gpuBusy: nil, waiting: [], running: [])
    for job in jobs {
        let outcome = GateDesk.cancel(job.id, files: gateFiles, state: base, cancelled: gateCancels.ids,
                                      send: { $0 }, alive: WorkProbe.alive)
        switch outcome {
        // notStopped needs a signal that did not reach the client; the published state always does.
        case .cancelled, .gone, .notStopped:
            sayJobs(tf(.gateCancelled, ["job": job.name]))
        case .alreadyStarted:
            gateCancels.undo(job.id)
            sayJobs(tf(.gateCancelTooLate, ["job": job.name]))
        }
    }
}
