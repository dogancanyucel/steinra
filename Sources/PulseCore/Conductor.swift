import Foundation

/// The conductor (T30, owner 2026-11-16: "run macOS at full capacity and ease off the least needed job, because
/// macOS runs at the full red level"; the owner's answers): every render and command runs at full speed until
/// memory pressure turns red. Then, one step every `stepEvery` seconds while red lasts, the least needed job is slowed
/// (macOS background mode), then paused, then the next least needed is slowed, and so on; the most needed job is never
/// touched. After `stepEvery` of calm the last step is undone, one at a time, until everything runs at full speed again.
/// T94 (owner 2026-12-05): a hot chip counts as red too — the hottest SoC die at `Heat.hotAt` or above — and calm needs
/// it below `Heat.coolBelow` as well as normal pressure.
///
/// Pure: it decides one change per look, the caller sends it. Slowing frees no memory and a paused job keeps its
/// memory — both only stop a job from growing and give the CPU and GPU to the others; that is why it goes step by step.
public struct Conductor: Sendable, Equatable {
    public enum Level: Int, Sendable, Codable, Comparable {
        case slowed = 1, paused
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    /// One job the conductor may act on: a render or a command that runs now and that nobody else has paused.
    public struct Job: Sendable, Equatable {
        public var key: JobKey
        /// Its place in the owner's run order (0 = first); nil when it is not in one.
        public var place: Int?
        public init(key: JobKey, place: Int?) { self.key = key; self.place = place }
    }

    public enum Change: Sendable, Equatable {
        case slow(JobKey)
        case pause(JobKey)
        /// Back from paused to slowed.
        case resume(JobKey)
        /// Back to full speed.
        case unslow(JobKey)
    }

    /// Red this long before the next step, calm this long before a step is undone (the gate's calm wait, T27).
    public static let stepEvery: TimeInterval = 30

    public private(set) var levels: [JobKey: Level] = [:]
    /// The steps taken, oldest first; calm undoes the last one.
    public private(set) var steps: [(key: JobKey, to: Level)] = []
    /// Jobs the owner resumed or paused himself: his choice wins, the conductor leaves them alone.
    public private(set) var spared: Set<JobKey> = []
    /// Jobs the conductor had paused that the last step no longer saw (their row went away while they still run):
    /// the caller wakes the living ones, or they would stay frozen until "Resume all" (Fable review, 2026-11-17).
    public private(set) var letGo: [JobKey] = []
    private var lastStep: Date?
    private var calmSince: Date?
    /// The last heat read, so an unread look after a hot one holds the steps instead of undoing them.
    private var lastHeat: Double?

    public init() {}

    public static func == (a: Self, b: Self) -> Bool {
        a.levels == b.levels && a.spared == b.spared && a.lastStep == b.lastStep && a.calmSince == b.calmSince
            && a.lastHeat == b.lastHeat
            && a.steps.map(\.key) == b.steps.map(\.key) && a.steps.map(\.to) == b.steps.map(\.to)
    }

    public var isActing: Bool { !levels.isEmpty }

    /// Least needed first: jobs outside the order, newest started first; then the order from its bottom. The last one
    /// — the order's #1, or the oldest job when there is no order — is the most needed and is left out.
    public static func leastNeededFirst(_ jobs: [Job]) -> [JobKey] {
        let loose = jobs.filter { $0.place == nil }.sorted { ($0.key.started, $0.key.pid) > ($1.key.started, $1.key.pid) }
        let ordered = jobs.filter { $0.place != nil }.sorted { $0.place! > $1.place! }
        return (loose + ordered).dropLast().map(\.key)
    }

    /// One look. - jobs: what may be acted on now, including the ones the conductor already slowed or paused.
    /// - pressure: nil or unknown holds everything as it is: unknown is neither red nor calm.
    /// - heat: the hottest SoC die in °C; nil when unread. Between the two heat lines it holds everything; unread, it
    ///   holds while the last reading was not cool, and on a Mac whose dies were never read memory alone decides.
    /// - hold: T101's gamer mode — red still eases jobs off, but calm undoes nothing until it is off, so a job the
    ///   conductor paused does not come back mid-game.
    public mutating func step(jobs: [Job], pressure: PressureLevel?, heat: Double? = nil, hold: Bool = false,
                              now: Date) -> Change? {
        let present = Set(jobs.map(\.key))
        letGo = levels.filter { $0.value == .paused && !present.contains($0.key) }.map(\.key)
        levels = levels.filter { present.contains($0.key) }
        steps.removeAll { !present.contains($0.key) }
        spared.formIntersection(present)
        // With nothing to undo an old reading means nothing: it must not hold the next red spell's calm.
        if let heat { lastHeat = heat } else if levels.isEmpty { lastHeat = nil }
        let cool = (heat ?? lastHeat).map { $0 < Heat.coolBelow } ?? true
        let signal: PressureLevel? = pressure == .critical || Heat.isHot(heat) ? .critical
            : pressure == .normal && cool ? .normal : nil
        switch signal {
        case .critical:
            calmSince = nil
            if let lastStep, now.timeIntervalSince(lastStep) < Self.stepEvery { return nil }
            let ranked = Self.leastNeededFirst(jobs.filter { !spared.contains($0.key) })
            guard let key = ranked.first(where: { levels[$0] != .paused }) else { return nil }
            let to: Level = levels[key] == nil ? .slowed : .paused
            levels[key] = to
            steps.append((key, to))
            lastStep = now
            return to == .slowed ? .slow(key) : .pause(key)
        case .normal where hold:
            calmSince = nil
            return nil
        case .normal:
            let calm = calmSince ?? now
            calmSince = calm
            guard let last = steps.last, now.timeIntervalSince(calm) >= Self.stepEvery,
                  lastStep.map({ now.timeIntervalSince($0) >= Self.stepEvery }) ?? true else { return nil }
            steps.removeLast()
            lastStep = now
            if last.to == .paused {
                levels[last.key] = .slowed
                return .resume(last.key)
            }
            levels[last.key] = nil
            return .unslow(last.key)
        default:
            calmSince = nil
            return nil
        }
    }

    /// The owner acted on the job (Pause, Resume, Stop, out of the order): it leaves the conductor's hands. Returns what
    /// the conductor had done to it, so the caller undoes the slowing (a pause the owner's own button handles).
    public mutating func spare(_ key: JobKey) -> Level? {
        spared.insert(key)
        steps.removeAll { $0.key == key }
        return levels.removeValue(forKey: key)
    }

    /// Turned off, or Steinra quits: everything it did, to be undone by the caller.
    public mutating func reset() -> [JobKey: Level] {
        defer { levels = [:]; steps = []; spared = []; lastStep = nil; calmSince = nil; lastHeat = nil }
        return levels
    }
}
