import Foundation
import PulseCore
import WinSDK

/// Clean up disk's large files on Windows (T97, DECISIONS "T97"): walks the scan's roots for files of
/// `OldFiles.minimumBytes` or more, asks the Restart Manager which running programs have each open, and moves what the
/// owner ticked to the Recycle Bin - each file checked again right before. What is listed and where it sits is
/// `WinLargeFiles`'. Reading a file's dates through the directory listing does not touch its last-access date.
public enum LargeFiles {
    /// Every fixed drive's root, `C:\`, in letter order: game libraries live on second drives.
    public static func fixedDrives() -> [String] {
        let mask = GetLogicalDrives()
        return (0..<26).compactMap { i -> String? in
            guard mask & (1 << UInt32(i)) != 0 else { return nil }
            let root = String(UnicodeScalar(UInt8(65 + i))) + ":\\"
            return withWide(root) { GetDriveTypeW($0) } == UINT(DRIVE_FIXED) ? root : nil
        }
    }

    /// The files a scan lists, largest first, and whether a folder could not be read (the list is then a floor). Laptop
    /// 2026-12-05: PLAN.md "T97".
    /// - own: the folders of Your folders, whose files that section already counts (T211, the Mac's T206). - offered: the other sections'
    ///   (`DiskFolders.keptOffLargeFiles`; T223, B3). Each by where Windows reaches too: the walk comes to a junction's target by its own path (B15).
    /// - noEmulators: not every emulator could be read (`DiskFolders.mayMissAnEmulator`), so what lies in a folder `.avd` is left out (T254), and the list says that it is not whole (T257).
    public static func scan(_ depth: OldFiles.Depth, places: WinPlaces, own: [String] = [], offered: [String] = [], noEmulators: Bool = false, now: Date = Date()) -> (files: [WinLargeFile], unread: Bool) {
        let left = DiskFolders.everyName(of: own + offered, home: places.home)
        // Whose a file is goes by every entry of Windows', as for a folder: a hidden component's file was nobody's, "Not used" (T223).
        let registered = InstalledApps.registered(), owners = GoneLeftovers.owners(registered), listed = Set(registered.listed.map(\.name))
        var files: [WinLargeFile] = [], unread = false
        for root in WinLargeFiles.roots(depth, places: places, drives: fixedDrives()) {
            let found = walk(root, hidden: depth == .deep, places: places, own: left, noEmulators: noEmulators)
            unread = unread || found.unread
            for (path, bytes, touched) in found.files {
                var file = WinLargeFile(path: path, bytes: bytes, touched: touched,
                                        owner: WinLargeFiles.owner(path, owners: owners, places: places))
                if let app = file.owner?.app { file.owner?.isListed = listed.contains(app) } else {
                    // In a folder that only one way to read some program's path makes its own: whose it is nobody can say, and "Not used" would.
                    file.ownerUnread = !owners.isWhole || owners.folders.contains { WinUninstallRules.isInside(path, $0) }
                }
                if WinLargeFiles.listed(file, depth: depth, now: now) { files.append(file) }
            }
        }
        for i in files.indices {
            if let open = openIn(files[i].path) { files[i].openIn = open } else { files[i].openUnread = true }
        }
        return (files.sorted { $0.bytes > $1.bytes }, unread)
    }

