import Foundation

/// Background items on Windows (T51): the Mac's launchd list becomes Windows' services and scheduled tasks, the two
/// places programs run from without a window. Pure facts in, decisions out, so the rules are tested on both machines;
/// PulseWinProbes reads the Service Control Manager and the Task Scheduler and carries out the actions. The owner's
/// rules are the Mac's (2026-11-12): list everything, Microsoft's own too; stop or disable after confirmations, two for
/// Microsoft's; a short list that would break Windows is never offered an action (DECISIONS "T51 Background items").
public enum WinBackgroundKind: String, Sendable, Codable { case service, task }

/// A service's start type as services.msc names it; a task has none.
public enum WinServiceStart: String, Sendable, Codable, Equatable {
    case boot, system, automatic, delayed, manual, disabled

    /// SERVICE_BOOT_START 0, SYSTEM_START 1, AUTO_START 2 (delayed when its delayed-auto flag is set), DEMAND_START 3,
    /// DISABLED 4.
    public init?(type: UInt32, delayed: Bool) {
        switch type {
        case 0: self = .boot
        case 1: self = .system
        case 2: self = delayed ? .delayed : .automatic
        case 3: self = .manual
        case 4: self = .disabled
        default: return nil
        }
    }

    /// sc.exe's word after `start=`.
    public var scWord: String? {
        switch self {
        case .automatic: "auto"
        case .delayed: "delayed-auto"
        case .manual: "demand"
        case .disabled: "disabled"
        case .boot, .system: nil  // drivers' types; a Win32 service never takes them
        }
    }
}

public struct WinBackgroundItem: Sendable, Equatable, Identifiable {
    public var kind: WinBackgroundKind
    /// What the actions name: the service's key name, or the task's full path in the Task Scheduler.
    public var key: String
    /// What the row shows: the service's display name, or the task's own name.
    public var name: String
    /// The program file it runs, when known (a service's image, or the DLL svchost hosts for it; a task's program).
    public var program: String?
    public var isMicrosoft: Bool
    public var running: Bool
    /// A service: its start type. A task: nil.
    public var start: WinServiceStart?
    /// A task: whether it is enabled. A service: whether its start type is not Disabled.
    public var enabled: Bool
    /// A service that tells Windows it can be stopped (SERVICE_ACCEPT_STOP); a task that is running.
    public var canStop: Bool
    /// A per-user copy of a service template (`CDPUserSvc_1a2b3`): Windows makes it at each sign-in from its template,
    /// so a change to the copy does not last and a change to the template is a change for every user.
    public var isUserService: Bool
    /// A service Windows is stopping now (SERVICE_STOP_PENDING): its chip says so, and it has no Stop.
    public var stopping: Bool

    public var id: String { kind.rawValue + ":" + key }

    public init(kind: WinBackgroundKind, key: String, name: String, program: String?, isMicrosoft: Bool, running: Bool,
                start: WinServiceStart?, enabled: Bool, canStop: Bool, isUserService: Bool = false, stopping: Bool = false) {
        self.kind = kind; self.key = key; self.name = name; self.program = program; self.isMicrosoft = isMicrosoft
        self.running = running; self.start = start; self.enabled = enabled; self.canStop = canStop
        self.isUserService = isUserService; self.stopping = stopping
    }
}

public enum WinBackgroundAction: String, Sendable, CaseIterable { case stop, disable, enable }

public enum WinBackground {
    /// Services whose stop or disable freezes Windows, signs the owner out, breaks sign-in, the network or the
    /// security of the machine: listed, never offered an action, as the Mac's untouchable list (owner 2026-11-12:
    /// "everything", with this one line). Lower-case key names.
    public static let untouchable: Set<String> = [
        "rpcss", "dcomlaunch", "rpceptmapper", "lsm", "samss", "eventlog", "plugplay", "power", "brokerinfrastructure",
        "coremessagingregistrar", "systemeventsbroker", "schedule", "profsvc", "usermanager", "gpsvc", "winmgmt",
        "cryptsvc", "dhcp", "dnscache", "nsi", "bfe", "mpssvc", "windefend", "wdnissvc", "mdcoresvc", "sense",
        "securityhealthservice", "wscsvc", "keyiso", "vaultsvc", "netlogon", "lanmanworkstation", "audiosrv",
        "audioendpointbuilder", "themes", "staterepository", "appxsvc", "clipsvc", "trustedinstaller", "wuauserv",
        "msiserver", "seclogon", "sgrmbroker", "wlansvc", "netprofm", "nlasvc", "winhttpautoproxysvc", "tokenbroker",
        "camsvc", "textinputmanagementservice", "dispbrokerdesktopsvc", "deviceinstall", "dsmsvc", "bthserv",
    ]

    /// What the owner may do to an item. Stop while it runs and says it can stop; Disable while it may start, Enable
    /// while it may not. None for the untouchable services, per-user service copies, and anything Steinra could not
    /// put safely on a command line.
    public static func actions(for item: WinBackgroundItem) -> [WinBackgroundAction] {
        guard isProtected(item) == false else { return [] }
        var out: [WinBackgroundAction] = []
        if item.running && item.canStop { out.append(.stop) }
        out.append(item.enabled ? .disable : .enable)
        return out
    }

