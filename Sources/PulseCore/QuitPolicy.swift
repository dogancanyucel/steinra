#if canImport(CoreServices)
import CoreServices
#endif

/// Whether a quit request ends Steinra or only puts it back in the menu bar (owner, 2026-11-17, T35:
/// "like Ollama"): Quit from the Dock or ⌘Q closes the window and the Dock icon and keeps the menu bar preview
/// running; only the preview's ⏻ button quits. A logout, restart or shutdown must still end it, or Steinra would hold
/// the Mac's session open. The rule itself is shared with Windows (T51); reading macOS's quit reasons is the Mac's part.
public enum QuitPolicy {
    public enum Outcome: Equatable, Sendable { case quit, keepInMenuBar }

    /// - Parameters:
    ///   - fromPreviewButton: the menu bar preview's ⏻ asked — the one real quit.
    ///   - sessionEnding: the user's session ends (macOS: `NSWorkspace.willPowerOffNotification` or a session-ending
    ///     quit reason; Windows: `WM_QUERYENDSESSION`).
    public static func outcome(fromPreviewButton: Bool, sessionEnding: Bool) -> Outcome {
        fromPreviewButton || sessionEnding ? .quit : .keepInMenuBar
    }

    #if canImport(CoreServices)
    /// The reasons macOS puts on its quit Apple event (`kAEQuitReason`) when the user's session ends.
    static let sessionEndingReasons: Set<OSType> = Set([kAELogOut, kAEReallyLogOut, kAEShowRestartDialog,
                                                        kAEShowShutdownDialog, kAERestart, kAEShutDown].map { OSType($0) })

    /// - Parameter quitReason: the quit Apple event's reason, nil for ⌘Q and for the Dock's Quit, which give none.
    public static func outcome(fromPreviewButton: Bool, sessionEnding: Bool, quitReason: OSType?) -> Outcome {
        let reasonEndsSession = quitReason.map(sessionEndingReasons.contains) ?? false
        return outcome(fromPreviewButton: fromPreviewButton, sessionEnding: sessionEnding || reasonEndsSession)
    }
    #endif
}
