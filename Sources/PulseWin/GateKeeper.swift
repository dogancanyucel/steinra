// Steinra's side of the gate on Windows (T51 part 4; owner 2026-11-28: all four parts of the Mac's My jobs, the gate
// for laptop agents last), the Mac's GateKeeper: on the strip's timer it drops requests whose `steinra.exe` is gone,
// starts the first waiting job when the laptop's GPU and memory are enough (`Gate`, the Mac's rule), and publishes
// the state `steinra status` reads. The conductor eases the gate's jobs off under red memory with every other job.
// The files are PulseGateKit's, shared with the Mac.
import Foundation
import PulseCore
import PulseGateKit
import PulseText
import PulseWinProbes
import WinSDK

let gateFiles = GateFiles()
/// The last state published, for My jobs; nil until the first look.
nonisolated(unsafe) var gateState: GateState?
/// The owner's Cancels on waiting jobs; their rows leave the page at once.
nonisolated(unsafe) var gateCancels = GateCancels()
nonisolated(unsafe) var gateLookedAt = Date.distantPast
nonisolated(unsafe) var gatePrunedAt = Date.distantPast
/// The Mac looks every 5 s (`Monitor.historyStep`); here every other 2 s tick. The state is stale after 20 s.
let gatePace: TimeInterval = 3.5
/// While a job waits, the process list is read again once it is older than this: whether a render runs sets the GPU
/// limit (T37), and only the list tells.
let gateRenderReadAge: TimeInterval = 4

/// Who holds the GPU, read only while a GPU job has waited long for it (T103, the Mac's T82).
nonisolated(unsafe) let gateGPUWatch = WinGPUHolderWatch()
/// T117 (the Mac's T95): running jobs asked without --gpu that were seen using the GPU; GPU jobs while they run.
nonisolated(unsafe) var gateGPUSeen: Set<String> = []
/// T44 on Windows: the timed jobs already told; each new one is told once as a toast, as the Mac's notification. Its
/// first look only learns the ones already set: the client writes a request only after that look (`ensureRunning`).
nonisolated(unsafe) var gateTimedNotices = TimedNotices()
/// T133: the first's approach to its start, handed from look to look, and the long memory waits already told.
nonisolated(unsafe) var gateNearLine: Gate.NearLine?
nonisolated(unsafe) var gateMemoryWaitNotices = MemoryWaitNotices()

/// One look, on the strip's timer. Unknown is never room: an unread laptop holds every job.
func lookAtGate(now: Date = Date()) {
    guard now.timeIntervalSince(gateLookedAt) >= gatePace else { return }
    gateLookedAt = now
    if gateState?.waitsForRoom == true, jobReadAt.map({ now.timeIntervalSince($0) >= gateRenderReadAge }) ?? true { readJobs() }
    let reading = laptopRoom(jobItems ?? []).map { r in
        var r = r
        // No process list read yet: the stricter GPU limit holds (the Mac's `renderRunning ?? true`).
        if jobItems == nil { r.renderRunning = true }
        return r
    } ?? GateReading(availableRAM: nil, pressure: .unknown, gpuBusy: nil)
    if now.timeIntervalSince(gatePrunedAt) > 3600 {
        gatePrunedAt = now
        gateFiles.pruneDone(now: now)
    }
    let paused = Set((gateState?.running ?? []).filter { j in
        guard let pid = j.pid else { return false }
        return (jobItems ?? []).contains { $0.pid == pid && jobControl.isPaused($0.key) }
    }.map(\.id))
    gateCancels.lookStarted()
    let look = GateDesk.look(files: gateFiles, reading: reading, now: now, paused: paused, cancelled: gateCancels.ids,
                             gpuHolders: { gateGPUWatch.holders(now: now) }, gpuSeen: gateGPUSeen, nearLine: gateNearLine,
                             gpuUse: { gateGPUUse($0, now: now) }, alive: WorkProbe.alive)
    gateGPUSeen = look.gpuSeen
    gateNearLine = look.nearLine
    let changed = gateState.map { !sameRows($0, look.state) } ?? true
    gateState = look.state
    gateCancels.lookApplied(asked: look.asked)
    for job in gateTimedNotices.toTell(look.timed) { raise(TimedNotices.alert(job, now: now)) }
    for alert in gateMemoryWaitNotices.toTell(look.state.waiting, now: now) { raise(alert) }
    jobControl.gateLoading = look.running.filter { now.timeIntervalSince($0.grantedAt) < Gate.warmup }
        .map { Gate.Loading(need: $0.request.need, gpu: $0.onGPU) }
    sendGateCancels(gateCancels.lookFinished())
    // A job just granted shows as a row at the next read; a new waiting row or a new reason shows now.
    if changed || !look.granted.isEmpty, currentPage == .jobs, let mainWindow, IsWindowVisible(mainWindow) {
        if !look.granted.isEmpty { readJobs() }
        InvalidateRect(mainWindow, nil, false)
    }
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
    a.waiting.map { [$0.id, "\($0.place)", GateWords.reason($0.wait) ?? ""] } == b.waiting.map { [$0.id, "\($0.place)", GateWords.reason($0.wait) ?? ""] }
        && a.running.map(\.id) == b.running.map(\.id)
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

/// My jobs' Cancel on a waiting job: it leaves the line and its agent is told the owner cancelled it.
func cancelGateJob(_ index: Int) {
    // The demo's waiting row is made up: its Cancel would reach the real job drawn nowhere at the same place.
    guard !demoJobsShown else { return }
    // The rows as drawn (T166), and only one still waiting: a granted job is no longer the owner's to cancel here.
    let waiting = drawnGateWaiting
    guard index < waiting.count, shownGateWaiting.contains(where: { $0.id == waiting[index].id }) else { return }
    sendGateCancels(gateCancels.ask(.init(id: waiting[index].id, name: waiting[index].name)))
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
            jobNews = tf(.gateCancelled, ["job": job.name])
        case .alreadyStarted:
            gateCancels.undo(job.id)
            jobNews = tf(.gateCancelTooLate, ["job": job.name])
        }
    }
}
