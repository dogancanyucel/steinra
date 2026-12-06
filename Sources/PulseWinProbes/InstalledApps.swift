import Foundation
import PulseCore
import WinSDK

/// Uninstall apps on Windows (T51): reads the programs Settings lists, starts a program's own uninstaller, waits for it
/// and everything it started, finds what it left and moves what the owner ticked to the Recycle Bin. Nothing here
/// decides what may go — every path and key passes `WinUninstallRules` when it is found and again right before it moves.
public enum InstalledApps {
    // MARK: - Places

    /// The folders the rules need, from Windows' known folders; nil when one is missing, so no rule runs on "".
    public static func places() -> WinPlaces? {
        func known(_ id: KNOWNFOLDERID) -> String? {
            var id = id
            return HealthReadings.knownFolder(&id).map { $0.hasSuffix("\\") ? String($0.dropLast()) : $0 }
        }
        guard let home = known(FOLDERID_Profile), let roaming = known(FOLDERID_RoamingAppData),
              let local = known(FOLDERID_LocalAppData), let data = known(FOLDERID_ProgramData),
              let files = known(FOLDERID_ProgramFilesX64), let files86 = known(FOLDERID_ProgramFilesX86),
              let windows = known(FOLDERID_Windows), let menu = known(FOLDERID_Programs),
              let common = known(FOLDERID_CommonPrograms), let own = ownFolder() else { return nil }
        return WinPlaces(home: home, roaming: roaming, local: local, programData: data, programFiles: files,
                         programFilesX86: files86, windows: windows, startMenus: [menu, common], ownFolder: own)
    }

    static func ownFolder() -> String? {
        var buffer = [WCHAR](repeating: 0, count: 1024)
        let n = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
        guard n > 0, Int(n) < buffer.count else { return nil }
        let exe = String(decoding: buffer.prefix(Int(n)), as: UTF16.self)
        return exe.split(separator: "\\").dropLast().joined(separator: "\\")
    }

    // MARK: - The list

