import Foundation

/// T209 (owner, 2026-12-22: yes, add it): the project he put first in My jobs. While it has work, its jobs go ahead of the gate's line and
/// the others run slowed. By his press only: an agent that could mark its own project would.
public struct FirstProject: Codable, Sendable, Equatable {
    /// The project's own folder.
    public var folder: String
    public var until: Date
    /// An evening's work; one he forgot must not slow the others for a night.
    public static let lasts: TimeInterval = 4 * 3600

    public init(folder: String, now: Date) { self.folder = folder; until = now.addingTimeInterval(Self.lasts) }

    public var since: Date { until.addingTimeInterval(-Self.lasts) }
    public var name: String { FolderParts.name(folder) }

    /// Over at its end, and when the clock was set back: its end would lie further ahead than it ever lasts (a minute's step is the clock's own).
    public func isOn(at now: Date) -> Bool { until > now && until.timeIntervalSince(now) <= Self.lasts + 60 }

    /// Whether work done in `path` is the project's: its folder, or anything under it.
    public func holds(_ path: String?) -> Bool { path.map { Self.holds(folder, $0) } ?? false }

    static func holds(_ folder: String, _ path: String) -> Bool {
        let own = FolderParts.of(folder)
        return !own.isEmpty && FolderParts.of(path).starts(with: own)
    }
}

/// The folder of the chat each job was asked by, as it was first told: what a job asked from a temporary folder goes by (`FirstProject.place`). Asked of the
/// processes anew each time it was gone with the chat, or with a `steinra run` that was killed: the project he put first lost its waiting job's place in
/// the line, and its own render ran slowed under a row that still named the chat (T223, G3-1).
public struct ChatFolders: Sendable, Equatable {
    private var known: [JobKey: String] = [:]
    public init() {}
    public subscript(job: JobKey) -> String? { known[job] }
    public mutating func note(_ job: JobKey, _ folder: String) { known[job] = known[job] ?? folder }

    /// One read's.
    /// - found: the folder of the chat above each job, and above each `steinra run`, as they stand now.
    /// - askers: each gate job that runs -> the pid of its `steinra run`, whose chat's it is: that chat, or the client itself, may be gone by the job's first read.
    /// - alive: an entry ends with its process.
    public mutating func take(_ found: [JobKey: String], askers: [JobKey: Int32], alive: Set<JobKey>) {
        for (job, client) in askers { if let folder = known.first(where: { $0.key.pid == client })?.value { note(job, folder) } }
        for (job, folder) in found { note(job, folder) }
        known = known.filter { alive.contains($0.key) }
    }
}

/// A folder's names from the top down. Told by the path's form, not by the system the code runs on, so either system's tests hold both.
/// Windows writes one folder in several ways - either slash, any case, one at the end - and a job's folder and its session's come differently.
public enum FolderParts {
    static func isWindows(_ path: String) -> Bool {
        let start = Array(path.unicodeScalars.prefix(2))
        return path.hasPrefix("\\\\") || start.count == 2 && start[1] == ":" && start[0].isASCII && start[0].properties.isAlphabetic
    }

    private static func split(_ path: String) -> [String] {
        let windows = isWindows(path)
        return path.split { $0 == "/" || windows && $0 == "\\" }.map(String.init)
    }

    /// As two folders are compared.
    public static func of(_ path: String) -> [String] { split(isWindows(path) ? path.lowercased() : path) }

    /// The name right under `top` on the way to `path`, as it is written; nil when `path` is not under it.
    static func first(below top: String, in path: String) -> String? {
        let above = of(top)
        guard !above.isEmpty, of(path).starts(with: above), of(path).count > above.count else { return nil }
        return split(path)[above.count]
    }

    /// The folder's own name, as it is written; a path with none stands as it is.
    public static func name(_ path: String) -> String { split(path).last ?? path }
}

extension Gate {
    /// The first project's requests, as one look knows them.
    public struct First: Sendable, Equatable {
        public var ids: Set<String>
        /// When he put it first: a job that had waited two hours by then begins to hold the others now.
        public var since: Date
        /// Its wait for heat is over: the others were slowed and the machine is as hot (`heatWait`).
        public var ignoresHeat: Bool
        /// The waiting jobs with a place in his run order, in that order (T290): they go before the project's too, his newer word on single jobs.
        public var placed: [String]
        /// Those of them that wait for the end of one before them, by its name.
        public var behind: [String: String]
        public init(ids: Set<String> = [], since: Date = .distantPast, ignoresHeat: Bool = false, placed: [String] = [], behind: [String: String] = [:]) {
            self.ids = ids; self.since = since; self.ignoresHeat = ignoresHeat; self.placed = placed; self.behind = behind
        }
        func goesFirst(_ id: String) -> Bool { ids.contains(id) || placed.contains(id) }
        /// How long its job waits for heat once the others run slowed.
        public static let heatWait: TimeInterval = 30
    }
}

