// Game mode's Windows calls (T114): a process's priority class lowered and raised back, the windows on the taskbar,
// Windows' power mode overlay read, and the per-app GPU choice Windows keeps (Settings > System > Display > Graphics).
// The rules are PulseCore's `WinGameMode` / `GameGPU`.
import Foundation
import PulseCore
import WinSDK

public enum GameModeProbe {
    /// Lowers each process to below-normal priority, only where it runs at normal now: a process already slowed
    /// (the conductor's idle class) or raised by its own program keeps its class. Returns the ones lowered, each with
    /// its class before; a process Windows will not open (elevated, ended, another one on the pid) is skipped.
    public static func lower(_ keys: [JobKey]) -> [SlowedProcess] {
        keys.compactMap { key in
            guard let handle = WorkProbe.openSame(WorkProbe.process(key), access: DWORD(PROCESS_SET_INFORMATION | PROCESS_QUERY_LIMITED_INFORMATION))
            else { return nil }
            defer { CloseHandle(handle) }
            guard GetPriorityClass(handle) == DWORD(WinGameMode.normalPriority),
                  SetPriorityClass(handle, DWORD(WinGameMode.belowNormalPriority)) else { return nil }
            return SlowedProcess(key: key, priority: WinGameMode.normalPriority)
        }
    }

    /// Back to the class each had, only while it is still below normal: a class the owner or the program set
    /// meanwhile stays. The count raised.
    @discardableResult
    public static func raise(_ list: [SlowedProcess]) -> Int {
        var done = 0
        for slowed in list {
            guard let handle = WorkProbe.openSame(WorkProbe.process(slowed.key), access: DWORD(PROCESS_SET_INFORMATION | PROCESS_QUERY_LIMITED_INFORMATION))
            else { continue }
            if GetPriorityClass(handle) == DWORD(WinGameMode.belowNormalPriority), SetPriorityClass(handle, DWORD(slowed.priority)) { done += 1 }
            CloseHandle(handle)
        }
        return done
    }

    /// The priority class Windows reports for the key's process; nil when it will not open it.
    public static func priority(_ key: JobKey) -> UInt32? {
        guard let handle = WorkProbe.openSame(WorkProbe.process(key), access: DWORD(PROCESS_QUERY_LIMITED_INFORMATION)) else { return nil }
        defer { CloseHandle(handle) }
        let value = GetPriorityClass(handle)
        return value == 0 ? nil : UInt32(value)
    }

    /// The processes owning a window on the taskbar (the walk Free up memory's Quit uses).
    public static func windowedPIDs() -> Set<Int32> { Set(TopWindows.read().map { Int32(bitPattern: $0.pid) }) }

    /// Windows' power mode overlay in force, as the GUID text `AsusLaptop.setOverlay` takes; nil when Windows does not
    /// answer. `PowerGetEffectiveOverlayScheme` is exported by powrprof.dll but in no SDK header, so it is looked up by
    /// name, as its setter is.
    public static func overlay() -> String? {
        typealias GetOverlay = @convention(c) (UnsafeMutablePointer<GUID>) -> DWORD
        guard let library = withWide("powrprof.dll", { LoadLibraryW($0) }),  // not words: a system DLL's name
              let address = GetProcAddress(library, "PowerGetEffectiveOverlayScheme") else { return nil }  // not words: its export
        var value = GUID()
        guard unsafeBitCast(address, to: GetOverlay.self)(&value) == 0 else { return nil }
        var text = [WCHAR](repeating: 0, count: 64)
        guard StringFromGUID2(&value, &text, Int32(text.count)) > 0 else { return nil }
        return String(decoding: text.prefix { $0 != 0 }, as: UTF16.self)
            .trimmingCharacters(in: CharacterSet(charactersIn: "{}")).lowercased()
    }

    static let preferencesKey = #"Software\Microsoft\DirectX\UserGpuPreferences"#  // not words: a registry key
    static let gamesKey = #"System\GameConfigStore\Children"#  // not words: a registry key

    /// Windows' per-app GPU choices: each program path with its value text; nil when the key cannot be read.
    public static func gpuPreferences() -> [(path: String, value: String)]? {
        Registry.values(HKEY_CURRENT_USER, preferencesKey).map { values in
            values.compactMap { value in value.text.map { (value.name, $0) } }
        }
    }

    /// The programs Windows' Game Bar matched as games (their `MatchedExeFullPath`), lowercased.
    public static func knownGames() -> Set<String> {
        Set((Registry.subkeys(HKEY_CURRENT_USER, gamesKey) ?? []).compactMap { child in
            Registry.text(HKEY_CURRENT_USER, gamesKey + "\\" + child, "MatchedExeFullPath")?.lowercased()  // not words: Windows' value
        }.filter { !$0.isEmpty })
    }

    /// Writes one program's GPU choice; Windows' answer, 0 when it took it. Windows reads it at the program's next start.
    public static func setGPUPreference(_ path: String, _ value: String) -> Int {
        var data = Array(value.utf16) + [0]
        return Int(withWide(preferencesKey) { key in withWide(path) { name in
            RegSetKeyValueW(HKEY_CURRENT_USER, key, name, DWORD(REG_SZ), &data, DWORD(data.count * MemoryLayout<WCHAR>.size))
        }})
    }
}
