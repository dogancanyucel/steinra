import PulseCore
import WinSDK

/// One process as the walk reads it, before it is summed into its program.
struct ProcessSeen: Equatable {
    var name: String
    var path: String
    var pid: UInt32
    var bytes: UInt64
    var started: Double? = nil
}

public enum RunningPrograms {
    /// Every process this user can open, summed by program name (case-insensitive, as Windows treats file names), with
    /// whether the program has a window a normal quit can reach. Processes Windows will not open (system ones, other
    /// users') are left out, not shown as zero. nil when Windows gave no process list (`ProcessList`, T108).
    /// Cost: one Toolhelp snapshot, one `OpenProcess` per process and one walk of the top-level windows - measured with
    /// the page open in PLAN.md "Windows app target".
    public static func read() -> [WinProgram]? {
        guard let entries = ProcessList.read() else { return nil }
        var seen: [ProcessSeen] = []
        for entry in entries {
            if let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, entry.pid) {
                var counters = PROCESS_MEMORY_COUNTERS_EX2()
                let size = DWORD(MemoryLayout<PROCESS_MEMORY_COUNTERS_EX2>.size)
                let read = withUnsafeMutablePointer(to: &counters) {
                    $0.withMemoryRebound(to: PROCESS_MEMORY_COUNTERS.self, capacity: 1) { K32GetProcessMemoryInfo(process, $0, size) }
                }
                let path = imagePath(process), started = WorkProbe.started(process)?.timeIntervalSince1970
                CloseHandle(process)
                if read { seen.append(ProcessSeen(name: entry.name, path: path, pid: entry.pid,
                                                  bytes: UInt64(counters.PrivateWorkingSetSize), started: started)) }
            }
        }
        let windows = TopWindows.read()
        return summed(seen, windowOwners: Set(windows.map(\.pid)), inUse: TopWindows.inUse(windows))
    }

    /// The process's executable path; empty when Windows gives none.
    static func imagePath(_ process: HANDLE) -> String {
        var buffer = [WCHAR](repeating: 0, count: 1024)
        var length = DWORD(buffer.count)
        guard QueryFullProcessImageNameW(process, 0, &buffer, &length), length > 0 else { return "" }
        return String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
    }

    /// Processes summed by program name; the first spelling and the first readable path seen are the ones kept.
    static func summed(_ processes: [ProcessSeen], windowOwners: Set<UInt32> = [], inUse: Set<UInt32> = []) -> [WinProgram] {
        var order: [String] = []
        var byName: [String: WinProgram] = [:]
        for process in processes {
            let key = process.name.lowercased()
            if byName[key] == nil { order.append(key) }
            var program = byName[key] ?? WinProgram(name: process.name, path: "", pids: [], bytes: 0, hasWindow: false,
                                                    isForeground: false)
            program.pids.append(process.pid)
            if let started = process.started { program.starts[process.pid] = started }
            program.bytes += process.bytes
            if program.path.isEmpty { program.path = process.path }
            if windowOwners.contains(process.pid) { program.hasWindow = true }
            if inUse.contains(process.pid) { program.isForeground = true }
            program.each[process.pid] = WinProgram.Process(path: process.path, bytes: process.bytes, hasWindow: windowOwners.contains(process.pid))
            byName[key] = program
        }
        return order.compactMap { byName[$0] }
    }

    /// Biggest first (the Mac's Running list order), a name between equals so the order never flickers; or by name.
    public static func sorted<T>(_ items: [T], byName: Bool, name: (T) -> String, bytes: (T) -> UInt64) -> [T] {
        items.sorted {
            let a = name($0).lowercased(), b = name($1).lowercased()
            if byName { return a == b ? bytes($0) > bytes($1) : a < b }
            return bytes($0) == bytes($1) ? a < b : bytes($0) > bytes($1)
        }
    }

    /// `GetWindowsDirectoryW`, e.g. `C:\WINDOWS`; empty when it cannot be read (then nothing counts as Windows' own
    /// by its folder, and `WinFreeUp` still keeps Explorer and unreadable paths without Quit).
    public static func windowsFolder() -> String {
        var buffer = [WCHAR](repeating: 0, count: 512)
        let length = GetWindowsDirectoryW(&buffer, UINT(buffer.count))
        guard length > 0, Int(length) < buffer.count else { return "" }
        return String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
    }
}

