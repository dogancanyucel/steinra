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
                         programFilesX86: files86, windows: windows, startMenus: [menu, common], ownFolder: own,
                         personal: personalFolders(), folders: userFolders(home: home))
    }

    /// The four of his folders the pages go by name (`WinUserFolders`).
    static func userFolders(home: String) -> WinUserFolders {
        func known(_ id: KNOWNFOLDERID) -> String? { var id = id; return HealthReadings.knownFolder(&id) }
        return WinUserFolders(home: home, desktop: known(FOLDERID_Desktop), documents: known(FOLDERID_Documents), downloads: known(FOLDERID_Downloads), videos: known(FOLDERID_Videos))
    }

    /// The owner's own folders where Windows keeps them now - moved by OneDrive's backup or the Location tab, they are
    /// not `home\Documents` - and OneDrive's own roots (T202, G1-3 and G2-3).
    /// `downloads` false leaves Downloads out: Your folders offers it on purpose (T178, the owner adds it to empty it).
    public static func personalFolders(downloads: Bool = true) -> [String] {
        var ids = [FOLDERID_Desktop, FOLDERID_Documents, FOLDERID_Pictures, FOLDERID_Music, FOLDERID_Videos, FOLDERID_SavedGames]
            + (downloads ? [FOLDERID_Downloads] : [])
        let known = ids.indices.compactMap { HealthReadings.knownFolder(&ids[$0]) }
        // Steinra's variables are the sign-in's: a OneDrive set up or moved since has its folder in the account's key alone (T223).
        let oneDrive = ["OneDrive", "OneDriveConsumer", "OneDriveCommercial"].compactMap(environmentValue) + (HealthReadings.oneDriveFolders() ?? [])  // not words: variables
        return (known + oneDrive).map { $0.hasSuffix("\\") ? String($0.dropLast()) : $0 }.filter { $0.count > 3 }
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

    /// The three Uninstall keys as they read now.
    public struct Registered: Sendable {
        /// Every entry that names a program or a folder, the ones Settings does not show too (a component, a part of a bundle, an update): whose
        /// a folder or a key is goes by these. By Settings' list an installed component's data was nobody's, ticked, and went (T223).
        public var all: [WinInstalled] = []
        /// The desktop programs Settings lists (laptop 2026-11-28: 453 keys, 70 listed, read in well under a second).
        public var listed: [WinInstalled] = []
        /// False when a key that is there could not be listed, or an entry in it not read, whose folder is then not known: who owns what is not known.
        /// Whoever judges by this list is handed all of it, for "not read" stood as "not installed" where only the entries went on (T223).
        public var isWhole = true
        public init(all: [WinInstalled] = [], listed: [WinInstalled] = [], isWhole: Bool = true) { self.all = all; self.listed = listed; self.isWhole = isWhole }
    }

    public static func desktop() -> [WinInstalled] { registered().listed }

    public static func registered() -> Registered {
        var out = Registered()
        for (source, root, key) in roots {
            guard let subs = Registry.subkeys(root, key) else { out.isWhole = false; continue }
            for sub in subs {
                // One that cannot be read still stands for a program, known by its key's name.
                guard let values = Registry.values(root, key + "\\" + sub) else {
                    out.isWhole = false
                    out.all.append(WinInstalled(source: source, key: sub, name: sub)); continue
                }
                func text(_ n: String) -> String? {
                    values.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.text.flatMap { $0.isEmpty ? nil : $0 }
                }
                func number(_ n: String) -> UInt32? {
                    guard let b = values.first(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame })?.bytes,
                          b.count == 4 else { return nil }
                    return UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24
                }
                let name = text("DisplayName"), folder = text("InstallLocation"), command = text("UninstallString")
                // One with nothing but an uninstaller names its folder there.
                guard name != nil || folder != nil || command != nil else { continue }
                let entry = WinInstalled(source: source, key: sub, name: name ?? sub, publisher: text("Publisher"),
                                         version: text("DisplayVersion"), installLocation: folder,
                                         uninstallCommand: command,
                                         estimatedBytes: number("EstimatedSize").map { UInt64($0) * 1024 },
                                         noRemove: number("NoRemove") == 1, displayIcon: text("DisplayIcon"),
                                         bundleProvider: text("BundleProviderKey"))
                out.all.append(entry)
                if WinUninstallRules.isListed(name: name, systemComponent: number("SystemComponent") == 1,
                                              parentKeyName: text("ParentKeyName"), releaseType: text("ReleaseType")) { out.listed.append(entry) }
            }
        }
        return out
    }

    /// This user's Store apps that Windows lets them remove: no framework, resource or system package (Get-AppxPackage's
    /// own flags, which the registry does not keep), names as Settings shows them. One PowerShell run, 1-2 s.
    public static func store(windows: String) -> Result<[WinInstalled], Refusal> {
        let script = "Get-AppxPackage | Where-Object { -not $_.IsFramework "  // not words: PowerShell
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
    /// - command: the entry's UninstallString; its file is looked for on the disk (`WinUninstallRules.launch(_:isFile:)`).
    public static func startUninstaller(_ command: String, owner: UInt) -> Result<Running, Refusal> {
        guard let launch = WinUninstallRules.launch(command, isFile: StartupItems.isFile) else { return .failure(.systemCode(Int(ERROR_FILE_NOT_FOUND))) }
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
        let start = { (pid: DWORD) in WorkProbe.key(Int32(bitPattern: pid)).started }
        var tracked: [DWORD: Double] = running.pid == 0 ? [:] : [running.pid: start(running.pid)]
        while !running.isStopped {
            // A snapshot Windows refused says nothing about what runs: unknown is never "all ended" (2026-12-05: the
            // suite's wait test ended after 0.5 s once under load while ping still ran).
            guard let processes = snapshot() else { Sleep(500); continue }
            tracked = followed(tracked, processes, started: start)
            let firstAlive = running.process.map { WaitForSingleObject($0, 0) == DWORD(WAIT_TIMEOUT) } ?? false
            if !firstAlive && tracked.isEmpty { return }
            Sleep(500)
        }
    }

    /// The followed processes still running, with what they have started since. Windows gives a pid out again and a process
    /// keeps its dead parent's: one that started before its "parent" is a stranger under an old number, and a followed pid
    /// with another start time is a new process - by the number alone the wait held on to either until it ended (T202,
    /// G1-11). A start time Windows does not give (0) decides nothing.
    static func followed(_ tracked: [DWORD: Double], _ processes: [(pid: DWORD, parent: DWORD)],
                         started: (DWORD) -> Double) -> [DWORD: Double] {
        // A followed number that is another process's by now takes none of that one's children along (T223).
        func isSame(_ pid: DWORD, _ from: Double) -> Bool {
            let now = started(pid)
            return now == 0 || from == 0 || now == from
        }
        var all = tracked.filter { isSame($0.key, $0.value) }, grew = true
        while grew {
            grew = false
            for (pid, parent) in processes where pid != 0 && all[pid] == nil {
                guard let from = all[parent] else { continue }
                let at = started(pid)
                if at > 0, from > 0, at < from { continue }
                all[pid] = at
                grew = true
            }
        }
        let listed = Set(processes.map(\.pid))
        return all.filter { listed.contains($0.key) && isSame($0.key, $0.value) }
    }

    /// Ends a program Steinra started and waited for too long, with what it started since. Each of those is checked by its start time
    /// again: never a process that took an ended one's number.
    static func endTree(_ process: HANDLE, _ root: DWORD, leavesChildren: Bool = false) {
        let start = { (pid: DWORD) in WorkProbe.key(Int32(bitPattern: pid)).started }
        var tree: [DWORD: Double] = [:]
        // No list this moment is not "it started nothing": asked again while the root lives, for after it nobody names its children (T223).
        for _ in 0..<10 where !leavesChildren && tree.isEmpty {
            if let list = snapshot() { tree = followed([root: start(root)], list, started: start) } else { Sleep(50) }
        }
        TerminateProcess(process, 1)
        for (pid, at) in tree where pid != root && at > 0 {
            let key = WorkProbe.key(Int32(bitPattern: pid))
            if key.started == at { _ = WorkProbe.end(key) }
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
        let script = "try { Remove-AppxPackage -Package '" + fullName + "' -ErrorAction Stop } "  // not words: PowerShell
            + "catch { $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }; Write-Output $e.HResult; exit 1 }"  // not words: PowerShell
        switch powerShell(script, windows: windows, seconds: 300) {
        case .failure(let refusal): return refusal
        case .success(let run): return run.code == 0 ? nil : WinUninstallRules.storeRefusal(run.output, code: Int32(bitPattern: run.code))
        }
    }

    // MARK: - Pieces

    /// Every piece of the entry that exists now and may be offered, with its size and whether programs are still in it.
    /// T83 adds its machine keys, the startup entries, tasks and services whose program it removed, and its machine
    /// Uninstall key when the uninstaller is gone; and says which pieces the elevated copy takes. Who owns what is read
    /// from Windows' list now, not the page's (laptop 2026-12-05: 0.27 s): the page's is read before the uninstall ends.
    /// Whose the rest is goes by every entry of Windows', the ones Settings does not list too: by the page's list a hidden component's folder went with its
    /// parent's, ticked (T223).
    public static func pieces(_ entry: WinInstalled, all: [WinInstalled], places: WinPlaces, now: Registered = registered(),
                              readers: GoneLeftovers.Readers = GoneLeftovers.Readers()) -> [WinFoundPiece] {
        let others = WinUninstallRules.otherFolders(entry, all: all + now.all, long: StartupItems.long)
        // A key is offered as the chosen program's whether or not its uninstaller has run yet; what the elevated copy
        // takes is judged by what is installed now, the chosen program too while it is still listed.
        let ownersButEntry = GoneLeftovers.owners(now, but: entry), ownersNow = GoneLeftovers.owners(now)
        let installedFolders = now.all.flatMap { WinUninstallRules.ownFolders($0, long: StartupItems.long) }
        let registered = entry.isStore ? GoneLeftovers.Registrations() : GoneLeftovers.registrations(places: places, shortcuts: false, readers: readers)
        let starters = registered.starters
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
                                                           owners: ownersNow, live: starters) == nil
            // What starts from a portable program's own folder is that program's.
            let user = entry.isPortable && piece.kind == .installFolder ? nil : starters.first { WinUninstallRules.isInside($0.program, piece.path) }?.name
            found.append(WinFoundPiece(piece: piece, bytes: walk.unread ? nil : walk.bytes, holdsPrograms: walk.programs, needsAdmin: admin, elevated: elevated,
                                       unread: walk.unread || !registered.isWhole && WinUninstallRules.isFolderKind(piece.kind), startedBy: user))
        }
        if let key = WinUninstallRules.machineUninstallKey(entry),
           WinUninstallRules.uninstallKeyRefusal(uninstallCommand: entry.uninstallCommand, name: entry.name,
                                                 exists: StartupItems.mayBeProgram) == nil,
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
        let listed = WinUninstallRules.isStillInstalled(entry, listed: now.all, isWhole: now.isWhole, exists: StartupItems.mayBeProgram) ? entry.name : nil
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
                              let target = StartupItems.target(ofShortcut: path),
                              WinUninstallRules.isOwnShortcut(target: target, installFolder: folder) {
                        out.append(WinPiece(kind: .startMenu, path: path, match: .exact))
                    }
                } while FindNextFileW(handle, &data)  // cut short: fewer are offered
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
        guard take(data, DiskFolders.fileName(data), into: &walk) else { return walk }
        var stack = [path]
        while let folder = stack.popLast() {
            let handle = withWide(folder + "\\*") {
                FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, DWORD(FIND_FIRST_EX_LARGE_FETCH))
            }
            guard handle != INVALID_HANDLE_VALUE else { walk.unread = true; continue }
            repeat {
                let name = DiskFolders.fileName(data)
                guard name != ".", name != ".." else { continue }
                if take(data, name, into: &walk) { stack.append(folder + "\\" + name) }
            } while FindNextFileW(handle, &data)
            if !DiskFolders.listedToTheEnd() { walk.unread = true }  // a program after the break was "no programs inside" (T223)
            FindClose(handle)
        }
        return walk
    }

    /// One entry of a walk: what it adds, and whether it is a folder to go into. A link's target lies elsewhere. A folder of OneDrive's is a reparse point and no link: a
    /// program on a Desktop kept there read as an empty folder, ticked (T223). One kept in the cloud alone would be fetched as it is opened: what it holds is unknown.
    static func take(_ data: WIN32_FIND_DATAW, _ name: String, into walk: inout Walk) -> Bool {
        guard data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 else {
            if !DiskFolders.isCloudOnly(data) { walk.bytes += UInt64(data.nFileSizeHigh) << 32 | UInt64(data.nFileSizeLow) }
            if name.lowercased().hasSuffix(".exe") { walk.programs = true }
            return false
        }
        guard !DiskFolders.isLink(data) else { return false }
        guard data.dwFileAttributes & WholeDriveWalk.recallOnOpen == 0 else { walk.unread = true; return false }
        return true
    }

    /// Why the entry's own Uninstall key stays: its uninstaller, as the key names it now, is still there
    /// (`WinUninstallRules.isOwnUninstallKey`). nil for any other piece, or a key whose uninstaller is gone.
    static func liveUninstallKey(_ piece: WinPiece, entry: WinInstalled) -> Refusal? {
        guard WinUninstallRules.isOwnUninstallKey(piece, entry: entry) else { return nil }
        // A key that cannot be read says nothing about its uninstaller: unknown is never "gone".
        guard let values = Registry.values(HKEY_CURRENT_USER, piece.path) else { return .notPermitted }
        let command = values.first { $0.name.caseInsensitiveCompare("UninstallString") == .orderedSame }?.text  // not words: a value's name
        return WinUninstallRules.uninstallKeyRefusal(uninstallCommand: command, name: entry.name, exists: StartupItems.mayBeProgram)
    }

    /// Windows says the key is not there; one it will not open is still there (T223: such a service "was no longer there").
    static func keyIsGone(_ key: String, root: HKEY?) -> Bool {
        let (handle, status) = Registry.open(root, key)
        if let handle { RegCloseKey(handle) }
        return status == ERROR_FILE_NOT_FOUND || status == ERROR_PATH_NOT_FOUND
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

    /// The program came back since the look that showed it gone: installed again under its own key, its folder and settings are its own again. The
    /// page reads its pieces when it is chosen and when its uninstaller ends, not when he comes back to it (T223).
    /// - shownInstalled: the look itself said it is still installed, and he ticked a piece all the same.
    public static func isBack(_ entry: WinInstalled, shownInstalled: Bool, now: Registered = registered()) -> Bool {
        !shownInstalled && WinUninstallRules.isStillInstalled(entry, listed: now.all, isWhole: now.isWhole, exists: StartupItems.mayBeProgram)
    }

    /// Moves the ticked pieces, each checked again right before it goes. A folder outside the user's own lets Windows
    /// show its own permission question; a registry key is first written as a `.reg` file into the Recycle Bin and
    /// removed only when that file is there. A folder Windows deletes parts of at restart, or a running program has a
    /// file in open, is not tried: Windows would only answer Folder In Use (T95). Run on a worker thread with COM set up.
    /// - all: the page's list, maybe days old; - installed: Windows' own as it reads now: a program installed since keeps its folder (T213).
    /// - byHand: the pieces he ticked himself, on rows that said why they were not; a folder the look had ticked stays when something that starts by itself
    ///   uses it by now, or when that cannot be read (T223, `GoneLeftovers.usedNow`).
    /// - saidUsed: of those the ones whose row named who uses it. Only for them is his tick the answer to that: found by its name a folder never starts ticked, so
    ///   nobody asked who had begun to use it since (T223).
    public static func remove(_ pieces: [WinPiece], entry: WinInstalled, all: [WinInstalled], places: WinPlaces,
                              owner: UInt, shownInstalled: Bool = false, byHand: Set<String> = [], saidUsed: Set<String> = [], now: Date = Date(), installed: () -> Registered = registered,
                              starts readStarts: (() -> GoneLeftovers.Registrations)? = nil) -> [Failure] {
        let list = installed()
        if isBack(entry, shownInstalled: shownInstalled, now: list) { return pieces.map { Failure(piece: $0, why: .stillInstalled(entry.name)) } }
        let others = WinUninstallRules.otherFolders(entry, all: all + list.all, long: StartupItems.long)
        let answered = byHand.intersection(saidUsed), asks = pieces.contains { WinUninstallRules.isFolderKind($0.kind) && !answered.contains($0.id) }
        let starts = asks ? readStarts?() ?? GoneLeftovers.registrations(places: places, shortcuts: false) : GoneLeftovers.Registrations(), starters = starts.starters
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
            guard let real = DiskFolders.finalPath(piece.path) else {
                failures.append(Failure(piece: piece, why: DiskFolders.unreached(piece.path))); continue
            }
            guard WinUninstallRules.isOffered(piece.path, resolved: real, places: places, others: others) else {
                failures.append(Failure(piece: piece, why: .fileStillInPlace(piece.path))); continue
            }
            if WinUninstallRules.isFolderKind(piece.kind), !answered.contains(piece.id) {
                let hand = byHand.contains(piece.id)
                // Whose the folders in it are is not known while a part of Windows' list is not: a Store or portable program comes here with one.
                let own = entry.isPortable && piece.kind == .installFolder  // what starts from it is that program's, as `pieces` says
                let why = list.isWhole || hand ? GoneLeftovers.usedNow(WinGonePiece(kind: .folder, path: piece.path, byHand: hand), starters: own ? [] : starters, isWhole: starts.isWhole)
                    : .notPermitted
                if let why { failures.append(Failure(piece: piece, why: why)); continue }
            }
            if let hold = holds[piece.id] { failures.append(Failure(piece: piece, why: .held(hold))); continue }
            let prompts = WinUninstallRules.needsAdmin(piece, places: places)
            if let why = recycle(piece.path, owner: prompts ? owner : nil) { failures.append(Failure(piece: piece, why: why)) }
        }
        return failures
    }

    /// One path to the Recycle Bin. With an owner window, Windows may ask for an administrator's permission for a
    /// folder outside the user's own (its own question, the owner's click); without one it stays silent and fails.
    static func recycle(_ path: String, owner: UInt?) -> Refusal? { BinRoom.put(path) { shellRecycle(path, owner: owner) } }

    private static func shellRecycle(_ path: String, owner: UInt?) -> Refusal? {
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
        guard collect(key, root: root, hive: hive, into: &keys), let copy = WinRegFile.text(keys) else {
            return keyIsGone(key, root: root) ? .gone : .notPermitted
        }
        if let why = saveCopy(WinRegFile.fileBytes(copy), named: key, ext: "reg", places: places, now: now) { return why }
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
        do { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) } catch { return Refusal(error) }
        if let why = writeNew(bytes, at: file, base: places.local) { return why }
        let why = recycle(file, owner: nil)
        // Nothing goes without its copy in the bin, so what has no room there is nobody's copy (T329).
        if case .recycleBinFull? = why { try? FileManager.default.removeItem(atPath: file) }
        return why
    }

    /// Makes `path` as a new file and writes `bytes`, only when it lands at that very path: T96's elevated copy writes its
    /// copies into the owner's folder, which a program running as the owner could make a junction to System32 (T202).
    /// Never replaces a file; one made elsewhere through a junction is removed again and refused as not permitted, and so goes one not written whole.
    /// - base: the known folder the path lies in. Where that itself really lies counts as its place: with the profile moved to D: behind a
    ///   junction every copy was refused, so no key, startup entry, task or service could be removed at all (T223).
    static func writeNew(_ bytes: [UInt8], at path: String, base: String? = nil) -> Refusal? {
        let handle = withWide(path) {
            CreateFileW($0, DWORD(GENERIC_WRITE) | DWORD(DELETE), 0, nil, DWORD(CREATE_NEW),
                        DWORD(FILE_ATTRIBUTE_NORMAL) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return .systemCode(Int(GetLastError())) }
        defer { CloseHandle(handle) }
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        let length = GetFinalPathNameByHandleW(handle, &buffer, DWORD(buffer.count), DWORD(FILE_NAME_NORMALIZED))
        let final = length > 0 && Int(length) < buffer.count ? String(decoding: buffer.prefix(Int(length)), as: UTF16.self) : ""
        let plain = final.hasPrefix("\\\\?\\") && !final.hasPrefix("\\\\?\\UNC\\") ? String(final.dropFirst(4)) : final
        let asked = path.replacingOccurrences(of: "/", with: "\\")
        let really = base.flatMap { b in DiskFolders.finalPath(b).map { $0 + asked.dropFirst(b.count) } }
        func takeBack() {
            // FILE_DISPOSITION_INFO is one BOOLEAN; Swift does not import its field (its name is a macro in the header).
            var deleteFile: UInt8 = 1
            _ = SetFileInformationByHandle(handle, FileDispositionInfo, &deleteFile, 1)
        }
        guard [asked, really].contains(where: { $0?.caseInsensitiveCompare(plain) == .orderedSame }) else { takeBack(); return .notPermitted }
        var written: DWORD = 0
        let ok = bytes.withUnsafeBufferPointer { WriteFile(handle, $0.baseAddress, DWORD($0.count), &written, nil) }
        guard ok, Int(written) == bytes.count else {
            let code = GetLastError()
            takeBack()
            return .systemCode(Int(code))
        }
        return nil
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
            let valueName = String(decoding: name.prefix(Int(nameLength)), as: UTF16.self)
            guard WinRegFile.canHold(valueName) else { return false }
            values.append(WinRegFile.Value(name: valueName, type: type, bytes: Array(data.prefix(Int(size)))))
            index += 1
        }
        keys.append(WinRegFile.Key(path: hive + "\\" + key, values: values))
        guard let subkeys = Registry.subkeys(root, key), subkeys.allSatisfy(WinRegFile.canHold) else { return false }
        for sub in subkeys where !collect(key + "\\" + sub, root: root, hive: hive, into: &keys) { return false }
        return true
    }

    // MARK: - PowerShell

    /// Runs one PowerShell command with no window, its script passed encoded so no quoting can change it, and returns
    /// its exit code and what it printed. Windows' own PowerShell by its full path, never one found on PATH.
    /// It prints in UTF-8 here, not in the console's code page, and no progress. Its errors come as XML ("#< CLIXML") on this way in, whatever
    /// the output format asked for (measured 2026-12-23): a script that may fail catches its own and prints what is wanted.
    static func powerShell(_ script: String, windows: String, seconds: Int) -> Result<(code: UInt32, output: String), Refusal> {
        let whole = "$ProgressPreference='SilentlyContinue'; [Console]::OutputEncoding=[Text.Encoding]::UTF8; " + script  // not words: PowerShell
        let encoded = Data(whole.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }).base64EncodedString()
        let exe = windows + #"\System32\WindowsPowerShell\v1.0\powershell.exe"#
        return captured(exe, "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " + encoded,  // not words: PowerShell switches
                        tool: "PowerShell", seconds: seconds)
    }

    /// Runs `exe` (a full path, never one found on PATH) with `arguments` and no window, and returns its exit code and
    /// what it printed; a run past `seconds` is ended and refused as timed out. The call ends with the tool: a program the
    /// tool started that keeps the output pipe open (`start /b`, or one left running when the tool is ended) is given
    /// `PipeReader.grace` to let go, then left reading on its own (2026-12-06: such a child held schtasks' 15 s and
    /// winget's hour open until it ended). Past its time the tool goes with what it started (T203, the Mac's a5499733): a
    /// script's own child ran on after Steinra had said it was stopped.
    /// - leavesChildren: winget's installs, whose installer ended halfway would leave a broken program.
    static func captured(_ exe: String, _ arguments: String, tool: String, seconds: Int, folder: String? = nil,
                         leavesChildren: Bool = false) -> Result<(code: UInt32, output: String), Refusal> {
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
            endTree(started.hProcess, started.dwProcessId, leavesChildren: leavesChildren)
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
