import Foundation
import PulseCore
import WinSDK

/// T256 on Windows: what closed Claude Code chats left in Claude's temporary folder (`ClaudeTemp`, the rules it shares with the Mac), the side that touches the disk. Measured on
/// the laptop, 2026-12-24: the place is `%TEMP%\claude`, a chat's folder there is named as on the Mac (right for 249 of the 252 chats whose record names theirs), and 548 of them held
/// 7.07 of its 7.08 GB: what lies beside them weighs nothing, so it has no row here. Windows never clears the place, neither at a restart nor after days. A chat's record is never
/// opened: its name says which chat it is, the folder it lies in which project.
extension DiskFolders {
    /// The place as the shared rules write it: with "/".
    static func claudeBase(_ places: Places) -> String { (places.local + "\\Temp\\claude").replacingOccurrences(of: "\\", with: "/") }

    /// A path in the place, so written, its way there in the place's own case; nil for one that lies elsewhere. Windows compares without case, and a program's folder is written as
    /// somebody typed it.
    static func inClaudesPlace(_ path: String, base: String) -> String? {
        let p = path.replacingOccurrences(of: "\\", with: "/")
        guard p.count > base.count + 1, p.prefix(base.count + 1).lowercased() == base.lowercased() + "/" else { return nil }
        return base + p.dropFirst(base.count)
    }

    static func native(_ path: String) -> String { path.replacingOccurrences(of: "/", with: "\\") }

    /// What goes on in the place now; nil when a chat or the programs cannot be told.
    public static func claudeNow(_ places: Places) -> ClaudeTemp.Now? {
        claudeNow(places, list: WorkProbe.read(), chats: .shared, folder: WorkProbe.folder, arguments: WorkProbe.arguments)
    }

    /// - list: this session's processes. - folder: the one a process works in.
    static func claudeNow(_ places: Places, list: [WinProcess]?, chats names: WinChatNames, folder: (Int32) -> String?, arguments: (Int32) -> [String]?) -> ClaudeTemp.Now? {
        guard let list, let running = names.running(list, arguments: arguments) else { return nil }
        let base = claudeBase(places), started = Dictionary(list.map { ($0.pid, $0.started) }, uniquingKeysWith: { a, _ in a })
        var chats: [ClaudeTemp.Chat] = []
        for (pid, ids) in running {
            guard let at = folder(pid), let began = started[pid] ?? nil else { return nil }
            let project = projectName(at: at, places)
            chats.append(.init(name: names.name(pid) ?? project, project: project, started: began, folders: Set(ids.map { ClaudeTemp.folder(session: $0, base: base) })))
        }
        let used = list.flatMap { p in
            [p.path, folder(p.pid) ?? ""].compactMap { inClaudesPlace($0, base: base) }.map { (program: WinWork.displayName(p.path), path: $0) }
        }
        return ClaudeTemp.Now(base: base, chats: chats, used: used)
    }

    /// One row per project for the folders its chats left, and one for each of them a program still uses. What a running chat works with is in none, and a row of a project in which one
    /// runs names it.
    /// - state: nil when nobody can say which chats run: then no row is called closed.
    static func claudeChats(_ places: Places, state: ClaudeTemp.Now?, now: Date, minimum: UInt64 = DiskRules.libraryCacheMinimumBytes) -> WinDiskGroup {
        let base = claudeBase(places), place = native(base + "/s")
        guard let all = children(of: place) else {
            return WinDiskGroup(category: .claudeChats, items: [], note: exists(place) ? .folderUnread : .nothingCached)
        }
        // More than half of them are empty, and stay out of the count of who uses what.
        let folders = all.filter { $0.isFolder && !$0.isLink }.map { base + "/s/" + $0.name }.filter { ClaudeTemp.isChatFolder($0, base: base) && !isBare(native($0)) }
        var known = state ?? ClaudeTemp.Now(base: base, chats: [], held: [:])
        let found = chatsFound(folders, places), used = Dictionary(found.map { ($0.path, $0.lastUsed) }, uniquingKeysWith: { a, _ in a })
        // A file that a program has open says so itself: Windows lists no program's files.
        for f in found where known.held[f.path] == nil && !known.isAtWork(f.path, project: f.project, lastUsed: f.lastUsed) {
            if let program = openIn(native(f.path))?.openIn.first { known.held[f.path] = program }
        }
        let items = ClaudeTemp.rows(found, now: known).compactMap { row -> WinDiskItem? in
            let paths = row.folders.map(native), size = chatsSize(paths)
            guard size.unread || size.bytes >= minimum else { return nil }
            let last = row.folders.compactMap { used[$0] ?? nil }.max(), open = known.names(in: row.project)
            let use = DiskUse(state == nil ? nil : row.holder.map(DiskUseFact.running) ?? last.map { open.isEmpty ? .chatsClosed($0) : .chatsOpen(open, $0) }, now: now)
            return WinDiskItem(category: .claudeChats, label: .plain(row.project ?? shown(place, places)), paths: paths, bytes: size.unread ? nil : size.bytes,
                               ticked: WinDiskRules.ticked(.claudeChats, use: use), use: use)
        }
        return WinDiskGroup(category: .claudeChats, items: WinDiskRules.ordered(items), note: items.isEmpty ? .nothingCached : nil)
    }

