import Foundation

/// When a waiting job is likely to start (T315; owner, 2026-12-26: Steinra hands the memory out among the agents and tells each that there is none now and in how many
/// minutes its suite begins). By the earlier runs of what runs now, as My jobs says when those end (`TimeLeft.of`, T347). Memory also comes back before a job ends, so it is said
/// as "within about", and anew at each look; it decides nothing. The laptop's last 72 hours replayed, 5,500 waits (2026-12-27): a time for 42 looks of 100, and of those 76 of 100
/// had begun by then or a minute later, 53 within two minutes of it.
public enum GateForecast {
    /// - at: nil while nobody can say. - after: the job whose end makes the room, or whose end nobody can foretell.
    public struct Start: Sendable, Equatable {
        public var at: Date?, after: String?
        public init(at: Date?, after: String?) { self.at = at; self.after = after }
    }

    private struct Active { var id: String, name: String, end: Date?, frees: UInt64, onGPU: Bool, isShort: Bool, works: Bool, card: UInt64 }

    /// What is free and what Windows can still promise (`Gate.line`): a start takes from both, an end gives back to both.
    private struct Room {
        var free: UInt64, promise: UInt64?
        /// Of the graphics card's own memory, less what those on it still take (`Gate.cardWait`, T357); nil where there is no such card.
        var card: UInt64?
        mutating func take(_ bytes: UInt64) {
            free = free > bytes ? free - bytes : 0
            promise = promise.map { $0 > bytes ? $0 - bytes : 0 }
        }
        mutating func give(_ bytes: UInt64) {
            free += bytes
            promise = promise.map { $0 + bytes }
        }
        mutating func takeCard(_ bytes: UInt64) { card = card.map { $0 - min($0, bytes) } }
    }

