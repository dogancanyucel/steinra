import Foundation

/// Leftovers of programs already gone (T96; owner 2026-11-29: scan the whole PC for the files removed programs left and
/// delete them; scope C and the 30-day rule 2026-12-05, DECISIONS "T96"). The Mac's T49 twin on Windows: a top-level
/// folder of the six program places that no Uninstall entry or Store package owns, the `Software` keys named like it,
/// and startup entries, shortcuts, tasks and services whose program file is gone, gathered per program and sorted into
/// the Mac's three sections. This file decides; PulseWinProbes reads, measures and removes.
public struct WinGonePiece: Sendable, Equatable, Hashable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        /// A top-level folder of one of `WinGoneRules.roots`.
        case folder
        /// `HKEY_CURRENT_USER\Software\<name>`.
        case userKey
        /// `HKEY_LOCAL_MACHINE\SOFTWARE\<name>` or its WOW6432Node twin.
        case machineKey
        /// A Run value whose program is gone; `path` is the key with its hive, `value` the value's name.
        case runValue
        /// A `.lnk` in a Start menu or Startup folder whose target is gone.
        case shortcut
        /// A Task Scheduler task whose program is gone; `path` is its full task path.
        case task
        /// A service whose program is gone; `path` is its key name.
        case service
    }
    public var kind: Kind
    /// A drive path (folder, shortcut), a key below its hive (userKey, machineKey), a key with its hive
    /// (`HKEY_CURRENT_USER\...\Run`), a task path or a service name.
    public var path: String
    /// A Run value's name; nil for every other kind.
    public var value: String?
    /// The program file a registration starts, as Windows keeps it; nil for folders and keys.
    public var program: String?
    public var id: String { kind.rawValue + ":" + path.lowercased() + (value.map { "|" + $0.lowercased() } ?? "") }
    /// The line the page writes for the elevated copy: the id with its path and value as Windows spells them, so a key
    /// the copy writes back from its `.reg` file keeps its own case (T83: the copy rebuilds folders and keys from it).
    public var requestLine: String { kind.rawValue + ":" + path + (value.map { "|" + $0 } ?? "") }

    /// A request line read back; nil for an unknown kind, an empty path or a line break inside. Only a Run value
    /// carries a value, after the first `|` (a task path or a drive path never holds one).
    public static func parse(_ line: String) -> WinGonePiece? {
        guard let colon = line.firstIndex(of: ":"), let kind = Kind(rawValue: String(line[..<colon])),
              !line.contains(where: \.isNewline) else { return nil }
        var path = String(line[line.index(after: colon)...]), value: String?
        if kind == .runValue, let bar = path.firstIndex(of: "|") {
            value = String(path[path.index(after: bar)...]); path = String(path[..<bar])
        }
        return path.isEmpty ? nil : WinGonePiece(kind: kind, path: path, value: value)
    }
    public init(kind: Kind, path: String, value: String? = nil, program: String? = nil) {
        self.kind = kind; self.path = path; self.value = value; self.program = program
    }
}

/// A piece the probe found, with what the rules need about it.
public struct WinGoneFound: Sendable, Equatable, Identifiable {
    public var piece: WinGonePiece
    /// The bytes inside a folder; nil for anything else, or a folder that could not be read whole.
    public var bytes: UInt64?
    /// The newest change to the folder or anything directly inside it (the Mac's `OrphanProbe.lastWritten`).
    public var lastWritten: Date?
    /// An `.exe` is inside.
    public var holdsPrograms: Bool
    /// A game's saves are inside (`WinGoneRules.savesFolders`).
    public var holdsSaves: Bool
    /// Running programs, by file name, that have a file inside open.
    public var openIn: [String]
    /// Windows gave no process list, so `openIn` is unknown, not empty (T108).
    public var openUnread: Bool
    /// A live startup entry, task, service or shortcut starts a program inside: its name.
    public var startedBy: String?
    /// A registration's program lies on a drive that is not connected: its letter (`E:`).
    public var driveMissing: String?
    public var id: String { piece.id }
    public init(piece: WinGonePiece, bytes: UInt64? = nil, lastWritten: Date? = nil, holdsPrograms: Bool = false,
                holdsSaves: Bool = false, openIn: [String] = [], openUnread: Bool = false, startedBy: String? = nil,
                driveMissing: String? = nil) {
        self.piece = piece; self.bytes = bytes; self.lastWritten = lastWritten; self.holdsPrograms = holdsPrograms
        self.holdsSaves = holdsSaves; self.openIn = openIn; self.openUnread = openUnread; self.startedBy = startedBy
        self.driveMissing = driveMissing
    }
}

