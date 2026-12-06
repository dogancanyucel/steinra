import Darwin
import Foundation
import os
import PulseCore
import PulseProbes

/// `steinra keep-up --pid PID` (T90-Mac): started by Steinra beside itself in its own session, it sleeps until that
/// process ends, then opens Steinra again when `CrashRestart.reopens` says it crashed. Not in the usage text: Steinra
/// starts it, not an agent.
enum KeepUp {
    static func run(_ arguments: [String]) -> Int32 {
        guard arguments.count == 2, arguments[0] == "--pid", let pid = Int32(arguments[1]), pid > 1 else { return 64 }
        // Gone before the watch began: whatever ended it, the next Steinra starts its own watcher.
        guard let started = ProcessProbe.started(pid) else { return 0 }
        waitForExit(pid)
        let ended = Date()
        let closedBy = GateFiles().state()?.closedBy
        // A quit or a short run needs no report: answered without looking.
        guard closedBy == nil, ended.timeIntervalSince(started) >= CrashRestart.minimumRun else { return 0 }
        let deadline = ended + CrashRestart.reportWait
        while Date() < deadline {
            let crashes = (CrashProbe.found(in: CrashProbe.folders()) ?? []).filter { $0.part == .app }.map(\.date)
            if CrashRestart.reopens(closedBy: closedBy, started: started, ended: ended, crashes: crashes) {
                // Its output goes nowhere: the log is where a crash restart is seen (CLAUDE.md, Seeing production).
                Logger(subsystem: ThisApp.bundleID, category: "gate").notice("gate: Steinra crashed; opening it again")
                _ = Subprocess.run("/usr/bin/open", ["-g", "-b", ThisApp.bundleID], timeout: 10)
                return 0
            }
            sleep(1)
        }
        return 0
    }

    /// Sleeps in the kernel until `pid` ends: no polling, no CPU while Steinra runs.
    private static func waitForExit(_ pid: Int32) {
        let queue = kqueue()
        guard queue >= 0 else { return pollForExit(pid) }
        defer { close(queue) }
        var change = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT),
                            fflags: NOTE_EXIT, data: 0, udata: nil)
        var event = kevent()
        // ESRCH: it ended between the start read and here.
        guard kevent(queue, &change, 1, nil, 0, nil) == 0 else { return }
        while kevent(queue, nil, 0, &event, 1, nil) == -1 && errno == EINTR {}
    }

    /// The fallback when no kqueue can be made: a look every 5 s.
    private static func pollForExit(_ pid: Int32) {
        while kill(pid, 0) == 0 || errno == EPERM { sleep(5) }
    }
}
