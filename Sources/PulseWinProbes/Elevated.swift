import Foundation
import PulseCore
import WinSDK

/// A program run as administrator through the shell's "runas" verb, so Windows' own permission prompt asks first;
/// hidden, waited for after the owner answers. Background items (sc.exe, schtasks.exe) and Update drivers & apps
/// (Steinra's own elevated copy, T94) start theirs here.
public enum Elevated {
    public enum Run: Equatable, Sendable {
        case exited(UInt32)
        /// The owner said No to Windows' prompt.
        case cancelled
        /// Nothing ran.
        case couldNotStart
        /// It began, and Windows gives no process to wait for: what it did is unknown. As `couldNotStart` (T202, G6-8) it read as nothing done,
        /// and the way back of a service that may be disabled went with it (T223).
        case unwatched
        case timedOut
    }

    /// `file` (a full path) with `parameters` (one command line, already quoted), waiting up to `seconds`.
    public static func run(_ file: String, _ parameters: String, owner: UInt, seconds: UInt32) -> Run {
        let started = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        defer { if started >= 0 { CoUninitialize() } }
        return withWide(file) { file in withWide("runas") { verb in withWide(parameters) { arguments in
            var info = SHELLEXECUTEINFOW()
            info.cbSize = DWORD(MemoryLayout<SHELLEXECUTEINFOW>.size)
            info.fMask = 0x40 | 0x100 | 0x400  // SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI
            info.hwnd = HWND(bitPattern: owner)
            info.lpVerb = verb
            info.lpFile = file
            info.lpParameters = arguments
            info.nShow = Int32(SW_HIDE)
            guard ShellExecuteExW(&info) else { return GetLastError() == DWORD(ERROR_CANCELLED) ? .cancelled : .couldNotStart }
            guard let process = info.hProcess else { return .unwatched }
            defer { CloseHandle(process) }
            if WaitForSingleObject(process, seconds * 1000) == DWORD(WAIT_TIMEOUT) { return .timedOut }
            var code: DWORD = 0
            GetExitCodeProcess(process, &code)
            return .exited(code)
        }}}
    }

    /// This process's own executable, for a copy of itself run as administrator; nil when Windows does not say.
    public static func ownExecutable() -> String? {
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        let length = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
        guard length > 0, length < DWORD(buffer.count) else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
    }
}
