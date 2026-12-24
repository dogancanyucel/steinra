import Foundation

/// Whose work a job is when nobody stands above it in the process list any more (T210; owner, 2026-12-22, over a render whose row said only
/// "in the background": which agent renders, its name is not written). A render an agent starts to outlive itself (`render-run.sh start`) has
/// launchd for a parent; the folder it was started in still says which project it is, and the one Claude Code session at work there which agent.
public struct AgentNames: Sendable, Equatable {
    /// A Claude Code session that runs now.
    public struct Session: Sendable, Equatable {
        public var folder: String
        /// As its own row in My jobs says it: the name the owner gave the chat, or its folder's.
        public var name: String
        public var pid: Int32?
        public init(folder: String, name: String, pid: Int32? = nil) { self.folder = folder; self.name = name; self.pid = pid }
    }

    private let sessions: [Session]
    /// The folders that are projects (`FirstProject.choices`): a session in the home folder, or where he keeps all his projects, would
    /// give its name to every job under it.
    private let projects: [String]
    private let home: String
    private let personal: [String]
    private let root: String?

    /// - folders: where jobs were asked from, beside the sessions' own: they tell a project from a folder inside it.
    /// - root: the folder he keeps his projects in, none itself: what lies right under it is one, whatever folder in it a job was started in (T221).
    /// - personal: as `FirstProject.choices` has it.
    public init(sessions: [Session] = [], folders: [String] = [], root: String? = nil, home: String = NSHomeDirectory(), personal: [String] = []) {
        let personal = personal + (root.map { [$0] } ?? [])
        projects = FirstProject.choices(sessions.map(\.folder) + folders, home: home, personal: personal)
        self.personal = personal
        self.root = root
        self.sessions = sessions.filter { [projects] s in projects.contains { FirstProject.holds($0, s.folder) } }
        self.home = home
    }

    /// "Gatherfall-games" when one session works there, "youtube-history" when none does now or two do and nobody can say which; nil for a
    /// folder that is no project's: `/`, a temporary one, the home.
    public func name(of folder: String?) -> String? { owner(of: folder)?.name }

    /// The same with the chat itself, for its card (T226); none of two that share a name and a folder.
    public func owner(of folder: String?) -> JobOwner? {
        guard let folder, let project = project(of: folder) else { return nil }
        // The nearest session around the folder; then one in an agent's own copy of the same repository.
        let places: [KeyPath<Session, String>] = [\.folder, \.repository]
        for place in places {
            let around = sessions.filter { FirstProject.holds($0[keyPath: place], folder) }.map { (depth: FolderParts.of($0[keyPath: place]).count, session: $0) }
            guard let depth = around.map(\.depth).max() else { continue }
            let nearest = around.filter { $0.depth == depth }.map(\.session)
            if let only = nearest.first, Set(nearest.map(\.name)).count == 1 { return JobOwner(name: only.name, chat: nearest.count == 1 ? only.pid : nil) }
            break
        }
        return project
    }

    /// The project a folder lies in, whoever works there.
    public func project(of folder: String?) -> JobOwner? {
        guard let folder, let own = FirstProject.choices([folder], home: home, personal: personal).first else { return nil }
        return JobOwner(name: root.flatMap { FolderParts.first(below: $0, in: folder) } ?? FolderParts.name(projects.first { FirstProject.holds($0, folder) } ?? own))
    }

    /// A button's words for each project: its agent's name; where two would read alike, their folders'.
    public func titles(_ folders: [String]) -> [String] {
        let names = folders.map { name(of: $0) ?? FolderParts.name($0) }, apart = FirstProject.titles(folders)
        let told = zip(names, apart).map { name, folder in names.filter { $0.lowercased() == name.lowercased() }.count > 1 ? folder : name }
        // A folder's name may be another chat's: the folder it lies in is said too.
        return zip(told, folders).map { name, folder in told.filter { $0.lowercased() == name.lowercased() }.count > 1 ? FirstProject.longName(folder) : name }
    }
}

/// Whose card a job stands on (T226): the chat's that started it or works in its folder, else its project's.
public struct JobOwner: Sendable, Equatable {
    /// The chat's name, or the project's.
    public var name: String
    /// The chat's Claude Code session; nil for a project where none works, or where two do and nobody can say which.
    public var chat: Int32?
    public init(name: String, chat: Int32? = nil) { self.name = name; self.chat = chat }

