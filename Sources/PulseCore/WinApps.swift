import Foundation

/// One app winget can update (T94 part 2, DECISIONS "T94": apps through winget, chosen one by one). Read from
/// `winget upgrade`'s table; `folder` is the installed program's own folder (`WinApps.programFolder`), used to see
/// whether it is running before an update.
public struct WinAppUpdate: Equatable, Sendable {
    public var name: String
    /// winget's package id (`Git.Git`, a Store id `XP8K0J757HHRDW`): what the install is told to update.
    public var id: String
    public var version: String
    public var available: String
    /// `winget` or `msstore`; nil when the table has no Source column.
    public var source: String?
    public var folder: String?
    /// Other installed programs' folders inside `folder` (T110: Rockstar's launcher names `D:\SteamLibrary`, where eight
    /// Steam games have their own): a program running in one of them is that program's, not this app's.
    public var othersInside: [String]

    public init(name: String, id: String, version: String, available: String, source: String? = nil, folder: String? = nil,
                othersInside: [String] = []) {
        self.name = name; self.id = id; self.version = version; self.available = available
        self.source = source; self.folder = folder; self.othersInside = othersInside
    }
}

/// What one `winget upgrade --id` came to, from its exit code (winget's returnCodes.md, read 2026-11-29).
public enum WinAppOutcome: Equatable, Sendable {
    case installed
    case needsRestart
    case cancelled
    /// The app, or a file of it, was in use.
    case inUse
    /// winget no longer offers an upgrade for it (installed elsewhere meanwhile).
    case notOffered
    case failed(code: Int32)
}

public enum WinApps {
    /// The list's flags: unknown versions too, the source's terms accepted (winget asks once per source before it lists
    /// anything), never a question on the console Steinra cannot answer.
    public static let listArguments = ["upgrade", "--include-unknown", "--accept-source-agreements", "--disable-interactivity"]  // not words: winget flags

    /// winget's exit code for "No applicable update found": an empty list, not a failure.
    public static let nothingToUpgrade = Int32(bitPattern: 0x8A15_002B)

    /// One app's update. `--exact` and `--source` so no other package can match; the package's terms are accepted
    /// because the person's Install after the confirmation, which says so, is that acceptance (DECISIONS "Agent, T94
    /// part 2"). Never `--force`: winget's own checks (hash, applicability) stay on. `--include-unknown` as the list has
    /// it: winget refuses to upgrade a package whose installed version it cannot read without it, and the list offers
    /// those (T113).
    public static func installArguments(_ app: WinAppUpdate) -> [String] {
        var arguments = ["upgrade", "--id", app.id, "--exact"]  // not words: winget flags
        if let source = app.source { arguments += ["--source", source] }  // not words: a winget flag
        return arguments + ["--include-unknown", "--accept-source-agreements", "--accept-package-agreements",  // not words: winget flags
                            "--disable-interactivity"]  // not words: a winget flag
    }

