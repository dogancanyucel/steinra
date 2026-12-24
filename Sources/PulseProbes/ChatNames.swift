import Foundation
import PulseCore
import Synchronization

/// The names the owner gave his Claude Code chats (T210). Claude Code keeps a file for each session that runs, `~/.claude/sessions/<pid>.json`;
/// the chat's name, its ids (`StartedBy`) and whether it works (`SessionActivity`) are taken. It is shown on this Mac only: on My jobs, in the preview, on a command's line in the widget and in
/// "Get Mac status"; never logged, nor written into the gate's files. The `.key` files beside them are not opened. Claude Code documents none of this: with no such file, or one of another shape, a session is
/// named by its folder, as it was before.
public final class ChatNames: Sendable {
    public static let shared = ChatNames()
    /// They hold about 700 bytes.
    static let largest = 64 << 10

    private struct Entry { var date: Date, size: Int, name: String?, ids: Set<String>, state: SessionActivity.State? }
    private let folder: String
    /// Each file as last read, until its date or size changes: My jobs asks every five seconds.
    private let seen = Mutex<[Int32: Entry]>([:])

    public init(folder: String = TranscriptProbe.claudeFolder.appendingPathComponent("sessions").path) { self.folder = folder }

    /// The name of the chat this Claude Code process runs; nil when it has none or none can be read.
    public func name(_ pid: Int32) -> String? { entry(pid)?.name }

    /// What the commands of this chat carry of it (`StartedBy.chat`); empty for a process that is none.
    public func ids(_ pid: Int32) -> Set<String> { entry(pid)?.ids ?? [] }

    /// Whether the chat works now, as Claude Code writes it down at each change; nil where it says neither.
    public func state(_ pid: Int32) -> SessionActivity.State? { entry(pid)?.state }

    /// Every chat that runs now by its process, with its ids, for the temporary folders named after them (T256); nil when one of them cannot be read, or a Claude Code runs that keeps no such file:
    /// whose a folder is nobody can say then. Its own helpers run under its name below it.
    public func running(_ rows: [ProcessRow], arguments: (Int32) -> [String]? = ProcessProbe.arguments) -> [Int32: Set<String>]? {
        var chats: [Int32: Set<String>] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".json") {
            guard let pid = Int32(name.dropLast(5)), let a = try? FileManager.default.attributesOfItem(atPath: folder + "/" + name),
                  let date = a[.modificationDate] as? Date, JobsProbe.wrote(pid, by: date) else { continue }
            let ids = ids(pid)
            guard !ids.isEmpty else { return nil }
            chats[pid] = ids
        }
        let above = Dictionary(rows.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })
        func isBelowOne(_ pid: Int32) -> Bool {
            var at = pid
            for _ in 0..<64 {
                if chats[at] != nil { return true }
                guard let up = above[at], up > 1, up != at else { return false }
                at = up
            }
            return false
        }
        return rows.contains { ActiveWork.isClaude($0, arguments: arguments) && !isBelowOne($0.pid) } ? nil : chats
    }

    /// The folder of the session above a process, for a job asked from a folder that is nobody's; nil when none stands above it.
    public func sessionFolder(above pid: Int32) -> String? {
        var cur = pid
        for _ in 0..<64 {
            guard let up = ProcessProbe.parent(cur), up > 1 else { return nil }
            // A chat without a name is one too (T224).
            if entry(up) != nil { return ProcessProbe.cwd(up) }
            cur = up
        }
        return nil
    }

    /// The folder the gate counts a job in: where it was asked from, or of one asked from a temporary folder its chat's (T221), as it was first told: asked anew at each look it
    /// was nobody's once that chat had closed, and the project he put first lost its waiting job's place in the line (the laptop's 9562735b, T237).
    public func place(of request: GateRequest) -> String {
        guard FirstProject.isNobodys(request.folder) else { return request.folder }
        if let told = folders.withLock({ f in f[request.client] ?? request.child.flatMap { f[$0] } }) { return told }
        guard let folder = sessionFolder(above: request.client.pid) else { return request.folder }
        folders.withLock { $0.note(request.client, folder) }
        return folder
    }
    /// The folder of the chat a job was asked by, as it was first told; nil when none is known.
    public func folder(of job: JobKey) -> String? { folders.withLock { $0[job] } }
    /// One read of the process list (`ChatFolders.take`).
    public func follow(_ found: [JobKey: String], askers: [JobKey: Int32], alive: Set<JobKey>) { folders.withLock { $0.take(found, askers: askers, alive: alive) } }
    private let folders = Mutex(ChatFolders())

    private func entry(_ pid: Int32) -> Entry? {
        let path = "\(folder)/\(pid).json"
        guard let a = try? FileManager.default.attributesOfItem(atPath: path), a[.type] as? FileAttributeType == .typeRegular,
              let date = a[.modificationDate] as? Date, let size = (a[.size] as? NSNumber)?.intValue, size <= Self.largest,
              // One left by a session that was killed stays, and macOS hands its pid out again.
              JobsProbe.wrote(pid, by: date) else { return nil }
        if let known = seen.withLock({ $0[pid] }), known.date == date, known.size == size { return known }
        // Claude Code writes it in place: caught half written, its chat is still the one it was.
        let before = seen.withLock { $0[pid] }.flatMap { JobsProbe.wrote(pid, by: $0.date) ? $0 : nil }
        guard let data = FileManager.default.contents(atPath: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return before }
        // Any script of the owner's can write it: one line, at most `JobName.limit`.
        let read = Entry(date: date, size: size, name: (json["name"] as? String).flatMap(JobName.tidy),
                         ids: Set(["hostSessionId", "sessionId"].compactMap { (json[$0] as? String).flatMap { $0.isEmpty ? nil : $0 } }), state: .init(sessionFile: json))
        seen.withLock { if $0.count > 64 { $0 = [:] }; $0[pid] = read }
        return read
    }
}

/// Whose each job without a row of its own is, remembered once for My jobs and the menu bar preview. With a memory each, the preview named the chat
/// that had started a render and My jobs, opened later, the one at work in its folder by then (T224).
public final class OwnerMemory: Sendable {
    public static let shared = OwnerMemory()
    private let all = Mutex(JobOwners())
    public init() {}

    /// One reader's read; back comes what is known of the jobs it found.
    public func take(_ found: [JobOwners.Found]) -> JobOwners {
        all.withLock { all in
            all.take(found, keepingOthers: true)
            if all.count > 64 { all = all.only(Set(all.keys.filter(ProcessProbe.alive))) }
            return all.only(Set(found.map(\.key)))
        }
    }
}
