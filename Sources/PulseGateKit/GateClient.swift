import Foundation
import PulseCore

/// `steinra run`'s flags (T27, T44), the same on the Mac and Windows.
public struct RunOptions: Sendable, Equatable {
    public var name: String?
    public var ramGB: Double?
    public var gpu = false
    /// "cli", or "mcp" when the MCP server started this run.
    public var via = "cli"
    /// Given by the MCP server so it can answer job_status before this process has written anything.
    public var id: String?
    /// T44: start no earlier than this (`Gate.startTime` reads it in `GateClient.check`, so a wrong time gets its own
    /// message).
    public var at: String?
    public var command: [String] = []

    public init?(_ args: [String]) {
        var i = 0
        while i < args.count {
            let a = args[i]
            func value() -> String? { i + 1 < args.count ? args[i + 1] : nil }
            switch a {
            case "--": command = Array(args[(i + 1)...]); i = args.count; continue
            case "--gpu": gpu = true
            case "--name": guard let v = value() else { return nil }; name = v; i += 1
            // Any number here; `Gate.ramProblem`, shared with MCP's run_job, judges it in `check`.
            case "--ram": guard let v = value(), let gb = Double(v) else { return nil }; ramGB = gb; i += 1
            case "--via": guard let v = value(), ["cli", "mcp"].contains(v) else { return nil }; via = v; i += 1
            case "--id": guard let v = value(), GateFiles.isValidID(v) else { return nil }; id = v; i += 1
            case "--at": guard let v = value() else { return nil }; at = v; i += 1
            default: return nil
            }
            i += 1
        }
        if command.isEmpty { return nil }
    }

    /// The arguments that start the same run again, detached and timed (`steinra run --at` from a shell, MCP's run_job).
    public func detachedArguments(id: String, at: Date?) -> [String] {
        var argv = ["run", "--via", via, "--id", id]
        if let at { argv += ["--at", GateClock.stamp(at)] }
        if let name { argv += ["--name", name] }
        if let ramGB { argv += ["--ram", String(ramGB)] }
        if gpu { argv.append("--gpu") }
        return argv + ["--"] + command
    }

    /// The name My jobs shows when the agent gave none: a wrapped heavy-run's own `--name`, else the program's file name.
    public var jobName: String {
        name.flatMap(JobName.tidy) ?? HeavyRunAsk.runName(command).flatMap(JobName.tidy)
            ?? String(command[0].split(whereSeparator: { $0 == "/" || $0 == "\\" }).last ?? Substring(command[0]))
    }
}

/// What one platform's `steinra run` gives the shared wait: how to find Steinra, a stop that came, sleeping, saying.
public struct GateClientHost {
    /// Opens Steinra when its state is stale and waits up to 30 s for its first look; false when it never answered.
    public var ensureRunning: (GateFiles) -> Bool
    /// A stop that came while waiting (the Mac: SIGINT/TERM/HUP's number; Windows: Ctrl+C or a stop request), else nil.
    public var stopped: () -> Int32?
    public var sleep: (TimeInterval) -> Void
    /// One line for the agent (stderr, "steinra: …").
    public var say: (String) -> Void
    public var now: () -> Date
    /// Whether a process still runs under that key (T343).
    public var isAlive: (JobKey) -> Bool

    public init(ensureRunning: @escaping (GateFiles) -> Bool, stopped: @escaping () -> Int32?,
                sleep: @escaping (TimeInterval) -> Void, say: @escaping (String) -> Void, now: @escaping () -> Date = Date.init,
                isAlive: @escaping (JobKey) -> Bool = { _ in false }) {
        self.ensureRunning = ensureRunning; self.stopped = stopped; self.sleep = sleep; self.say = say; self.now = now; self.isAlive = isAlive
    }
}

/// The platform-free half of `steinra run`: the asks refused before anything is queued, and the wait for the grant.
/// An exit code a refused ask ends with (64: a usage mistake).
public struct GateExit: Error, Sendable, Equatable {
    public var code: Int32
    public init(_ code: Int32) { self.code = code }
}

