import Foundation

/// Which rows of My jobs an update of an app or tool would pull the ground from under: the ones that run from it, also without a window, and the ones his quit of it would end, in a
/// terminal app's windows. "Quit it first" alone said neither (the laptop's 9562735b and 8d6668e6; T242).
public struct PackageUse: Sendable, Equatable {
    /// Renders and commands, as My jobs calls them.
    public var jobs: [String]
    /// A Claude Code chat.
    public var holdsSession: Bool
    public var isEmpty: Bool { jobs.isEmpty && !holdsSession }

    /// - running: the processes that run from it (`UpdateChannels.running`). - rows: the whole list, for who stands above a job.
    /// - renders: render-run's live renders, which are no rows of `work`: his usual way to render without a window.
    public init(by running: [ProcessRow], place: UpdateChannels.CaskPlace, work: [WorkItem], renders: [RenderRun], rows: [ProcessRow]) {
        let pids = Set(running.map(\.pid))
        func isIn(_ hosts: Set<String>) -> Bool { hosts.contains { UpdateChannels.holds(place.apps, $0) } }
        let held = work.filter { w in !pids.isDisjoint(with: [w.pid] + w.treePIDs + w.pipeline) || isIn(RunningList.hosts([w], rows: rows)) }
        let rendering = renders.filter { r in
            let tree = ProcessTree.everything(under: r.id, rows: rows, myUID: rows.first { $0.pid == r.id }?.uid ?? 0)
            return !pids.isDisjoint(with: tree.map(\.pid)) || isIn(RunningList.hosts([], rows: rows, renderRuns: [r.id]))
        }
        let names = rendering.map(\.state.name) + held.filter { $0.kind == .render || $0.kind == .command }.map(\.called)
        // A render in a gate job stands in both.
        jobs = names.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        holdsSession = held.contains { $0.kind == .claudeSession }
    }
}
