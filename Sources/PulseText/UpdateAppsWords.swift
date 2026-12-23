import PulseCore

/// Update apps' sentences that are put together.
public enum UpdateAppsWords {
    /// Why an update waits, with what runs in the program: a render without a window is on no Dock (T242).
    public static func open(_ program: String, _ use: PackageUse) -> String {
        let first = tf(.updOpen, ["program": program])
        return ([use.holdsSession ? AboutWords.sentences(first, t(.updAppHasSessionWindows)) : first] + use.jobs.map { tf(.diskFactRunning, ["app": $0]) }).joined(separator: "\n")
    }
}
