// The sound when a job of My jobs has ended (T300, the Mac's T292; owner, 2026-12-24: a sound when a job ends, on every card), with the window closed too. Which end is heard is `JobEnds`,
// shared with the Mac; how Windows tells of one, `ProcessEnds`. The strip's 2 s timer asks, so a sound comes two seconds late at most and wakes the processor for nothing.
import Foundation
import PulseCore
import PulseGateKit
import PulseStore
import PulseText
import PulseWinProbes
import WinSDK

/// His choice in Settings.
var jobSound: JobSound { Settings.read(JobSound.key).flatMap(JobSound.init) ?? .standard }

struct JobBell {
    var ends = JobEnds()
    let watched = ProcessEnds()
    /// What Windows has said has ended and the last list of processes still held.
    var gone: Set<JobKey> = []
    /// The gate's names of the jobs of the last look, by which its record says how one ended.
    var requests: [JobKey: String] = [:]
    /// Since when one has ended whose record is not there yet: asked again at each tick, for `JobEnds.together` at most.
    var owedSince: Date?
}
nonisolated(unsafe) var jobBell = JobBell()

/// The strip's timer: whether a job has ended since the last list, or the list is so old that a new job could end before anybody knew it.
func bellWantsList(now: Date) -> Bool {
    guard !measuringCopy, let pace = jobSound.pace else { return false }
    let ended = jobBell.watched.ended
    jobBell.gone.formUnion(ended)
    return !ended.isEmpty || jobBell.owedSince != nil || !(jobReadAt?.isWithin(pace, of: now) ?? false)
}

/// One look, with the list of processes just read: the page's renders and commands, but no editor he opened and no agent he talks to, which end by his own hand.
func hearJobs(now: Date) {
    guard !measuringCopy, let shortest = jobSound.shortest else {
        if !jobBell.watched.watched.isEmpty || jobBell.ends != JobEnds() { jobBell = JobBell() }
        return
    }
    let atGate = Dictionary((gateState?.running ?? []).compactMap { j in j.pid.map { ($0, j.id) } }, uniquingKeysWith: { a, _ in a })
    let jobs = (jobItems ?? []).filter { $0.kind.joinsOrder && !$0.isOwnersEditor && !$0.isOpenEditor && !$0.isTalk }.map {
        JobEnds.Job(key: $0.key, pids: Set(jobControl.members(of: $0.key).map(\.pid) + [$0.pid]), isLeftBehind: $0.isLeftBehind, request: atGate[$0.pid])
    }
    let known = jobBell.requests, here = Set(jobs.map(\.key)), waitsNoMore = jobBell.owedSince.map { !$0.isWithin(JobEnds.together, of: now) } ?? false
    /// Asked of a job that ended: cancelled by its agent, or by Ctrl+C, it is no job that is done.
    func record(_ key: JobKey) -> GateFiles.Done? { known[key].flatMap(gateFiles.done) }
    let ended = jobBell.ends.look(jobs, living: jobControl.living, gone: jobBell.gone, shortest: shortest, now: now,
                                  isTold: { job in waitsNoMore || job.request.map { gateFiles.done($0) != nil || gateFiles.request($0) == nil } ?? true },
                                  isStopped: { key in jobsAsked[key] != nil || record(key).map { $0.stopped == true || $0.byOwner == true || $0.waitEnd != nil } ?? false })
    jobBell.gone.formIntersection(jobControl.living)
    jobBell.watched.watch(here.subtracting(jobBell.gone))
    jobBell.owedSince = known.keys.contains { !here.contains($0) && jobBell.ends.knows($0) } ? jobBell.owedSince ?? now : nil
    // One whose end is judged at the next look keeps its name for it.
    jobBell.requests = known.filter { jobBell.ends.knows($0.key) }.merging(jobs.compactMap { job in job.request.map { (job.key, $0) } }) { _, new in new }
    if !ended.isEmpty { ringJobBell() }
}

/// Windows' own "Chimes" of its Media folder, on the slider of the system's sounds: 0.1 MB of Steinra's and 14 ms the first time, 0.1 ms from then on (2026-12-25). His choice in
/// Steinra, so it does not hang on Windows' sound scheme too; a Windows without the file gives its own beep.
func ringJobBell() {
    let flags = DWORD(SND_ASYNC) | DWORD(SND_FILENAME) | DWORD(SND_NODEFAULT) | DWORD(SND_SYSTEM)
    if !withWide(windowsFolder + "\\Media\\chimes.wav", { PlaySoundW($0, nil, flags) }) { MessageBeep(UINT(MB_OK)) }
}

/// Settings: the sound itself with his choice, so that he knows it when it comes.
func pickJobSound(_ index: Int) {
    let choices = JobSound.allCases
    guard choices.indices.contains(index) else { return }
    Settings.write(JobSound.key, choices[index].rawValue)
    if choices[index] != .off { ringJobBell() }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// Settings' card: the choice in force on the accent's wash, as many beside each other as every one of them has room for.
func drawJobSoundCard(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let inner = w - 32, title = t(.settingsJobSound), note = t(.settingsJobSoundNote), picked = jobSound
    let choices = JobSound.allCases, names = choices.map(\.title), gap = 8.0, cellH = 28.0
    let widest = (names.map { p.width($0, 12, FW_SEMIBOLD) }.max() ?? 0) + 24 + 4
    let columns = [4, 2].first { (inner - Double($0 - 1) * gap) / Double($0) >= widest } ?? 1
    let cellW = (inner - Double(columns - 1) * gap) / Double(columns), lines = (choices.count + columns - 1) / columns
    let titleH = max(20, wrappedHeight(p.context, title, p.f(13, FW_SEMIBOLD), width: inner * p.k) / p.k), noteH = wrappedHeight(p.context, note, p.f(11, FW_NORMAL), width: inner * p.k) / p.k
    let gridH = Double(lines) * (cellH + 6) - 6, h = 14 + titleH + 10 + gridH + 10 + noteH + 14, card = p.box(x, y, w, h), shows = p.isVisible(card)
    if shows {
        p.card(card)
        drawWrapped(p.context, title, p.f(13, FW_SEMIBOLD), p.box(x + 16, y + 14, inner, titleH), Ink.white)
    }
    let top = y + 14 + titleH + 10
    for (index, choice) in choices.enumerated() {
        let on = choice == picked, name = names[index]
        let b = p.box(x + 16 + Double(index % columns) * (cellW + gap), top + Double(index / columns) * (cellH + 6), cellW, cellH)
        if p.isVisible(b) { p.choice(name, b, on: on) }
        parts.append(Drawn(box: b, target: .jobSound(index)) { [title, name, t(on ? .commonSelected : .commonNotSelected)].joined(separator: ", ") })
    }
    if shows { p.wrapped(note, x: x + 16, y: top + gridH + 10, w: inner, 11, FW_NORMAL, Ink.dim) }
    parts.append(Drawn(box: p.box(x + 16, top + gridH + 10, inner, noteH), target: .message) { note })
    return y + h
}
