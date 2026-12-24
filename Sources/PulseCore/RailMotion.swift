/// The main window's rail on Windows behaves like Chrome's vertical tabs, as the Mac's does (owner, 2026-11-12 for the
/// Mac; 2026-11-22 for Windows: "the left bar should behave like Google Chrome: widen when the pointer is on it, narrow
/// when it leaves"). Closed it is the Mac's 64 pt of icons; with the pointer on it, it opens to 220 pt over the page
/// with each page's title, and closes when the pointer leaves. Pure, so the window only feeds it the pointer and the
/// clock: `Sources/PulseWin/MainWindow.swift` draws it.
public struct RailMotion: Equatable, Sendable {
    /// The Mac's `MainWindow.railClosed` and `railOpenWidth`.
    public static let closedWidth = 64.0
    public static let openWidth = 220.0
    /// The time a full open or close takes, close to the Mac's spring (response 0.25 s, settled visibly sooner).
    public static let duration = 0.16

    /// The Mac's rail rows: 36 pt tall, 4 pt apart, 12 pt above the first and 10 pt under the version line.
    public static let rowHeight = 36.0, rowGap = 4.0, topInset = 12.0, bottomInset = 10.0, versionHeight = 20.0

    /// The step from one row to the next that fits `rows` rows and the version line into `height` points of rail:
    /// the Mac's 40, closer only in a window too short for it. The window's smallest size leaves 540 pt of rail for
    /// 14 rows (10 pages, Settings and 3 links), which need 598 at the Mac's step; the rows never go under 30.
    public static func rowStep(height: Double, rows: Int) -> Double {
        guard rows > 0 else { return rowHeight + rowGap }
        let room = height - topInset - bottomInset - versionHeight
        return min(rowHeight + rowGap, max(room / Double(rows), 30))
    }

    /// 0 closed, 1 open; moves toward `wantsOpen` on each `step`.
    public private(set) var progress = 0.0
    /// What the pointer asks for: true while it is on the rail.
    public private(set) var wantsOpen = false

    /// How wide it opens: as its longest title in the language needs (`RailFit.open`), which the window measures. At a fixed 220 pt "Update drivers & apps" ran 11 pt
    /// past its room in English, and nothing said so: the text check never saw the rail open (T261).
    public var opensTo = Self.openWidth

    public init() {}

    /// The rail's width now, in points. Eased out (fast first, slow at the end), as a spring opens.
    public var width: Double {
        let eased = 1 - (1 - progress) * (1 - progress) * (1 - progress)
        return Self.closedWidth + (opensTo - Self.closedWidth) * eased
    }

    /// The titles beside the icons are drawn only once the rail is fully open: a title drawn while the rail moves
    /// would overflow its edge or end in a cut word.
    public var showsTitles: Bool { progress >= 1 }

    /// True while the rail still moves, or is open: the window keeps watching the pointer only then.
    public var isActive: Bool { wantsOpen || progress > 0 }

    /// Whether the point (window points, from the client area's top-left) is on the rail as it is drawn now: below
    /// the title band, which drags the window, and left of the rail's current edge.
    public func contains(x: Double, y: Double, titleBand: Double) -> Bool {
        x >= 0 && x < width && y >= titleBand
    }

    /// The pointer moved, or the window polled it: `inside` says whether it is on the rail now.
    public mutating func pointer(inside: Bool) { wantsOpen = inside }

    /// Moves `elapsed` seconds toward the wanted state; with `animate` false (Windows' "Animation effects" off, the
    /// Mac's Reduce Motion) it jumps there. Returns true when the drawn width or the titles changed.
    @discardableResult
    public mutating func step(elapsed: Double, animate: Bool) -> Bool {
        let before = (width, showsTitles)
        let goal = wantsOpen ? 1.0 : 0.0
        if !animate || elapsed >= Self.duration {
            progress = goal
        } else {
            let move = max(elapsed, 0) / Self.duration
            progress = wantsOpen ? min(progress + move, 1) : max(progress - move, 0)
        }
        return before != (width, showsTitles)
    }
}
