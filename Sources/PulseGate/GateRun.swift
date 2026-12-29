import Darwin
import Foundation
import PulseCore
import PulseProbes

enum Steinra {
    /// The state Steinra published, when it is fresh — Steinra is running.
    static func fresh(_ files: GateFiles) -> GateState? {
        guard let s = files.state(), s.isFresh(now: Date()) else { return nil }
        return s
    }

    /// Opens Steinra in the background when it is not running, and waits up to 30 s for its first look. One that runs is only waited
    /// for: right after the Mac woke its last look is old, and `open` on a running Steinra shows its window (T205).
    /// - stopped: asked between two looks: a stop ends the wait. Ctrl-C and cancel_job were heard only after the 30 s (T302).
    static func ensureRunning(_ files: GateFiles, stopped: () -> Bool = { false }) -> Bool {
        if fresh(files) != nil { return true }
        // Through Subprocess, the one way a tool is run: `waitUntilExit` could hang this command for good, and on an
        // `open` that never started it raises instead of returning.
        if !GateFiles.appRuns(ProcessProbe.shared.read(includeUnreadable: true) ?? []) { OwnApp.open() }
        for _ in 0..<60 {
            if fresh(files) != nil { return true }
            if stopped() { return false }
            usleep(500_000)
        }
        return false
    }

    /// The job's process key, as Steinra checks it before every signal.
    static func key(_ pid: pid_t) -> JobKey { JobKey(pid: pid, started: ProcessProbe.started(pid)) }

    static func say(_ line: String) { GateOutput.error("steinra: " + line) }
}

/// `steinra run`: ask, wait for the grant, run the command here, report how it ended.
/// posix_spawn's error number.
struct SpawnError: Error { var code: Int32 }

struct GateRun {
    let files: GateFiles
    let options: RunOptions