    /// The same chat, renamed or not, or one opened again under its name.
    func isSame(as other: JobOwner) -> Bool { name == other.name || chat != nil && chat == other.chat }
}

/// What a process says itself of who started it (T224). Claude Code writes the chat's ids into the environment of every command it runs, and a job
/// carries them for as long as it lives: through its chat's end, a restart of either, and one of Steinra. The folder it was started in is a guess
/// beside that: a chat opened there later was named for another's render.
public enum StartedBy: Sendable, Equatable {
    /// A Claude Code chat: the desktop app's id for it, the same as long as the chat exists, and its session's.
    case chat(Set<String>)
    /// The environment was read and names none: his own, from a terminal or an app.
    case noChat

    /// - environment: "NAME=value" each; nil when there is nothing of one in it: macOS keeps its own programs' (/bin/bash) back.
    public init?(environment: some Sequence<String>) {
        var ids = Set<String>(), isRead = false
        for line in environment {
            if Self.ids.contains(where: line.hasPrefix) { ids.insert(String(line[line.index(after: line.firstIndex(of: "=")!)...])) }
            isRead = isRead || line.hasPrefix("PATH=") || line.hasPrefix("HOME=") || line.hasPrefix("Path=")  // not words: variables' names, the last as Windows writes it
        }
        ids.remove("")
        guard isRead || !ids.isEmpty else { return nil }
        self = ids.isEmpty ? .noChat : .chat(ids)
    }
    static let ids = ["CLAUDE_CODE_HOST_SESSION_ID=", "CLAUDE_CODE_SESSION_ID="]  // not words: variables' names
}

/// Whose the jobs are that have no row of their own: render-run's renders, the heavy job, one that waits at the gate. By their processes and by the
/// rows' own rule (`ActiveWork.find`): by the folder alone, a render one agent ran in another project's folder carried that project's chat (T221).
public struct JobOwners: Sendable, Equatable {
    public struct Found: Sendable, Equatable {
        public var key: JobKey, name: String
        /// A session, a terminal or another app stands above the job, or it says itself which open chat started it; else its folder told.
        public var isAbove: Bool
        /// nil for a job a terminal or another app started.
        public var owner: JobOwner?
        /// The bare program above a job (`ActiveWork.find`), whose name it has until it says itself which chat started it.
        public var script: String?
        public init(key: JobKey, name: String, isAbove: Bool, owner: JobOwner? = nil, script: String? = nil) {
            (self.key, self.name, self.isAbove, self.owner, self.script) = (key, name, isAbove, owner, script)
        }
    }
    private var known: [JobKey: Found] = [:]
    public init() {}
    public subscript(pid: Int32) -> String? { found(pid)?.name }
    public func found(_ pid: Int32) -> Found? { known.first { $0.key.pid == pid }?.value }

    /// One read's. What a folder told stays as it was first told: a chat that closes does not hand its render to the one beside it, and a job
    /// started from a terminal is no chat's once its tab is closed (T224). The same chat is told by the name it has now.
    /// - keepingOthers: jobs this reader did not ask about stay (`OwnerMemory`).
    public mutating func take(_ found: [Found], keepingOthers: Bool = false) {
        let now = Dictionary(found.map { f in
            // An app had started it and has quit since: his, whatever chat the script it left behind names (T250).
            if let before = known[f.key], before.owner == nil, f.owner != nil, let script = f.script, before.name != script { return (f.key, before) }
            guard !f.isAbove, let before = known[f.key] else { return (f.key, f) }
            guard let was = before.owner, let owner = f.owner, owner.isSame(as: was) else { return (f.key, before) }
            return (f.key, f)
        }, uniquingKeysWith: { a, _ in a })
        known = keepingOthers ? known.merging(now) { _, new in new } : now
    }

    public var count: Int { known.count }
    public var keys: [JobKey] { Array(known.keys) }
    /// Of these jobs alone.
    public func only(_ keys: Set<JobKey>) -> JobOwners {
        var out = self
        out.known = known.filter { keys.contains($0.key) }
        return out
    }
}

private extension AgentNames.Session {
    var repository: String { FirstProject.repository(folder) }
}