    public static func isProtected(_ item: WinBackgroundItem) -> Bool {
        switch item.kind {
        case .service: untouchable.contains(item.key.lowercased()) || item.isUserService || !isSafeServiceName(item.key)
                || item.start == .boot || item.start == .system
        case .task: !isSafeTaskPath(item.key)
        }
    }

    /// Two confirmations for Microsoft's own, as for Apple's on the Mac.
    public static func needsSecondConfirmation(_ item: WinBackgroundItem) -> Bool { item.isMicrosoft }

    /// A service key name goes on an elevated sc.exe line; only the characters services are named with pass (letters,
    /// digits, space, `._-{}()@#$+`; Intel names two "Intel(R) ..."), so a crafted name cannot carry a second command.
    /// sc.exe is started by the shell itself, never through cmd, so parentheses are plain characters. Windows allows
    /// up to 256.
    public static func isSafeServiceName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 256 && name.unicodeScalars.allSatisfy {
            ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || " ._-{}()@#$+".unicodeScalars.contains($0)
        }
    }

    /// A task path goes on an elevated schtasks.exe line: it starts at the root, and holds no quote, no control
    /// character and none of the shell's `&|<>^%`, which a quoted argument would still let cmd-style parsers see.
    public static func isSafeTaskPath(_ path: String) -> Bool {
        path.hasPrefix("\\") && path.count <= 1024 && path.unicodeScalars.allSatisfy {
            $0.value >= 0x20 && !"\"&|<>^%".unicodeScalars.contains($0)
        }
    }

    /// The elevated tool and its arguments for an action, run when Windows refuses Steinra's own unelevated try.
    /// Enable sets a service back to the start type it had when Steinra disabled it, else to Manual (it starts when
    /// something needs it; Automatic would start a service the owner never chose to start at sign-in). nil when the
    /// item is protected or the action does not apply.
    public static func elevated(_ action: WinBackgroundAction, _ item: WinBackgroundItem,
                                before: WinServiceStart?) -> (tool: String, arguments: [String])? {
        guard actions(for: item).contains(action) else { return nil }
        switch (item.kind, action) {
        case (.service, .stop): return ("sc.exe", ["stop", item.key])
        case (.service, .disable): return ("sc.exe", ["config", item.key, "start=", "disabled"])
        case (.service, .enable): return ("sc.exe", ["config", item.key, "start=", enableStart(before: before).scWord ?? "demand"])
        case (.task, .stop): return ("schtasks.exe", ["/End", "/TN", item.key])
        case (.task, .disable): return ("schtasks.exe", ["/Change", "/TN", item.key, "/DISABLE"])
        case (.task, .enable): return ("schtasks.exe", ["/Change", "/TN", item.key, "/ENABLE"])
        }
    }

    /// The start type Enable gives a service back.
    public static func enableStart(before: WinServiceStart?) -> WinServiceStart {
        switch before {
        case .automatic?, .delayed?, .manual?: before!
        default: .manual
        }
    }

    /// A service is Microsoft's when the file it runs says so (CompanyName), as msconfig's "Hide all Microsoft
    /// services" decides. A file that names no company counts as Windows' own only inside Windows' folder outside the
    /// DriverStore (OpenSSH's ssh-agent.exe in System32 names none, measured 2026-11-28; vendors' drivers ship their
    /// services in the DriverStore); elsewhere it is third-party. A wrong Microsoft costs one more confirmation, so a
    /// service whose program could not be read at all counts as Microsoft's: unknown is never third-party (no tick
    /// box, two confirmations).
    public static func serviceIsMicrosoft(program: String?, company: String?, windowsFolder: String) -> Bool {
        if let company, !company.trimmingCharacters(in: .whitespaces).isEmpty { return isMicrosoft(company: company) }
        guard let program = program?.lowercased() else { return true }
        return WinFreeUp.isInside(program, folder: windowsFolder) && !program.contains("\\driverstore\\")
    }

    public static func isMicrosoft(company: String?) -> Bool {
        guard let company = company?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        return company.hasPrefix("microsoft")
    }

    /// Task Scheduler folders that hold only Windows' own tasks. `\SoftLanding\` (Windows' tips, per user) carries no
    /// author and COM classes registered nowhere in the registry (measured on the laptop, 2026-11-28), so nothing else
    /// tells whose it is; a third party's folder of that name would only get a second confirmation.
    public static let microsoftTaskFolders = ["\\microsoft\\", "\\softlanding\\"]  // not words: folder names

    /// A task is Microsoft's when it lives under one of `microsoftTaskFolders`, when its author is
    /// Microsoft, or when the program or COM handler it runs is Microsoft's file — except a program in Windows' own
    /// folder: conhost.exe, powershell.exe or rundll32.exe run anyone's scripts (the laptop's "Turquoise clips upload"
    /// task runs conhost.exe and is the owner's own). A COM handler (`isHandler`) is the task's own code, so its file
    /// decides wherever it lives.
    public static func taskIsMicrosoft(path: String, author: String?, program: String?, company: String?,
                                       isHandler: Bool = false, windowsFolder: String) -> Bool {
        let lower = path.lowercased()
        if microsoftTaskFolders.contains(where: { lower.hasPrefix($0) }) { return true }
        if isMicrosoft(company: author) { return true }
        if !isHandler, let program, WinFreeUp.isInside(program.lowercased(), folder: windowsFolder),
           !program.lowercased().contains("\\driverstore\\") { return false }
        return isMicrosoft(company: company)
    }

    /// A per-user service copy: SERVICE_USER_SERVICE (0x40) with SERVICE_USERSERVICE_INSTANCE (0x80).
    public static func isUserServiceInstance(type: UInt32) -> Bool { type & 0xC0 == 0xC0 }

    /// The program a service's image path runs: `\SystemRoot\` and `system32\` forms read from the Windows folder,
    /// `\??\` dropped; then the command's program as Open at login reads one.
    public static func program(imagePath: String, windowsFolder: String) -> String? {
        var text = imagePath.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("\\??\\") { text.removeFirst(4) }
        let lower = text.lowercased()
        if lower.hasPrefix("\\systemroot\\") { text = windowsFolder + text.dropFirst("\\SystemRoot".count) }
        else if lower.hasPrefix("system32\\") || lower.hasPrefix("syswow64\\") { text = windowsFolder + "\\" + text }
        return WinStartup.program(fromCommand: text)
    }

    /// The task's own name: its path's last part.
    public static func taskName(path: String) -> String {
        path.split(separator: "\\").last.map(String.init) ?? path
    }

    /// The task folder ("\NVIDIA\"), shown beside the program.
    public static func taskFolder(path: String) -> String {
        guard let cut = path.lastIndex(of: "\\") else { return "\\" }
        return String(path[...cut])
    }

    /// The page's order: third-party before Microsoft's, then by name, services before tasks of the same name.
    public static func sorted(_ items: [WinBackgroundItem]) -> [WinBackgroundItem] {
        items.sorted {
            if $0.isMicrosoft != $1.isMicrosoft { return !$0.isMicrosoft }
            let a = $0.name.lowercased(), b = $1.name.lowercased()
            return a != b ? a < b : $0.id < $1.id
        }
    }

    /// The open program a stopped item belongs to: one running from the same vendor folder — the first folder below
    /// Program Files, Program Files (x86), ProgramData, or the user's AppData\Local, Roaming or Programs — never one in
    /// Windows' folder. Stopping a helper does not close its app (the Mac's Docker lesson, 2026-11-12).
    public static func related(_ item: WinBackgroundItem, among programs: [WinProgram], windowsFolder: String) -> WinProgram? {
        guard let program = item.program, let vendor = vendorFolder(program) else { return nil }
        return programs.first { p in
            !WinFreeUp.isInside(p.path.lowercased(), folder: windowsFolder) && vendorFolder(p.path) == vendor
        }
    }

    /// "c:\program files\docker\docker\x.exe" -> "c:\program files\docker"; nil outside the known install roots.
    public static func vendorFolder(_ path: String) -> String? {
        let parts = path.lowercased().split(separator: "\\").map(String.init)
        guard parts.count >= 3 else { return nil }
        let roots: [[String]] = [["program files"], ["program files (x86)"], ["programdata"],  // not words: folder names
                                 ["appdata", "local", "programs"], ["appdata", "local"], ["appdata", "roaming"]]
        for root in roots {
            for start in 1..<parts.count where Array(parts[start..<min(parts.count, start + root.count)]) == root {
                let end = start + root.count
                guard end < parts.count - 1 else { return nil }  // the file itself sits in the root
                return parts[...end].joined(separator: "\\")
            }
        }
        return nil
    }

    /// The start types Steinra saw before it disabled services, kept in `%LOCALAPPDATA%\Steinra` so Enable can put
    /// each back. A file that is missing or broken reads as empty: Enable then sets Manual.
    public static func decodeBefore(_ data: Data?) -> [String: WinServiceStart] {
        guard let data, let map = try? JSONDecoder().decode([String: WinServiceStart].self, from: data) else { return [:] }
        return map
    }

    /// The remembered start types after a done action: Disable keeps the start type the service had (Disabled is
    /// nothing to give back); Enable uses its entry up. A kept entry handed a later Enable the start type of an old
    /// disable, over the one the owner chose in services.msc since (Automatic back for a service he had set to Manual).
    public static func remembered(_ map: [String: WinServiceStart], after action: WinBackgroundAction,
                                  on items: [WinBackgroundItem]) -> [String: WinServiceStart] {
        var out = map
        for item in items where item.kind == .service {
            switch action {
            case .disable: if let start = item.start, start != .disabled { out[item.key] = start }
            case .enable: out[item.key] = nil
            case .stop: break
            }
        }
        return out
    }

    public static func encodeBefore(_ map: [String: WinServiceStart]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(map)) ?? Data("{}".utf8)
    }
}
