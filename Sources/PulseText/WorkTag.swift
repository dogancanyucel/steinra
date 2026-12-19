import PulseCore

extension WorkItem {
    /// The tag beside a job's name on My jobs and in the run order: who started it, or that it runs on in the background
    /// with nobody above it (T149).
    public var tag: String {
        if kind == .claudeApp { return t(.workClaudeAppDetail) }
        return isLeftBehind && detail.isEmpty ? t(.workBackground) : detail
    }
}
