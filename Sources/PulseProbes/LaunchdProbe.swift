import Darwin
import Foundation
import PulseCore
import Synchronization

/// Tells a job left running by a session that ended from what launchd started itself: both have launchd as parent.
/// launchd's own job list says which pids are its (`SMCopyAllJobDictionaries`: an app, a login item, a service, the
/// system's daemons too), in this process and without a spawn: 3-6 ms for each of the two domains (2026-12-19), so it is
/// read only when a process not asked about before could be a job. Deprecated since 10.10 with no successor, so it is
/// looked up by name: gone in a later macOS, the answer is "unknown" and such jobs are left out, never a login item listed.
public final class LaunchdProbe: Sendable {
    public static let shared = LaunchdProbe()

    private struct State {
        var pids: Set<Int32> = []
        var readAt = Date.distantPast
        /// A process never moves between these while it lives under launchd.
        var known: [JobKey: UnderLaunchd] = [:]
    }
    private let state = Mutex(State())
    private let list: @Sendable () -> Set<Int32>?
    static let mostKnown = 500

    /// - list: launchd's running jobs; nil when it gives none.
    init(list: @escaping @Sendable () -> Set<Int32>? = LaunchdProbe.jobs) { self.list = list }

    /// nil when launchd's list or the process cannot be read; asked again at the next read then.
    public func says(_ key: JobKey) -> UnderLaunchd? {
        // Start unread: it could be another process by the next read.
        guard key.started > 0 else { return nil }
        return state.withLock { s in
            if let known = s.known[key] { return known }
            // A list older than the process cannot name it; a second's margin for a clock read on the other side of it.
            if s.readAt.timeIntervalSince1970 < key.started + 1 {
                guard let pids = list() else { return nil }
                s.pids = pids
                s.readAt = Date()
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

    /// The pids of launchd's running jobs, the owner's domain and the system's; nil unless both were read.
    static func jobs() -> Set<Int32>? {
        typealias Copy = @convention(c) (CFString) -> Unmanaged<CFArray>?
        guard let framework = dlopen("/System/Library/Frameworks/ServiceManagement.framework/ServiceManagement", RTLD_LAZY),
              let symbol = dlsym(framework, "SMCopyAllJobDictionaries") else { return nil }
        let copy = unsafeBitCast(symbol, to: Copy.self)
        var out: Set<Int32> = []
        for domain in ["kSMDomainUserLaunchd", "kSMDomainSystemLaunchd"] {
            guard let name = dlsym(framework, domain)?.assumingMemoryBound(to: CFString.self).pointee,
                  let jobs = copy(name)?.takeRetainedValue() as? [[String: Any]], !jobs.isEmpty else { return nil }
            out.formUnion(jobs.compactMap { ($0["PID"] as? NSNumber)?.int32Value })
        }
        return out.isEmpty ? nil : out
    }
}
