import Foundation
import PulseCore
import WinSDK

/// What keeps a leftover folder from going to the Recycle Bin now (T95, owner 2026-11-29: IObit Uninstaller's leftovers
/// would not delete): the files Windows deletes at its next start, and the files running programs have open as their
/// program or a loaded module. Read when leftovers are listed and again right before a move; the rules are
/// `WinRestartDeletes` and `WinUninstallRules.hold`.
public enum HeldFiles {
    /// Session Manager's PendingFileRenameOperations, read without admin; empty when there is none or it cannot be read
    /// (Windows' own Folder In Use question then stays the last word).
    public static func restartDeletes() -> [String] {
        let key = "SYSTEM\\CurrentControlSet\\Control\\Session Manager"  // not words: a registry key
        let name = "PendingFileRenameOperations"  // not words: a registry value's name
        var size: DWORD = 0
        let probe = withWide(key) { k in withWide(name) { RegGetValueW(HKEY_LOCAL_MACHINE, k, $0, DWORD(RRF_RT_REG_MULTI_SZ), nil, nil, &size) } }
        guard probe == ERROR_SUCCESS, size > 0 else { return [] }
        var buffer = [WCHAR](repeating: 0, count: Int(size) / MemoryLayout<WCHAR>.size + 2)
        size = DWORD(buffer.count * MemoryLayout<WCHAR>.size)
        let status = withWide(key) { k in withWide(name) { RegGetValueW(HKEY_LOCAL_MACHINE, k, $0, DWORD(RRF_RT_REG_MULTI_SZ), nil, &buffer, &size) } }
        guard status == ERROR_SUCCESS else { return [] }
        return WinRestartDeletes.deletes(multiString(Array(buffer.prefix(Int(size) / MemoryLayout<WCHAR>.size))))
    }

    /// A REG_MULTI_SZ's strings, empty ones kept (an empty target is how a delete is written). The closing terminators
    /// add empty pairs at the end, which `WinRestartDeletes` drops (an empty source is no path).
    static func multiString(_ units: [WCHAR]) -> [String] {
        units.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF16.self) }
    }

    /// Every running program's own file and loaded modules that lie inside one of `folders`, by program file name.
    /// A program Windows does not let this user look into (elevated, or the system's own) is skipped: unknown, so
    /// Windows' own question stays the last word for it. nil when Windows gave no process list (`ProcessList`, T108):
    /// an empty answer reads as "nothing holds it", which T96's leftovers turn into Not used, ticked.
    /// One process walk and one module walk per process (measured in PLAN.md "T95").
    public static func openFiles(under folders: [String]) -> [(program: String, path: String)]? {
        guard !folders.isEmpty else { return [] }
        guard let entries = ProcessList.read() else { return nil }
        let own = GetCurrentProcessId()
        var out: [(program: String, path: String)] = []
        for entry in entries where entry.pid != 0 && entry.pid != 4 && entry.pid != own {
            for path in modulePaths(entry.pid) where folders.contains(where: { WinUninstallRules.isInside(path, $0) }) {
                out.append((entry.name, path))
            }
        }
        return out
    }

    /// The files a process has loaded (its program first), read through a module snapshot; empty when Windows refuses.
    static func modulePaths(_ pid: DWORD) -> [String] {
        // TH32CS_SNAPMODULE | TH32CS_SNAPMODULE32; ERROR_BAD_LENGTH means the process was loading: one retry.
        var shot = CreateToolhelp32Snapshot(0x8 | 0x10, pid)
        if shot == INVALID_HANDLE_VALUE && GetLastError() == DWORD(ERROR_BAD_LENGTH) { shot = CreateToolhelp32Snapshot(0x8 | 0x10, pid) }
        guard shot != INVALID_HANDLE_VALUE else { return [] }
        defer { CloseHandle(shot) }
        var module = MODULEENTRY32W()
        module.dwSize = DWORD(MemoryLayout<MODULEENTRY32W>.size)
        var paths: [String] = []
        var more = Module32FirstW(shot, &module)
        while more {
            paths.append(withUnsafeBytes(of: module.szExePath) { raw in
                String(decoding: raw.bindMemory(to: WCHAR.self).prefix { $0 != 0 }, as: UTF16.self)
            })
            more = Module32NextW(shot, &module)
        }
        return paths
    }

    /// The hold of each folder among `pieces`, by piece id; registry keys are never held.
    public static func holds(_ pieces: [WinPiece]) -> [String: WinPieceHold] {
        let folders = pieces.filter { $0.kind != .registry }
        guard !folders.isEmpty else { return [:] }
        let pending = restartDeletes()
        let open = openFiles(under: folders.map(\.path))
        var out: [String: WinPieceHold] = [:]
        for piece in folders {
            if let hold = WinUninstallRules.hold(piece.path, restartDeletes: pending, openFiles: open) { out[piece.id] = hold }
        }
        return out
    }
}
