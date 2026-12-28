import Foundation
import PulseCore
import WinSDK

/// T176 (the Mac's T129, T134, T135): Clean up disk's later kinds on Windows - the crash folders of each engine version,
/// Android emulator system images, and the engine versions the Epic Games Launcher installed with their removal. Kept
/// out of DiskFolders.swift, which holds the first kinds' walk and the mover. Nothing here decides what may go:
/// `WinDiskRules` does.
extension DiskFolders {
    /// One cache root a section reads, and the tool that names its row (developer tool caches only).
    struct CacheRoot: Equatable { var path: String; var tool: String? }

    /// The roots of a section read as one cache each. Unreal's crash reports add each engine version's crash folder,
    /// found on the disk (`5.5\Saved\Crashes`; under `Common` or a version never crashed the folder is simply absent).
    static func cacheRoots(_ category: WinDiskCategory, _ places: Places) -> [CacheRoot] {
        if category == .devCaches {
            return WinDiskRules.devCacheRoots(local: places.local, home: places.home, programData: places.programData)
                .map { CacheRoot(path: $0.path, tool: $0.tool) }
        }
        var roots = WinDiskRules.roots(local: places.local, home: places.home, programData: places.programData)
            .filter { $0.category == category }.map { CacheRoot(path: $0.path, tool: nil) }
        if category == .crashReports {
            let data = WinDiskRules.unrealData(local: places.local)
            let versions = (children(of: data) ?? []).filter(\.isFolder)
            roots = versions.compactMap { WinDiskRules.engineCrashes(of: $0.path, local: places.local) }
                .map { CacheRoot(path: $0, tool: nil) } + roots
        }
        return roots
    }

    /// Whether a daemon of Gradle's runs now; nil when Windows gave no list, or runs a `java` it does not let be looked into.
    public static func gradleRuns() -> Bool? {
        var closed: [WinProcess] = []
        return WorkProbe.read(closed: { closed.append($0) }).flatMap { list in gradleRuns(javas: (list + closed).filter(BuildDaemons.isJava).map { WorkProbe.arguments($0.pid) }) }
    }

    /// - javas: the arguments of each `java` that runs; nil where Windows does not give them.
    static func gradleRuns(javas: [[String]?]) -> Bool? {
        if javas.contains(where: { $0.flatMap { BuildHelpers.tool(arguments: $0) } == "Gradle" }) { return true }  // not words: a product's name
        return javas.contains { $0 == nil } ? nil : false
    }

    /// What Gradle left in its temporary folder, in one row that goes as one folder (`WinDiskRules.gradleTemp`); nil while it is little.
    static func gradleTemp(_ places: Places, now: Date, runs: () -> Bool?) -> WinDiskItem? {
        let root = WinDiskRules.gradleTemp(home: places.home)
        guard isFolderPath(root), case let walk = measure(root, isFolder: true), walk.unread || walk.bytes >= DiskRules.libraryCacheMinimumBytes else { return nil }
        let works = runs(), last = WinDiskRules.lastChange(walk.newest, unread: walk.unread, now: now)
        let use = DiskUse(works == true ? .running("Gradle") : last.map(DiskUseFact.used), now: now)  // not words: a product's name
        return WinDiskItem(category: .devCaches, label: .plain("Gradle · " + shown(root, places)), paths: [root], bytes: walk.unread ? nil : walk.bytes,  // not words: a product's name
                           ticked: works != nil && WinDiskRules.ticked(.devCaches, use: use) && isItself(root), use: use)
    }

    // MARK: what killed Android emulators leave

    /// Whether a program has this file open, asked for with the right to delete it and standing in nobody's way: Windows refuses it while one that shares no such right holds the file, as an
    /// emulator holds its disks. What it does not answer counts as open.
    static func isOpen(_ path: String) -> Bool {
        let handle = withWide(path) {
            CreateFileW($0, 0x0001_0000, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil)  // DELETE
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return true }
        CloseHandle(handle)
        return false
    }

