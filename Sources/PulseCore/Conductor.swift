import Foundation

/// The conductor (T30, owner 2026-11-16: "run macOS at full capacity and ease off the least needed job, because
/// macOS runs at the full red level"; the owner's answers): every render and command runs at full speed until
/// memory pressure turns red. Then, one step every `stepEvery` seconds while red lasts, the least needed job is slowed
/// (macOS background mode), then paused, then the next least needed is slowed, and so on; the most needed job is never
/// touched, and one that becomes it while eased off (the one before it ended, or the owner moved it first) runs at full
/// speed again at once (T148: nothing ran while red). After `stepEvery` of calm the last step is undone, one at a time, until everything runs at full speed again.
/// T94 (owner 2026-12-05): a hot chip counts as red too — the hottest SoC die at `Heat.hotAt` or above — and calm needs
/// it below `Heat.coolBelow` as well as normal pressure. T147 (owner 2026-12-18): while only the chip is hot, the job
/// eased off first is the one using the most CPU (`hottestFirst`), not the least needed one: the heat came from a Blender
/// at 300 % while Cairn's idle build was paused for it.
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
        /// CPU % over the last read (its tree's for a gate job); nil before two reads.
        public var cpu: Double?
        /// Of the project the owner put first (T209): eased off for red memory after every other, for heat never.
        public var isFirst: Bool
        /// Runs slowed already, for that project: the next step on it is the pause.
        public var isSlowed: Bool
        public init(key: JobKey, place: Int?, cpu: Double? = nil, isFirst: Bool = false, isSlowed: Bool = false) {
            self.key = key; self.place = place; self.cpu = cpu; self.isFirst = isFirst; self.isSlowed = isSlowed
        }
    }

    public enum Change: Sendable, Equatable {
        case slow(JobKey)
        case pause(JobKey)
        /// Back from paused to slowed.
        case resume(JobKey)
        /// Back to full speed.
        case unslow(JobKey)
        /// It became the most needed job: awake and at full speed at once, whatever was done to it.
        case free(JobKey)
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
    /// Jobs eased off for heat alone: freed by age at the first cool reading, the job that made the heat made it again at
    /// once, and the two took turns. Calm gives them back, step by step.
    private var forHeat: Set<JobKey> = []
    private var lastStep: Date?
    private var calmSince: Date?
    /// The last heat read, so an unread look after a hot one holds the steps instead of undoing them.
    private var lastHeat: Double?
    private var lastHeatAt: Date?
    /// Unread this long, the last heat says nothing any more: a sensor that stays silent must not hold a job for good.
    public static let heatLasts: TimeInterval = 300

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
        func ranked(_ jobs: [Job]) -> [Job] {
            jobs.filter { $0.place == nil }.sorted { ($0.key.started, $0.key.pid) > ($1.key.started, $1.key.pid) }
                + jobs.filter { $0.place != nil }.sorted { $0.place! > $1.place! }
        }
        return (ranked(jobs.filter { !$0.isFirst }) + ranked(jobs.filter(\.isFirst))).dropLast().map(\.key)
    }

    /// Below this a job adds little heat: easing it off cools nothing and only stalls its agent (T147).
    public static let heatFloor = ActiveWork.busyPercent

    /// Hot chip, normal memory: the jobs using the most CPU first, down to `heatFloor`. The order's #1 is the owner's own
    /// choice of most needed and is left out; without an order the job making the heat may be eased off, oldest or not.
    public static func hottestFirst(_ jobs: [Job]) -> [JobKey] {
        jobs.filter { $0.place != 0 && !$0.isFirst && ($0.cpu ?? 0) >= heatFloor }
            .sorted { a, b in (a.cpu ?? 0) != (b.cpu ?? 0) ? (a.cpu ?? 0) > (b.cpu ?? 0) : a.key.pid < b.key.pid }
            .map(\.key)
    }

    /// The job never left eased off: the order's #1; by age (`leastNeededFirst`'s last) only while the chip is cool, since
    /// under heat the oldest may be the one making it (T147).
    static func mostNeeded(_ jobs: [Job], byAge: Bool) -> JobKey? {
        if jobs.contains(where: \.isFirst) {
            let ranked = Set(leastNeededFirst(jobs))
            return jobs.first { !ranked.contains($0.key) }?.key
        }
        if let first = jobs.first(where: { $0.place == 0 }) { return first.key }
        guard byAge else { return nil }
        let ranked = Set(leastNeededFirst(jobs))
        return jobs.first { !ranked.contains($0.key) }?.key
    }

    /// One look. - jobs: what may be acted on now, including the ones the conductor already slowed or paused.
    /// - pressure: nil or unknown holds everything as it is: unknown is neither red nor calm.
    /// - heat: the hottest SoC die in °C; nil when unread. Between the two heat lines it holds everything; unread, it
    ///   holds while the last reading was not cool, and on a Mac whose dies were never read memory alone decides.
    /// - hold: T101's gamer mode — red still eases jobs off, but nothing is undone until it is off, so a job the
    ///   conductor paused does not come back mid-game.
    public mutating func step(jobs all: [Job], pressure: PressureLevel?, heat: Double? = nil, hold: Bool = false,
                              now: Date) -> Change? {
        // No start time, no signal (`JobKey`) and no age to rank it by.
        let jobs = all.filter { $0.key.started > 0 }
        var present = Set(jobs.map(\.key))
        let gone = levels.filter { $0.value == .paused && !present.contains($0.key) }.map(\.key)
        // Handed back once gamer mode is off, not mid-game.
        if hold { present.formUnion(gone); letGo = [] } else { letGo = gone }
        levels = levels.filter { present.contains($0.key) }
        steps.removeAll { !present.contains($0.key) }
        spared.formIntersection(present)
        // With nothing to undo an old reading means nothing: it must not hold the next red spell's calm.
        // A moment later than now: the clock was set back, and the wait it starts begins again.
        lastStep = lastStep.map { min($0, now) }
        calmSince = calmSince.map { min($0, now) }
        lastHeatAt = lastHeatAt.map { min($0, now) }
        if let heat {
            lastHeat = heat
            lastHeatAt = now
        } else if levels.isEmpty || lastHeatAt.map({ now.timeIntervalSince($0) >= Self.heatLasts }) ?? true {
            lastHeat = nil
        }
        let cool = (heat ?? lastHeat).map { $0 < Heat.coolBelow } ?? true
        let signal: PressureLevel? = pressure == .critical || Heat.isHot(heat) ? .critical
            : pressure == .normal && cool ? .normal : nil
        forHeat = forHeat.filter { levels[$0] != nil }
        // Eased off for heat before he put its project first: at full speed again at once (T209).
        if !hold, pressure != .critical, let key = jobs.first(where: { $0.isFirst && forHeat.contains($0.key) })?.key {
            levels[key] = nil
            steps.removeAll { $0.key == key }
            return .free(key)
        }
        if !hold, let key = Self.mostNeeded(jobs, byAge: cool), levels[key] != nil,
           !forHeat.contains(key) || pressure == .critical || jobs.contains(where: { $0.key == key && $0.place == 0 }) {
            if forHeat.contains(key) { lastStep = now }
            levels[key] = nil
            steps.removeAll { $0.key == key }
            return .free(key)
        }
        switch signal {
        case .critical:
            calmSince = nil
            if let lastStep, now.timeIntervalSince(lastStep) < Self.stepEvery { return nil }
            let pool = jobs.filter { !spared.contains($0.key) }
            // Red memory: the least needed first, as ever. Only the chip hot: the job making the heat first (T147).
            let ranked = pressure != .critical && Heat.isHot(heat) ? Self.hottestFirst(pool) : Self.leastNeededFirst(pool)
            guard let key = ranked.first(where: { levels[$0] != .paused }) else { return nil }
            let to: Level = levels[key] == nil && jobs.first(where: { $0.key == key })?.isSlowed != true ? .slowed : .paused
            levels[key] = to
            if pressure != .critical { forHeat.insert(key) }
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
                // One paused straight from the first project's slowing was never slowed here: left with a level and no step to undo it, it stayed
                // slow for good after that project was first no more (T218).
                levels[last.key] = steps.contains { $0.key == last.key } ? .slowed : nil
                return .resume(last.key)
            }
            levels[last.key] = nil
            return .unslow(last.key)
        default:
            calmSince = nil
            return nil
        }
    }

    /// Takes back what it did to a job that is none of its business now, a talk: a job again later, it is eased off like any (T240). Returns what that was, so the caller
    /// undoes it.
    public mutating func giveBack(_ key: JobKey) -> Level? {
        steps.removeAll { $0.key == key }
        return levels.removeValue(forKey: key)
    }

    /// The owner acted on the job (Pause, Resume, Stop, out of the order): it leaves the conductor's hands for good. Returns what
    /// the conductor had done to it, so the caller undoes the slowing (a pause the owner's own button handles).
    public mutating func spare(_ key: JobKey) -> Level? {
        spared.insert(key)
        return giveBack(key)
    }

    /// The step just returned reached no process: it is taken back, the job left alone, and the next look may ease off
    /// another at once.
    public mutating func unreached(_ key: JobKey) {
        _ = spare(key)
        lastStep = nil
    }

    /// Turned off, or Steinra quits: everything it did, to be undone by the caller.
    public mutating func reset() -> [JobKey: Level] {
        defer { levels = [:]; steps = []; spared = []; forHeat = []; lastStep = nil; calmSince = nil; lastHeat = nil; lastHeatAt = nil }
        return levels
    }
}
