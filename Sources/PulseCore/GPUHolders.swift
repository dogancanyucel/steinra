import Foundation

/// A process that keeps the GPU busy, as named to an agent whose GPU job has waited long (T82, Noodlewhy's idea
/// 2026-11-28): the agent can tell the owner who holds the GPU instead of only "GPU is 97 % busy".
public struct GPUHolder: Codable, Sendable, Equatable {
    public var pid: Int32
    public var name: String
    /// Share of the GPU's time over the last two reads, 0…100.
    public var percent: Double
    public init(pid: Int32, name: String, percent: Double) { self.pid = pid; self.name = name; self.percent = percent }
}

/// Who holds the GPU, from two reads of each process's accumulated GPU time (`AGXDeviceUserClient` › `AppUsage`,
/// nanoseconds: over 5 s of a Metal load the shares summed to 99.6 % beside a 99 % meter, measured 2026-12-05).
public enum GPUHolders {
    /// A GPU job waiting this long gets its holders named; earlier, a busy GPU is the ordinary case and costs no read.
    public static let askAfter: TimeInterval = 600
    /// Reads further apart than this say nothing about now (the gate looks every 5 s; a skipped look is not a gap).
    public static let maxGap: TimeInterval = 15
    /// Below this share a process is noise (the desktop's own frames) and is left out.
    public static let minPercent: Double = 2
    public static let maxListed = 3

    /// One read: accumulated GPU nanoseconds per process, and each process's name.
    public struct Reading: Sendable, Equatable {
        public var at: Date
        public var gpuNanos: [Int32: UInt64]
        public var names: [Int32: String]
        public init(at: Date, gpuNanos: [Int32: UInt64], names: [Int32: String]) {
            self.at = at; self.gpuNanos = gpuNanos; self.names = names
        }
    }

    /// The biggest holders between two reads, biggest first; nil when the reads cannot be compared (too far apart, or
    /// out of order) — unknown, not "nobody holds it".
    public static func between(_ previous: Reading, _ current: Reading) -> [GPUHolder]? {
        let span = current.at.timeIntervalSince(previous.at)
        guard span > 0, span <= maxGap else { return nil }
        let holders = current.gpuNanos.compactMap { pid, now -> GPUHolder? in
            // A process absent from the first read started its GPU work inside the span: all of its time is new. A
            // smaller total means one of its GPU connections closed: its time in the span is unknown, so it is left out.
            let before = previous.gpuNanos[pid] ?? 0
            guard now > before else { return nil }
            let percent = min(100, Double(now - before) / (span * 1e9) * 100)
            guard percent >= minPercent else { return nil }
            return GPUHolder(pid: pid, name: current.names[pid] ?? "pid \(pid)", percent: percent)  // not words: read by agents
        }
        return Array(holders.sorted { ($0.percent, $1.pid) > ($1.percent, $0.pid) }.prefix(maxListed))
    }

    /// Whether a waiting GPU job has waited for the GPU itself (not memory, not its time) for `askAfter` — the only
    /// case that pays for a read. A timed job's wait starts at its time (`dueAt`, T44).
    public static func wanted(waiting: [GateRequest], reasons: [String: GateWait], now: Date) -> Bool {
        waiting.contains { r in
            guard r.gpu, case .gpuBusy = reasons[r.id] else { return false }
            return !r.dueAt.isWithin(askAfter, of: now)
        }
    }

    /// "Blender 82 % (pid 4120), WindowServer 6 % (pid 168)" — for `steinra status` and a waiting client's line.
    public static func line(_ holders: [GPUHolder]) -> String {
        holders.map { "\(JobName.oneLine($0.name)) \(wholeNumber($0.percent).map(String.init) ?? "?") % (pid \($0.pid))" }.joined(separator: ", ")  // not words: read by agents
    }
}

/// T95 (Cairn, 2026-12-06): a gate job asked without `--gpu` that uses the GPU anyway is counted as a GPU job from then
/// on, so a `--gpu` job waits beside it as beside any GPU job (`Gate.gpuLimitBesideRender`). A LoRA training run asked
/// on RAM only shared the GPU with an Unreal frame-time measurement and took its frames from ~16 to ~75 ms. Guessing
/// from the command (lora, torch, mlx) was ruled out: it misses and it hits wrongly.
public enum GPUUse {
    /// GPU time a job's processes have used in total before it counts as a GPU job. The total, not a share at one look:
    /// a training run's GPU-free phase (loading data) does not hide what it did before, and a Metal start-up or a
    /// thumbnail (well under a second) stays far below it. The GPU's time is shared out between its users: a full Metal
    /// load beside Unreal, Claude's window and WindowServer got 20–32 % of it, 0.4–0.64 s every 2 s (measured
    /// 2026-12-06), so 3 s is seen in 10–15 s where 10 s took 30–50 s and the live check missed it.
    public static let seenAfter: UInt64 = 3 * 1_000_000_000
    /// Parent steps walked from a GPU user to the job's own process, as far as every walk up a tree goes: 10 levels were seen (T223).
    static let maxDepth = ActiveWork.depth

    /// The jobs among `jobs` (id → the job's own process) whose processes, together, have used `seenAfter` of GPU time.
    /// `parent` gives a process's parent pid (nil or 0 when gone). A process that closed its GPU connection took its
    /// time with it, so the caller keeps every job found once (it stays a GPU job while it lives).
    public static func seen(jobs: [String: Int32], reading: GPUHolders.Reading, parent: (Int32) -> Int32?) -> Set<String> {
        guard !jobs.isEmpty else { return [] }
        let jobOf = Dictionary(jobs.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var used: [String: UInt64] = [:]
        for (pid, nanos) in reading.gpuNanos where nanos > 0 {
            var cur: Int32? = pid
            for _ in 0...maxDepth {
                guard let c = cur, c > 1 else { break }
                if let id = jobOf[c] { used[id, default: 0] += nanos; break }
                cur = parent(c)
            }
        }
        return Set(used.filter { $0.value >= seenAfter }.keys)
    }
}
