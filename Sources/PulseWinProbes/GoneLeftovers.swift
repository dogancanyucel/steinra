// Leftovers of programs already gone (T96, DECISIONS "T96"): reads the six program places, the user's and the machine's
// `Software` keys, the startup entries, Start menu shortcuts, tasks and services, and hands them to `WinGoneRules`;
// removes what the owner ticked - each piece checked again right before it goes, a copy of every key, value and task in
// the Recycle Bin first. What needs an administrator is removed by an elevated copy of Steinra under one permission
// prompt, which scans again and acts only on what its own scan offers (`WinGoneRules.confirmed`).
import Foundation
import PulseCore
import WinSDK

public enum GoneLeftovers {
    static let packagesKey = #"Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages"#  // not words: a registry key

    /// Every group found now, on a worker thread (COM is set up by the readers that need it). Laptop 2026-12-05:
    /// PLAN.md "T96".
    public static func scan(places: WinPlaces, now: Date = Date()) -> [WinGoneGroup] {
        let entries = InstalledApps.desktop()
        let owners = WinGoneRules.owners(entries, packages: Registry.subkeys(HKEY_CURRENT_USER, packagesKey) ?? [])
        let (live, broken) = registrations(places: places)

        var candidates: [String] = [], vendors: [String: String] = [:]
        for root in WinGoneRules.roots(places) {
            for name in folders(in: root) {
                let path = root + "\\" + name
                guard WinGoneRules.mayOffer(path, places: places), let real = DiskFolders.finalPath(path),
                      real.lowercased() == path.lowercased() else { continue }   // never through a junction
                switch WinGoneRules.ownership(path, owners: owners) {
                case .owned: continue
                case .vendor(let app): vendors[WinGoneRules.normalized(name)] = app
                case .none: break
                }
                candidates.append(path)
            }
        }
        let open = HeldFiles.openFiles(under: candidates)
        let folders = candidates.map { path -> WinGoneFound in
            let walk = InstalledApps.measure(path)
            let inside = folderLook(path)
            return WinGoneFound(piece: WinGonePiece(kind: .folder, path: path), bytes: walk.unread ? nil : walk.bytes,
                                lastWritten: inside.newest, holdsPrograms: walk.programs, holdsSaves: inside.saves,
                                openIn: Set((open ?? []).filter { WinUninstallRules.isInside($0.path, path) }.map(\.program)).sorted(),
                                openUnread: open == nil,
                                startedBy: live.first { WinUninstallRules.isInside($0.program, path) }?.name)
        }
        var keys: [WinGoneFound] = []
        var named = Set<String>()
        for path in candidates {
            guard let name = path.split(separator: "\\").last.map(String.init), named.insert(name.lowercased()).inserted else { continue }
            let user = "Software\\" + name
            if WinGoneRules.isOfferedUserKey(user), InstalledApps.keyExists(user) {
                keys.append(WinGoneFound(piece: WinGonePiece(kind: .userKey, path: user)))
            }
            for machine in ["SOFTWARE\\" + name, "SOFTWARE\\WOW6432Node\\" + name] where WinGoneRules.isOfferedMachineKey(machine) {
                let (handle, status) = Registry.open(HKEY_LOCAL_MACHINE, machine)
                if let handle { RegCloseKey(handle) }
                if status == ERROR_SUCCESS { keys.append(WinGoneFound(piece: WinGonePiece(kind: .machineKey, path: machine))) }
            }
        }
        return WinGoneRules.groups(folders: folders, keys: keys, registrations: broken, vendors: vendors, now: now)
    }

