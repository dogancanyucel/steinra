import Foundation

/// Which jobs of My jobs are heard as they end (T292; owner, 2026-12-24: a sound when a job ends, on every card), his choice in Settings.
public enum JobSound: String, CaseIterable, Sendable {
    case off, every, minute, fiveMinutes

    public static let key = "jobSound"  // not words: the settings' own key
    /// On his Mac 3,088 commands of ten seconds and more ended on 2026-12-24, one in 13 s in the busiest hour; 669 of them had run for a minute.
    public static let standard = JobSound.minute

    /// How long a job has run before its end is heard; nil: none is.
    public var shortest: TimeInterval? {
        switch self {
        case .off: nil
        case .every: 0
        case .minute: 60
        case .fiveMinutes: 300
        }
    }

    /// How often the list of processes is read for new jobs while no page does: often enough to know a job of the shortest length before it ends, though the timer comes up to a tenth
    /// late (`WorkControl.schedule`) and the read takes its time: every 50 s, one of 60 to 65 s could end unseen. Its end needs no look, the system tells it.
    public var pace: TimeInterval? { shortest.map { min(60, max(5, ($0 - ActiveWork.minCommandAge) * 0.85)) } }
}

/// Tells from one list of processes to the next which jobs of My jobs have ended by themselves (T292).
public struct JobEnds: Sendable, Equatable {
    public struct Job: Sendable, Equatable {
        public var key: JobKey
        /// Its whole tree.
        public var pids: Set<Int32>
        /// It waits for the gate's grant or for another render: ended now, it has never run.
        public var waits: Bool
        /// Nothing that started it runs any more (`WorkItem.isLeftBehind`).
        public var isLeftBehind: Bool
        /// The gate's name for it, by which its record says how it ended.
        public var request: String?

        public init(key: JobKey, pids: Set<Int32>, waits: Bool = false, isLeftBehind: Bool = false, request: String? = nil) {
            self.key = key; self.pids = pids; self.waits = waits; self.isLeftBehind = isLeftBehind; self.request = request
        }

        /// - now: as the list was read. A start nobody has read is no time to count from.
        func hasRun(_ time: TimeInterval, by now: Date) -> Bool { time <= 0 || key.started > 0 && now.timeIntervalSince1970 - key.started >= time }
    }

    /// One sound for what ends within this time: a job, the script around it and the one around that end within seconds of each other.
    public static let together: TimeInterval = 10

    private var last: [JobKey: Job] = [:]
    private var quietSince: Date?

    public init() {}

    /// The jobs to be heard now: each has ended since the last look, by itself, after running as long as he wants. Empty within `together` of the last sound, and beside one he stopped.
    /// - jobs: the ones on the page. - living: every process of the list. - gone: those the system said have ended, though the list may still hold them.
    /// - isTold: whether anybody can say by now how it ended: a job of the gate's whose `steinra run` has not written its record yet is judged at the next look, or one that its agent
    ///   had cancelled was heard as done (T300). - isStopped: whether he stopped it himself; what ends with it is his doing too.
    public mutating func look(_ jobs: [Job], living: Set<JobKey>, gone: Set<JobKey> = [], shortest: TimeInterval, now: Date, isTold: (Job) -> Bool = { _ in true },
                              isStopped: (JobKey) -> Bool) -> [Job] {
        let before = last.values
        last = Dictionary(jobs.filter { !gone.contains($0.key) }.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let over = before.filter { gone.contains($0.key) || !living.contains($0.key) }, untold = over.filter { !isTold($0) }
        let ended = over.filter { !untold.contains($0) }
        defer { for job in untold { last[job.key] = job } }
        if ended.contains(where: { isStopped($0.key) }) {
            quietSince = now
            return []
        }
        // `cat x | python y`: the row went on under its other command's name. A server it left in the background does not hold its end back.
        let goesOn = Set(last.values.filter { !$0.isLeftBehind }.flatMap(\.pids))
        let heard = ended.filter { !$0.waits && $0.hasRun(shortest, by: now) && goesOn.isDisjoint(with: $0.pids) }
        guard !heard.isEmpty, !(quietSince?.isWithin(Self.together, of: now) ?? false) else { return [] }
        quietSince = now
        return heard.sorted { $0.key.started < $1.key.started }
    }

    /// Whether it still has an end to tell of.
    public func knows(_ key: JobKey) -> Bool { last[key] != nil }

    /// An agent ended its own job: what stands around that job ends now too, and none of it is heard.
    public mutating func hush(at now: Date) { quietSince = now }
}
