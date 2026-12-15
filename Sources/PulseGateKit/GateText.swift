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

    public static func describe(_ wait: GateWait?) -> String {
        switch wait {
        case .none: return "fits — starts at the next look"
        case .pressure(let p): return "memory pressure is \(p == .critical ? "red" : "yellow") — waiting for it to calm"
        case .memory(_, let available, _):
            return "\(gb(available)) free, short of its start — waiting for memory"
        case .gpuBusy(let p, let limit?):
            let beside = limit < Gate.gpuLimitIdle ? " while a render runs" : ""
            return "GPU is \(Int(p.rounded())) % busy — starts under \(Int(limit.rounded())) %\(beside)"
        case .gpuBusy(let p, nil): return "GPU is \(Int(p.rounded())) % busy — waiting for it to free up"
        case .gpuJobStarting: return "another GPU job is starting — waiting for it to load"
        case .heat(let c): return "the \(heated) is at \(Int(c.rounded())) °C — starts once it is under \(Int(Heat.hotAt)) °C"
        case .gamerMode: return "the owner's gamer mode is on — starts once he turns it off"
        case .nearLine(let first, let gap):
            return "fits, held so \(first) can start first — it is \(gb(gap)) short; held at most \(Int(Gate.nearLineHold / 60)) min"
        case .unread: return "Steinra has not read the \(machine) yet"
        case .timed(let at): return "timed — starts at \(GateClock.local(at)) or later, when the GPU and RAM allow"
        }
    }

    /// A waiting job's line, naming who holds the GPU once Steinra has read it (T82-Mac: only for a GPU wait of 10 min).
    /// One place for the client's own line and MCP's job_status.
    public static func describe(_ wait: GateWait?, holders: [GPUHolder]?) -> String {
        guard case .gpuBusy = wait, let holders, !holders.isEmpty else { return describe(wait) }
        return describe(wait) + "; held by \(GPUHolders.line(holders))"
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
        lines.append(running ? "Steinra: running" : "Steinra: not running (last look \(Int(now.timeIntervalSince(s.time))) s ago)")
        let pressure = ["unknown", "normal", "yellow", "red"][s.pressure.rawValue]
        lines.append("memory: \(s.availableRAM.map(gb) ?? "?") free · pressure \(pressure)")
        lines.append("GPU: \(s.gpuBusy.map { "\(Int($0.rounded())) % busy" } ?? "not read")")
        // T94: nothing new starts at the hot line, and the conductor eases off a running job there (the Mac's SoC
        // dies, Windows' hottest sensor, T116).
        if let c = s.hottestSoC { lines.append("\(heated): \(Int(c.rounded())) °C" + (Heat.isHot(c) ? " — hot, nothing new starts" : "")) }
        // T82-Mac: only while a GPU job has waited 10 min for it — so the agent can tell the owner who holds it.
        if let holders = s.gpuHolders, !holders.isEmpty { lines.append("GPU held by: \(GPUHolders.line(holders))") }
        lines.append("running: \(s.running.count)")
        for j in s.running {
            lines.append("  \(j.name)\(j.gpu ? " [GPU]" : j.gpuSeen == true ? " [GPU seen, asked without --gpu]" : "") · pid \(j.pid.map(String.init) ?? "starting") · needs \(gb(j.needRAM))\(j.paused ? " · PAUSED (memory pressure, heat or the owner)" : "")\(from(j.folder))")
        }
        lines.append("waiting: \(s.waiting.count)")
        for w in s.waiting {
            let ask = w.need.map { n in " — asks \(gb(n))" + (w.startsAt.map { ", starts at \(gb($0)) free" } ?? "") } ?? ""
            lines.append("  #\(w.place) \(w.name)\(ask) — \(describe(w.wait))\(from(w.folder))")
        }
        return lines.joined(separator: "\n")
    }

    /// " · from ~/Desktop/Projects/x": the folder a job was asked from, so the owner and the agents see which project,
    /// and so which agent, runs it; the home folder reads as ~. Empty for a state written before the field.
    static func from(_ folder: String?, home: String = NSHomeDirectory()) -> String {
        guard let folder, !folder.isEmpty else { return "" }
        let shown = folder == home ? "~" : folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder
        return " · from \(shown)"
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
