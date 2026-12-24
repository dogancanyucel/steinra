import Foundation
import PulseCore

/// T256: what closed Claude Code chats left in Claude's temporary folder (`ClaudeTemp`), the side that touches the disk. A chat's record is never opened: its name says which chat it
/// is, the folder it lies in which project.
extension DiskProbe {
    /// The place and Claude Code's own folder for this home; a made-up home (a test's) has both inside it.
    static func claudePlaces(home: String) -> (base: String, claude: String) {
        let base = ClaudeTemp.base(user: getuid())
        return home == NSHomeDirectory() ? (base, TranscriptProbe.claudeFolder.path) : (home + base, home + "/.claude")
    }

    /// What goes on in the place now; nil when a chat or a program there cannot be told.
    static func claudeNow(home: String) -> ClaudeTemp.Now? {
        let (base, claude) = claudePlaces(home: home)
        let names = ChatNames(folder: claude + "/sessions")
        guard let rows = ProcessProbe().read(), let running = names.running(rows), let used = ProcessProbe.used(below: base) else { return nil }
        var chats: [ClaudeTemp.Chat] = []
        for (pid, ids) in running {
            guard let folder = ProcessProbe.cwd(pid), let started = ProcessProbe.started(pid) else { return nil }
            let project = projectName(at: folder, home: home)
            chats.append(.init(name: names.name(pid) ?? project, project: project, started: started, folders: Set(ids.map { ClaudeTemp.folder(session: $0, base: base) })))
        }
        return ClaudeTemp.Now(base: base, chats: chats, used: used)
    }

    /// One row per project for the folders its chats left, one for each of them a program still uses, and one for what lies beside them and nobody changed for a day. What a running
    /// chat works with is in none, and a row of a project in which one runs names it.
    /// - state: nil when nobody can say which chats run: then no row is called closed, and nothing beside them is offered.
    static func claudeChats(home: String, now: Date, state: ClaudeTemp.Now?, minimum: UInt64 = DiskRules.libraryCacheMinimumBytes) -> DiskGroup {
        let (base, claude) = claudePlaces(home: home)
        guard let all = children(base + "/s"), let beside = children(base) else { return DiskGroup(category: .claudeChats, items: [], note: .folderUnread) }
        let folders = all.filter { ClaudeTemp.isChatFolder($0, base: base) && isOwn($0) }
        let known = state ?? ClaudeTemp.Now(base: base, chats: [], held: [:]), found = found(folders, claude: claude, base: base, home: home)
        let used = Dictionary(found.map { ($0.path, $0.lastUsed) }, uniquingKeysWith: { a, _ in a })
        var items = ClaudeTemp.rows(found, now: known).compactMap { row -> DiskItem? in
            let bytes = ownBytes(of: row.folders)
            guard bytes >= minimum else { return nil }
            let last = row.folders.compactMap { used[$0] ?? nil }.max(), open = known.names(in: row.project)
            let use = DiskUse(state == nil ? nil : row.holder.map(DiskUseFact.running) ?? last.map { open.isEmpty ? .chatsClosed($0) : .chatsOpen(open, $0) }, now: now)
            return DiskItem(category: .claudeChats, target: row.holder == nil ? base + "/s/" + (row.project ?? "") : row.folders[0], label: .plain(row.project ?? base + "/s"),
                            paths: row.folders, bytes: bytes, ticked: DiskUseRules.ticked(.claudeChats, use), use: use)
        }
        let loose = state == nil ? [] : beside.filter { ClaudeTemp.isLoose($0, base: base) && known.held[$0] == nil }.compactMap { p in rested(p, now: now).map { (path: p, last: $0) } }
        let bytes = ownBytes(of: loose.map(\.path))
        if let last = loose.map(\.last).max(), bytes >= minimum {
            let use = DiskUse(.used(last), now: now)
            items.append(DiskItem(category: .claudeChats, target: base, label: .plain(base), paths: loose.map(\.path), bytes: bytes, ticked: DiskUseRules.ticked(.claudeChats, use), use: use))
        }
        return DiskGroup(category: .claudeChats, items: items, note: items.isEmpty ? .nothingCached : nil)
    }

