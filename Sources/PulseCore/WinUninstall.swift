import Foundation

/// Uninstall apps on Windows (T51), the Mac's T7 page by the owner's 2026-11-12 rule: an app goes with every trace,
/// IObit-style, listed first, the owner ticks, to the bin. Windows differs in one way that shapes the page: a desktop
/// program registers services, drivers and shell extensions only its own uninstaller undoes, so the program's own
/// uninstaller runs first and Steinra then offers what it left. This file decides what is listed, what may be offered
/// and how the uninstaller is started; PulseWinProbes reads the registry and the disk and does the moving.
public struct WinInstalled: Sendable, Equatable, Identifiable {
    /// Where Windows keeps the entry: the 64-bit and 32-bit machine Uninstall keys (HKLM), the user's (HKCU), a
    /// packaged (Store) app of this user, or no entry at all - a portable program's folder (T85, `WinPortableRules`).
    public enum Source: String, Sendable { case machine, machine32, user, store, portable }
    public var source: Source
    /// The Uninstall subkey's name, the package's full name, or a portable program's folder.
    public var key: String
    public var name: String
    public var publisher: String?
    public var version: String?
    /// The folder the entry names (desktop), or the package's folder (Store).
    public var installLocation: String?
    /// The UninstallString as Windows keeps it; nil for a Store app.
    public var uninstallCommand: String?
    /// Windows' own size guess (EstimatedSize, kilobytes), when the installer wrote one.
    public var estimatedBytes: UInt64?
    /// NoRemove = 1: Settings greys out its Uninstall button.
    public var noRemove: Bool
    /// The Store package's family name, whose data folder Windows deletes on removal.
    public var packageFamily: String?
    /// The entry's DisplayIcon (`"C:\…\app.exe",0`): a program folder for entries with no InstallLocation (T110).
    public var displayIcon: String?
    /// An installer bundle's (WiX Burn's) dependency provider key, BundleProviderKey: its Windows Installer parts name it
    /// as their dependent, and their programs are its programs (T112: the Swift toolchain's nine per-user MSI parts).
    public var bundleProvider: String?
    public var id: String { source.rawValue + ":" + key }

    public init(source: Source, key: String, name: String, publisher: String? = nil, version: String? = nil,
                installLocation: String? = nil, uninstallCommand: String? = nil, estimatedBytes: UInt64? = nil,
                noRemove: Bool = false, packageFamily: String? = nil, displayIcon: String? = nil,
                bundleProvider: String? = nil) {
        self.source = source; self.key = key; self.name = name; self.publisher = publisher; self.version = version
        self.installLocation = installLocation; self.uninstallCommand = uninstallCommand
        self.estimatedBytes = estimatedBytes; self.noRemove = noRemove; self.packageFamily = packageFamily
        self.displayIcon = displayIcon; self.bundleProvider = bundleProvider
    }

    public var isStore: Bool { source == .store }
    public var isPortable: Bool { source == .portable }
}

/// One trace of a program on the disk or in the registry.
public struct WinPiece: Sendable, Equatable, Identifiable, Hashable {
    public enum Kind: String, Sendable, CaseIterable {
        case installFolder, roaming, local, programData, startMenu, registry
        /// T83 (owner 2026-11-29, as deep as IObit): a key below HKEY_LOCAL_MACHINE (`SOFTWARE\Vendor\App`, or the
        /// program's machine Uninstall key when its uninstaller is gone), a startup entry (Run value), a scheduled task
        /// and a service whose program is gone - each removed as T96 removes its kind (`registration`).
        case machineRegistry, startup, task, service
        case packageData
    }
    public var kind: Kind
    /// A drive path; for `.registry` the key below HKEY_CURRENT_USER (`Software\Vendor\App`), for `.machineRegistry`
    /// the key below HKEY_LOCAL_MACHINE; for `.startup` its Run key with the hive, for `.task` the task's path, for
    /// `.service` its name.
    public var path: String
    /// The Mac's rule (owner, 2026-11-12): only what the program's own entry names is ticked; a folder found by its
    /// name may be another program's and starts unticked.
    public var match: Leftover.Match
    /// A startup entry's value name; nil for every other kind.
    public var value: String?
    /// The program a startup entry, task or service starts, or the uninstaller a machine Uninstall key names.
    public var program: String?
    /// One place is one piece, whichever way it was found: the install folder found again by name stays one row. A
    /// T83 kind goes by T96's id, which the elevated copy answers for.
    public var id: String { registration?.id ?? ((kind == .registry ? "reg:" : "") + path.lowercased()) }
    public init(kind: Kind, path: String, match: Leftover.Match, value: String? = nil, program: String? = nil) {
        self.kind = kind; self.path = path; self.match = match; self.value = value; self.program = program
    }

