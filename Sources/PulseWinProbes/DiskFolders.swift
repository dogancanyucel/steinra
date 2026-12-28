import Foundation
import PulseCore
import WinSDK

/// Clean up disk on Windows (T51): reads the cache roots `WinDiskRules` names and moves what the owner ticked to the
/// Recycle Bin. Nothing here decides what may go - every path passes `WinDiskRules.isRemovable` right before it is
/// moved. Cost: one walk of each root, on demand only (56.5 s cold for all of them on the laptop, PLAN.md
/// "T51 Clean up disk on Windows").
public enum DiskFolders {
    public struct Places: Sendable, Equatable {
        public var local: String
        public var home: String
        /// Every `OLLAMA_MODELS` value (T109): as Steinra was started with it, then as the owner's and the machine's
        /// variables hold it now (Ollama reads both at its own start, docs.ollama.com FAQ). Read here with the other
        /// machine places, so a scan or a move built from made-up places never reads the real machine's store (T113).
        public var ollamaModels: [String]
        /// Every value of the variables that move Android's emulators (`WinDiskRules.androidVariables`), read as Ollama's (T254).
        public var androidVariables: [WinDiskRules.AndroidVariable]
        /// `%ProgramData%` (T176): the Epic Games Launcher keeps its list of engines and its vault there. nil leaves both
        /// out, never builds them on "".
        public var programData: String?
        /// The owner's Documents and the like where Windows keeps them now (T210); read here for the same reason.
        public var personal: [String]
        public var folders: WinUserFolders
        public init(local: String, home: String, ollamaModels: [String] = [], programData: String? = nil, personal: [String] = [], folders: WinUserFolders? = nil,
                    androidVariables: [WinDiskRules.AndroidVariable] = []) {
            self.androidVariables = androidVariables
            self.folders = folders ?? WinUserFolders(home: home)
            self.local = local; self.home = home; self.ollamaModels = ollamaModels; self.programData = programData
            self.personal = personal
        }

        /// `%LOCALAPPDATA%` and `%USERPROFILE%`; nil when Windows gives either one empty, so no root is ever built on "".
        public static func current() -> Places? {
            guard let local = environmentValue("LOCALAPPDATA"), let home = environmentValue("USERPROFILE"),
                  !local.isEmpty, !home.isEmpty else { return nil }
            let programData = environmentValue("ProgramData").flatMap { $0.isEmpty ? nil : trimmed($0) }
            return Places(local: trimmed(local), home: trimmed(home), ollamaModels: variables(["OLLAMA_MODELS"]).map(\.value), programData: programData,
                          personal: InstalledApps.personalFolders(), folders: InstalledApps.userFolders(home: trimmed(home)),
                          androidVariables: variables(WinDiskRules.androidVariables))
        }

        /// Each value of these variables: this process's own, his and the machine's.
        static func variables(_ names: [String]) -> [WinDiskRules.AndroidVariable] {
            let machine = #"SYSTEM\CurrentControlSet\Control\Session Manager\Environment"#  // not words: a registry key
            let variables = [Registry.values(HKEY_CURRENT_USER, "Environment"), Registry.values(HKEY_LOCAL_MACHINE, machine)]
                .flatMap { $0 ?? [] }
            return names.flatMap { name in
                ([environmentValue(name)] + variables.filter { $0.name.uppercased() == name.uppercased() }.map(\.text))
                    .compactMap { $0 }.map { WinDiskRules.AndroidVariable(name: name, value: $0) }
            }
        }

        static func trimmed(_ s: String) -> String { s.hasSuffix("\\") ? String(s.dropLast()) : s }
    }

    /// What one walk found under a folder.
    struct Walk: Equatable {
        var bytes: UInt64 = 0
        var newest: Date?
        /// A folder inside could not be listed: the size is a floor, not the total.
        var unread = false
    }