/// One removed program's leftovers, shown and ticked as one row.
public struct WinGoneGroup: Sendable, Equatable, Identifiable {
    /// Why the group sits in its section; the first that holds, in this order.
    public enum Reason: Sendable, Equatable {
        /// Running programs have a file inside open (locked).
        case running([String])
        /// A live startup entry, task, service or shortcut starts a program inside (locked).
        case started(by: String)
        /// Windows gave no process list, so whether a running program has a file inside open is unknown (T108).
        case openUnread
        /// The program lies on a drive that is not connected: an unplugged drive is not a removed program.
        case driveMissing(String)
        /// An installed program has this name as its maker: it may still be that program's.
        case vendorInstalled(app: String)
        /// Something wrote to it within `quietDays` (owner 2026-12-05: Check first, not locked).
        case recentlyWritten(days: Int)
        /// Programs are inside: a portable program may still be in use.
        case holdsPrograms
        /// A game's saves are inside.
        case holdsSaves
        /// The program file the registration starts is gone.
        case programGone
        /// No installed program owns it and nothing above holds.
        case nothingOwns
    }

    /// The name shown: the folder's own name, or the registration's.
    public var name: String
    public var pieces: [WinGoneFound]
    public var reason: Reason
    public var id: String { WinGoneRules.normalized(name) }
    public var section: Orphan.Section {
        switch reason {
        case .running, .started: .inUse
        case .openUnread, .driveMissing, .vendorInstalled, .recentlyWritten, .holdsPrograms, .holdsSaves: .check
        case .programGone, .nothingOwns: .unused
        }
    }
    public var canTick: Bool { section != .inUse }
    public var tickedByDefault: Bool { section == .unused }
    public var bytes: UInt64 { pieces.compactMap(\.bytes).reduce(0, +) }
    public init(name: String, pieces: [WinGoneFound], reason: Reason) { self.name = name; self.pieces = pieces; self.reason = reason }
}

/// What installed programs own: the names and makers they go by and the folders they live in.
public struct WinGoneOwners: Sendable, Equatable {
    /// An installed program's name by each normalized name it goes by (`WinGoneRules.normalized`).
    public var names: [String: String]
    /// An installed program's name by its normalized maker.
    public var vendors: [String: String]
    /// Folders a program lives in, as plain drive paths.
    public var folders: [String]
    /// An installed program's name by each normalized word (four letters or more) of its names: VS Code keeps its
    /// settings in a folder named `Code`.
    public var words: [String: String]
    /// The installed program's name by each lowercased folder of `folders`: T97's large files say whose a file is.
    public var folderApps: [String: String]
    public init(names: [String: String], vendors: [String: String], folders: [String], words: [String: String] = [:],
                folderApps: [String: String] = [:]) {
        self.names = names; self.vendors = vendors; self.folders = folders; self.words = words; self.folderApps = folderApps
    }
}

public enum WinGoneRules {
    /// Mac's T49 rule: a name written to within this many days is still written by something; on Windows it means
    /// Check first, not locked (owner 2026-12-05).
    public static let quietDays = OrphanRules.quietDays

    /// The six places whose top-level folders are looked at.
    public static func roots(_ p: WinPlaces) -> [String] {
        [p.programFiles, p.programFilesX86, p.roaming, p.local, p.local + "\\Programs", p.programData]
    }

    /// Lowercased letters and digits only: `Epic Games Launcher`, `EpicGamesLauncher` and `epic-games-launcher` meet.
    public static func normalized(_ name: String) -> String {
        String(name.lowercased().unicodeScalars.filter { $0.properties.isAlphabetic || ("0"..."9").contains($0) }.map(Character.init))
    }

