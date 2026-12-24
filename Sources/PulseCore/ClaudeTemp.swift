import Foundation

/// T256 (owner, 2026-12-23): the temporary folder Claude Code works in on this Mac, `/private/tmp/claude-<user number>`. Each chat has a folder of its own there,
/// `s/<12 digits>`, and leaves it behind when it closes: 43 GB of closed chats stood there two days after a restart, most of it whole copies of a game made for its tests.
/// macOS clears the place at a restart, and at midnight what nobody used for three days. Claude Code documents none of this. This file says what is whose; it touches nothing.
public enum ClaudeTemp {
    public static func base(user: UInt32) -> String { "/private/tmp/claude-\(user)" }

    /// The folder of the chat with this session id: the first eight bytes of the id's SHA-256 as one number, its last twelve digits. Read off this Mac on 2026-12-23: right for all 83
    /// chats whose own record names its folder, and for the seven that ran.
    public static func folder(session id: String, base: String) -> String {
        let number = Sha256.digest(Array(id.utf8)).prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        let digits = String(number % 1_000_000_000_000)
        return base + "/s/" + String(repeating: "0", count: 12 - digits.count) + digits
    }

    /// Whether a path is a chat's folder itself: nothing above it, nothing in it.
    public static func isChatFolder(_ path: String, base: String) -> Bool {
        guard path.hasPrefix(base + "/s/") else { return false }
        let name = path.dropFirst(base.count + 3).utf8
        return name.count == 12 && name.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
    }

    /// Whether a path lies right in the place and is no chat's folder: what the chats' commands left there, and nothing says which chat did (a copy called "their", Python's `tmpab12cd`).
    /// Claude Code's own things are none of them: the chats' folders, a project's task lists ("-Users-…"), its settings and what it stages.
    public static func isLoose(_ path: String, base: String) -> Bool {
        guard path.hasPrefix(base + "/") else { return false }
        let name = path.dropFirst(base.count + 1)
        return !name.isEmpty && !name.contains("/") && !["-", ".", "claude", "cc-"].contains(where: name.hasPrefix)
            && !["s", "bash-edit-diff", "plugin-tool-staging"].contains(name)  // not words: folders' names
    }

    /// What somebody used within this time is not offered where an open chat may be at it: a loose thing, for which no chat can be named, and what earlier conversations of a project
    /// left while a chat of it runs. Since the chat's process began is not enough: some clearings start a new one, and Cairn's folder of four minutes before was offered (2026-12-24).
    public static let rest: TimeInterval = 86_400

    /// A chat that runs now. A chat is more than one conversation: each time it is cleared it goes on under a new session id, in a new folder, and still works with what lies in the one before
    /// (T256: Gnomando's chat, reset at 23:42, had its tests running in the folder of 21:58, and the page called that one closed).
    public struct Chat: Sendable, Equatable {
        public var name: String, project: String, started: Date
        /// The folder of the conversation it is in.
        public var folders: Set<String>
        public init(name: String, project: String, started: Date, folders: Set<String>) { self.name = name; self.project = project; self.started = started; self.folders = folders }
    }

    /// What is going on in the place now.
    public struct Now: Sendable, Equatable {
        public var base: String
        public var chats: [Chat]
        /// The folders and loose things a program works in, runs from or has a file open in, each with that program's name. A chat's background job outlives it.
        public var held: [String: String]
        public var asked: Date
        public init(base: String, chats: [Chat], held: [String: String], asked: Date = Date()) { self.base = base; self.chats = chats; self.held = held; self.asked = asked }

        /// - used: every file and working folder of the owner's programs that lies in the place, with the program's name.
        public init(base: String, chats: [Chat], used: [(program: String, path: String)]) {
            self.init(base: base, chats: chats, held: [:])
            for (program, path) in used {
                guard let entry = ClaudeTemp.entry(of: path, base: base), held[entry] == nil else { continue }
                held[entry] = program
            }
        }

        /// Whether a chat that runs may work with this folder: it is that of its conversation, or one of the same project used since the chat began or within a day. One whose last use or
        /// project nobody can tell may be any chat's.
        public func isAtWork(_ folder: String, project: String?, lastUsed: Date?) -> Bool {
            chats.contains { chat in chat.folders.contains(folder) || (project == nil || project == chat.project) && (lastUsed.map { $0 >= min(chat.started, asked.addingTimeInterval(-ClaudeTemp.rest)) } ?? true) }
        }

        /// The names of the chats that run in a project.
        public func names(in project: String?) -> [String] { Set(chats.filter { $0.project == project }.map(\.name)).sorted() }
    }

    /// The chat's folder or the loose thing a path is, or lies in; nil for anything else.
    static func entry(of path: String, base: String) -> String? {
        guard path.hasPrefix(base + "/") else { return nil }
        let parts = path.dropFirst(base.count + 1).split(separator: "/", omittingEmptySubsequences: false)
        let whole = base + "/" + parts.prefix(parts.first == "s" ? 2 : 1).joined(separator: "/")
        return isChatFolder(whole, base: base) || isLoose(whole, base: base) ? whole : nil
    }

    /// A chat's folder as it was found.
    public struct Found: Sendable, Equatable {
        public var path: String
        /// The project its chat worked in; nil when no record names one.
        public var project: String?
        public var lastUsed: Date?
        public init(_ path: String, project: String?, lastUsed: Date?) { self.path = path; self.project = project; self.lastUsed = lastUsed }
    }

    /// One row of Clean up disk.
    public struct Row: Sendable, Equatable {
        public var project: String?
        public var folders: [String]
        /// The program that still uses it.
        public var holder: String?
        public init(project: String?, folders: [String], holder: String? = nil) { self.project = project; self.folders = folders; self.holder = holder }
    }

    /// The folders no running chat works with, those of one project together; one that a program still uses stands alone, so that the others can go.
    public static func rows(_ found: [Found], now: Now) -> [Row] {
        let left = found.filter { !now.isAtWork($0.path, project: $0.project, lastUsed: $0.lastUsed) }
        let free = Dictionary(grouping: left.filter { now.held[$0.path] == nil }, by: \.project).map { Row(project: $0, folders: $1.map(\.path).sorted()) }
        return free.sorted { ($0.project ?? "~", $0.folders[0]) < ($1.project ?? "~", $1.folders[0]) }
            + left.filter { now.held[$0.path] != nil }.sorted { $0.path < $1.path }.map { Row(project: $0.project, folders: [$0.path], holder: now.held[$0.path]) }
    }
}
