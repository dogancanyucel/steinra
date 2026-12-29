import Synchronization

/// The step the gate's look, or a read of the process list, is at, set from whichever thread does it, for the log when one hangs (T343).
final class LookStep: Sendable {
    /// In the log by its name here. From `list` on: the parts of `WorkControl.readAndObserve`, those from `arguments` on asked about one program (T346).
    enum Name: String { case none, requests, processes, memory, files, gpuHolders, gpuUse, pageAndOrder, list, renders, reservations, simulators, jobs, sessions, renderRuns, arguments, folder, pipes, terminal, startedBy, helper, launchd, chat }
    static let shared = LookStep()
    private let step = Mutex((name: Name.none, pid: Int32?.none))
    var now: Name {
        get { step.withLock { $0.name } }
        set { step.withLock { $0 = (newValue, nil) } }
    }
    /// The program the step asks about; nil when it asks about none.
    var pid: Int32? { step.withLock { $0.pid } }

    /// Asks macOS about one program, and says so while it does; the step before stands again after.
    func asks<T>(_ name: Name, _ pid: Int32, _ ask: () -> T) -> T {
        let before = step.withLock { now in defer { now = (name, pid) }; return now }
        defer { step.withLock { $0 = before } }
        return ask()
    }
}