    /// What every installed program owns. `packages`: this user's Store package family names
    /// (`Microsoft.WindowsTerminal_8wekyb3d8bbwe`), whose data and helper folders carry the package's own name.
    public static func owners(_ entries: [WinInstalled], packages: [String]) -> WinGoneOwners {
        var names: [String: String] = [:], vendors: [String: String] = [:], folders: [String] = [], words: [String: String] = [:]
        var folderApps: [String: String] = [:]
        var owner = ""
        func add(_ n: String) {
            let k = normalized(n)
            if k.count >= 3, names[k] == nil { names[k] = owner }
            for w in n.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map({ normalized(String($0)) })
            where w.count >= 4 && words[w] == nil { words[w] = owner }
        }
        for e in entries {
            owner = e.name
            add(WinUninstallRules.bareName(e.name))
            WinUninstallRules.names(e).forEach(add)
            if !isGUIDLike(e.key) { add(keyName(e.key)) }
            // A maker's name may be a common word (Adobe): it only ever makes a folder Check first.
            if let v = WinUninstallRules.vendorName(e.publisher), normalized(v).count >= 3 {
                let k = normalized(v)
                if vendors[k] == nil { vendors[k] = e.name }
            }
            if let f = WinUninstallRules.installFolder(e) { folders.append(f); folderApps[f.lowercased()] = folderApps[f.lowercased()] ?? e.name }
            if let file = WinUninstallRules.launch(e.uninstallCommand ?? "")?.file, WinDiskRules.isPlainPath(file),
               let folder = parent(file), !isShared(folder) {
                folders.append(folder)
                folderApps[folder.lowercased()] = folderApps[folder.lowercased()] ?? e.name
            }
        }
        for family in packages {
            let name = String(family.split(separator: "_").first ?? "")
            owner = name
            add(name)
            if let last = name.split(separator: ".").last { add(String(last)) }
        }
        return WinGoneOwners(names: names, vendors: vendors, folders: folders, words: words, folderApps: folderApps)
    }

    /// `Git_is1` (Inno Setup's suffix) -> `Git`.
    static func keyName(_ key: String) -> String {
        key.lowercased().hasSuffix("_is1") ? String(key.dropLast(4)) : key
    }

    /// `{1D8E6291-B0D5-35EC-8441-6616F567A0F7}`: an MSI product code, no name.
    static func isGUIDLike(_ key: String) -> Bool { key.hasPrefix("{") && key.hasSuffix("}") }

    static func parent(_ path: String) -> String? {
        let parts = path.split(separator: "\\")
        return parts.count > 2 ? parts.dropLast().joined(separator: "\\") : nil
    }

    /// An uninstaller that lives in a shared place (`C:\WINDOWS\...`, `ProgramData\Package Cache\...`) says nothing
    /// about which top-level folder its program owns.
    static func isShared(_ folder: String) -> Bool {
        let f = folder.lowercased()
        return f.contains("\\windows\\") || f.hasSuffix("\\windows") || f.contains("\\package cache")  // not words: folder and key names
            || f.contains("\\installshield installation information")  // not words: folder and key names
    }