    /// A folder or file, whose bytes count in a size; a key, startup entry, task or service has none.
    public var isOnDisk: Bool { kind != .registry && registration == nil }

    /// The T96 piece a T83 kind is removed as; nil for the T51 kinds.
    public var registration: WinGonePiece? {
        switch kind {
        case .machineRegistry: WinGonePiece(kind: .machineKey, path: path, program: program)
        case .startup: WinGonePiece(kind: .runValue, path: path, value: value, program: program)
        case .task: WinGonePiece(kind: .task, path: path, program: program)
        case .service: WinGonePiece(kind: .service, path: path, program: program)
        case .installFolder, .roaming, .local, .programData, .startMenu, .registry, .packageData: nil
        }
    }
}

/// A piece the probe found on this PC, with what the page shows and ticks by.
public struct WinFoundPiece: Sendable, Equatable, Identifiable {
    public var piece: WinPiece
    /// The bytes inside; nil for a registry key, or a folder that could not be read whole.
    public var bytes: UInt64?
    /// An `.exe` is inside (`WinUninstallRules.ticked`).
    public var holdsPrograms: Bool
    public var needsAdmin: Bool
    /// Removed by the one elevated copy of Steinra under one permission prompt (T83): a T83 kind that needs an
    /// administrator, or a folder outside the user's own that no installed program owns (`WinUninstallRules.goesElevated`).
    public var elevated: Bool
    /// What keeps the folder from going now (files Windows deletes at restart, a running program's open file); nil
    /// when nothing does, or for a registry key.
    public var hold: WinPieceHold?
    /// The chosen program's name while Windows still lists it, its uninstaller cancelled, failed or not yet done: its
    /// pieces are then still its own, not leftovers. nil once it is gone, and for a Store or portable program.
    public var stillInstalled: String?
    public var id: String { piece.id }
    /// A held piece starts unticked: moving it now ends in Windows' Folder In Use question (T95); so does every piece of
    /// a program that is still installed.
    public var tickedByDefault: Bool {
        hold == nil && stillInstalled == nil && WinUninstallRules.ticked(piece, holdsPrograms: holdsPrograms)
    }
    public init(piece: WinPiece, bytes: UInt64?, holdsPrograms: Bool, needsAdmin: Bool, hold: WinPieceHold? = nil,
                elevated: Bool = false, stillInstalled: String? = nil) {
        self.piece = piece; self.bytes = bytes; self.holdsPrograms = holdsPrograms; self.needsAdmin = needsAdmin
        self.hold = hold; self.elevated = elevated; self.stillInstalled = stillInstalled
    }
}

/// Why a leftover folder cannot go to the Recycle Bin yet (T95, owner 2026-11-29: IObit Uninstaller's leftovers would
/// not delete - its uninstaller had set its last files for deletion at restart while File Explorer still had its
/// right-click extension loaded, and Windows answered with Folder In Use).
public struct WinPieceHold: Sendable, Equatable, Hashable {
    /// Files inside that Windows deletes when it next starts (Session Manager's PendingFileRenameOperations).
    public var restartDeletes: Int
    /// Running programs, by file name, that have a file inside open as their program or as a loaded module.
    public var openIn: [String]
    /// Windows gave no process list, so whether a program has a file inside open is unknown (T108): held until a
    /// later look can say, never read as "nothing open".
    public var openUnread: Bool
    public init(restartDeletes: Int, openIn: [String], openUnread: Bool = false) {
        self.restartDeletes = restartDeletes; self.openIn = openIn; self.openUnread = openUnread
    }
}