/// The windows a normal quit reaches: visible, top-level and unowned, not tool windows - the ones with a taskbar
/// button. `WM_CLOSE` to them is what the window's own close button sends. A UWP app's frame is listed as the app's
/// own window (`WinAppFrames`, T111).
enum TopWindows {
    struct Window { var handle: HWND; var pid: UInt32 }

    static func read() -> [Window] {
        final class Box { var handles: [HWND] = []; var seen: [WinAppFrames.Seen] = [] }
        let box = Box()
        let unmanaged = Unmanaged.passRetained(box)
        defer { unmanaged.release() }
        EnumWindows({ window, context in
            guard let window, let raw = UnsafeRawPointer(bitPattern: Int(context)) else { return true }
            let box = Unmanaged<Box>.fromOpaque(raw).takeUnretainedValue()
            let onTaskbar = IsWindowVisible(window) && GetWindow(window, UINT(GW_OWNER)) == nil
                && GetWindowLongW(window, GWL_EXSTYLE) & Int32(WS_EX_TOOLWINDOW) == 0
            let className = TopWindows.className(window)
            // Hidden windows matter only as a minimized UWP app's content window, matched by title.
            guard onTaskbar || className == WinAppFrames.contentClass else { return true }
            var pid: DWORD = 0
            GetWindowThreadProcessId(window, &pid)
            let isFrame = className == WinAppFrames.frameClass
            box.handles.append(window)
            box.seen.append(WinAppFrames.Seen(id: box.handles.count - 1, pid: pid, className: className,
                                              title: isFrame || className == WinAppFrames.contentClass ? TopWindows.title(window) : "",
                                              onTaskbar: onTaskbar, contentPids: isFrame ? TopWindows.contentPids(window) : []))
            return true
        }, LPARAM(Int(bitPattern: unmanaged.toOpaque())))
        return WinAppFrames.owners(box.seen).map { Window(handle: box.handles[$0.id], pid: $0.pid) }
    }

    /// The programs in use (`WinFreeUp.inUse`): the owner of the foreground window, a UWP frame's app for its frame. `windows` as
    /// Windows lists them, the top one first.
    static func inUse(_ windows: [Window], own: UInt32 = GetCurrentProcessId()) -> Set<UInt32> {
        var pid: DWORD = 0
        if let window = GetForegroundWindow() {
            if let listed = windows.first(where: { $0.handle == window }) { pid = listed.pid } else { GetWindowThreadProcessId(window, &pid) }
        }
        return WinFreeUp.inUse(pid == 0 ? nil : pid, own: own, below: pid == 0 || pid == own ? windows.map { ($0.pid, isOnScreen($0.handle), has($0.handle, Int32(WS_EX_TOPMOST))) } : [])
    }

    static func has(_ window: HWND, _ style: Int32) -> Bool { GetWindowLongW(window, GWL_EXSTYLE) & style != 0 }

    /// Neither minimized nor cloaked (on another desktop, or a Store app Windows has put to sleep), nor a layer the mouse goes through (an
    /// overlay over the whole screen): nobody works in one.
    static func isOnScreen(_ window: HWND) -> Bool {
        if has(window, Int32(WS_EX_TRANSPARENT) | Int32(WS_EX_NOACTIVATE)) { return false }
        var cloaked: DWORD = 0
        // DWMWA_CLOAKED = 14.
        if DwmGetWindowAttribute(window, 14, &cloaked, DWORD(MemoryLayout<DWORD>.size)) == S_OK, cloaked != 0 { return false }
        return !IsIconic(window)
    }

    static func className(_ window: HWND) -> String {
        var buffer = [WCHAR](repeating: 0, count: 256)
        let length = GetClassNameW(window, &buffer, Int32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF16.self) : ""
    }

    static func title(_ window: HWND) -> String {
        var buffer = [WCHAR](repeating: 0, count: 512)
        let length = GetWindowTextW(window, &buffer, Int32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF16.self) : ""
    }

    /// The processes of a frame's child content windows.
    static func contentPids(_ frame: HWND) -> [UInt32] {
        final class Box { var pids: [UInt32] = [] }
        let box = Box()
        let unmanaged = Unmanaged.passRetained(box)
        defer { unmanaged.release() }
        EnumChildWindows(frame, { child, context in
            guard let child, let raw = UnsafeRawPointer(bitPattern: Int(context)) else { return true }
            guard TopWindows.className(child) == WinAppFrames.contentClass else { return true }
            var pid: DWORD = 0
            GetWindowThreadProcessId(child, &pid)
            Unmanaged<Box>.fromOpaque(raw).takeUnretainedValue().pids.append(pid)
            return true
        }, LPARAM(Int(bitPattern: unmanaged.toOpaque())))
        return box.pids
    }
}