    /// Each category's group, in `categories`' order (the page scans one at a time to say which it reads). `running`
    /// holds the running programs' plain names (`WinProgram.plainName`); `programPaths` their executables' paths, nil
    /// when Windows gave no list (an engine is then never called unused while it may run, T176).
    public static func scan(_ places: Places, running: Set<String>, programPaths: [String]? = nil, now: Date = Date(),
                            categories: [WinDiskCategory] = WinDiskCategory.allCases, ownFolders: [String] = [],
                            emulators: () -> [AIModels.RunningCommand]? = emulatorProcesses, claudeTemp: (Places) -> ClaudeTemp.Now? = claudeNow,
                            gradleRuns: () -> Bool? = gradleRuns) -> [WinDiskGroup] {
        var groups: [WinDiskGroup] = []
        for category in categories {
            if category == .ownFolders { groups.append(self.ownFolders(ownFolders, places, now: now)); continue }
            if category == .recycleBin { groups.append(recycleBin()); continue }
            if category == .aiModels { groups.append(AIModelFolders.scan(places, now: now)); continue }
            if category == .androidEmulators { groups.append(androidEmulators(places, processes: emulators(), now: now)); continue }
            if category == .androidImages { groups.append(androidImages(places, now: now)); continue }
            if category == .claudeChats { groups.append(claudeChats(places, state: claudeTemp(places), now: now)); continue }
            if category == .unrealEngines { groups.append(unrealEngines(places, programPaths: programPaths, now: now)); continue }
            var items: [WinDiskItem] = []
            var note: WinDiskNote?
            var sawOne = false
            for root in cacheRoots(category, places) {
                guard let children = children(of: root.path) else {
                    if exists(root.path) { note = .folderUnread }
                    continue
                }
                var paths: [String] = [], walk = Walk(), newest: Date?
                let shared = WinDiskRules.hardLinks(category, root: root.path) ? SharedFiles() : nil
                for child in children where category != .temp || !WinDiskRules.tempIsKept(child.name) {
                    let w = measure(child.path, isFolder: child.isFolder, shared: shared)
                    // Of what it could not list nobody knows the age (T223, B10).
                    if category == .temp, !WinDiskRules.tempOffered(name: child.name, newestChange: w.unread ? nil : w.newest, now: now) { continue }
                    paths.append(child.path)
                    if let changed = w.newest, newest.map({ changed > $0 }) ?? true { newest = changed }
                    walk.bytes += w.bytes
                    walk.unread = walk.unread || w.unread
                }
                sawOne = sawOne || !children.isEmpty
                walk.bytes += shared?.freed ?? 0
                guard !paths.isEmpty else { continue }
                let last = WinDiskRules.lastChange(newest, unread: walk.unread, now: now)
                let use = DiskUse(WinDiskRules.useFact(category, root: root.path, newest: last, running: running), now: now)
                items.append(WinDiskItem(category: category, label: .plain((root.tool.map { $0 + " · " } ?? "") + shown(root.path, places)),
                                         paths: paths, bytes: walk.unread ? nil : walk.bytes,
                                         ticked: WinDiskRules.ticked(category, use: use)
                                             && !WinDiskRules.askedFirst(root.path, programData: places.programData)
                                             && isItself(root.path),
                                         use: use))
            }
            if category == .devCaches { items += [gradleTemp(places, now: now, runs: gradleRuns), emulatorTemp(places, now: now)].compactMap { $0 } }
            items = WinDiskRules.ordered(items)
            if note == nil, items.isEmpty {
                note = category == .temp && sawOne ? .nothingOldEnough : category == .crashReports ? .noCrashReports : .nothingCached
            }
            let holders = cacheRoots(category, places).flatMap { WinDiskRules.holders(category, root: $0.path) }
            if note == nil, let program = holders.first(where: running.contains) { note = .programOpen(program) }
            groups.append(WinDiskGroup(category: category, items: items, note: note))
        }
        return groups
    }

    /// `C:\Users\me\AppData\Local\pip\Cache` → `%LOCALAPPDATA%\pip\Cache`, the way Windows' own dialogs name it.
    public static func shown(_ path: String, _ places: Places) -> String {
        let bases = [(places.local, "%LOCALAPPDATA%"), (places.home, "%USERPROFILE%")] + (places.programData.map { [($0, "%PROGRAMDATA%")] } ?? [])
        for (base, name) in bases
        where path.lowercased().hasPrefix(base.lowercased() + "\\") {
            return name + path.dropFirst(base.count)
        }
        return path
    }

