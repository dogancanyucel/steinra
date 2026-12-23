import Darwin
import Foundation
import PulseCore
import Synchronization

/// Tells a job left running by a session that ended from what launchd started itself: both have launchd as parent.
/// launchd's own job list says which pids are its (`SMCopyAllJobDictionaries`: an app, a login item, a service, the
/// system's daemons too), in this process, without a spawn and without root: 3-6 ms for each of the two domains
/// (2026-12-19), so it is read only when a process not asked about before could be a job. Deprecated since 10.10 with no
/// successor, so it is looked up by name: gone in a later macOS, the answer is "unknown" and such jobs are left out, never a
/// login item listed. Background items' states are read from the same list (T206).
public final class LaunchdProbe: Sendable {
    public static let shared = LaunchdProbe()

    private struct State {
        var pids: Set<Int32> = []
        var readAt = Date.distantPast
        /// The same moment on a clock nobody can set.
        var readSteady: ContinuousClock.Instant?
        /// A process never moves between these while it lives under launchd.
        var known: [JobKey: UnderLaunchd] = [:]
    }
    private let state = Mutex(State())
    private let list: @Sendable () -> Set<Int32>?
    private let now: @Sendable () -> Date
    private let steady: @Sendable () -> ContinuousClock.Instant
    static let mostKnown = 500

    /// - list: launchd's running jobs; nil when it gives none.
    /// - now, steady: the wall clock and the steady one (tests set them).
    init(list: @escaping @Sendable () -> Set<Int32>? = LaunchdProbe.pids, now: @escaping @Sendable () -> Date = { Date() },
         steady: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) { self.list = list; self.now = now; self.steady = steady }

    /// nil when launchd's list or the process cannot be read; asked again at the next read then.
    public func says(_ key: JobKey) -> UnderLaunchd? {
        // Start unread: it could be another process by the next read.
        guard key.started > 0 else { return nil }
        return state.withLock { s in
            if let known = s.known[key] { return known }
            // A list older than the process cannot name it; a second's margin for a clock read on the other side of it.
            // Its age too: after the clock was set back a new process's start is before the list's date, and it was said to be
            // left behind for good (T196).
            let wall = now(), moment = steady()
            let listAge = s.readSteady.map { (moment - $0) / .seconds(1) } ?? .infinity
            if s.readAt.timeIntervalSince1970 < key.started + 1 || wall.timeIntervalSince1970 - key.started < listAge + 1 {
                guard let pids = list() else { return nil }
                s.pids = pids
                s.readAt = wall
                s.readSteady = moment
            }
            let answer: UnderLaunchd
            if s.pids.contains(key.pid) {
                answer = .launchdJob
            } else {
                let session = getsid(key.pid)
                guard session > 0 else { return nil }
                answer = session == key.pid ? .detached : .leftBehind
            }
            if s.known.count >= Self.mostKnown { s.known = [:] }
            s.known[key] = answer
            return answer
        }
    }

    /// Every job launchd has loaded in the owner's domain or the system's, by label, with the pid of each that runs; nil when it
    /// gives none. The same as `launchctl list` and `launchctl print system` say (422 of the system's, 526 of the owner's, 2026-12-22).
    public static func jobs(system: Bool) -> [String: Int32?]? {
        typealias Copy = @convention(c) (CFString) -> Unmanaged<CFArray>?
        guard let framework = dlopen("/System/Library/Frameworks/ServiceManagement.framework/ServiceManagement", RTLD_LAZY),
              let symbol = dlsym(framework, "SMCopyAllJobDictionaries"),
              let domain = dlsym(framework, system ? "kSMDomainSystemLaunchd" : "kSMDomainUserLaunchd")?.assumingMemoryBound(to: CFString.self).pointee,
              let jobs = unsafeBitCast(symbol, to: Copy.self)(domain)?.takeRetainedValue() as? [[String: Any]], !jobs.isEmpty else { return nil }
        return Dictionary(jobs.compactMap { job in (job["Label"] as? String).map { ($0, (job["PID"] as? NSNumber)?.int32Value) } }, uniquingKeysWith: { $0 ?? $1 })
    }

    /// The pids of launchd's running jobs in both domains; nil unless both were read.
    static func pids() -> Set<Int32>? {
        guard let mine = jobs(system: false), let system = jobs(system: true) else { return nil }
        let out = Set([mine, system].flatMap { $0.values.compactMap { $0 } })
        return out.isEmpty ? nil : out
    }
}
