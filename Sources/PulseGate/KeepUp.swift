import Darwin
import Foundation
import os
import PulseCore
import PulseProbes

/// `steinra keep-up --pid PID` (T90-Mac): started by Steinra beside itself in its own session, it sleeps until that
/// process ends. Then it gives back what Steinra held, unless it closed by itself (T275), and opens Steinra again when
/// `CrashRestart.reopens` says it crashed. Not in the usage text: Steinra starts it, not an agent.
enum KeepUp {
    static func run(_ arguments: [String]) -> Int32 {
        guard arguments.count == 2, arguments[0] == "--pid", let pid = Int32(arguments[1]), pid > 1 else { return 64 }
        let started = ProcessProbe.started(pid)
        if started != nil { waitForExit(pid) }
        let ended = Date()
        let closedBy = GateFiles().state()?.closedBy
        // A quit has given it back itself, and a script's close keeps his pauses on purpose (T174). On a busy Mac this may wake late, beside a Steinra that runs again and has taken
        // his pauses up.
        if closedBy == nil, !isOpenAgain() {
            let back = LeftPaused.giveBack()
            if back.woken + back.sped > 0 {
                Logger(subsystem: ThisApp.bundleID, category: "gate").notice("gate: Steinra was ended; woke \(back.woken, privacy: .public) and sped up \(back.sped, privacy: .public) processes it had held")
            }
        }
        // Gone before the watch began: whatever ended it, the next Steinra starts its own watcher.
        guard let started else { return 0 }
        // A quit or a short run needs no report: answered without looking.
        guard closedBy == nil, ended.timeIntervalSince(started) >= CrashRestart.minimumRun else { return 0 }
        let deadline = ended + CrashRestart.reportWait
        while Date() < deadline {
            let crashes = (CrashProbe.found(in: CrashProbe.folders()) ?? []).filter { $0.part == .app }.map(\.date)
            if CrashRestart.reopens(closedBy: closedBy, started: started, ended: ended, crashes: crashes) {
                // Its output goes nowhere: the log is where a crash restart is seen (CLAUDE.md, Seeing production).
                Logger(subsystem: ThisApp.bundleID, category: "gate").notice("gate: Steinra crashed; opening it again")
                OwnApp.open()
                return 0
            }
            sleep(1)
        }
        return 0
    }

    private static func isOpenAgain() -> Bool {
        guard let app = OwnApp.url, let rows = ProcessProbe.shared.read() else { return false }
        return rows.contains { $0.path == app.path + "/Contents/MacOS/" + ThisApp.name }
    }

    /// Sleeps in the kernel until `pid` ends: no polling, no CPU while Steinra runs. - seconds: at most this long.
    /// false: it still runs.
    @discardableResult static func waitForExit(_ pid: Int32, seconds: Int? = nil) -> Bool {
        let queue = kqueue()
        guard queue >= 0 else { return pollForExit(pid, seconds: seconds) }
        defer { close(queue) }
        var change = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT),
                            fflags: NOTE_EXIT, data: 0, udata: nil)
        var event = kevent()
        // ESRCH: it ended between the start read and here.
        guard kevent(queue, &change, 1, nil, 0, nil) == 0 else { return true }
        while true {
            var limit = timespec(tv_sec: seconds ?? 0, tv_nsec: 0)
            let got = withUnsafePointer(to: &limit) { kevent(queue, nil, 0, &event, 1, seconds == nil ? nil : $0) }
            if got != -1 || errno != EINTR { return got > 0 }
        }
    }

    /// The fallback when no kqueue can be made: a look every second or, without a limit, every 5.
    private static func pollForExit(_ pid: Int32, seconds: Int?) -> Bool {
        var left = seconds ?? .max
        while kill(pid, 0) == 0 || errno == EPERM {
            if left <= 0 { return false }
            sleep(seconds == nil ? 5 : 1)
            left -= 1
        }
        return true
    }
}
