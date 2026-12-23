import PulseCore

extension WorkItem {
    /// The tag beside a job's name on My jobs and in the run order: who started it, and whether it runs on in the background with nobody
    /// above it (T149): "dogancanyucelhistory · in the background". The second alone did not say which agent renders (T210).
    public var tag: String {
        if kind == .claudeApp { return t(.workClaudeAppDetail) }
        return factLine([detail, isLeftBehind ? t(.workBackground) : nil])
    }
}
