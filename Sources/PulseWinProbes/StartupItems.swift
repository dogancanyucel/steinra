// What starts at sign-in on Windows (T51's Open at login page), read from the six places Windows' Settings > Apps >
// Startup reads, without admin rights: the Run keys (the user's, every user's, every user's 32-bit), the two Startup
// folders, and the Store apps' startup tasks; each entry's on/off switch is Explorer's StartupApproved value (a Store
// task's own State). Steinra's own start is a Task Scheduler task (T98), read there and switched through schtasks.exe. Turning an entry off writes that switch as Settings does, and only for the user's own entries
// (`WinStartupSource.canSwitch`); the entry itself is never deleted, so Settings or Task Manager turn it back on.
import Foundation
import PulseCore
import WinSDK

public enum StartupItems {
    static let run = #"Software\Microsoft\Windows\CurrentVersion\Run"#  // not words: registry keys
    static let run32 = #"Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"#
    static let approved = #"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\"#
    static let appModel = #"Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\"#

    /// Everything that starts at sign-in, on or off, and the places that could not be read: a place that failed is
    /// unknown, never "nothing starts from here". A Run key or folder that does not exist is simply empty.
    public static func read() -> (items: [WinStartupItem], unread: [(source: WinStartupSource, why: Refusal)]) {
        var items: [WinStartupItem] = []
        var unread: [(source: WinStartupSource, why: Refusal)] = []
        for (source, root, key) in [(WinStartupSource.userRun, HKEY_CURRENT_USER, run),
                                    (.machineRun, HKEY_LOCAL_MACHINE, run), (.machineRun32, HKEY_LOCAL_MACHINE, run32)] {
            let values: [Registry.Value]
            switch Registry.read(root, key) {
            case .success(let v): values = v
            case .failure(let why): unread.append((source, why)); continue
            }
            let switches = Registry.values(source == .userRun ? HKEY_CURRENT_USER : HKEY_LOCAL_MACHINE,
                                           approved + (source.approvedKey ?? "")) ?? []
            for value in values {
                guard let command = value.text else { continue }
                let located = starts(command)
                let program = located?.program
                let description = program.flatMap(fileDescription)
                items.append(WinStartupItem(
                    source: source, key: value.name,
                    name: WinStartup.displayName(valueName: value.name, description: description, program: program),
                    command: command, program: program,
                    state: WinStartup.state(approved: switches.first { $0.name.lowercased() == value.name.lowercased() }?.bytes),
                    fileFound: located?.found))
            }
        }
        for (source, root, folder) in [(WinStartupSource.userFolder, HKEY_CURRENT_USER, knownFolder(.user)),
                                       (.commonFolder, HKEY_LOCAL_MACHINE, knownFolder(.common))] {
            guard let folder else { unread.append((source, .toolSaid("SHGetKnownFolderPath"))); continue }  // not words: a call's name
            let files: [String]
            switch listing(folder) {
            case .success(let f): files = f
            case .failure(let why): unread.append((source, why)); continue
            }
            let switches = Registry.values(root, approved + "StartupFolder") ?? []
            for file in files {
                let path = folder + "\\" + file
                let target = WinStartup.folderProgram(fileName: file, path: path) {
                    StartupItems.target(ofShortcut: path)
                }
                items.append(WinStartupItem(
                    source: source, key: file, name: WinStartup.shortcutName(file), command: path, program: target,
                    state: WinStartup.state(approved: switches.first { $0.name.lowercased() == file.lowercased() }?.bytes),
                    fileFound: target.flatMap(look)))
            }
        }
        switch storeTasks() {
        case .success(let store): items += store
        case .failure(let why): unread.append((.storeApp, why))
        }
        switch steinraTask() {
        case .success(let task): items += task.map { [$0] } ?? []
        case .failure(let why): unread.append((.steinraTask, why))
        }
        return (WinStartup.sorted(items), unread)
    }