    /// The files no program has open in the emulators' temporary folder (`WinDiskRules.emulatorTemp`), in one row; the others are a running emulator's disk. nil while it is little.
    static func emulatorTemp(_ places: Places, now: Date) -> WinDiskItem? {
        let root = WinDiskRules.emulatorTemp(local: places.local)
        guard isItself(root), let all = children(of: root) else { return nil }
        let left = all.filter { !$0.isFolder && !$0.isLink && !isOpen($0.path) }, walks = left.map { measure($0.path, isFolder: false) }
        let bytes = walks.reduce(UInt64(0)) { $0 + $1.bytes }
        guard bytes >= DiskRules.libraryCacheMinimumBytes else { return nil }
        let use = DiskUse(walks.compactMap(\.newest).max().map(DiskUseFact.used), now: now)
        return WinDiskItem(category: .devCaches, label: .plain("Android Emulator · " + shown(root, places)), paths: left.map(\.path), bytes: bytes,  // not words: the tool's name
                           ticked: WinDiskRules.ticked(.devCaches, use: use), use: use)
    }

    // MARK: Android emulator system images

    /// One row per image folder (`system-images\<api>\<tag>\<abi>`), in use while an emulator's `config.ini` names it
    /// (the Mac's `androidImages`). No SDK at its default place: nothing to offer.
    static func androidImages(_ places: Places, now: Date) -> WinDiskGroup {
        let base = WinDiskRules.androidSystemImages(local: places.local)
        guard let images = imageFolders(places) else {
            return WinDiskGroup(category: .androidImages, items: [], note: exists(base) ? .folderUnread : .nothingCached)
        }
        guard !images.isEmpty else { return WinDiskGroup(category: .androidImages, items: [], note: .nothingCached) }
        let fact = imageFacts(places, images)
        let items = images.map { image -> WinDiskItem in
            let use = DiskUse(fact(image), now: now)
            let w = measure(image, isFolder: true)
            let label = image.dropFirst(base.count + 1).split(separator: "\\").joined(separator: " · ")
            return WinDiskItem(category: .androidImages, label: .plain(label), paths: [image], bytes: w.unread ? nil : w.bytes,
                               ticked: WinDiskRules.ticked(.androidImages, use: use), use: use)
        }
        return WinDiskGroup(category: .androidImages, items: WinDiskRules.ordered(items))
    }

    /// Every image there is; nil when their folder is not there or cannot be listed.
    static func imageFolders(_ places: Places) -> [String]? {
        guard let apis = children(of: WinDiskRules.androidSystemImages(local: places.local)) else { return nil }
        return apis.filter(\.isFolder).flatMap { api in
            (children(of: api.path) ?? []).filter(\.isFolder).flatMap { tag in (children(of: tag.path) ?? []).filter(\.isFolder).map(\.path) }
        }
    }

    /// What the emulators say of each of these images now; the scan and the move ask the same (T223, B4).
    static func imageFacts(_ places: Places, _ images: [String]) -> (String) -> DiskUseFact? {
        let users = imageUsers(places)
        // An emulator of an image that is none of these names it in a way not known here: any of them may be the one (the Mac's T206).
        let allRead = avds(places).allRead && users.keys.allSatisfy(Set(images.map { $0.lowercased() }).contains)
        return { WinDiskRules.imageFact($0, users: users, allRead: allRead) }
    }

    /// The images' users now (`WinDiskRules.imageUsers`).
    static func imageUsers(_ places: Places) -> [String: [String]] {
        WinDiskRules.imageUsers(sdk: (WinDiskRules.androidSystemImages(local: places.local) as NSString).deletingLastPathComponent,
                                emulators: avds(places).emulators)
    }

    /// The `.ini` of every emulator, in every place the emulator looks for one (`WinDiskRules.androidFolders`).
    /// - isWhole: false when a place that is there, or may be, could not be read. - isAnywhere: one place at least was.
    static func emulatorInis(_ places: Places) -> (paths: [String], bases: [String], isWhole: Bool, isAnywhere: Bool) {
        let android = WinDiskRules.androidFolders(home: places.home, variables: places.androidVariables)
        var paths: [String] = [], seen = Set<String>()
        var isWhole = !android.isElsewhere && !android.named.contains { children(of: $0) == nil }
        for folder in android.avds {
            guard let entries = children(of: folder) else {
                if StartupItems.look(folder) != false || isBehindADeadLink(folder) { isWhole = false }
                continue
            }
            guard seen.insert((finalPath(folder) ?? folder).lowercased()).inserted else { continue }
            paths += entries.filter { !$0.isFolder && $0.name.lowercased().hasSuffix(".ini") && !isExplorersOwn($0) }.map(\.path)
        }
        return (paths, android.bases, isWhole, !seen.isEmpty)
    }

