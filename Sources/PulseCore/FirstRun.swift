import Foundation

/// The first-run window (T61, owner 2026-11-21, DECISIONS): three steps shown once — the language, why Steinra sends
/// alerts and the macOS prompt for them, then the donation ask last — and the main window opens this one time.
public enum FirstRun {
    public enum Step: Int, CaseIterable, Sendable {
        case language, alerts, support

        /// nil after the last step: the window closes and the main window opens.
        public var next: Step? { Step(rawValue: rawValue + 1) }
    }

    /// Kept in the app's defaults, which stay when the app is moved to the Trash, so a reinstall never shows it again;
    /// Homebrew's `zap` removes them, and a Mac cleaned that way is a new start.
    public static let shownKey = "firstRunShown"
    /// Shows the window again for a check, whatever is recorded; nothing else is changed.
    public static let openArgument = "welcome"

    public enum Launch: Equatable, Sendable {
        /// Show it and record it as shown at once: a crash or an early close never brings it back.
        case show
        /// `--open welcome`: show it, already recorded.
        case showAgain
        /// Already shown, or the launch was a check run (`--open <page>`, a selftest) that must not use up the one time.
        case skip
    }

    public static func launch(alreadyShown: Bool, arguments: [String]) -> Launch {
        if let i = arguments.firstIndex(of: "--open"), i + 1 < arguments.count,
           arguments[i + 1].split(separator: ",").contains(Substring(openArgument)) {
            return .showAgain
        }
        if alreadyShown { return .skip }
        let checkRun = arguments.contains("--open") || arguments.contains { $0.hasSuffix("-selftest") }
            || LaunchRole(arguments: arguments) == .printer
        return checkRun ? .skip : .show
    }

    /// macOS asks for the notification permission once, and only while undetermined. Before the first-run window had
    /// its alerts step, the prompt came at the first launch with no word of why (the owner's own answer was "off").
    /// Now the first run leaves it to the step's Allow button; a later launch (the step was skipped or closed) asks as
    /// before, and asking again changes nothing once the answer is given.
    public static func asksForNotificationsAtLaunch(_ launch: Launch) -> Bool { launch != .show }
}
