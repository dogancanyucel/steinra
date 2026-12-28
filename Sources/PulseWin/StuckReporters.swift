// Stuck crash reporters on Windows (T145, the Mac's 3af7e5bb): Unreal's CrashReportClient left spinning after the
// program it reports on ended. The minute walk (HistoryRecording.swift) reads this session's processes once a minute
// off the UI thread; `StuckWatch` judges them here, each process rings once for good, and Overview's "Why is it slow?"
// card names it with a Quit behind Windows' task dialog. Nothing is ever ended by itself (hard rule). The same for any
// program that has ended and goes round in its own exit (T343).
import Foundation
import PulseCore
import PulseStore
import PulseText
import PulseWinProbes
import WinSDK

nonisolated(unsafe) var stuckWatch = StuckWatch()
/// The reporters stuck at the last minute walk; kept between walks so the card does not blink.
nonisolated(unsafe) var stuckReporters: [StuckFinding] = []
/// Every stuck key in the alert log and every one rung since; nil until the log is read, and nothing rings before
/// then, so a restart never rings a process the log already holds.
nonisolated(unsafe) var rungStuck: Set<String>?
/// The card's Quit's answer, which stands on Overview until the walk after the next minute, and until another Quit's answer takes its place.
nonisolated(unsafe) var stuckNews: PageNews?

/// The alert log's stuck keys, read once at start on the store's task and handed to the UI thread.
final class RungInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var keys: Set<String>?
    func put(_ k: Set<String>) { lock.lock(); keys = k; lock.unlock() }
    func take() -> Set<String>? { lock.lock(); defer { lock.unlock() }; return keys }
}

let rungInbox = RungInbox()

/// At start: the log's stuck keys. Without a store (no LOCALAPPDATA) nothing is logged, so none is known.
func loadRungStuck() {
    guard let store = activityStore else { rungInbox.put([]); return }
    Task {
        let logged = await store.alerts()
        rungInbox.put(Set(logged.filter { $0.kind == .stuckReporter }.map(\.key)))
    }
}

/// One minute walk's processes, read at `at`: the reporters stuck now, and a notice for each new one.
func observeStuck(_ processes: [WinProcess], at: Date) {
    let before = stuckReporters
    stuckReporters = stuckWatch.observe(processes, at: at)
    if rungStuck == nil { rungStuck = rungInbox.take() }
    if var rung = rungStuck {
        for alert in StuckWatch.toRing(stuckReporters, rung: rung, now: at) {
            rung.insert(alert.key)
            raise(alert)
        }
        rungStuck = rung
    }
    var changed = before != stuckReporters
    if let news = stuckNews, news.isOver(isStopping: { _ in false }) {
        stuckNews = nil
        // Its own answer alone: with the time of one long gone the next answer here was wiped within the minute (T277).
        if pageMessagePage == .overview, pageMessage == news.text { (pageMessage, changed) = (nil, true) }
    }
    if changed, currentPage == .overview, let mainWindow, IsWindowVisible(mainWindow) {
        InvalidateRect(mainWindow, nil, false)
    }
}

/// The card's Quit: Windows' task dialog first; then only this pid with this start is ended. A reporter has no window
/// to ask, so ending it is the quit (the dialog's body says it loses only the unsent crash report; a program that has
/// ended has neither a window nor anything to lose; `taskkill` and Stop-Process leave it, `WorkProbe.end` does not).
func quitStuck(_ s: StuckFinding) {
    guard confirm(title: tf(.jobsQuitTitle, ["app": s.name]), body: StuckWords.body(percent: s.percent, since: s.since, hasEnded: s.hasEnded),
                  action: t(.commonQuit)) else { return }
    // Not ended: gone already (or its pid taken by a newer process) is what the owner wanted; still there means Windows
    // refused, said as Force Quit's refusal is said (FreeUpMemoryPage.swift).
    // No list from Windows is not "gone" (T108): it counts as still there.
    let running = { WorkProbe.links().map { $0.contains { JobKey(pid: $0.pid, started: $0.started) == s.process } } ?? true }
    if WorkProbe.end(s.process) || !running() {
        stuckReporters.removeAll { $0.process == s.process }
        pageMessage = tf(.quitDone, ["app": s.name])
    } else {
        pageMessage = tf(.quitStillOpen, ["app": s.name])
    }
    pageMessagePage = .overview
    stuckNews = pageMessage.map { PageNews($0) }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}