    /// The startup entries, Start menu shortcuts, tasks and services: those whose program is there (`live`, evidence a
    /// folder is in use) and those whose program is gone (`broken`, offered).
    /// `shortcuts`: also walk both Start menus (Uninstall apps walks them itself, T51).
    /// A live one carries its piece too: a portable program's own tasks and startup entries are its leftovers (T85).
    static func registrations(places: WinPlaces, shortcuts: Bool = true)
        -> (live: [(name: String, program: String, piece: WinGonePiece)], broken: [(name: String, found: WinGoneFound)]) {
        var live: [(name: String, program: String, piece: WinGonePiece)] = []
        var broken: [(name: String, found: WinGoneFound)] = []
        var seen = Set<String>()
        func consider(_ name: String, _ piece: WinGonePiece) {
            guard let program = piece.program else { return }
            if StartupItems.exists(program) { live.append((name, program, piece)); return }
            guard WinGoneRules.isOfferedProgram(program, places: places), seen.insert(piece.id).inserted else { return }
            let drive = WinGoneRules.drive(program)
            let missing = drive.flatMap { StartupItems.exists($0 + "\\") ? nil : $0 }
            broken.append((name, WinGoneFound(piece: piece, driveMissing: missing)))
        }
        for item in StartupItems.read().items {
            switch item.source {
            case .userRun, .machineRun, .machineRun32:
                let key = item.source == .userRun ? #"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run"#  // not words: a registry key
                    : item.source == .machineRun ? #"HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\Run"#  // not words: a registry key
                    : #"HKEY_LOCAL_MACHINE\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"#  // not words: a registry key
                consider(item.name, WinGonePiece(kind: .runValue, path: key, value: item.key, program: item.program))
            case .userFolder, .commonFolder:
                consider(item.name, WinGonePiece(kind: .shortcut, path: item.command, program: item.program))
            case .storeApp, .steinraTask: continue
            }
        }
        for (path, target) in shortcuts ? startMenuShortcuts(places) : [] {
            let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            consider(name, WinGonePiece(kind: .shortcut, path: path, program: target))
        }
        let background = BackgroundItems.read(windowsFolder: places.windows)
        for item in background.items where !item.isMicrosoft {
            switch item.kind {
            case .task where WinGoneRules.isOfferedTask(item.key):
                consider(item.name, WinGonePiece(kind: .task, path: item.key, program: item.program))
            case .service where WinGoneRules.isSafeServiceName(item.key) && !item.isUserService:
                consider(item.name, WinGonePiece(kind: .service, path: item.key, program: item.program))
            default: continue
            }
        }
        return (live, broken)
    }