/// Session Manager's PendingFileRenameOperations (REG_MULTI_SZ, readable without admin): pairs of a source and a
/// target, where an empty target means delete. A path reads `\??\C:\...`, after an optional `*<digits>` marker
/// Windows 11 writes; a target may start with `!` (replace an existing file).
public enum WinRestartDeletes {
    /// The plain drive paths Windows deletes at the next start, in the list's order.
    public static func deletes(_ values: [String]) -> [String] {
        stride(from: 0, to: values.count - 1, by: 2).compactMap { index in
            values[index + 1].isEmpty ? plainPath(values[index]) : nil
        }
    }

    static func plainPath(_ raw: String) -> String? {
        var path = Substring(raw)
        if path.first == "*" { path = path.dropFirst().drop { $0.isNumber } }
        if path.first == "!" { path = path.dropFirst() }
        let prefix = "\\??\\"
        guard path.hasPrefix(prefix) else { return nil }
        path = path.dropFirst(prefix.count)
        return path.isEmpty ? nil : String(path)
    }
}

extension WinUninstallRules {
    /// `path` is `folder` itself or anything below it, by Windows' case-blind names.
    public static func isInside(_ path: String, _ folder: String) -> Bool {
        let p = path.lowercased(), f = folder.lowercased()
        let base = f.hasSuffix("\\") ? String(f.dropLast()) : f
        return p == base || p.hasPrefix(base + "\\")
    }

    /// What holds `folder` now: the files below it Windows deletes at restart, and the running programs (file names,
    /// each once, sorted) with a file below it open. nil when nothing does. `openFiles` nil = Windows gave no process
    /// list: unknown holds it (T108).
    public static func hold(_ folder: String, restartDeletes: [String], openFiles: [(program: String, path: String)]?) -> WinPieceHold? {
        let pending = restartDeletes.filter { isInside($0, folder) }.count
        guard let openFiles else { return WinPieceHold(restartDeletes: pending, openIn: [], openUnread: true) }
        let programs = Set(openFiles.filter { isInside($0.path, folder) }.map(\.program)).sorted()
        return pending == 0 && programs.isEmpty ? nil : WinPieceHold(restartDeletes: pending, openIn: programs)
    }
}

/// The folders the rules need, each a plain drive path without a trailing backslash.
public struct WinPlaces: Sendable, Equatable {
    public var home, roaming, local, programData, programFiles, programFilesX86, windows: String
    /// The user's and every user's Start menu Programs folders.
    public var startMenus: [String]
    /// The folder Steinra runs from: never offered, whatever an entry names.
    public var ownFolder: String
    public init(home: String, roaming: String, local: String, programData: String, programFiles: String,
                programFilesX86: String, windows: String, startMenus: [String], ownFolder: String) {
        self.home = home; self.roaming = roaming; self.local = local; self.programData = programData
        self.programFiles = programFiles; self.programFilesX86 = programFilesX86; self.windows = windows
        self.startMenus = startMenus; self.ownFolder = ownFolder
    }
}

/// How the program's own uninstaller is started: the file and its arguments, for ShellExecuteEx, which shows Windows'
/// permission prompt when the uninstaller asks for an administrator.
public struct WinLaunch: Sendable, Equatable {
    public var file: String
    public var arguments: String
    public init(file: String, arguments: String) { self.file = file; self.arguments = arguments }
}

public enum WinUninstallRules {
    /// Uninstall apps' search (owner 2026-11-29, the Mac's SearchField): an entry stays when its name or publisher
    /// holds every word typed, in any order, ignoring case, accents and width ("adobe reader" finds "Adobe Acrobat
    /// Reader"); an empty search keeps all. Folded the same in every language, with dotless ı read as i: Turkish case
    /// rules turn "I" into "ı", so a Turkish-language search for "ilac" missed "İlaç" (test, 2026-11-29).
    public static func matches(_ entry: WinInstalled, search: String) -> Bool {
        let words = search.split(whereSeparator: \.isWhitespace).map { searchFold(String($0)) }
        guard !words.isEmpty else { return true }
        let text = searchFold(entry.name + " " + (entry.publisher ?? ""))
        return words.allSatisfy { text.contains($0) }
    }

