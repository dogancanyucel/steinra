import Foundation
import PulseCore

/// What the `steinra` command prints for agents and terminals, on the Mac and on Windows (T27; shared since T51 part 4,
/// so both platforms' agents read the same lines). English like every developer tool's: never shown on the owner's
/// screen (NoStrayWordsTests lists this folder).
public enum GateText {
    /// What the machine is called in these lines.
    #if os(Windows)
    public static let machine = "PC"
    #else
    public static let machine = "Mac"
    #endif
    /// What the heat lines are read on (`GateReading.hottestSoC`): Windows' hottest sensor is the machine's, not one chip's.
    #if os(Windows)
    public static let heated = "machine"
    #else
    public static let heated = "chip"
    #endif

    /// The shell `run_job` runs its command line with, as the tool's description names it. Windows has no fallback to
    /// cmd: the line goes to Git Bash, else to the first bash on PATH (`windowsMCPHost`); T113 found this note promising
    /// cmd /c, which never ran.
    #if os(Windows)
    public static let shellNote = "Git Bash (bash -lc), the shell Claude Code uses on Windows; Git for Windows must be installed"
    #else
    public static let shellNote = "/bin/zsh -lc"
    #endif

    public static let usage = """
        usage:
          steinra run [--name NAME] [--ram GB] [--gpu] [--at TIME] -- COMMAND [ARGS…]
              waits until Steinra says the GPU and RAM are enough, then runs COMMAND here (its output and exit code are
              the command's own). --ram: the most memory the job takes (default 4); --gpu: it keeps the GPU busy.
              --name: the same name each time for the same kind of job ("nightly-tests", not "nightly-tests-41"): after
              three runs the owner sees when it ends.
              --at: a timed job, run once no earlier than TIME (HH:MM = the next such time, YYYY-MM-DDTHH:MM local, or
              ISO 8601 with a zone; at most 7 days ahead). It goes on in the background and this returns at once with its
              id and log; the owner is notified and can cancel it. It survives Steinra being quit, not a restart.
          steinra status [--json]
              free memory, memory pressure, GPU load, and the jobs waiting and running.
          steinra mcp
              an MCP server on stdin/stdout with the tools gpu_status, run_job, job_status and cancel_job.
        exit codes: the command's own; 75 when Steinra is not running; 64 for a usage mistake.
        """ + windowsNote

    /// Git Bash rewrites an argument such as `/c` into `C:/` before a Windows program sees it (MSYS path conversion):
    /// `steinra run -- cmd /c "…"` started a bare cmd on the laptop (2026-11-28).
    #if os(Windows)
    static let windowsNote = "\nfrom Git Bash: write cmd's /c as //c, or run the command line with bash -lc \"…\" instead."
    #else
    static let windowsNote = ""
    #endif

    public static func gb(_ bytes: UInt64) -> String { String(format: "%.1f GB", Double(bytes) / Double(1 << 30)) }

    /// A reading from state.json as a whole number; "?" for one no number fits (a forged or broken file, T202).
    static func whole(_ x: Double) -> String { wholeNumber(x).map(String.init) ?? "?" }

    /// Which of the two amounts on `status`'s memory line a job is short of (`promised` of `GateWait.memory`).
    static func kind(_ promised: Bool?) -> String { promised == true ? "left to commit" : "free" }

    public static func describe(_ wait: GateWait?) -> String {
        switch wait {
        case .none: return "fits — starts at the next look"
        case .pressure(let p): return "memory pressure is \(p == .critical ? "red" : "yellow") — waiting for it to calm"
        case .memory(_, let available, _, let promised):
            return "\(gb(available)) \(kind(promised)), short of its start — waiting for memory"
        case .gpuBusy(let p, let limit?):
            let beside = limit < Gate.gpuLimitIdle ? " while a render runs" : ""
            return "GPU is \(whole(p)) % busy — starts under \(whole(limit)) %\(beside)"
        case .gpuBusy(let p, nil): return "GPU is \(whole(p)) % busy — waiting for it to free up"
        case .gpuJobStarting: return "another GPU job is starting — waiting for it to load"
        case .heat(let c): return "the \(heated) is at \(whole(c)) °C — starts once it is under \(Int(Heat.hotAt)) °C"
        case .gamerMode: return "the owner's gamer mode is on — starts once he turns it off"
        case .nearLine(let first, let gap):
            // Held for a job that waits for no memory (the owner's first project, T209): nothing is short.
            return "fits, held so \(first) can start first\(gap > 0 ? " — it is \(gb(gap)) short" : ""); held at most \(Int(Gate.nearLineHold / 60)) min"
        case .unread: return "Steinra has not read the \(machine) yet"
        case .timed(let at): return "timed — starts at \(GateClock.local(at)) or later, when the GPU and RAM allow"
        }
    }

    /// A waiting job's line, naming who holds the GPU once Steinra has read it (T82-Mac: only for a GPU wait of 10 min), and who uses
    /// the processor most while it waits for heat (T208). One place for the client's own line and MCP's job_status.
    public static func describe(_ wait: GateWait?, in state: GateState?) -> String {
        named(wait, in: state).map { describe(wait) + "; " + $0 } ?? describe(wait)
    }

    /// A row of `steinra status` and MCP's job_status.
    public static func describe(_ job: GateState.Waiting, in state: GateState? = nil) -> String {
        guard job.isStopped == true else { return describe(job.wait, in: state) }
        let stands = "its steinra run is stopped (Ctrl-Z) — "
        // Before its time it does not start either: "starts once that goes on" sent the agent to a job that then stood for hours (T235).
        if case .timed(let at) = job.wait { return stands + "timed: starts at \(GateClock.local(at)) or later, once that goes on (fg)" }
        return stands + "keeps its place, starts once that goes on (fg)"
    }