public enum GateClient {
    /// Steinra gone this long while a job waits → the wait ends with 75, so an agent is never stuck forever.
    public static let giveUpAfter: TimeInterval = 60

    /// The job's start time (nil = now), or the exit code after saying why it is refused: a job that can never fit
    /// would wait forever, so an agent learns it now, not after hours.
    public static func check(_ options: RunOptions, physical: UInt64, now: Date, say: (String) -> Void) -> Result<Date?, GateExit> {
        if let gb = options.ramGB, let problem = Gate.ramProblem(gb: gb, physical: physical) {
            say(GateText.describe(problem, gb: gb))
            return .failure(GateExit(64))
        }
        guard let text = options.at else { return .success(nil) }
        // A run given its id was started by `steinra run --at` or MCP's run_job, which judged this time already.
        switch Gate.startTime(text, now: now, handedOn: options.id != nil) {
        case .success(let d): return .success(d)
        case .failure(let p): say(GateText.describe(p, at: text)); return .failure(GateExit(64))
        }
    }

    /// The gate's job this `steinra run` was started in (T269), by the variable that job was given; nil outside of one, or for a word that is no id.
    public static func askedIn(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        environment[Gate.insideVariable].flatMap { GateFiles.isValidID($0) ? $0 : nil }
    }

    /// An `--id` another job already holds - its request, grant or done record is there - is refused before anything is
    /// written: taken, the run overwrote that job's request with itself as the client, skipped the line on its grant,
    /// and left the job's own client waiting for ever (T202, G4-6). MCP's and the detached run's own id has only its log.
    public static func idTaken(_ options: RunOptions, files: GateFiles) -> Bool {
        guard let id = options.id else { return false }
        return files.request(id) != nil || files.grant(id) != nil || files.done(id) != nil
            || files.listedRequests().contains(id)
    }

    /// Whether a new run may queue now: Steinra answers, or opening it worked. A script that quit it a moment ago starts
    /// it again itself (quit.ps1 then install.ps1, the Mac's SIGTERM; T90): then the run queues without opening the old
    /// copy, which would hold the files the install writes, and its wait opens Steinra once `Gate.backSoonGrace` is
    /// over (`Gate.whileStale`) - as the jobs already waiting do (T113).
    public static func reachable(_ files: GateFiles, now: Date, isAlive: (JobKey) -> Bool = { _ in false }, ensureRunning: (GateFiles) -> Bool) -> Bool {
        if let state = files.state(), !state.isFresh(now: now),
           [.keepWaiting, .slow].contains(Gate.whileStale(startAfter: nil, state: state, now: now, reopens: 0, isAlive: isAlive)) { return true }
        return ensureRunning(files)
    }

    /// A running Steinra has looked by then (it looks every 5 s at most); and how long one that cannot be opened is tried: a Setup may take ten minutes.
    static let nextLook: TimeInterval = 6, cannotOpenFor: TimeInterval = 600

