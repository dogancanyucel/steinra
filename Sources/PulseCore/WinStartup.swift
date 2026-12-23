import Foundation

/// Open at login on Windows (T51): what starts by itself when the owner signs in, read from the six places Windows'
/// own Settings > Apps > Startup lists, and the one switch Steinra may flip. Pure facts in, decisions out, so the rules
/// are tested on both machines; PulseWinProbes reads the registry and the folders and writes the switch. The owner's
/// rules are the Mac's (2026-11-12): list what starts at login, quit it, keep it from starting, nothing without a
/// confirmation, never an admin prompt (DECISIONS "T51 Open at login").
public enum WinStartupSource: String, Sendable, CaseIterable {
    /// HKCU Run, HKLM Run, HKLM's 32-bit Run (WOW6432Node), the user's and every user's Startup folder, packaged
    /// (Store) apps' startup tasks, and Steinra's own Task Scheduler task (T98), which Settings does not list.
    case userRun, machineRun, machineRun32, userFolder, commonFolder, storeApp, steinraTask

    /// Steinra switches off only what the signed-in user owns, as Settings writes it for them: the user's Run values
    /// and Startup folder, and Steinra's own task, which nothing else lists. Every-user entries live under HKLM, which
    /// needs an admin's rights to write (the owner's first message: no admin prompt), and a packaged app's task is
    /// changed only through its own package's API.
    public var canSwitch: Bool { self == .userRun || self == .userFolder || self == .steinraTask }

    /// Where Windows records whether the entry is on: the StartupApproved value's key under Explorer (HKCU for the
    /// user's own sources, HKLM for the rest). Store tasks keep their own `State`, Steinra's task its `Enabled`.
    public var approvedKey: String? {
        switch self {
        case .userRun, .machineRun: "Run"
        case .machineRun32: "Run32"
        case .userFolder, .commonFolder: "StartupFolder"
        case .storeApp, .steinraTask: nil
        }
    }
}

public enum WinStartupState: Sendable, Equatable { case on, off }

public struct WinStartupItem: Sendable, Equatable, Identifiable {
    public var source: WinStartupSource
    /// What the switch is written under: the Run value's name, the shortcut's file name, or the package family and
    /// task id of a Store app.
    public var key: String
    /// What the row shows (`WinStartup.displayName`, `storeName`).
    public var name: String
    /// What starts: the Run value's command line, the shortcut's own path, or a Store package's folder.
    public var command: String
    /// The program file it starts, when known: Quit now matches it against the running programs. For a Store app,
    /// the package folder every one of its programs runs from.
    public var program: String?
    public var state: WinStartupState
    /// false when the program's file is gone, so Windows starts nothing at sign-in and says nothing about it; nil when
    /// there is no single file to look for (a Store app, a command Steinra could not split).
    public var fileFound: Bool?

    public var id: String { source.rawValue + ":" + key }

    public init(source: WinStartupSource, key: String, name: String, command: String, program: String?,
                state: WinStartupState, fileFound: Bool?) {
        self.source = source; self.key = key; self.name = name; self.command = command; self.program = program
        self.state = state; self.fileFound = fileFound
    }
}

public enum WinStartup {
    /// Steinra's Task Scheduler task, which starts it at sign-in (T98, owner 2026-12-04): install.ps1 registers it
    /// under this name with this argument, so a second copy started while one runs shows nothing. A task, not a Run
    /// value: on 2026-12-04 23:19 Windows' Run pass started neither Steinra nor SecurityHealth (DECISIONS "T98").
    public static let steinraTaskName = "Steinra"  // not words: a task's name
    public static let steinraTaskArgument = "--background"

    /// Whether a task is on, from `schtasks /query /xml`: Windows writes `<Enabled>false</Enabled>` in the task's
    /// `<Settings>` when it is off and leaves it out when on (measured 2026-12-04); a trigger's own `<Enabled>` does not
    /// count. nil for text that is not a task's XML (an error message, an empty answer): unknown, never on.
    public static func taskState(xml: String) -> WinStartupState? {
        guard xml.contains("<Task"), let open = xml.range(of: "<Settings>"),
              let close = xml.range(of: "</Settings>", range: open.upperBound..<xml.endIndex) else { return nil }
        let settings = xml[open.upperBound..<close.lowerBound].filter { !$0.isWhitespace }
        return settings.contains("<Enabled>false</Enabled>") ? .off : .on
    }

