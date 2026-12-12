import WinSDK

/// The calling thread's own CPU time (kernel + user), for a test's time budget (T125): wall time also counts every other
/// program's load - a full laptop (1.4 GB free, other agents' jobs) stretched a 2 s list to 103 s - while this counts
/// only the work the code under test did.
enum ThreadClock {
    static func seconds() -> Double {
        var created = FILETIME(), ended = FILETIME(), kernel = FILETIME(), user = FILETIME()
        guard GetThreadTimes(GetCurrentThread(), &created, &ended, &kernel, &user) else { return 0 }
        func ticks(_ t: FILETIME) -> Double { Double(UInt64(t.dwHighDateTime) << 32 | UInt64(t.dwLowDateTime)) }
        return (ticks(kernel) + ticks(user)) / 10_000_000
    }
}
