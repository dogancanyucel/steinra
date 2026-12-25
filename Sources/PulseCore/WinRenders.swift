import Foundation

/// render-run's jobs on Windows' My jobs (T306; owner, 2026-12-25: there are no renders on the page): since every background job of his agents is started by `render-run.sh`, its record
/// says of each what the process list cannot: the name it was given, how many frames there are to be and where they are written.
public enum WinRenders {
    /// A path of Git Bash's ("/c/Users/me", "/tmp/x") as Windows has it, a Windows path as it is; nil for one that lies in Git Bash's own folders.
    /// - temp: what Git Bash calls /tmp, his own temporary folder.
    public static func path(_ unix: String, temp: String) -> String? {
        guard unix.hasPrefix("/") else { return unix.isEmpty ? nil : unix.replacingOccurrences(of: "/", with: "\\") }
        let parts = unix.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let first = parts.first else { return nil }
        let rest = parts.dropFirst().map { "\\" + $0 }.joined()
        if first == "tmp" { return temp + rest }
        guard first.count == 1, let letter = first.first, letter.isASCII, letter.isLetter else { return nil }
        return first.uppercased() + ":" + (rest.isEmpty ? "\\" : rest)
    }

    /// `bash [-x] …/render-run.sh run … -- <command>`: the command, as one line; nil for any other program, the record of which could have it paused in the render's place.
    public static func command(_ arguments: [String]?) -> String? {
        guard let words = arguments?.dropFirst().drop(while: { $0.hasPrefix("-") }), let script = words.first, script.split(whereSeparator: { "/\\".contains($0) }).last == "render-run.sh",
              words.dropFirst().first == "run", let line = words.last else { return nil }
        return line
    }

    /// A job as the page lists it, or one that waits at the gate by its `steinra run`.
    public struct Job: Sendable {
        public var pid: Int32, name: String, started: Date?
        public init(pid: Int32, name: String, started: Date?) { self.pid = pid; self.name = name; self.started = started }
    }

    /// Whose run each job is: by the name both were given, else by the line its watchdog was given to run (`asked`), which is the run's own command. Git Bash leaves no parent between the
    /// two for a walk to find.
    /// - commands: of each run. - asked: read only of a job whose name is no run's.
    public static func link(_ runs: [RenderRun], commands: [Int32: String], jobs: [Job], asked: (Int32) -> String?) -> [Int32: Int32] {
        guard !runs.isEmpty else { return [:] }
        var out: [Int32: Int32] = [:]
        for job in jobs {
            // A run that began after the job is another one of that name.
            let older = runs.filter { r in job.started.map { r.state.start <= $0 + 5 } ?? false }.sorted { $0.state.start > $1.state.start }
            guard !older.isEmpty else { continue }
            if let run = older.first(where: { $0.state.name == job.name }) { out[job.pid] = run.id; continue }
            guard let line = asked(job.pid) else { continue }
            out[job.pid] = older.first { commands[$0.id] == line }?.id
        }
        return out
    }

    /// The runs the page shows: one that a job of the page is, and a render nobody's row stands for. Any other - a server that stands apart, a script between two steps - has its programs' rows.
    /// Of several jobs one is the run: the one of its name, else the first to begin, which is the script around the others. Those keep rows of their own; with none of them the run was a row
    /// more, without a button and on no chat's card (F84b2).
    /// - Returns runs: what `JobCards` is told of them.
    public static func shown(_ all: [RenderRun], links: [Int32: Int32], work: [WorkItem], clients: Set<Int32>) -> (renders: [RenderRun], work: [WorkItem], runs: RenderRuns) {
        func rank(_ w: WorkItem, in run: RenderRun) -> (Int, Double, Int32) { (w.name == run.state.name ? 0 : 1, w.started?.timeIntervalSince1970 ?? .infinity, w.pid) }
        let stands = Dictionary(all.compactMap { run in
            work.filter { links[$0.pid] == run.id }.min { rank($0, in: run) < rank($1, in: run) }.map { ($0.pid, run.id) }
        }, uniquingKeysWith: { a, _ in a })
        var work = work
        for i in work.indices { work[i].wrapper = stands[work[i].pid] }
        let running = Set(work.compactMap(\.wrapper)), waiting = links.filter { clients.contains($0.key) }
        let atGate = Set(waiting.values).subtracting(running)
        return (all.filter { running.contains($0.id) || atGate.contains($0.id) || $0.state.isRender && !$0.state.atGate }, work, RenderRuns(waiting: atGate, inGateJob: running, clients: waiting))
    }
}

extension RenderState {
    /// It draws frames: Blender, Unreal, HyperFrames or ffmpeg, or one that was told how many there are to be. render-run calls every other job's engine "other".
    public var isRender: Bool { hasEngine || frames != nil }
    /// render-run knew what draws them.
    public var hasEngine: Bool { engine != "other" }  // not words: render-run's own word
}
