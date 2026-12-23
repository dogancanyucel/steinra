import Darwin
import Foundation
import PulseCore
import PulseProbes
import Synchronization

/// The signals that end `steinra run`, handed on to its whole job. While the job waits they only end the wait. Taken by dispatch sources,
/// not C handlers: which processes belong to the job can be asked only outside a handler. Passed to the job's own process alone, a stop
/// ended the shell of `blender … | tail` and left Blender running on, on no list and with its memory uncounted (T205).
final class GateStop: Sendable {
    private struct State { var child: pid_t = 0, signal: Int32 = 0, passedOn = false }
    private let state = Mutex(State())
    /// The signals taken here. One the caller ignores stays ignored, for the job too: `nohup steinra run … &` outlives its tab.
    let taken: [Int32]
    private let sources: [any DispatchSourceSignal]
    private let bell = DispatchSemaphore(value: 0)

    /// The wait's sleep, which a signal ends: the process itself ignores it now, so `usleep` slept on, and the owner's Cancel of a
    /// timed job was heard up to 5 s late (T206).
    func sleep(_ seconds: TimeInterval) { _ = bell.wait(timeout: .now() + seconds) }

    init() {
        taken = [SIGINT, SIGTERM, SIGHUP].filter { number in
            var now = sigaction()
            sigaction(number, nil, &now)
            return unsafeBitCast(now.__sigaction_u.__sa_handler, to: Int.self) != unsafeBitCast(SIG_IGN, to: Int.self)
        }
        let queue = DispatchQueue(label: "steinra-stop")
        sources = taken.map { number in
            signal(number, SIG_IGN)   // The source sees it all the same; the job gets the default back (`GateRun.spawn`).
            return DispatchSource.makeSignalSource(signal: number, queue: queue)
        }
        for (number, source) in zip(taken, sources) {
            source.setEventHandler { [weak self] in self?.came(number) }
            source.resume()
        }
    }

    /// Whether the running job was asked to stop through this command.
    var passedOn: Bool { state.withLock(\.passedOn) }

    /// Writes to a pipe nobody reads fail from now on instead of ending this process. Returns the signal for the job to have back, unless the caller
    /// had it ignored already.
    func ignoresBrokenPipes() -> [Int32] {
        let was = signal(SIGPIPE, SIG_IGN)
        return unsafeBitCast(was, to: Int.self) == unsafeBitCast(SIG_IGN, to: Int.self) ? [] : [SIGPIPE]
    }

    /// The signal that ended the wait, if one came before the job started.
    var signalled: Int32? { state.withLock { $0.signal != 0 ? $0.signal : nil } }

    /// The job runs as `child` from now on; a signal that came while it started is passed on.
    func started(_ child: pid_t) {
        let waiting = state.withLock { state -> Int32 in
            state.child = child
            state.passedOn = state.signal != 0
            return state.signal
        }
        // Ctrl-C reached the terminal's group before the job was in it: it is sent, not left to the terminal.
        if waiting != 0 { Self.pass(waiting, to: child, byTerminal: false) }
    }

    private func came(_ number: Int32) {
        let child = state.withLock { state -> pid_t in
            if state.child == 0 { state.signal = number } else { state.passedOn = true }
            return state.child
        }
        bell.signal()
        if child > 0 { Self.pass(number, to: child, byTerminal: number == SIGINT) }
    }

    /// To all of the job: a `steinra run` inside it too, which waited on for its own grant and rendered later (T206). SIGINT from the
    /// terminal already reaches the job (same process group). A job the conductor or the owner paused runs its handler only once it
    /// runs again, so every process of it is woken too (T93: cancel_job left a paused render frozen).
    private static func pass(_ number: Int32, to child: pid_t, byTerminal: Bool) {
        let rows = ProcessProbe.shared.read(includeUnreadable: true) ?? []
        let job = [child] + ProcessTree.everything(under: child, rows: rows, myUID: getuid(), never: [getpid()]).map(\.pid).filter { $0 != child }
        for pid in job {
            if !byTerminal { kill(pid, number) }
            kill(pid, SIGCONT)
        }
    }
}

/// cancel_job of a job whose own `steinra run` was killed (T207).
enum GateOrphan {
    /// How long an agent's call waits for the end; a render that saves on the way out may take longer, and is named.
    static let wait: TimeInterval = 5

    /// Whether all of the job ended. When its first process went and a step still saves, the request goes on naming one that runs, at once:
    /// by a dead one Steinra's next look and the next cancel took the job for over, and its place and memory were given away.
    static func end(_ job: JobKey, files: GateFiles) -> Bool {
        guard let asked = files.requests().first(where: { $0.child == job }),
              let all = ProcessControl.stopGateJob(job, ofGoneClient: asked.client.pid) else { return false }
        let deadline = Date().addingTimeInterval(wait)
        var named = job
        while true {
            let left = all.filter(ProcessProbe.alive)
            guard let first = left.first else { return true }
            if !left.contains(named), var request = files.request(asked.id) {
                request.child = first
                named = first
                do { try files.ask(request) } catch { Steinra.say("could not tell Steinra the job's process: \(error.localizedDescription)") }
            }
            if Date() >= deadline { return false }
            usleep(20_000)
        }
    }
}
