import Foundation

/// Why a step was refused or failed, as facts (T20): macOS's own refusal, a command-line tool's, or one of the app's
/// guards. PulseText writes the words in the app's language (`Refusal.text`, `PlainError.text`); a tool's own message
/// (`toolSaid`) is shown as it came — `simctl`, `launchctl` and `osascript` write English whatever the language.
public indirect enum Refusal: Error, Sendable, Equatable {
    // macOS, from a Cocoa error
    case gone, notPermitted, diskFull, readOnly, systemCode(Int)
    // a command-line tool, by the name the owner knows it by
    case couldNotStart(tool: String)
    case timedOut(tool: String, seconds: Int)
    case outputUnread(tool: String)
    case exitedSilently(tool: String, code: Int32)
    case toolSaid(String)
    // the app's own guards and outcomes
    /// The owner cancelled macOS's password prompt.
    case cancelled
    /// A launchd label with characters launchd does not use — refused before any command line.
    case unsafeLabel
    /// `mv -n` exits 0 having moved nothing: the file is still at this path.
    case fileStillInPlace(String)
    /// Part of macOS on the sealed system volume, or the app itself.
    case protectedApp(String)
    case appRunning(String)
    /// macOS gave no list of running programs right before a removal that needs one: who holds it is unknown (T123).
    case processesUnread
    /// The owner's files went to the Trash; the parts behind the admin password did not, for this reason.
    case adminPartNotDone(Refusal)
    /// macOS did not let the app control System Events (Automation).
    case automationNotAllowed
    /// System Events gave no answer — macOS may be asking whether the app may control it.
    case systemEventsWaiting(Refusal)
    /// Windows: a leftover folder Windows deletes parts of at restart, or a running program has a file in open (T95).
    case held(WinPieceHold)
    /// Windows: an installed program still goes by the piece's name or owns its folder, by the elevated copy's own
    /// reading (T83), or a broken-looking registration's program is there again; the program's name.
    case stillInstalled(String)
    /// Windows: it has no room beside what lies in the Recycle Bin; past its limit Windows deletes the oldest things there for good (T329). The bytes left.
    case recycleBinFull(room: UInt64)

    /// The refusal behind an error thrown anywhere: a `Refusal` as it is, a Cocoa file error by its kind, anything
    /// else by its code — never an exception's own text (user-level rule; change scan T14).
    public init(_ error: Error) {
        if let r = error as? Refusal { self = r; return }
        switch (error as? CocoaError)?.code {
        case .fileNoSuchFile?, .fileReadNoSuchFile?: self = .gone
        case .fileWriteNoPermission?, .fileReadNoPermission?: self = .notPermitted
        case .fileWriteOutOfSpace?: self = .diskFull
        case .fileWriteVolumeReadOnly?: self = .readOnly
        default: self = .systemCode((error as NSError).code)
        }
    }
}