    /// - isLink: a link or junction: its target lies elsewhere, so a walk never goes in.
    struct Child: Equatable { var name: String; var path: String; var isFolder: Bool; var isLink = false }

    /// An entry that stands for another place (Windows' name-surrogate mark in the reparse tag, which the listing gives in `dwReserved0`), as `WholeDriveWalk`
    /// has it since T202. A folder of OneDrive's is a reparse point too and holds its own files: taken for a link it measured nothing and read as unused (T223, B9).
    static func isLink(_ data: WIN32_FIND_DATAW) -> Bool { data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 && data.dwReserved0 & 0x2000_0000 != 0 }
    /// A file whose content lies in the cloud alone: it takes no room here.
    static func isCloudOnly(_ data: WIN32_FIND_DATAW) -> Bool { data.dwFileAttributes & WholeDriveWalk.cloudOnly != 0 }

    /// Whether a listing that stopped came to its end; any other error left entries unseen (T202, G2-8).
    static func listedToTheEnd() -> Bool { GetLastError() == DWORD(ERROR_NO_MORE_FILES) }

    /// The direct children of a folder; nil when it is missing or cannot be listed to its end.
    static func children(of folder: String) -> [Child]? {
        var data = WIN32_FIND_DATAW()
        let handle = withWide(folder + "\\*") {
            FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, DWORD(FIND_FIRST_EX_LARGE_FETCH))
        }
        guard handle != INVALID_HANDLE_VALUE else { return nil }
        defer { FindClose(handle) }
        var out: [Child] = []
        repeat {
            let name = fileName(data)
            guard name != ".", name != ".." else { continue }
            out.append(Child(name: name, path: folder + "\\" + name,
                             isFolder: data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0,
                             isLink: isLink(data)))
        } while FindNextFileW(handle, &data)
        guard listedToTheEnd() else { return nil }
        return out.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    /// The bytes and newest change under a path. A link or junction is counted as itself and never followed: its
    /// target is not in the cache, and following one could loop.
    /// `shared`: for a cache whose files are hard links into projects (`WinDiskRules.hardLinks`), each file's names are
    /// counted there instead of its bytes here.
    static func measure(_ path: String, isFolder: Bool, shared: SharedFiles? = nil) -> Walk {
        var walk = Walk()
        var data = WIN32_FIND_DATAW()
        let top = withWide(path) { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
        guard top != INVALID_HANDLE_VALUE else { walk.unread = true; return walk }
        FindClose(top)
        add(data, path, to: &walk, shared)
        guard isFolder, !isLink(data), data.dwFileAttributes & WholeDriveWalk.recallOnOpen == 0 else { return walk }
        var stack = [path]
        while let folder = stack.popLast() {
            let handle = withWide(folder + "\\*") {
                FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, DWORD(FIND_FIRST_EX_LARGE_FETCH))
            }
            guard handle != INVALID_HANDLE_VALUE else { walk.unread = true; continue }
            repeat {
                let name = fileName(data)
                guard name != ".", name != ".." else { continue }
                add(data, folder + "\\" + name, to: &walk, shared)
                // One kept in the cloud alone would be fetched as it is opened, and takes no room.
                let attributes = data.dwFileAttributes
                if attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0, attributes & WholeDriveWalk.recallOnOpen == 0, !isLink(data) {
                    stack.append(folder + "\\" + name)
                }
            } while FindNextFileW(handle, &data)
            if !listedToTheEnd() { walk.unread = true }
            FindClose(handle)
        }
        return walk
    }

    /// The files of a cache whose tool hard-links them into projects (uv, pnpm), each by its id with the names seen here:
    /// removing the cache frees a file only when none of its names is outside. uv's cache read 189 MB where removing it
    /// frees 59 MB (laptop, 2026-12-22).
    final class SharedFiles {
        private struct File { var seen: UInt32, links: UInt32, bytes: UInt64 }
        private var files: [UInt64: File] = [:]

