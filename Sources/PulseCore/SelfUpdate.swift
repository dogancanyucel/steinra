import Foundation

/// What Steinra keeps about its own updates (T204), in `update.json`; only the running Steinra writes it. The rules both systems
/// share: what a look leads to, and what a start says about the update the last Steinra closed for.
public struct UpdateRecord: Codable, Sendable, Equatable {
    /// The last time GitHub was asked, whether it answered or not.
    public var lastLook: Date?
    /// Tries in a row without an answer or without the whole file.
    public var misses = 0
    /// The last file whose signature did not hold: the same one is not fetched again.
    public var refused: Refused?
    /// What Settings says about it.
    public var news: News?
    /// A downloaded version whose signature held, waiting for its moment (`UpdateMoment`).
    public var ready: Ready?
    /// Written before Steinra closes for an update; the next start takes it.
    public var installing: Step?
    /// Versions that could not be installed here: tried once more a week later (`again`), then never.
    public var failed: [String] = []
    /// From when each of them may be tried once more. A full disk, or a computer too busy to let a healthy copy answer for a minute, looks like a
    /// copy that does not run, and had cost him that version for good (T224).
    public private(set) var again: [String: Date]?
    static let secondTry: TimeInterval = 7 * 86_400

    public init() {}

    public struct Ready: Codable, Sendable, Equatable {
        public var version: String, bytes: Int, since: Date
        /// He was told that it found no quiet moment (`UpdateMoment.patience`): once.
        public var told = false
    }
    public struct Refused: Codable, Sendable, Equatable { public var version: String, bytes: Int, signature: Data }
    public struct Step: Codable, Sendable, Equatable {
        public var from: String, to: String
        public init(from: String, to: String) { (self.from, self.to) = (from, to) }
    }
    public enum News: Codable, Sendable, Equatable {
        case newest
        case noAnswer
        /// Out, and not here: his switch is off, or its file is on its way.
        case out(String)
        /// Its file did not fit on the disk.
        case diskFull(String)
        /// Its file does not carry the maker's signature.
        case refused(String)
        /// Steinra may not change the folder it stands in.
        case cannotReplace(String)
        /// It could not be installed or did not run, and the version before it is back.
        case wentBack(String)
        case updated(from: String, to: String)
    }

    /// Whether the last Steinra crashed: nobody had closed it, and macOS wrote a crash report of it after its last look. A power cut, an
    /// empty battery and a Force Quit leave no word either, and each such start asked GitHub after 10 s (T206).
    public static func followsCrash(closedBy: GateState.ClosedBy?, lastLook: Date, crashes: [Date]) -> Bool {
        // A report's time is whole seconds: a crash in the last look's own second would read as older than the look.
        closedBy == nil && crashes.contains { $0 >= lastLook.addingTimeInterval(-1) }
    }

    /// Once a day. Without an answer an hour later, then two, four…: a laptop is asked the moment it wakes, before its Wi-Fi is back,
    /// and a day's wait after each such try would leave it without updates for good. A clock set far back does not hold it.
    public func isDue(now: Date) -> Bool {
        guard let lastLook else { return true }
        return !lastLook.isWithin(misses == 0 ? 86_400 : min(86_400, 3600 * pow(2, Double(min(misses, 10) - 1))), of: now)
    }

    /// No answer, or a file that did not come whole or could not be kept. - say: what Settings tells of it; nil leaves what it tells.
    public mutating func missed(_ say: News? = .noAnswer) {
        misses += 1
        if let say { news = say }
    }

    /// The file is not the maker's, by this signature.
    public mutating func refuse(_ offer: NewVersion.Offer, signature: Data) {
        let version = offer.version.description
        (refused, misses, news) = (Refused(version: version, bytes: offer.bytes, signature: signature), 0, .refused(version))
    }
    public func hasRefused(_ offer: NewVersion.Offer, signature: Data) -> Bool {
        refused == Refused(version: offer.version.description, bytes: offer.bytes, signature: signature)
    }

    /// After a look: the offer to fetch now, if any.
    /// - wanted: his switch is on, or he pressed Install now. - replaceable: Steinra may change the folder it stands in.
    public mutating func looked(_ look: NewVersion.Look, now: Date, wanted: Bool, replaceable: Bool) -> NewVersion.Offer? {
        lastLook = now
        switch look {
        case .unknown:
            missed()
            return nil
        case .nothingNewer:
            // A version waiting here that is offered no longer was taken back by its maker.
            ready = nil
            news = .newest
        case .newer(let offer):
            let version = offer.version.description
            // Steinra was moved, or lost its folder's access, with the new version already here: it had been tried there again and again (T233).
            if replaceable, ready?.version == version { break }
            ready = nil
            if let from = again?[version], from <= now { failed.removeAll { $0 == version } }
            if failed.contains(version) { news = .wentBack(version) } else if !replaceable { news = .cannotReplace(version) } else {
                // Said before it is fetched: a download that is stopped half way leaves the truth behind. `misses` stands until the file is
                // here, so one that breaks off every time is tried ever more rarely.
                news = .out(version)
                if wanted { return offer }
            }
        }
        misses = 0
        return nil
    }

    /// The version to install, if one waits. Where Steinra may not replace itself it goes, and he is told: his press tried it there again and again as long as GitHub
    /// gave no answer (T235).
    public mutating func toInstall(replaceable: Bool) -> Ready? {
        guard let waiting = ready, !replaceable else { return ready }
        (ready, news) = (nil, .cannotReplace(waiting.version))
        return nil
    }