    /// Every `.lnk` in both Start menus with the file it starts, never through a junction.
    static func startMenuShortcuts(_ places: WinPlaces) -> [(path: String, target: String)] {
        var out: [(String, String)] = []
        for menu in places.startMenus {
            var stack = [menu]
            while let dir = stack.popLast() {
                var data = WIN32_FIND_DATAW()
                let handle = withWide(dir + "\\*") { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
                guard handle != INVALID_HANDLE_VALUE else { continue }
                repeat {
                    let name = DiskFolders.fileName(data)
                    guard name != ".", name != ".." else { continue }
                    let path = dir + "\\" + name
                    if data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 {
                        if data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0 { stack.append(path) }
                    } else if name.lowercased().hasSuffix(".lnk"),
                              let bytes = FileManager.default.contents(atPath: path).map({ [UInt8]($0) }),
                              let target = WinStartup.shortcutTarget(bytes, folder: dir) {
                        out.append((path, target))
                    }
                } while FindNextFileW(handle, &data)
                FindClose(handle)
            }
        }
        return out
    }

    /// The folder's direct subfolders, never junctions.
    static func folders(in root: String) -> [String] {
        var out: [String] = []
        var data = WIN32_FIND_DATAW()
        let handle = withWide(root + "\\*") { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
        guard handle != INVALID_HANDLE_VALUE else { return [] }
        repeat {
            let name = DiskFolders.fileName(data)
            let a = data.dwFileAttributes
            if name != ".", name != "..", a & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0, a & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0 {
                out.append(name)
            }
        } while FindNextFileW(handle, &data)
        FindClose(handle)
        return out
    }

    /// The newest change to the folder or anything directly inside it (the Mac's rule: a file written deep in a cache
    /// leaves the folder's own date alone), and whether a game's saves folder is directly inside.
    static func folderLook(_ path: String) -> (newest: Date?, saves: Bool) {
        var newest: Date?, saves = false
        func take(_ data: WIN32_FIND_DATAW) {
            let ticks = UInt64(data.ftLastWriteTime.dwHighDateTime) << 32 | UInt64(data.ftLastWriteTime.dwLowDateTime)
            guard ticks > 0 else { return }
            let date = Date(timeIntervalSince1970: Double(ticks) / 10_000_000 - 11_644_473_600)
            if newest.map({ date > $0 }) ?? true { newest = date }
        }
        var data = WIN32_FIND_DATAW()
        let top = withWide(path) { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
        guard top != INVALID_HANDLE_VALUE else { return (nil, false) }
        FindClose(top)
        take(data)
        let handle = withWide(path + "\\*") { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
        guard handle != INVALID_HANDLE_VALUE else { return (newest, false) }
        repeat {
            let name = DiskFolders.fileName(data)
            guard name != ".", name != ".." else { continue }
            take(data)
            if data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0, WinGoneRules.savesFolders.contains(name.lowercased()) { saves = true }
        } while FindNextFileW(handle, &data)
        FindClose(handle)
        return (newest, saves)
    }

    // MARK: - Removing

    public struct Failure: Sendable, Equatable { public var piece: WinGonePiece; public var why: Refusal }

    /// Removes the ticked pieces that need no administrator; returns what failed and what is left for the elevated copy
    /// (the pieces that need one, and a task Windows refused to the owner's own rights). Run on a worker thread.
    public static func removeOwn(_ pieces: [WinGonePiece], places: WinPlaces, now: Date = Date()) -> (failures: [Failure], elevate: [WinGonePiece]) {
        var failures: [Failure] = [], elevate: [WinGonePiece] = []
        let restart = HeldFiles.restartDeletes()
        for piece in pieces {
            if WinGoneRules.needsAdmin(piece, places: places) { elevate.append(piece); continue }
            let why = remove(piece, places: places, restartDeletes: restart, now: now)
            if piece.kind == .task, why == .notPermitted { elevate.append(piece) }
            else if let why { failures.append(Failure(piece: piece, why: why)) }
        }
        return (failures, elevate)
    }

    /// The elevated copy's work, trusting nothing it is told beyond what to look at; answers for every asked piece. T83
    /// first: a machine Uninstall key whose uninstaller is gone (its program then owns no folder), then folders and
    /// program keys no installed program owns, by Windows' list as this copy reads it. The rest only as T96's own scan
    /// offers them, run after those folders went (a task whose program was in one is gone now); one neither path takes
    /// answers why T83 refused it, else `gone`.
    public static func removeElevated(asked: [WinGonePiece], places: WinPlaces, now: Date = Date()) -> [(id: String, why: Refusal?)] {
        var out: [(id: String, why: Refusal?)] = [], answered = Set<String>()
        func answer(_ id: String, _ why: Refusal?) { if answered.insert(id).inserted { out.append((id, why)) } }
        let restart = HeldFiles.restartDeletes()
        for p in asked where p.kind == .machineKey && WinUninstallRules.isMachineUninstallKey(p.path) {
            guard InstalledApps.keyExists(p.path, root: HKEY_LOCAL_MACHINE), let values = Registry.values(HKEY_LOCAL_MACHINE, p.path) else {
                answer(p.id, .gone); continue
            }
            func text(_ n: String) -> String? {
                values.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.text.flatMap { $0.isEmpty ? nil : $0 }
            }
            let name = text("DisplayName") ?? String(p.path.split(separator: "\\").last ?? "")
            if let why = WinUninstallRules.uninstallKeyRefusal(uninstallCommand: text("UninstallString"), name: name,
                                                               exists: StartupItems.exists) { answer(p.id, why); continue }
            answer(p.id, InstalledApps.removeKey(p.path, root: HKEY_LOCAL_MACHINE, hive: "HKEY_LOCAL_MACHINE", places: places, now: now))
        }
        let installed = InstalledApps.desktop()
        let owners = WinGoneRules.owners(installed, packages: Registry.subkeys(HKEY_CURRENT_USER, packagesKey) ?? [])
        let others = installed.compactMap(WinUninstallRules.installFolder)
        let live = registrations(places: places).live.map { (name: $0.name, program: $0.program) }
        var refused: [String: Refusal] = [:]
        for p in asked where !answered.contains(p.id) {
            switch p.kind {
            case .folder:
                guard let real = DiskFolders.finalPath(p.path) else { answer(p.id, .gone); continue }
                if let why = WinUninstallRules.elevatedFolderRefusal(p.path, resolved: real, places: places, others: others,
                                                                    owners: owners, live: live) { refused[p.id] = why; continue }
                answer(p.id, recycleFolder(p.path, restartDeletes: restart))
            case .machineKey:
                if let why = WinUninstallRules.programKeyRefusal(p.path, owners: owners) { refused[p.id] = why; continue }
                guard InstalledApps.keyExists(p.path, root: HKEY_LOCAL_MACHINE) else { answer(p.id, .gone); continue }
                answer(p.id, InstalledApps.removeKey(p.path, root: HKEY_LOCAL_MACHINE, hive: "HKEY_LOCAL_MACHINE", places: places, now: now))
            case .userKey, .runValue, .shortcut, .task, .service: continue
            }
        }
        let left = Set(asked.map(\.id)).subtracting(answered)
        guard !left.isEmpty else { return out }
        for found in WinGoneRules.confirmed(asked: left, scan: scan(places: places, now: now)) {
            answer(found.id, remove(found.piece, places: places, restartDeletes: restart, now: now))
        }
        for p in asked where !answered.contains(p.id) { answer(p.id, refused[p.id] ?? .gone) }
        return out
    }

    /// One piece, checked again by its kind's rule right before it goes.
    static func remove(_ piece: WinGonePiece, places: WinPlaces, restartDeletes: [String], now: Date) -> Refusal? {
        switch piece.kind {
        case .folder:
            guard WinGoneRules.mayOffer(piece.path, places: places) else { return .unsafeLabel }
            guard let real = DiskFolders.finalPath(piece.path) else { return .gone }
            guard real.lowercased() == piece.path.lowercased() else { return .unsafeLabel }
            return recycleFolder(piece.path, restartDeletes: restartDeletes)
        case .userKey:
            guard WinGoneRules.isOfferedUserKey(piece.path) else { return .unsafeLabel }
            return InstalledApps.removeKey(piece.path, places: places, now: now)
        case .machineKey:
            guard WinGoneRules.isOfferedMachineKey(piece.path) else { return .unsafeLabel }
            return InstalledApps.removeKey(piece.path, root: HKEY_LOCAL_MACHINE, hive: "HKEY_LOCAL_MACHINE", places: places, now: now)
        case .runValue:
            return removeRunValue(piece, places: places, now: now)
        case .shortcut:
            guard piece.path.lowercased().hasSuffix(".lnk"), WinDiskRules.isPlainPath(piece.path), stillGone(piece, places) else { return .unsafeLabel }
            guard StartupItems.exists(piece.path) else { return .gone }
            let target = FileManager.default.contents(atPath: piece.path).flatMap {
                WinStartup.shortcutTarget([UInt8]($0), folder: (piece.path as NSString).deletingLastPathComponent)
            }
            if let why = startsNowRefusal(piece, startsNow: target, places) { return why }
            return InstalledApps.recycle(piece.path, owner: nil)
        case .task:
            return removeTask(piece, places: places, now: now)
        case .service:
            return removeService(piece, places: places, now: now)
        }
    }

    /// A folder checked by its kind's rule to the Recycle Bin, unless Windows deletes parts of it at restart or a
    /// running program has a file in it open (T95: Windows would only answer Folder In Use).
    static func recycleFolder(_ path: String, restartDeletes: [String]) -> Refusal? {
        if let hold = WinUninstallRules.hold(path, restartDeletes: restartDeletes, openFiles: HeldFiles.openFiles(under: [path])) {
            return .held(hold)
        }
        return InstalledApps.recycle(path, owner: nil)
    }

    /// The program a registration starts is still gone, and still one Steinra may offer.
    static func stillGone(_ piece: WinGonePiece, _ places: WinPlaces) -> Bool { stillGoneRefusal(piece, places) == nil }

    /// Why a registration may not go now: its program is not one Steinra may offer, or it is there again (named by its
    /// file, as the row's reason read before).
    static func stillGoneRefusal(_ piece: WinGonePiece, _ places: WinPlaces) -> Refusal? {
        guard let program = piece.program, WinGoneRules.isOfferedProgram(program, places: places) else { return .unsafeLabel }
        return StartupItems.exists(program) ? .stillInstalled((program as NSString).lastPathComponent) : nil
    }

    /// `stillGoneRefusal` judged again on what the registration starts as it reads right before it goes (`now`, nil when
    /// that cannot be read): a value, task or shortcut re-pointed since the look at a program that is there is that
    /// program's, and never goes for the gone one the owner was shown.
    static func startsNowRefusal(_ piece: WinGonePiece, startsNow now: String?, _ places: WinPlaces) -> Refusal? {
        var current = piece
        current.program = now
        return stillGoneRefusal(current, places)
    }

    /// A Run value: the value alone written as a `.reg` into the Recycle Bin, then deleted.
    static func removeRunValue(_ piece: WinGonePiece, places: WinPlaces, now: Date) -> Refusal? {
        guard let name = piece.value, WinGoneRules.runKeys.contains(where: { $0.lowercased() == piece.path.lowercased() }) else { return .unsafeLabel }
        if let why = stillGoneRefusal(piece, places) { return why }
        let user = piece.path.uppercased().hasPrefix("HKEY_CURRENT_USER\\")
        let root = user ? HKEY_CURRENT_USER : HKEY_LOCAL_MACHINE
        let key = String(piece.path.split(separator: "\\", maxSplits: 1)[1])
        var type: DWORD = 0, size: DWORD = 0
        var status = withWide(key) { k in withWide(name) { RegGetValueW(root, k, $0, DWORD(RRF_RT_ANY | RRF_NOEXPAND), &type, nil, &size) } }
        if status == ERROR_FILE_NOT_FOUND { return .gone }
        guard status == ERROR_SUCCESS else { return .systemCode(Int(status)) }
        var bytes = [UInt8](repeating: 0, count: Int(size))
        status = withWide(key) { k in withWide(name) { RegGetValueW(root, k, $0, DWORD(RRF_RT_ANY | RRF_NOEXPAND), &type, &bytes, &size) } }
        guard status == ERROR_SUCCESS else { return .systemCode(Int(status)) }
        let data = Array(bytes.prefix(Int(size)))
        if let why = startsNowRefusal(piece, startsNow: WinGoneRules.runProgram(type: type, bytes: data, expand: Registry.expanded), places) {
            return why
        }
        let copy = WinRegFile.text([WinRegFile.Key(path: piece.path, values: [WinRegFile.Value(name: name, type: type, bytes: Array(bytes.prefix(Int(size))))])])
        if let why = InstalledApps.saveCopy(WinRegFile.fileBytes(copy), named: name, ext: "reg", places: places, now: now) { return why }
        status = withWide(key) { k in withWide(name) { RegDeleteKeyValueW(root, k, $0) } }
        if status == ERROR_ACCESS_DENIED { return .notPermitted }
        return status == ERROR_SUCCESS ? nil : .systemCode(Int(status))
    }

    /// A task: its definition saved as `.xml` into the Recycle Bin (schtasks /Create /XML takes it back), then deleted
    /// through Windows' own schtasks.exe, which deletes a task its user made without an admin's rights.
    static func removeTask(_ piece: WinGonePiece, places: WinPlaces, now: Date) -> Refusal? {
        guard WinGoneRules.isOfferedTask(piece.path) else { return .unsafeLabel }
        if let why = stillGoneRefusal(piece, places) { return why }
        let quoted = "\"" + piece.path + "\""
        switch StartupItems.schtasks("/Query /TN " + quoted + " /XML") {  // not words: schtasks switches
        case .failure(let why): return why
        case .success(let run):
            guard run.code == 0, run.output.contains("<Task") else { return .gone }
            let program = WinGoneRules.taskProgram(xml: run.output, expand: Registry.expanded)
            if let why = startsNowRefusal(piece, startsNow: program, places) { return why }
            // In the one encoding schtasks /Create /XML reads back (WinTaskFile).
            if let why = InstalledApps.saveCopy(WinTaskFile.bytes(run.output), named: piece.path, ext: "xml", places: places, now: now) { return why }
        }
        switch StartupItems.schtasks("/Delete /TN " + quoted + " /F") {  // not words: schtasks switches
        case .failure(let why): return why
        case .success(let run): return run.code == 0 ? nil : .notPermitted
        }
    }

    /// A stopped service whose program is gone: its key saved as `.reg` into the Recycle Bin, then deleted through the
    /// service manager (administrators only).
    static func removeService(_ piece: WinGonePiece, places: WinPlaces, now: Date) -> Refusal? {
        guard WinGoneRules.isSafeServiceName(piece.path) else { return .unsafeLabel }
        if let why = stillGoneRefusal(piece, places) { return why }
        let key = #"SYSTEM\CurrentControlSet\Services\"# + piece.path  // not words: a registry key
        var keys: [WinRegFile.Key] = []
        guard InstalledApps.collect(key, root: HKEY_LOCAL_MACHINE, hive: "HKEY_LOCAL_MACHINE", into: &keys) else { return .gone }
        guard let manager = OpenSCManagerW(nil, nil, DWORD(SC_MANAGER_CONNECT)) else { return .notPermitted }
        defer { CloseServiceHandle(manager) }
        // DELETE (0x10000) | SERVICE_QUERY_STATUS
        guard let service = withWide(piece.path, { OpenServiceW(manager, $0, DWORD(0x10000) | DWORD(SERVICE_QUERY_STATUS)) }) else {
            return GetLastError() == DWORD(ERROR_ACCESS_DENIED) ? .notPermitted : .gone
        }
        defer { CloseServiceHandle(service) }
        var status = SERVICE_STATUS()
        guard QueryServiceStatus(service, &status), status.dwCurrentState == DWORD(SERVICE_STOPPED) else { return .notPermitted }
        if let why = InstalledApps.saveCopy(WinRegFile.fileBytes(WinRegFile.text(keys)), named: piece.path, ext: "reg", places: places, now: now) { return why }
        return DeleteService(service) ? nil : .systemCode(Int(GetLastError()))
    }
}
