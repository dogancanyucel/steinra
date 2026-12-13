import AppKit
import Darwin
import PulseCore

/// Stop, force quit, pause and resume for My jobs (owner, 2026-11-14, DECISIONS). Every call is the owner's click or
/// the run order he set; nothing here decides on its own.
public enum ProcessControl {
    public enum Action: Sendable {
        /// SIGTERM: the program ends itself cleanly.
        case stop
        /// SIGKILL: offered only after a stop has not ended the job (second confirmation in the page).
        case forceQuit
        case pause
        case resume

        var signal: Int32 {
            switch self {
            case .stop: SIGTERM
            case .forceQuit: SIGKILL
            case .pause: SIGSTOP
            case .resume: SIGCONT
            }
        }
    }

    /// Sends the action to each process whose pid still belongs to the same start — a pid reused by a newer process is
    /// skipped, and so is Pulse itself. Returns the keys the signal reached.
    @discardableResult
    public static func send(_ action: Action, to keys: [JobKey]) -> [JobKey] {
        var reached: [JobKey] = []
        for key in keys where key.pid > 1 && key.pid != getpid() {
            guard ProcessProbe.alive(key) else { continue }
            guard kill(key.pid, action.signal) == 0 else { continue }
            reached.append(key)
            // A paused process gets SIGTERM only once it runs again; SIGKILL needs no wake-up.
            if action == .stop { kill(key.pid, SIGCONT) }
        }
        return reached
    }

    /// The conductor's "slow down" (T30): macOS background mode — the lowest CPU priority, efficiency cores, throttled
    /// disk — so the job still uses idle capacity but yields to the owner and the other jobs. `false` brings it back to
    /// full speed. Needs no admin for the owner's own processes (measured 2026-11-16: priority 31 → 4 → 31 with
    /// `taskpolicy -b/-B -p`, the same call). Same pid and start-time check as `send`. Returns the keys it reached.
    @discardableResult
    public static func background(_ on: Bool, _ keys: [JobKey]) -> [JobKey] {
        keys.filter { key in
            guard key.pid > 1, key.pid != getpid(), let now = ProcessProbe.started(key.pid),
                  JobKey(pid: key.pid, started: now) == key else { return false }
            return setpriority(PRIO_DARWIN_PROCESS, id_t(key.pid), on ? PRIO_DARWIN_BG : 0) == 0
        }
    }

    /// Every Quit in Pulse (Free up memory, the menu bar's Optimize, Background, Login items). A paused app — My jobs'
    /// Pause or run order, or a Ctrl-Z — cannot answer a quit request until it runs again, so it is woken first;
    /// SIGCONT to a running app does nothing (change scan, 2026-11-14).
    @MainActor public static func quit(_ apps: [NSRunningApplication]) {
        for app in apps {
            kill(app.processIdentifier, SIGCONT)
            _ = app.terminate()
        }
    }

    /// Asks every running copy of the app to quit and waits up to `seconds` for them to end, then `grace` more for a
    /// copy something starts again. launchd brought a KeepAlive app back 0.03–0.05 s after it ended (measured
    /// 2026-11-21, T58, three quits of an app that had run 12–15 s); the 2 s grace is 40 times that and leaves room for a
    /// helper that checks once a second. An app started under 10 s before the quit comes back only when launchd's
    /// 10 s throttle allows (7 s after the quit in that measurement) and is missed: it reads "quit." until the next
    /// refresh lists it again.
    @MainActor public static func quitAndWait(bundleID: String, seconds: Double = 10, grace: Double = 2) async -> QuitOutcome {
        let running = { NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == bundleID } }
        let key = { (a: NSRunningApplication) in JobKey(pid: a.processIdentifier, started: ProcessProbe.started(a.processIdentifier)) }
        let apps = running()
        let keys = apps.map(key)
        quit(apps)
        return await settle(keys, seconds: seconds, grace: grace) { running().map(key) }
    }

    /// The end of a quit: `.stillOpen` when one of `keys` outlives `seconds`; otherwise `.cameBack` as soon as
    /// `copies` lists a process that is none of `keys` within `grace`, else `.gone`.
    public static func settle(_ keys: [JobKey], seconds: Double, grace: Double,
                              copies: @MainActor () -> [JobKey]) async -> QuitOutcome {
        guard await waitUntilGone(keys, seconds: seconds) else { return .stillOpen }
        let old = Set(keys)
        let deadline = Date().addingTimeInterval(grace)
        while true {
            if await copies().contains(where: { !old.contains($0) }) { return .cameBack }
            if Date() >= deadline { return .gone }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// True once none of the processes runs any more (a pid now held by a newer process counts as gone).
    public static func waitUntilGone(_ keys: [JobKey], seconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            let alive = keys.contains { k in ProcessProbe.started(k.pid).map { JobKey(pid: k.pid, started: $0) == k } ?? false }
            if !alive { return true }
            if Date() >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// The Claude app is a Dock app: Stop and Force quit go through AppKit, like the Dock's Quit and Force Quit, so it
    /// can save its windows. Pause and Resume still go to its processes by signal.
    /// Only the app the owner confirmed: a process that took its pid while the confirmation was open is not asked (the
    /// laptop's 6f36a48b, ported T123).
    @MainActor public static func quitApp(_ key: JobKey, force: Bool) -> Bool {
        guard ProcessProbe.alive(key), let app = NSRunningApplication(processIdentifier: key.pid) else { return false }
        return force ? app.forceTerminate() : app.terminate()
    }
}