    static var roots: [(WinInstalled.Source, HKEY?, String)] { [
        (.machine, HKEY_LOCAL_MACHINE, #"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"#),
        (.machine32, HKEY_LOCAL_MACHINE, #"SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall"#),
        (.user, HKEY_CURRENT_USER, WinUninstallRules.uninstallKey),
    ] }

    /// The desktop programs Settings lists, from the three Uninstall keys (laptop 2026-11-28: 453 keys, 70 listed, read
    /// in well under a second).
    public static func desktop() -> [WinInstalled] {
        var out: [WinInstalled] = []
        for (source, root, key) in roots {
            for sub in Registry.subkeys(root, key) ?? [] {
                guard let values = Registry.values(root, key + "\\" + sub) else { continue }
                func text(_ n: String) -> String? {
                    values.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.text.flatMap { $0.isEmpty ? nil : $0 }
                }
                func number(_ n: String) -> UInt32? {
                    guard let b = values.first(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame })?.bytes,
                          b.count == 4 else { return nil }
                    return UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24
                }
                guard WinUninstallRules.isListed(name: text("DisplayName"), systemComponent: number("SystemComponent") == 1,
                                                 parentKeyName: text("ParentKeyName"), releaseType: text("ReleaseType")),
                      let name = text("DisplayName") else { continue }
                out.append(WinInstalled(source: source, key: sub, name: name, publisher: text("Publisher"),
                                        version: text("DisplayVersion"), installLocation: text("InstallLocation"),
                                        uninstallCommand: text("UninstallString"),
                                        estimatedBytes: number("EstimatedSize").map { UInt64($0) * 1024 },
                                        noRemove: number("NoRemove") == 1, displayIcon: text("DisplayIcon"),
                                        bundleProvider: text("BundleProviderKey")))
            }
        }
        return out
    }

    /// This user's Store apps that Windows lets them remove: no framework, resource or system package (Get-AppxPackage's
    /// own flags, which the registry does not keep), names as Settings shows them. One PowerShell run, 1-2 s.
    public static func store(windows: String) -> Result<[WinInstalled], Refusal> {
        let script = "[Console]::OutputEncoding=[Text.Encoding]::UTF8; Get-AppxPackage | Where-Object { -not $_.IsFramework "  // not words: PowerShell
            + "-and -not $_.IsResourcePackage -and -not $_.NonRemovable -and $_.SignatureKind -ne 'System' } | "  // not words: PowerShell
            + "ForEach-Object { $_.PackageFullName + \"`t\" + $_.PackageFamilyName + \"`t\" + $_.InstallLocation }"  // not words: PowerShell
        switch powerShell(script, windows: windows, seconds: 60) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let run):
            guard run.code == 0 else { return .failure(.exitedSilently(tool: "PowerShell", code: Int32(bitPattern: run.code))) }
            let packages = #"Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages"#  // not words: a registry key
            return .success(run.output.split(whereSeparator: \.isNewline).compactMap { line in
                let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard f.count == 3, WinUninstallRules.isSafePackageName(f[0]) else { return nil }
                let shown = Registry.text(HKEY_CURRENT_USER, packages + "\\" + f[0], "DisplayName")
                let name = shown.flatMap { StartupItems.indirectName(fullName: f[0], displayName: $0) }
                    ?? String(f[0].split(separator: "_").first ?? "")
                return WinInstalled(source: .store, key: f[0], name: name, installLocation: f[2].isEmpty ? nil : f[2],
                                    packageFamily: f[1])
            })
        }
    }

    // MARK: - Uninstalling

    /// A started uninstaller, followed until it and everything it started have ended.
    public final class Running: @unchecked Sendable {
        let process: HANDLE?
        let pid: DWORD
        private let lock = NSLock()
        private var stopped = false
        init(process: HANDLE?, pid: DWORD) { self.process = process; self.pid = pid }
        /// Stops the wait (the owner pressed Look for leftovers now); the uninstaller itself runs on.
        public func stopWaiting() { lock.lock(); stopped = true; lock.unlock() }
        var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
        deinit { if let process { CloseHandle(process) } }
    }

    /// Starts the program's own uninstaller as Settings does, through the shell, which shows Windows' permission prompt
    /// when the uninstaller asks for an administrator. Run on a worker thread: the call waits while that prompt is up.
    public static func startUninstaller(_ launch: WinLaunch, owner: UInt) -> Result<Running, Refusal> {
        CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        defer { CoUninitialize() }
        return withWide(launch.file) { file in withWide(launch.arguments) { arguments in
            var info = SHELLEXECUTEINFOW()
            info.cbSize = DWORD(MemoryLayout<SHELLEXECUTEINFOW>.size)
            // SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI: the handle back, the start finished
            // before the call returns, and Steinra's own words for a failure instead of the shell's box.
            info.fMask = 0x40 | 0x100 | 0x400
            info.hwnd = HWND(bitPattern: owner)
            info.lpFile = file
            info.lpParameters = launch.arguments.isEmpty ? nil : arguments
            info.nShow = Int32(SW_SHOWNORMAL)
            guard ShellExecuteExW(&info) else {
                let code = GetLastError()
                return .failure(code == DWORD(ERROR_CANCELLED) ? .cancelled : .systemCode(Int(code)))
            }
            let pid = info.hProcess.map { GetProcessId($0) } ?? 0
            return .success(Running(process: info.hProcess, pid: pid))
        }}
    }

    /// Waits until the uninstaller and every process it started have ended. Inno Setup's and NSIS's uninstallers copy
    /// themselves to Temp, start the copy and quit at once, so the first process ending says nothing: children are
    /// followed by their parent's id, each seen in a snapshot every half second while its parent is still listed.
    public static func waitForUninstaller(_ running: Running) {
        var tracked: Set<DWORD> = running.pid == 0 ? [] : [running.pid]
        while !running.isStopped {
            // A snapshot Windows refused says nothing about what runs: unknown is never "all ended" (2026-12-05: the
            // suite's wait test ended after 0.5 s once under load while ping still ran).
            guard let processes = snapshot() else { Sleep(500); continue }
            var grew = true
            while grew {
                grew = false
                for (pid, parent) in processes where tracked.contains(parent) && !tracked.contains(pid) && pid != 0 {
                    tracked.insert(pid); grew = true
                }
            }
            let listed = Set(processes.map(\.pid))
            tracked.formIntersection(listed)
            let firstAlive = running.process.map { WaitForSingleObject($0, 0) == DWORD(WAIT_TIMEOUT) } ?? false
            if !firstAlive && tracked.isEmpty { return }
            Sleep(500)
        }
    }

    /// Every process with its parent; nil when Windows gives no snapshot (never an empty list for "unknown").
    static func snapshot() -> [(pid: DWORD, parent: DWORD)]? {
        ProcessList.read()?.map { ($0.pid, $0.parent) }
    }

    /// Removes a Store app for this user through Windows' own Remove-AppxPackage; Windows deletes its data folder with
    /// it. The name has passed `isSafePackageName`, so it cannot break out of its quotes.
    public static func removeStoreApp(_ fullName: String, windows: String) -> Refusal? {
        guard WinUninstallRules.isSafePackageName(fullName) else { return .unsafeLabel }
        switch powerShell("Remove-AppxPackage -Package '" + fullName + "' -ErrorAction Stop", windows: windows, seconds: 300) {  // not words: PowerShell
        case .failure(let refusal): return refusal
        case .success(let run):
            guard run.code != 0 else { return nil }
            let said = run.output.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return said.isEmpty ? .exitedSilently(tool: "PowerShell", code: Int32(bitPattern: run.code)) : .toolSaid(said)
        }
    }

    // MARK: - Pieces

    /// Every piece of the entry that exists now and may be offered, with its size and whether programs are still in it.
    /// T83 adds its machine keys, the startup entries, tasks and services whose program it removed, and its machine
    /// Uninstall key when the uninstaller is gone; and says which pieces the elevated copy takes. Who owns what is read
    /// from Windows' list now, not the page's (laptop 2026-12-05: 0.27 s): the page's is read before the uninstall ends.
    public static func pieces(_ entry: WinInstalled, all: [WinInstalled], places: WinPlaces) -> [WinFoundPiece] {
        let others = WinUninstallRules.otherFolders(entry, all: all)
        let installed = desktop()
        let packages = Registry.subkeys(HKEY_CURRENT_USER, GoneLeftovers.packagesKey) ?? []
        // A key is offered as the chosen program's whether or not its uninstaller has run yet; what the elevated copy
        // takes is judged by what is installed now, the chosen program too while it is still listed.
        let ownersButEntry = WinGoneRules.owners(installed.filter { $0.id != entry.id }, packages: packages)
        let ownersNow = WinGoneRules.owners(installed, packages: packages)
        let installedFolders = installed.compactMap(WinUninstallRules.installFolder)
        let registered = entry.isStore ? (live: [], broken: []) : GoneLeftovers.registrations(places: places, shortcuts: false)
        let liveUses = registered.live.map { (name: $0.name, program: $0.program) }
        var found: [WinFoundPiece] = []
        for piece in WinUninstallRules.candidates(entry, places: places) + shortcuts(entry, places: places) {
            if piece.kind == .registry {
                guard WinUninstallRules.isOfferedKey(piece.path), keyExists(piece.path),
                      liveUninstallKey(piece, entry: entry) == nil else { continue }
                found.append(WinFoundPiece(piece: piece, bytes: nil, holdsPrograms: false, needsAdmin: false))
                continue
            }
            if piece.kind == .machineRegistry {
                guard WinUninstallRules.programKeyRefusal(piece.path, owners: ownersButEntry) == nil,
                      keyExists(piece.path, root: HKEY_LOCAL_MACHINE) else { continue }
                found.append(WinFoundPiece(piece: piece, bytes: nil, holdsPrograms: false, needsAdmin: true, elevated: true))
                continue
            }
            guard StartupItems.exists(piece.path), let real = DiskFolders.finalPath(piece.path),
                  WinUninstallRules.isOffered(piece.path, resolved: real, places: places, others: others) else { continue }
            let walk = measure(piece.path)
            let admin = WinUninstallRules.needsAdmin(piece, places: places)
            let elevated = admin && WinUninstallRules.isFolderKind(piece.kind)
                && WinUninstallRules.elevatedFolderRefusal(piece.path, resolved: real, places: places, others: installedFolders,
                                                           owners: ownersNow, live: liveUses) == nil
            found.append(WinFoundPiece(piece: piece, bytes: walk.unread ? nil : walk.bytes, holdsPrograms: walk.programs,
                                       needsAdmin: admin, elevated: elevated))
        }
        if let key = WinUninstallRules.machineUninstallKey(entry),
           WinUninstallRules.uninstallKeyRefusal(uninstallCommand: entry.uninstallCommand, name: entry.name,
                                                 exists: StartupItems.exists) == nil,
           keyExists(key, root: HKEY_LOCAL_MACHINE) {
            let program = WinUninstallRules.launch(entry.uninstallCommand ?? "")?.file
            found.append(WinFoundPiece(piece: WinPiece(kind: .machineRegistry, path: key, match: .exact, program: program),
                                       bytes: nil, holdsPrograms: false, needsAdmin: true, elevated: true))
        }
        // A portable program's own startup entries and tasks start it now (T85): they go with its folder, which the
        // move takes first, so each is gone by the time T96's pass checks it.
        let own = entry.isPortable ? registered.live.filter { l in WinUninstallRules.installFolder(entry).map { WinUninstallRules.isInside(l.program, $0) } ?? false }
            .map { (piece: $0.piece, match: Leftover.Match.exact) } : []
        let gone = registered.broken.compactMap { b -> (piece: WinGonePiece, match: Leftover.Match)? in
            guard let program = b.found.piece.program, let match = WinUninstallRules.registrationMatch(program: program, entry: entry) else { return nil }
            return (b.found.piece, match)
        }
        for (gone, match) in own + gone {
            guard let program = gone.program else { continue }
            let kind: WinPiece.Kind
            switch gone.kind {
            case .runValue: kind = .startup
            case .task: kind = .task
            case .service: kind = .service
            case .folder, .userKey, .machineKey, .shortcut: continue   // Start menu shortcuts are T51's own walk
            }
            let piece = WinPiece(kind: kind, path: gone.path, match: match, value: gone.value, program: program)
            let admin = WinUninstallRules.needsAdmin(piece, places: places)
            found.append(WinFoundPiece(piece: piece, bytes: nil, holdsPrograms: false, needsAdmin: admin, elevated: admin))
        }
        var seen = Set<String>()
        var unique = found.filter { seen.insert($0.id).inserted }
        let holds = HeldFiles.holds(unique.map(\.piece))
        let listed = WinUninstallRules.isStillInstalled(entry, listed: installed, exists: StartupItems.exists) ? entry.name : nil
        for index in unique.indices {
            unique[index].hold = holds[unique[index].id]
            unique[index].stillInstalled = listed
        }
        return unique
    }

    /// The Start menu shortcuts that start something inside the entry's install folder.
    static func shortcuts(_ entry: WinInstalled, places: WinPlaces) -> [WinPiece] {
        guard let folder = WinUninstallRules.installFolder(entry) else { return [] }
        var out: [WinPiece] = []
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
                              let target = WinStartup.shortcutTarget(bytes, folder: dir),
                              WinUninstallRules.isOwnShortcut(target: target, installFolder: folder) {
                        out.append(WinPiece(kind: .startMenu, path: path, match: .exact))
                    }
                } while FindNextFileW(handle, &data)
                FindClose(handle)
            }
        }
        return out
    }

    struct Walk { var bytes: UInt64 = 0; var programs = false; var unread = false }

    /// Size and `.exe` presence of a file or a folder, never through a junction.
    static func measure(_ path: String) -> Walk {
        var walk = Walk()
        var data = WIN32_FIND_DATAW()
        let top = withWide(path) { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
        guard top != INVALID_HANDLE_VALUE else { walk.unread = true; return walk }
        FindClose(top)
        func add(_ name: String) {
            if data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) == 0 {
                walk.bytes += UInt64(data.nFileSizeHigh) << 32 | UInt64(data.nFileSizeLow)
                if name.lowercased().hasSuffix(".exe") { walk.programs = true }
            }
        }
        add(DiskFolders.fileName(data))
        guard data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0,
              data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0 else { return walk }
        var stack = [path]
        while let folder = stack.popLast() {
            let handle = withWide(folder + "\\*") {
                FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, DWORD(FIND_FIRST_EX_LARGE_FETCH))
            }
            guard handle != INVALID_HANDLE_VALUE else { walk.unread = true; continue }
            repeat {
                let name = DiskFolders.fileName(data)
                guard name != ".", name != ".." else { continue }
                add(name)
                let a = data.dwFileAttributes
                if a & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0, a & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0 { stack.append(folder + "\\" + name) }
            } while FindNextFileW(handle, &data)
            FindClose(handle)
        }
        return walk
    }

    /// Why the entry's own Uninstall key stays: its uninstaller, as the key names it now, is still there
    /// (`WinUninstallRules.isOwnUninstallKey`). nil for any other piece, or a key whose uninstaller is gone.
    static func liveUninstallKey(_ piece: WinPiece, entry: WinInstalled) -> Refusal? {
        guard WinUninstallRules.isOwnUninstallKey(piece, entry: entry) else { return nil }
        // A key that cannot be read says nothing about its uninstaller: unknown is never "gone".
        guard let values = Registry.values(HKEY_CURRENT_USER, piece.path) else { return .notPermitted }
        let command = values.first { $0.name.caseInsensitiveCompare("UninstallString") == .orderedSame }?.text  // not words: a value's name
        return WinUninstallRules.uninstallKeyRefusal(uninstallCommand: command, name: entry.name, exists: StartupItems.exists)
    }

    static func keyExists(_ key: String, root: HKEY? = HKEY_CURRENT_USER) -> Bool {
        let (handle, status) = Registry.open(root, key)
        if let handle { RegCloseKey(handle) }
        return status == ERROR_SUCCESS
    }

    // MARK: - Moving to the Recycle Bin

    /// One piece that did not go, and why.
    public struct Failure: Sendable, Equatable {
        public var piece: WinPiece
        public var why: Refusal
        public init(piece: WinPiece, why: Refusal) { self.piece = piece; self.why = why }
    }

    /// Moves the ticked pieces, each checked again right before it goes. A folder outside the user's own lets Windows
    /// show its own permission question; a registry key is first written as a `.reg` file into the Recycle Bin and
    /// removed only when that file is there. A folder Windows deletes parts of at restart, or a running program has a
    /// file in open, is not tried: Windows would only answer Folder In Use (T95). Run on a worker thread with COM set up.
    public static func remove(_ pieces: [WinPiece], entry: WinInstalled, all: [WinInstalled], places: WinPlaces,
                              owner: UInt, now: Date = Date()) -> [Failure] {
        let others = WinUninstallRules.otherFolders(entry, all: all)
        let holds = HeldFiles.holds(pieces)
        var failures: [Failure] = []
        for piece in pieces {
            // T83's kinds are T96's to remove (`WinUninstallRules.gonePiece`), never moved as a path here.
            guard piece.registration == nil else { failures.append(Failure(piece: piece, why: .unsafeLabel)); continue }
            if piece.kind == .registry {
                guard WinUninstallRules.isOfferedKey(piece.path) else { failures.append(Failure(piece: piece, why: .unsafeLabel)); continue }
                if let why = liveUninstallKey(piece, entry: entry) { failures.append(Failure(piece: piece, why: why)); continue }
                if let why = removeKey(piece.path, places: places, now: now) { failures.append(Failure(piece: piece, why: why)) }
                continue
            }
            guard let real = DiskFolders.finalPath(piece.path) else { failures.append(Failure(piece: piece, why: .gone)); continue }
            guard WinUninstallRules.isOffered(piece.path, resolved: real, places: places, others: others) else {
                failures.append(Failure(piece: piece, why: .fileStillInPlace(piece.path))); continue
            }
            if let hold = holds[piece.id] { failures.append(Failure(piece: piece, why: .held(hold))); continue }
            let prompts = WinUninstallRules.needsAdmin(piece, places: places)
            if let why = recycle(piece.path, owner: prompts ? owner : nil) { failures.append(Failure(piece: piece, why: why)) }
        }
        return failures
    }

    /// One path to the Recycle Bin. With an owner window, Windows may ask for an administrator's permission for a
    /// folder outside the user's own (its own question, the owner's click); without one it stays silent and fails.
    static func recycle(_ path: String, owner: UInt?) -> Refusal? {
        var from = Array(path.utf16) + [0, 0]
        return from.withUnsafeMutableBufferPointer { buffer -> Refusal? in
            var op = SHFILEOPSTRUCTW()
            op.hwnd = owner.flatMap { HWND(bitPattern: $0) }
            op.wFunc = UINT(FO_DELETE)
            op.pFrom = UnsafePointer(buffer.baseAddress)
            var flags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_WANTNUKEWARNING
            if owner == nil { flags |= FOF_NOERRORUI | FOF_SILENT }
            op.fFlags = FILEOP_FLAGS(flags)
            let code = SHFileOperationW(&op)
            if op.fAnyOperationsAborted.boolValue { return .cancelled }
            if code != 0 { return .systemCode(Int(code)) }
            return StartupItems.exists(path) ? .fileStillInPlace(path) : nil
        }
    }

    /// Writes the key and everything below it as a `.reg` file, puts the file in the Recycle Bin and only then deletes
    /// the key. A value or subkey that cannot be read stops it: a key is never removed without its whole copy.
    /// `root`/`hive`: HKEY_CURRENT_USER, or HKEY_LOCAL_MACHINE in T96's elevated copy.
    static func removeKey(_ key: String, root: HKEY? = HKEY_CURRENT_USER, hive: String = "HKEY_CURRENT_USER",
                          places: WinPlaces, now: Date) -> Refusal? {
        var keys: [WinRegFile.Key] = []
        guard collect(key, root: root, hive: hive, into: &keys) else { return .notPermitted }
        if let why = saveCopy(WinRegFile.fileBytes(WinRegFile.text(keys)), named: key, ext: "reg", places: places, now: now) { return why }
        let status = withWide(key) { RegDeleteTreeW(root, $0) }
        guard status == ERROR_SUCCESS else { return .systemCode(Int(status)) }
        let (gone, code) = Registry.open(root, key)
        if let gone { RegCloseKey(gone) }
        return code == ERROR_FILE_NOT_FOUND ? nil : .fileStillInPlace(hive + "\\" + key)
    }

    /// Writes a copy (a `.reg`, a task's `.xml`) named after the last part of `name` into `%LOCALAPPDATA%\Steinra` and
    /// puts it in the Recycle Bin; nil once it is there. Nothing is removed without its copy in the bin.
    static func saveCopy(_ bytes: [UInt8], named name: String, ext: String, places: WinPlaces, now: Date) -> Refusal? {
        let folder = places.local + "\\" + ThisApp.name
        let stamp = Int(now.timeIntervalSince1970)
        let last = name.split(separator: "\\").last.map(String.init) ?? "key"
        let safe = String(last.map { "\\/:*?\"<>|".contains($0) ? "_" : $0 })
        let file = folder + "\\" + safe + " " + String(stamp) + "." + ext
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try Data(bytes).write(to: URL(fileURLWithPath: file))
        } catch {
            return Refusal(error)
        }
        return recycle(file, owner: nil)
    }

    /// The key's values with their types, then each subkey's, parents first.
    static func collect(_ key: String, root: HKEY? = HKEY_CURRENT_USER, hive: String = "HKEY_CURRENT_USER",
                        into keys: inout [WinRegFile.Key]) -> Bool {
        let (handle, status) = Registry.open(root, key)
        guard status == ERROR_SUCCESS, let handle else { return false }
        defer { RegCloseKey(handle) }
        var values: [WinRegFile.Value] = []
        var index: DWORD = 0
        while true {
            var name = [WCHAR](repeating: 0, count: 16_384)
            var nameLength = DWORD(name.count)
            var type: DWORD = 0
            var size: DWORD = 0
            var code = RegEnumValueW(handle, index, &name, &nameLength, nil, &type, nil, &size)
            if code == ERROR_NO_MORE_ITEMS { break }
            guard code == ERROR_SUCCESS else { return false }
            var data = [UInt8](repeating: 0, count: Int(size))
            nameLength = DWORD(name.count)
            code = data.withUnsafeMutableBufferPointer { RegEnumValueW(handle, index, &name, &nameLength, nil, &type, $0.baseAddress, &size) }
            guard code == ERROR_SUCCESS else { return false }
            values.append(WinRegFile.Value(name: String(decoding: name.prefix(Int(nameLength)), as: UTF16.self),
                                           type: type, bytes: Array(data.prefix(Int(size)))))
            index += 1
        }
        keys.append(WinRegFile.Key(path: hive + "\\" + key, values: values))
        guard let subkeys = Registry.subkeys(root, key) else { return false }
        for sub in subkeys where !collect(key + "\\" + sub, root: root, hive: hive, into: &keys) { return false }
        return true
    }

    // MARK: - PowerShell

    /// Runs one PowerShell command with no window, its script passed encoded so no quoting can change it, and returns
    /// its exit code and what it printed. Windows' own PowerShell by its full path, never one found on PATH.
    static func powerShell(_ script: String, windows: String, seconds: Int) -> Result<(code: UInt32, output: String), Refusal> {
        let encoded = Data(script.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }).base64EncodedString()
        let exe = windows + #"\System32\WindowsPowerShell\v1.0\powershell.exe"#
        return captured(exe, "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " + encoded,  // not words: PowerShell switches
                        tool: "PowerShell", seconds: seconds)
    }

    /// Runs `exe` (a full path, never one found on PATH) with `arguments` and no window, and returns its exit code and
    /// what it printed; a run past `seconds` is ended and refused as timed out. The call ends with the tool: a program the
    /// tool started that keeps the output pipe open (`start /b`, or one left running when the tool is ended) is given
    /// `PipeReader.grace` to let go, then left reading on its own (2026-12-06: such a child held schtasks' 15 s and
    /// winget's hour open until it ended).
    static func captured(_ exe: String, _ arguments: String, tool: String, seconds: Int, folder: String? = nil) -> Result<(code: UInt32, output: String), Refusal> {
        var security = SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size), lpSecurityDescriptor: nil, bInheritHandle: true)
        var readEnd: HANDLE?, writeEnd: HANDLE?
        guard CreatePipe(&readEnd, &writeEnd, &security, 0), let readEnd, let writeEnd else {
            return .failure(.couldNotStart(tool: tool))
        }
        SetHandleInformation(readEnd, DWORD(HANDLE_FLAG_INHERIT), 0)
        var info = STARTUPINFOEXW()
        info.StartupInfo.cb = DWORD(MemoryLayout<STARTUPINFOEXW>.size)
        info.StartupInfo.dwFlags = DWORD(STARTF_USESTDHANDLES)
        info.StartupInfo.hStdOutput = writeEnd
        info.StartupInfo.hStdError = writeEnd
        var started = PROCESS_INFORMATION()
        var line = Array(("\"" + exe + "\" " + arguments).utf16) + [0]
        // Only this run's own pipe goes along (`InheritOnly`).
        let ok = InheritOnly.withList([writeEnd]) { attributes -> Bool in
            info.lpAttributeList = attributes
            return withWide(exe) { e in withOptionalWide(folder) { dir in
                withUnsafeMutablePointer(to: &info.StartupInfo) { si in
                    CreateProcessW(e, &line, nil, nil, true, DWORD(CREATE_NO_WINDOW | EXTENDED_STARTUPINFO_PRESENT), nil, dir, si, &started)
                }
            }}
        } ?? false
        CloseHandle(writeEnd)
        guard ok else { CloseHandle(readEnd); return .failure(.couldNotStart(tool: tool)) }
        CloseHandle(started.hThread)
        defer { CloseHandle(started.hProcess) }
        // The pipe is read on its own thread, which owns the read end: a full pipe would stop PowerShell before it ends.
        let output = PipeReader(readEnd)
        let reader = Thread { output.readAll() }
        reader.start()
        if WaitForSingleObject(started.hProcess, DWORD(seconds * 1000)) == DWORD(WAIT_TIMEOUT) {
            TerminateProcess(started.hProcess, 1)
            _ = output.bytes(waiting: PipeReader.grace)
            return .failure(.timedOut(tool: tool, seconds: seconds))
        }
        var code: DWORD = 0
        GetExitCodeProcess(started.hProcess, &code)
        return .success((code, String(decoding: output.bytes(waiting: PipeReader.grace), as: UTF8.self)))
    }

    /// Reads a pipe to its end on its own thread, then closes it. Everything a tool wrote is in the pipe by the time it
    /// ends, so the caller waits only `grace` after that for the end; a program still holding the pipe is not waited for.
    final class PipeReader: @unchecked Sendable {
        static let grace = 1.0
        private let handle: HANDLE
        private let lock = NSLock()
        private var read: [UInt8] = []
        private let done = DispatchSemaphore(value: 0)
        init(_ handle: HANDLE) { self.handle = handle }

        func readAll() {
            var chunk = [UInt8](repeating: 0, count: 65_536)
            var got: DWORD = 0
            while ReadFile(handle, &chunk, DWORD(chunk.count), &got, nil), got > 0 {
                lock.lock(); read += chunk.prefix(Int(got)); lock.unlock()
            }
            CloseHandle(handle)
            done.signal()
        }

        /// What was read once the pipe ended, or after `seconds` when a program still holds it open.
        func bytes(waiting seconds: Double) -> [UInt8] {
            _ = done.wait(timeout: .now() + seconds)
            lock.lock(); defer { lock.unlock() }
            return read
        }
    }
}
