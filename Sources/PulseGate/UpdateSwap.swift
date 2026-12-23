import Darwin
import Foundation
import os
import PulseCore
import PulseProbes

/// `steinra update-swap --pid PID [--show | --no-dock]` (T204): started by Steinra from its own bundle, in its own session, just before it closes
/// for an update. It puts the new copy in the old one's place and the old one back when the new one does not run
/// (`UpdateInstall.swap`). Not in the usage text: Steinra starts it, not an agent.
enum UpdateSwap {
    static func run(_ arguments: [String]) -> Int32 {
        guard (2...3).contains(arguments.count), arguments[0] == "--pid", let pid = Int32(arguments[1]), pid > 1,
              let opening = [nil: [], "--show": ["--open", "settings"], UpdateInstall.noDock: [UpdateInstall.noDock]][arguments.dropFirst(2).first], let app = OwnApp.url else { return 64 }
        // After his press the Settings page he pressed it on comes back; by itself Steinra opens as quietly as at login.
        let show = arguments.last == "--show"
        let files = GateFiles(), program = app.path + "/Contents/MacOS/" + ThisApp.name
        // While Steinra still runs: it closes only once this helper has said that it can do its part.
        guard UpdateInstall.readsBoth(app) else { return 1 }
        HelperProcess.sayReady()
        func running() -> [JobKey] { (ProcessProbe.shared.read(includeUnreadable: true) ?? []).filter { $0.path == program }.map(JobKey.init) }
        var before: Date?
        let outcome = UpdateInstall.swap(app, opening: opening, .init(
            closed: {
                // His own Quit in that moment stays one: nothing is exchanged, and nothing opened again (T233).
                guard KeepUp.waitForExit(pid, seconds: 60), files.state()?.closedBy != .owner else { return false }
                before = files.state()?.time
                return true
            },
            // One that does not close in ten minutes was refused the close, and goes on.
            closedLate: { KeepUp.waitForExit(pid, seconds: 600) && files.state()?.closedBy == .backSoon && running().isEmpty },
            open: { open($0, $1, quietly: !show) },
            runs: {
                var trial = UpdateTrial(before: before)
                while true {
                    sleep(1)
                    if let verdict = trial.second(state: files.state(), alive: !running().isEmpty) { return verdict == .runs }
                    if trial.mayOpenAgain { open(app, opening, quietly: !show) }
                }
            },
            end: { _ in
                // Asked first: one that can still answer writes down his paused jobs before it goes.
                for (ask, tenths) in [(ProcessControl.Action.stop, 30), (.forceQuit, 50)] {
                    ProcessControl.send(ask, to: running())
                    for _ in 0..<tenths where !running().isEmpty { usleep(100_000) }
                }
            }))
        // Its output goes nowhere: the log is where an update is seen (CLAUDE.md, Seeing production).
        Logger(subsystem: ThisApp.bundleID, category: "updates").notice("update: \(outcome.rawValue, privacy: .public)")
        return outcome == .updated ? 0 : 1
    }

    /// Right after a close `open` can fail (-600), so it is asked again.
    private static func open(_ app: URL, _ arguments: [String], quietly: Bool) {
        let words = (quietly ? ["-g"] : []) + [app.path] + (arguments.isEmpty ? [] : ["--args"] + arguments)
        for _ in 0..<5 {
            if Subprocess.run("/usr/bin/open", words, timeout: 10).succeeded { return }
            sleep(1)
        }
    }
}