    /// Explorer's `desktop.ini` about a folder counted as an emulator nobody can read, and no image was "not used" beside one (T257). An emulator may be named so: its
    /// file names a folder, and what cannot be read may.
    static func isExplorersOwn(_ ini: Child) -> Bool {
        ini.name.lowercased() == "desktop.ini" && iniText(ini.path).map { WinDiskRules.avdFolders(ini: $0, bases: ["C:"]).isEmpty } ?? false
    }

    /// An `.ini`'s text: UTF-8, or Windows' own code page as an older Android Studio wrote it; nil when it cannot be read.
    static func iniText(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        if let text = String(data: data, encoding: .utf8) { return text }
        return data.withUnsafeBytes { raw -> String? in
            let bytes = raw.bindMemory(to: CChar.self)
            let length = MultiByteToWideChar(UINT(CP_ACP), 0, bytes.baseAddress, Int32(bytes.count), nil, 0)
            guard length > 0 else { return nil }
            var units = [WCHAR](repeating: 0, count: Int(length))
            _ = MultiByteToWideChar(UINT(CP_ACP), 0, bytes.baseAddress, Int32(bytes.count), &units, length)
            return String(decoding: units, as: UTF16.self)
        }
    }

    /// The emulators (AVDs): each one's name and the image its config runs, and whether every one was read. Without any folder
    /// of theirs nothing is known: a variable set in one terminal alone may have put them elsewhere, and every image in use was ticked as used by none (T211). The old
    /// folder left behind empty said the same of emulators that `ANDROID_AVD_HOME` had moved (T254).
    static func avds(_ places: Places) -> (emulators: [(name: String, image: String)], allRead: Bool) {
        let inis = emulatorInis(places)
        guard inis.isAnywhere else { return ([], false) }
        var found: [(name: String, image: String)] = [], allRead = inis.isWhole
        for ini in inis.paths {
            guard let folder = avdFolder(ini, bases: inis.bases), !WinDiskRules.isOutOfReach(folder, exists: exists),
                  let config = iniText(folder + "\\config.ini"),
                  let image = WinDiskRules.avdImage(config: config) else { allRead = false; continue }
            let name = DiskRules.iniValue("avd.ini.displayname", in: config)
                ?? DiskRules.avdName(((ini as NSString).lastPathComponent as NSString).deletingPathExtension)
            found.append((name, image))
        }
        return (found, allRead)
    }

    // MARK: Android emulators

    /// T179 (the Mac's T140): one row per emulator whose folder lies in `%USERPROFILE%\.android\avd`, Android Studio's
    /// place. In use while it runs; otherwise dated by its last start - every start rewrites `emu-launch-params.txt` and
    /// `hardware-qemu.ini` (measured on the Mac) - or, never started, by when it was made. `processes`: the emulator
    /// processes and their arguments; nil when Windows gave no list, so no row is called unused.
    static func androidEmulators(_ places: Places, processes: [AIModels.RunningCommand]?, now: Date) -> WinDiskGroup {
        let dir = WinDiskRules.androidAVDs(home: places.home)
        guard let entries = children(of: dir) else {
            return WinDiskGroup(category: .androidEmulators, items: [], note: exists(dir) ? .folderUnread : .noEmulators)
        }
        let folders = entries.filter { $0.isFolder && WinDiskRules.avdPaths($0.path, home: places.home) != nil }
        guard !folders.isEmpty else { return WinDiskGroup(category: .androidEmulators, items: [], note: .noEmulators) }
        let items = folders.map { avd -> WinDiskItem in
            let ini = WinDiskRules.avdPaths(avd.path, home: places.home)!.ini
            let id = String(avd.name.dropLast(4))
            let config = iniText(avd.path + "\\config.ini") ?? ""
            let name = DiskRules.iniValue("avd.ini.displayname", in: config) ?? DiskRules.avdName(id)
            let fact: DiskUseFact?
            if let processes {
                if processes.contains(where: { WinDiskRules.runsEmulator(id, args: $0.args) }) {
                    fact = .running("Android Emulator")  // not words: the tool's name
                } else if let open = openIn(avd.path) {
                    // Its own open files tell too, as on the Mac (80a77d1b): which one an emulator started as administrator runs, no list says (T254). By the name of who
                    // holds it, for a backup is no emulator; without a name nobody knows (T257).
                    fact = open.openIn.first.map(DiskUseFact.running)
                } else if processes.contains(where: \.args.isEmpty) {
                    fact = nil  // it may be this one
                } else if let last = ["emu-launch-params.txt", "hardware-qemu.ini"]
                            .compactMap({ name in exists(avd.path + "\\" + name) ? measure(avd.path + "\\" + name, isFolder: false).newest : nil }).max() {
                    fact = .started(last)
                } else {
                    fact = created(avd.path).map(DiskUseFact.neverStarted)
                }
            } else {
                fact = nil
            }
            let use = DiskUse(fact, now: now)
            let paths = [avd.path] + (names(ini, avd.path, places) ? [ini] : [])
            let walks = paths.enumerated().map { measure($1, isFolder: $0 == 0) }
            return WinDiskItem(category: .androidEmulators, label: .plain(name), paths: paths,
                               bytes: walks.contains(where: \.unread) ? nil : walks.reduce(0) { $0 + $1.bytes },
                               ticked: WinDiskRules.ticked(.androidEmulators, use: use), use: use)
        }
        return WinDiskGroup(category: .androidEmulators, items: WinDiskRules.ordered(items))
    }