    /// What goes with these folders: a file with a second name elsewhere, as uv makes them in a chat's own environment, gives nothing back.
    static func chatsSize(_ paths: [String]) -> Walk {
        let shared = SharedFiles()
        var all = paths.map { measure($0, isFolder: true, shared: shared) }.reduce(into: Walk()) { sum, w in
            sum.bytes += w.bytes
            sum.unread = sum.unread || w.unread
        }
        all.bytes += shared.freed
        return all
    }

    /// Nothing but folders in it.
    static func isBare(_ folder: String) -> Bool {
        guard let kids = children(of: folder) else { return false }
        return kids.allSatisfy { $0.isFolder && !$0.isLink && isBare($0.path) }
    }

    /// Moves what a row names to the Recycle Bin, each folder asked again right before: a chat opened again works in its folder, and a job a closed one left behind writes there.
    static func removeChats(_ item: WinDiskItem, _ places: Places, state: () -> ClaudeTemp.Now?, move: (String) -> Refusal? = recycle) -> (problems: [DiskProblem], went: Int) {
        guard let place = state() else { return ([.refused(.processesUnread)], 0) }
        var problems: [DiskProblem] = [], went = 0
        let seen = Dictionary(chatsFound(item.paths.compactMap { inClaudesPlace($0, base: place.base) }, places).map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        for path in item.paths where !isGone(path) {
            guard let p = inClaudesPlace(path, base: place.base), ClaudeTemp.isChatFolder(p, base: place.base), WinDiskRules.isPlainPath(path), isFolderPath(path), isItself(path) else {
                problems.append(.outsideTheSafeFolders(path)); continue
            }
            // A chat works with it by now, or one of its project was opened since the row said that none runs.
            let project = seen[p]?.project
            var isTaken = place.isAtWork(p, project: project, lastUsed: seen[p]?.lastUsed)
            if case .chatsClosed? = item.use.fact, !place.names(in: project).isEmpty { isTaken = true }
            if isTaken { problems.append(.touchedSinceTheScan(path)); continue }
            if let program = place.held[p], item.use.fact?.saysItRuns != true { problems.append(.refused(.appRunning(program))); continue }
            if let refusal = stays(path) ?? move(path) { problems.append(.refused(refusal)) } else { went += 1 }
        }
        return (problems, went)
    }

    /// The project of each chat's folder, and when it was last used: its own newest change or its record's. Claude Code keeps a record per conversation,
    /// `projects\<project>\<session id>.jsonl`; only the names and dates are read, never what was said.
    static func chatsFound(_ folders: [String], _ places: Places) -> [ClaudeTemp.Found] {
        let wanted = Set(folders), base = claudeBase(places)
        var records: [String: (project: String, written: Date?)] = [:]
        for project in children(of: places.home + "\\.claude\\projects") ?? [] where project.isFolder {
            let mine = (children(of: project.path) ?? []).filter { !$0.isFolder && $0.name.lowercased().hasSuffix(".jsonl") }
                .map { (record: $0.path, folder: ClaudeTemp.folder(session: String($0.name.dropLast(6)), base: base)) }.filter { wanted.contains($0.folder) }
            guard !mine.isEmpty else { continue }
            let name = projectName(project.name, places)
            for m in mine { records[m.folder] = (name, measure(m.record, isFolder: false).newest) }
        }
        return folders.map { f in
            let seen = measure(native(f), isFolder: true)
            return ClaudeTemp.Found(f, project: records[f]?.project, lastUsed: seen.unread ? nil : [seen.newest, records[f]?.written].compactMap { $0 }.max())
        }
    }

    /// A project's name by the one Claude Code gave its folder, every sign but a letter or a digit a "-" (`SessionActivity.transcriptFolderName`): the folder itself is looked for on the
    /// disk, level by level. Of one that is gone Claude's own name is shown, without the way to his user folder.
    static func projectName(_ name: String, _ places: Places) -> String {
        let top = SessionActivity.transcriptFolderName(places.home)
        if name.lowercased().hasPrefix(top.lowercased() + "-") {
            return folder(named: name.dropFirst(top.count), in: places.home).map { projectName(at: $0, places) } ?? String(name.dropFirst(top.count + 1))
        }
        // "D--Work-film": the drive, then its ":" and the "\" as one "-" each.
        guard let drive = name.first, drive.isASCII, drive.isLetter, name.dropFirst().hasPrefix("--"),
              let at = folder(named: name.dropFirst(2), in: String(drive) + ":") else { return name }
        return projectName(at: at, places)
    }

    /// The project a folder is of, or lies in: an agent's own copy of a repository is that repository's.
    static func projectName(at folder: String, _ places: Places) -> String {
        AgentNames(home: places.home, personal: places.personal).project(of: folder)?.name ?? FolderParts.name(folder)
    }

    /// - name: Claude Code's way of writing what follows `dir`, with the "-" its backslash became.
    private static func folder(named name: Substring, in dir: String) -> String? {
        let rest = name.dropFirst().lowercased()
        let kids = (children(of: dir) ?? []).filter(\.isFolder).map { (path: $0.path, name: SessionActivity.transcriptFolderName($0.name).lowercased()) }
            .filter { rest.hasPrefix($0.name) }.sorted { $0.name.count > $1.name.count }
        for kid in kids {
            let after = name.dropFirst(1 + kid.name.count)
            if after.isEmpty { return kid.path }
            if after.first == "-", let found = folder(named: after, in: kid.path) { return found }
        }
        return nil
    }
}
