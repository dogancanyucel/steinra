import Foundation

/// What this process of Steinra is for. One Steinra at a time pauses jobs, steps the gate and writes their files; a
/// process started to print something and quit reads, and must leave the running one's jobs alone: `--print-report`
/// beside a running Steinra woke every job it held, stepped a second gate and started a crash watcher (2026-12-20).
public enum LaunchRole: Equatable, Sendable {
    /// The menu bar app, selftests that act on jobs included.
    case app
    /// Prints an answer and quits.
    case printer

    static let printing: Set<String> = ["--print-report", "--print-ssd", "--trash-pip-selftest"]

    public init(arguments: [String]) {
        self = arguments.contains(where: Self.printing.contains) ? .printer : .app
    }
}

/// Whether macOS is ending the user's session: for a while after it says so. A logout another app refused leaves
/// Steinra running, and what it did next was judged as a logout for good (2026-12-20). A logout that goes on later
/// carries its reason on the quit event itself (`QuitPolicy`).
public enum SessionEnd {
    public static let lasts: TimeInterval = 120
    public static func isEnding(saidAt: Date?, now: Date) -> Bool {
        saidAt.map { abs(now.timeIntervalSince($0)) <= lasts } ?? false
    }
}