    /// Windows' own and shared folder names in the six places: never a program's leftover, whatever owns them.
    static let windowsNames: Set<String> = [
        "packages", "temp", "microsoft", "windowsapps", "modifiablewindowsapps", "uninstall information", "internet explorer",  // not words: folder and key names
        "common files", "windows defender", "windows defender advanced threat protection", "windows mail",  // not words: folder and key names
        "windows media player", "windows nt", "windows photo viewer", "windows portable devices", "windows security",  // not words: folder and key names
        "windows sidebar", "windowspowershell", "microsoft.net", "reference assemblies", "msbuild", "dotnet", "difx",  // not words: folder and key names
        "start menu", "softwaredistribution", "usoprivate", "usoshared", "ssh", "documents", "desktop", "templates",  // not words: folder and key names
        "package cache", "connecteddevicesplatform", "crashdumps", "d3dscache", "placeholdertilelogofolder", "publishers",  // not words: folder and key names
        "virtualstore", "temporary internet files", "history", "comms", "wsl", "application data", "programs",  // not words: folder and key names
        "packagemanagement", "windows kits", "iis", "iis express", "msecache", "installshield installation information",  // not words: folder and key names
        "cef", "squirreltemp", "bin", "fonts", "programdata", "regid.1991-06.com.microsoft", "ssl", "wer", "default",
        "windowsholographicdevices", "microsoft help", "microsoft sdks", "microsoft visual studio", "elevateddiagnostics",  // not words: folder and key names
        "device stage", "identitycrl", "peernetworking", "nuget", "npm-cache", "pip", "uv", "matplotlib", "pypoetry",  // not words: folder and key names
        "ms-playwright", "ms-playwright-go", "xdg.config", "jedi", "pylint", "node-gyp", "yarn", "pnpm", "gradle",
        "dbg", "sym", "symbols", "intel", "nvidia", "amd", "nvidia corporation", "realtek", "lenovo", "dell",  // not words: folder and key names
        "hp", "asus", "packagestaging", "deliveryoptimization", "llvm", "clang", "common",
        // Written by every Unreal Engine game and by the editor, which the Epic launcher installs without an Uninstall
        // entry of its own (laptop 2026-12-05: Roaming\Unreal Engine, the editor's settings, was offered ticked).
        "unreal engine", "unrealengine", "unrealenginelauncher", "unrealbuildtool", "crashreportclient", "live++",  // not words: folder and key names
    ]

    /// Folders a game keeps its saves in, one level inside its folder.
    public static let savesFolders: Set<String> = ["saved", "savegames", "saves", "save", "savedata", "savegame"]

    /// Whether a top-level folder may be offered at all: not Windows' own, not a dot-name tool folder, not a protected
    /// folder (`WinUninstallRules.protectedFolders`), not Steinra's, not one holding a Clean up disk root (those are
    /// that page's, which knows what in them is safe to remove).
    public static func mayOffer(_ path: String, places p: WinPlaces) -> Bool {
        guard WinDiskRules.isPlainPath(path), let name = path.split(separator: "\\").last.map(String.init) else { return false }
        let lower = name.lowercased()
        if lower.hasPrefix(".") || windowsNames.contains(lower) || lower.hasPrefix("microsoft") || lower.hasPrefix("windows") { return false }
        if normalized(name) == normalized(ThisApp.name) { return false }
        for root in WinDiskRules.roots(local: p.local, home: p.home) where WinUninstallRules.isInside(root.path, path) { return false }
        let protected = WinUninstallRules.protectedFolders(p)
        if protected.contains(where: { $0.lowercased() == path.lowercased() || WinUninstallRules.within($0, path) }) { return false }
        return roots(p).contains { WinUninstallRules.within(path, $0) && path.split(separator: "\\").count == $0.split(separator: "\\").count + 1 }
    }

    public enum Ownership: Equatable, Sendable {
        case owned
        case vendor(app: String)
        case none
    }

    /// Whether an installed program owns a top-level folder: one lives in it, or the folder's name is its name or
    /// begins with it (`Claude-Data` beside Claude, `UnrealEngineLauncher` beside Unreal Engine) - five letters at
    /// least, so `Git` does not claim `GitHub`. A folder named like a program's maker, or the start of a program's name,
    /// is Check first: Adobe's folder beside Adobe Acrobat Reader may still be its; so is one named like a word of a
    /// program's name (VS Code's `Code`, Epic Games Launcher's `Epic`; laptop 2026-12-05: VS Code's 661 MB of settings
    /// were kept out of Not used only by a recent write).
    public static func ownership(_ path: String, owners: WinGoneOwners) -> Ownership {
        guard let found = owner(path, owners: owners) else { return .none }
        return found.sure ? .owned : .vendor(app: found.app)
    }