    /// What a command line starts, looked for on this PC (`WinStartup.located(fromCommand:)`).
    static func starts(_ command: String) -> (program: String, found: Bool?)? {
        WinStartup.located(fromCommand: command, look: look, isFolder: isFolder, search: search)
    }

    /// The commands Windows runs at sign-in that neither Settings nor the page lists: the ones that run once, and a policy's. `isWhole`: false when one of the
    /// keys could not be read.
    static func unlisted() -> (commands: [(name: String, command: String)], isWhole: Bool) {
        let policies = #"Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run"#  // not words: a registry key
        var out: [(name: String, command: String)] = [], isWhole = true
        for (root, key) in [(HKEY_CURRENT_USER, run + "Once"), (HKEY_LOCAL_MACHINE, run + "Once"), (HKEY_LOCAL_MACHINE, run32 + "Once"),
                            (HKEY_CURRENT_USER, policies), (HKEY_LOCAL_MACHINE, policies)] {
            guard let values = Registry.values(root, key) else { isWhole = false; continue }
            out += values.compactMap { value in value.text.map { (value.name, $0) } }
        }
        return (out, isWhole)
    }

    /// Turns one of the user's own entries off, as Settings does: StartupApproved gets 03 and the moment, then is read
    /// back; Steinra's own task through Task Scheduler. nil when it now reads off.
    public static func turnOff(_ item: WinStartupItem) -> Refusal? {
        if item.source == .steinraTask { return switchTask(item, to: .off) }
        guard item.source.canSwitch, let name = item.source.approvedKey else { return .notPermitted }
        var now = FILETIME()
        GetSystemTimeAsFileTime(&now)
        let bytes = WinStartup.offBytes(fileTime: UInt64(now.dwHighDateTime) << 32 | UInt64(now.dwLowDateTime))
        let key = approved + name
        let status = withWide(key) { k in withWide(item.key) { v in
            bytes.withUnsafeBufferPointer { RegSetKeyValueW(HKEY_CURRENT_USER, k, v, DWORD(REG_BINARY), $0.baseAddress, DWORD($0.count)) }
        }}
        guard status == ERROR_SUCCESS else { return refusal(status) }
        let back = Registry.values(HKEY_CURRENT_USER, key)?.first { $0.name.lowercased() == item.key.lowercased() }?.bytes
        return WinStartup.state(approved: back) == .off ? nil : .toolSaid("StartupApproved")  // not words: a key's name
    }

    /// Turns Steinra's own task back on, the one entry this page can start again (Windows Settings does not list
    /// it). nil when it now reads on.
    public static func turnOn(_ item: WinStartupItem) -> Refusal? {
        item.source == .steinraTask ? switchTask(item, to: .on) : .notPermitted
    }

    static func refusal(_ status: LSTATUS) -> Refusal {
        status == ERROR_ACCESS_DENIED ? .notPermitted : .systemCode(Int(status))
    }

    // MARK: - Steinra's own task

    /// Windows' own schtasks.exe, by its full path: it changes a task its user made without an admin's rights (measured 2026-12-04). Nothing it
    /// prints is read for its words: they are translated, and a letter the console's code page lacks is lost (`BackgroundItems.taskXML`).
    static func schtasks(_ arguments: String) -> Result<(code: UInt32, output: String), Refusal> {
        InstalledApps.captured(RunningPrograms.windowsFolder() + #"\System32\schtasks.exe"#, arguments,
                               tool: "schtasks", seconds: 15)  // not words: a program's name
    }

    /// Whether Task Scheduler's list in the registry, which every user may read, holds the task; true when that cannot be
    /// told.
    static func taskIsListed(_ name: String) -> Bool {
        let key = #"SOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tree\"#  // not words: a registry key
        let (handle, status) = Registry.open(HKEY_LOCAL_MACHINE, key + (name.hasPrefix("\\") ? String(name.dropFirst()) : name))
        if let handle { RegCloseKey(handle) }
        return status != ERROR_FILE_NOT_FOUND
    }

