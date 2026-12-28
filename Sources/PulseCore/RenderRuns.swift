import Foundation

/// What render-run's renders really do, seen in the process list (T205). Its own file says "running" from the first step to the last: a
/// script that only waited for another render stood on My jobs as a second render for 1 h 50 min, and the gate held GPU jobs to the
/// stricter limit for it (2026-12-22).
public struct RenderRuns: Sendable, Equatable {
    /// They wait, for the gate's grant or for another render (`render-run.sh wait`), and render nothing.
    public var waiting: Set<Int32>
    /// The render is a gate job with a row of its own, which is the one paused, queued and eased off: the script around it only waits for
    /// it, and "Paused" on the script's row stood beside a render that ran on.
    public var inGateJob: Set<Int32>
    /// The gate's clients under them, each with its render: a render that waits in the gate's line has its row there (T226).
    public var clients: [Int32: Int32]
    /// The render heavy-run runs, or that runs heavy-run, under the render's own name: the same job, whose earlier runs heavy-run knows (T224).
    public var heavy: [Int32: HeavyHold]
    /// They render nothing: a suite, an install, an emulator, a recorder. Since 2026-12-24 every background job of the agents starts through render-run, 467 in three days and not one a
    /// render; each held the gate to its stricter GPU limit, and an idle Mac was never idle (T337).
    public var noRender: Set<Int32>
    public init(waiting: Set<Int32> = [], inGateJob: Set<Int32> = [], clients: [Int32: Int32] = [:], heavy: [Int32: HeavyHold] = [:], noRender: Set<Int32> = []) {
        (self.waiting, self.inGateJob, self.clients, self.heavy, self.noRender) = (waiting, inGateJob, clients, heavy, noRender)
    }

    /// - renders: render-run's live processes. - work: the rows found in the same list. - heavyNames: as `ActiveWork.find` has them.
    /// - names: each render's own name. - engines: what render-run read out of each one's command: "blender", or "other" for a script, which renders while a render program runs in it.
    public static func read(_ renders: [Int32], rows: [ProcessRow], work: [WorkItem], heavyNames: [Int32: String] = [:], names: [Int32: String] = [:],
                            engines: [Int32: String] = [:], arguments: (Int32) -> [String]?) -> RenderRuns {
        guard !renders.isEmpty else { return RenderRuns() }
        let atWork = renderThemselves(Set(renders), rows: rows)
        return RenderRuns(waiting: ActiveWork.waitingAtGate(rows, renderRuns: Set(renders), pausedToo: true, arguments: arguments).intersection(renders),
                          inGateJob: Set(work.filter(\.viaGate).compactMap(\.wrapper)).intersection(renders).subtracting(atWork),
                          clients: clients(under: Set(renders), rows: rows), heavy: heavy(renders, rows: rows, heavyNames: heavyNames, names: names),
                          noRender: Set(renders.filter { engines[$0] == "other" }).subtracting(atWork))  // not words: render-run's own
    }

    /// A hold of another name is one step of the script's and ends before it.
    static func heavy(_ renders: [Int32], rows: [ProcessRow], heavyNames: [Int32: String], names: [Int32: String]) -> [Int32: HeavyHold] {
        guard !heavyNames.isEmpty else { return [:] }
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a }), table = ProcessTree.children(rows)
        func isAbove(_ pid: Int32, _ below: Int32) -> Bool {
            var at = byPID[below]
            for _ in 0..<ActiveWork.depth {
                guard let now = at, now.pid > 1 else { return false }
                if now.pid == pid { return true }
                at = byPID[now.ppid]
            }
            return false
        }
        return Dictionary(renders.compactMap { r in
            heavyNames.first { $0.value == names[r] && (isAbove(r, $0.key) || isAbove($0.key, r)) }
                .flatMap { h in byPID[h.key].flatMap { HeavyHold.of([$0], names: heavyNames, children: table) } }.map { (r, $0) }
        }, uniquingKeysWith: { a, _ in a })
    }

    /// The nearest of these renders above each of the gate's clients.
    static func clients(under renders: Set<Int32>, rows: [ProcessRow]) -> [Int32: Int32] {
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Int32: Int32] = [:]
        for client in rows where ActiveWork.isRelay(client.path) {
            var above = byPID[client.ppid]
            for _ in 0..<ActiveWork.depth {
                guard let a = above, a.pid > 1 else { break }
                if renders.contains(a.pid) { out[client.pid] = a.pid; break }
                above = byPID[a.ppid]
            }
        }
        return out
    }

    /// Those with a render program under them that no gate client stands above: a script that renders beside its step at the gate had
    /// no Pause and counted as no render (T206).
    static func renderThemselves(_ renders: Set<Int32>, rows: [ProcessRow]) -> Set<Int32> {
        let byPID = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var out = Set<Int32>()
        for r in rows where ActiveWork.isRenderProgram(ActiveWork.exe(r.path)) {
            var above = byPID[r.ppid]
            for _ in 0..<ActiveWork.depth {
                guard let a = above, a.pid > 1, !ActiveWork.isRelay(a.path) else { break }
                if renders.contains(a.pid) { out.insert(a.pid); break }
                above = byPID[a.ppid]
            }
        }
        return out
    }

    /// For the menu bar, which shows a render's time left with My jobs closed: which ones wait and which stand still, from a list read
    /// now. What My jobs had last seen could be hours old: a render that had waited then stayed off the menu bar for all of its
    /// run (T206).
    public static func glance(_ renders: [Int32], rows: [ProcessRow], arguments: (Int32) -> [String]?) -> (waiting: Set<Int32>, stopped: Set<Int32>) {
        guard !renders.isEmpty else { return ([], []) }
        return (ActiveWork.waitingAtGate(rows, renderRuns: Set(renders), pausedToo: true, arguments: arguments).intersection(renders),
                Set(rows.filter(\.isStopped).map(\.pid)).intersection(renders))
    }

    /// Whose pause its row shows: the gate job's inside it, or its own when it renders by itself beside one (T206).
    public func judged(_ render: Int32, own: JobKey, inside: [JobKey]) -> [JobKey] { inside.isEmpty || isOwn(render) ? [own] : inside }

    /// Whether the row's own Pause and the run order mean anything: something renders under it that no other row stands for.
    public func isOwn(_ render: Int32) -> Bool { !waiting.contains(render) && !inGateJob.contains(render) }
}
