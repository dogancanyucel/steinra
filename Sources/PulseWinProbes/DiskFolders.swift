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
        public init(local: String, home: String, ollamaModels: [String] = []) {
            self.local = local; self.home = home; self.ollamaModels = ollamaModels
        }

        /// `%LOCALAPPDATA%` and `%USERPROFILE%`; nil when Windows gives either one empty, so no root is ever built on "".
        public static func current() -> Places? {
            guard let local = environmentValue("LOCALAPPDATA"), let home = environmentValue("USERPROFILE"),
                  !local.isEmpty, !home.isEmpty else { return nil }
            return Places(local: trimmed(local), home: trimmed(home), ollamaModels: ollamaVariables())
        }

        static func ollamaVariables() -> [String] {
            let name = "OLLAMA_MODELS"
            let machine = #"SYSTEM\CurrentControlSet\Control\Session Manager\Environment"#  // not words: a registry key
            let variables = [Registry.values(HKEY_CURRENT_USER, "Environment"), Registry.values(HKEY_LOCAL_MACHINE, machine)]
                .flatMap { ($0 ?? []).filter { $0.name.uppercased() == name }.compactMap(\.text) }
            return [environmentValue(name)].compactMap { $0 } + variables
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
    /// holds the running programs' plain names (`WinProgram.plainName`).
    public static func scan(_ places: Places, running: Set<String>, now: Date = Date(),
                            categories: [WinDiskCategory] = WinDiskCategory.allCases) -> [WinDiskGroup] {
        var groups: [WinDiskGroup] = []
        for category in categories {
            if category == .recycleBin { groups.append(recycleBin()); continue }
            if category == .aiModels { groups.append(AIModelFolders.scan(places, now: now)); continue }
            var items: [WinDiskItem] = []
            var note: WinDiskNote?
            var sawOne = false
            for root in WinDiskRules.roots(local: places.local, home: places.home) where root.category == category {
                guard let children = children(of: root.path) else {
                    if exists(root.path) { note = .folderUnread }
                    continue
                }
                var paths: [String] = [], walk = Walk(), newest: Date?
                for child in children {
                    let w = measure(child.path, isFolder: child.isFolder)
                    if category == .temp, !WinDiskRules.tempOffered(name: child.name, newestChange: w.newest, now: now) { continue }
                    paths.append(child.path)
                    if let changed = w.newest, newest.map({ changed > $0 }) ?? true { newest = changed }
                    walk.bytes += w.bytes
                    walk.unread = walk.unread || w.unread
                }
                sawOne = sawOne || !children.isEmpty
                guard !paths.isEmpty else { continue }
                let use = DiskUse(WinDiskRules.useFact(category, newest: newest, running: running), now: now)
                items.append(WinDiskItem(category: category, label: .plain(shown(root.path, places)), paths: paths,
                                         bytes: walk.unread ? nil : walk.bytes,
                                         ticked: WinDiskRules.ticked(category, use: use), use: use))
            }
            items = WinDiskRules.ordered(items)
            if note == nil, items.isEmpty { note = category == .temp && sawOne ? .nothingOldEnough : .nothingCached }
            if note == nil, let program = category.program, running.contains(program) { note = .programOpen(program) }
            groups.append(WinDiskGroup(category: category, items: items, note: note))
        }
        return groups
    }

    /// `C:\Users\me\AppData\Local\pip\Cache` → `%LOCALAPPDATA%\pip\Cache`, the way Windows' own dialogs name it.
    static func shown(_ path: String, _ places: Places) -> String {
        for (base, name) in [(places.local, "%LOCALAPPDATA%"), (places.home, "%USERPROFILE%")]
        where path.lowercased().hasPrefix(base.lowercased() + "\\") {
            return name + path.dropFirst(base.count)
        }
        return path
    }

    struct Child: Equatable { var name: String; var path: String; var isFolder: Bool }

    /// The direct children of a folder; nil when it is missing or cannot be listed.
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
                             isFolder: data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0))
        } while FindNextFileW(handle, &data)
        return out.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    /// The bytes and newest change under a path. A link or junction is counted as itself and never followed: its
    /// target is not in the cache, and following one could loop.
    static func measure(_ path: String, isFolder: Bool) -> Walk {
        var walk = Walk()
        var data = WIN32_FIND_DATAW()
        let top = withWide(path) { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
        guard top != INVALID_HANDLE_VALUE else { walk.unread = true; return walk }
        FindClose(top)
        add(data, to: &walk)
        guard isFolder, data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0 else { return walk }
        var stack = [path]
        while let folder = stack.popLast() {
            let handle = withWide(folder + "\\*") {
                FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, DWORD(FIND_FIRST_EX_LARGE_FETCH))
            }
            guard handle != INVALID_HANDLE_VALUE else { walk.unread = true; continue }
            repeat {
                let name = fileName(data)
                guard name != ".", name != ".." else { continue }
                add(data, to: &walk)
                let attributes = data.dwFileAttributes
                if attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0, attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0 {
                    stack.append(folder + "\\" + name)
                }
            } while FindNextFileW(handle, &data)
            FindClose(handle)
        }
        return walk
    }

    static func add(_ data: WIN32_FIND_DATAW, to walk: inout Walk) {
        if data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) == 0 {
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

    /// Where Windows really reaches through a path (links and junctions followed), in the plain `C:\…` form; nil when
    /// it cannot be opened. A network or device path keeps its prefix, so `WinDiskRules.isPlainPath` refuses it.
    public static func finalPath(_ path: String) -> String? {
        let handle = withWide(path) {
            CreateFileW($0, 0, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING),
                        DWORD(FILE_FLAG_BACKUP_SEMANTICS), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(handle) }
        var buffer = [WCHAR](repeating: 0, count: 1024)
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
        let item = WinDiskItem(category: .recycleBin, label: .trashEntries(Int(info.i64NumItems)), paths: [],
                               bytes: UInt64(max(0, info.i64Size)), ticked: false,
                               use: DiskUse(WinDiskRules.useFact(.recycleBin, newest: nil, running: []), now: Date()))
        return WinDiskGroup(category: .recycleBin, items: [item])
    }

    /// Moves each path of the ticked items to the Recycle Bin, one at a time, so one locked file stops only itself.
    /// Each path is checked again right before it moves: inside its root by its final path, and for Temp still a week
    /// old. Returns the failures, one per item; an empty list means everything went.
    public static func moveToRecycleBin(_ items: [WinDiskItem], _ places: Places, now: Date = Date()) -> [DiskFailure] {
        var failures: [DiskFailure] = []
        // The model stores read again for this move, so a model in a moved store passes the guard (T109).
        let aiStores = items.contains { $0.category == .aiModels }
            ? AIModelFolders.stores(places, ollamaLog: AIModelFolders.ollamaLogs(local: places.local)) : nil
        for item in items where item.category != .recycleBin {
            // A model held by its app, or Docker's whose index could not be rewritten, moves nothing (T103).
            if item.category == .aiModels, let aiStores, let problem = AIModelFolders.release(item, places, stores: aiStores) {
                failures.append(DiskFailure(label: item.label, problems: [problem])); continue
            }
            var problems: [DiskProblem] = []
            for path in item.paths {
                // Gone since the scan (an installer cleaned its own Temp folder): nothing left to move, no failure.
                if isGone(path) { continue }
                guard let real = finalPath(path), WinDiskRules.isRemovable(path, resolved: real, local: places.local,
                                                                           home: places.home, aiStores: aiStores) else {
                    problems.append(.outsideTheSafeFolders(path)); continue
                }
                if item.category == .temp {
                    let name = String(path.split(separator: "\\").last ?? "")
                    let isFolder = withWide(path) { GetFileAttributesW($0) } & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
                    guard WinDiskRules.tempOffered(name: name, newestChange: measure(path, isFolder: isFolder).newest, now: now) else {
                        problems.append(.touchedSinceTheScan(path)); continue
                    }
                }
                if let refusal = recycle(path) { problems.append(.refused(refusal)) }
            }
            if !problems.isEmpty { failures.append(DiskFailure(label: item.label, problems: problems)) }
        }
        return failures
    }

    /// One path to the Recycle Bin through the shell, so Windows keeps it restorable. FOF_WANTNUKEWARNING makes Windows
    /// ask before a file too big for the bin would be deleted for good instead; FOF_NOCONFIRMATION drops only the
    /// "move to the Recycle Bin?" question Steinra has already asked.
    static func recycle(_ path: String) -> Refusal? {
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

    /// Empties the Recycle Bin of every drive, after the page's second confirmation. Windows asks nothing more.
    public static func emptyRecycleBin() -> Refusal? {
        let result = SHEmptyRecycleBinW(nil, nil, DWORD(SHERB_NOCONFIRMATION | SHERB_NOPROGRESSUI | SHERB_NOSOUND))
        // S_OK, or E_UNEXPECTED (0x8000FFFF, not imported into Swift) when it was already empty.
        let unexpected = HRESULT(bitPattern: 0x8000_FFFF)
        return result == S_OK || result == unexpected ? nil : .systemCode(Int(result))
    }
}
