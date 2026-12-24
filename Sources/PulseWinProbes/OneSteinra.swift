import WinSDK

/// One Steinra at a time: a named mutex that lives as long as the process (Windows closes it at exit, even after a
/// crash). A launch that finds it taken hands over to the running Steinra and quits, so a second strip never reserves
/// a second band and never runs `recoverJobs`, which would wake the running one's paused jobs.
public enum OneSteinra {
    public enum Claim: Equatable, Sendable {
        case first
        case alreadyRunning
    }

    /// What CreateMutexW's answer means. A Steinra run as administrator makes the mutex with a high integrity label,
    /// so a normal launch cannot open it for all access: CreateMutexW returns no handle with ERROR_ACCESS_DENIED. The
    /// mutex exists, so a Steinra is running (T192 W8: read as "first copy", it woke the running one's jobs). Any
    /// other failure says nothing about a running Steinra; its strip window, found by class across integrity levels,
    /// decides, and with none found Steinra starts, since no Steinra at all would leave every job unmanaged.
    public static func claim(created: Bool, error: DWORD, stripFound: Bool) -> Claim {
        if created { return error == DWORD(ERROR_ALREADY_EXISTS) ? .alreadyRunning : .first }
        if error == DWORD(ERROR_ACCESS_DENIED) { return .alreadyRunning }
        return stripFound ? .alreadyRunning : .first
    }

    /// The running Steinra's process, by its strip's window; empty when none runs. Not by the file's name: the gate's client has the same.
    public static func running(stripClass: String = "SteinraStrip") -> Set<Int32> {  // not words: the strip's window class
        guard let window = withWide(stripClass, { FindWindowW($0, nil) }) else { return [] }
        var pid: DWORD = 0
        GetWindowThreadProcessId(window, &pid)
        return pid == 0 ? [] : [Int32(bitPattern: pid)]
    }

    /// The message that asks the running Steinra to wake a job, whose own process it names.
    public static let wakeMessage = "SteinraWakeJob"  // not words: a message's name

    /// `steinra run` was stopped with Ctrl+C while its job stands paused: the job can answer only once it runs, and no other program can end a pause Steinra holds
    /// (`WorkProbe.bind`, T278). false when no Steinra runs, with which its pauses have ended.
    @discardableResult
    public static func askToWake(_ job: Int32, stripClass: String = "SteinraStrip") -> Bool {  // not words: the strip's window class
        guard let window = withWide(stripClass, { FindWindowW($0, nil) }) else { return false }
        return PostMessageW(window, withWide(wakeMessage) { RegisterWindowMessageW($0) }, WPARAM(UInt32(bitPattern: job)), 0)
    }

    /// Opens or creates the mutex `name`. The handle is never closed: holding it is what marks this Steinra as the
    /// running one. `stripClass` is the strip's window class, asked only when CreateMutexW fails in another way.
    public static func claim(_ name: String, stripClass: String) -> Claim {
        let handle = withWide(name) { CreateMutexW(nil, false, $0) }
        let error = GetLastError()
        if handle == nil {
            let found = withWide(stripClass) { FindWindowW($0, nil) } != nil
            return claim(created: false, error: error, stripFound: found)
        }
        return claim(created: true, error: error, stripFound: false)
    }
}