        /// False when Windows does not open the file: its bytes then count where they lie.
        func take(_ path: String) -> Bool {
            let handle = withWide(path) {
                CreateFileW($0, 0, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING),
                            DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil)
            }
            guard let handle, handle != INVALID_HANDLE_VALUE else { return false }
            defer { CloseHandle(handle) }
            var info = BY_HANDLE_FILE_INFORMATION()
            guard GetFileInformationByHandle(handle, &info) else { return false }
            let id = UInt64(info.nFileIndexHigh) << 32 | UInt64(info.nFileIndexLow)
            files[id, default: File(seen: 0, links: info.nNumberOfLinks,
                                    bytes: UInt64(info.nFileSizeHigh) << 32 | UInt64(info.nFileSizeLow))].seen += 1
            return true
        }

        var freed: UInt64 { files.values.reduce(0) { $0 + ($1.seen >= $1.links ? $1.bytes : 0) } }
    }

    static func add(_ data: WIN32_FIND_DATAW, _ path: String, to walk: inout Walk, _ shared: SharedFiles?) {
        if data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) == 0, !isCloudOnly(data), shared?.take(path) != true {
            walk.bytes += UInt64(data.nFileSizeHigh) << 32 | UInt64(data.nFileSizeLow)
        }
        let changed = date(data.ftLastWriteTime)
        if let changed, walk.newest.map({ changed > $0 }) ?? true { walk.newest = changed }
    }

    static func fileName(_ data: WIN32_FIND_DATAW) -> String {
        withUnsafeBytes(of: data.cFileName) { raw in
            String(decoding: raw.bindMemory(to: WCHAR.self).prefix { $0 != 0 }, as: UTF16.self)
        }
    }

    /// A FILETIME (100 ns since 1601) as a Date; nil for zero, which Windows gives when it keeps no time.
    static func date(_ t: FILETIME) -> Date? {
        let ticks = UInt64(t.dwHighDateTime) << 32 | UInt64(t.dwLowDateTime)
        guard ticks > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(ticks) / 10_000_000 - 11_644_473_600)
    }

    /// Whether the folder lies where its path says. A cache moved to another drive through a junction does not: the guard
    /// moves nothing out of it (`WinDiskRules.isRemovable`), so its row is never ticked by a scan (T202, G2-10).
    static func isItself(_ path: String) -> Bool { finalPath(path)?.lowercased() == path.lowercased() }

    static func exists(_ path: String) -> Bool {
        withWide(path) { GetFileAttributesW($0) } != INVALID_FILE_ATTRIBUTES
    }

    /// Windows says the path is not there (file or folder not found); any other failure - access denied, a locked
    /// volume - is not "gone" and goes on to the move's own checks (T113).
    static func isGone(_ path: String) -> Bool {
        guard withWide(path, { GetFileAttributesW($0) }) == INVALID_FILE_ATTRIBUTES else { return false }
        let code = GetLastError()
        return code == DWORD(ERROR_FILE_NOT_FOUND) || code == DWORD(ERROR_PATH_NOT_FOUND)
    }

    /// Why a path `finalPath` could not open did not go: gone only when Windows says it is not there; a folder Steinra may
    /// not open stays on the disk, and "already gone" would be false (T202, G1-9).
    static func unreached(_ path: String) -> Refusal { isGone(path) ? .gone : .notPermitted }

    /// Where Windows really reaches through a path (links and junctions followed), in the plain `C:\…` form; nil when
    /// it cannot be opened. A network or device path keeps its prefix, so `WinDiskRules.isPlainPath` refuses it.
    public static func finalPath(_ path: String) -> String? {
        let handle = withWide(path) {
            CreateFileW($0, 0, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING),
                        DWORD(FILE_FLAG_BACKUP_SEMANTICS), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(handle) }
        var buffer = [WCHAR](repeating: 0, count: 32_768)  // the longest path Windows has: a long one read as gone (T202)
        let length = GetFinalPathNameByHandleW(handle, &buffer, DWORD(buffer.count), DWORD(FILE_NAME_NORMALIZED))
        guard length > 0, Int(length) < buffer.count else { return nil }
        let full = String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
        return full.hasPrefix("\\\\?\\") && !full.hasPrefix("\\\\?\\UNC\\") ? String(full.dropFirst(4)) : full
    }

    /// The Recycle Bin of every drive as one row: Windows' own count and size.
    static func recycleBin() -> WinDiskGroup {
        var info = SHQUERYRBINFO()
        info.cbSize = DWORD(MemoryLayout<SHQUERYRBINFO>.size)
        guard SHQueryRecycleBinW(nil, &info) == S_OK else { return WinDiskGroup(category: .recycleBin, items: [], note: .recycleBinUnread) }
        guard info.i64NumItems > 0 else { return WinDiskGroup(category: .recycleBin, items: [], note: .recycleBinEmpty) }
        var item = WinDiskItem(category: .recycleBin, label: .trashEntries(Int(info.i64NumItems)), paths: [],
                               bytes: UInt64(max(0, info.i64Size)), ticked: false,
                               use: DiskUse(WinDiskRules.useFact(.recycleBin, newest: nil, running: []), now: Date()))
        item.inBin = binNames(count: Int(info.i64NumItems))
        return WinDiskGroup(category: .recycleBin, items: [item])
    }

    /// The Recycle Bin's entries on every drive, one `$I…` file each in this user's folder of it; nil unless they are as many as Windows counts.
    static func binNames(count: Int) -> Set<String>? {
        var names: Set<String> = []
        for drive in LargeFiles.fixedDrives() {
            for owner in children(of: String(drive.prefix(2)) + "\\$Recycle.Bin") ?? [] where owner.isFolder {
                for entry in children(of: owner.path) ?? [] where entry.name.uppercased().hasPrefix("$I") { names.insert(entry.path) }
            }
        }
        return names.count == count ? names : nil
    }

    /// Moves each path of the ticked items to the Recycle Bin, one at a time, so one locked file stops only itself.
    /// Each path is checked again right before it moves: inside its root by its final path, and for Temp still a week
    /// old. An emulator is the one row deleted for good instead (`removeEmulator`). Returns one line for each item that did not go whole,
    /// without a problem for one that was gone by itself; an empty list means everything went.
    /// - readAt: when each section was read, for its sizes.
    public static func moveToRecycleBin(_ items: [WinDiskItem], _ places: Places, readAt: [WinDiskCategory: Date] = [:], now: Date = Date(),
                                        ownFolders: () -> [String] = { [] },
                                        emulators: () -> [AIModels.RunningCommand]? = emulatorProcesses,
                                        programs readPrograms: () -> [WinProgram]? = RunningPrograms.read,
                                        claudeTemp: (Places) -> ClaudeTemp.Now? = claudeNow, gradleRuns: () -> Bool? = gradleRuns) -> [DiskFailure] {
        var failures: [DiskFailure] = []
        /// The program that opened a cache since the scan called it not in use. Asked anew for each row whose program matters: the rows before it may have taken
        /// minutes, and one opened meanwhile had its cache moved from under it (T251).
        func heldSince(_ item: WinDiskItem) -> DiskProblem? {
            // Whatever he answered: a build that works needs what lies there now.
            if item.category == .devCaches, item.paths == [WinDiskRules.gradleTemp(home: places.home)] {
                guard let runs = gradleRuns() else { return .refused(.processesUnread) }
                return runs ? .refused(.appRunning("Gradle")) : nil  // not words: a product's name
            }
            // The scan saw it run and he answered the question that said so. "Last used three days ago" is no yes to a cache whose program
            // runs by now (T213, the Mac's T206).
            guard item.use.fact?.saysItRuns != true, let first = item.paths.first, let cut = first.lastIndex(of: "\\") else { return nil }
            let holders = WinDiskRules.holders(item.category, root: String(first[..<cut]))
            guard !holders.isEmpty else { return nil }
            guard let programs = readPrograms() else { return .refused(.processesUnread) }
            guard let open = programs.first(where: { holders.contains($0.plainName) }) else { return nil }
            return .refused(.appRunning(open.name.lowercased().hasSuffix(".exe") ? String(open.name.dropLast(4)) : open.name))
        }
        /// A row that did not go whole, with what went of it: one busy file of Temp's 300 read as nothing cleaned (T211).
        func failure(_ item: WinDiskItem, _ problems: [DiskProblem], went: Int, of paths: [String]? = nil) -> DiskFailure {
            var out = DiskFailure(label: item.label, problems: problems, key: item.tickKey, partly: went > 0)
            guard went > 0, let bytes = there ?? item.bytes else { return out }
            let left = measured(item, paths)
            out.freed = bytes > left ? bytes - left : nil
            return out
        }
        /// What is there of a row now, counted as the row was: of a cache linked into projects only what removing it frees (T223, B13).
        /// - paths: what goes with it now, where that is more than the row held.
        func measured(_ item: WinDiskItem, _ paths: [String]? = nil) -> UInt64 {
            let root = item.paths.first.map { String($0.prefix(upTo: $0.lastIndex(of: "\\") ?? $0.endIndex)) } ?? ""
            let shared = WinDiskRules.hardLinks(item.category, root: root) ? SharedFiles() : nil
            return (paths ?? item.paths).filter { !isGone($0) }.reduce(UInt64(0)) { $0 + measure($1, isFolder: isFolderPath($1), shared: shared).bytes } + (shared?.freed ?? 0)
        }
        /// What each row held as the press began, where a part of it had gone by itself since the scan or its list is older than ten minutes: of 80 GB he had deleted 79
        /// himself, and 80 were said to be moved (T223); a cache its own tool had emptied counted as it was days ago (T251, the Mac's T242). All of them before the
        /// first question: a walk takes seconds, and a program opened during it was moved from under.
        var stood: [String: UInt64] = [:]
        for item in items where item.category != .recycleBin && item.bytes != nil && !item.paths.isEmpty {
            let isAsRead = !item.paths.contains(where: isGone) && DiskUseRules.sizesStand(readAt: readAt[item.category], now: now)
            if !isAsRead { stood[item.tickKey] = measured(item) }
        }
        var there: UInt64?
        /// What one row came to; nothing for one that went.
        func note(_ item: WinDiskItem, _ problems: [DiskProblem], went: Int, of paths: [String]? = nil) {
            if !problems.isEmpty { failures.append(failure(item, problems, went: went, of: paths)) }
            // Gone by itself since the scan: no failure (T113), but its whole size was said to be moved (T223, B6).
            else if went == 0 { failures.append(DiskFailure(label: item.label, problems: [], key: item.tickKey, freed: 0)) }
            else if let there { failures.append(DiskFailure(label: item.label, problems: [], key: item.tickKey, freed: there)) }
        }
        /// The images' facts, asked once before the first one goes: an image in use that he let go would make the others unknown.
        var imageFact: ((String) -> DiskUseFact?)?
        // The model stores read again for this move, so a model in a moved store passes the guard (T109).
        let aiStores = items.contains { $0.category == .aiModels }
            ? AIModelFolders.stores(places, ollamaLog: AIModelFolders.ollamaLogs(local: places.local)) : nil
        for item in items where item.category != .recycleBin {
            there = stood[item.tickKey]
            // A folder of the owner's (T178): its own guard against the list as it is now, never the cache roots'.
            if item.category == .ownFolders {
                let (problems, went) = moveOwnFolder(item, saved: ownFolders(), places, processes: emulators)
                note(item, problems, went: went)
                continue
            }
            // An emulator is deleted for good, never moved: the page asked a second time (T179, the Mac's T140).
            if item.category == .androidEmulators {
                let (problem, went) = removeEmulator(item, places, processes: emulators)
                note(item, problem.map { [$0] } ?? [], went: went)
                continue
            }
            // Its own guard, for the general one keeps Claude's temporary folder whole (T256).
            if item.category == .claudeChats {
                let (problems, went) = removeChats(item, places, state: { claudeTemp(places) })
                note(item, problems, went: went)
                continue
            }
            // An engine version goes with the Launcher's record of it, after its own checks (T176).
            if item.category == .unrealEngines {
                let (problem, went) = removeEngine(item, places)
                note(item, problem.map { [$0] } ?? [], went: went)
                continue
            }
            // A model held by its app, or Docker's whose index could not be rewritten, moves nothing (T103).
            var paths = item.paths
            // Whole or not at all: with its manifest in the bin and no room there for the weights the app would list neither (T329). Before the release, which changes Docker's index.
            if item.category == .aiModels, let first = item.paths.first, let room = BinRoom.short([(first, there ?? measured(item))], emptied: false) {
                failures.append(DiskFailure(label: item.label, problems: [.refused(.recycleBinFull(room: room))], key: item.tickKey)); continue
            }
            if item.category == .aiModels, let aiStores {
                let released = AIModelFolders.release(item, places, stores: aiStores)
                if let problem = released.problem { failures.append(DiskFailure(label: item.label, problems: [problem], key: item.tickKey)); continue }
                paths = released.paths
                // More is its own by now: of two ticked models that share a file the second takes it along, and he was told less than went (T254, the Mac's 4ef39077).
                if item.bytes != nil, paths != item.paths { there = measured(item, paths) }
            }
            // What the row says is asked again: a program that opened the cache since, an emulator that names the image by now.
            if let held = heldSince(item) { failures.append(failure(item, [held], went: 0)); continue }
            if item.category == .androidImages, let image = item.paths.first {
                let fact = imageFact ?? imageFacts(places, imageFolders(places) ?? [])
                imageFact = fact
                if WinDiskRules.isUsedSince(item.use.fact, now: fact(image)) { failures.append(failure(item, [.touchedSinceTheScan(image)], went: 0)); continue }
            }
            var problems: [DiskProblem] = [], went = 0
            for path in paths {
                // A model is its manifest and the weights it names: without the first the rest stays, or the app lists one it cannot load.
                if item.category == .aiModels, !problems.isEmpty { break }
                // Gone since the scan (an installer cleaned its own Temp folder): nothing left to move, no failure. With its drive it is only out of reach.
                if isGone(path) {
                    if StartupItems.look(path) == nil { problems.append(.refused(.gone)) }
                    continue
                }
                guard let real = finalPath(path), WinDiskRules.isRemovable(path, resolved: real, local: places.local, home: places.home,
                                                                           programData: places.programData, aiStores: aiStores) else {
                    problems.append(.outsideTheSafeFolders(path)); continue
                }
                if item.category == .temp {
                    let name = String(path.split(separator: "\\").last ?? "")
                    let isFolder = withWide(path) { GetFileAttributesW($0) } & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
                    let walk = measure(path, isFolder: isFolder)
                    guard WinDiskRules.tempOffered(name: name, newestChange: walk.unread ? nil : walk.newest, now: now) else {
                        problems.append(.touchedSinceTheScan(path)); continue
                    }
                }
                if let refusal = recycle(path) { problems.append(.refused(refusal)) } else { went += 1 }
            }
            note(item, problems, went: went, of: paths)
        }
        return failures
    }

    /// Everything of a path, itself last; nil when a folder of it cannot be listed: what lies there nobody can ask (T254).
    static func everything(of path: String) -> [String]? {
        guard isFolderPath(path) else { return [path] }
        let below = AIModelFolders.below(path)
        return below.isWhole ? below.files + below.folders + [path] : nil
    }

    /// What keeps a path from going now, asked before anything of its row is touched. nil when it can go, or is gone.
    static func stays(_ path: String) -> Refusal? {
        guard let all = everything(of: path) else { return .notPermitted }
        return held(all)
    }

    /// Each file and folder is opened for deletion, as the move opens it, and closed again: a program that stands in a folder holds the folder and no file (T254).
    static func held(_ paths: [String]) -> Refusal? {
        for file in paths {
            let handle = withWide(file) {
                CreateFileW($0, DWORD(DELETE), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING),
                            DWORD(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT), nil)
            }
            if let handle, handle != INVALID_HANDLE_VALUE { CloseHandle(handle); continue }
            switch GetLastError() {
            case DWORD(ERROR_FILE_NOT_FOUND), DWORD(ERROR_PATH_NOT_FOUND): continue
            case DWORD(ERROR_SHARING_VIOLATION):
                let open = LargeFiles.openIn(file)
                return .held(WinPieceHold(restartDeletes: 0, openIn: open ?? [], openUnread: open?.isEmpty ?? true))
            case DWORD(ERROR_ACCESS_DENIED): return .notPermitted
            case let code: return .systemCode(Int(code))
            }
        }
        return nil
    }

    /// One path to the Recycle Bin through the shell, so Windows keeps it restorable. FOF_WANTNUKEWARNING makes Windows
    /// ask before a file too big for the bin would be deleted for good instead; FOF_NOCONFIRMATION drops only the
    /// "move to the Recycle Bin?" question Steinra has already asked. Nothing goes that has no room beside what lies there (`BinRoom`, T329).
    static func recycle(_ path: String) -> Refusal? { BinRoom.put(path) { shellRecycle(path) } }

    private static func shellRecycle(_ path: String) -> Refusal? {
        var from = Array(path.utf16) + [0, 0]
        return from.withUnsafeMutableBufferPointer { buffer -> Refusal? in
            var op = SHFILEOPSTRUCTW()
            op.wFunc = UINT(FO_DELETE)
            op.pFrom = UnsafePointer(buffer.baseAddress)
            op.fFlags = FILEOP_FLAGS(FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_WANTNUKEWARNING | FOF_NOERRORUI | FOF_SILENT)
            let code = SHFileOperationW(&op)
            if op.fAnyOperationsAborted.boolValue { return .cancelled }
            return code == 0 ? nil : .systemCode(Int(code))
        }
    }

    /// Clean up's order (T202, G2-1): the Recycle Bin, when its row is ticked, is emptied FIRST and only while it holds
    /// nothing the confirmation did not count (`WinDiskItem.isStillTheBin`); the ticked rows are moved into it after. Emptied last, it took this clean-up's
    /// own moves with it for good - Your folders, large files, an engine version - though the question said they would
    /// stay in the bin; and whatever was deleted in Explorer after the scan went uncounted. A bin that holds something else, or cannot be
    /// read, is left as it is and its row fails as changed since the scan.
    public static func cleanUp(bin: WinDiskItem?, binName: String, readBin: () -> BinNow?, emptyBin: () -> Refusal?,
                               move: () -> [DiskFailure]) -> (failures: [DiskFailure], bin: Refusal?) {
        var failures: [DiskFailure] = [], refusal: Refusal?
        if let bin {
            if let now = readBin(), bin.isStillTheBin(entries: now.entries, bytes: now.bytes, names: now.names) {
                refusal = emptyBin()
            } else {
                failures.append(DiskFailure(label: bin.label, problems: [.touchedSinceTheScan(binName)], key: bin.tickKey))
            }
        }
        return (failures + move(), refusal)
    }

    /// What the Recycle Bin of every drive holds now; nil when Windows does not say.
    public struct BinNow: Sendable { var entries: Int, bytes: UInt64, names: Set<String>? }
    public static func recycleBinNow() -> BinNow? {
        var info = SHQUERYRBINFO()
        info.cbSize = DWORD(MemoryLayout<SHQUERYRBINFO>.size)
        guard SHQueryRecycleBinW(nil, &info) == S_OK else { return nil }
        let entries = Int(max(0, info.i64NumItems))
        return BinNow(entries: entries, bytes: UInt64(max(0, info.i64Size)), names: binNames(count: entries))
    }

    /// Empties the Recycle Bin of every drive, after the page's second confirmation. Windows asks nothing more.
    public static func emptyRecycleBin() -> Refusal? {
        defer { BinRoom.forget() }
        let result = SHEmptyRecycleBinW(nil, nil, DWORD(SHERB_NOCONFIRMATION | SHERB_NOPROGRESSUI | SHERB_NOSOUND))
        // S_OK, or E_UNEXPECTED (0x8000FFFF, not imported into Swift) when it was already empty.
        let unexpected = HRESULT(bitPattern: 0x8000_FFFF)
        return result == S_OK || result == unexpected ? nil : .systemCode(Int(result))
    }
}