    /// Steinra's task, or nil when this account has none: Steinra was not installed to start at sign-in, or the task of that name is another
    /// account's, which Windows does not show to this one - told as a failure, the counts stayed "-" for good (T223). Asked of the Task Scheduler
    /// itself (`BackgroundItems.taskXML`): one that does not run says so and is no missing task (T202, G6-7).
    static func steinraTask(named name: String = WinStartup.steinraTaskName) -> Result<WinStartupItem?, Refusal> {
        switch BackgroundItems.taskXML("\\" + name) {
        case .failure(let why): return .failure(why)
        case .success(.none): return .success(nil)
        case .success(.some(let xml)):
            guard let state = WinStartup.taskState(xml: xml) else { return .failure(.outputUnread(tool: "Task Scheduler")) }  // not words: the tool by its name, as "PowerShell"
            let command = WinStartup.taskCommand(xml: xml)
            let located = command.map { WinStartup.located($0.program, look: look, search: search) }
            return .success(WinStartupItem(source: .steinraTask, key: name, name: ThisApp.name,
                                           command: command?.command ?? name, program: located?.program, state: state,
                                           fileFound: located?.found))
        }
    }

    /// Enables or disables the task, then reads it back: nil when it now reads `state`.
    static func switchTask(_ item: WinStartupItem, to state: WinStartupState) -> Refusal? {
        switch schtasks("/change /tn \"" + item.key + "\" " + (state == .on ? "/enable" : "/disable")) {  // not words: schtasks switches
        case .failure(let why): return why
        case .success(let run) where run.code != 0:
            return .exitedSilently(tool: "schtasks", code: Int32(bitPattern: run.code))
        case .success: break
        }
        switch steinraTask(named: item.key) {
        case .success(let back?) where back.state == state: return nil
        case .success: return .toolSaid("schtasks")  // not words: a program's name
        case .failure(let why): return why
        }
    }

    // MARK: - Store apps

    /// Every packaged app's startup task with a State, named by its package's display name. nil when the task list
    /// could not be read; a package whose name is unreadable gets its package name's last part.
    static func storeTasks() -> Result<[WinStartupItem], Refusal> {
        let data = appModel + "SystemAppData"
        guard let families = Registry.subkeys(HKEY_CURRENT_USER, data) else { return .failure(.toolSaid("SystemAppData")) }
        let packages = appModel + #"Repository\Packages"#
        let fullNames = Registry.subkeys(HKEY_CURRENT_USER, packages) ?? []
        var items: [WinStartupItem] = []
        for family in families {
            for task in Registry.subkeys(HKEY_CURRENT_USER, data + "\\" + family) ?? [] {
                // A task without a State (Windows writes one when the package registers it; all 12 on the laptop had
                // one, 2026-11-27) is not listed: its state is unknown, and Settings lists it.
                guard let raw = Registry.number(HKEY_CURRENT_USER, data + "\\" + family + "\\" + task, "State"),
                      let state = WinStartup.storeState(raw) else { continue }
                let full = fullNames.first { WinStartup.isFullName($0, of: family) }
                let folder = full.flatMap { Registry.text(HKEY_CURRENT_USER, packages + "\\" + $0, "PackageRootFolder") }
                let shown = full.flatMap { Registry.text(HKEY_CURRENT_USER, packages + "\\" + $0, "DisplayName") }
                let name = full.flatMap { f in shown.flatMap { indirectName(fullName: f, displayName: $0) } }
                items.append(WinStartupItem(source: .storeApp, key: family + "\\" + task,
                                            name: name ?? WinStartup.storeName(family: family),
                                            command: folder ?? family, program: folder, state: state, fileFound: nil))
            }
        }
        return .success(items)
    }