    /// A winget package id: letters, digits and `.-_+` only, so it is one command-line word and never a flag.
    public static func isPackageID(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, first != "-" else { return false }
        return text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".-_+".unicodeScalars.contains($0)) }
    }

    public static func outcome(exitCode: Int32) -> WinAppOutcome {
        switch UInt32(bitPattern: exitCode) {
        case 0: .installed
        case 0x8A15_0109, 0x8A15_010B: .needsRestart  // reboot required to finish / reboot initiated
        case 0x8A15_010C, 0x8A15_0005: .cancelled  // cancelled by the user / by a signal
        case 0x8A15_0101, 0x8A15_0103, 0x8A15_0111: .inUse  // package in use / file in use / in use by another app
        case 0x8A15_002B, 0x8A15_0014: .notOffered  // no applicable update / no installed package found
        default: .failed(code: exitCode)
        }
    }

    // MARK: - Is it running?

    /// The installed program's folder for a row: winget's name is the Uninstall entry's DisplayName or the Store
    /// package's name (cut with "…" when long). nil when no entry, or entries with different folders, match - then
    /// nothing is asked about it. `othersInside`: every other entry's folder inside it.
    public static func folder(for app: WinAppUpdate, among installed: [WinInstalled], msiExes: [String: [String]],
                              places: WinPlaces) -> (folder: String, othersInside: [String])? {
        let name = app.name.trimmingCharacters(in: .whitespaces)
        let cut = name.hasSuffix("…") ? String(name.dropLast()) : nil
        func matches(_ entry: WinInstalled) -> Bool {
            if let cut { return entry.name.lowercased().hasPrefix(cut.lowercased()) }
            return entry.name.caseInsensitiveCompare(name) == .orderedSame
        }
        var folders: [String: String] = [:]
        for entry in installed where matches(entry) {
            if let f = programFolder(entry, msiExes: msiExes, places: places) { folders[f.lowercased()] = f }
        }
        guard folders.count == 1, let folder = folders.values.first else { return nil }
        let inside = installed.filter { !matches($0) }.compactMap { programFolder($0, msiExes: msiExes, places: places) }
            .filter { WinDiskRules.relative($0, to: folder) != nil }
        return (folder, Array(Set(inside)).sorted())
    }

    /// An installed entry's own folder (T110), from the first clue that names one: InstallLocation (a Store app's
    /// package folder), else the folder its icon and its uninstaller share - Notepad++, OBS and Antigravity write those
    /// and no InstallLocation - else, for a Windows Installer product, the folder its registered programs share
    /// (`msiExes`, product code -> the .exe files Windows Installer's component records name; Node.js, Azure CLI, MySQL
    /// Workbench). A folder many programs share - Program Files, the installers' Package Caches, Windows, the home and its
    /// AppData folders - is no program's own. Laptop 2026-12-05: 17 of winget's 21 rows get one, against 9 by
    /// InstallLocation alone; the rest are winget's own App Installer and shared runtimes (VC++, .NET).
    public static func programFolder(_ entry: WinInstalled, msiExes: [String: [String]], places: WinPlaces) -> String? {
        if let own = entry.installLocation.flatMap(cleanFolder), !isShared(own, places) { return own }
        let icon = entry.displayIcon.flatMap(iconFile).flatMap(parent)
        let remover = entry.uninstallCommand.flatMap(WinUninstallRules.launch).flatMap { parent($0.file) }
        let near = [icon, remover].compactMap { $0 }.filter { !isShared($0, places) }
        if near.count == 2, let both = common(near), !isShared(both, places) { return both }
        if let one = near.first { return one }
        guard let code = msiProductCode(entry), let exes = msiExes[code] else { return nil }
        let folders = exes.compactMap(parent).filter { !isShared($0, places) }
        guard let shared = common(folders), !isShared(shared, places) else { return nil }
        return shared
    }

    /// T112: the product codes whose programs Windows Installer's records are read for - every entry's own, and every
    /// part of an installer bundle (`parts`: a dependency provider key, upper case -> the product codes that name it as
    /// their dependent).
    public static func msiCodes(_ installed: [WinInstalled], parts: [String: [String]]) -> Set<String> {
        Set(installed.compactMap(msiProductCode) + installed.flatMap { $0.bundleProvider.flatMap { parts[$0.uppercased()] } ?? [] })
    }

    /// T112: an installer bundle's programs are its parts' (the Swift toolchain: a WiX Burn bundle whose own records
    /// name no program, nine per-user MSI parts that name swift.exe, lldb.exe, …): `exes` with each bundle entry's code
    /// given its parts' files. A bundle names itself as its own dependent; that is no part.
    public static func withBundles(_ exes: [String: [String]], installed: [WinInstalled],
                                   parts: [String: [String]]) -> [String: [String]] {
        var out = exes
        for entry in installed {
            guard let provider = entry.bundleProvider, let code = msiProductCode(entry),
                  let members = parts[provider.uppercased()] else { continue }
            let files = members.filter { $0 != code }.flatMap { exes[$0] ?? [] }
            if !files.isEmpty { out[code, default: []] += files }
        }
        return out
    }

    /// What an app's update meets among its own running programs, as Free up memory's rows know them.
    public enum Open: Equatable, Sendable {
        /// One a normal quit reaches: the page offers its Quit, and the update waits for the next Install.
        case quitHere(WinFreeUp.Row)
        /// One Steinra never quits and he can: Claude, or a program that holds a Claude Code session, which its update may end. The update waits.
        case quitFirst
        /// None, or only programs without a window, which nobody can quit: "Quit it first" kept their update away for good (T223). The question
        /// comes and names them, and says of each that holds a job that it does.
        case inBackground([WinFreeUp.Row])
    }

    /// Whether a Claude Code session runs in one of them: his quit ends it too, and of a "Node.js" that is open nothing on his screen told him so (T223, G3-2).
    /// - sessions: as `open` takes them; nil, not read, says nothing.
    public static func holdsSession(_ rows: [WinFreeUp.Row], _ sessions: Set<UInt32>?) -> Bool {
        sessions.map { held in rows.contains { !held.isDisjoint(with: $0.program.pids) } } ?? false
    }

    /// - sessions, jobs: the processes Claude Code sessions run as and under, and those of every row on My jobs with what stands above them. By the name
    ///   `claude` alone, an npm session's node.exe was "in the background" to an update of Node.js, and so was a render's python.exe (T223, G3-2).
    ///   nil: they could not be read, so each may hold a job.
    public static func open(_ rows: [WinFreeUp.Row], sessions: Set<UInt32>?, jobs: Set<UInt32>?) -> Open {
        if let row = rows.first(where: \.canQuit) { return .quitHere(row) }
        guard rows.allSatisfy({ $0.note == .noWindow }), !holdsSession(rows, sessions) else { return .quitFirst }
        return .inBackground(rows.map { row in
            var row = row
            if !(jobs?.isDisjoint(with: row.program.pids) ?? false) { row.note = .mayRunAJob }
            return row
        })
    }

    /// The running programs whose executable sits in `folder`, except those in another program's folder inside it.
    public static func running(in folder: String, _ programs: [WinProgram], othersInside: [String]) -> [WinProgram] {
        let root = folder.lowercased() + "\\", others = othersInside.map { $0.lowercased() + "\\" }
        return programs.compactMap { p in
            p.part { place in
                let path = place.lowercased()
                return path.hasPrefix(root) && !others.contains { path.hasPrefix($0) }
            }
        }
    }

    /// A Windows Installer product's code, which is its Uninstall key's name: `{7D82F772-C4C9-…}`, upper case. An
    /// installer bundle's key has the same shape: its own records name no program, its parts' do (`withBundles`).
    public static func msiProductCode(_ entry: WinInstalled) -> String? {
        guard entry.source == .machine || entry.source == .machine32 || entry.source == .user else { return nil }
        return productCode(entry.key)
    }

    /// `{7D82F772-C4C9-…}` in any case -> upper case; nil for anything else.
    public static func productCode(_ k: String) -> String? {
        let groups = k.dropFirst().dropLast().split(separator: "-", omittingEmptySubsequences: false).map(\.count)
        guard k.hasPrefix("{"), k.hasSuffix("}"), groups == [8, 4, 4, 4, 12],
              k.dropFirst().dropLast().allSatisfy({ $0 == "-" || $0.isHexDigit }) else { return nil }
        return k.uppercased()
    }

    /// How Windows Installer's registry writes a product code (the component records' value names): each of the first
    /// three groups reversed, each later byte's two digits swapped. `{00E7FE65-2A5B-42F9-844F-E6CF421A59BA}` ->
    /// `56EF7E00B5A29F2448F46EFC24A195AB`.
    public static func packedCode(_ code: String) -> String? {
        guard let canonical = productCode(code) else { return nil }
        let hex = Array(canonical.filter { $0.isHexDigit })
        var out = String(hex[0..<8].reversed()) + String(hex[8..<12].reversed()) + String(hex[12..<16].reversed())
        for i in stride(from: 16, to: 32, by: 2) { out.append(hex[i + 1]); out.append(hex[i]) }
        return out
    }

    /// An install folder as a path to compare: quotes and a closing "\" off; nil for a drive root, a relative path or
    /// nothing, which would hold every program.
    static func cleanFolder(_ raw: String) -> String? {
        var folder = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\" ").union(.whitespaces))
        while folder.hasSuffix("\\") { folder.removeLast() }
        let u = Array(folder.unicodeScalars)
        guard u.count > 3, u[0].isASCII, u[0].properties.isAlphabetic, u[1] == ":", u[2] == "\\" else { return nil }
        return folder
    }

    /// DisplayIcon's file: quoted or not, without its `,<index>`.
    static func iconFile(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("\""), let close = s.dropFirst().firstIndex(of: "\"") { s = String(s[s.index(after: s.startIndex)..<close]) }
        if let comma = s.lastIndex(of: ","), s[s.index(after: comma)...].allSatisfy({ $0.isNumber || $0 == "-" }) {
            s = String(s[..<comma])
        }
        return s.isEmpty ? nil : s
    }

    /// The folder a file sits in; nil when that is no plain folder.
    static func parent(_ file: String) -> String? {
        guard let slash = file.lastIndex(of: "\\") else { return nil }
        return cleanFolder(String(file[..<slash]))
    }

    /// The deepest folder every one of `folders` sits in or is; nil when they share only a drive, or there are none.
    static func common(_ folders: [String]) -> String? {
        guard let first = folders.first else { return nil }
        var parts = first.split(separator: "\\").map(String.init)
        for f in folders.dropFirst() {
            let other = f.split(separator: "\\").map { $0.lowercased() }
            var n = 0
            while n < parts.count, n < other.count, parts[n].lowercased() == other[n] { n += 1 }
            parts = Array(parts.prefix(n))
        }
        return parts.count > 1 ? cleanFolder(parts.joined(separator: "\\")) : nil
    }

    /// Folders that hold many programs, never one program's own: Windows and the installer caches wholly.
    static func isShared(_ folder: String, _ p: WinPlaces) -> Bool {
        let f = folder.lowercased()
        let exact = [p.programFiles, p.programFilesX86, p.programData, p.home, p.roaming, p.local, p.local + "\\Programs",
                     p.home + "\\AppData", p.programFiles + "\\WindowsApps", p.programFiles + "\\Common Files",  // not words: paths
                     p.programFilesX86 + "\\Common Files"].map { $0.lowercased() }  // not words: a path
        // The installers' caches, ProgramData's and the user's own (T112: a per-user bundle's icon and uninstaller sit
        // in `%LOCALAPPDATA%\Package Cache\{bundle}`, where no program of it runs).
        let wholly = [p.windows, p.programData + "\\Package Cache", p.local + "\\Package Cache"].map { $0.lowercased() }  // not words: paths
        return exact.contains(f) || wholly.contains { f == $0 || f.hasPrefix($0 + "\\") }
    }

    // MARK: - The list

    /// The apps `winget upgrade` lists, from its output: each table is read by its own header's column positions, never
    /// its words (they follow Windows' language). nil when no table could be read - unknown, never "nothing to update";
    /// the caller tells an empty answer by `nothingToUpgrade`.
    public static func parse(_ output: String) -> [WinAppUpdate]? {
        // Swift reads "\r\n" as one Character, so line ends become "\n" first; a console spinner then rewrites its line
        // with a lone "\r", and only what follows the last one shows.
        let lines = output.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0.split(separator: "\r", omittingEmptySubsequences: false).last ?? "") }
        var apps: [WinAppUpdate] = []
        var tables = 0
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let isRule = line.count >= 10 && line.allSatisfy { $0 == "-" }
            guard isRule, index > 0 else { index += 1; continue }
            var rows: [[Character]] = []
            var next = index + 1
            while next < lines.count, !lines[next].trimmingCharacters(in: .whitespaces).isEmpty {
                rows.append(cells(lines[next]))
                next += 1
            }
            guard let starts = columns(header: cells(lines[index - 1]), rows: rows), starts.count == 4 || starts.count == 5 else {
                return nil
            }
            tables += 1
            for row in rows {
                let fields = starts.indices.map { column -> String in
                    let from = starts[column], to = column + 1 < starts.count ? starts[column + 1] : row.count
                    guard from < row.count else { return "" }
                    return String(row[from..<min(to, row.count)].filter { $0 != wideFiller }).trimmingCharacters(in: .whitespaces)
                }
                // A summary line ("20 upgrades available.") has words in the first column only.
                guard !fields[0].isEmpty, isPackageID(fields[1]), !fields[2].isEmpty, !fields[3].isEmpty else { continue }
                apps.append(WinAppUpdate(name: fields[0], id: fields[1], version: fields[2], available: fields[3],
                                         source: starts.count == 5 && !fields[4].isEmpty ? fields[4] : nil))
            }
            index = next
        }
        return tables > 0 ? apps : nil
    }

    /// Stands in for a wide character's second cell, so columns are counted as winget pads them.
    private static let wideFiller: Character = "\u{0}"

    private static func cells(_ line: String) -> [Character] {
        line.flatMap { character -> [Character] in
            guard let scalar = character.unicodeScalars.first else { return [character] }
            return isWide(scalar.value) ? [character, wideFiller] : [character]
        }
    }

    /// East Asian wide and full-width letters take two console cells.
    private static func isWide(_ v: UInt32) -> Bool {
        (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0xFE30...0xFE4F).contains(v) || (0xFF00...0xFF60).contains(v)
            || (0xFFE0...0xFFE6).contains(v) || (0x1_F300...0x1_F64F).contains(v) || (0x2_0000...0x3_FFFD).contains(v)
    }

    /// Where each column starts: a header word that follows a space, kept only where every row also has a space (or
    /// nothing) just before it and some row's value begins there (values are written from the column's start) - so the
    /// second word of a two-word title ("Verfügbare Version") is no column of its own.
    /// Only rows that reach the header's last word decide: a summary line ("20 upgrades available.") is not a row.
    private static func columns(header: [Character], rows all: [[Character]]) -> [Int]? {
        guard !header.isEmpty, header[0] != " " else { return nil }
        let end = header.lastIndex { $0 != " " } ?? 0
        let last = header[...end].lastIndex { $0 == " " }.map { $0 + 1 } ?? 0
        let rows = all.filter { $0.count > last }
        var starts = [0]
        for p in 1..<header.count where header[p] != " " && header[p - 1] == " " {
            let spaceBefore = rows.allSatisfy { p - 1 >= $0.count || $0[p - 1] == " " }
            let valueStarts = rows.contains { p < $0.count && $0[p] != " " }
            if spaceBefore && valueStarts { starts.append(p) }
        }
        return starts
    }
}