    /// The programs a wait is for; nil while Steinra names none.
    static func named(_ wait: GateWait?, in state: GateState?) -> String? {
        switch wait {
        case .gpuBusy: state?.gpuHolders.flatMap { $0.isEmpty ? nil : "held by " + GPUHolders.line($0) }
        case .heat: state?.heatMakers.flatMap { $0.isEmpty ? nil : "processor used most by " + HeatMakers.line($0) }
        default: nil
        }
    }

    public static func describe(_ problem: Gate.AtProblem, at text: String) -> String {
        switch problem {
        case .notATime: return "--at \(text): not a time — give HH:MM, YYYY-MM-DDTHH:MM (local) or ISO 8601 with a zone"
        case .past: return "--at \(text): that time has passed"
        case .tooFar: return "--at \(text): more than \(Int(Gate.maxAhead / 86_400)) days ahead — set it closer to its day"
        }
    }

    public static func describe(_ problem: Gate.RAMProblem, gb amount: Double) -> String {
        switch problem {
        case .notAnAmount: return "the memory ask (\(amount)) must be a number of GB above 0 and under 4096"
        case .neverFits(let physical):
            return "\(amount) GB plus \(gb(Gate.margin)) headroom is more than this \(machine)'s \(gb(physical)) — it would never start"
        }
    }

    /// `steinra status` and MCP's gpu_status.
    public static func status(_ s: GateState, running: Bool, now: Date = Date()) -> String {
        var lines: [String] = []
        lines.append(running ? "Steinra: running" : "Steinra: not running (last look \(whole(now.timeIntervalSince(s.time))) s ago)")
        let pressure = ["unknown", "normal", "yellow", "red"][s.pressure.rawValue]
        let promise = s.commitFree.map { ", \(gb($0)) left to commit" } ?? ""
        lines.append("memory: \(s.availableRAM.map(gb) ?? "?") free\(promise) · pressure \(pressure)")
        lines.append("GPU: \(s.gpuBusy.map { "\(whole($0)) % busy" } ?? "not read")")
        // T94: nothing new starts at the hot line, and the conductor eases off a running job there (the Mac's SoC
        // dies, Windows' hottest sensor, T116).
        if let c = s.hottestSoC { lines.append("\(heated): \(whole(c)) °C" + (Heat.isHot(c) ? " — hot, nothing new starts" : "")) }
        // T208: only while a job waits for it.
        if let makers = s.heatMakers, !makers.isEmpty { lines.append("processor used most by: \(HeatMakers.line(makers))") }
        // T82-Mac: only while a GPU job has waited 10 min for it — so the agent can tell the owner who holds it.
        if let holders = s.gpuHolders, !holders.isEmpty { lines.append("GPU held by: \(GPUHolders.line(holders))") }
        // T209: an agent that waits longer than usual can tell why, and one of that project that it is not held for the others.
        if let folder = s.firstProject {
            lines.append("first: \(JobName.oneLine(HomePath.tilde(folder)))\(s.firstUntil.map { " until " + GateClock.local($0) } ?? "") — put first by the owner: its jobs go ahead, the others run slowed while it has work")
        }
        lines.append("running: \(s.running.count)")
        for j in s.running {
            lines.append("  \(j.name)\(j.gpu ? " [GPU]" : j.gpuSeen == true ? " [GPU seen, asked without --gpu]" : "") · pid \(j.pid.map(String.init) ?? "starting") · needs \(gb(j.needRAM))\(j.paused ? " · PAUSED (memory pressure, heat or the owner)" : "")\(from(j.folder))")
        }
        lines.append("waiting: \(s.waiting.count)")
        for w in s.waiting {
            var promised: Bool?
            if case .memory(_, _, _, let one) = w.wait { promised = one }
            let ask = w.need.map { n in " — asks \(gb(n))" + (w.startsAt.map { ", starts at \(gb($0)) \(kind(promised))" } ?? "") } ?? ""
            lines.append("  #\(w.place) \(w.name)\(ask) — \(describe(w))\(from(w.folder))")
        }
        return lines.joined(separator: "\n")
    }

    /// " · from ~/Desktop/Projects/x": the folder a job was asked from, so the owner and the agents see which project,
    /// and so which agent, runs it; the home folder reads as ~. Empty for a state written before the field.
    static func from(_ folder: String?, home: String = NSHomeDirectory()) -> String {
        guard let folder, !folder.isEmpty else { return "" }
        return " · from \(JobName.oneLine(HomePath.tilde(folder, home: home)))"
    }

    public static let neverRan = "Steinra has never run the gate on this \(machine)."

    /// `steinra status [--json]`: the text, and the exit code (75 while Steinra is not answering).
    public static func statusReply(_ state: GateState?, json: Bool, now: Date = Date()) -> (text: String, code: Int32) {
        guard let state else { return (json ? "{\"running\": false}" : neverRan, 75) }
        let fresh = state.isFresh(now: now)
        if json {
            let data = (try? encoderForTools.encode(StatusJSON(running: fresh, state: state))) ?? Data()
            return (String(decoding: data, as: UTF8.self), fresh ? 0 : 75)
        }
        return (status(state, running: fresh, now: now), fresh ? 0 : 75)
    }

    struct StatusJSON: Encodable { var running: Bool; var state: GateState }

    static let encoderForTools: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

/// A timed job's moment as the `steinra` command passes it on and prints it.
public enum GateClock {
    /// As the detached run receives it: absolute, so "03:00" is not read again later.
    public static func stamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = .current
        return f.string(from: date)
    }

    /// The same moment for an agent to read, in local time: "2026-11-21 03:00".
    public static func local(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }
}
