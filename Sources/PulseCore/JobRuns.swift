import Foundation

/// One line of Steinra's own ledger (T226; owner, 2026-12-23: each job says when it ends, from the earlier runs of its name): a job the gate
/// let run, and how long it worked.
public struct JobRun: Codable, Sendable, Equatable {
    public var name: String
    /// Where it was asked from: "build" in two projects is two jobs.
    public var folder: String
    /// Neither what it stood paused nor the machine's sleep: neither says how long the next one works.
    public var seconds: Double
    /// nil when nobody was left to see how it ended.
    public var exit: Int32?
    public var ended: Date
    /// The most memory it held at once (`GateFiles.Done.mostMemory`); nil where that is not counted.
    public var memory: UInt64?
    /// The most of the graphics card's own memory it held at one of Steinra's looks (T357); nil where there is no such card, and in a line written before.
    public var card: UInt64?

    public init(name: String, folder: String, seconds: Double, exit: Int32?, ended: Date, memory: UInt64? = nil, card: UInt64? = nil) {
        self.name = name; self.folder = folder; self.seconds = seconds; self.exit = exit; self.ended = ended; self.memory = memory; self.card = card
    }
}

/// When a job ends, as far as the earlier runs of its name tell.
public enum TimeLeft: Sendable, Equatable {
    case about(TimeInterval)
    /// It has worked longer than each of them; how long they took, the middle one.
    case past(typical: TimeInterval)
    case unknown

    public var seconds: TimeInterval? { if case .about(let s) = self { s } else { nil } }

    /// - runs: the earlier ones (`PastRuns.of`), none of them when too few. - worked: how long this one has.
    /// The middle of those that lasted longer than it has by now. Against the middle of all five it is known for 92 of 100 moments of a run
    /// instead of 79, as near (half of them within 14 %; heavy-run's ledger, 2,050 runs, 2026-12-23).
    public static func of(_ runs: [Double], worked: TimeInterval?) -> TimeLeft {
        guard let worked else { return .unknown }
        if let whole = PastRuns.middle(runs.filter { $0 > worked }) { return .about(whole - worked) }
        // Longer than the one run there was is half of all second runs: no news, and nothing of its usual time.
        return PastRuns.usual(runs).map { .past(typical: $0) } ?? .unknown
    }
}

/// How long the earlier runs of a job took, from Steinra's own ledger.
public struct PastRuns: Sendable, Equatable {
    /// When a job ends is told from the first run of its own name that ended well (owner, 2026-12-28, T351): the time left was right within a half, or a minute, at 66 of 100 looks
    /// after one run and after two, at 74 after three and more (4,014 looks). So many runs are asked where one is no rule: to lend a like name's time (right at 21 of 100 after one),
    /// to say that a job takes longer than usual, to ring for it, to let it pass a long one as a short one, and to count it with less memory.
    public static let fewest = 3
    /// The latest ones: a job grows with its project.
    public static let latest = 5
    /// Runs kept of one name: enough for its latest in each of a few projects.
    static let kept = 40

    struct Run: Sendable, Equatable { var place: String, seconds: Double, memory: UInt64?, ended = Date.distantPast }
    struct CardRun: Sendable, Equatable { var place: String, bytes: UInt64, isGood: Bool }
    private var own: [String: [Run]] = [:]
    /// Those that ended with an error: no time is told by them, their memory is (T340).
    private var red: [String: [Run]] = [:]
    /// T357: what the runs of a name held of the graphics card's own memory, and those of each project that were on the card at all.
    private var cards: [String: [CardRun]] = [:], projects: [String: [UInt64]] = [:]

    public init(_ runs: [JobRun] = []) { for r in runs { add(r) } }

    /// One that failed says nothing of how long a whole one takes.
    public mutating func add(_ run: JobRun) {
        guard run.seconds > 0 else { return }
        let place = Self.place(run.folder)
        if let bytes = run.card, bytes >= CardMemory.least, !place.isEmpty { projects[place] = Array(((projects[place] ?? []) + [bytes]).suffix(Self.latest)) }
        for key in [run.name, Self.numbered(run.name)].compactMap({ $0 }) {
            if let bytes = run.card { cards[key] = Array(((cards[key] ?? []) + [CardRun(place: place, bytes: bytes, isGood: run.exit == 0)]).suffix(Self.kept)) }
            let kept = Run(place: place, seconds: run.seconds, memory: run.memory, ended: run.ended)
            if run.exit == 0 { own[key] = Array(((own[key] ?? []) + [kept]).suffix(Self.kept)) } else if run.memory != nil { red[key] = Array(((red[key] ?? []) + [kept]).suffix(Self.kept)) }
        }
    }