extension FirstProject {
    /// The projects he can choose from: the folders his sessions work in, and those jobs were asked from, the outermost of nested ones. By their
    /// paths alone: looking for a repository on the disk could make macOS ask him about his Desktop.
    /// - personal: his Desktop, Documents and Downloads where Windows says they are: moved to another drive or into OneDrive, or named in his language.
    public static func choices(_ folders: [String], home: String = NSHomeDirectory(), personal own: [String] = []) -> [String] {
        let windows = FolderParts.isWindows(home), homePath = home, home = FolderParts.of(home)
        func under(_ top: [String], _ rest: [String]) -> [String] { top + (windows ? rest.map { $0.lowercased() } : rest) }
        // One folder written in two ways is one project.
        var written: [[String]: String] = [:]
        for folder in folders.map(repository).sorted() where written[FolderParts.of(folder)] == nil { written[FolderParts.of(folder)] = folder }
        // The home folder and what holds it are everybody's; a temporary folder is nobody's.
        func isDrive(_ name: String) -> Bool { windows && name.hasSuffix(":") }
        let real = written.filter { f, path in
            !f.isEmpty && !home.starts(with: f) && !(f.count == 1 && isDrive(f[0])) && !isNobodys(path, home: homePath)
        }.map(\.key)
        // Nor is the folder he keeps his projects in, at most two below his home (`~/Desktop/Projects`), its OneDrive or another drive: one
        // session there hid all of them.
        // "OneDrive", and "OneDrive - Company" for work.
        let clouds = windows ? Set(real.filter { $0.count > home.count && $0.starts(with: home) && $0[home.count].hasPrefix("onedrive") }.map { Array($0.prefix(home.count + 1)) }) : []
        let tops = [home] + clouds
        let personal = clouds + own.map(FolderParts.of) + tops.flatMap { top in ["Desktop", "Documents", "Downloads"].map { under(top, [$0]) } }
        let projects = real.filter { f in
            guard let top = tops.last(where: { f.starts(with: $0) }) ?? (isDrive(f[0]) ? [f[0]] : nil), f.count - top.count <= 2 else { return true }
            return !personal.contains(f) && Set(real.filter { $0.count > f.count && $0.starts(with: f) }.map { $0[f.count] }).count < 2
        }
        let outer = projects.filter { f in !projects.contains { $0 != f && f.starts(with: $0) } }.compactMap { written[$0] }
        return outer.sorted { (FolderParts.name($0).lowercased(), $0) < (FolderParts.name($1).lowercased(), $1) }
    }

    /// Where a job's work counts: the folder it was asked from at the gate, its session's, or its own. A temporary folder is nobody's: an agent that
    /// asked from there asked for its session's project (T218). And a chat opened in the home folder, or around the project he put first, says
    /// nothing: that project's own render ran slowed behind it (T221).
    public func place(asked: String?, session: String?, own: () -> String?, home: String = NSHomeDirectory(), personal: [String] = []) -> String? {
        if let asked, !Self.isNobodys(asked, home: home) { return asked }
        let around = session.map { Self.holds($0, folder) && !holds($0) } ?? false
        if let session, !around, !Self.choices([session], home: home, personal: personal).isEmpty { return session }
        return own() ?? session ?? asked
    }

    /// A temporary folder, or Windows' own: work done there belongs to whoever asked for it.
    public static func isNobodys(_ folder: String, home: String = NSHomeDirectory()) -> Bool {
        let f = FolderParts.of(folder)
        if FolderParts.isWindows(folder) {
            return f.count > 1 && f[1] == "windows" || f.starts(with: FolderParts.of(home) + ["appdata", "local", "temp"])
        }
        return [["tmp"], ["private", "tmp"], ["private", "var"]].contains { f.starts(with: $0) }
    }

    /// A button's words for each folder: its name, and the folder it lies in before it where two have the same name.
    public static func titles(_ folders: [String]) -> [String] {
        let names = folders.map { FolderParts.name($0) }
        return zip(folders, names).map { folder, name in
            names.filter { $0.lowercased() == name.lowercased() }.count > 1 ? longName(folder) : name
        }
    }

    /// The folder's name after the one it lies in: "x/web".
    static func longName(_ folder: String) -> String {
        let windows = FolderParts.isWindows(folder)
        return folder.split { $0 == "/" || windows && $0 == "\\" }.suffix(2).joined(separator: windows ? "\\" : "/")
    }

    /// The folder without a slash at its end, as Windows gives a process's; an agent's own copy of a repository is that repository's work.
    static func repository(_ folder: String) -> String {
        let windows = FolderParts.isWindows(folder), slash = windows ? "\\" : "/"
        var f = windows ? folder.replacingOccurrences(of: "/", with: slash) : folder
        if let copies = f.range(of: slash + ".claude" + slash + "worktrees" + slash, options: windows ? .caseInsensitive : []) {
            f = String(f[..<copies.lowerBound])
        }
        while f.count > 1, f.hasSuffix(slash) { f.removeLast() }
        return f
    }
}
