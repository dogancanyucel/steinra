import PulseCore

/// What Windows' first question of a Stop says of a job without a window to close (T229).
public enum StopWords {
    /// "With everything it started" was untrue of a chat: its jobs with a row of their own run on (`WinJobs.stopMembers`).
    public static func withoutWindow(_ item: WorkItem) -> String {
        item.kind == .claudeSession ? t(.jobStopChatWindows) : tf(.jobStopNoWindowWindows, ["job": item.name])
    }
}