    /// The name with a sign that stands in no name for each number in it: agents number their jobs, and "shot-12" and "shot-13" are one job for when they
    /// end (T227; owner, 2026-12-23). nil for a name without one.
    static func numbered(_ name: String) -> String? {
        guard name.contains(where: \.isNumber) else { return nil }
        var out = "", inNumber = false
        for c in name {
            if !c.isNumber { out.append(c) } else if !inNumber { out.append("\0") }
            inNumber = c.isNumber
        }
        return out
    }

    /// The latest runs of this name in this project that ended well, oldest first. A temporary folder is
    /// nobody's: an agent's own changes with every chat, so its jobs are told by their name alone.
    /// - alike: also by names that differ in a number only. - mine: the job's own runs in another ledger, however few (`latest`).
    public func of(_ name: String, in folder: String?, alike: Bool = true, mine: [Double] = []) -> [Double] {
        Self.latest(name, alike: alike, mine: mine) { runs(of: $0, in: folder) }
    }

    /// Every run kept of this very name in this project.
    func runs(of name: String, in folder: String?) -> [Double] {
        let place = folder.map(Self.place) ?? ""
        return (own[name] ?? []).filter { place.isEmpty || $0.place.isEmpty || $0.place == place }.map(\.seconds)
    }

    /// The most memory a job of this name holds: the middle of its latest runs that were counted, by its own name, else by one that differs in a number only; nil when
    /// none was. One run is enough, unlike for a time (T271): a render that asked 6 GB and held 14 was let in as one of 6 each time, and the others beside it.
    public func memory(_ name: String, in folder: String?) -> UInt64? { Self.middle(memories(name, in: folder)).map { UInt64($0) } }

    /// What a job counts with at the gate where that is not what its agent asked; nil: the ask stands (T303).
    /// More than it asked, when its runs held more. One run alone is trusted to twice the ask, and of two the smaller counts: a server suite whose Java had spread over
    /// 19.2 GB of an empty Mac once waited for as much from then on, which was free in 13 of 100 minutes, and held 2.5.
    /// Less than the 4 GB of a job that asked for nothing, when three runs told what it holds: then the most of them, `least` at the smallest. 95 of 314
    /// counted runs held under 2 GB, and each waited for 8 GB free (2026-12-25). Of 26 runs counted so one held over 1 GB more than that, 2.1, which the margin covers.
    public func counts(_ r: GateRequest) -> UInt64? {
        let runs = memories(r.name, in: r.folder), whole = memories(r.name, in: r.folder, red: false), asked = Double(r.need)
        guard let most = runs.max(), let small = runs.min(), let middle = Self.middle(runs) else { return nil }
        if r.needRAM == nil, whole.count >= Self.fewest, most < asked { return max(Self.least, UInt64(most)) }
        let held = switch runs.count { case 1: min(most, 2 * asked); case 2: small; default: middle }
        return held > asked ? UInt64(held) : nil
    }
    /// A job is never counted with less: its start reads files and starts programs, whatever it holds later.
    static let least: UInt64 = 1 << 30

    /// What its latest runs held, by its own name, else by one that differs in a number only.
    /// - red: with those that ended with an error and held as much as the middle of the good ones, or have no good one beside them: a suite with one test red holds what a green one does.
    ///   One that broke off early held less and says nothing. 228 of 654 jobs had none but red runs, and two emulators of 13.4 GB were let in as the 5 their agent asked (T340).
    private func memories(_ name: String, in folder: String?, red withRed: Bool = true) -> [Double] {
        let place = folder.map(Self.place) ?? ""
        func latest(_ key: String?) -> [Double] {
            func held(_ runs: [String: [Run]]) -> [(at: Date, bytes: Double)] {
                (key.flatMap { runs[$0] } ?? []).filter { place.isEmpty || $0.place.isEmpty || $0.place == place }.compactMap { r in r.memory.map { (r.ended, Double($0)) } }  // `Double.init` alone took the bits, and read 0
            }
            let good = Array(held(own).suffix(Self.latest))
            guard withRed else { return good.map(\.bytes) }
            let middle = Self.middle(good.map(\.bytes)) ?? 0
            return Array((good + held(red).filter { $0.bytes >= middle }).sorted { $0.at < $1.at }.suffix(Self.latest)).map(\.bytes)
        }
        let mine = latest(name)
        return mine.isEmpty ? latest(Self.numbered(name)) : mine
    }

