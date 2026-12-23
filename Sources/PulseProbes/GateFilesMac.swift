import Foundation
import PulseCore
// The gate's file protocol moved to PulseGateKit so the Windows laptop's `steinra` speaks it too (T51 part 4); the
// Mac's callers keep `import PulseProbes` and get it from here.
@_exported import PulseGateKit
// The minute log and Steinra's own JSON files moved to PulseStore so Windows' History keeps the same log (T51); the
// same: the Mac's callers get it through `import PulseProbes`.
@_exported import PulseStore

extension GateFiles {
    /// `gate/` under Steinra's Application Support folder (a test moves it with `CFFIXED_USER_HOME`).
    public init() { self.init(root: StoredJSON<Int>.supportURL("gate")) }

    /// Whether the app itself is among the owner's processes, whatever its last state says.
    public static func appRuns(_ rows: [ProcessRow], myUID: UInt32 = getuid()) -> Bool {
        rows.contains { $0.uid == myUID && $0.path.hasSuffix(".app/Contents/MacOS/" + ThisApp.name) }
    }
}

extension GateDesk {
    /// The owner's Cancel on the Mac: SIGTERM wakes the waiting client, which reads the state that names the job.
    public static func cancel(_ id: String, files: GateFiles, state: GateState, cancelled: Set<String>) -> CancelOutcome {
        cancel(id, files: files, state: state, cancelled: cancelled,
               send: ProcessControl.stopGateClients,
               alive: ProcessProbe.alive)
    }
}