    /// The package's name as Settings shows it: a plain name as it is, an `ms-resource:` one through the shell.
    static func indirectName(fullName: String, displayName: String) -> String? {
        guard let source = WinStartup.resourceSource(fullName: fullName, displayName: displayName) else {
            return displayName.isEmpty ? nil : displayName
        }
        var buffer = [WCHAR](repeating: 0, count: 512)
        let result = withWide(source) { SHLoadIndirectString($0, &buffer, UINT(buffer.count), nil) }
        guard result == S_OK else { return nil }
        let name = String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
        return name.isEmpty ? nil : name
    }

    // MARK: - Files

    enum Folder { case user, common }

    /// The user's and every user's Startup folder, wherever they were moved to.
    static func knownFolder(_ which: Folder) -> String? {
        var id = which == .user ? FOLDERID_Startup : FOLDERID_CommonStartup
        var path: PWSTR?
        defer { CoTaskMemFree(path) }
        guard SHGetKnownFolderPath(&id, 0, nil, &path) == S_OK, let path else { return nil }
        return String(decodingCString: path, as: UTF16.self)
    }

    /// The folder's files (no folders, no desktop.ini); a refusal when it exists and cannot be listed, empty when it
    /// does not exist.
    static func listing(_ folder: String) -> Result<[String], Refusal> {
        var found = WIN32_FIND_DATAW()
        let handle = withWide(folder + "\\*") { FindFirstFileW($0, &found) }
        guard handle != INVALID_HANDLE_VALUE else {
            let code = GetLastError()
            return code == ERROR_FILE_NOT_FOUND || code == ERROR_PATH_NOT_FOUND ? .success([]) : .failure(refusal(LSTATUS(code)))
        }
        defer { FindClose(handle) }
        var names: [String] = []
        repeat {
            let name = withUnsafeBytes(of: found.cFileName) { raw in
                String(decoding: raw.bindMemory(to: WCHAR.self).prefix { $0 != 0 }, as: UTF16.self)
            }
            let isFolder = found.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
            if !isFolder && name.lowercased() != "desktop.ini" { names.append(name) }
        } while FindNextFileW(handle, &found)
        // Cut short is not "these are all": the place counts as unread (T223).
        return DiskFolders.listedToTheEnd() ? .success(names) : .failure(refusal(LSTATUS(GetLastError())))
    }

    /// What a shortcut file starts; nil when it names nothing on this PC or cannot be read.
    static func target(ofShortcut path: String) -> String? {
        FileManager.default.contents(atPath: path).flatMap { target(in: [UInt8]($0), ofShortcut: path) }
    }

    static func target(in data: [UInt8], ofShortcut path: String) -> String? {
        WinStartup.shortcutTarget(data, folder: (path as NSString).deletingLastPathComponent, ansi: ansi)
    }

    /// What a file that starts something says - a shortcut's arguments and working folder, a script's lines; a script longer than this is read so far.
    static func texts(in data: [UInt8]) -> [String] { WinStartup.texts(in: Array(data.prefix(1 << 20)), ansi: ansi) }

    /// Text in this PC's code page, as programs write a shortcut's path when the page holds it; nil when it is none.
    static func ansi(_ bytes: [UInt8]) -> String? {
        guard !bytes.isEmpty else { return "" }
        return bytes.map { CHAR(bitPattern: $0) }.withUnsafeBufferPointer { text -> String? in
            let page = UINT(CP_ACP), strict = DWORD(MB_ERR_INVALID_CHARS)
            let count = MultiByteToWideChar(page, strict, text.baseAddress, Int32(text.count), nil, 0)
            guard count > 0 else { return nil }
            var wide = [WCHAR](repeating: 0, count: Int(count))
            guard MultiByteToWideChar(page, strict, text.baseAddress, Int32(text.count), &wide, count) == count else { return nil }
            return String(decoding: wide, as: UTF16.self)
        }
    }

    static func exists(_ path: String) -> Bool {
        withWide(path) { GetFileAttributesW($0) } != INVALID_FILE_ATTRIBUTES
    }