    public mutating func fetched(_ offer: NewVersion.Offer, now: Date) {
        ready = Ready(version: offer.version.description, bytes: offer.bytes, since: now)
        (news, refused, misses) = (nil, nil, 0)
    }

    /// Steinra closes for `version` next.
    public mutating func closes(for version: String, from: String) { installing = Step(from: from, to: version) }

    /// It cannot be installed here, and trying it every day would close Steinra or fetch it for nothing: once more in a week, the second time never.
    public mutating func gaveUp(_ version: String, now: Date = Date()) {
        if !failed.contains(version) {
            failed.append(version)
            again = (again ?? [:]).merging([version: now.addingTimeInterval(Self.secondTry)]) { _, _ in .distantFuture }
        }
        ready = nil
        news = .wentBack(version)
    }

    /// At every start: what became of the update, when there is something to tell him.
    /// - wentBack: the version the helper says could not be installed or did not run (`UpdateSwap`); its word, not `installing`, which the
    ///   new copy takes at its own start before it dies. Without a word a start on the old version means only that it never came to the
    ///   swap (the Mac was shut down): it is tried again.
    public mutating func started(_ version: String, wentBack: String?, now today: Date = Date()) -> News? {
        let step = installing
        installing = nil
        guard let now = NewVersion.Number(version) else { return nil }
        // Also after an install by hand: what is not newer than this copy is over.
        func over(_ other: String) -> Bool { NewVersion.Number(other).map { $0 <= now } ?? true }
        if let waiting = ready?.version, over(waiting) { ready = nil }
        failed.removeAll(where: over)
        again = again?.filter { !over($0.key) }
        if let bad = [wentBack, wentBack == nil ? nil : step?.to].compactMap({ $0 }).first(where: { !over($0) }) {
            gaveUp(bad, now: today)
            return news
        }
        switch news {
        case .out(let v):
            // Its file may have been on its way when Steinra closed: asked for again at once.
            if over(v) { news = nil } else { lastLook = nil }
        case .refused(let v), .cannotReplace(let v), .wentBack(let v), .diskFull(let v): if over(v) { news = nil }
        case .updated(_, let v): if NewVersion.Number(v) != now { news = nil }
        case .newest, .noAnswer, nil: break
        }
        guard let step, over(step.to) else { return nil }
        news = .updated(from: step.from, to: version)
        return news
    }
}

/// What Steinra is doing about an update right now; the version it is about.
public enum UpdateDoing: Sendable, Equatable { case looking, fetching(String), installing(String) }

/// Whether Steinra may close for a moment to be replaced (owner, 2026-12-22: "at an idle moment").
public struct UpdateMoment: Sendable, Equatable {
    /// What closing would cut or end: a clean-up, an uninstall, an app being updated; a run order, gamer mode and jobs eased off for
    /// memory, which do not outlast Steinra. It holds his own press back too.
    public var busy: Bool
    /// What closing would only disturb: a job at the gate, his own pause, a scan, an open window.
    public var inUse: Bool
    public init(busy: Bool, inUse: Bool) { (self.busy, self.inUse) = (busy, inUse) }

    public func allows(pressed: Bool) -> Bool { !busy && (pressed || !inUse) }

    /// It has to stay so for a minute: a preview closed a second ago is not an idle moment.
    public static let quiet: TimeInterval = 60
    /// Nothing is asked or installed in the first minutes after a start, when everything else starts too.
    public static let afterStart: TimeInterval = 300
    /// After a crash both waits are this short: a release that crashes minutes after its start must still get to fetch its fix.
    public static let afterCrash: TimeInterval = 10
    /// A week without such a moment, and he is told, with Install now.
    public static let patience: TimeInterval = 7 * 86_400
}

/// Whether the new copy runs, judged once a second by the helper that put it in place: the old copy is kept until it does. Counted
/// in the helper's own seconds, which stand still while the computer sleeps and do not follow a clock that is set.
public struct UpdateTrial: Sendable {
    public enum Verdict: Sendable, Equatable { case runs, doesNot }
    /// It ran this long and was looking to the end.
    public static let enough = 60
    /// No process for this long: it crashed or never started.
    public static let gone = 20
    /// Alive, but without a look for this long (Steinra writes one every 5 s): it hangs.
    public static let silence = 60
    /// Every trial is over by then; before it nobody else may touch the old copy.
    public static let over = TimeInterval(2 * (enough + gone + silence))

    private var last: Date?, seconds = 0, quiet = 0, absent = 0, looks = 0

    /// - before: the time of the last state the old copy wrote.
    public init(before: Date?) { last = before }

    /// Whether opening it once more may help: it was never there, and `open` can fail right after the old copy closed.
    public var mayOpenAgain: Bool { looks == 0 && absent > 0 && absent % 5 == 0 }

    /// - state: what Steinra wrote last. - alive: a process of the new copy is there.
    public mutating func second(state: GateState?, alive: Bool) -> Verdict? {
        seconds += 1
        quiet += 1
        if let state, state.time != last {
            // Closed by somebody, not by a crash: it had been running well enough for that.
            if state.closedBy != nil { return .runs }
            (last, quiet, looks) = (state.time, 0, looks + 1)
        }
        absent = alive ? 0 : absent + 1
        if absent >= Self.gone || quiet >= Self.silence { return .doesNot }
        return seconds >= Self.enough && looks > 0 && alive && quiet < Self.silence / 4 ? .runs : nil
    }
}
