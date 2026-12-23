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

    /// Asks the gate's waiting or running clients to stop: only processes that run `steinra`. The client a request names is
    /// read from a file any program can write, and a Cancel sent SIGTERM to whatever pid stood there (T196).
    /// - runs: a process's executable, by its path or its name.
    @discardableResult
    public static func stopGateClients(_ keys: [JobKey]) -> [JobKey] {
        // Ctrl-Z stops a client with the `tee` it writes to. Read before the signal: nothing leads from a client that is gone to it.
        let stopped = keys.filter { ProcessProbe.isStopped($0.pid) }, rows = stopped.isEmpty ? [] : ProcessProbe.shared.read(includeUnreadable: true) ?? []
        let readers = stopped.flatMap { stoppedReaders(of: $0, rows: rows) }
        let ended = stopGateClients(keys, runs: ProcessProbe.program)
        if !ended.isEmpty { send(.resume, to: readers) }
        return ended
    }

    /// `ProcessTree.stoppedReaders`, by the kernel's own word on what each one reads.
    public static func stoppedReaders(of key: JobKey, rows: [ProcessRow], otherRoots: Set<Int32> = [], never: Set<Int32> = []) -> [JobKey] {
        ProcessTree.stoppedReaders(of: key.pid, rows: rows, myUID: getuid(), otherRoots: otherRoots, never: never) { ProcessProbe.pipes($0)?.input != nil }.map(JobKey.init)
    }

    /// cancel_job of a gate job whose own `steinra run` was killed (T207): all of it is asked to end and woken, as that run would have done.
    /// Never forced: that is the owner's, after his second yes. The request that names the job is a file any program can write (T196), so the
    /// process must stand in the session or the group its client made (`GateDetach`, a job of a Terminal tab).
    /// - Returns: the processes asked, the job's own first; nil when it is not that client's.
    public static func stopGateJob(_ job: JobKey, ofGoneClient client: Int32) -> [JobKey]? {
        guard job.pid != client, client > 1, ProcessProbe.alive(job), getsid(job.pid) == client || getpgid(job.pid) == client else { return nil }
        let rows = ProcessProbe.shared.read(includeUnreadable: true) ?? []
        let all = ProcessTree.everything(under: job.pid, rows: rows, myUID: getuid(), never: [getpid()]).map(JobKey.init)
        guard all.contains(job) else { return nil }
        send(.stop, to: all)
        return all
    }

    static func stopGateClients(_ keys: [JobKey], runs: (Int32) -> String?) -> [JobKey] {
        send(.stop, to: keys.filter { runs($0.pid).map(ActiveWork.isRelay) ?? false })
    }

    /// The shells a Terminal tab's foreground job runs in, outermost first (one typed inside another makes two); none for
    /// any other job. A shell that sees its job stop takes the terminal back, and the job woken later runs on in the
    /// background: Ctrl-C no longer reaches it and reading its input stops it again (T148, measured 2026-12-19). Stopped
    /// before the job and woken after it, the shells see nothing. The walk ends at anything that is no shell of this
    /// terminal: a tmux pane's job hangs under the server every pane shares.
    /// Read now, not from the last list: a job moved to the background since must not have its tab frozen.
    /// - held: shells stopped for another job already; one stopped by somebody else is left alone.
    public static func tabShells(of job: JobKey, held: Set<JobKey> = []) -> [JobKey] {
        guard ProcessProbe.alive(job), let own = ProcessProbe.bsd(job.pid), own.e_tpgid > 0, own.e_tpgid == own.pbi_pgid else { return [] }
        var out: [JobKey] = [], child = own
        for _ in 0..<6 {
            let pid = Int32(bitPattern: child.pbi_ppid)
            guard pid > 1, let shell = ProcessProbe.bsd(pid), shell.pbi_uid == own.pbi_uid, shell.e_tdev == own.e_tdev,
                  shell.pbi_pgid != child.pbi_pgid, let path = ProcessProbe.path(pid), ActiveWork.keepsJobs(path) else { break }
            let key = JobKey(pid: pid, started: ProcessProbe.started(shell))
            if shell.pbi_status == UInt32(SSTOP), !held.contains(key) { return [] }
            out.insert(key, at: 0)
            child = shell
        }
        return out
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
        for app in apps { wakeThenQuit(app.processIdentifier, signal: kill) { _ = app.terminate() } }
    }

    /// Quit's order for one app, with the signal call passed in so a test can see what an app with no process (pid -1)
    /// would have been sent.
    static func wakeThenQuit(_ pid: pid_t, signal: (pid_t, Int32) -> Int32, quit: () -> Void) {
        if mayWake(pid) { _ = signal(pid, SIGCONT) }
        quit()
    }

    /// One process may be sent SIGCONT by pid. An app with no process reports -1, and `kill(-1, …)` reaches every process
    /// of the owner: every job My jobs or the order paused would wake (T148). 0 is the caller's group, 1 is launchd.
    public static func mayWake(_ pid: pid_t) -> Bool { pid > 1 && pid != getpid() }

    /// Asks every running copy of one app bundle to quit and waits up to `seconds` for them to end, then `grace` more for a
    /// copy something starts again. By its place: another copy with the same bundle id is another row's (T206, T242), and an app whose Info.plist names no id was told as quit
    /// and never asked (T148). launchd brought a KeepAlive app back 0.03–0.05 s after it ended (measured
    /// 2026-11-21, T58, three quits of an app that had run 12–15 s); the 2 s grace is 40 times that and leaves room for a
    /// helper that checks once a second. An app started under 10 s before the quit comes back only when launchd's
    /// 10 s throttle allows (7 s after the quit in that measurement) and is missed: it reads "quit." until the next
    /// refresh lists it again.
    @MainActor public static func quitAndWait(appPath: String, seconds: Double = 10, grace: Double = 2) async -> QuitOutcome {
        await quitAndWait(seconds: seconds, grace: grace) { $0.bundleURL?.path == appPath }
    }

    @MainActor private static func quitAndWait(seconds: Double, grace: Double, _ isCopy: @escaping @MainActor (NSRunningApplication) -> Bool) async -> QuitOutcome {
        let running = { NSWorkspace.shared.runningApplications.filter { isCopy($0) } }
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