    /// There, or surely gone - Windows says not found and the drive itself is there - or nil, unknown: a program on an unplugged drive, on a
    /// share that does not answer or in a folder Steinra may not read may still be there (T202, G1-5: read as gone, the program's machine
    /// Uninstall key was deleted; T223: its startup entry said "its file is gone", left the count and was offered for removal, ticked).
    static func look(_ path: String) -> Bool? {
        guard withWide(path, { GetFileAttributesW($0) }) == INVALID_FILE_ATTRIBUTES else { return true }
        let code = GetLastError()
        guard code == DWORD(ERROR_FILE_NOT_FOUND) || code == DWORD(ERROR_PATH_NOT_FOUND),
              path.count >= 3, path.first?.isLetter == true, path.dropFirst().hasPrefix(":\\") else { return nil }
        return exists(String(path.prefix(3))) ? false : nil
    }

    /// A folder that is there.
    static func isFolder(_ path: String) -> Bool {
        let attributes = withWide(path) { GetFileAttributesW($0) }
        return attributes != INVALID_FILE_ATTRIBUTES && attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
    }

    /// A file that is there.
    static func isFile(_ path: String) -> Bool { exists(path) && !isFolder(path) }

    /// A file whose bytes are only in the cloud (OneDrive's online-only ones, a program on a Desktop it keeps among them): opened, Windows downloads the whole of it, so neither its
    /// words nor its icon are read (T333).
    static func isOnlyInTheCloud(_ path: String) -> Bool {
        let attributes = withWide(path) { GetFileAttributesW($0) }
        return attributes != INVALID_FILE_ATTRIBUTES && attributes & (WholeDriveWalk.cloudOnly | WholeDriveWalk.recallOnOpen) != 0
    }

    /// False only when there is surely no program at the path: nothing is there (`look`), or a folder is.
    static func mayBeProgram(_ path: String) -> Bool { look(path) != false && !isFolder(path) }

    /// A path with Windows' short names written out as far as it is there (`C:\PROGRA~2\Foo\gone.exe` -> `C:\Program Files (x86)\Foo\gone.exe`); any other
    /// path as it is. By the short name a program lay in no folder Steinra shows (T223; laptop 2026-12-23: 2 of 460 entries are written so).
    static func long(_ path: String) -> String {
        guard path.contains("~") else { return path }
        let parts = path.split(separator: "\\", omittingEmptySubsequences: false)
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        for last in parts.indices.reversed() where parts[last].contains("~") {
            let length = withWide(parts[...last].joined(separator: "\\")) { GetLongPathNameW($0, &buffer, DWORD(buffer.count)) }
            guard length > 0, Int(length) < buffer.count else { continue }
            return ([String(decoding: buffer.prefix(Int(length)), as: UTF16.self)] + parts[(last + 1)...].map(String.init)).joined(separator: "\\")
        }
        return path
    }