    func run() -> Int32 {
        // Before `end`, which would write a done record over the other job's (the laptop's 349d7398).
        if GateClient.idTaken(options, files: files) {
            Steinra.say("refused: the id \(options.id ?? "") is another job's")
            return 64
        }
        let id = options.id ?? GateFiles.newID()
        /// Every way out once the id is known writes the done record first, so MCP's job_status reads how it ended
        /// (T39: an early exit wrote none, and job_status read "starting" for ever).
        func end(_ code: Int32, _ waitEnd: GateWaitEnd? = nil, stopped: Bool? = nil, byOwner: Bool? = nil, most: UInt64? = nil) -> Int32 {
            files.end(.init(id: id, exitCode: code, endedAt: Date(), waitEnd: waitEnd, stopped: stopped, byOwner: byOwner, mostMemory: most))
            return code
        }
        let startAfter: Date?
        switch GateClient.check(options, physical: ProcessInfo.processInfo.physicalMemory, now: Date(), say: Steinra.say) {
        case .success(let d): startAfter = d
        case .failure(let refused): return end(refused.code)
        }
        // During a script's restart (SIGTERM, then the new copy) the run queues and waits for the new copy instead of
        // opening the old one (the laptop's c289a6c7, ported T123).
        guard GateClient.reachable(files, now: Date(), isAlive: ProcessProbe.mayRun, ensureRunning: { Steinra.ensureRunning($0) }) else {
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
            client: Steinra.key(getpid()), askedAt: Date(), via: options.via, startAfter: startAfter, inside: GateClient.askedIn())
        // Before the request is there for the owner to cancel: a stop that came in between was dropped.
        let stop = GateStop()
        // An agent that read our lines through a pipe may be gone (`steinra run … 2>&1 | head -1`): macOS ends a process that writes to nobody before
        // the write can fail (`GateOutput`), so the word "starting" had ended the wait at its grant, and the job never ran (T224).
        let pipes = stop.ignoresBrokenPipes()
        /// A signal, or the stop cancel_job left while this run had not asked: it had no process to signal then, and the job ran (T207).
        func stopped() -> Int32? { stop.signalled ?? (files.stopAsked(id) ? SIGTERM : nil) }
        do { try files.ask(request) } catch {
            Steinra.say("could not write the request: \(error.localizedDescription)")
            return end(75)
        }
        let host = GateClientHost(ensureRunning: { Steinra.ensureRunning($0, stopped: { stopped() != nil }) }, stopped: stopped,
                                  sleep: { stop.sleep($0) }, say: Steinra.say, isAlive: ProcessProbe.mayRun)
        if let waitEnd = GateClient.waitForGrant(id, startAfter: startAfter, files: files, host: host) {
            return end(stopped().map { 128 + $0 } ?? 75, waitEnd)
        }
        // A stop that came with the grant (the client slept, woke to both) starts nothing (T39: it started the job).
        if let signalled = stopped() {
            let waitEnd = GateWaitEnd.afterSignal(id: id, state: files.state())
            Steinra.say(waitEnd.note)
            return end(128 + signalled, waitEnd)
        }
        let pid: pid_t
        // The job's own steps that ask for themselves say whose they are (T269).
        setenv(Gate.insideVariable, id, 1)
        switch spawn(options.command, defaults: stop.taken + pipes) {
        case .success(let p): pid = p
        case .failure(let e):
            Steinra.say("could not start \(options.command[0]): \(String(cString: strerror(e.code)))")
            return end(127)
        }
        stop.started(pid)
        request.child = Steinra.key(pid)
        // Unsaid, Steinra never learns the job's process: no Pause and no memory of its own in My jobs, and nobody knows why.
        // The job itself runs on (the laptop's 92464422).
        do { try files.ask(request) } catch { Steinra.say("could not tell Steinra the job's process: \(error.localizedDescription)") }
        return withExtendedLifetime(stop) {
            let ended = waitForChild(pid, id: id, asked: request.needRAM)
            // Asked before `end`: with the request gone the next look takes the grant away. A stop its agent asked for itself is no news to it.
            let byOwner = !stop.passedOn && files.wasStoppedByOwner(id, now: Date())
            let code = end(ended.code, stopped: stop.passedOn || byOwner ? true : nil, byOwner: byOwner ? true : nil, most: ended.most)
            if byOwner { Steinra.say(GateText.stoppedByOwner) }
            // One that was stopped had not come to its most yet.
            if !stop.passedOn, !byOwner, let most = ended.most,
               let note = GateText.askNote(most: most, asked: request.needRAM, exit: code, physical: ProcessInfo.processInfo.physicalMemory) { Steinra.say(note) }
            return code
        }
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

    /// - defaults: signals this command ignores for itself; the job answers them as it would without it.
    private func spawn(_ argv: [String], defaults: [Int32]) -> Result<pid_t, SpawnError> {
        let cArgs = argv.map { strdup($0) } + [nil]
        defer { cArgs.forEach { free($0) } }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var back = sigset_t()
        sigemptyset(&back)
        for number in defaults { sigaddset(&back, number) }
        posix_spawnattr_setsigdefault(&attributes, &back)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF))
        var pid: pid_t = 0
        let rc = posix_spawnp(&pid, argv[0], nil, &attributes, cArgs, environ)
        return rc == 0 ? .success(pid) : .failure(SpawnError(code: rc))
    }

    /// The job's exit code, and the most memory Steinra has seen it hold. Woken by the job's end at once; between, every 5 s (Steinra looks no oftener) it reads whether the job
    /// stands paused, which its agent is told: it waited for a render that was paused because it filled the memory itself (T266).
    private func waitForChild(_ pid: pid_t, id: String, asked: UInt64?) -> (code: Int32, most: UInt64?) {
        let queue = kqueue()
        defer { if queue >= 0 { close(queue) } }
        var status: Int32 = 0, most: UInt64?, stood = false
        while true {
            let got = waitpid(pid, &status, queue >= 0 ? WNOHANG : 0)
            if got == pid { break }
            if got == -1, errno != EINTR { return (1, most) }
            guard queue >= 0 else { continue }
            var ends = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT), fflags: NOTE_EXIT, data: 0, udata: nil)
            var event = kevent(), limit = timespec(tv_sec: 5, tv_nsec: 0)
            // One that has ended meanwhile is no error to stop at: `waitpid` says so.
            guard kevent(queue, &ends, 1, &event, 1, &limit) == 0 else { continue }
            guard let state = files.state(), state.isFresh(now: Date()), let job = state.running.first(where: { $0.id == id }) else { continue }
            if let held = job.mostMemory { most = max(most ?? 0, held) }
            if job.paused != stood {
                stood = job.paused
                Steinra.say(GateText.stands(stood, in: state, most: most, asked: asked))
            }
        }
        if let held = files.state()?.running.first(where: { $0.id == id })?.mostMemory { most = max(most ?? 0, held) }
        let signalled = status & 0x7f
        return (signalled == 0 ? (status >> 8) & 0xff : 128 + signalled, most)
    }
}
