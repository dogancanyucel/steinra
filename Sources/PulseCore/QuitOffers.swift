/// The "still running — Quit" cards Background items and Open at login show after the owner switched off an app's
/// helper or login entry (owner, 2026-11-12: the app's menu bar icon stayed after its daemon was stopped).
///
/// A card leaves only once its app has quit. A quit request can be refused — an app with unsaved work asks first, and
/// the owner may cancel — and the pages used to drop the card the moment they asked, leaving no way to try again and
/// no word on what happened (change scan T12, 2026-11-14).
public struct QuitOffers: Sendable, Equatable {
    public private(set) var apps: [RunningApp] = []
    /// Bundle ids asked to quit whose answer is not in yet; their buttons wait.
    public private(set) var quitting: Set<String> = []

    public init() {}

    public mutating func offer(_ new: [RunningApp]) {
        for a in new where !apps.contains(where: { $0.bundleID == a.bundleID }) { apps.append(a) }
    }

    /// On every refresh: a card whose app is no longer running leaves — the owner may have quit it from its own menu
    /// (change scan T14: the card stayed until Quit was pressed on an app already gone). One whose answer is still out
    /// stays until that answer.
    public mutating func keepOnly(running: [RunningApp]) {
        let open = Set(running.map(\.bundleID))
        apps.removeAll { !open.contains($0.bundleID) && !quitting.contains($0.bundleID) }
    }

    public func isQuitting(_ app: RunningApp) -> Bool { quitting.contains(app.bundleID) }

    /// What the page says about a quit request; PulseText writes it.
    public enum News: Sendable, Equatable {
        case asking(String), quit(String), stillOpen(String), cameBack(String)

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
        quitting.insert(app.bundleID)
        return .asking(app.name)
    }

    /// The wait is over. Only an app that ended and stayed away loses its card: one still open, or one something
    /// opened again (T58), keeps its Quit. Returns what the page says now.
    public mutating func settled(_ app: RunningApp, _ outcome: QuitOutcome) -> News {
        quitting.remove(app.bundleID)
        if outcome == .gone { apps.removeAll { $0.bundleID == app.bundleID } }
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