    /// nil once the grant came; otherwise why the wait ended, already said to the agent.
    public static func waitForGrant(_ id: String, startAfter: Date?, files: GateFiles, host: GateClientHost) -> GateWaitEnd? {
        // A new line when the reason changes, or once a minute with fresh numbers — not on every GPU percent.
        var said = "", saidAt = Date.distantPast
        var staleSince: Date?
        /// Every waiting job opens Steinra again when it is gone (owner 2026-11-29, T90: My jobs must always run), up to
        /// `Gate.maxReopens` times; a timed one waits for its time first (T44).
        var reopens = 0
        /// The state is old: looked at once more after Steinra's next look is due, since the PC may only have slept (T205: each wake spent one
        /// of the three openings).
        var lookedTwice = false
        var cannotOpenSince: Date?, missing = 0
        while files.grant(id) == nil {
            if host.stopped() != nil {
                // The owner's Cancel in My jobs names the job in the state before the stop, so the agent is told and
                // does not simply ask again.
                let end = GateWaitEnd.afterSignal(id: id, state: files.state())
                host.say(end.note)
                return end
            }
            let now = host.now()
            let state = files.state()
            if let state, state.isFresh(now: now) {
                (staleSince, cannotOpenSince, lookedTwice) = (nil, nil, false)
                let wait = state.waiting.first { $0.id == id }
                // Steinra looks and lists it no more: no grant can come (T205: it said "asked" for ever).
                missing = wait == nil && !files.listedRequests().contains(id) ? missing + 1 : 0
                if missing > 4 {
                    host.say(GateWaitEnd.dropped.note)
                    return .dropped
                }
                let line = wait.map { GateText.describe($0, in: state, now: now) } ?? "asked"
                // T82-Mac: the line naming who holds the GPU, or makes the heat, is said at once, not at the next minute — it is what
                // the agent waits to tell the owner.
                let kind = (wait.map { ($0.wait.map { String(describing: $0) } ?? "next").prefix { $0 != "(" } } ?? "asked")
                    + (GateText.named(wait?.wait, in: state) != nil ? "+named" : "")
                // A timed wait has no numbers to refresh: one line, not one a minute for hours.
                // Told by a look from while it stood still (Ctrl-Z), nothing is true yet of a job that goes on: the next look judges it (T233).
                if wait?.isStopped != true, kind != said || (kind != "timed" && !saidAt.isWithin(60, of: now)) {
                    host.say(line)
                    said = String(kind); saidAt = now
                }
            } else {
                switch Gate.whileStale(startAfter: startAfter, state: state, now: now, reopens: reopens, isAlive: host.isAlive) {
                case .keepWaiting: staleSince = nil
                case .slow:
                    (staleSince, cannotOpenSince) = (nil, nil)
                    if said != "slow" || !saidAt.isWithin(60, of: now) {
                        host.say("Steinra runs but has given no sign for \(Int(state.map { now.timeIntervalSince($0.time) } ?? 0)) s; the job keeps its place — keep waiting, do not start it a second time")
                        (said, saidAt) = ("slow", now)
                    }
                case .reopen:
                    if !lookedTwice {
                        lookedTwice = true
                        host.sleep(Self.nextLook)
                        continue
                    }
                    if cannotOpenSince == nil { host.say("Steinra is not running; opening it") }
                    if host.ensureRunning(files) {
                        (reopens, cannotOpenSince) = (reopens + 1, nil)
                        continue
                    }
                    // It waited no longer because the job was stopped (T302).
                    if host.stopped() != nil { continue }
                    // Not there or not to be started now (an update being installed, a virus scanner on the new file): that is no opening
                    // used up. Three of them went by in a millisecond and the job gave up a minute later (T205).
                    if cannotOpenSince == nil { host.say("Steinra could not be opened; trying on") }
                    let since = min(cannotOpenSince ?? now, now)
                    cannotOpenSince = since
                    if now.timeIntervalSince(since) > Self.cannotOpenFor {
                        host.say(GateWaitEnd.steinraGone.note)
                        return .steinraGone
                    }
                    host.sleep(10)
                    continue
                case .end:
                    host.say(GateWaitEnd.steinraQuit.note)
                    return .steinraQuit
                case .countDown:
                    // Later than now: the clock was set back, and the minute counts from here.
                    let since = min(staleSince ?? now, now)
                    staleSince = since
                    if now.timeIntervalSince(since) > giveUpAfter {
                        host.say(GateWaitEnd.steinraGone.note)
                        return .steinraGone
                    }
                }
            }
            // Before its time no grant can come: a look every 5 s is enough (a Cancel wakes the sleep on the Mac; on
            // Windows the stop request is read at the next look).
            if let startAfter, now < startAfter {
                host.sleep(min(5, max(0.5, startAfter.timeIntervalSince(now))))
            } else {
                host.sleep(0.5)
            }
        }
        host.say("starting")
        return nil
    }
}
