import Foundation
import PulseCore

/// What the `steinra` command prints for agents and terminals, on the Mac and on Windows (T27; shared since T51 part 4,
/// so both platforms' agents read the same lines). English like every developer tool's: never shown on the owner's
/// screen (NoStrayWordsTests lists this folder).
public enum GateText {
    /// What the machine is called in these lines.
    #if os(Windows)
    public static let machine = "PC", system = "Windows"
    #else
    public static let machine = "Mac", system = "macOS"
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
              waits until Steinra says the GPU, the RAM and the processor are enough, then runs COMMAND here (its output
              and exit code are the command's own). --ram: the most memory the job takes (default 4; 1 GB = 1,024 MB
              here and in every size steinra says); --gpu: it keeps the GPU busy. While the processor is full, jobs
              without --gpu run one after another.
              --name: the same name each time for the same kind of job ("nightly-tests", not "nightly-tests-41"): after
              its first run the owner sees when it ends, after three one of under two minutes waits for no long one.
              --at: a timed job, run once no earlier than TIME (HH:MM = the next such time, YYYY-MM-DDTHH:MM local, or
              ISO 8601 with a zone; at most 7 days ahead). It goes on in the background and this returns at once with its
              id and log; the owner is notified and can cancel it. It survives Steinra being quit, not a restart.
          steinra status [--json]
              free memory, memory pressure, GPU load, and the jobs waiting and running.
          steinra mcp
              an MCP server on stdin/stdout with the tools gpu_status, run_job, job_status and cancel_job.
        exit codes: the command's own; 75 when Steinra is not running; 64 for a usage mistake.
        as a job ends, the most memory it held is said on stderr when --ram was too small or more than twice too large; MCP's job_status always says it.
        a job the owner cancels or stops in Steinra ends with that on stderr and in job_status: do not run it again unless the owner asks.
        """ + windowsNote

    /// Git Bash rewrites an argument such as `/c` into `C:/` before a Windows program sees it (MSYS path conversion):
    /// `steinra run -- cmd /c "…"` started a bare cmd on the laptop (2026-11-28).
    #if os(Windows)
    static let windowsNote = "\nonly while Settings lets Steinra ease jobs off: a job of 2 GB at the most, by --ram and by what its earlier runs held, starts beside a big one even while memory is full, one at a time."
        + "\non a PC whose graphics card has memory of its own Steinra measures what each job holds there: a job waits while those on the card leave less than its earlier runs held (a first run with --gpu: its project's; the first of a project waits until none is on it)."
        + "\nfrom Git Bash: write cmd's /c as //c, or run the command line with bash -lc \"…\" instead."
    #else
    static let windowsNote = ""
    #endif

    public static func gb(_ bytes: UInt64) -> String { String(format: "%.1f GB", Double(bytes) / Double(1 << 30)) }
    /// The least that `gb` does not write as "0.0 GB".
    static let leastTold: UInt64 = (1 << 30) / 10

    /// A reading from state.json as a whole number; "?" for one no number fits (a forged or broken file, T202).
    static func whole(_ x: Double) -> String { wholeNumber(x).map(String.init) ?? "?" }

    /// What a job's most memory says of its ask, so that the next one is a measured one (T238); nil when the ask was about right: a line at every end would stand where a
    /// script that reads `2>&1 | tail -1` looks for the job's own.
    /// - asked: nil asked for the default. - exit: one that failed may not have come to its most, so nothing is said of too much.
    /// - physical: an ask that leaves no margin is refused (`Gate.ramProblem`), and a job may have held more than that.
    public static func askNote(most: UInt64, asked: UInt64?, exit: Int32, physical: UInt64) -> String? {
        let ask = asked ?? Gate.defaultNeed
        // "4.0 GB, asked 4.0 GB" is no miss. Under 2 GB a job starts nearly always.
        let isShort = most > ask && gb(most) != gb(ask), isTooMuch = most < ask / 2 && ask >= 2 << 30 && exit == 0
        guard isShort || isTooMuch else { return nil }
        func halves(_ bytes: UInt64) -> Double { Double(bytes) / Double(1 << 30) * 2 }
        let wanted = max(0.5, halves(most).rounded(.up) / 2), room = halves(physical > Gate.margin ? physical - Gate.margin : 0).rounded(.down) / 2
        let said = "most memory \(gb(most)), asked \(gb(ask)): next time --ram "
        func number(_ x: Double) -> String { String(format: x == x.rounded() ? "%.0f" : "%.1f", x) }
        return wanted > room ? said + number(max(0.5, room)) + ", the most this \(machine) can be asked for" : said + number(wanted)
    }

    /// What a running job's agent hears as Steinra or the owner pauses it, and as it goes on (T266): nothing said so. A job that had asked 3 GB and held 14 stood under red memory,
    /// its agent waited for it, and it was the job itself that kept the memory red.
    /// - most: the most memory it has held so far; nil where nobody counts it. - asked: nil asked for the default.
    public static func stands(_ paused: Bool, in state: GateState, most: UInt64?, asked: UInt64?) -> String {
        guard paused else { return "the job goes on" }
        let isRed = state.pressure == .critical
        guard isRed || Heat.isHot(state.hottestSoC) else { return "the job is paused, by the owner or by Steinra for a while" }
        let head = "the job is paused: " + (isRed ? "memory is red" : "the \(machine) is too hot"), ask = asked ?? Gate.defaultNeed
        guard isRed, let most, most > ask, gb(most) != gb(ask) else { return head + "; it goes on by itself once that is over" }
        return head + ", and it has held \(gb(most)) where it asked \(gb(ask)). Paused it gives nothing back: if it is what fills the memory, end it and run it with less"
    }

    /// A job whose program has given its exit code and is still there: its agent ends it, for Steinra ends nothing by itself. The two commands an agent takes first do nothing to such a
    /// program, the second without a word (measured 2026-12-27, T341).
    public static func hangs(pid: Int32, exit: Int32) -> String {
        "the job has ended (exit \(exit)), but its program hangs in its own exit and is still there with the memory it holds: end it with powershell -Command \"(Get-Process -Id \(pid)).Kill()\""
            + " — taskkill and Stop-Process leave it"
    }

    /// What the agent of a job he stopped himself hears from its client and from MCP's job_status (T258): the words of a waiting job's Cancel (`GateWaitEnd.cancelledByOwner`).
    public static let stoppedByOwner = "stopped by the owner in Steinra — do not run it again unless the owner asks"

    /// Which of the two amounts on `status`'s memory line a job is short of (`promised` of `GateWait.memory`).
    static func kind(_ promised: Bool?) -> String { promised == true ? "left to commit" : "free" }

    public static func describe(_ wait: GateWait?) -> String {
        switch wait {
        case .none: return "fits — starts at the next look"
        case .pressure(let p): return "memory pressure is \(p == .critical ? "red" : "yellow") — waiting for it to calm"
        case .memory(_, let available, let startsAt, let promised):
            return "\(gb(Gate.toldFree(available, under: startsAt))) \(kind(promised)), short of its start — waiting for memory"
        case .gpuBusy(let p, let limit?):
            let beside = limit < Gate.gpuLimitIdle ? " while a render runs" : ""
            return "GPU is \(whole(p)) % busy — starts under \(whole(limit)) %\(beside)"
        case .gpuBusy(let p, nil): return "GPU is \(whole(p)) % busy — waiting for it to free up"
        case .gpuJobStarting: return "another GPU job is starting — waiting for it to load"
        case .heat(let c): return "the \(heated) is at \(whole(c)) °C — starts once it is under \(Int(Heat.hotAt)) °C"
        case .gamerMode: return "the owner's gamer mode is on — starts once he turns it off"
        case .nearLine(let first, let gap):
            // Held for a job that waits for no memory (the owner's first project, T209): nothing is short.
            return "fits, held so \(first) can start first\(gap > 0 ? " — it is \(gb(max(gap, leastTold))) short" : ""); held at most \(Int(Gate.nearLineHold / 60)) min"
        case .cpuBusy(let p, let behind):
            return "the processor is \(whole(p)) % busy and \(behind) works on it — starts once that ends or the processor is under \(Int(Gate.cpuFull)) %; held at most \(Int(Gate.cpuHold / 60)) min"
        case .card(let need, let free):
            return "the graphics card has \(gb(Gate.toldFree(free, under: need))) of its own memory left beside the jobs on it, and this one is counted with \(gb(need)) — starts once there is room for both"
        case .behind(let job): return "the owner put it behind \(job) in Steinra — starts by itself once that has ended and there is room; nothing is wrong with it"
        case .unread: return "Steinra has not read the \(machine) yet"
        case .timed(let at): return "timed — starts at \(GateClock.local(at)) or later, when the GPU and RAM allow"
        }
    }

    /// A waiting job's line, naming who holds the GPU once Steinra has read it (T82-Mac: only for a GPU wait of 10 min), and who uses
    /// the processor most while it waits for heat (T208). One place for the client's own line and MCP's job_status.
    public static func describe(_ wait: GateWait?, in state: GateState?) -> String {
        if case .pressure? = wait, let spilling = state?.spilling {
            return "memory runs over: \(system) moved \(gb(spilling)) of it to the SSD in the last minute — nothing new starts until that stops"
        }
        return named(wait, in: state).map { describe(wait) + "; " + $0 } ?? describe(wait)
    }

    /// A row of `steinra status` and MCP's job_status.
    public static func describe(_ job: GateState.Waiting, in state: GateState? = nil, now: Date = Date()) -> String {
        guard job.isStopped == true else { return describe(job.wait, in: state) + (expected(job, in: state, now: now).map { "; " + $0 } ?? "") + (raised(job).map { "; " + $0 } ?? "") }
        let stands = "its steinra run is stopped (Ctrl-Z) — "
        // Before its time it does not start either: "starts once that goes on" sent the agent to a job that then stood for hours (T235).
        if case .timed(let at) = job.wait { return stands + "timed: starts at \(GateClock.local(at)) or later, once that goes on (fg)" }
        return stands + "keeps its place, starts once that goes on (fg)"
    }

    /// Its agent's own number was overruled (T350): a suite asked with one emulator waited for the 13.4 GB of its runs with two, and its line said "asks 13.4 GB" alone. nil where the ask stands.
    static func raised(_ job: GateState.Waiting) -> String? {
        guard case .memory? = job.wait, let asked = job.asked, let need = job.need else { return nil }
        return "it waits for the \(gb(need)) its earlier runs held, not for the \(gb(asked)) asked — a run of another kind gets a --name of its own"
    }

    /// When a waiting job is likely to start (T315): what its agent plans by, instead of taking the wait for a hang and asking a second time. nil where the reason says it all.
    static func expected(_ job: GateState.Waiting, in state: GateState? = nil, now: Date) -> String? {
        let stay = "keep waiting, do not start it a second time"
        if let at = job.expectedAt {
            return "expected to start within about \(max(1, Int((at.timeIntervalSince(now) / 60).rounded(.up)))) min\(job.expectedAfter.map { ", once \($0) ends" } ?? "") — \(stay)"
        }
        switch job.wait {
        case .memory, .pressure, .cpuBusy, .nearLine, .gpuBusy, .gpuJobStarting, .card:
            return (job.expectedAfter.map { "no time can be said: nobody knows how long \($0) still takes" } ?? "no time can be said: no job here gives it the room by ending")
                + (unasked(job, in: state).map { "; " + $0 } ?? "") + " — \(stay)"
        default: return nil
        }
    }

    /// Who holds memory without having asked, for a job that waits for memory and nobody at the gate can say when it gets it (T334): their agents are the ones to ask.
    static func unasked(_ job: GateState.Waiting, in state: GateState?) -> String? {
        guard case .memory? = job.wait, let outside = state?.outside, !outside.isEmpty else { return nil }
        return "outside the line " + outsideLine(outside)
    }

    /// The three biggest; the names and folders are other programs' words.
    static func outsideLine(_ outside: [GateState.Outside]) -> String {
        outside.prefix(3).map { o in "\(JobName.oneLine(o.name)) holds \(gb(o.bytes))\(o.of.map { " (\(JobName.oneLine($0)))" } ?? "")" }.joined(separator: ", ")
            + (outside.count > 3 ? " and \(outside.count - 3) more" : "")
    }

    /// A row of what Steinra holds (T314).
    static func describe(_ h: GateState.Hold) -> String {
        let why = switch h.why {
        case .owner: "the owner paused it — only he wakes it"
        case .behind: "the owner put it behind \(h.behind ?? "another job") — goes on by itself once that has ended"
        case .order: "it waits its turn in the owner's run order — goes on by itself once there is room"
        case .memory: "memory is short — goes back by itself once that is over"
        case .heat: "the \(heated) is hot — goes back by itself once it has cooled"
        case .first: "the owner put another project first — at full speed again once that one rests"
        }
        let how = h.isPaused ? "stands still" + (h.since.map { " since " + GateClock.local($0) } ?? "") : "runs slowed"
        return "\(JobName.oneLine(h.name)) · pid \(h.pid) · \(how): \(why); it does not hang, do not start it a second time"
    }

    /// The programs a wait is for; nil while Steinra names none.
    static func named(_ wait: GateWait?, in state: GateState?) -> String? {
        switch wait {
        case .gpuBusy: state?.gpuHolders.flatMap { $0.isEmpty ? nil : "held by " + GPUHolders.line($0) }
        case .heat: state?.heatMakers.flatMap { $0.isEmpty ? nil : "processor used most by " + HeatMakers.line($0) }
        case .card: state.flatMap(onCard)
        default: nil
        }
    }

    /// The jobs on the graphics card with what each holds of its memory now, the biggest first (T357): whose end a waiting one waits for.
    static func onCard(_ s: GateState) -> String? {
        let there = s.running.filter { ($0.mostCard ?? 0) >= CardMemory.least }.sorted { ($1.card ?? 0, $0.name) < ($0.card ?? 0, $1.name) }
        return there.isEmpty ? nil : "on it now " + there.prefix(3).map { "\(JobName.oneLine($0.name)) with \(gb($0.card ?? 0))" }.joined(separator: ", ")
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

    /// Closed for an install or an update, Steinra is back in a moment and a job asked meanwhile waits for it (`Gate.whileStale`): for that half minute its
    /// agents were told "not running", as of one that is gone (T262).
    static func startsAgain(_ state: GateState?, now: Date) -> Bool {
        state.map { !$0.isFresh(now: now) && Gate.whileStale(startAfter: nil, state: $0, now: now, reopens: 0) == .keepWaiting } ?? false
    }

    /// Why a job that ran is gone (T361): its agent's chat came back with the computer and knows of no crash.
    static func describe(_ c: SystemCrash) -> String {
        let named = [c.stop.map { "stop \($0)" }, c.driver.map { "driver \($0)" }].compactMap { $0 }.joined(separator: ", ")
        return "\(system) crashed\(c.last.map { " at about \(GateClock.local($0))" } ?? "") and was up again at \(GateClock.local(c.back))\(named.isEmpty ? "" : " (\(named))"): what ran then is gone"
            + (c.jobs.isEmpty ? "" : ", of the line " + c.jobs.map(JobName.oneLine).joined(separator: ", ")) + " — start again what is still needed"
    }

    /// `steinra status` and MCP's gpu_status.
    public static func status(_ s: GateState, running: Bool, now: Date = Date()) -> String {
        var lines: [String] = []
        let ago = whole(now.timeIntervalSince(s.time)) + " s ago"
        lines.append(running ? "Steinra: running" : startsAgain(s, now: now) ? "Steinra: starting again (closed \(ago) for an install or an update); `steinra run` waits for it"
            : "Steinra: not running (last look \(ago))")
        if let crash = s.crash, crash.isForAgents(at: now) { lines.append(describe(crash)) }
        let pressure = ["unknown", "normal", "yellow", "red"][s.pressure.rawValue]
        let promise = s.commitFree.map { ", \(gb($0)) left to commit" } ?? ""
        let kept = s.running.compactMap(\.stillGrows).reduce(0, +)
        lines.append("memory: \(s.availableRAM.map(gb) ?? "?") free\(promise) · pressure \(pressure)" + (gb(kept) != gb(0) ? " · \(gb(kept)) of it kept for running jobs that still grow" : ""))
        if let spilling = s.spilling { lines.append("memory runs over to the SSD: \(gb(spilling)) in the last minute — nothing new starts until that stops") }
        lines.append("GPU: \(s.gpuBusy.map { "\(whole($0)) % busy" } ?? "not read")" + (s.card.map { " · \(gb($0.free)) free of the card's own \(gb($0.total)) of memory" } ?? ""))
        if let cpu = s.cpuBusy { lines.append("processor: \(whole(cpu)) % busy" + (cpu >= Gate.cpuFull ? " — full, jobs without --gpu take turns" : "")) }
        // T94: nothing new starts at the hot line, and the conductor eases off a running job there (the Mac's SoC
        // dies, Windows' hottest sensor, T116).
        if let c = s.hottestSoC { lines.append("\(heated): \(whole(c)) °C" + (Heat.isHot(c) ? " — hot, nothing new starts" : "")) }
        // T208: only while a job waits for it.
        if let makers = s.heatMakers, !makers.isEmpty { lines.append("processor used most by: \(HeatMakers.line(makers))") }
        // T82-Mac: only while a GPU job has waited 10 min for it — so the agent can tell the owner who holds it.
        if let holders = s.gpuHolders, !holders.isEmpty { lines.append("GPU held by: \(GPUHolders.line(holders))") }
        if let outside = s.outside, !outside.isEmpty { lines.append("outside the line: \(outsideLine(outside))") }
        // T209: an agent that waits longer than usual can tell why, and one of that project that it is not held for the others.
        if let folder = s.firstProject {
            lines.append("first: \(JobName.oneLine(HomePath.tilde(folder)))\(s.firstUntil.map { " until " + GateClock.local($0) } ?? "") — put first by the owner: its jobs go ahead, the others run slowed while it works")
        }
        lines.append("running: \(s.running.count)")
        for j in s.running {
            lines.append("  \(j.name)\(j.gpu ? " [GPU]" : j.gpuSeen == true ? " [GPU seen, asked without --gpu]" : "") · pid \(j.pid.map(String.init) ?? "starting") · needs \(gb(j.needRAM))\((j.card ?? 0) >= CardMemory.least ? " · \(gb(j.card ?? 0)) on the card" : "")\(j.paused ? " · PAUSED (memory pressure, heat or the owner)" : "")\(from(j.folder))")
        }
        // Closed, it holds nobody: it wakes them as it goes (T314).
        if running, let holds = s.holds, !holds.isEmpty {
            lines.append("held by Steinra: \(holds.count)")
            for h in holds { lines.append("  " + describe(h)) }
        }
        lines.append("waiting: \(s.waiting.count)")
        for w in s.waiting {
            var promised: Bool?
            if case .memory(_, _, _, let one) = w.wait { promised = one }
            let ask = w.need.map { n in " — asks \(gb(w.asked ?? n))" + (w.asked == nil ? "" : ", counts with \(gb(n))") + (w.startsAt.map { ", starts at \(gb($0)) \(kind(promised))" } ?? "") } ?? ""
            lines.append("  #\(w.place) \(w.name)\(ask) — \(describe(w, in: s, now: now))\(from(w.folder))")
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