    /// `ownership` with the program's name: `sure` for a program that lives in the folder or goes by its name, not
    /// sure for a maker's or a word's match. An empty name is owned by nobody known (`app` ""), never offered.
    public static func owner(_ path: String, owners: WinGoneOwners) -> (app: String, sure: Bool)? {
        if let folder = owners.folders.first(where: { $0.lowercased() == path.lowercased() || WinUninstallRules.within($0, path) }) {
            return (owners.folderApps[folder.lowercased()] ?? "", true)
        }
        let name = normalized(path.split(separator: "\\").last.map(String.init) ?? "")
        guard !name.isEmpty else { return ("", true) }
        if let app = owners.names[name] { return (app, true) }
        for (owned, app) in owners.names.sorted(by: { $0.key < $1.key }) where owned.count >= 5 && name.hasPrefix(owned) { return (app, true) }
        if let app = owners.vendors[name] ?? owners.words[name] { return (app, false) }
        if name.count >= 5, let (_, app) = owners.names.sorted(by: { $0.key < $1.key }).first(where: { $0.key.hasPrefix(name) }) {
            return (app, false)
        }
        return nil
    }

    /// The drive a plain path lies on, `E:`.
    public static func drive(_ path: String) -> String? {
        WinDiskRules.isPlainPath(path) || (path.count == 3 && path.hasSuffix(":\\")) ? String(path.prefix(2)).uppercased() : nil
    }

    /// The names a registration's program is known by: its file's stem and every folder on its path below the drive
    /// (`C:\Users\me\Downloads\GHelper\GHelper.exe` -> ghelper, users, me, downloads), normalized.
    public static func programNames(_ program: String) -> Set<String> {
        var parts = program.split(separator: "\\").map(String.init)
        guard parts.count >= 2 else { return [] }
        parts.removeFirst()
        if let file = parts.popLast() { parts.append((file as NSString).deletingPathExtension) }
        return Set(parts.map(normalized).filter { $0.count >= 3 })
    }

    /// Gathers the pieces per program: folders and keys by their name, registrations into the folder group their
    /// program names (GHelper's task beside GHelper's folders), else by their own name. Each group's reason comes from
    /// its pieces; `vendors` names the maker match of a folder group. Groups come back by section, then name.
    public static func groups(folders: [WinGoneFound], keys: [WinGoneFound], registrations: [(name: String, found: WinGoneFound)],
                              vendors: [String: String], now: Date) -> [WinGoneGroup] {
        var order: [String] = [], names: [String: String] = [:], pieces: [String: [WinGoneFound]] = [:]
        func put(_ key: String, _ name: String, _ f: WinGoneFound) {
            if names[key] == nil { order.append(key); names[key] = name }
            if !(pieces[key] ?? []).contains(where: { $0.id == f.id }) { pieces[key, default: []].append(f) }
        }
        for f in folders {
            let name = f.piece.path.split(separator: "\\").last.map(String.init) ?? f.piece.path
            put(normalized(name), name, f)
        }
        for k in keys {
            let name = k.piece.path.split(separator: "\\").last.map(String.init) ?? k.piece.path
            let key = normalized(name)
            if names[key] != nil { put(key, name, k) }   // a key joins only a folder's group: never alone (DECISIONS "T96")
        }
        for r in registrations {
            let known = r.found.piece.program.map(programNames) ?? []
            if let key = order.first(where: { known.contains($0) }) { put(key, names[key]!, r.found) }
            else { put(normalized(r.name), r.name, r.found) }
        }
        let built = order.map { key in
            WinGoneGroup(name: names[key]!, pieces: pieces[key]!, reason: reason(pieces[key]!, vendor: vendors[key], now: now))
        }
        return built.sorted { a, b in
            a.section != b.section ? a.section < b.section : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// The group's reason: evidence of use first (locked), then each reason to look first, then gone.
    static func reason(_ pieces: [WinGoneFound], vendor: String?, now: Date) -> WinGoneGroup.Reason {
        let open = Set(pieces.flatMap(\.openIn)).sorted()
        if !open.isEmpty { return .running(open) }
        if let by = pieces.compactMap(\.startedBy).first { return .started(by: by) }
        if pieces.contains(where: \.openUnread) { return .openUnread }
        if let drive = pieces.compactMap(\.driveMissing).first { return .driveMissing(drive) }
        if let vendor { return .vendorInstalled(app: vendor) }
        if let newest = pieces.compactMap(\.lastWritten).max() {
            let days = Int(now.timeIntervalSince(newest) / 86_400)
            if days < quietDays { return .recentlyWritten(days: max(days, 0)) }
        }
        if pieces.contains(where: \.holdsPrograms) { return .holdsPrograms }
        if pieces.contains(where: \.holdsSaves) { return .holdsSaves }
        let registered: Set<WinGonePiece.Kind> = [.runValue, .shortcut, .task, .service]
        return pieces.contains { registered.contains($0.piece.kind) } ? .programGone : .nothingOwns
    }

    /// Whether removing the piece needs an administrator: anything outside the user's own folders and hive; a task is
    /// tried with the user's own rights first (`WinGoneRules.retryElevated`).
    public static func needsAdmin(_ piece: WinGonePiece, places p: WinPlaces) -> Bool {
        switch piece.kind {
        case .folder, .shortcut: !WinUninstallRules.within(piece.path, p.home)
        case .machineKey, .service: true
        case .runValue: !piece.path.uppercased().hasPrefix("HKEY_CURRENT_USER\\")
        case .userKey, .task: false
        }
    }

    /// A machine key Steinra may remove: one name below `SOFTWARE` or `SOFTWARE\WOW6432Node`, never Microsoft's,
    /// Windows', the Classes or Policies tree, nor WOW6432Node itself.
    public static func isOfferedMachineKey(_ key: String) -> Bool {
        let parts = key.split(separator: "\\", omittingEmptySubsequences: false).map { $0.lowercased() }
        guard parts.first == "software", parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }), !key.contains("/") else { return false }
        let name: String
        if parts.count == 2 { name = parts[1] } else if parts.count == 3, parts[1] == "wow6432node" { name = parts[2] } else { return false }
        return !["microsoft", "classes", "policies", "wow6432node", "windows", "clients", "registeredapplications", "intel",
                 "nvidia corporation", "realtek", "odbc", "partner", "description", "setup", "defaultuserenvironment"].contains(name)  // not words: folder and key names
    }

