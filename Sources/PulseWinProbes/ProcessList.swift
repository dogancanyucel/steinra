import WinSDK

/// The one walk of Windows' process list every probe reads (T108). A refused snapshot is unknown, never an empty
/// list: an empty answer reads as "nothing runs, nothing holds a file", which turned leftovers Not used and ticked,
/// a pending quit into "quit", and a minute's app groups into none.
enum ProcessList {
    struct Entry: Equatable {
        var pid: DWORD
        var parent: DWORD
        var name: String
    }

    /// Tries after the first refusal and the pause between them: a snapshot is refused for a moment when memory is
    /// short, so two more tries 50 ms apart (T101's flake measured one such moment in three full suites).
    static let retries = 2
    static let pauseMilliseconds: DWORD = 50

    /// Every process Windows lists now; nil when it gave no snapshot after `retries` more tries.
    static func read() -> [Entry]? {
        read(take: { CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPPROCESS), 0) })
    }

    /// `take` is the snapshot call, a test's stand-in for a refused one.
    static func read(take: () -> HANDLE?) -> [Entry]? {
        var shot = take()
        for _ in 0..<retries where shot == nil || shot == INVALID_HANDLE_VALUE {
            Sleep(pauseMilliseconds)
            shot = take()
        }
        guard let shot, shot != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(shot) }
        var entry = PROCESSENTRY32W()
        entry.dwSize = DWORD(MemoryLayout<PROCESSENTRY32W>.size)
        // A snapshot with no first entry is no answer either: Windows always lists at least the system and this process.
        guard Process32FirstW(shot, &entry) else { return nil }
        var out: [Entry] = []
        repeat {
            let name = withUnsafeBytes(of: entry.szExeFile) { raw in
                String(decoding: raw.bindMemory(to: WCHAR.self).prefix { $0 != 0 }, as: UTF16.self)
            }
            out.append(Entry(pid: entry.th32ProcessID, parent: entry.th32ParentProcessID, name: name))
        } while Process32NextW(shot, &entry)
        return out
    }
}
