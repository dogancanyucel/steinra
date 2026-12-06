/// A fixed-size ring of timestamped values. Memory is bounded by `capacity` no matter how long Pulse runs
/// (24 h at one point per 5 s = 17,280 points × 16 bytes ≈ 276 KB per metric).
public struct RingBuffer: Sendable {
    public struct Point: Sendable, Equatable {
        public var t: Double
        public var v: Double
        public init(t: Double, v: Double) { self.t = t; self.v = v }
    }

    public let capacity: Int
    private var storage: [Point] = []
    private var head = 0  // index of the oldest point once full

    public init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
        storage.reserveCapacity(capacity)
    }

    public var count: Int { storage.count }

    public mutating func append(_ p: Point) {
        if storage.count < capacity { storage.append(p) } else { storage[head] = p; head = (head + 1) % capacity }
    }

    /// Oldest first.
    public var points: [Point] {
        storage.count < capacity ? storage : Array(storage[head...] + storage[..<head])
    }

    /// Removes every point at or after `t`. Used when the clock was set back: those points now lie in the future, would
    /// sit in every range and break the time order the charts rely on.
    public mutating func dropPoints(from t: Double) {
        let kept = points.filter { $0.t < t }
        guard kept.count < storage.count else { return }
        storage = kept
        storage.reserveCapacity(capacity)
        head = 0
    }

    public struct Summary: Sendable, Equatable {
        public var last: Double, min: Double, mean: Double, max: Double
    }

    /// The latest value, min, mean and max of every point with t ≥ since, read from the points themselves. A chart's
    /// `window` keeps each bucket's max, so numbers taken from it read high: on History's 1 h range (720 points into
    /// 240) MIN was the smallest of the maxima and "now" the max of the last 15 s.
    public func summary(since: Double) -> Summary? {
        let vs = points.lazy.filter { $0.t >= since }.map(\.v)
        guard let first = vs.first else { return nil }
        var lo = first, hi = first, sum = 0.0, n = 0.0, last = first
        for v in vs { lo = Swift.min(lo, v); hi = Swift.max(hi, v); sum += v; n += 1; last = v }
        return Summary(last: last, min: lo, mean: sum / n, max: hi)
    }

    /// Points with t ≥ since, reduced to about `maxPoints` with equal-sized buckets — a chart never draws more than it has
    /// pixels for — each bucket kept as its max, so a spike is not averaged away. Split into runs wherever two readings
    /// are more than `gap` seconds apart (the Mac asleep, Steinra not running): a line drawn across that gap would show a
    /// slope nobody measured. No bucket spans a gap; each run may add one short bucket, so the total can pass `maxPoints`
    /// by the number of runs.
    /// `until`: points at or after it are left out (History's charts stop at `HistoryPlot.end`).
    public func runs(since: Double, until: Double = .infinity, maxPoints: Int,
                     gap: Double = RingBuffer.gapSeconds) -> [[Point]] {
        let pts = points.filter { $0.t >= since && $0.t < until }
        guard !pts.isEmpty else { return [] }
        var runs: [ArraySlice<Point>] = []
        var start = 0
        for i in 1..<pts.count where pts[i].t - pts[i - 1].t > gap {
            runs.append(pts[start..<i])
            start = i
        }
        runs.append(pts[start...])
        guard maxPoints > 0, pts.count > maxPoints else { return runs.map(Array.init) }
        let size = Int((Double(pts.count) / Double(maxPoints)).rounded(.up))
        return runs.map { run in
            stride(from: run.startIndex, to: run.endIndex, by: size).map { s in
                let bucket = run[s..<min(s + size, run.endIndex)]
                return Point(t: bucket.last!.t, v: bucket.map(\.v).max()!)
            }
        }
    }

    /// Readings further apart than this are not joined by a line: six of History's 5 s steps, so a slow sample or two
    /// never breaks the line, while a sleep or a quit always does.
    public static let gapSeconds: Double = 30
}

/// Where History's charts end. The cards' numbers follow every sample, but a chart is drawn again only when this moves:
/// six Swift Charts drawn on every 2 s sample were half of the History page's ~4 % CPU (T53, `sample` 2026-11-20).
/// Fifteen seconds is one bucket of the 1 h range (720 points into 240) and under a pixel of the 6 h and 24 h ones, so
/// the line trails the present by less than one of its own steps.
public enum HistoryPlot {
    public static let refreshSeconds: Double = 15

    /// `now` rounded down to the refresh step; the chart shows the readings before it.
    public static func end(now: Double, refresh: Double = refreshSeconds) -> Double {
        (now / refresh).rounded(.down) * refresh
    }
}

/// What a History card shows where its chart goes.
public enum HistoryCard: Equatable, Sendable {
    case chart, collecting, notRead

    /// - drawn: readings in the chosen range; current: this metric in the latest sample; samples: samples since launch.
    /// "Collecting" promises points within seconds, so it is said only while the metric is being read. A metric that is
    /// not read at all (no such sensor, a sandboxed build) said "collecting" forever; it now says it could not be read.
    /// The first sample is let off: CPU needs two readings to compare, so it is nil once by design.
    public static func state(drawn: Int, current: Double?, samples: Int) -> HistoryCard {
        if drawn >= 2 { return .chart }
        return current == nil && samples >= 2 ? .notRead : .collecting
    }
}

/// Whether a sample adds a point to History's rings.
public enum HistoryStep: Equatable, Sendable {
    case skip, record
    /// The clock went back past the last point (set by hand, a large time correction): record, after dropping the
    /// points that now lie in the future. Comparing against a future last point would skip every sample until the
    /// clock caught up — History stood still for as long as the clock was set back.
    case rewind

    /// - now, last: the sample's time and the last recorded point's (nil before the first); step: History's interval.
    /// Half a second of slack, so a sample that lands a hair early is not pushed a whole step later.
    public static func decide(now: Double, last: Double?, step: Double) -> HistoryStep {
        guard let last else { return .record }
        if now < last { return .rewind }
        return now - last >= step - 0.5 ? .record : .skip
    }
}

/// Where a sparkline's points fall in its strip: time runs across the whole span of the runs, values rise to `top`
/// (the metric's scale, or the highest value when that is higher), and a value is never drawn above the strip.
/// Kept apart from the view so the mapping is tested; the view only turns it into a path.
public struct SparkScale: Equatable, Sendable {
    public let t0: Double, t1: Double, top: Double

    /// A chart's own range: History's axis is the chosen 1, 6 or 24 h and its scale the axis's top tick.
    public init(t0: Double, t1: Double, top: Double) {
        self.t0 = t0
        self.t1 = max(t1, t0 + 1)
        self.top = max(top, 0.0001)
    }

    /// nil when there is nothing to draw: fewer than two points, or all of them at one moment.
    public init?(runs: [[RingBuffer.Point]], maxValue: Double?) {
        guard runs.joined().count >= 2, let t0 = runs.first?.first?.t, let t1 = runs.last?.last?.t, t1 > t0 else { return nil }
        self.t0 = t0
        self.t1 = t1
        // The floor keeps an all-zero strip from dividing by zero.
        top = max(maxValue ?? 0, runs.joined().map(\.v).max() ?? 1, 0.0001)
    }

    /// The point in a width × height strip, y measured down from the top; a full value stays 1 below the top edge so
    /// the line is not clipped.
    public func place(_ p: RingBuffer.Point, width: Double, height: Double) -> (x: Double, y: Double) {
        ((p.t - t0) / (t1 - t0) * width, height - min(p.v / top, 1) * (height - 1))
    }
}
