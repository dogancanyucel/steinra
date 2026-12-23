/// The Mac main window's rail, in the Mac's order, for the Windows main window (owner, 2026-11-22, his photo of the
/// Mac's open rail: "it should have been like this"). Every page the Mac lists is on the Windows rail from the start,
/// with Settings, Sponsor, Updates, Report a bug and the version at the bottom; a page not built on Windows yet opens a
/// page that says so and, where Windows has its own place for the job, a button to it. The Mac's list is
/// `PulseSection` in `Sources/Pulse/MainWindow.swift`; RailPageTests holds the two in step. One page is Windows' own:
/// Laptop, G-Helper's job (T82), listed only on an ASUS laptop whose firmware answers (DECISIONS 2026-11-29); Update
/// drivers & apps (T94) is Windows' own too, listed on every PC. Crashes (T86) follows it, as the Mac's sits last under
/// Uninstall (owner 2026-11-28).
public enum RailPage: Int, CaseIterable, Sendable {
    case overview, health, history, report, jobs, freeUp, disk, background, login, uninstall, updates, crashes, laptop, settings

    /// The Mac's pages, in the Mac's order.
    public static let macPages = allCases.filter { $0 != .laptop && $0 != .updates }

    /// The pages at the top of the rail; Settings sits at the bottom with the links (the Mac's T60). Update drivers &
    /// apps follows Uninstall apps; Laptop goes last on an ASUS laptop.
    public static func listed(laptop: Bool) -> [RailPage] {
        allCases.filter { $0 != .settings && ($0 != .laptop || laptop) }
    }

    /// The Mac's SF Symbol for the page, drawn by Steinra (LineIcon). Settings' gear is drawn with the links.
    public var icon: LineIcon {
        switch self {
        case .overview: .gauge
        case .health: .stethoscope
        case .history: .chart
        case .report: .bellBadge
        case .jobs: .hourglass
        case .freeUp: .boltCircle
        case .disk: .drive
        case .background: .stack
        case .login: .powerCircle
        case .uninstall: .binSquare
        case .updates: .arrowsCircle
        case .crashes: .exclamationOctagon
        case .laptop: .laptop
        case .settings: .gear
        }
    }

    /// Windows' own Settings page a Steinra page sends the person to: Open at login's card for the entries only
    /// Settings can switch; Update drivers & apps' for an update whose terms only Windows Update accepts. nil
    /// elsewhere (every page is built on Windows since T51's Settings, 2026-11-28).
    public var windowsSettings: String? {
        switch self {
        case .login: "ms-settings:startupapps"
        case .updates: "ms-settings:windowsupdate"
        default: nil
        }
    }

    /// What the open Windows main window reads for this page at its 5 s step (`refreshMain`).
    public var ownRead: PageRead {
        switch self {
        case .overview, .freeUp, .login: .programs
        case .jobs: .jobs
        case .history: .history
        case .laptop: .laptop
        case .settings: .repaint
        case .health, .report, .disk, .background, .uninstall, .updates, .crashes: .nothing
        }
    }

    /// Whether the step walks the processes: the pages drawn from them, and every page while Free up memory's quit
    /// waits for its answer or its Force Quit… stands, an answer only the walk reads. A waiting quit adds the walk and
    /// never takes the page's own read away: T192 W7, an offer stands until the program ends or is forced, and until
    /// then My jobs, History and Laptop read nothing, a job started meanwhile getting no row.
    public func walksPrograms(quitWaiting: Bool) -> Bool { ownRead == .programs || quitWaiting }
}

/// A Windows page's own read at the open window's step. The pages that read nothing there read on opening and after
/// their own buttons (Clean up disk's scan at a 5 s walk cost 1.01-1.25 % of a core against the 1 % budget, 2026-11-22).
public enum PageRead: Equatable, Sendable {
    case nothing
    /// A repaint from what the strip already read (Settings' label).
    case repaint
    /// A repaint, and the minute-log card read again once a minute off the main thread.
    case history
    /// G-Helper, the GPU switch, the keyboard light and the gauges looked at; repainted only on a change.
    case laptop
    /// My jobs' own walk (parents, CPU time, paused threads), unless the strip's tick read it in the last 1.5 s.
    case jobs
    /// The process walk: Free up memory's rows, Overview's groups, Open at login's running tags.
    case programs

    /// Whether the step repaints the page without a walk. Laptop repaints itself on a change.
    public var repaints: Bool { self == .repaint || self == .history || self == .jobs }
}

/// The links under Settings at the bottom of the rail (the Mac's T54 and T47): each opens a page in the browser;
/// Steinra itself connects to nothing.
public enum RailLink: Int, CaseIterable, Sendable {
    case sponsor, updates, reportBug

    public var icon: LineIcon {
        switch self {
        case .sponsor: .heart
        case .updates: .arrowDownCircle
        case .reportBug: .ladybug
        }
    }
}