    /// A user key Steinra may remove here: exactly one name below `Software` (the leftover folder's), never one
    /// `WinUninstallRules.isOfferedKey` refuses.
    public static func isOfferedUserKey(_ key: String) -> Bool {
        key.split(separator: "\\", omittingEmptySubsequences: false).count == 2 && WinUninstallRules.isOfferedKey(key)
    }

    /// The Run keys a broken entry may be removed from, with their hive.
    public static let runKeys: Set<String> = [
        #"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run"#,
        #"HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\Run"#,
        #"HKEY_LOCAL_MACHINE\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"#,
    ]

    /// A service name `sc.exe` and the service manager accept and that is not Windows' own trusted kind: letters,
    /// digits, space, `._-`, at most 256.
    public static func isSafeServiceName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 256 && name.unicodeScalars.allSatisfy {
            $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || " ._-".unicodeScalars.contains($0))
        }
    }

    /// A task path below the Task Scheduler's root, never inside `\Microsoft\` (Windows' own).
    public static func isOfferedTask(_ path: String) -> Bool {
        path.hasPrefix("\\") && path.count > 1 && !path.lowercased().hasPrefix("\\microsoft\\") && !path.contains("..")
            && !path.contains(where: { "/:*?\"<>|".contains($0) })
    }

    /// The program a Run value starts as its data reads now: REG_SZ (1) or REG_EXPAND_SZ (2) as UTF-16LE, the second
    /// expanded, then split as the startup list splits it (`WinStartup.program`); nil for any other type.
    public static func runProgram(type: UInt32, bytes: [UInt8], expand: (String) -> String) -> String? {
        guard type == 1 || type == 2 else { return nil }
        let units = stride(from: 0, to: bytes.count - 1, by: 2).map { UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8 }
        let text = String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
        return WinStartup.program(fromCommand: type == 2 ? expand(text) : text)
    }

    /// The program a task starts as its XML reads now: its first Command with quotes dropped and environment names
    /// expanded, as Background items reads a task's action. nil when it starts no program.
    public static func taskProgram(xml: String, expand: (String) -> String) -> String? {
        guard let program = WinStartup.taskCommand(xml: xml)?.program.replacingOccurrences(of: "\"", with: "") else { return nil }
        let expanded = expand(program).trimmingCharacters(in: .whitespaces)
        return expanded.isEmpty ? nil : expanded
    }

    /// Whether a registration whose program is gone may be offered: its program is a plain drive path outside
    /// Windows' own folder (a Windows service whose driver an update removed is Windows' to mend) and Steinra's.
    public static func isOfferedProgram(_ program: String, places p: WinPlaces) -> Bool {
        WinDiskRules.isPlainPath(program) && !WinUninstallRules.within(program, p.windows)
            && !WinUninstallRules.within(program, p.ownFolder)
    }

    // MARK: - The elevated copy

    /// The two files between the page and the elevated copy, in `%LOCALAPPDATA%\Steinra`: the ids asked for, one per
    /// line, and one outcome per id back. Fixed names, so a prompt the owner approves never lets the copy read or
    /// overwrite another file as administrator.
    public static let requestName = "leftovers-request.txt"  // not words: a file's name
    public static let reportName = "leftovers-report.txt"  // not words: a file's name

    /// `--remove-leftovers <request> --leftovers-report <report>`.
    public static func elevatedArguments(request: String, report: String) -> [String] {
        ["--remove-leftovers", request, "--leftovers-report", report]  // not words: flags
    }

    /// The elevated copy's two files read back from its command line; nil unless both are absolute paths ending in
    /// their fixed names in the same folder - such a run removes nothing.
    public static func elevatedFiles(_ arguments: [String]) -> (request: String, report: String)? {
        ElevatedFiles.read(arguments, request: ("--remove-leftovers", requestName), report: ("--leftovers-report", reportName))  // not words: flags
    }

    /// One outcome per line: `ok`, or why not, a tab, then the id. Unknown words read back as `other`.
    public static func encode(_ outcomes: [(id: String, why: Refusal?)]) -> String {
        outcomes.map { o in
            let word: String
            switch o.why {
            case nil: word = "ok"
            case .gone?: word = "gone"
            case .notPermitted?: word = "denied"
            case .cancelled?: word = "cancelled"
            case .systemCode(let code)?: word = "system=\(code)"
            case .fileStillInPlace?: word = "still"
            case .held(let hold)? where hold.openUnread: word = "unread=\(hold.restartDeletes)"
            case .held(let hold)?: word = "held=\(hold.restartDeletes)=" + hold.openIn.joined(separator: "|")
            case .stillInstalled(let name)?: word = "owned=" + name.filter { $0 != "\t" && !$0.isNewline }
            default: word = "other"
            }
            return word + "\t" + o.id + "\n"
        }.joined()
    }

    /// The outcomes by id. `fileStillInPlace` carries no path back: the page names the piece itself.
    public static func decode(_ text: String) -> [String: Refusal?] {
        var out: [String: Refusal?] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let word = String(line[..<tab]), id = String(line[line.index(after: tab)...])
            guard !id.isEmpty else { continue }
            let parts = word.split(separator: "=", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            switch parts[0] {
            case "ok": out[id] = .some(nil)
            case "gone": out[id] = .gone
            case "denied": out[id] = .notPermitted
            case "cancelled": out[id] = .cancelled
            case "still": out[id] = .fileStillInPlace("")
            case "system" where parts.count == 2: out[id] = .systemCode(Int(parts[1]) ?? 0)
            case "owned" where parts.count >= 2: out[id] = .stillInstalled(String(word.dropFirst("owned=".count)))
            case "unread" where parts.count == 2:
                out[id] = .held(WinPieceHold(restartDeletes: Int(parts[1]) ?? 0, openIn: [], openUnread: true))
            case "held" where parts.count == 3:
                out[id] = .held(WinPieceHold(restartDeletes: Int(parts[1]) ?? 0,
                                             openIn: parts[2].split(separator: "|").map(String.init)))
            default: out[id] = .toolSaid(ThisApp.name)
            }
        }
        return out
    }

    /// The ids the elevated copy acts on: those asked for that its own scan offers and can tick. The copy trusts
    /// nothing it is told beyond the ids (DECISIONS "T96").
    public static func confirmed(asked: Set<String>, scan: [WinGoneGroup]) -> [WinGoneFound] {
        scan.filter(\.canTick).flatMap(\.pieces).filter { asked.contains($0.id) }
    }
}
