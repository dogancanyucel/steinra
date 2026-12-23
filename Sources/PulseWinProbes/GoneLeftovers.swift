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
    /// PLAN.md "T96". `isWhole`: false when Windows' own list of what is installed could not be read whole. Whose a folder is cannot be told then and none is
    /// shown, which is not "there are none" (T223).
    public static func scan(places: WinPlaces, now: Date = Date(), readers: Readers = Readers()) -> (groups: [WinGoneGroup], isWhole: Bool) {
        let found = look(places: places, now: now, readers: readers)
        return (found.groups, found.isWhole)
    }

    static func look(places: WinPlaces, now: Date, readers: Readers) -> (groups: [WinGoneGroup], starts: Registrations, isWhole: Bool) {
        let owners = ownersNow()
        let starts = registrations(places: places, readers: readers), starters = starts.starters

        var candidates: [String] = [], vendors: [String: String] = [:]
        for root in WinGoneRules.roots(places) {
            for name in folders(in: root) {
                let path = root + "\\" + name
                guard WinGoneRules.mayOffer(path, places: places), let real = DiskFolders.finalPath(path),
                      real.lowercased() == path.lowercased() else { continue }   // never through a junction
                switch WinGoneRules.ownership(path, owners: owners) {
                case .owned: continue
                case .vendor(let app): vendors[WinGoneRules.normalized(name)] = app
                case .none:
                    // Named by what starts by itself, but not by anything that is there now: he looks at it first.
                    if let by = starts.mentions.first(where: { WinUninstallRules.isInside($0.program, path) }) { vendors[WinGoneRules.normalized(name)] = by.name }
                }
                candidates.append(path)
            }
        }
        let open = HeldFiles.openFiles(under: candidates)
        let folders = candidates.map { path -> WinGoneFound in
            let walk = InstalledApps.measure(path)
            let inside = folderLook(path)
            return WinGoneFound(piece: WinGonePiece(kind: .folder, path: path), bytes: walk.unread ? nil : walk.bytes,
                                lastWritten: inside.newest, holdsPrograms: walk.programs, holdsSaves: inside.saves, holdsHistory: inside.history,
                                openIn: Set((open ?? []).filter { WinUninstallRules.isInside($0.path, path) }.map(\.program)).sorted(),
                                openUnread: open == nil,
                                startedBy: starters.first { WinUninstallRules.isInside($0.program, path) }?.name,
                                unread: walk.unread || inside.unread || !starts.isWhole)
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
        return (WinGoneRules.groups(folders: folders, keys: keys, registrations: starts.broken, vendors: vendors, now: now), starts, owners.isWhole)
    }

    /// What starts something on this PC without him, or by a shortcut of his: startup entries, Start menu shortcuts, tasks, services and drivers.
    public struct Registrations {
        /// Those whose program is there or may be, each with its piece: a portable program's own tasks and startup entries are its leftovers (T85).
        public var live: [(name: String, program: String, piece: WinGonePiece)] = []
        /// Those whose program is surely gone, offered.
        public var broken: [(name: String, found: WinGoneFound)] = []
        /// Everything else a live one names that is there or may be, with a `\` behind it, so that a folder named by itself counts: the script a host runs, the
        /// folder a program works in, the second program of a task. By its program alone his task `powershell.exe -File C:\ProgramData\MyScripts\backup.ps1`
        /// said nothing of MyScripts, which stood as nobody's, ticked, and would have gone (T223). A broken one starts nothing: what it names is as gone as it is.
        public var uses: [(name: String, program: String)] = []
        /// What a live one names that is not there now.
        public var mentions: [(name: String, program: String)] = []
        /// False when a part of it could not be read: that nothing uses a folder cannot be said then (T223).
        public var isWhole = true
        /// Whatever keeps a folder in use, by name.
        public var starters: [(name: String, program: String)] { live.map { ($0.name, $0.program) } + uses }
        public init(uses: [(name: String, program: String)] = [], isWhole: Bool = true) { self.uses = uses; self.isWhole = isWhole }
    }

    /// What `registrations` reads, so that a test can hand it a list Windows would not give.
    public struct Readers {
        var startup: () -> (items: [WinStartupItem], unread: [(source: WinStartupSource, why: Refusal)]) = { StartupItems.read() }
        var unlisted: () -> (commands: [(name: String, command: String)], isWhole: Bool) = { StartupItems.unlisted() }
        var background: (String) -> BackgroundItems.Read = { BackgroundItems.read(windowsFolder: $0, starts: true) }
        var drivers: () -> [(name: String, image: String)]? = { BackgroundItems.drivers() }
        public init() {}
    }

    /// Everything of `Registrations`, read now. `shortcuts`: also walk both Start menus (Uninstall apps walks them itself, T51).
    static func registrations(places: WinPlaces, shortcuts: Bool = true, readers: Readers = Readers()) -> Registrations {
        var out = Registrations(), seen = Set<String>(), named = Set<String>()
        /// - found: whether its program is there; - words: all it is registered with; - piece: what is removed when it is gone, nil for one that is never offered.
        func consider(_ name: String, _ program: String?, found there: Bool?, words: [String], piece: WinGonePiece?) {
            let missing = there == true ? nil : program.flatMap(missingDrive)
            // One that may be there, in a folder Steinra may not read, is in use like one that is; only the surely gone are leftovers, and those
            // on a drive that is not connected are shown with that reason (T223).
            let isLive = there == true || there == nil && missing == nil
            if isLive || missing != nil { use(name, words) }
            guard let program, let piece else { return }
            if isLive { out.live.append((name, program, piece)); return }
            guard WinGoneRules.isOfferedProgram(program, places: places), seen.insert(piece.id).inserted else { return }
            out.broken.append((name, WinGoneFound(piece: piece, driveMissing: missing)))
        }
        /// The longest reading of each path in the words that is there: the shorter ones are parts of its name.
        func use(_ name: String, _ words: [String]) {
            // A shortcut's file is mostly noise between zeros: only a piece long enough for a path with a sign of one is looked through.
            let texts = words.flatMap { $0.split(separator: "\0") }.filter { $0.utf16.count > 3 && $0.contains { ":/%$".contains($0) } }
            for readings in texts.flatMap({ WinStartup.paths(in: StartupItems.withVariables(String($0))) }) {
                // Most of what Windows starts lies in its own folder, which holds no leftover.
                guard let longest = readings.first, !WinUninstallRules.isInside(longest, places.windows), named.insert(longest.lowercased()).inserted else { continue }
                let real = readings.map(StartupItems.long)
                let there = real.lazy.map { (path: $0, found: StartupItems.look($0)) }.first { $0.found != false }
                switch there {
                case (let path, true?)?: out.uses.append((name, path + "\\"))
                case _?: out.uses += real.map { (name, $0 + "\\") }  // not to be told: every reading counts
                case nil: out.mentions += real.map { (name, $0 + "\\") }
                }
            }
        }
        let startup = readers.startup()
        // A Store app's start, or Steinra's own, uses no folder shown here.
        if startup.unread.contains(where: { $0.source != .storeApp && $0.source != .steinraTask }) { out.isWhole = false }
        for item in startup.items {
            switch item.source {
            case .userRun, .machineRun, .machineRun32:
                let key = item.source == .userRun ? #"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run"#  // not words: a registry key
                    : item.source == .machineRun ? #"HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\Run"#  // not words: a registry key
                    : #"HKEY_LOCAL_MACHINE\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"#  // not words: a registry key
                consider(item.name, item.program, found: item.fileFound, words: [item.command, quoted(item.program)],
                         piece: WinGonePiece(kind: .runValue, path: key, value: item.key, program: item.program))
            case .userFolder, .commonFolder:
                // A shortcut, or a script put there itself: what it says is read either way.
                let data = FileManager.default.contents(atPath: item.command)
                if data == nil { out.isWhole = false }
                consider(item.name, item.program, found: item.fileFound, words: StartupItems.texts(in: [UInt8](data ?? Data())),
                         piece: WinGonePiece(kind: .shortcut, path: item.command, program: item.program))
            case .storeApp, .steinraTask: continue
            }
        }
        let unlisted = readers.unlisted()
        if !unlisted.isWhole { out.isWhole = false }
        for (name, command) in unlisted.commands {
            let at = StartupItems.starts(command)
            consider(name, at?.program, found: at?.found, words: [command, quoted(at?.program)], piece: nil)
        }
        if shortcuts {
            let menu = startMenuShortcuts(places)
            if !menu.isWhole { out.isWhole = false }
            for (path, data) in menu.files {
                let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension, target = StartupItems.target(in: data, ofShortcut: path)
                consider(name, target, found: target.flatMap(StartupItems.look), words: StartupItems.texts(in: data),
                         piece: WinGonePiece(kind: .shortcut, path: path, program: target))
            }
        }
        let background = readers.background(places.windows)
        if !background.isWhole { out.isWhole = false }
        for item in background.items {
            // Microsoft's by its program's maker is also a task of his that runs PowerShell 7 or .NET with something of his own: never offered, and as much in use.
            let kind: WinGonePiece.Kind? = switch item.kind {
            case _ where item.isMicrosoft: nil
            case .task: WinGoneRules.isOfferedTask(item.key) ? .task : nil
            case .service: WinGoneRules.isSafeServiceName(item.key) && !item.isUserService ? .service : nil
            }
            let starts = item.starts, program = starts?.program ?? item.program
            consider(item.name, program, found: starts?.found, words: [starts?.words ?? "", quoted(program)],
                     piece: kind.map { WinGonePiece(kind: $0, path: item.key, program: program) })
        }
        if let drivers = readers.drivers() {
            for (name, image) in drivers {
                let line = WinBackground.commandLine(imagePath: image, windowsFolder: places.windows)
                guard line.dropFirst().hasPrefix(":"), !WinUninstallRules.isInside(line, places.windows) else { continue }  // "System32\drivers\x.sys"
                consider(name, line, found: StartupItems.look(line), words: [quoted(line)], piece: nil)
            }
        } else { out.isWhole = false }
        return out
    }

    /// One whole path as the words of a command line hold it.
    static func quoted(_ path: String?) -> String { path.map { "\"" + $0 + "\"" } ?? "" }

    /// Every `.lnk` in both Start menus with its bytes, never through a junction. `isWhole`: false when a folder there or a shortcut could not be read.
    static func startMenuShortcuts(_ places: WinPlaces) -> (files: [(path: String, data: [UInt8])], isWhole: Bool) {
        var out: [(path: String, data: [UInt8])] = [], isWhole = true
        for menu in places.startMenus {
            var stack = [menu]
            while let dir = stack.popLast() {
                var data = WIN32_FIND_DATAW()
                let handle = withWide(dir + "\\*") { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
                guard handle != INVALID_HANDLE_VALUE else {
                    if !DiskFolders.isGone(dir) { isWhole = false }
                    continue
                }
                repeat {
                    let name = DiskFolders.fileName(data)
                    guard name != ".", name != ".." else { continue }
                    let path = dir + "\\" + name
                    if data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 {
                        if data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0 { stack.append(path) }
                    } else if name.lowercased().hasSuffix(".lnk") {
                        if let data = FileManager.default.contents(atPath: path) { out.append((path, [UInt8](data))) } else { isWhole = false }
                    }
                } while FindNextFileW(handle, &data)
                if !DiskFolders.listedToTheEnd() { isWhole = false }
                FindClose(handle)
            }
        }
        return (out, isWhole)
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
            if name != ".", name != "..", a & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0, !DiskFolders.isLink(data) {
                out.append(name)
            }
        } while FindNextFileW(handle, &data)  // cut short: fewer are offered
        FindClose(handle)
        return out
    }

    /// The newest change to the folder or anything directly inside it (the Mac's rule: a file written deep in a cache
    /// leaves the folder's own date alone), whether a game's saves folder is directly inside, and whether Local History is, in it
    /// or in a product's folder of it (`JetBrains\PyCharm2026.2\LocalHistory`). `unread`: not everything in it was seen, so what was not found may be there.
    static func folderLook(_ path: String) -> (newest: Date?, saves: Bool, history: Bool, unread: Bool) {
        var newest: Date?, saves = false, history = DiskFolders.exists(path + "\\" + DiskRules.localHistory)
        func take(_ data: WIN32_FIND_DATAW) {
            let ticks = UInt64(data.ftLastWriteTime.dwHighDateTime) << 32 | UInt64(data.ftLastWriteTime.dwLowDateTime)
            guard ticks > 0 else { return }
            let date = Date(timeIntervalSince1970: Double(ticks) / 10_000_000 - 11_644_473_600)
            if newest.map({ date > $0 }) ?? true { newest = date }
        }
        var data = WIN32_FIND_DATAW()
        let top = withWide(path) { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
        guard top != INVALID_HANDLE_VALUE else { return (nil, false, false, true) }
        FindClose(top)
        take(data)
        let handle = withWide(path + "\\*") { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
        guard handle != INVALID_HANDLE_VALUE else { return (newest, false, history, true) }
        repeat {
            let name = DiskFolders.fileName(data)
            guard name != ".", name != ".." else { continue }
            take(data)
            guard data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 else { continue }
            if WinGoneRules.savesFolders.contains(name.lowercased()) { saves = true }
            if !history { history = DiskFolders.exists(path + "\\" + name + "\\" + DiskRules.localHistory) }
        } while FindNextFileW(handle, &data)
        let whole = DiskFolders.listedToTheEnd()
        FindClose(handle)
        return (newest, saves, history, !whole)
    }

    // MARK: - Removing

    public struct Failure: Sendable, Equatable { public var piece: WinGonePiece; public var why: Refusal }

    /// Removes the ticked pieces that need no administrator; returns what failed and what is left for the elevated copy
    /// (the pieces that need one, and a task Windows refused to the owner's own rights). Run on a worker thread.
    /// - owners: Windows' list as it is now: a folder or key whose program was installed since the scan is that program's
    ///   and stays, as the elevated copy already judged (T202, G1-6).
    /// - starts: what starts by itself now (`registrations`): a folder something of it uses stays, as in that copy. A portable program unzipped into it
    ///   while the page stood open went (T223).
    /// - asScanned: these are Leftovers' own rows: what its scan had ticked goes only while it would tick it still (`changedSince`), by either way. Not for a program
    ///   just uninstalled, whose folders were all written a moment ago.
    public static func removeOwn(_ pieces: [WinGonePiece], places: WinPlaces, asScanned: Bool = false, now: Date = Date(),
                                 owners readOwners: () -> WinGoneOwners = ownersNow,
                                 starts readStarts: (() -> Registrations)? = nil) -> (failures: [Failure], elevate: [WinGonePiece]) {
        var failures: [Failure] = [], elevate: [WinGonePiece] = []
        let restart = HeldFiles.restartDeletes()
        let owners = pieces.contains { $0.kind == .folder || $0.kind == .userKey } ? readOwners() : nil
        let starts = !pieces.contains { $0.kind == .folder && (asScanned && !$0.byHand || !WinGoneRules.needsAdmin($0, places: places)) } ? Registrations()
            : readStarts?() ?? registrations(places: places)
        let starters = starts.starters
        for piece in pieces {
            if asScanned, !piece.byHand, let why = changedSince(piece, owners: owners, mentions: starts.mentions, now: now) {
                failures.append(Failure(piece: piece, why: why))
                continue
            }
            if WinGoneRules.needsAdmin(piece, places: places) { elevate.append(piece); continue }
            if piece.kind == .folder || piece.kind == .userKey, let owners,
               let owner = WinGoneRules.owner(piece.path, owners: owners), owner.sure {
                failures.append(Failure(piece: piece, why: .stillInstalled(owner.app.isEmpty ? piece.path : owner.app)))
                continue
            }
            if piece.kind == .folder, let why = usedNow(piece, starters: starters, isWhole: starts.isWhole) {
                failures.append(Failure(piece: piece, why: why))
                continue
            }
            let why = remove(piece, places: places, restartDeletes: restart, now: now)
            if piece.kind == .task, why == .notPermitted { elevate.append(piece) }
            else if let why { failures.append(Failure(piece: piece, why: why)) }
        }
        return (failures, elevate)
    }

    /// Why the scan would not tick a folder or a key by itself any more. A sure owner alone was asked for: `Roaming\Adobe`, nobody's as he looked, went with the
    /// settings of the Reader he had installed while the page stood open, and a portable program unzipped into the folder went with it (T223).
    static func changedSince(_ piece: WinGonePiece, owners: WinGoneOwners?, mentions: [(name: String, program: String)], now: Date) -> Refusal? {
        guard piece.kind == .folder || piece.kind == .userKey else { return nil }
        if let owner = owners.flatMap({ WinGoneRules.owner(piece.path, owners: $0) }) { return .stillInstalled(owner.app.isEmpty ? piece.path : owner.app) }
        guard piece.kind == .folder, !DiskFolders.isGone(piece.path) else { return nil }
        if let by = mentions.first(where: { WinUninstallRules.isInside($0.program, piece.path) }) { return .stillInstalled(by.name) }
        let walk = InstalledApps.measure(piece.path), inside = folderLook(piece.path)
        let found = WinGoneFound(piece: piece, lastWritten: inside.newest, holdsPrograms: walk.programs, holdsSaves: inside.saves, holdsHistory: inside.history,
                                 unread: walk.unread || inside.unread)
        return WinGoneRules.groups(folders: [found], keys: [], registrations: [], vendors: [:], now: now).first?.tickedByDefault == true ? nil : .unsafeLabel
    }

    /// Programs in a folder keep it from being ticked on either page; asked again for one he did not tick himself (T223).
    static func holdsPrograms(_ piece: WinGonePiece) -> Refusal? {
        guard !piece.byHand else { return nil }
        let walk = InstalledApps.measure(piece.path)
        return walk.programs || walk.unread ? .unsafeLabel : nil
    }

    /// Why a folder may not go right now: something that starts by itself uses it, or that list could not be read whole since the look that ticked it - asked
    /// again it may be. His own tick (`byHand`) was put on a row that said what is not known.
    static func usedNow(_ piece: WinGonePiece, starters: [(name: String, program: String)], isWhole: Bool) -> Refusal? {
        if let user = starters.first(where: { WinUninstallRules.isInside($0.program, piece.path) }) { return .stillInstalled(user.name) }
        return isWhole || piece.byHand ? nil : .processesUnread
    }

    /// Who owns folders and keys by Windows' lists as they read now: every Uninstall entry, and this user's Store packages.
    public static func ownersNow() -> WinGoneOwners { owners(InstalledApps.registered()) }

    /// `but`: an entry left out by its id, the program whose own pieces are looked for.
    static func owners(_ registered: InstalledApps.Registered, but entry: WinInstalled? = nil) -> WinGoneOwners {
        let packages = Registry.subkeys(HKEY_CURRENT_USER, packagesKey)
        return WinGoneRules.owners(registered.all.filter { $0.id != entry?.id }, packages: packages ?? [],
                                   isWhole: registered.isWhole && packages != nil, long: StartupItems.long)
    }

    /// The elevated copy's work, trusting nothing it is told beyond what to look at; answers for every asked piece. T83
    /// first: a machine Uninstall key whose uninstaller is gone (its program then owns no folder), then folders and
    /// program keys no installed program owns, by Windows' list as this copy reads it. The rest only as T96's own scan
    /// offers them, run after those folders went (a task whose program was in one is gone now); one neither path takes
    /// answers why T83 refused it, else `gone`.
    public static func removeElevated(asked: [WinGonePiece], places: WinPlaces, now: Date = Date(), readers: Readers = Readers()) -> [(id: String, why: Refusal?)] {
        var out: [(id: String, why: Refusal?)] = [], answered = Set<String>()
        func answer(_ id: String, _ why: Refusal?) { if answered.insert(id).inserted { out.append((id, why)) } }
        let restart = HeldFiles.restartDeletes()
        for p in asked where p.kind == .machineKey && WinUninstallRules.isMachineUninstallKey(p.path) {
            guard InstalledApps.keyExists(p.path, root: HKEY_LOCAL_MACHINE), let values = Registry.values(HKEY_LOCAL_MACHINE, p.path) else {
                answer(p.id, InstalledApps.keyIsGone(p.path, root: HKEY_LOCAL_MACHINE) ? .gone : .notPermitted); continue
            }
            func text(_ n: String) -> String? {
                values.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.text.flatMap { $0.isEmpty ? nil : $0 }
            }
            let name = text("DisplayName") ?? String(p.path.split(separator: "\\").last ?? "")
            if let why = WinUninstallRules.uninstallKeyRefusal(uninstallCommand: text("UninstallString"), name: name,
                                                               exists: StartupItems.mayBeProgram) { answer(p.id, why); continue }
            answer(p.id, InstalledApps.removeKey(p.path, root: HKEY_LOCAL_MACHINE, hive: "HKEY_LOCAL_MACHINE", places: places, now: now))
        }
        let registered = InstalledApps.registered(), owners = Self.owners(registered)
        let others = registered.all.flatMap { WinUninstallRules.ownFolders($0, long: StartupItems.long) }
        let starts = registrations(places: places, readers: readers), starters = starts.starters
        var refused: [String: Refusal] = [:]
        for p in asked where !answered.contains(p.id) {
            switch p.kind {
            case .folder:
                guard let real = DiskFolders.finalPath(p.path) else { answer(p.id, DiskFolders.unreached(p.path)); continue }
                if let why = WinUninstallRules.elevatedFolderRefusal(p.path, resolved: real, places: places, others: others,
                                                                    owners: owners, live: starters) { refused[p.id] = why; continue }
                answer(p.id, usedNow(p, starters: starters, isWhole: starts.isWhole) ?? holdsPrograms(p) ?? recycleFolder(p.path, restartDeletes: restart))
            case .machineKey:
                if let why = WinUninstallRules.programKeyRefusal(p.path, owners: owners) { refused[p.id] = why; continue }
                guard InstalledApps.keyExists(p.path, root: HKEY_LOCAL_MACHINE) else { answer(p.id, .gone); continue }
                answer(p.id, InstalledApps.removeKey(p.path, root: HKEY_LOCAL_MACHINE, hive: "HKEY_LOCAL_MACHINE", places: places, now: now))
            case .userKey, .runValue, .shortcut, .task, .service: continue
            }
        }
        let left = Set(asked.map(\.id)).subtracting(answered)
        guard !left.isEmpty else { return out }
        let byHand = Set(asked.filter(\.byHand).map(\.id)), scan = look(places: places, now: now, readers: readers)
        for found in WinGoneRules.confirmed(asked: left, byHand: byHand, scan: scan.groups) {
            if found.piece.kind == .folder, !scan.starts.isWhole, !byHand.contains(found.id) { answer(found.id, .processesUnread); continue }
            answer(found.id, remove(found.piece, places: places, restartDeletes: restart, now: now))
        }
        for p in asked where !answered.contains(p.id) { answer(p.id, refused[p.id] ?? notOffered(p, groups: scan.groups, live: scan.starts.live)) }
        return out
    }

    /// Why a piece this copy's own scan does not offer stays: its program is back, its group is in use now, a rule keeps it - "no longer there"
    /// was said of all of them (T223) - or it is gone.
    static func notOffered(_ piece: WinGonePiece, groups: [WinGoneGroup], live: [(name: String, program: String, piece: WinGonePiece)]) -> Refusal {
        if let back = live.first(where: { $0.piece.id == piece.id }) { return .stillInstalled(back.name) }
        switch groups.first(where: { g in g.pieces.contains { $0.id == piece.id } })?.reason {
        case .running(let programs)?: return .held(WinPieceHold(restartDeletes: 0, openIn: programs))
        case .started(let by)?: return .stillInstalled(by)
        default: return isThere(piece) ? .unsafeLabel : .gone
        }
    }

    static func isThere(_ p: WinGonePiece) -> Bool {
        switch p.kind {
        case .folder, .shortcut: return !DiskFolders.isGone(p.path)
        case .userKey: return !InstalledApps.keyIsGone(p.path, root: HKEY_CURRENT_USER)
        case .machineKey: return !InstalledApps.keyIsGone(p.path, root: HKEY_LOCAL_MACHINE)
        case .task: return StartupItems.taskIsListed(p.path)
        case .service: return !InstalledApps.keyIsGone(#"SYSTEM\CurrentControlSet\Services\"# + p.path, root: HKEY_LOCAL_MACHINE)  // not words: a registry key
        case .runValue:
            let parts = p.path.split(separator: "\\", maxSplits: 1).map(String.init)
            guard parts.count == 2, let name = p.value?.lowercased() else { return false }
            let root = parts[0].uppercased() == "HKEY_CURRENT_USER" ? HKEY_CURRENT_USER : HKEY_LOCAL_MACHINE
            return Registry.values(root, parts[1])?.contains { $0.name.lowercased() == name } ?? true
        }
    }

    /// One piece, checked again by its kind's rule right before it goes.
    static func remove(_ piece: WinGonePiece, places: WinPlaces, restartDeletes: [String], now: Date) -> Refusal? {
        switch piece.kind {
        case .folder:
            guard WinGoneRules.mayOffer(piece.path, places: places) else { return .unsafeLabel }
            guard let real = DiskFolders.finalPath(piece.path) else { return DiskFolders.unreached(piece.path) }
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
            guard piece.path.lowercased().hasSuffix(".lnk"), WinDiskRules.isPlainPath(piece.path), stillGoneRefusal(piece, places) == nil else { return .unsafeLabel }
            guard StartupItems.exists(piece.path) else { return .gone }
            let target = StartupItems.target(ofShortcut: piece.path)
            if let why = startsNowRefusal(target, found: target.flatMap(StartupItems.look), places) { return why }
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

    /// Why a registration may not go now, by the program the owner was shown: it is not one Steinra may offer, or it is there again.
    static func stillGoneRefusal(_ piece: WinGonePiece, _ places: WinPlaces) -> Refusal? {
        startsNowRefusal(piece.program, found: piece.program.flatMap { found($0, kind: piece.kind) }, places)
    }

    /// Whether what a registration starts is there, surely gone or not to be told (nil). A shortcut names a file or a folder; a startup entry, a
    /// task or a service a program, which Windows also finds without its ending.
    static func found(_ program: String, kind: WinGonePiece.Kind) -> Bool? {
        kind == .shortcut ? StartupItems.look(program) : WinStartup.located(program, look: StartupItems.look, search: { _ in nil }).found
    }

    /// The program's drive when it is not connected (`E:`).
    static func missingDrive(_ program: String) -> String? {
        WinGoneRules.drive(program).flatMap { StartupItems.exists($0 + "\\") ? nil : $0 }
    }

    /// Judged again on what the registration starts as it reads right before it goes (`program` nil when that cannot be read), the whole of it as the scan
    /// reads it: a value, task or shortcut re-pointed since the look at a program that is there is that program's, and never goes for the gone one the owner
    /// was shown. Named by its file, as the row's reason read before.
    static func startsNowRefusal(_ program: String?, found: Bool?, _ places: WinPlaces) -> Refusal? {
        guard let program, WinGoneRules.isOfferedProgram(program, places: places) else { return .unsafeLabel }
        return found == false || found == nil && missingDrive(program) != nil ? nil : .stillInstalled((program as NSString).lastPathComponent)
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
        let at = WinGoneRules.runCommand(type: type, bytes: data, expand: Registry.expanded).flatMap(StartupItems.starts)
        if let why = startsNowRefusal(at?.program, found: at?.found, places) { return why }
        guard let copy = WinRegFile.text([WinRegFile.Key(path: piece.path, values: [WinRegFile.Value(name: name, type: type, bytes: data)])]) else { return .notPermitted }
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
        switch BackgroundItems.taskXML(piece.path) {
        case .failure(let why): return why
        // One Windows will not show to the owner's own rights goes to the elevated copy.
        case .success(.none): return StartupItems.taskIsListed(piece.path) ? .notPermitted : .gone
        case .success(.some(let xml)):
            let at = BackgroundItems.starts(taskXML: xml, windowsFolder: places.windows)
            if let why = startsNowRefusal(at.program, found: at.found, places) { return why }
            // In the one encoding schtasks /Create /XML reads back (WinTaskFile).
            if let why = InstalledApps.saveCopy(WinTaskFile.bytes(xml), named: piece.path, ext: "xml", places: places, now: now) { return why }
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
        guard InstalledApps.collect(key, root: HKEY_LOCAL_MACHINE, hive: "HKEY_LOCAL_MACHINE", into: &keys), let copy = WinRegFile.text(keys) else {
            return InstalledApps.keyIsGone(key, root: HKEY_LOCAL_MACHINE) ? .gone : .notPermitted
        }
        let at = BackgroundItems.startsNow(service: piece.path, windowsFolder: places.windows)
        if let why = startsNowRefusal(at.program, found: at.found, places) { return why }
        guard let manager = OpenSCManagerW(nil, nil, DWORD(SC_MANAGER_CONNECT)) else { return .notPermitted }
        defer { CloseServiceHandle(manager) }
        // DELETE (0x10000) | SERVICE_QUERY_STATUS
        guard let service = withWide(piece.path, { OpenServiceW(manager, $0, DWORD(0x10000) | DWORD(SERVICE_QUERY_STATUS)) }) else {
            return GetLastError() == DWORD(ERROR_ACCESS_DENIED) ? .notPermitted : .gone
        }
        defer { CloseServiceHandle(service) }
        var status = SERVICE_STATUS()
        guard QueryServiceStatus(service, &status), status.dwCurrentState == DWORD(SERVICE_STOPPED) else { return .notPermitted }
        if let why = InstalledApps.saveCopy(WinRegFile.fileBytes(copy), named: piece.path, ext: "reg", places: places, now: now) { return why }
        return DeleteService(service) ? nil : .systemCode(Int(GetLastError()))
    }
}