    /// What the earlier runs held of the graphics card's own memory (T357). - own: the job's. - project: of any job of its project that was on the card.
    public struct OnCard: Sendable, Equatable {
        public var own: UInt64?, project: UInt64?
        public init(own: UInt64? = nil, project: UInt64? = nil) { self.own = own; self.project = project }
    }

    /// The most that one of the latest runs held there, not the middle one as of memory: on a card too full both jobs fail, and waiting for the other one's end costs minutes.
    /// However a run ended, for the one that ended with the card hung is the one to know; and beside the latest five the latest five that ended well, for five that broke off early held
    /// little and say nothing.
    public func card(_ name: String, in folder: String?) -> OnCard {
        let place = folder.map(Self.place) ?? ""
        func most(_ key: String?) -> UInt64? {
            let mine = (key.flatMap { cards[$0] } ?? []).filter { place.isEmpty || $0.place.isEmpty || $0.place == place }
            return (mine.suffix(Self.latest) + mine.filter(\.isGood).suffix(Self.latest)).map(\.bytes).max()
        }
        return OnCard(own: most(name) ?? most(Self.numbered(name)), project: projects[place]?.max())
    }

    /// The same of heavy-run's own ledger (`Ledger.runs`), which knows no project: only for a job heavy-run runs now.
    public static func heavy(_ name: String, in runs: [String: [Double]], alike: Bool = true, mine: [Double] = []) -> [Double] {
        latest(name, alike: alike, mine: mine) { runs[$0] ?? [] }
    }

    /// By its own name first, then by the names that differ from it in a number only, where there are three and the latest of those took about as long, the longest no more than
    /// twice the shortest: two jobs that only look alike would lend each other a time. Of 500 real jobs 111 have three such runs instead of 62, and the
    /// time is as near (nine of ten within 44 %, 2026-12-23).
    /// Its own runs in the other ledger have a say in that: after two hours of shot-12, five one-minute shots made the next one "past its typical 1m" (T233).
    private static func latest(_ name: String, alike wanted: Bool, mine others: [Double], _ runs: (String) -> [Double]) -> [Double] {
        let own = Array(runs(name).suffix(latest))
        guard wanted, own.isEmpty, let key = numbered(name) else { return own }
        let alike = Array(runs(key).suffix(latest)), all = alike + others
        guard alike.count >= fewest, let short = all.min(), let long = all.max(), long <= 2 * short else { return [] }
        return alike
    }

    /// An agent's own copy of a repository is that repository's work.
    static func place(_ folder: String) -> String {
        FirstProject.isNobodys(folder) ? "" : FolderParts.of(FirstProject.repository(folder)).joined(separator: "/")
    }

    /// How long it usually takes, for what one or two runs do not decide (`fewest`).
    public static func usual(_ runs: [Double]) -> Double? { runs.count >= fewest ? middle(runs) : nil }

    public static func middle(_ values: [Double]) -> Double? {
        let s = values.sorted()
        guard !s.isEmpty else { return nil }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

/// When the machine is free of its jobs.
public enum AllDone {
    /// Seconds from now: the longest of what runs, or what waits, one after another once the first of the running ones has made room. nil
    /// as soon as one of them has no known end: a time that leaves out a job would send him to a Mac that still works.
    /// - left: of each job that runs. - waiting: how long each job in the line takes.
    public static func seconds(left: [TimeInterval?], waiting: [TimeInterval?]) -> TimeInterval? {
        let left2 = left.compactMap { $0 }, waiting2 = waiting.compactMap { $0 }
        guard left2.count == left.count, waiting2.count == waiting.count else { return nil }
        let line = waiting2.isEmpty ? 0 : (left2.min() ?? 0) + waiting2.reduce(0, +)
        return max(left2.max() ?? 0, line)
    }
}