    /// Moves what a row names to the Trash, each asked again right before: a chat opened again works in its folder, a job a closed one left behind writes there, and a loose thing
    /// changed since is somebody's.
    static func removeChats(_ item: DiskItem, home: String, now: Date, actions: Actions) -> (problems: [DiskProblem], went: Int, gone: Int) {
        guard let place = actions.claudeTemp(home) else { return ([.refused(.processesUnread)], 0, 0) }
        var problems: [DiskProblem] = [], went = 0, gone = 0
        let seen = Dictionary(found(item.paths, claude: claudePlaces(home: home).claude, base: place.base, home: home).map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        for p in item.paths {
            guard fileNumber(p) != nil else { gone += 1; continue }
            let isLoose = ClaudeTemp.isLoose(p, base: place.base)
            guard isLoose || ClaudeTemp.isChatFolder(p, base: place.base), isOwn(p), realPath(p) == realPath(place.base) + p.dropFirst(place.base.count) else {
                problems.append(.outsideTheSafeFolders(p)); continue
            }
            // A chat works with it by now, or one of its project was opened since the row said that none runs.
            let project = seen[p]?.project
            var isTaken = !isLoose && place.isAtWork(p, project: project, lastUsed: seen[p]?.lastUsed)
            if !isLoose, case .chatsClosed? = item.use.fact, !place.names(in: project).isEmpty { isTaken = true }
            if isTaken { problems.append(.touchedSinceTheScan(p)); continue }
            if let program = place.held[p], item.use.fact?.saysItRuns != true { problems.append(.refused(.appRunning(program))); continue }
            if isLoose, rested(p, now: now) == nil { problems.append(.touchedSinceTheScan(p)); continue }
            do { try actions.moveToTrash(p); went += 1 } catch where isGone(error) { gone += 1 } catch { problems.append(.refused(Refusal(error))) }
        }
        return (problems, went, gone)
    }

    /// When a loose thing last changed, if that was a day ago or more; nil for one changed since, or that cannot be read whole.
    static func rested(_ path: String, now: Date) -> Date? {
        func isLongAgo(_ d: Date) -> Bool { now.timeIntervalSince(d) >= ClaudeTemp.rest }
        // Its own date first: of thousands of them most are ruled out by one look.
        guard isOwn(path), let own = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date, isLongAgo(own) else { return nil }
        let seen = changes(path, depth: 3, limit: 50_000)
        return seen.unread ? nil : seen.newest.flatMap { isLongAgo($0) ? $0 : nil }
    }

    /// A folder or a plain file of this user's, and no link to another place.
    static func isOwn(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && st.st_uid == getuid() && [S_IFDIR, S_IFREG].contains(st.st_mode & S_IFMT)
    }

    /// The project of each chat's folder, and when it was last used: its own newest change or its record's. Claude Code keeps a record per conversation,
    /// `projects/<project>/<session id>.jsonl`; only the names and dates are read, never what was said.
    static func found(_ folders: [String], claude: String, base: String, home: String) -> [ClaudeTemp.Found] {
        let wanted = Set(folders)
        var records: [String: (project: String, written: Date?)] = [:]
        for project in children(claude + "/projects") ?? [] {
            let mine = (children(project) ?? []).filter { $0.hasSuffix(".jsonl") }
                .map { (record: $0, folder: ClaudeTemp.folder(session: (($0 as NSString).lastPathComponent as NSString).deletingPathExtension, base: base)) }.filter { wanted.contains($0.folder) }
            guard !mine.isEmpty else { continue }
            let name = projectName((project as NSString).lastPathComponent, home: home)
            for m in mine { records[m.folder] = (name, TranscriptWatch.modified(URL(fileURLWithPath: m.record))) }
        }
        return folders.map { f in
            let seen = changes(f, depth: 3, limit: 50_000)
            return ClaudeTemp.Found(f, project: records[f]?.project, lastUsed: seen.unread ? nil : [seen.newest, records[f]?.written].compactMap { $0 }.max())
        }
    }

    /// A project's name by the one Claude Code gave its folder, every sign but a letter or a digit a "-" (`SessionActivity.transcriptFolderName`): the folder itself is looked for on
    /// the disk, level by level. Of one that is gone Claude's own name is shown, without the way to the home folder.
    static func projectName(_ name: String, home: String) -> String {
        let top = SessionActivity.transcriptFolderName(home)
        let isAtHome = name.hasPrefix(top + "-")
        guard let folder = isAtHome ? folder(named: name.dropFirst(top.count), in: home) : folder(named: name[...], in: "") else {
            return isAtHome ? String(name.dropFirst(top.count + 1)) : name
        }
        return projectName(at: folder, home: home)
    }

    /// The project a folder is of, or lies in: an agent's own copy of a repository is that repository's.
    static func projectName(at folder: String, home: String) -> String { AgentNames(root: JobsProbe.projectsRoot, home: home).project(of: folder)?.name ?? FolderParts.name(folder) }

    /// - name: Claude Code's way of writing what follows `dir`, with the "-" its slash became.
    private static func folder(named name: Substring, in dir: String) -> String? {
        let rest = name.dropFirst()
        let kids = (children(dir.isEmpty ? "/" : dir) ?? []).map { ($0 as NSString).lastPathComponent }
            .map { (path: dir + "/" + $0, name: SessionActivity.transcriptFolderName($0)) }.filter { rest.hasPrefix($0.name) }.sorted { $0.name.count > $1.name.count }
        for kid in kids where isFolder(kid.path) {
            let after = rest.dropFirst(kid.name.count)
            if after.isEmpty { return kid.path }
            if after.first == "-", let found = folder(named: after, in: kid.path) { return found }
        }
        return nil
    }
}
