import WinSDK

/// Process starts that hand the new program only the handles named (T113, 2026-12-06). CreateProcess with inheritance
/// on passes every inheritable handle Steinra holds, and Steinra starts tools from several threads at once (Update
/// drivers & apps' winget, Laptop's nvidia-smi, the pages' schtasks and PowerShell): a pipe another thread had just made
/// went along into this program, and that thread's read then waited for this program to end, up to winget's hour.
public enum InheritOnly {
    /// Runs `body` with an attribute list naming `handles` (PROC_THREAD_ATTRIBUTE_HANDLE_LIST), for a CreateProcessW with
    /// EXTENDED_STARTUPINFO_PRESENT; nil when Windows would not build the list. Each handle must be inheritable.
    public static func withList<T>(_ handles: [HANDLE?], _ body: (LPPROC_THREAD_ATTRIBUTE_LIST?) -> T) -> T? {
        var size: SIZE_T = 0
        _ = InitializeProcThreadAttributeList(nil, 1, 0, &size)
        let list = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { list.deallocate() }
        let attributes: LPPROC_THREAD_ATTRIBUTE_LIST? = OpaquePointer(list)
        guard InitializeProcThreadAttributeList(attributes, 1, 0, &size) else { return nil }
        defer { DeleteProcThreadAttributeList(attributes) }
        // The list keeps a pointer to the handles, not a copy: they live in memory of their own until it is deleted.
        let buffer = UnsafeMutablePointer<HANDLE?>.allocate(capacity: handles.count)
        defer { buffer.deallocate() }
        buffer.initialize(from: handles, count: handles.count)
        let handleList = DWORD_PTR(0x0002_0002)  // PROC_THREAD_ATTRIBUTE_HANDLE_LIST (a macro Swift does not import)
        guard UpdateProcThreadAttribute(attributes, 0, handleList, buffer,
                                        SIZE_T(MemoryLayout<HANDLE?>.stride * handles.count), nil, nil) else { return nil }
        return body(attributes)
    }
}
