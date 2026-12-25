import Foundation
import PulseCore
import WinSDK

/// render-run's records of what runs now (T306): `claude-<user>\claude-renders\<id>.state` in his temporary folder, which Git Bash calls /tmp. A few small files, read with each list of
/// processes; the frames are counted only while the page shows them.
public enum RenderFiles {
    static var temp: String { NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\").trimmingCharacters(in: ["\\"]) }

    /// - commands: what each run was asked to run, by its process.
    public static func runs(countsFrames: Bool) -> (runs: [RenderRun], commands: [Int32: String]) { runs(in: temp, countsFrames: countsFrames) }

    static func runs(in temp: String, countsFrames: Bool, arguments: (Int32) -> [String]? = WorkProbe.arguments) -> (runs: [RenderRun], commands: [Int32: String]) {
        var out: [RenderRun] = [], commands: [Int32: String] = [:]
        for folder in names(temp + "\\claude-*") {
            let dir = temp + "\\" + folder.name + "\\claude-renders"
            for file in names(dir + "\\*.state") where file.size > 0 && file.size <= 64 << 10 {
                guard let text = try? String(contentsOfFile: dir + "\\" + file.name, encoding: .utf8), var state = RenderState(text: text), let pid = state.winpid else { continue }
                // Its number by Windows: the other one is Git Bash's own. A process that began later holds the number of a run that was killed.
                state.pid = pid
                guard let started = WorkProbe.key(pid).started as Double?, started > 0, started <= state.start.timeIntervalSince1970 + 5, let line = WinRenders.command(arguments(pid)) else { continue }
                commands[pid] = line
                let frames = countsFrames ? WinRenders.path(state.out, temp: temp).flatMap { isHere($0) ? count($0, since: newer(state, temp: temp)) : nil } : nil
                out.append(RenderRun(state: state, framesDone: frames))
            }
        }
        return (out, commands)
    }

    /// It lies on a drive of this PC. The frames are counted on the window's own thread, and across the network a server that does not answer held it for as long as Windows waits
    /// (F8132): they are not known there, which is not none.
    static func isHere(_ path: String) -> Bool {
        guard let letter = path.first, letter.isASCII, letter.isLetter, path.dropFirst().first == ":" else { return false }
        return withWide(String(letter) + ":\\") { GetDriveTypeW($0) } != UINT(DRIVE_REMOTE)
    }

    /// What counts as this run's: written since its stamp; since its start once that is gone.
    private static func newer(_ state: RenderState, temp: String) -> Date {
        WinRenders.path(state.stamp, temp: temp).flatMap { names($0).first?.written } ?? state.start
    }

    /// The pictures written since then in the folder and the ones in it, as render-run counts them; 1 for an output that is one file.
    static func count(_ out: String, since: Date) -> Int {
        guard let top = names(out).first else { return 0 }
        guard top.isFolder else { return top.written > since ? 1 : 0 }
        func pictures(_ folder: String, deeper: Bool) -> Int {
            names(folder + "\\*").reduce(0) { n, one in
                if one.isFolder { return deeper && one.name != "." && one.name != ".." ? n + pictures(folder + "\\" + one.name, deeper: false) : n }
                return n + (one.written > since && kinds.contains(one.name.split(separator: ".").last.map { $0.lowercased() } ?? "") ? 1 : 0)
            }
        }
        return pictures(out, deeper: true)
    }
    private static let kinds: Set<String> = ["png", "exr", "jpg", "jpeg", "tif", "tiff"]

    /// What Windows lists by a name or a pattern, dates and sizes with it: no file is opened, so a folder of ten thousand frames costs some milliseconds.
    static func names(_ pattern: String) -> [(name: String, isFolder: Bool, size: UInt64, written: Date)] {
        var data = WIN32_FIND_DATAW(), out: [(name: String, isFolder: Bool, size: UInt64, written: Date)] = []
        guard let handle = withWide(pattern, { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, DWORD(FIND_FIRST_EX_LARGE_FETCH)) }), handle != INVALID_HANDLE_VALUE else { return [] }
        defer { FindClose(handle) }
        repeat {
            let name = withUnsafeBytes(of: data.cFileName) { String(decoding: $0.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self) }
            let ticks = Int64(data.ftLastWriteTime.dwHighDateTime) << 32 | Int64(data.ftLastWriteTime.dwLowDateTime)
            out.append((name, data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0, UInt64(data.nFileSizeHigh) << 32 | UInt64(data.nFileSizeLow), WorkProbe.date(fromFileTime: ticks) ?? .distantPast))
        } while FindNextFileW(handle, &data)  // cut short: a few frames too few for one read of the page
        return out
    }
}
