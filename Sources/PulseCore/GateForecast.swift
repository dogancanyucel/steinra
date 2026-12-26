import Foundation

/// When a waiting job is likely to start (T315; owner, 2026-12-26: Steinra hands the memory out among the agents and tells each that there is none now and in how many
/// minutes its suite begins). By the earlier runs of what runs now: of 490 jobs with a past, half took between 0.67 and 1.33 times as long as foretold, nine of ten under
/// 2.24 (2026-12-26). So it is said as "about", and anew at each look; it decides nothing.
public enum GateForecast {
    /// - at: nil while nobody can say. - after: the job whose end makes the room, or whose end nobody can foretell.
    public struct Start: Sendable, Equatable {
        public var at: Date?, after: String?
        public init(at: Date?, after: String?) { self.at = at; self.after = after }
    }

    /// One that has passed its usual time is taken to end by this many times it; after that nobody can say.
    static let late = 1.5

    private struct Active { var id: String, name: String, end: Date?, frees: UInt64, onGPU: Bool, isShort: Bool, works: Bool }

    /// The jobs' ends one after the other, and at each who then has room, in the line's order: the rules of `Gate.reasons`, with what each start takes and each end gives back.
    /// - why: this look's reasons; a job without one starts at once and is not foretold. - typical: how long a job takes by its earlier runs; nil when that is not known.
    public static func starts(waiting: [GateRequest], running: [Gate.Running], reading: GateReading, why: [String: GateWait], now: Date, nearLine: Gate.NearLine? = nil,
                              owners: Gate.First = Gate.First(), turns: Gate.Turns = Gate.Turns(), typical: (GateRequest) -> TimeInterval?) -> [String: Start] {
        guard var free = reading.availableRAM.map({ min($0, reading.commitFree ?? .max) }) else { return [:] }
        let kept = Gate.judged(reading, running: running, now: now).1.reduce(UInt64(0)) { $0 + $1.need }
        free = free > kept ? free - kept : 0
        func ends(_ r: GateRequest, from start: Date) -> Date? {
            typical(r).flatMap { t in [1, late].map { start.addingTimeInterval(t * $0) }.first { $0 > now } }
        }
        var active = running.map { r in
            Active(id: r.request.id, name: r.request.name, end: r.paused ? nil : ends(r.request, from: r.grantedAt),
                   frees: r.grantedAt.isWithin(Gate.warmup, of: now) ? max(r.request.need, r.held ?? 0) : r.held.map { $0 + r.stillGrows(at: now) } ?? r.request.need,
                   onGPU: r.onGPU, isShort: turns.short.contains(r.request.id), works: !r.paused && turns.working.contains(r.request.id))
        }
        let isFull = Gate.processorFull(reading) != nil
        // What no job's end changes is nobody's to foretell; one that starts now takes its part of the memory first.
        var line = Gate.ordered(waiting, owners).filter { r in
            switch why[r.id] {
            case .heat, .gamerMode, .unread, .timed: false
            default: true
            }
        }
        for r in line where why[r.id] == nil {
            active.append(Active(id: r.id, name: r.name, end: ends(r, from: now), frees: r.need, onGPU: r.gpu, isShort: turns.short.contains(r.id), works: true))
            free = free > r.need ? free - r.need : 0
        }
        line.removeAll { why[$0.id] == nil }
        func holdEnds(_ r: GateRequest) -> Date? {
            guard case .nearLine = why[r.id] else { return nil }
            return (owners.ids.isEmpty && owners.placed.isEmpty ? nearLine?.since ?? now : max(r.dueAt, owners.since)).addingTimeInterval(Gate.nearLineHold)
        }
        var out: [String: Start] = [:], last: String?, clock = now
        // Each turn ends a job, starts one or passes one hold: it comes to its end.
        while !line.isEmpty {
            let holds = line.flatMap { r in [holdEnds(r), isFull && !r.gpu ? r.dueAt.addingTimeInterval(Gate.cpuHold) : nil].compactMap { $0 } }
            guard let t = (active.compactMap(\.end) + holds).filter({ $0 > clock }).min() else { break }
            (clock, last) = (t, nil)
            for a in active where a.end.map({ $0 <= t }) ?? false { free += a.frees; last = a.name }
            active.removeAll { $0.end.map { $0 <= t } ?? false }
            for r in line {
                if let job = owners.behind[r.id], active.contains(where: { $0.name == job }) || line.contains(where: { $0.name == job && $0.id != r.id }) { continue }
                if case .nearLine(let first, _)? = why[r.id], let until = holdEnds(r), t < until, line.contains(where: { $0.name == first && $0.id != r.id }) { continue }
                guard free >= Gate.wanted(need: r.need, totalRAM: reading.totalRAM) else { continue }
                if r.gpu, active.contains(where: \.onGPU) { continue }
                let short = turns.short.contains(r.id)
                if isFull, !r.gpu, !owners.placed.contains(r.id), t < r.dueAt.addingTimeInterval(Gate.cpuHold), active.contains(where: { $0.works && $0.isShort == short && $0.id != r.inside }) { continue }
                // No job's end but a hold's limit: that is the longest it waits, not when it starts, while nobody knows when the job it waits for ends. "In about 30 min" was
                // said of two that started within 1 and 3 (T321).
                var isHeldForFirst: Bool { if case .nearLine = why[r.id] { true } else { false } }
                let blind = last == nil ? active.first { $0.end == nil && ($0.works || isHeldForFirst) }?.name : nil
                out[r.id] = Start(at: blind == nil ? t : nil, after: blind ?? last)
                active.append(Active(id: r.id, name: r.name, end: blind == nil ? ends(r, from: t).map { max($0, t) } : nil, frees: r.need, onGPU: r.gpu, isShort: short, works: true))
                free = free > r.need ? free - r.need : 0
                line.removeAll { $0.id == r.id }
            }
        }
        for r in line { out[r.id] = Start(at: nil, after: owners.behind[r.id] ?? active.first { $0.end == nil }?.name) }
        return out
    }
}

/// Whether memory runs over to the SSD now (T316; owner, 2026-12-26: the SSD keeps falling, and that is to be seen to when the memory is not enough): macOS moves what does not
/// fit into swap files. In 48 hours that began 22 times, by 3 to 12 GB within ten minutes, and in 20 of them pressure still read normal as it began.
public struct SwapWatch: Sendable, Equatable {
    public static let window: TimeInterval = 60
    /// Less in a minute is what an idle app gives up.
    public static let least: UInt64 = 1 << 30
    private struct Look: Sendable, Equatable { var at: Date, used: UInt64 }
    private var looks: [Look] = []
    public init() {}

    /// How much more of the memory lies on the SSD than at the least of the last minute. - used: nil when unread, which is no news.
    public private(set) var grown: UInt64 = 0
    public var isSpilling: Bool { grown >= Self.least }

    public mutating func take(_ used: UInt64?, at now: Date) {
        guard let used else { return }
        looks = looks.filter { $0.at <= now && now.timeIntervalSince($0.at) <= Self.window } + [Look(at: now, used: used)]
        let least = looks.map(\.used).min() ?? used
        grown = used - least
    }
}
