import Foundation

/// The "still running — Quit" cards Background items and Open at login show after the owner switched off an app's
/// helper or login entry (owner, 2026-11-12: the app's menu bar icon stayed after its daemon was stopped).
///
/// A card leaves only once its app has quit. A quit request can be refused — an app with unsaved work asks first, and
/// the owner may cancel — and the pages used to drop the card the moment they asked, leaving no way to try again and
/// no word on what happened (change scan T12, 2026-11-14).
///
/// Each copy by its place, never by its bundle id: every Unreal version has one, and Quit on the idle 5.8's card closed the 5.9 a job ran in too (T206's fault, on this path until
/// T242).
public struct QuitOffers: Sendable, Equatable {
    public private(set) var apps: [RunningApp] = []
    /// The places of the ones asked to quit whose answer is not in yet; their buttons wait.
    public private(set) var quitting: Set<String> = []
    /// The places of the ones he was told a job may run in (`held`), and when: until one is quit or its job has ended, and no longer than `toldHolds`.
    private var told: [String: Date] = [:]
    /// Time to look at My jobs, where the sentence sends him, and to come back. It held for good: days later one press took the app with another job in it, and not a word (T284).
    static let toldHolds: TimeInterval = 300

    public init() {}

    public mutating func offer(_ new: [RunningApp]) {
        for a in new where !apps.contains(where: { $0.path == a.path }) { apps.append(a) }
    }

    /// On every refresh: a card whose app is no longer running leaves — the owner may have quit it from its own menu
    /// (change scan T14: the card stayed until Quit was pressed on an app already gone). One whose answer is still out
    /// stays until that answer.
    public mutating func keepOnly(running: [RunningApp]) {
        let open = Set(running.map(\.path))
        apps.removeAll { !open.contains($0.path) && !quitting.contains($0.path) }
    }

    public func isQuitting(_ app: RunningApp) -> Bool { quitting.contains(app.path) }

    /// Where a copy lies, when another card has its name: two read "UnrealEditor", and which one a Quit closes he could not see.
    public func place(of app: RunningApp) -> String? { apps.contains { $0.name == app.name && $0.path != app.path } ? app.path : nil }

    /// What the page says about a quit request; PulseText writes it.
    public enum News: Sendable, Equatable {
        case asking(String), quit(String), stillOpen(String), cameBack(String)
        /// It was not asked: a job of his runs in it, and he had not been told so (`RunningList.hosts`).
        case mayRunAJob(String)

        public init(_ outcome: QuitOutcome, _ name: String) {
            switch outcome {
            case .gone: self = .quit(name)
            case .stillOpen: self = .stillOpen(name)
            case .cameBack: self = .cameBack(name)
            }
        }
    }

    /// The owner pressed Quit; returns what the page says while it waits.
    public mutating func asked(_ app: RunningApp) -> News {
        quitting.insert(app.path)
        return .asking(app.name)
    }

    /// Why his Quit does not ask the app yet: a job of his runs in it. These pages quit at one press, and an editor went with the build in its terminal without a word of it (T285).
    /// Told a moment ago, it is his to quit: nil, as with an app no job runs in.
    /// - hosts: the apps his jobs run in now (`RunningList.hosts`).
    public mutating func held(_ app: RunningApp, hosts: Set<String>, now: Date = Date()) -> News? {
        guard hosts.contains(app.path) else { told[app.path] = nil; return nil }
        if let at = told[app.path], at.isWithin(Self.toldHolds, of: now) { return nil }
        told[app.path] = now
        quitting.remove(app.path)
        return .mayRunAJob(app.name)
    }

    /// The wait is over. Only an app that ended and stayed away loses its card: one still open, or one something
    /// opened again (T58), keeps its Quit. Returns what the page says now.
    public mutating func settled(_ app: RunningApp, _ outcome: QuitOutcome) -> News {
        quitting.remove(app.path)
        told[app.path] = nil
        if outcome == .gone { apps.removeAll { $0.path == app.path } }
        return News(outcome, app.name)
    }
}

/// How a Quit ended.
public enum QuitOutcome: Sendable, Equatable {
    /// Every copy ended and none came back within the grace.
    case gone
    /// A copy is still running when the wait ends — it may be asking the owner about unsaved work.
    case stillOpen
    /// Every copy ended, then a new one started: a KeepAlive helper or launchd opened the app again (T58), so the
    /// card keeps its Quit — the owner may still have its helper to switch off.
    case cameBack
}