/// Closing a program the owner confirmed (owner, 2026-11-12: nothing closed without a confirmation, force only after a
/// second one). Never called for a program `WinFreeUp` gives no Quit.
public enum ProgramControl {
    /// A normal quit: `WM_CLOSE` to each of the program's windows, as its own close button does, so it may ask to save.
    /// The ids were read before the confirmation, which may stay open for minutes, and Windows reuses an ended process's
    /// id: a window is asked only while its process is still the one read - same executable name and same start
    /// (`isSame`). Returns how many windows were asked; 0 means nothing could be asked.
    @discardableResult
    public static func askToClose(_ program: WinProgram) -> Int {
        askToClose(pids: program.pids.filter { pid in
            guard let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, pid) else { return false }
            defer { CloseHandle(process) }
            return isSame(process, pid: pid, as: program)
        })
    }

    /// `WM_CLOSE` to the windows of exactly these processes; callers check first that each id is still the process the
    /// owner confirmed (by name here, by start time in `WorkProbe.askToClose`).
    @discardableResult
    static func askToClose(pids: [UInt32]) -> Int {
        let wanted = Set(pids)
        var asked = 0
        for window in TopWindows.read() where wanted.contains(window.pid) {
            if PostMessageW(window.handle, UINT(WM_CLOSE), 0, 0) { asked += 1 }
        }
        return asked
    }

    /// Force quit after the second confirmation: each process still running ends at once, nothing in it saved.
    /// Windows reuses an ended process's id, so each one is ended only while it is still the process read (`isSame`) -
    /// a new process that took the id, even one of the same program (a new python.exe job), is left alone. Returns how
    /// many of them still ran and how many of those are gone a moment later: a helper that leaves by itself with the first one is no refusal,
    /// and counted by the ends Windows took, a browser wholly gone was "still open" (T223).
    public static func forceEnd(_ program: WinProgram) -> (ran: Int, ended: Int) { forceEnd(program, wait: 1, end: terminate) }

    static func forceEnd(_ program: WinProgram, wait: Double, end: (WinProgram, UInt32) -> Bool) -> (ran: Int, ended: Int) {
        let ran = running(program)
        let took = ran.filter { end(program, $0) }
        // Not one was taken: refused, and nothing to wait for.
        let left = took.isEmpty ? running(program) : WorkProbe.settled(within: wait) { running(program) }
        return (ran.count, ran.count - left.count)
    }

    private static func terminate(_ program: WinProgram, _ pid: UInt32) -> Bool {
        guard let process = OpenProcess(DWORD(PROCESS_TERMINATE) | DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, pid) else { return false }
        defer { CloseHandle(process) }
        return isSame(process, pid: pid, as: program) && TerminateProcess(process, 1)
    }

    /// The processes of it that still run, each still the one read.
    public static func running(_ program: WinProgram) -> [UInt32] {
        program.pids.filter { pid in
            guard let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, pid) else { return false }
            defer { CloseHandle(process) }
            var code: DWORD = 0
            return isSame(process, pid: pid, as: program) && GetExitCodeProcess(process, &code) && code == DWORD(STILL_ACTIVE)
        }
    }

    /// The open process is the one `program` was read with: its executable has the program's name and it started when
    /// it was read (to the millisecond, as `WorkProbe.openSame`). A start never read is no match (T202, G3-3: the name
    /// alone let a force quit confirmed minutes later end a new job that took the id).
    static func isSame(_ process: HANDLE, pid: UInt32, as program: WinProgram) -> Bool {
        guard isNamed(RunningPrograms.imagePath(process), program.name), let expected = program.starts[pid],
              let now = WorkProbe.started(process)?.timeIntervalSince1970 else { return false }
        return abs(now - expected) < 0.001
    }

    /// The path's file name is `name`, compared without case as Windows compares file names.
    static func isNamed(_ path: String, _ name: String) -> Bool {
        guard let last = path.split(separator: "\\").last else { return false }
        return last.lowercased() == name.lowercased()
    }
}