    /// The task's first program and its arguments as one command line ("\"C:\\...\\Steinra.exe\" --background"), from
    /// its XML, entities undone. nil when it starts no program.
    public static func taskCommand(xml: String) -> (command: String, program: String)? {
        guard let program = element("Command", in: xml), !program.isEmpty else { return nil }
        let arguments = element("Arguments", in: xml) ?? ""
        return ("\"" + program + "\"" + (arguments.isEmpty ? "" : " " + arguments), program)
    }

    /// The text of the first `<name>` in a task's XML, entities undone; nil without one.
    static func element(_ name: String, in xml: some StringProtocol) -> String? {
        guard let open = xml.range(of: "<" + name + ">"),
              let close = xml.range(of: "</" + name + ">", range: open.upperBound..<xml.endIndex) else { return nil }
        return xml[open.upperBound..<close.lowerBound]
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespaces)
    }

    /// One thing a task does: it runs a program, or calls a COM class out of a library.
    public enum TaskAction: Sendable, Equatable {
        case runs(program: String, arguments: String, folder: String)
        case calls(classID: String, data: String)
    }

    /// Everything a task does, in its order. The page names the first; a task whose first program is gone and whose second is there still works, and stood as
    /// a removed program's leftover, ticked (T223).
    public static func taskActions(xml: String) -> [TaskAction] {
        guard let open = xml.range(of: "<Actions"), let close = xml.range(of: "</Actions>", range: open.upperBound..<xml.endIndex) else { return [] }
        var rest = xml[open.upperBound..<close.lowerBound], out: [TaskAction] = []
        // With what ends the tag's name: `<ExecutionTimeLimit>` begins as `<Exec>` does.
        while let tag = rest.range(of: "<(Exec|ComHandler)[ >]", options: .regularExpression) {
            let runs = rest[tag].hasPrefix("<Exec")
            let end = rest.range(of: runs ? "</Exec>" : "</ComHandler>", range: tag.upperBound..<rest.endIndex) ?? rest.endIndex..<rest.endIndex
            let body = rest[tag.upperBound..<end.lowerBound]
            if runs {
                out.append(.runs(program: element("Command", in: body) ?? "", arguments: element("Arguments", in: body) ?? "",
                                 folder: element("WorkingDirectory", in: body) ?? ""))
            } else {
                out.append(.calls(classID: element("ClassId", in: body) ?? "", data: element("Data", in: body) ?? ""))
            }
            rest = rest[end.upperBound...]
        }
        return out
    }

    /// A StartupApproved value says off when its first byte's lowest bit is set: Settings and Task Manager write 03 to
    /// turn an entry off and 02 to turn it on; 07 and 06 are the same with a bit Windows sets for its own entries (the
    /// laptop's SecurityHealth reads 07, off). No value means on: an entry nobody switched starts.
    public static func state(approved bytes: [UInt8]?) -> WinStartupState {
        guard let first = bytes?.first else { return .on }
        return first & 1 == 1 ? .off : .on
    }

    /// A Store app's startup task: 2 enabled, 4 enabled by policy; 0 disabled (the app's default), 1 by the user, 3 by
    /// policy (Windows' `StartupTaskState`). Any other number is not a state Windows defines.
    public static func storeState(_ value: UInt32) -> WinStartupState? {
        switch value {
        case 2, 4: .on
        case 0, 1, 3: .off
        default: nil
        }
    }

    /// The value Settings writes to turn an entry off: 03 00 00 00, then the moment as a FILETIME (100 ns steps since
    /// 1601), little-endian.
    public static func offBytes(fileTime: UInt64) -> [UInt8] {
        [3, 0, 0, 0] + (0..<8).map { UInt8(truncatingIfNeeded: fileTime >> (8 * UInt64($0))) }
    }

    /// The program a Run command starts, by its text alone (`WinUninstallRules.split`; Docker writes `C:\...\Docker Desktop.exe` with the space
    /// unquoted). nil for an empty command, or one whose text does not tell. Whether it is there: `located(fromCommand:)`.
    public static func program(fromCommand command: String) -> String? { WinUninstallRules.split(command)?.file }

    /// The program a whole command line starts and whether it is there: the one its text names, and when no file is at that, every other way Windows reads a
    /// path without quotes (`WinUninstallRules.readings`). The text alone cut `C:\Program Files\Booking.com App\app.exe` after ".com" and
    /// `C:\Tools\nircmd exec hide app.exe` after ".exe": the entry of a program that is there read as a gone one's, ticked, and was removed (T223).
    /// Gone only when every reading surely is; one that cannot be told leaves the whole unknown. A folder on the way to the program
    /// (`C:\Program Files\Foo` before ` Bar\app.exe`) is not the program; one the line ends with is what Explorer opens.
    /// nil for a line nothing can be read from: empty, or an unclosed quote.
    public static func located(fromCommand command: String, look: (String) -> Bool?, isFolder: (String) -> Bool,
                               search: (String) -> String?) -> (program: String, found: Bool?)? {
        let readings = WinUninstallRules.readings(command), text = program(fromCommand: command)
        guard let named = text ?? WinUninstallRules.beforeSwitch(readings) else { return nil }
        let first = readings.filter { $0.file == text }, others = readings.filter { $0.file != text }
        var opened: String?
        for (path, rest) in (first.isEmpty ? text.map { [(file: $0, rest: "")] } ?? [] : first) + others {
            var folder = false
            let at = located(path, look: { file in
                let there = look(file)
                guard there == true, isFolder(file) else { return there }
                folder = true
                return false
            }, search: search)
            if at.found == true { return at }
            if at.found == nil { return (named, nil) }
            if folder, opened == nil, !rest.contains("\\") { opened = path }
        }
        return opened.map { ($0, true) } ?? (named, false)
    }

    /// Where a command's program is, as Windows' start finds it (T113): a whole path ("C:\..." or "\\server\...") by `look` - there, surely gone,
    /// or unknown - and, written without its ending, with each one Windows tries; a bare or relative name ("ctfmon.exe") through `search`, the
    /// places Windows looks when it starts one, and unknown when none holds it (a place Steinra does not search may); a name holding "%"
    /// unknown, a variable Windows may expand. Only a whole path whose file is surely not there reads as gone: before, a bare
    /// name was looked for in Steinra's own folder and the row said its file was gone, and so did one on an unplugged drive (T223).
    public static func located(_ program: String, look: (String) -> Bool?,
                               search: (String) -> String?) -> (program: String, found: Bool?) {
        if program.contains("%") { return (program, nil) }
        let chars = Array(program)
        guard program.hasPrefix(#"\\"#) || (chars.count >= 3 && chars[1] == ":" && chars[2] == "\\") else {
            return search(program).map { ($0, true) } ?? (program, nil)
        }
        let whole = WinUninstallRules.programEndings.contains { program.lowercased().hasSuffix($0) }
        for path in [program] + (whole ? [] : WinUninstallRules.triedEndings.map { program + $0 }) {
            guard let there = look(path) else { return (program, nil) }
            if there { return (path, true) }
        }
        return (program, false)
    }

    /// The row's name: the Run value's own name ("Discord", "Steam"), except an id like
    /// "com.todesktop.240506tnendbebc", where the program's description says what it is ("Diversion Desktop"), else
    /// its file name. Discord's value names the app while its program is "Update.exe", so the value name comes first.
    public static func displayName(valueName: String, description: String?, program: String?) -> String {
        let looksLikeID = !valueName.contains(" ") && valueName.filter { $0 == "." }.count >= 2
        guard looksLikeID else { return valueName }
        if let description = description?.trimmingCharacters(in: .whitespaces), !description.isEmpty { return description }
        if let file = program?.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last {
            let name = String(file)
            return name.lowercased().hasSuffix(".exe") ? String(name.dropLast(4)) : name
        }
        return valueName
    }

    /// The program a Startup folder file starts: a shortcut's target (`target`, read only from a ".lnk"); an ".exe"
    /// put there itself, which Windows starts as it is; nil for a script or a document, which another program opens.
    /// T113: an .exe there had no program, so its row never showed running or Quit now.
    public static func folderProgram(fileName: String, path: String, target: () -> String?) -> String? {
        let lower = fileName.lowercased()
        if lower.hasSuffix(".lnk") { return target() }
        return lower.hasSuffix(".exe") ? path : nil
    }

    /// A Startup folder entry's name: its file name without ".lnk".
    public static func shortcutName(_ fileName: String) -> String {
        fileName.lowercased().hasSuffix(".lnk") ? String(fileName.dropLast(4)) : fileName
    }

    /// The string `SHLoadIndirectString` resolves for a package's `ms-resource:` display name. Measured on the laptop
    /// 2026-11-27: "@{full?ms-resource:AppStoreName}" fails (0x80073B17), the full form with the package name and
    /// the Resources map works ("Windows Terminal", "MyASUS", "Intel® Graphics Command Center"). nil for a plain name.
    public static func resourceSource(fullName: String, displayName: String) -> String? {
        let prefix = "ms-resource:"
        guard displayName.hasPrefix(prefix) else { return nil }
        let key = String(displayName.dropFirst(prefix.count))
        let packageName = fullName.split(separator: "_").first.map(String.init) ?? fullName
        let uri: String
        if key.hasPrefix("//") { uri = prefix + key }
        else if key.hasPrefix("/") { uri = prefix + "//" + packageName + key }
        else if key.contains("/") { uri = prefix + "//" + packageName + "/" + key }
        else { uri = prefix + "//" + packageName + "/Resources/" + key }
        return "@{" + fullName + "?" + uri + "}"
    }

    /// A Store app's name when its display name could not be read: the package name's last part
    /// ("Microsoft.WindowsTerminal_8wekyb3d8bbwe" -> "WindowsTerminal").
    public static func storeName(family: String) -> String {
        let name = family.split(separator: "_").first.map(String.init) ?? family
        return name.split(separator: ".").last.map(String.init) ?? name
    }

    /// Whether a package's full name ("Name_Version_Arch_ResourceId_Publisher") belongs to a family
    /// ("Name_Publisher"), the name the startup tasks are filed under.
    public static func isFullName(_ fullName: String, of family: String) -> Bool {
        let f = family.split(separator: "_", omittingEmptySubsequences: false)
        let n = fullName.split(separator: "_", omittingEmptySubsequences: false)
        guard f.count == 2, n.count == 5 else { return false }
        return n[0].lowercased() == f[0].lowercased() && n[4].lowercased() == f[1].lowercased()
    }

    /// How many entries start and how many are kept off, for Open at login's tiles and Health's row; nil while a place
    /// could not be read, so a count is never short (T113: the page's tiles counted a partial read the line under them
    /// said may be missing items).
    public static func counts(_ items: [WinStartupItem], unreadPlaces: Int) -> (on: Int, off: Int)? {
        guard unreadPlaces == 0 else { return nil }
        // An entry whose file is gone starts nothing, though Windows has it on: its row says so (T215, the Mac's T206).
        return (items.count { $0.state == .on && $0.fileFound != false }, items.count { $0.state != .on })
    }

    /// The rows in the page's order: what starts first, then what is kept off, each by name.
    public static func sorted(_ items: [WinStartupItem]) -> [WinStartupItem] {
        items.sorted {
            if $0.state != $1.state { return $0.state == .on }
            let a = $0.name.lowercased(), b = $1.name.lowercased()
            return a != b ? a < b : $0.id < $1.id
        }
    }

    /// The running program a row's Quit now acts on: the one whose file is the row's program, or for a Store app, one
    /// running from inside its package folder. Paths compare without case, as Windows' do. A program in Windows' own
    /// folder is never matched: powershell.exe or rundll32.exe host many scripts and libraries, so an open one is not
    /// this entry's (the laptop's TempCleaner.lnk starts powershell.exe and read as running beside every shell).
    public static func running(_ item: WinStartupItem, among programs: [WinProgram], windowsFolder: String) -> WinProgram? {
        // Steinra's own row: Quit now there would quit the page it is drawn on.
        guard item.source != .steinraTask, let program = item.program?.lowercased(), !program.isEmpty,
              !WinFreeUp.isInside(program, folder: windowsFolder) else { return nil }
        if item.source == .storeApp {
            let folder = program.hasSuffix("\\") ? program : program + "\\"
            return programs.lazy.compactMap { $0.part { $0.lowercased().hasPrefix(folder) } }.first
        }
        return programs.lazy.compactMap { $0.part { $0.lowercased() == program } }.first
    }

    /// A Startup folder shortcut's target, read from the Shell Link file itself ([MS-SHLLINK] 2.1, 2.3, 2.4): the
    /// LinkInfo's local base path and its suffix, in UTF-16 when the shortcut carries it; without a LinkInfo, its
    /// relative path taken from `folder`, the shortcut's own (the laptop's TempCleaner.lnk, made by WScript, has only
    /// that and its shell items). nil when the shortcut names no local file or is not a shortcut at all; Quit now is
    /// then not offered.
    public static func shortcutTarget(_ data: [UInt8], folder: String, ansi: ([UInt8]) -> String? = { _ in nil }) -> String? {
        func u16(_ at: Int) -> Int? { at + 2 <= data.count ? Int(data[at]) | Int(data[at + 1]) << 8 : nil }
        func u32(_ at: Int) -> Int? {
            guard at + 4 <= data.count else { return nil }
            return Int(data[at]) | Int(data[at + 1]) << 8 | Int(data[at + 2]) << 16 | Int(data[at + 3]) << 24
        }
        func narrow(_ at: Int) -> String? {
            guard at < data.count, let end = data[at...].firstIndex(of: 0) else { return nil }
            return plain(Array(data[at..<end]))
        }
        // The system's code page, which Windows alone reads (`ansi`): as UTF-8 "D:\Café" was a broken path, and its program gone (T223).
        func plain(_ bytes: [UInt8]) -> String? { bytes.allSatisfy { $0 < 0x80 } ? String(decoding: bytes, as: UTF8.self) : ansi(bytes) }
        func wide(_ at: Int) -> String? {
            var units: [UInt16] = []
            var i = at
            while let unit = u16(i), unit != 0 { units.append(UInt16(unit)); i += 2 }
            return u16(i) == nil ? nil : String(decoding: units, as: UTF16.self)
        }
        guard u32(0) == 0x4C, let flags = u32(0x14) else { return nil }
        var at = 0x4C
        if flags & 0x1 != 0 { guard let size = u16(at) else { return nil }; at += 2 + size }  // HasLinkTargetIDList
        if flags & 0x2 != 0 {  // HasLinkInfo
            guard let infoSize = u32(at), let headerSize = u32(at + 4), let infoFlags = u32(at + 8),
                  let baseOffset = u32(at + 16), let suffixOffset = u32(at + 24) else { return nil }
            if infoFlags & 0x1 != 0 {  // VolumeIDAndLocalBasePath
                var base: String?, suffix: String?
                if headerSize >= 0x24, let wideBase = u32(at + 28), let wideSuffix = u32(at + 32) {
                    base = wide(at + wideBase); suffix = wide(at + wideSuffix)
                } else {
                    base = narrow(at + baseOffset); suffix = narrow(at + suffixOffset)
                }
                if base == nil || suffix == nil { return nil }  // there, and not to be read: unknown, never a part of it
                if let base, let suffix, !base.isEmpty { return base + suffix }
            }
            at += infoSize
        }
        // StringData: the name (HasName), then the relative path (HasRelativePath), each a count of characters and
        // the characters, UTF-16 when IsUnicode.
        guard flags & 0x8 != 0 else { return nil }
        let unicode = flags & 0x80 != 0
        func string(_ start: Int) -> (text: String?, next: Int)? {
            guard let count = u16(start) else { return nil }
            let length = unicode ? 2 * count : count, body = start + 2
            guard body + length <= data.count else { return nil }
            let bytes = Array(data[body..<body + length])
            let text = unicode ? String(decoding: stride(from: 0, to: length, by: 2).map { UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8 }, as: UTF16.self)
                               : plain(bytes)
            return (text, body + length)
        }
        if flags & 0x4 != 0 { guard let name = string(at) else { return nil }; at = name.next }
        guard let relative = string(at).flatMap({ $0.text }), !relative.isEmpty else { return nil }
        return resolve(relative, from: folder)
    }

    /// Every way the text of a file that starts something may be written: UTF-16 from its first byte and from its second (a shortcut's strings begin at any),
    /// and UTF-8, else the PC's code page (`ansi`). What is no text comes out as noise, which names no path.
    public static func texts(in data: [UInt8], ansi: ([UInt8]) -> String?) -> [String] {
        func wide(_ from: Int) -> String {
            String(decoding: stride(from: from, to: data.count - 1, by: 2).map { UInt16(data[$0]) | UInt16(data[$0 + 1]) << 8 }, as: UTF16.self)
        }
        return [wide(0), wide(1), String(bytes: data, encoding: .utf8) ?? ansi(data) ?? String(decoding: data, as: UTF8.self)]
    }

    /// Where a text names something on a drive: for each `X:\` in it (`X:/` and Git Bash's `/x/` too) every way to read how far the name goes, the longest
    /// first, "." and ".." folded. A line does not say where a path without quotes ends - `C:\My Scripts\a.ps1 -Quiet` and `C:\My Scripts -Quiet` are
    /// written alike - so whoever asks looks which of them is there. Right behind a quote a space belongs to the name.
    public static func paths(in text: String) -> [[String]] {
        let u = Array(text.utf16)
        func unit(_ at: Int) -> UInt16 { u.indices.contains(at) ? u[at] : 0 }
        func isLetter(_ at: Int) -> Bool { (0x41...0x5A).contains(unit(at) & 0xDF) && unit(at) < 0x80 }
        func isSlash(_ at: Int) -> Bool { unit(at) == 0x5C || unit(at) == 0x2F }
        // No path holds one of these: a control character, " < > | * ? and a second colon.
        func ends(_ c: UInt16) -> Bool { c < 0x20 || [0x22, 0x3C, 0x3E, 0x7C, 0x2A, 0x3F, 0x3A].contains(c) }
        // A path may hold one of these, and may end before it: a space & ' ) , ; = ] ` }
        let mayEnd: Set<UInt16> = [0x20, 0x26, 0x27, 0x29, 0x2C, 0x3B, 0x3D, 0x5D, 0x60, 0x7D]
        let mount = Array("/mnt/".utf16)  // not words: where Linux under Windows has the drives
        var out: [[String]] = []
        for at in u.indices where u[at] == 0x3A || u[at] == 0x2F {
            let drive: Int, from: Int
            if u[at] == 0x3A {  // "C:\Users", not the "p:/" of a web address
                guard isLetter(at - 1), isSlash(at + 1), !(unit(at + 1) == 0x2F && unit(at + 2) == 0x2F && isLetter(at - 2)) else { continue }
                (drive, from) = (at - 1, at + 1)
            } else {  // "/c/Users", "/mnt/c/Users"
                guard at == 0 || u[at - 1] != 0x3A && ends(u[at - 1]) || mayEnd.contains(u[at - 1]) || u[at - 1] == 0x28 else { continue }
                let letter = u[at...].starts(with: mount) ? at + mount.count : at + 1
                guard isLetter(letter), unit(letter + 1) == 0x2F else { continue }
                (drive, from) = (letter, letter + 1)
            }
            let isQuoted = unit(drive - 1) == 0x22, limit = min(u.count, from + 1024)
            // " /S" is a switch, not a folder: a slash behind a space ends the name too.
            let end = (from..<limit).first { ends(u[$0]) || u[$0] == 0x2F && u[$0 - 1] == 0x20 } ?? limit
            // Only a folder named by itself needs an early end, and no folder's name is this long; what lies deeper is inside it by any reading.
            let early = (from..<min(end, from + 300)).filter { mayEnd.contains(u[$0]) && !(isQuoted && u[$0] == 0x20) }
            var readings: [String] = []
            for stop in [end] + early.reversed() {
                var parts: [String] = []
                for part in u[from..<stop].split(whereSeparator: { $0 == 0x5C || $0 == 0x2F }) {
                    let name = String(decoding: part, as: UTF16.self).trimmingCharacters(in: .whitespaces)
                    if name == ".." { _ = parts.popLast() } else if !name.isEmpty, name != "." { parts.append(name) }
                }
                let path = String(decoding: [u[drive]], as: UTF16.self) + ":\\" + parts.joined(separator: "\\")
                if !parts.isEmpty, !readings.contains(path) { readings.append(path) }
            }
            if !readings.isEmpty { out.append(readings) }
        }
        return out
    }

    /// A relative path ("..\..\WINDOWS\x.exe") taken from a folder, its "." and ".." folded; a ".." at the drive stays
    /// there, as Windows folds it. A path that is already whole is returned as it is.
    public static func resolve(_ relative: String, from folder: String) -> String? {
        if relative.count >= 2 && Array(relative)[1] == ":" { return relative }
        var parts = folder.split(separator: "\\").map(String.init)
        guard !parts.isEmpty else { return nil }
        for part in relative.split(separator: "\\").map(String.init) {
            switch part {
            case ".": continue
            case "..": if parts.count > 1 { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return parts.joined(separator: "\\")
    }
}

/// A start outside the caller's job (laptop 2026-12-05): a waiting `steinra run` opens Steinra when it is closed, and
/// inside an agent's job object that does not allow breaking away, Steinra started there ended with the agent's job —
/// the 3D session killed job 107's client and Steinra went with it, so the dead request stayed first in line. Task
/// Scheduler starts a task's program from its own service, in no job of ours; a task deleted after its run leaves the
/// program running (measured: alive 3 s after the delete, parent svchost.exe).
public enum WinOutsideJob {
    /// A task name of its own per start, so two clients opening Steinra at once never delete each other's task.
    public static func taskName(pid: UInt32) -> String { ThisApp.name + " open \(pid)" }  // not words: a task's name

    /// The one-run task: the signed-in user's own, run only while signed in (the program shows on their desktop),
    /// no admin; priority 4, a normal process, as the sign-in task's (startup-task.ps1); no time limit, on battery too.
    /// It has no trigger: only the start that asked for it runs it.
    public static func taskXML(program: String, arguments: String, user: String) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        return """
        <?xml version="1.0" encoding="UTF-16"?>
        <Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
          <Principals><Principal id="Author"><UserId>\(esc(user))</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
          <Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy><DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries><StopIfGoingOnBatteries>false</StopIfGoingOnBatteries><ExecutionTimeLimit>PT0S</ExecutionTimeLimit><Priority>4</Priority><Enabled>true</Enabled></Settings>
          <Actions Context="Author"><Exec><Command>\(esc(program))</Command><Arguments>\(esc(arguments))</Arguments></Exec></Actions>
        </Task>
        """
    }
}

/// A task definition as a file `schtasks /Create /XML` reads: UTF-16 little-endian with its byte-order mark, the header
/// saying UTF-16. schtasks refuses UTF-8 with or without a mark ("unable to switch the encoding", "incorrect document
/// syntax", measured 2026-12-05), so T96's saved copy of a removed task, written as UTF-8, could not be taken back.
public enum WinTaskFile {
    public static func bytes(_ xml: String) -> [UInt8] {
        let text = xml.replacingOccurrences(of: "encoding=\"UTF-8\"", with: "encoding=\"UTF-16\"")
        return [0xFF, 0xFE] + text.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
    }
}