    /// Files of the minimum size or more under `root`. Links and junctions are never followed (a junction such as
    /// `Application Data` loops back); a system-marked file is Windows' own (the page file, hiberfil.sys), but a
    /// system-marked folder is entered - Windows marks `ProgramData\Microsoft`, where Visual Studio keeps its 0.73 GB
    /// package cache (laptop 2026-12-05); its own folders there are left out by name (`WinLargeFiles.isSkipped`); a
    /// cloud-only file (OneDrive's placeholder) is skipped, as reading it would download it. `hidden`: whether hidden
    /// folders are entered (the deep scan's AppData is hidden).
    static func walk(_ root: String, hidden: Bool, places: WinPlaces, own: [String] = [], noEmulators: Bool = false) -> (files: [(String, UInt64, Date?)], unread: Bool) {
        var out: [(String, UInt64, Date?)] = [], unread = false
        let start = root.hasSuffix("\\") ? String(root.dropLast()) : root
        let own = Set(own.map { $0.lowercased() })
        guard !own.contains(where: { (start.lowercased() + "\\").hasPrefix($0 + "\\") }) else { return ([], false) }
        var stack = [start]
        var data = WIN32_FIND_DATAW()
        while let folder = stack.popLast() {
            let handle = withWide(folder + "\\*") {
                FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, DWORD(FIND_FIRST_EX_LARGE_FETCH))
            }
            guard handle != INVALID_HANDLE_VALUE else {
                // A root this user may not list is unknown, not empty. A folder deeper down that is refused (another
                // user's, a service's, Windows' own) holds no file this user could move, so it does not make the list
                // a floor.
                // Nor is one on a drive that is not there: his Documents may live on one (T223, B8).
                if folder == start, GetLastError() == DWORD(ERROR_ACCESS_DENIED) || WinDiskRules.isOutOfReach(start + "\\", exists: DiskFolders.exists) { unread = true }
                continue
            }
            repeat {
                let name = DiskFolders.fileName(data)
                guard name != ".", name != "..", !DiskFolders.isLink(data), !DiskFolders.isCloudOnly(data),
                      data.dwFileAttributes & WholeDriveWalk.recallOnOpen == 0 else { continue }
                let path = folder + "\\" + name
                if data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 {
                    if !hidden, data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_HIDDEN) != 0 { continue }
                    if own.contains(path.lowercased()) || WinLargeFiles.isSkipped(path, places: places) { continue }
                    // Said, or a disk image of 20 GB that no emulator uses any more stood on no page (T257).
                    if noEmulators, path.lowercased().hasSuffix(".avd") { unread = true; continue }
                    stack.append(path)
                    continue
                }
                let bytes = UInt64(data.nFileSizeHigh) << 32 | UInt64(data.nFileSizeLow)
                guard bytes >= OldFiles.minimumBytes, isMovable(data) else { continue }
                out.append((path, bytes, touched(data)))
            } while FindNextFileW(handle, &data)
            if !DiskFolders.listedToTheEnd() { unread = true }
            FindClose(handle)
        }
        return (out, unread)
    }

    /// The newest of the last access, the last write and the creation. A write date Windows keeps as 1980 (an
    /// archive's stamp) is simply older; a zero date is none.
    static func touched(_ data: WIN32_FIND_DATAW) -> Date? {
        OldFiles.lastTouched([DiskFolders.date(data.ftLastAccessTime), DiskFolders.date(data.ftLastWriteTime),
                              DiskFolders.date(data.ftCreationTime)])
    }

    /// One file's size and dates now, nil when it is gone or no file the scan would list (`isMovable`).
    static func current(_ path: String) -> (bytes: UInt64, touched: Date?)? {
        var data = WIN32_FIND_DATAW()
        let handle = withWide(path) { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
        guard handle != INVALID_HANDLE_VALUE else { return nil }
        FindClose(handle)
        guard isMovable(data) else { return nil }
        return (UInt64(data.nFileSizeHigh) << 32 | UInt64(data.nFileSizeLow), touched(data))
    }

    /// Whether an entry is a file as the scan lists them: no folder, link, system-marked file or one in the cloud alone. One rule for the list and the move: a
    /// file of OneDrive's is a reparse point, and was listed and then never moved, "changed since the scan" (T223, B9).
    static func isMovable(_ data: WIN32_FIND_DATAW) -> Bool {
        data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_SYSTEM) == 0 && !DiskFolders.isLink(data) && !DiskFolders.isCloudOnly(data)
    }

    // MARK: who has it open - the Restart Manager (rstrtmgr.dll), loaded by name: its header is not in Swift's WinSDK

    typealias StartSession = @convention(c) (UnsafeMutablePointer<DWORD>, DWORD, UnsafeMutablePointer<WCHAR>) -> DWORD
    typealias RegisterResources = @convention(c) (DWORD, UINT, UnsafePointer<UnsafePointer<WCHAR>?>?, UINT, UnsafeRawPointer?,
                                                  UINT, UnsafePointer<UnsafePointer<WCHAR>?>?) -> DWORD
    typealias GetList = @convention(c) (DWORD, UnsafeMutablePointer<UINT>, UnsafeMutablePointer<UINT>, UnsafeMutableRawPointer?,
                                        UnsafeMutablePointer<DWORD>) -> DWORD
    typealias EndSession = @convention(c) (DWORD) -> DWORD

    struct RestartManager: @unchecked Sendable {
        let start: StartSession, register: RegisterResources, list: GetList, end: EndSession
    }

    static let restartManager: RestartManager? = {
        guard let dll = withWide("rstrtmgr.dll", { LoadLibraryW($0) }) else { return nil }  // not words: a DLL name
        func proc<T>(_ name: String, _ type: T.Type) -> T? {
            GetProcAddress(dll, name).map { unsafeBitCast($0, to: type) }
        }
        guard let s = proc("RmStartSession", StartSession.self), let r = proc("RmRegisterResources", RegisterResources.self),  // not words: API names
              let l = proc("RmGetList", GetList.self), let e = proc("RmEndSession", EndSession.self) else { return nil }  // not words: API names
        return RestartManager(start: s, register: r, list: l, end: e)
    }()

    /// RM_PROCESS_INFO: RM_UNIQUE_PROCESS (12 bytes), strAppName[256], strServiceShortName[64], then four 4-byte fields.
    static let processInfoSize = 12 + 256 * 2 + 64 * 2 + 16

    /// The running programs that have `path` open, by the name Windows gives them (a service by its own name), sorted;
    /// nil when Windows would not say. The Restart Manager reads the system's open handles; it does not open the file.
    public static func openIn(_ path: String) -> [String]? {
        guard let rm = restartManager else { return nil }
        var session: DWORD = 0
        var key = [WCHAR](repeating: 0, count: 33)
        guard rm.start(&session, 0, &key) == 0 else { return nil }
        defer { _ = rm.end(session) }
        let wide = Array(path.utf16) + [0]
        let registered = wide.withUnsafeBufferPointer { w -> DWORD in
            var names: [UnsafePointer<WCHAR>?] = [w.baseAddress]
            return names.withUnsafeMutableBufferPointer { rm.register(session, 1, UnsafePointer($0.baseAddress), 0, nil, 0, nil) }
        }
        guard registered == 0 else { return nil }
        var needed: UINT = 0, count: UINT = 8, reasons: DWORD = 0
        for _ in 0..<3 {
            var buffer = [UInt8](repeating: 0, count: Int(count) * processInfoSize)
            let status = buffer.withUnsafeMutableBytes { rm.list(session, &needed, &count, $0.baseAddress, &reasons) }
            if status == DWORD(ERROR_MORE_DATA) { count = needed; continue }
            guard status == 0 else { return nil }
            var names = Set<String>()
            for i in 0..<Int(count) {
                let base = i * processInfoSize
                func text(_ offset: Int, _ length: Int) -> String {
                    let units = (0..<length).map { UInt16(buffer[base + offset + 2 * $0]) | UInt16(buffer[base + offset + 2 * $0 + 1]) << 8 }
                    return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
                }
                let app = text(12, 256), service = text(12 + 512, 64)
                let name = app.isEmpty ? service : app
                if !name.isEmpty { names.insert(name) }
            }
            return names.sorted()
        }
        return nil
    }

    // MARK: moving

    /// What keeps a file from moving: the programs that have it open, or Windows not saying - an unknown answer moved a
    /// file in use (T202, G2-12). nil = nobody has it open.
    static func hold(open: [String]?) -> WinPieceHold? {
        guard let open else { return WinPieceHold(restartDeletes: 0, openIn: [], openUnread: true) }
        return open.isEmpty ? nil : WinPieceHold(restartDeletes: 0, openIn: open)
    }

    /// Moves each ticked file to the Recycle Bin, one at a time, each checked again right before: the guard, still the
    /// same untouched large file, and no running program holding it. Returns one failure per file that stayed.
    public static func moveToRecycleBin(_ files: [WinLargeFile], depth: OldFiles.Depth, places: WinPlaces, offered: [String] = [], noEmulators: Bool = false, now: Date = Date()) -> [DiskFailure] {
        let drives = fixedDrives(), offered = DiskFolders.everyName(of: offered, home: places.home)
        var failures: [DiskFailure] = []
        for file in files {
            let label = DiskLabel.plain(file.path)
            let key = WinDiskCategory.largeFiles.rawValue + ":" + file.path
            func stays(_ problem: DiskProblem) { failures.append(DiskFailure(label: label, problems: [problem], key: key)) }
            // Deleted since the scan: no failure (T113), and nothing that was moved (T223, B6).
            if DiskFolders.isGone(file.path) { failures.append(DiskFailure(label: label, problems: [], key: key, freed: 0)); continue }
            guard !noEmulators || !file.path.lowercased().contains(".avd\\"), let real = DiskFolders.finalPath(file.path),
                  WinLargeFiles.isRemovable(file.path, resolved: real, depth: depth, places: places, drives: drives, offered: offered) else {
                stays(.outsideTheSafeFolders(file.path)); continue
            }
            guard let now2 = current(file.path),
                  WinLargeFiles.unchanged(scanned: file, nowTouched: now2.touched, nowBytes: now2.bytes, depth: depth, now: now) else {
                stays(.touchedSinceTheScan(file.path)); continue
            }
            if let hold = hold(open: openIn(file.path)) { stays(.refused(.held(hold))); continue }
            if let refusal = DiskFolders.recycle(file.path) { stays(.refused(refusal)) }
        }
        return failures
    }
}
