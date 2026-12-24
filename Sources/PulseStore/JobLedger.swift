import Foundation
import PulseCore

/// How long the gate's jobs took, `job-runs.jsonl` beside Steinra's other files (T226): one line for each job that ran and ended, the newest
/// `keep` of them. An actor, so nothing of it runs on the main thread and two lines never interleave.
public actor JobLedger {
    let url: URL
    /// About a month of his agents' jobs (1,000 in a week, 2026-12-23), 150 bytes each.
    public static let keep = 2_000
    /// Lines past `keep` before the file is written anew.
    static let slack = 200
    private var lines: Int?

    /// - base: Steinra's own folder.
    public init(base: URL = StoredJSON<Int>.supportURL("")) { url = base.appendingPathComponent("job-runs.jsonl") }

    /// The runs kept, oldest first. A line that does not read costs that line.
    public func runs() -> [JobRun] { read().values }

    private func read() -> ActivityStore.Lines<JobRun> {
        let found: ActivityStore.Lines<JobRun> = ActivityStore.decodeLines(url)
        if found.isRead { lines = found.values.count + found.bad }
        return found
    }

    /// What they say of the next ones, made here: 2,000 lines are no work for the main thread.
    public func past() -> PastRuns { PastRuns(runs()) }

    /// `past`, or nil while the file is there and cannot be read: to be asked again, not taken for no runs (T229).
    public func pastIfRead() -> PastRuns? {
        let found = read()
        return found.isRead ? PastRuns(found.values) : nil
    }

    public func append(_ run: JobRun) {
        let before = lines ?? runs().count
        ActivityStore.appendLine(ActivityStore.encode(run), to: url)
        lines = before + 1
        if before + 1 > Self.keep + Self.slack { cut() }
    }

    /// The newest `keep` lines as they stand.
    private func cut() {
        guard case .data(let data) = WholeFile.read(url) else { return }
        let kept = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).suffix(Self.keep)
        do {
            try AtomicFile.replace(url, with: Data((kept.joined(separator: "\n") + "\n").utf8))
            lines = kept.count
        } catch { ActivityStore.log.error("job-runs.jsonl not cut: \(error.localizedDescription)") }
    }
}