    /// Who has a file of the folder open: the first such file's; nil when none is.
    static func openIn(_ folder: String) -> WinPieceHold? {
        AIModelFolders.below(folder).files.lazy.compactMap { if case .held(let open)? = held([$0]) { open } else { nil } }.first
    }

    /// Whether an emulator's `.ini` is there and names this folder. He may have moved the emulator to another drive and left its old folder: the `.ini` is the
    /// living one's then, and went for good with the leftover (T223, B17). Named through a link it is the same folder: the `.ini` left behind made every image
    /// "not known" from then on (T251).
    static func names(_ ini: String, _ folder: String, _ places: Places) -> Bool {
        guard let named = avdFolder(ini, bases: WinDiskRules.androidFolders(home: places.home, variables: places.androidVariables).bases) else { return false }
        if named.lowercased() == folder.lowercased() { return true }
        guard !WinDiskRules.isOutOfReach(named, exists: exists), let real = finalPath(named) else { return false }
        return real.lowercased() == finalPath(folder)?.lowercased()
    }

    /// The folder an `.ini` names, as the emulator reads it (tried by the Mac with a real one, T242): the whole path, and where surely nothing stands there, his user
    /// folder having been renamed, the one beside `.android`. Read by the whole path alone, the emulator went for good without its `.ini` (T251).
    /// - bases: `WinDiskRules.AndroidFolders.bases`. nil when it cannot be read or names no folder.
    static func avdFolder(_ ini: String, bases: [String]) -> String? {
        let named = WinDiskRules.avdFolders(ini: iniText(ini) ?? "", bases: bases)
        return named.first { WinDiskRules.isOutOfReach($0, exists: exists) || isFolderPath($0) || isBehindADeadLink($0) } ?? named.first
    }

    /// Whether the way to a path ends at a link whose own place cannot be reached: what lies behind it may well be there, on a drive that is out.
    static func isBehindADeadLink(_ path: String) -> Bool {
        var folder = path
        while !exists(folder) {
            guard folder.count > 3, let cut = folder.lastIndex(of: "\\") else { return false }
            folder = String(folder[..<cut])
        }
        return finalPath(folder) == nil
    }

    /// Each emulator there is, its folder and its `.ini` by all their names, wherever he moved it.
    /// - isWhole: false when a place of theirs or an `.ini` could not be read, or leads nowhere: another emulator may lie anywhere, and was dropped without a word (T254).
    static func emulatorFolders(_ places: Places) -> (all: [EmulatorPlaces], isWhole: Bool) {
        let inis = emulatorInis(places)
        var all: [EmulatorPlaces] = [], isWhole = inis.isWhole
        for ini in inis.paths {
            let folder = avdFolder(ini, bases: inis.bases)
            // Nothing stands where it points: an `.ini` of another code page, read wrong, or a folder he moved by hand.
            if folder.map({ !WinDiskRules.isOutOfReach($0, exists: exists) && StartupItems.look($0) == false }) ?? true { isWhole = false }
            all.append(EmulatorPlaces(id: ((ini as NSString).lastPathComponent as NSString).deletingPathExtension, folder: folder, ini: ini,
                                      folders: everyName(of: folder.map { [$0] } ?? [], home: places.home), inis: everyName(of: [ini], home: places.home)))
        }
        return (all, isWhole)
    }

    /// Where one emulator lies.
    struct EmulatorPlaces {
        var id: String
        /// The folder as its `.ini` names it, nil when that cannot be read; and the `.ini`.
        var folder: String?, ini: String
        /// The two by all their names.
        var folders: [String], inis: [String]
        var places: [String] { folders + inis }

