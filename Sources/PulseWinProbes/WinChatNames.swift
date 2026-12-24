import Foundation
import PulseCore
import Synchronization
import WinSDK

/// The names the owner gave his Claude Code chats (T222, the Mac's `ChatNames`). Claude Code keeps a file for each session that runs,
/// `%USERPROFILE%\.claude\sessions\<pid>.json`; one field is taken, the chat's name. Shown on this PC only: never logged, never written to a
/// file others read. The `.key` files beside them are not opened. Claude Code documents none of this: with no such file, or one of another
/// shape, a session is named by its folder, as it was before.
public final class WinChatNames: Sendable {
    public static let shared = WinChatNames()
    /// They hold about 800 bytes.
    static let largest = 64 << 10

    private struct Entry { var began: Date, date: Date, size: Int, name: String?, ids: Set<String> = [], state: SessionActivity.State? }
    private let folder: String
    /// When the process with this pid began; nil when it runs no more.
    private let started: @Sendable (Int32) -> Date?
    /// Each file as last read, until its date or size changes: the processes are read every two seconds while a job is eased off.
    private let seen = Mutex<[Int32: Entry]>([:])

    public init(folder: String = WinChatNames.sessions, started: @escaping @Sendable (Int32) -> Date? = WinChatNames.start) {
        self.folder = folder
        self.started = started
    }

    public static var sessions: String {
        let own = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        return (own ?? NSHomeDirectory() + "\\.claude") + "\\sessions"  // not words: a path
    }

    /// The name of the chat this Claude Code process runs; nil when it has none or none can be read.
    public func name(_ pid: Int32) -> String? { entry(pid)?.name }

    /// What the commands of this chat carry of it (`StartedBy.chat`); empty for a process that is none.
    public func ids(_ pid: Int32) -> Set<String> { entry(pid)?.ids ?? [] }

    /// Whether the chat works now, as Claude Code writes it down itself at each change (six chats, 2026-12-23); nil where it says neither.
    public func state(_ pid: Int32) -> SessionActivity.State? { entry(pid)?.state }

    /// Every chat that runs now by its process, with its ids, for the temporary folders named after them (T256); nil when one of them cannot be read, or a Claude Code runs that keeps
    /// no such file: whose a folder is nobody can say then. Its own helpers run under its name below it.
    /// - list: this session's processes.
    public func running(_ list: [WinProcess], arguments: (Int32) -> [String]?) -> [Int32: Set<String>]? {
        let above = Dictionary(list.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a }), claudes = Set(list.filter { WinWork.isClaude($0, arguments: arguments) }.map(\.pid))
        // A file left by a session that was killed stays, and Windows hands its pid out again: only a Claude Code process has one of its own.
        let chats = claudes.reduce(into: [Int32: Set<String>]()) { out, pid in
            let ids = ids(pid)
            if !ids.isEmpty { out[pid] = ids }
        }
        func isBelowOne(_ pid: Int32) -> Bool {
            var at = pid
            for _ in 0..<64 {
                if chats[at] != nil { return true }
                guard let up = above[at], up != at else { return false }
                at = up
            }
            return false
        }
        return claudes.allSatisfy(isBelowOne) ? chats : nil
    }

    private func entry(_ pid: Int32) -> Entry? {
        let path = "\(folder)\\\(pid).json"  // not words: a path
        guard let a = try? FileManager.default.attributesOfItem(atPath: path), a[.type] as? FileAttributeType == .typeRegular,
              let date = a[.modificationDate] as? Date, let size = (a[.size] as? NSNumber)?.intValue, size <= Self.largest,
              let began = started(pid) else { return nil }
        let before = seen.withLock { $0[pid] }.flatMap { $0.began == began ? $0 : nil }
        if let before, before.date == date, before.size == size { return before }
        // Being written at this moment: the name it had.
        guard let data = FileManager.default.contents(atPath: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return before }
        // One left by a session that was killed stays, and Windows hands its pid out again.
        guard Self.isMine(json, date: date, began: began) else { return nil }
        // Any script of the owner's can write it: one line, at most `JobName.limit`.
        let read = Entry(began: began, date: date, size: size, name: (json["name"] as? String).flatMap(JobName.tidy),
                         ids: Set(["hostSessionId", "sessionId"].compactMap { (json[$0] as? String).flatMap { $0.isEmpty ? nil : $0 } }), state: SessionActivity.State(sessionFile: json))
        seen.withLock { if $0.count > 64 { $0 = [:] }; $0[pid] = read }
        return read
    }

    /// Whether the file is this process's, begun at `began`: by the process's start as the session wrote it down (`procStart`, Windows' own count
    /// to the last digit: four chats, 2026-12-23); without that by the moment the session began, never before its process, and later by as long
    /// as a question at the start stood (within a minute of it only, a chat lost its name for its whole life: T223); by the file's date only
    /// where there is neither, since a clock set back makes that one older.
    static func isMine(_ json: [String: Any], date: Date, began: Date) -> Bool {
        if let ticks = (json["procStart"] as? String).flatMap(UInt64.init) { return abs(Self.date(ticks: ticks).timeIntervalSince(began)) < 0.001 }
        let wrote = (json["startedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) } ?? date
        return wrote >= began.addingTimeInterval(-1)
    }

    /// A FILETIME: 100 ns since 1601.
    static func date(ticks: UInt64) -> Date { Date(timeIntervalSince1970: Double(ticks) / 1e7 - 11_644_473_600) }

    /// The process's start by Windows' own clock.
    public static func start(_ pid: Int32) -> Date? {
        guard let handle = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(bitPattern: pid)) else { return nil }
        defer { CloseHandle(handle) }
        var began = FILETIME(), ended = FILETIME(), kernel = FILETIME(), user = FILETIME()
        guard GetProcessTimes(handle, &began, &ended, &kernel, &user) else { return nil }
        return date(ticks: UInt64(began.dwHighDateTime) << 32 | UInt64(began.dwLowDateTime))
    }
}
