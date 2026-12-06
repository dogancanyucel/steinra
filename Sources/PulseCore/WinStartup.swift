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
        func element(_ name: String) -> String? {
            guard let open = xml.range(of: "<" + name + ">"),
                  let close = xml.range(of: "</" + name + ">", range: open.upperBound..<xml.endIndex) else { return nil }
            return xml[open.upperBound..<close.lowerBound]
                .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&amp;", with: "&")
        }
        guard let program = element("Command")?.trimmingCharacters(in: .whitespaces), !program.isEmpty else { return nil }
        let arguments = element("Arguments")?.trimmingCharacters(in: .whitespaces) ?? ""
        return ("\"" + program + "\"" + (arguments.isEmpty ? "" : " " + arguments), program)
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

    /// The program a Run command starts: the quoted path, or an unquoted one up to its ".exe" (Docker writes
    /// `C:\...\Docker Desktop.exe` with the space unquoted), or the first word. nil for an empty command.
    public static func program(fromCommand command: String) -> String? {
        let text = command.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("\"") {
            let rest = text.dropFirst()
            guard let end = rest.firstIndex(of: "\"") else { return nil }
            let path = String(rest[..<end])
            return path.isEmpty ? nil : path
        }
        let lower = text.lowercased()
        var search = lower.startIndex
        while let hit = lower.range(of: ".exe", range: search..<lower.endIndex) {
            if hit.upperBound == lower.endIndex || lower[hit.upperBound] == " " {
                return String(text[..<text.index(text.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: hit.upperBound))])
            }
            search = hit.upperBound
        }
        return text.split(separator: " ").first.map(String.init)
    }

    /// Where a command's program is, as Windows' start finds it (T113): a whole path ("C:\..." or "\\server\...") as
    /// written, `found` from `exists`; a bare or relative name ("ctfmon.exe") through `search`, the places Windows looks
    /// when it starts one, and unknown when none holds it (a place Steinra does not search may); a name holding "%"
    /// unknown, a variable Windows may expand. Only a whole path whose file is not there reads as gone: before, a bare
    /// name was looked for in Steinra's own folder and the row said its file was gone.
    public static func located(_ program: String, exists: (String) -> Bool,
                               search: (String) -> String?) -> (program: String, found: Bool?) {
        if program.contains("%") { return (program, nil) }
        let chars = Array(program)
        let whole = program.hasPrefix(#"\\"#) || (chars.count >= 3 && chars[1] == ":" && chars[2] == "\\")
        if whole { return (program, exists(program)) }
        return search(program).map { ($0, true) } ?? (program, nil)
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
        let on = items.filter { $0.state == .on }.count
        return (on, items.count - on)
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
            return programs.first { $0.path.lowercased().hasPrefix(folder) }
        }
        return programs.first { $0.path.lowercased() == program }
    }

    /// A Startup folder shortcut's target, read from the Shell Link file itself ([MS-SHLLINK] 2.1, 2.3, 2.4): the
    /// LinkInfo's local base path and its suffix, in UTF-16 when the shortcut carries it; without a LinkInfo, its
    /// relative path taken from `folder`, the shortcut's own (the laptop's TempCleaner.lnk, made by WScript, has only
    /// that and its shell items). nil when the shortcut names no local file or is not a shortcut at all; Quit now is
    /// then not offered.
    public static func shortcutTarget(_ data: [UInt8], folder: String) -> String? {
        func u16(_ at: Int) -> Int? { at + 2 <= data.count ? Int(data[at]) | Int(data[at + 1]) << 8 : nil }
        func u32(_ at: Int) -> Int? {
            guard at + 4 <= data.count else { return nil }
            return Int(data[at]) | Int(data[at + 1]) << 8 | Int(data[at + 2]) << 16 | Int(data[at + 3]) << 24
        }
        func narrow(_ at: Int) -> String? {
            guard at < data.count, let end = data[at...].firstIndex(of: 0) else { return nil }
            return String(decoding: data[at..<end], as: UTF8.self)
        }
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
                if let base, !base.isEmpty { return base + (suffix ?? "") }
            }
            at += infoSize
        }
        // StringData: the name (HasName), then the relative path (HasRelativePath), each a count of characters and
        // the characters, UTF-16 when IsUnicode.
        guard flags & 0x8 != 0 else { return nil }
        let unicode = flags & 0x80 != 0
        func string(_ start: Int) -> (String, next: Int)? {
            guard let count = u16(start) else { return nil }
            let length = unicode ? 2 * count : count, body = start + 2
            guard body + length <= data.count else { return nil }
            let bytes = Array(data[body..<body + length])
            let text = unicode ? String(decoding: stride(from: 0, to: length, by: 2).map { UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8 }, as: UTF16.self)
                               : String(decoding: bytes, as: UTF8.self)
            return (text, body + length)
        }
        if flags & 0x4 != 0 { guard let name = string(at) else { return nil }; at = name.next }
        guard let relative = string(at)?.0, !relative.isEmpty else { return nil }
        return resolve(relative, from: folder)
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