    /// The jobs' ends one after the other, and at each who then has room, in the line's order: the rules of `Gate.reasons`, with what each start takes and each end gives back.
    /// - why: this look's reasons; a job without one starts at once and is not foretold. - runs: how long the earlier runs of a job took (`PastRuns.of`).
    /// - worked: how long a running one has, neither paused nor asleep; nil where nobody counted: since it was let run.
    public static func starts(waiting: [GateRequest], running: [Gate.Running], reading: GateReading, why: [String: GateWait], now: Date, nearLine: Gate.NearLine? = nil,
                              owners: Gate.First = Gate.First(), turns: Gate.Turns = Gate.Turns(), runs: (GateRequest) -> [Double], worked: (GateRequest) -> TimeInterval? = { _ in nil }) -> [String: Start] {
        guard var room = reading.availableRAM.map({ Room(free: $0, promise: reading.commitFree) }) else { return [:] }
        let whole = reading.card?.total ?? 0
        func onCard(_ r: GateRequest) -> UInt64 { min(r.needCard ?? 0, whole) }
        room.card = reading.card.map { c in c.free - min(c.free, running.reduce(UInt64(0)) { $0 + min($1.card?.stillTakes ?? 0, whole) }) }
        room.take(Gate.judged(reading, running: running, now: now).1.reduce(UInt64(0)) { $0 + $1.need })
        // Past each of its earlier runs nobody knows its end: half as long again as usual was near it 19 times of 100, and My jobs said another time of the same job (T347).
        func ends(_ r: GateRequest, from start: Date, worked: TimeInterval = 0) -> Date? { TimeLeft.of(runs(r), worked: worked).seconds.map { start.addingTimeInterval($0) } }
        var active = running.map { r in
            Active(id: r.request.id, name: r.request.name, end: r.paused ? nil : ends(r.request, from: now, worked: worked(r.request) ?? max(0, now.timeIntervalSince(r.grantedAt))),
                   frees: r.grantedAt.isWithin(Gate.warmup, of: now) ? max(r.request.need, r.held ?? 0) : r.held.map { $0 + r.stillGrows(at: now) } ?? r.request.need,
                   onGPU: r.onGPU, isShort: turns.short.contains(r.request.id), works: !r.paused && turns.working.contains(r.request.id),
                   card: min(r.card?.comesTo ?? 0, whole))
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
            active.append(Active(id: r.id, name: r.name, end: ends(r, from: now), frees: r.need, onGPU: r.gpu, isShort: turns.short.contains(r.id), works: true, card: onCard(r)))
            room.take(r.need)
            room.takeCard(onCard(r))
        }
        line.removeAll { why[$0.id] == nil }
        func holdEnds(_ r: GateRequest) -> Date? {
            guard case .nearLine = why[r.id] else { return nil }
            return owners.ids.isEmpty && owners.placed.isEmpty ? nearLine?.ends ?? now.addingTimeInterval(Gate.nearLineHold) : max(r.dueAt, owners.since).addingTimeInterval(Gate.nearLineHold)
        }
        // The first gets its smaller reserve in the middle of its wait (T336): that moment is no job's end.
        func fits(_ r: GateRequest, in room: Room, at t: Date) -> Bool {
            room.free >= Gate.wanted(need: r.need, totalRAM: reading.totalRAM, reserve: Gate.reserve(for: r, isFirst: r.id == line.first?.id, now: t))
                && room.promise.map { $0 >= Gate.wanted(need: r.need, totalRAM: reading.totalRAM, reserve: Gate.promiseMargin) } ?? true
        }
        var out: [String: Start] = [:], last: String?, clock = now
        // Each turn ends a job, starts one or passes one hold: it comes to its end.
        while !line.isEmpty {
            let holds = line.flatMap { r in [holdEnds(r), isFull && !r.gpu ? r.dueAt.addingTimeInterval(Gate.cpuHold) : nil].compactMap { $0 } }
                + (line.first.map { [$0.dueAt.addingTimeInterval(Gate.patience)] } ?? [])
            guard let t = (active.compactMap(\.end) + holds).filter({ $0 > clock }).min() else { break }
            (clock, last) = (t, nil)
            for a in active where a.end.map({ $0 <= t }) ?? false { room.give(a.frees); room.card = room.card.map { $0 + a.card }; last = a.name }
            active.removeAll { $0.end.map { $0 <= t } ?? false }
            for r in line {
                if let job = owners.behind[r.id], active.contains(where: { $0.name == job }) || line.contains(where: { $0.name == job && $0.id != r.id }) { continue }
                if case .nearLine(let first, _)? = why[r.id], let until = holdEnds(r), t < until, line.contains(where: { $0.name == first && $0.id != r.id }) { continue }
                guard fits(r, in: room, at: t) else { continue }
                if r.gpu, active.contains(where: \.onGPU) { continue }
                if let free = room.card, onCard(r) >= CardMemory.least, free < onCard(r), active.contains(where: { $0.card >= CardMemory.least }) { continue }
                let short = turns.short.contains(r.id)
                if isFull, !r.gpu, !owners.placed.contains(r.id), t < r.dueAt.addingTimeInterval(Gate.cpuHold), active.contains(where: { $0.works && $0.isShort == short && $0.id != r.inside }) { continue }
                // No job's end but a hold's limit: that is the longest it waits, not when it starts, while nobody knows when the job it waits for ends. "In about 30 min" was
                // said of two that started within 1 and 3 (T321).
                var isHeldForFirst: Bool { if case .nearLine = why[r.id] { true } else { false } }
                // The first's own smaller reserve is no hold's limit: it starts then.
                let blind = last == nil && t != line.first.flatMap({ $0.id == r.id ? $0.dueAt.addingTimeInterval(Gate.patience) : nil }) ? active.first { $0.end == nil && ($0.works || isHeldForFirst) }?.name : nil
                out[r.id] = Start(at: blind == nil ? t : nil, after: blind ?? last)
                active.append(Active(id: r.id, name: r.name, end: blind == nil ? ends(r, from: t) : nil, frees: r.need, onGPU: r.gpu, isShort: short, works: true, card: onCard(r)))
                room.take(r.need)
                room.takeCard(onCard(r))
                line.removeAll { $0.id == r.id }
            }
        }
        // A job is named only where all their ends would make its room: the first in line was told to wait for one that itself was held for it (T332).
        active.forEach { room.give($0.frees) }
        for r in line { out[r.id] = Start(at: nil, after: owners.behind[r.id] ?? (fits(r, in: room, at: clock) ? active.first { $0.end == nil }?.name : nil)) }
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
