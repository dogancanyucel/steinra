import Foundation

/// The project the owner put first, look by look (T209, T218): which of the other jobs run slowed while it has work, and which are given back.
/// It only decides; the app slows them and gives them back.
public struct FirstYield: Sendable, Equatable {
    /// Other projects' jobs slowed for it.
    public private(set) var behind: Set<JobKey> = []
    /// Its own jobs, as of the last look.
    public private(set) var own: Set<JobKey> = []
    /// Whom the rest is about. Another put first within one look of the one before: that one's work, and his word on its jobs, went over to it (T221).
    private var project: FirstProject?
    /// Ones the owner paused, resumed or stopped himself meanwhile: his word stands, they are not slowed again.
    private var left: Set<JobKey> = []
    /// Ones whose slowing reached nothing: not asked again at every look.
    private var refused: Set<JobKey> = []
    /// When it last had work: between two short jobs of a loop the others stay as they are.
    private var worked: Date?
    /// Whether each of its jobs worked when that was last known: a list read after a gap knows no CPU, and taken for work each time it had the
    /// others slowed and given back all evening over an idle dev server (T218).
    private var works: [JobKey: Bool] = [:]
    /// Jobs slowed for it that Steinra may not ease off any more, since when: an editor whose render ended, which he may be working in (T218).
    private var strays: [JobKey: Date] = [:]

    public static let rests: TimeInterval = 30
    /// Below this a command only stands there: a dev server, `tail -f`.
    public static let busy: Double = 10

    public init() {}

    public struct Step: Sendable, Equatable {
        public var slow: [JobKey] = []
        public var giveBack: Set<JobKey> = []
    }

    /// One look while it stands. All the others are slowed at once: the conductor's steps, one in 30 s, are for heat and memory nobody asked for;
    /// this he did.
    /// - jobs: those Steinra may ease off by itself. - known: the run order's besides: one let go with `&` is the project's work too.
    /// - gateWork: it has a job at the gate that runs, or waits for anything but memory. - isOwn: whether a job's work is done in its folder.
    /// - cpu: nil when it is not known this time. - isHeld: heat or memory has it paused, so it wants to work; one the owner paused does not.
    public mutating func look(for project: FirstProject, jobs: [JobKey], known: [JobKey], alive: Set<JobKey>, gateWork: Bool, now: Date, isOwn: (JobKey) -> Bool,
                              cpu: (JobKey) -> Double?, isPaused: (JobKey) -> Bool, isHeld: (JobKey) -> Bool) -> Step {
        if project != self.project {
            let slowed = behind
            self = FirstYield()
            (self.project, behind) = (project, slowed)
        }
        behind.formIntersection(alive)
        left.formIntersection(alive)
        refused.formIntersection(alive)
        own = Set((jobs + known).filter(isOwn))
        // Slowed before its folder was known, or for the project he had first before: this one's own now.
        var back = behind.intersection(own)
        // One no longer Steinra's to ease off for a while is his; a render's pause between two frames is no while.
        let managed = Set(jobs)
        strays = strays.filter { behind.contains($0.key) && !managed.contains($0.key) }
        for key in behind where !managed.contains(key) && !isPaused(key) {
            let since = strays[key] ?? now
            strays[key] = since
            if !since.isWithin(Self.rests, of: now) { back.insert(key) }
        }
        behind.subtract(back)
        // A new one is taken for work until what it uses is known.
        works = own.reduce(into: [:]) { $0[$1] = cpu($1).map { $0 >= Self.busy } ?? works[$1] ?? true }
        let atWork = gateWork || own.contains { isHeld($0) || !isPaused($0) && works[$0] == true }
        if atWork { worked = now }
        guard atWork || worked?.isWithin(Self.rests, of: now) ?? false else {
            back.formUnion(behind)
            behind = []
            return Step(giveBack: back)
        }
        let slow = jobs.filter { !own.contains($0) && !behind.contains($0) && !left.contains($0) && !refused.contains($0) && !isPaused($0) }
        behind.formUnion(slow)
        return Step(slow: slow, giveBack: back)
    }

    /// Its slowing reached none of its processes.
    public mutating func refuse(_ key: JobKey) {
        behind.remove(key)
        refused.insert(key)
    }

    /// The owner acted on the job himself. - stands: a project is first now. Returns whether it was slowed for it.
    public mutating func leave(_ key: JobKey, stands: Bool) -> Bool {
        if stands { left.insert(key) }
        return behind.remove(key) != nil
    }

    /// First no more, by his press or by its time: the jobs to give back.
    public mutating func end() -> Set<JobKey> {
        let back = behind
        self = FirstYield()
        return back
    }

    /// Everything was given back at once ("Resume all"): the next look slows the others again while it stands.
    public mutating func startOver() { behind = [] }
}