        /// Whether `names`, one path by its names, hold its `.ini` while its folder stands somewhere else, or may: the folder the `.ini` names, and the one of its own name
        /// beside it, for an `.ini` can be read wrong. Without its `.ini` nothing says any more which image it runs, and the next scan ticked that one (T257).
        /// - Returns: that folder's names; none where nothing is left behind.
        func leftBehind(by names: [String]) -> [String] {
            func meets(_ place: String) -> Bool { names.contains { WinOwnFolders.meet($0, place) } }
            guard inis.contains(where: meets) else { return [] }
            if let folder, !folders.contains(where: meets), mayStand(folder) { return folders }
            let beside = inis.map { ($0 as NSString).deletingPathExtension + ".avd" }
            return !beside.contains(where: meets) && beside.contains(where: mayStand) ? beside : []
        }
    }

    /// Anything but surely gone. A server is not asked.
    static func mayStand(_ path: String) -> Bool { WinDiskRules.isOutOfReach(path, exists: exists) || StartupItems.look(path) != false || isBehindADeadLink(path) }

    /// The emulator processes and their arguments, read for a scan or a removal: only paths that may be an emulator
    /// have their command lines read (`WinDiskRules.mayBeEmulator`); nil when Windows gave no list. A process whose
    /// command line cannot be read has none: which emulator it runs nobody can say, and none is called unused or goes (T251). One started as administrator
    /// has no path either and was in no list: it is known by its name (T254).
    public static func emulatorProcesses() -> [AIModels.RunningCommand]? {
        guard let read = WorkProbe.read(), let listed = ProcessList.read() else { return nil }
        guard let mine = ofThisSession(listed) else { return nil }
        return emulatorProcesses(read, mine, arguments: WorkProbe.arguments)
    }

    /// By the system's own list: `ProcessIdToSessionId` opens the process, and one started as administrator refuses, the very one looked for (T257).
    static func ofThisSession(_ listed: [ProcessList.Entry]) -> [ProcessList.Entry]? {
        guard let mine = WorkProbe.links().map({ Set($0.map(\.pid)) }) else { return nil }
        return listed.filter { mine.contains(Int32(bitPattern: $0.pid)) }
    }

    /// - listed: the processes of this sign-in session by their names, those too that Windows gives no path of.
    static func emulatorProcesses(_ read: [WinProcess], _ listed: [ProcessList.Entry], arguments: (Int32) -> [String]?) -> [AIModels.RunningCommand] {
        let known = Set(read.map(\.pid))
        return read.filter { WinDiskRules.mayBeEmulator($0.path) }.map { AIModels.RunningCommand(path: $0.path, args: arguments($0.pid) ?? []) }
            + listed.filter { !known.contains(Int32(bitPattern: $0.pid)) && WinDiskRules.isNamedLikeAnEmulator($0.name) }.map { AIModels.RunningCommand(path: $0.name, args: []) }
    }

    /// Deletes an emulator's folder, then the `.ini` that lists it, for good. Asked again right before: both must still
    /// be that emulator's two paths, the folder must be no link or junction, and no process may run it - an unread
    /// process list refuses, as a running emulator does. And no file of it may be open, asked of each before the first one goes: whatever the list said, a running one
    /// was left torn, its disk image there and the rest gone for good (T251).
    /// - went: how many of its two paths went, one torn halfway included. Its folder gone for good and only the `.ini` left read "Not
    ///   removed", with nothing freed (T213).
    static func removeEmulator(_ item: WinDiskItem, _ places: Places, processes: () -> [AIModels.RunningCommand]?,
                               delete: (String) -> Refusal? = deleteForGood) -> (problem: DiskProblem?, went: Int) {
        guard let folder = item.paths.first, let (avd, ini) = WinDiskRules.avdPaths(folder, home: places.home),
              item.paths == [avd] || item.paths == [avd, ini] else { return (.outsideTheSafeFolders(item.paths.first ?? ""), 0) }
        if isGone(avd) && !exists(ini) { return (nil, 0) }
        if item.paths.count == 2, exists(ini), !names(ini, avd, places) { return (.touchedSinceTheScan(ini), 0) }
        if !isGone(avd) {
            guard let real = finalPath(avd), real.lowercased() == avd.lowercased(),
                  withWide(avd, { GetFileAttributesW($0) }) & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0 else {
                return (.outsideTheSafeFolders(avd), 0)
            }
        }
        // All of it is listed before the question who runs, for that walk takes time; a folder of it that cannot be listed may hold what is open (T254).
        guard let pieces = everything(of: avd) else { return (.refused(.notPermitted), 0) }
        guard let running = processes() else { return (.refused(.processesUnread), 0) }
        // One that shows no command line may be this one. "Windows did not say which programs are running" was untrue of it, and trying again no help: closing it is (T254).
        if running.contains(where: { $0.args.isEmpty || WinDiskRules.runsEmulator(String((avd as NSString).lastPathComponent.dropLast(4)), args: $0.args) }) {
            return (.refused(.appRunning("Android Emulator")), 0)  // not words: the tool's name
        }
        if let held = held(pieces + item.paths.dropFirst()) { return (.refused(held), 0) }
        var went = 0
        for path in item.paths where !isGone(path) {
            let before = measure(path, isFolder: isFolderPath(path)).bytes
            if let refusal = delete(path) {
                let torn = isGone(path) || measure(path, isFolder: isFolderPath(path)).bytes < before
                return (.refused(refusal), went + (torn ? 1 : 0))
            }
            went += 1
        }
        return (nil, went)
    }