    /// A text with its variables filled in, PowerShell's way of writing one (`$env:ProgramData`) too.
    static func withVariables(_ text: String) -> String {
        let named = text.contains("$") ? text.replacingOccurrences(of: #"\$\{?env:([A-Za-z0-9_()]+)\}?"#, with: "%$1%", options: [.regularExpression, .caseInsensitive]) : text
        return named.contains("%") ? Registry.expanded(named) : named
    }

    /// A bare program name where Windows' start looks for it: System32, Windows and the PATH (CreateProcess's search,
    /// without Steinra's own and current folders, which are not the signing-in shell's), then App Paths (ShellExecute's,
    /// the user's before the machine's). nil when none holds it.
    static func search(_ name: String) -> String? {
        let windows = RunningPrograms.windowsFolder()
        let places = [windows + #"\System32"#, windows] + (ProcessInfo.processInfo.environment["PATH"] ?? "")  // not words: a variable's name
            .split(separator: ";").map(String.init)
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        let length = withWide(places.joined(separator: ";")) { path in withWide(name) { file in withWide(".exe") {
            SearchPathW(path, file, $0, DWORD(buffer.count), &buffer, nil) } } }
        if length > 0, Int(length) < buffer.count { return String(decoding: buffer.prefix(Int(length)), as: UTF16.self) }
        let file = name.lowercased().hasSuffix(".exe") ? name : name + ".exe"
        for root in [HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE] {
            guard let listed = Registry.text(root, #"Software\Microsoft\Windows\CurrentVersion\App Paths\"# + file, "")?  // not words: a registry key
                .trimmingCharacters(in: CharacterSet(charactersIn: "\" ")), !listed.isEmpty, exists(listed) else { continue }
            return listed
        }
        return nil
    }

    /// The program's own description ("Diversion Desktop"), as Task Manager names a startup entry.
    static func fileDescription(_ path: String) -> String? { versionText(path, "FileDescription") }

    /// One string of a file's version resource in its first language: FileDescription, CompanyName.
    static func versionText(_ path: String, _ field: String) -> String? {
        guard !isOnlyInTheCloud(path) else { return nil }
        var ignored: DWORD = 0
        let size = withWide(path) { GetFileVersionInfoSizeW($0, &ignored) }
        guard size > 0 else { return nil }
        var block = [UInt8](repeating: 0, count: Int(size))
        guard withWide(path, { GetFileVersionInfoW($0, 0, size, &block) }) else { return nil }
        return block.withUnsafeMutableBytes { raw -> String? in
            var pointer: LPVOID?
            var length: UINT = 0
            guard withWide(#"\VarFileInfo\Translation"#, { VerQueryValueW(raw.baseAddress, $0, &pointer, &length) }),
                  let pointer, length >= 4 else { return nil }
            let words = pointer.assumingMemoryBound(to: WORD.self)
            let query = #"\StringFileInfo\"# + hex(words[0]) + hex(words[1]) + "\\" + field
            var text: LPVOID?
            guard withWide(query, { VerQueryValueW(raw.baseAddress, $0, &text, &length) }), let text, length > 0 else { return nil }
            return String(decodingCString: text.assumingMemoryBound(to: WCHAR.self), as: UTF16.self)
        }
    }

    static func hex(_ word: WORD) -> String {
        let digits = String(word, radix: 16)
        return String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    }
}

/// The few registry reads the startup list needs, through the wide calls. A key that does not exist reads as empty;
/// one that exists and cannot be read gives nil.
enum Registry {
    struct Value { var name: String; var text: String?; var bytes: [UInt8]? }

    static func open(_ root: HKEY?, _ key: String) -> (HKEY?, LSTATUS) {
        var handle: HKEY?
        // KEY_READ (0x20019): a compound macro Swift does not import.
        let status = withWide(key) { RegOpenKeyExW(root, $0, 0, REGSAM(0x20019), &handle) }
        return (handle, status)
    }

    static func values(_ root: HKEY?, _ key: String) -> [Value]? { try? read(root, key).get() }

    static func read(_ root: HKEY?, _ key: String) -> Result<[Value], Refusal> {
        let (handle, status) = open(root, key)
        if status == ERROR_FILE_NOT_FOUND { return .success([]) }
        guard status == ERROR_SUCCESS, let handle else { return .failure(StartupItems.refusal(status)) }
        defer { RegCloseKey(handle) }
        return read(handle)
    }

    /// Asks a key for its number 0, 1, 2 ... until Windows has no more, and gives Windows' last word. One too large for the caller's buffer (ERROR_MORE_DATA) is passed over; any
    /// other answer ends the list. Of a key that is deleted while it is listed - by an uninstaller at work, by a Store app being updated - every number is answered
    /// ERROR_KEY_DELETED: a list that waited for "no more items" alone went on through four billion of them, for hours, and then its counter's overflow ended Steinra (T283).
    static func each(_ ask: (DWORD) -> LSTATUS) -> LSTATUS {
        var index: DWORD = 0
        while true {
            let code = ask(index)
            guard code == ERROR_SUCCESS || code == ERROR_MORE_DATA else { return code }
            index += 1
        }
    }

    /// What was listed when `each` ended with this answer: whole after the last item; nothing of a key that was deleted meanwhile, whatever of it was read by then (half of a program's
    /// entry has a name and no uninstaller); nil when Windows would not go on.
    static func listed<T>(_ out: [T], endedBy code: LSTATUS) -> [T]? { code == ERROR_NO_MORE_ITEMS ? out : code == ERROR_KEY_DELETED ? [] : nil }

    /// The values of a key that stands open.
    static func read(_ handle: HKEY) -> Result<[Value], Refusal> {
        var out: [Value] = []
        let end = each { index in
            var name = [WCHAR](repeating: 0, count: 16_384)
            var nameLength = DWORD(name.count)
            var type: DWORD = 0
            var data = [UInt8](repeating: 0, count: 65_536)
            var dataLength = DWORD(data.count)
            let code = RegEnumValueW(handle, index, &name, &nameLength, nil, &type, &data, &dataLength)
            guard code == ERROR_SUCCESS else { return code }  // too large, it is no startup entry
            let valueName = String(decoding: name.prefix(Int(nameLength)), as: UTF16.self)
            let bytes = Array(data.prefix(Int(dataLength)))
            var text: String?
            if type == DWORD(REG_SZ) || type == DWORD(REG_EXPAND_SZ) {
                let units = bytes.withUnsafeBytes { Array($0.bindMemory(to: WCHAR.self)) }.prefix { $0 != 0 }
                let raw = String(decoding: units, as: UTF16.self)
                text = type == DWORD(REG_EXPAND_SZ) ? expanded(raw) : raw
            }
            out.append(Value(name: valueName, text: text, bytes: bytes))
            return code
        }
        return listed(out, endedBy: end).map(Result.success) ?? .failure(StartupItems.refusal(end))
    }

    static func subkeys(_ root: HKEY?, _ key: String) -> [String]? {
        let (handle, status) = open(root, key)
        if status == ERROR_FILE_NOT_FOUND { return [] }
        guard status == ERROR_SUCCESS, let handle else { return nil }
        defer { RegCloseKey(handle) }
        return subkeys(handle)
    }

    /// The same of a key that stands open.
    static func subkeys(_ handle: HKEY) -> [String]? {
        var out: [String] = []
        let end = each { index in
            var name = [WCHAR](repeating: 0, count: 256)
            var length = DWORD(name.count)
            let code = RegEnumKeyExW(handle, index, &name, &length, nil, nil, nil, nil)
            if code == ERROR_SUCCESS { out.append(String(decoding: name.prefix(Int(length)), as: UTF16.self)) }
            return code
        }
        return listed(out, endedBy: end)
    }

    static func text(_ root: HKEY?, _ key: String, _ name: String) -> String? {
        var buffer = [WCHAR](repeating: 0, count: 2048)
        var size = DWORD(buffer.count * MemoryLayout<WCHAR>.size)
        let status = withWide(key) { k in withWide(name) { RegGetValueW(root, k, $0, DWORD(RRF_RT_REG_SZ), nil, &buffer, &size) } }
        guard status == ERROR_SUCCESS else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
    }

    static func number(_ root: HKEY?, _ key: String, _ name: String) -> UInt32? {
        var value: DWORD = 0
        var size = DWORD(MemoryLayout<DWORD>.size)
        let status = withWide(key) { k in withWide(name) { RegGetValueW(root, k, $0, DWORD(RRF_RT_REG_DWORD), nil, &value, &size) } }
        return status == ERROR_SUCCESS ? value : nil
    }

    static func expanded(_ text: String) -> String {
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        var length = withWide(text) { ExpandEnvironmentStringsW($0, &buffer, DWORD(buffer.count)) }
        if Int(length) > buffer.count {  // the room it needs
            buffer = [WCHAR](repeating: 0, count: Int(length) + 1)
            length = withWide(text) { ExpandEnvironmentStringsW($0, &buffer, DWORD(buffer.count)) }
        }
        guard length > 0, Int(length) <= buffer.count else { return text }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
    }
}