    static func searchFold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "\u{131}", with: "i")
    }

    /// What Settings > Apps > Installed apps lists from an Uninstall key: a name, not a system component, not an
    /// update of another entry (ParentKeyName, ReleaseType) — measured on the laptop 2026-11-28: 453 keys, 70 shown.
    public static func isListed(name: String?, systemComponent: Bool, parentKeyName: String?, releaseType: String?) -> Bool {
        guard let name, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return !systemComponent && (parentKeyName ?? "").isEmpty && (releaseType ?? "").isEmpty
    }

    /// Steinra never removes itself, nor an entry Windows marks as not removable, nor one with nothing to start.
    public static func canUninstall(_ entry: WinInstalled) -> Bool {
        guard entry.name != ThisApp.name, !entry.noRemove else { return false }
        if entry.isStore { return isSafePackageName(entry.key) }
        // A portable program has no uninstaller: its pieces are listed at once (T85).
        if entry.isPortable { return installFolder(entry) != nil }
        return launch(entry.uninstallCommand ?? "") != nil
    }

    /// A package full name as Windows writes them (`Vendor.App_1.2.3.0_x64__8wekyb3d8bbwe`): letters, digits, dot,
    /// dash, underscore. The name goes into PowerShell's command line, so anything else is refused before it.
    public static func isSafePackageName(_ name: String) -> Bool {
        !name.isEmpty && name.count < 256 && name.unicodeScalars.allSatisfy {
            $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || "._-".unicodeScalars.contains($0))
        }
    }

    /// Splits an UninstallString into the program and its arguments. Quoted programs are taken as quoted; an unquoted
    /// path with spaces (`C:\Program Files\WinRAR\uninstall.exe`, as WinRAR writes it) ends at its first `.exe`; a bare
    /// command (`winget uninstall …`) at its first space. Windows Installer's `MsiExec.exe /I{code}` opens the
    /// product's repair-or-remove screen; `/X{code}` is the remove that Settings runs.
    public static func launch(_ command: String) -> WinLaunch? {
        let line = command.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }
        var file: String, rest: String
        if line.hasPrefix("\"") {
            let body = line.dropFirst()
            guard let close = body.firstIndex(of: "\"") else { return nil }
            file = String(body[..<close]); rest = String(body[body.index(after: close)...])
        } else if let exe = line.range(of: ".exe", options: .caseInsensitive),
                  exe.upperBound == line.endIndex || line[exe.upperBound] == " " {
            file = String(line[..<exe.upperBound]); rest = String(line[exe.upperBound...])
        } else {
            let parts = line.split(separator: " ", maxSplits: 1)
            file = String(parts[0]); rest = parts.count > 1 ? String(parts[1]) : ""
        }
        file = file.trimmingCharacters(in: .whitespaces)
        rest = rest.trimmingCharacters(in: .whitespaces)
        guard !file.isEmpty else { return nil }
        let stem = file.split(separator: "\\").last.map { $0.lowercased() } ?? ""
        if stem == "msiexec.exe" || stem == "msiexec" {
            rest = rest.replacingOccurrences(of: "/I{", with: "/X{", options: .caseInsensitive)
                .replacingOccurrences(of: "/I {", with: "/X {", options: .caseInsensitive)
        }
        return WinLaunch(file: file, arguments: rest)
    }

    /// The folders no uninstall may move, nor any folder above them: the user's own, the system's, and the shared
    /// program folders every installer writes into.
    public static func protectedFolders(_ p: WinPlaces) -> [String] {
        [p.home, p.roaming, p.local, p.local + "\\Programs", p.local + "\\Packages", p.local + "\\Microsoft",
         p.local + "\\Temp", p.roaming + "\\Microsoft", p.programData, p.programData + "\\Microsoft",
         p.programData + "\\Package Cache", p.programFiles, p.programFiles + "\\Common Files", p.programFiles + "\\WindowsApps",  // not words: folder names
         p.programFilesX86, p.programFilesX86 + "\\Common Files", p.windows, p.ownFolder] + p.startMenus  // not words: folder names
    }

    /// The last word on every path before it is listed and again before it moves: a plain drive path, at least one
    /// folder below a drive's root, never a protected folder, inside one, above one, nor in Windows' own folder; never
    /// Steinra's folder; never a folder that holds another program's install folder (on the laptop the Rockstar
    /// launcher names `D:\SteamLibrary`, which holds every Steam game). `resolved` is where Windows really reaches.
    public static func isOffered(_ path: String, resolved: String, places p: WinPlaces, others: [String]) -> Bool {
        guard WinDiskRules.isPlainPath(path), WinDiskRules.isPlainPath(resolved),
              path.split(separator: "\\").count >= 2 else { return false }
        for candidate in [path, resolved] {
            if within(candidate, p.windows) || within(candidate, p.ownFolder) || within(p.ownFolder, candidate) { return false }
            for folder in protectedFolders(p) where same(candidate, folder) || within(folder, candidate) { return false }
            for other in others where same(candidate, other) || within(other, candidate) { return false }
        }
        return true
    }

    /// The entry's install folder as a plain path: InstallLocation without its quotes and trailing backslash.
    public static func installFolder(_ entry: WinInstalled) -> String? {
        guard var folder = entry.installLocation?.trimmingCharacters(in: .whitespaces), !folder.isEmpty else { return nil }
        folder = folder.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        while folder.hasSuffix("\\"), folder.count > 3 { folder.removeLast() }
        return WinDiskRules.isPlainPath(folder) ? folder : nil
    }

    /// Every other entry's install folder: a candidate equal to or above one of them is never offered, and an install
    /// folder two entries share (Epic Games' launcher and its online services) is not this entry's alone.
    public static func otherFolders(_ entry: WinInstalled, all: [WinInstalled]) -> [String] {
        all.filter { $0.id != entry.id }.compactMap(installFolder)
    }

    /// The names a program's folders are found by: its display name without version and bit marks, the same without the
    /// vendor's word in front, and the install folder's own name — only names specific enough not to hit others.
    public static func names(_ entry: WinInstalled) -> [String] {
        var out: [String] = []
        func add(_ n: String) {
            let t = n.trimmingCharacters(in: .whitespaces)
            if isSpecificName(t), !out.contains(where: { $0.lowercased() == t.lowercased() }) { out.append(t) }
        }
        let bare = bareName(entry.name)
        add(bare)
        if let vendor = vendorName(entry.publisher), bare.lowercased().hasPrefix(vendor.lowercased() + " ") {
            add(String(bare.dropFirst(vendor.count + 1)))
        }
        if let folder = installFolder(entry)?.split(separator: "\\").last { add(String(folder)) }
        return out
    }

    /// `Audacity 3.7.6` → `Audacity`, `Notepad++ (64-bit x64)` → `Notepad++`, `Microsoft Visual Studio Code (User)` →
    /// `Microsoft Visual Studio Code`: brackets dropped, then trailing words that are versions or bit marks.
    public static func bareName(_ name: String) -> String {
        var words = name.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
            .split(separator: " ").map(String.init)
        let marks: Set<String> = ["x64", "x86", "64-bit", "32-bit", "amd64", "arm64"]
        while let last = words.last, words.count > 1,
              marks.contains(last.lowercased()) || last.first.map({ $0.isNumber }) == true
                || (last.lowercased().hasPrefix("v") && last.dropFirst().first?.isNumber == true) {
            words.removeLast()
        }
        return words.joined(separator: " ")
    }

    /// The vendor's own name from a publisher line: `Discord Inc.` → `Discord`, `Valve Corporation` → `Valve`.
    public static func vendorName(_ publisher: String?) -> String? {
        guard var v = publisher?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        if let comma = v.firstIndex(of: ",") { v = String(v[..<comma]) }
        let tails = [" inc.", " inc", " llc", " ltd.", " ltd", " gmbh", " corporation", " corp.", " co.", " team",
                     " project", " foundation", " company", " international"]
        var cut = true
        while cut {
            cut = false
            for t in tails where v.lowercased().hasSuffix(t) { v = String(v.dropLast(t.count)); cut = true }
        }
        v = v.trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? nil : v
    }

    /// Every place a desktop program's traces may live, before the probe keeps those that exist. The install folder
    /// and the user's own Uninstall key are the entry's own (exact); folders and keys found by name are `.name`.
    /// Start menu shortcuts are the probe's: it reads each shortcut's target.
    public static func candidates(_ entry: WinInstalled, places p: WinPlaces) -> [WinPiece] {
        if entry.isStore {
            guard let family = entry.packageFamily, isSafePackageName(family) else { return [] }
            return [WinPiece(kind: .packageData, path: p.local + "\\Packages\\" + family, match: .exact)]
        }
        var out: [WinPiece] = []
        if let folder = installFolder(entry) { out.append(WinPiece(kind: .installFolder, path: folder, match: .exact)) }
        let vendors = [entry.publisher?.trimmingCharacters(in: .whitespaces), vendorName(entry.publisher)]
            .compactMap { $0 }.filter { isSpecificName($0) }
        for n in names(entry) {
            for (kind, base) in [(WinPiece.Kind.roaming, p.roaming), (.local, p.local), (.programData, p.programData)] {
                out.append(WinPiece(kind: kind, path: base + "\\" + n, match: .name))
                for v in vendors where v.lowercased() != n.lowercased() {
                    out.append(WinPiece(kind: kind, path: base + "\\" + v + "\\" + n, match: .name))
                }
            }
            out.append(WinPiece(kind: .local, path: p.local + "\\Programs\\" + n, match: .name))
            out.append(WinPiece(kind: .registry, path: "Software\\" + n, match: .name))
            for v in vendors where v.lowercased() != n.lowercased() {
                out.append(WinPiece(kind: .registry, path: "Software\\" + v + "\\" + n, match: .name))
            }
            // T83: the machine's twins, 64- and 32-bit (laptop 2026-12-05: 15 of 71 programs had one, Notepad++ both).
            for machine in ["SOFTWARE\\", "SOFTWARE\\WOW6432Node\\"] {
                out.append(WinPiece(kind: .machineRegistry, path: machine + n, match: .name))
                for v in vendors where v.lowercased() != n.lowercased() {
                    out.append(WinPiece(kind: .machineRegistry, path: machine + v + "\\" + n, match: .name))
                }
            }
            for menu in p.startMenus { out.append(WinPiece(kind: .startMenu, path: menu + "\\" + n, match: .name)) }
        }
        if entry.source == .user {
            out.append(WinPiece(kind: .registry, path: uninstallKey + "\\" + entry.key, match: .exact))
        }
        return unique(out)
    }

    /// The user's Uninstall key below HKEY_CURRENT_USER.
    public static let uninstallKey = #"Software\Microsoft\Windows\CurrentVersion\Uninstall"#

    /// A registry key Steinra may remove: below HKCU\Software, at least one name below a vendor key, never Microsoft's,
    /// Windows' or the Classes tree, nor the Uninstall key itself.
    public static func isOfferedKey(_ key: String) -> Bool {
        let parts = key.split(separator: "\\", omittingEmptySubsequences: false).map { $0.lowercased() }
        guard parts.count >= 2, parts[0] == "software", parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !key.contains("/") else { return false }
        if key.lowercased().hasPrefix(uninstallKey.lowercased() + "\\") { return parts.count == 6 }
        return !["microsoft", "classes", "policies", "wow6432node", "windows", "clients", "registeredapplications"].contains(parts[1])
    }

    /// Whether a piece starts ticked: the entry's own pieces, unless what is left holds programs (`holdsPrograms`: an
    /// `.exe` inside) — Epic's launcher names `C:\Program Files\Epic Games`, which also holds Unreal Engine, so a
    /// folder with programs in it is the owner's choice, never a default.
    /// T83's kinds start unticked whatever found them (owner 2026-11-29: unticked leftovers).
    public static func ticked(_ piece: WinPiece, holdsPrograms: Bool) -> Bool {
        piece.match == .exact && !holdsPrograms && piece.registration == nil
    }

    /// The page's ticks after a look, by the Mac's rule: a piece seen before keeps the owner's tick, a new one starts
    /// ticked by default, and a piece no longer found loses its tick. Ticks exist only once the uninstaller has run
    /// (`uninstalled`): a look before it neither ticks nor marks a piece seen, so its defaults - made while the program
    /// was installed, and never shown - cannot freeze the ones the look after the uninstall makes.
    public static func ticks(found: [WinFoundPiece], uninstalled: Bool, ticked: Set<String>,
                             seen: Set<String>) -> (ticked: Set<String>, seen: Set<String>) {
        guard uninstalled else { return (ticked, seen) }
        var ticked = ticked, seen = seen
        for f in found where seen.insert(f.id).inserted && f.tickedByDefault { ticked.insert(f.id) }
        return (ticked.intersection(found.map(\.id)), seen)
    }

    /// Whether the chosen program is still installed: Windows still lists its desktop entry, and the entry's uninstaller
    /// as it reads now is there (`uninstallKeyRefusal`; Windows Installer's products count as there). An entry whose
    /// uninstaller is gone is a leftover Settings lists for ever, not an installed program. A Store app's removal
    /// answers for itself, and a portable program is never listed.
    public static func isStillInstalled(_ entry: WinInstalled, listed: [WinInstalled], exists: (String) -> Bool) -> Bool {
        guard [.machine, .machine32, .user].contains(entry.source), let now = listed.first(where: { $0.id == entry.id }) else { return false }
        return uninstallKeyRefusal(uninstallCommand: now.uninstallCommand, name: now.name, exists: exists) != nil
    }

    /// Whether moving the piece asks Windows for an administrator: anything outside the user's own folders.
    public static func needsAdmin(_ piece: WinPiece, places p: WinPlaces) -> Bool {
        if let registration = piece.registration { return WinGoneRules.needsAdmin(registration, places: p) }
        guard piece.kind != .registry else { return false }
        return !within(piece.path, p.home)
    }

    /// The shortcuts in the Start menu that start something inside the install folder: the entry's own.
    public static func isOwnShortcut(target: String, installFolder: String?) -> Bool {
        guard let installFolder else { return false }
        return within(target, installFolder)
    }

    static let genericNames: Set<String> = ["google", "microsoft", "apple", "adobe", "mozilla", "app", "apps", "helper",
                                            "updater", "update", "data", "cache", "caches", "logs", "settings",
                                            "nvidia", "nvidia corporation", "intel", "amd", "windows", "programs",  // not words: folder names
                                            "packages", "temp", "common files", "program files", "bin", "tools",  // not words: folder names
                                            "driver", "drivers", "installer", "setup", "uninstall", "sdk", "runtime"]

    public static func isSpecificName(_ name: String) -> Bool {
        name.count >= 3 && !genericNames.contains(name.lowercased())
            && !name.contains(where: { "\\/:*?\"<>|".contains($0) }) && !name.hasSuffix(".") && !name.hasSuffix(" ")
    }

    /// `a` strictly inside `b`, without case, as Windows compares paths.
    public static func within(_ a: String, _ b: String) -> Bool { WinDiskRules.relative(a, to: b) != nil }
    static func same(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }

    static func unique(_ pieces: [WinPiece]) -> [WinPiece] {
        var seen = Set<String>(), out: [WinPiece] = []
        for p in pieces.sorted(by: { $0.match == .exact && $1.match != .exact }) where seen.insert(p.id).inserted { out.append(p) }
        return out
    }
}
