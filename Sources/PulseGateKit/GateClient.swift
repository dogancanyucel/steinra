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

    public init(ensureRunning: @escaping (GateFiles) -> Bool, stopped: @escaping () -> Int32?,
                sleep: @escaping (TimeInterval) -> Void, say: @escaping (String) -> Void, now: @escaping () -> Date = Date.init) {
        self.ensureRunning = ensureRunning; self.stopped = stopped; self.sleep = sleep; self.say = say; self.now = now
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

    /// Whether a new run may queue now: Steinra answers, or opening it worked. A script that quit it a moment ago starts
    /// it again itself (quit.ps1 then install.ps1, the Mac's SIGTERM; T90): then the run queues without opening the old
    /// copy, which would hold the files the install writes, and its wait opens Steinra once `Gate.backSoonGrace` is
    /// over (`Gate.whileStale`) - as the jobs already waiting do (T113).
    public static func reachable(_ files: GateFiles, now: Date, ensureRunning: (GateFiles) -> Bool) -> Bool {
        if let state = files.state(), !state.isFresh(now: now),
           Gate.whileStale(startAfter: nil, state: state, now: now, reopens: 0) == .keepWaiting { return true }
        return ensureRunning(files)
    }

    /// nil once the grant came; otherwise why the wait ended, already said to the agent.
    public static func waitForGrant(_ id: String, startAfter: Date?, files: GateFiles, host: GateClientHost) -> GateWaitEnd? {
        // A new line when the reason changes, or once a minute with fresh numbers — not on every GPU percent.
        var said = "", saidAt = Date.distantPast
        var staleSince: Date?
        /// Every waiting job opens Steinra again when it is gone (owner 2026-11-29, T90: My jobs must always run), up to
        /// `Gate.maxReopens` times; a timed one waits for its time first (T44).
        var reopens = 0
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
                staleSince = nil
                let wait = state.waiting.first { $0.id == id }
                let line = wait.map { GateText.describe($0.wait, holders: state.gpuHolders) } ?? "asked"
                // T82-Mac: the line naming who holds the GPU is said at once, not at the next minute — it is what the
                // agent waits to tell the owner.
                let kind = (wait.map { ($0.wait.map { String(describing: $0) } ?? "next").prefix { $0 != "(" } } ?? "asked")
                    + (line.contains("; held by ") ? "+held" : "")
                // A timed wait has no numbers to refresh: one line, not one a minute for hours.
                if kind != said || (kind != "timed" && now.timeIntervalSince(saidAt) >= 60) {
                    host.say(line)
                    said = String(kind); saidAt = now
                }
            } else {
                switch Gate.whileStale(startAfter: startAfter, state: state, now: now, reopens: reopens) {
                case .keepWaiting: staleSince = nil
                case .reopen:
                    reopens += 1
                    host.say("Steinra is not running; opening it")
                    if !host.ensureRunning(files) { host.say("Steinra could not be opened") }
                    continue
                case .end:
                    host.say(GateWaitEnd.steinraQuit.note)
                    return .steinraQuit
                case .countDown:
                    let since = staleSince ?? now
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