    /// One path deleted for good through the shell, as Shift+Delete does: no Recycle Bin, and a link inside a folder is
    /// removed as a link, never followed. The page has asked twice already.
    static func deleteForGood(_ path: String) -> Refusal? {
        var from = Array(path.utf16) + [0, 0]
        return from.withUnsafeMutableBufferPointer { buffer -> Refusal? in
            var op = SHFILEOPSTRUCTW()
            op.wFunc = UINT(FO_DELETE)
            op.pFrom = UnsafePointer(buffer.baseAddress)
            op.fFlags = FILEOP_FLAGS(FOF_NOCONFIRMATION | FOF_NOERRORUI | FOF_SILENT)
            let code = SHFileOperationW(&op)
            if op.fAnyOperationsAborted.boolValue { return .cancelled }
            return code == 0 ? nil : .systemCode(Int(code))
        }
    }

    /// When a folder was made; nil when Windows keeps no time for it.
    static func created(_ path: String) -> Date? {
        var data = WIN32_FIND_DATAW()
        let handle = withWide(path) { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
        guard handle != INVALID_HANDLE_VALUE else { return nil }
        FindClose(handle)
        return date(data.ftCreationTime)
    }

    // MARK: Unreal Engine versions

    /// One row per engine version in the Launcher's list whose folder exists. In use while a program runs from it or a
    /// project names it; otherwise dated by the last write to Unreal's own data folder for that version. `programPaths`
    /// nil = Windows gave no process list: an engine no project names is then unknown, never unused (the Mac's T123).
    static func unrealEngines(_ places: Places, programPaths: [String]?, now: Date) -> WinDiskGroup {
        guard let programData = places.programData,
              let data = FileManager.default.contents(atPath: WinDiskRules.launcherInstalled(programData: programData)) else {
            return WinDiskGroup(category: .unrealEngines, items: [], note: .nothingCached)
        }
        let installs = WinDiskRules.engineInstalls(launcherJSON: data, home: places.home).filter { isEngine($0.location, personal: places.personal) }
        guard !installs.isEmpty else { return WinDiskGroup(category: .unrealEngines, items: [], note: .nothingCached) }
        let projects = unrealProjects(places)
        let items = installs.map { e -> WinDiskItem in
            let (users, isKnown) = engineUse(e.version, projects)
            let fact: DiskUseFact?
            if let holder = programPaths?.first(where: { WinDiskRules.runsFrom(e.location, programPath: $0) }) {
                fact = .running(plainName(holder))
            } else if !users.isEmpty {
                fact = .projectsUseIt(users)
            } else if programPaths == nil || !isKnown {
                fact = nil
            } else {
                let data = measure(WinDiskRules.unrealData(local: places.local) + "\\" + e.version, isFolder: true)
                fact = WinDiskRules.lastChange(data.newest, unread: data.unread, now: now).map(DiskUseFact.used)
            }
            let use = DiskUse(fact, now: now)
            let w = measure(e.location, isFolder: true)
            return WinDiskItem(category: .unrealEngines, label: .plain("Unreal Engine " + e.version),  // not words: a product's name
                               paths: [e.location], bytes: w.unread ? nil : w.bytes,
                               ticked: WinDiskRules.ticked(.unrealEngines, use: use), use: use)
        }
        return WinDiskGroup(category: .unrealEngines, items: WinDiskRules.ordered(items))
    }

    /// The projects of an engine version, and whether that is all there is to say: one that lies on a drive that is not connected may need it too. The scan and
    /// the move ask the same (T223, B4).
    static func engineUse(_ version: String, _ projects: (found: [(name: String, version: String)], unread: Set<String>, isWhole: Bool)) -> (users: [String], isKnown: Bool) {
        let users = Set(projects.found.filter { $0.version == version }.map(\.name)).sorted()
        return (users, !users.isEmpty || projects.isWhole && !projects.unread.contains(version))
    }

    /// A folder the Launcher's list names that is an engine: it holds the engine's own `engineMarker` and is reached by
    /// its own path, not through a junction (T202, G2-2: the list is a file any program running as the owner can write).
    /// - personal: the owner's Documents and the like where Windows keeps them now, maybe on another drive
    ///   (`Places.personal`): none of them, nor a folder above one, is an engine (T210, the Mac's 3a66182a).
    static func isEngine(_ location: String, personal: [String]) -> Bool {
        isFolderPath(location) && !WinDiskRules.holdsPersonal(location, personal: personal) && FileManager.default.fileExists(atPath: location + "\\" + WinDiskRules.engineMarker)
            && finalPath(location)?.caseInsensitiveCompare(location) == .orderedSame
    }

    /// An executable's name as `WinProgram.plainName` writes it ("unrealeditor").
    static func plainName(_ path: String) -> String {
        WinProgram(name: String(path.split(separator: "\\").last ?? ""), path: path, pids: [], bytes: 0, hasWindow: false,
                   isForeground: false).plainName
    }

    static func isFolderPath(_ path: String) -> Bool {
        let a = withWide(path) { GetFileAttributesW($0) }
        return a != INVALID_FILE_ATTRIBUTES && a & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
    }

    /// The Unreal projects and the engine version each names: `.uproject` files under `WinDiskRules.projectFolders`. A
    /// project's own big folders, hidden folders and links are not walked. The projects each version's editor opened last count too,
    /// wherever they lie: `C:\Projects\sinew` did not hold its engine, tens of GB ticked after two quiet weeks (T211, seen on the laptop).
    /// - unread: the versions whose editor opened a project on a drive that is not connected now or on another computer: whether it is
    ///   still there nobody can say, and its engine was ticked (T213). Those too whose list or project cannot be read (T254).
    /// - isWhole: false when one of his folders is out of reach or a folder in one could not be listed: that no project needs an engine cannot be said then (T223).
    static func unrealProjects(_ places: Places) -> (found: [(name: String, version: String)], unread: Set<String>, isWhole: Bool) {
        var found: [(String, String)] = [], unread = Set<String>(), isWhole = true
        // Where Windows keeps them now, and where they were before he moved them: the files may have been left behind.
        let now = WinDiskRules.projectFolders(places.folders), before = WinDiskRules.projectFolders(WinUserFolders(home: places.home))
        for (root, depth) in now + before.filter({ old in !now.contains { $0.path.caseInsensitiveCompare(old.path) == .orderedSame } }) {
            if StartupItems.look(root) == nil { isWhole = false; continue }
            var stack = [(root, 0)]
            while let (folder, level) = stack.popLast() {
                guard let inside = children(of: folder) else {
                    if !isGone(folder) { isWhole = false }
                    continue
                }
                for child in inside {
                    if child.isFolder {
                        let lower = child.name.lowercased()
                        guard level + 1 < depth, !lower.hasPrefix("."), !WinDiskRules.projectWalkSkips.contains(lower), !child.isLink else { continue }
                        stack.append((child.path, level + 1))
                    } else if child.name.lowercased().hasSuffix(".uproject") {
                        guard let data = FileManager.default.contents(atPath: child.path) else { isWhole = false; continue }
                        if let version = DiskRules.engineAssociation(uproject: data) { found.append((String(child.name.dropLast(".uproject".count)), version)) }
                    }
                }
            }
        }
        // What is there and cannot be read may name any project: an engine that one needs was ticked (T254).
        let own = WinDiskRules.unrealData(local: places.local), versions = children(of: own)
        if versions == nil, StartupItems.look(own) != false { isWhole = false }
        for folder in versions ?? [] where folder.isFolder {
            let file = WinDiskRules.editorSettings(folder.path)
            guard let settings = FileManager.default.contents(atPath: file) else {
                if StartupItems.look(file) != false { unread.insert(folder.name) }
                continue
            }
            for path in WinDiskRules.recentProjects(editorSettings: text(settings)) {
                if WinDiskRules.isOutOfReach(path, exists: exists) { unread.insert(folder.name); continue }
                guard let data = FileManager.default.contents(atPath: path) else {
                    if StartupItems.look(path) != false { unread.insert(folder.name) }
                    continue
                }
                guard let version = DiskRules.engineAssociation(uproject: data) else { continue }
                found.append((((path as NSString).lastPathComponent as NSString).deletingPathExtension, version))
            }
        }
        return (found, unread, isWhole)
    }

    /// `DiskRules.unrealText`, one rule for both systems.
    static func text(_ data: Data) -> String { DiskRules.unrealText(data) }

    /// Moves an engine version's folder to the Recycle Bin and takes it off the Launcher's list. Asked again right
    /// before: the folder must still be a version the Launcher lists, no Unreal editor and no program from that folder
    /// may run (a locked file would stop the move half-way), and the Launcher must not run, since it writes its list
    /// back from memory. The list is written as it is before anything moves: one that cannot be written was found out after the folder had gone, named a
    /// dead engine for good, and the page said "not removed" of tens of GB in the bin (T223, B5). It names the engine until the folder is gone: Windows
    /// asks him about one too big for the bin, and Steinra may end while it does.
    /// - went: 1 once the folder is in the bin.
    static func removeEngine(_ item: WinDiskItem, _ places: Places, programs readPrograms: () -> [WinProgram]? = RunningPrograms.read,
                             recycle: (String) -> Refusal? = { DiskFolders.recycle($0) },
                             write: (URL, Data) throws -> Void = { try AtomicFile.replace($0, with: $1, wait: 5) }) -> (problem: DiskProblem?, went: Int) {
        guard let location = item.paths.first, item.paths.count == 1, WinDiskRules.isEngineFolder(location, home: places.home),
              let programData = places.programData else { return (.outsideTheSafeFolders(item.paths.first ?? ""), 0) }
        let file = WinDiskRules.launcherInstalled(programData: programData)
        guard let data = FileManager.default.contents(atPath: file),
              let version = WinDiskRules.engineInstalls(launcherJSON: data, home: places.home).first(where: { $0.location.lowercased() == location.lowercased() })?.version,
              WinDiskRules.launcherInstalled(data, without: location) != nil else {
            return (.outsideTheSafeFolders(location), 0)
        }
        // Gone since the scan (removed by hand): only the list is left to put right. Still there, it must still be an
        // engine reached by its own path, never a folder a changed list or a junction put there (T202).
        let isThere = !isGone(location), list = URL(fileURLWithPath: file)
        // On a drive that is not connected now it is not removed: taken off the list for that, the engine was the Launcher's no more when the drive came back, and
        // tens of GB stood on no page (T223).
        if !isThere, StartupItems.look(location) != false { return (.refused(.gone), 0) }
        if isThere, !isEngine(location, personal: places.personal) { return (.outsideTheSafeFolders(location), 0) }
        // A project made or copied since the scan (T213), or on a drive that was taken out since (T223, B4), unless he was told so.
        if isThere {
            let now = engineUse(version, unrealProjects(places))
            let fact = now.users.isEmpty ? (now.isKnown ? item.use.fact : nil) : .projectsUseIt(now.users)
            if WinDiskRules.isUsedSince(item.use.fact, now: fact) { return (.touchedSinceTheScan(location), 0) }
        }
        // Last of all: the look at his projects takes seconds, and an editor opened during it lost its engine (T251).
        guard let programs = readPrograms() else { return (.refused(.processesUnread), 0) }
        if programs.contains(where: { $0.plainName == "unrealeditor" || $0.places.contains { WinDiskRules.runsFrom(location, programPath: $0) } }) {
            return (.refused(.appRunning("Unreal Editor")), 0)  // not words: Epic's product name
        }
        if programs.contains(where: { $0.plainName == "epicgameslauncher" }) {
            return (.refused(.appRunning("Epic Games Launcher")), 0)  // not words: a product's name
        }
        do { try write(list, data) } catch { return (.refused(Refusal(error)), 0) }
        if isThere, let refusal = recycle(location) { return (.refused(refusal), 0) }
        let went = isThere ? 1 : 0
        // As the list stands by now: the Launcher may have written it since.
        guard let without = WinDiskRules.launcherInstalled(FileManager.default.contents(atPath: file) ?? data, without: location) else { return (nil, went) }
        do { try write(list, without) } catch { return (.refused(Refusal(error)), went) }
        return (nil, went)
    }
}
