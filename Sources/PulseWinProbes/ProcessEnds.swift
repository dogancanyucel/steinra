import Foundation
import PulseCore
import WinSDK

/// Tells which of some processes have ended by asking Windows of the handles it holds (T300): the strip's timer asks as it passes, so nothing is woken for it and no list is read again
/// and again to find out. A process stands under its number for as long as it is held, so no other can be taken for it.
public final class ProcessEnds {
    private var held: [JobKey: HANDLE] = [:]

    public init() {}
    deinit { for handle in held.values { CloseHandle(handle) } }

    public var watched: Set<JobKey> { Set(held.keys) }

    /// These from now on, and no others. One that Windows does not let be opened - an administrator's, or one that has ended meanwhile - is not among `watched`: its end is seen in the
    /// list of processes.
    public func watch(_ keys: Set<JobKey>) {
        for (key, handle) in held where !keys.contains(key) {
            CloseHandle(handle)
            held[key] = nil
        }
        for key in keys where held[key] == nil {
            held[key] = WorkProbe.openSame(WorkProbe.process(key), access: DWORD(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION))
        }
    }

    public var ended: Set<JobKey> { Set(held.filter { WaitForSingleObject($0.value, 0) == WAIT_OBJECT_0 }.keys) }
}
