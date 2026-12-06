import Foundation

/// T90-Mac: whether a Steinra that ended is opened again (owner 2026-12-05, DECISIONS: one behaviour with Windows, whose
/// `RegisterApplicationRestart` brings back a crashed or hung Steinra). Judged by `steinra keep-up`, the small watcher
/// each Steinra starts beside itself, once Steinra's process has ended.
///
/// Only a crash macOS reported: a quit wrote who closed Steinra (`GateState.closedBy`), and a kill writes nothing and
/// leaves no crash report — Activity Monitor's Force Quit, `kill -9` — so the owner's own force quit is never undone.
/// A job still waiting at the gate opens Steinra after a kill by itself (`Gate.whileStale`).
public enum CrashRestart {
    /// Windows restarts only a process that ran 60 s, so a Steinra that dies at once is not started for ever; the same
    /// here, which also leaves alone a selftest run that ends with `exit()`.
    public static let minimumRun: TimeInterval = 60
    /// ReportCrash writes the report a moment after the process is gone: how long the watcher looks for it.
    public static let reportWait: TimeInterval = 20
    /// A Steinra that crashes every few minutes is opened again at most `maxInWindow` times in `window`.
    public static let window: TimeInterval = 600
    public static let maxInWindow = 3

    /// `crashes` are the times of the app's crash reports macOS wrote (`Crashes.Record.date`, part `.app`).
    public static func reopens(closedBy: GateState.ClosedBy?, started: Date, ended: Date, crashes: [Date]) -> Bool {
        guard closedBy == nil, ended.timeIntervalSince(started) >= minimumRun else { return false }
        // The report's time is the crash's, a moment before the watcher saw the process end.
        guard crashes.contains(where: { $0 >= started && $0 <= ended + 5 }) else { return false }
        return crashes.filter { $0 > ended - window && $0 <= ended + 5 }.count <= maxInWindow
    }
}
