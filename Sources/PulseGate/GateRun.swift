import Darwin
import Foundation
import PulseCore
import PulseProbes

/// The signal state a C signal handler can touch: no Swift objects, only plain integers.
nonisolated(unsafe) var gateChild: pid_t = 0
nonisolated(unsafe) var gateSignal: Int32 = 0

enum Steinra {
    /// The state Steinra published, when it is fresh — Steinra is running.
    static func fresh(_ files: GateFiles) -> GateState? {
        guard let s = files.state(), s.isFresh(now: Date()) else { return nil }
        return s
    }

    /// Opens Steinra in the background when it is not running, and waits up to 30 s for its first look.
    static func ensureRunning(_ files: GateFiles) -> Bool {
        if fresh(files) != nil { return true }
        // Through Subprocess, the one way a tool is run: `waitUntilExit` could hang this command for good, and on an
        // `open` that never started it raises instead of returning.
        _ = Subprocess.run("/usr/bin/open", ["-g", "-b", ThisApp.bundleID], timeout: 10)
        for _ in 0..<60 {
            if fresh(files) != nil { return true }
            usleep(500_000)
        }
        return false
    }

    /// The job's process key, as Steinra checks it before every signal.
    static func key(_ pid: pid_t) -> JobKey { JobKey(pid: pid, started: ProcessProbe.started(pid)) }

    static func say(_ line: String) { FileHandle.standardError.write(Data(("steinra: " + line + "\n").utf8)) }
}

/// `steinra run`: ask, wait for the grant, run the command here, report how it ended.
/// posix_spawn's error number.
struct SpawnError: Error { var code: Int32 }

struct GateRun {
    let files: GateFiles
    let options: RunOptions

    func run() -> Int32 {
        let id = options.id ?? GateFiles.newID()
        /// Every way out once the id is known writes the done record first, so MCP's job_status reads how it ended
        /// (T39: an early exit wrote none, and job_status read "starting" for ever).
        func end(_ code: Int32, _ waitEnd: GateWaitEnd? = nil) -> Int32 {
            files.end(.init(id: id, exitCode: code, endedAt: Date(), waitEnd: waitEnd))
            return code
        }
        let startAfter: Date?
        switch GateClient.check(options, physical: ProcessInfo.processInfo.physicalMemory, now: Date(), say: Steinra.say) {
        case .success(let d): startAfter = d
        case .failure(let refused): return end(refused.code)
        }
        // During a script's restart (SIGTERM, then the new copy) the run queues and waits for the new copy instead of
        // opening the old one (the laptop's c289a6c7, ported T123).
        guard GateClient.reachable(files, now: Date(), ensureRunning: Steinra.ensureRunning) else {
            Steinra.say("Steinra is not running and could not be opened — open it, then run this again")
            return end(75, .steinraGone)
        }
        let folder = FileManager.default.currentDirectoryPath
        // A timed run from a shell goes on in its own session and this one returns, as `at` does (DECISIONS 2026-11-20
        // T44). The detached run is given the id, which is how it knows not to detach again (MCP's runs come with one).
        if let startAfter, options.id == nil { return detach(id: id, at: startAfter, folder: folder) }
        var request = GateRequest(
            id: id, name: options.jobName, folder: folder,
            command: options.command, needRAM: options.ramGB.map { UInt64($0 * Double(1 << 30)) }, gpu: options.gpu,
            client: Steinra.key(getpid()), askedAt: Date(), via: options.via, startAfter: startAfter)
        do { try files.ask(request) } catch {
            Steinra.say("could not write the request: \(error.localizedDescription)")
            return end(75)
        }
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig) { s in
                // SIGINT from the terminal already reaches the job (same process group); TERM and HUP are passed on.
                // A job the conductor or the owner paused runs its handler for them only once it runs again, so it is
                // woken too, as `ProcessControl.send(.stop)` does (T93: cancel_job left a paused render frozen).
                if gateChild > 0 {
                    if s != SIGINT { kill(gateChild, s) }
                    kill(gateChild, SIGCONT)
                } else { gateSignal = s }
            }
        }
        let host = GateClientHost(ensureRunning: Steinra.ensureRunning, stopped: { gateSignal != 0 ? gateSignal : nil },
                                  sleep: { usleep(UInt32($0 * 1_000_000)) }, say: Steinra.say)
        if let waitEnd = GateClient.waitForGrant(id, startAfter: startAfter, files: files, host: host) {
            return end(gateSignal != 0 ? 128 + gateSignal : 75, waitEnd)
        }
        // A stop that came with the grant (the client slept, woke to both) starts nothing (T39: it started the job).
        if gateSignal != 0 {
            let waitEnd = GateWaitEnd.afterSignal(id: id, state: files.state())
            Steinra.say(waitEnd.note)
            return end(128 + gateSignal, waitEnd)
        }
        let pid: pid_t
        switch spawn(options.command) {
        case .success(let p): pid = p
        case .failure(let e):
            Steinra.say("could not start \(options.command[0]): \(String(cString: strerror(e.code)))")
            return end(127)
        }
        gateChild = pid
        // One that came during the start went to `gateSignal`, the handler not knowing the pid yet: pass it on now.
        if gateSignal != 0 { kill(pid, gateSignal) }
        request.child = Steinra.key(pid)
        try? files.ask(request)
        return end(waitForChild(pid))
    }

    /// Starts this same run detached, timed, with the id and the absolute time; prints where to follow it.
    private func detach(id: String, at: Date, folder: String) -> Int32 {
        guard let me = Bundle.main.executablePath else {
            Steinra.say("cannot find the steinra command itself")
            return 75
        }
        let argv = [me] + options.detachedArguments(id: id, at: at)
        switch GateDetach.start(argv, id: id, folder: folder, files: files) {
        case .failure(let e):
            Steinra.say(e.text)
            return 75
        case .success(let log):
            print("set — starts at \(GateClock.local(at)) or later, when the GPU and RAM allow")
            print("id: \(id)")
            print("log: \(log.path)")
            print("follow it with `steinra status`; the owner can cancel it in Steinra's My jobs")
            return 0
        }
    }

    private func spawn(_ argv: [String]) -> Result<pid_t, SpawnError> {
        let cArgs = argv.map { strdup($0) } + [nil]
        defer { cArgs.forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawnp(&pid, argv[0], nil, nil, cArgs, environ)
        return rc == 0 ? .success(pid) : .failure(SpawnError(code: rc))
    }

    private func waitForChild(_ pid: pid_t) -> Int32 {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 {
            if errno != EINTR { return 1 }
        }
        let signalled = status & 0x7f
        return signalled == 0 ? (status >> 8) & 0xff : 128 + signalled
    }
}
