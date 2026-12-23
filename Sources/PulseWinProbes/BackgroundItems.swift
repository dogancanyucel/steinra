// Background items on Windows (T51): the services the Service Control Manager lists and the tasks the Task Scheduler
// holds, read without admin rights (PLAN.md "T51 Background items on Windows"), and the page's Stop / Disable /
// Enable. Each action is first tried with the owner's own rights (Steam's service lets every user stop it); only when
// Windows refuses that is the same change made by Windows' own tool - sc.exe or schtasks.exe - through the shell's
// "run as administrator", so Windows' permission prompt names the tool and the owner answers it. The rules are
// WinBackground's.
import Foundation
import PulseCore
import WinSDK

public enum BackgroundItems {
    public struct Read: Sendable {
        public var items: [WinBackgroundItem]
        public var servicesUnread: Refusal?
        public var tasksUnread: Refusal?
        /// Task folders and tasks that gave no answer: the list is short by what nobody can name.
        public var tasksMissing = 0
        public var isWhole: Bool { servicesUnread == nil && tasksUnread == nil && tasksMissing == 0 }
    }

    /// Both lists, on a worker thread (COM is set up here for the Task Scheduler).
    /// - starts: also what each task starts, all of its actions (`WinBackgroundItem.starts`): one more read a task, which the page has no use for.
    public static func read(windowsFolder: String, starts: Bool = false) -> Read {
        var companies: [String: String?] = [:]
        func company(_ path: String?) -> String? {
            guard let path, !path.isEmpty else { return nil }
            let key = path.lowercased()
            if let known = companies[key] { return known }
            let found = StartupItems.versionText(path, "CompanyName")  // not words: the version resource's field
            companies[key] = found
            return found
        }
        var out = Read(items: [], servicesUnread: nil, tasksUnread: nil)
        switch services(windowsFolder: windowsFolder, company: company) {
        case .success(let list): out.items += list
        case .failure(let why): out.servicesUnread = why
        }
        switch tasks(windowsFolder: windowsFolder, starts: starts, company: company) {
        case .success(let list): out.items += list.items; out.tasksMissing = list.missing
        case .failure(let why): out.tasksUnread = why
        }
        out.items = WinBackground.sorted(out.items)
        return out
    }

    // MARK: Services

    static func services(windowsFolder: String, company: (String?) -> String?) -> Result<[WinBackgroundItem], Refusal> {
        guard let manager = OpenSCManagerW(nil, nil, DWORD(SC_MANAGER_CONNECT | SC_MANAGER_ENUMERATE_SERVICE)) else {
            return .failure(refusal(GetLastError()))
        }
        defer { CloseServiceHandle(manager) }
        var needed: DWORD = 0, count: DWORD = 0, resume: DWORD = 0
        var buffer: [UInt8] = []
        var size: DWORD = 64 * 1024
        var done = false
        // The list may grow between the size query and the read; three tries, each with the size Windows asked for.
        for _ in 0..<3 where !done {
            buffer = [UInt8](repeating: 0, count: Int(size))
            resume = 0
            done = EnumServicesStatusExW(manager, SC_ENUM_PROCESS_INFO, DWORD(SERVICE_WIN32), DWORD(SERVICE_STATE_ALL),
                                         &buffer, size, &needed, &count, &resume, nil)
            if !done {
                guard GetLastError() == DWORD(ERROR_MORE_DATA) else { return .failure(refusal(GetLastError())) }
                size = needed + 4096
            }
        }
        guard done else { return .failure(.systemCode(Int(ERROR_MORE_DATA))) }
        var items: [WinBackgroundItem] = []
        buffer.withUnsafeBytes { raw in
            let entries = raw.baseAddress!.assumingMemoryBound(to: ENUM_SERVICE_STATUS_PROCESSW.self)
            for index in 0..<Int(count) {
                let entry = entries[index]
                guard let namePointer = entry.lpServiceName else { continue }
                let key = String(decodingCString: namePointer, as: UTF16.self)
                let shown = entry.lpDisplayName.map { String(decodingCString: $0, as: UTF16.self) } ?? key
                let status = entry.ServiceStatusProcess
                let config = configuration(manager, key)
                let starts = Self.starts(service: key, image: config.image, windowsFolder: windowsFolder), program = starts.program
                let state = status.dwCurrentState
                let start = config.start
                items.append(WinBackgroundItem(
                    kind: .service, key: key, name: shown.isEmpty ? key : shown, program: program,
                    isMicrosoft: WinBackground.serviceIsMicrosoft(program: program, company: company(program), windowsFolder: windowsFolder),
                    running: state != DWORD(SERVICE_STOPPED),
                    start: start, enabled: start != .disabled,
                    canStop: state == DWORD(SERVICE_RUNNING) && status.dwControlsAccepted & DWORD(SERVICE_ACCEPT_STOP) != 0,
                    isUserService: WinBackground.isUserServiceInstance(type: status.dwServiceType),
                    stopping: state == DWORD(SERVICE_STOP_PENDING), starts: starts))
            }
        }
        return .success(items)
    }

    /// What a service runs: its image's program, or the DLL a shared svchost loads for it, which says whose service it is.
    static func starts(service key: String, image: String?, windowsFolder: String) -> WinBackgroundItem.Starts {
        let line = image.map { WinBackground.commandLine(imagePath: $0, windowsFolder: windowsFolder) }
        let at = line.flatMap(StartupItems.starts)
        if let host = at?.program, host.lowercased().hasSuffix("\\svchost.exe"),
           let dll = Registry.text(HKEY_LOCAL_MACHINE, #"SYSTEM\CurrentControlSet\Services\"# + key + #"\Parameters"#, "ServiceDll") {
            let file = Registry.expanded(dll)
            return WinBackgroundItem.Starts(program: file, found: StartupItems.look(file), words: (line ?? "") + "\n\"" + file + "\"")
        }
        return WinBackgroundItem.Starts(program: at?.program, found: at?.found, words: line ?? "")
    }

    /// A service's `starts` as Windows has it now, for the last look before the service goes.
    static func startsNow(service key: String, windowsFolder: String) -> WinBackgroundItem.Starts {
        starts(service: key, image: Registry.text(HKEY_LOCAL_MACHINE, #"SYSTEM\CurrentControlSet\Services\"# + key, "ImagePath"), windowsFolder: windowsFolder)
    }

    /// The drivers' files as their registry keys name them; the service list leaves drivers out. nil when the keys cannot be listed.
    static func drivers() -> [(name: String, image: String)]? {
        let root = #"SYSTEM\CurrentControlSet\Services"#  // not words: a registry key
        return Registry.subkeys(HKEY_LOCAL_MACHINE, root)?.compactMap { key in
            // SERVICE_DRIVER: a kernel driver (1), a file system's (2), a recognizer (8).
            guard let type = Registry.number(HKEY_LOCAL_MACHINE, root + "\\" + key, "Type"), type & 0xB != 0,
                  let image = Registry.text(HKEY_LOCAL_MACHINE, root + "\\" + key, "ImagePath") else { return nil }
            return (key, image)
        }
    }

    /// A service's image path and start type: the Service Control Manager's answer, else the service's registry key,
    /// which every user may read. A service whose own permissions refuse SERVICE_QUERY_CONFIG to the owner (Windows'
    /// McmSvc, measured 2026-12-06: 1 of 303) read as no program, so as third-party, tickable, behind one confirmation.
    static func configuration(_ manager: SC_HANDLE, _ key: String) -> (image: String?, start: WinServiceStart?) {
        if let known = managerConfiguration(manager, key) { return known }
        let place = #"SYSTEM\CurrentControlSet\Services\"# + key
        let start = Registry.number(HKEY_LOCAL_MACHINE, place, "Start").flatMap {
            WinServiceStart(type: $0, delayed: Registry.number(HKEY_LOCAL_MACHINE, place, "DelayedAutostart") == 1)
        }
        return (Registry.text(HKEY_LOCAL_MACHINE, place, "ImagePath"), start)
    }

    /// The Service Control Manager's configuration; nil when the service cannot be opened or queried for it.
    static func managerConfiguration(_ manager: SC_HANDLE, _ key: String) -> (image: String?, start: WinServiceStart?)? {
        guard let service = withWide(key, { OpenServiceW(manager, $0, DWORD(SERVICE_QUERY_CONFIG)) }) else { return nil }
        defer { CloseServiceHandle(service) }
        var needed: DWORD = 0
        _ = QueryServiceConfigW(service, nil, 0, &needed)
        guard needed > 0 else { return nil }
        var block = [UInt8](repeating: 0, count: Int(needed))
        let read = block.withUnsafeMutableBytes { raw -> (String?, UInt32)? in
            let config = raw.baseAddress!.assumingMemoryBound(to: QUERY_SERVICE_CONFIGW.self)
            guard QueryServiceConfigW(service, config, needed, &needed) else { return nil }
            return (config.pointee.lpBinaryPathName.map { String(decodingCString: $0, as: UTF16.self) }, config.pointee.dwStartType)
        }
        guard let read else { return nil }
        var delayed = SERVICE_DELAYED_AUTO_START_INFO()
        var size: DWORD = 0
        let hasDelay = withUnsafeMutableBytes(of: &delayed) { raw in
            QueryServiceConfig2W(service, DWORD(SERVICE_CONFIG_DELAYED_AUTO_START_INFO), raw.baseAddress!.assumingMemoryBound(to: BYTE.self),
                                 DWORD(raw.count), &size)
        }
        return (read.0, WinServiceStart(type: read.1, delayed: hasDelay && delayed.fDelayedAutostart.boolValue))
    }

    // MARK: Scheduled tasks

    static func tasks(windowsFolder: String, starts: Bool, company: (String?) -> String?) -> Result<(items: [WinBackgroundItem], missing: Int), Refusal> {
        withCOM { taskList(windowsFolder: windowsFolder, starts: starts, company: company) }
    }

    /// `missing`: the folders and tasks that gave no answer. One this account may not see at all is left out by the Task Scheduler itself, without a word.
    static func taskList(windowsFolder: String, starts: Bool, company: (String?) -> String?) -> Result<(items: [WinBackgroundItem], missing: Int), Refusal> {
        guard let scheduler = Automation("Schedule.Service"), scheduler.perform("Connect"),  // not words: COM names
              let root = scheduler.call("GetFolder", "\\") else { return .failure(.couldNotStart(tool: "Task Scheduler")) }  // not words: the tool by its name, as "PowerShell"
        var items: [WinBackgroundItem] = [], missing = 0
        var folders = [root]
        // Breadth first over the folders.
        while !folders.isEmpty {
            let folder = folders.removeFirst()
            if let list = folder.call("GetTasks", 1), let n = list.int("Count") {  // TASK_ENUM_HIDDEN: Task Scheduler's own view
                for index in 1...max(n, 1) where n > 0 {
                    guard let task = list.item(index), let path = task.string("Path") else { missing += 1; continue }
                    var found = item(task, path: path, windowsFolder: windowsFolder, company: company)
                    if starts {
                        if let xml = task.string("Xml") { found.starts = Self.starts(taskXML: xml, windowsFolder: windowsFolder) }
                        else if StartupItems.taskIsListed(path) { missing += 1 }
                        else { continue }  // deleted since it was listed: it starts nothing
                    }
                    items.append(found)
                }
            } else { missing += 1 }
            if let children = folder.call("GetFolders", 0), let n = children.int("Count") {
                for index in 1...max(n, 1) where n > 0 { if let child = children.item(index) { folders.append(child) } else { missing += 1 } }
            } else { missing += 1 }
        }
        return .success((items, missing))
    }

    /// What a task starts, all of its actions together: there when one of them is, gone only when every one surely is.
    static func starts(taskXML xml: String, windowsFolder: String) -> WinBackgroundItem.Starts {
        let all = WinStartup.taskActions(xml: xml).map { action -> WinBackgroundItem.Starts in
            switch action {
            case .runs(let program, let arguments, let folder):
                let name = Registry.expanded(program.replacingOccurrences(of: "\"", with: "")).trimmingCharacters(in: .whitespaces)
                let file = name.isEmpty ? name : executable(name, windowsFolder: windowsFolder)
                let at = name.isEmpty ? nil : WinStartup.located(file, look: StartupItems.look, search: { _ in nil })
                return WinBackgroundItem.Starts(program: at?.program, found: at?.found, words: "\"" + file + "\" " + arguments + "\n\"" + folder + "\"")
            case .calls(let id, let data):
                // The class's library, or the program that serves it; a class registered nowhere here is not to be told.
                if let library = Registry.text(HKEY_CLASSES_ROOT, #"CLSID\"# + id + #"\InprocServer32"#, "") {
                    let file = Registry.expanded(library.replacingOccurrences(of: "\"", with: ""))
                    return WinBackgroundItem.Starts(program: file, found: StartupItems.look(file), words: "\"" + file + "\"\n" + data)
                }
                let server = Registry.text(HKEY_CLASSES_ROOT, #"CLSID\"# + id + #"\LocalServer32"#, ""), at = server.flatMap(StartupItems.starts)
                return WinBackgroundItem.Starts(program: at?.program, found: at?.found, words: (server ?? "") + "\n" + data)
            }
        }
        let found = all.contains { $0.found == true } ? true : all.isEmpty || all.contains { $0.found == nil } ? nil : false
        return WinBackgroundItem.Starts(program: (all.first { $0.found == found } ?? all.first)?.program, found: found,
                                        words: all.map(\.words).joined(separator: "\n"))
    }

    /// A task's definition as the Task Scheduler keeps it, every letter of it; nil when it holds none this account may see. schtasks writes the
    /// console's code page into a pipe and loses what the page lacks (measured 2026-12-23: U+011F came as "g", U+0131 as "i").
    static func taskXML(_ path: String) -> Result<String?, Refusal> {
        withCOM { () -> Result<String?, Refusal> in
            guard let scheduler = Automation("Schedule.Service"), scheduler.perform("Connect"),  // not words: COM names
                  let root = scheduler.call("GetFolder", "\\") else { return .failure(.couldNotStart(tool: "Task Scheduler")) }  // not words: the tool by its name, as "PowerShell"
            guard let task = root.call("GetTask", path) else { return noTask(root.lastError).map { .failure($0) } ?? .success(nil) }
            guard let xml = task.string("Xml") else { return .failure(.outputUnread(tool: "Task Scheduler")) }  // not words: the tool by its name, as "PowerShell"
            return .success(xml)
        }
    }

    /// Why a task that did not come was not read, by the Task Scheduler's error number; nil when this account has none of that name: it is not there, or it is
    /// another account's, which Windows does not show to this one. Any failure read as "none", and the page's counts as whole (T223, G3-7).
    static func noTask(_ code: Int32) -> Refusal? {
        switch UInt32(bitPattern: code) {
        case 0x8007_0002, 0x8007_0003, 0x8007_0005: nil  // file or path not found, access denied
        case 0: .outputUnread(tool: "Task Scheduler")  // not words: the tool by its name, as "PowerShell"
        case let number: .systemCode(Int(number))
        }
    }

    static func item(_ task: Automation, path: String, windowsFolder: String, company: (String?) -> String?) -> WinBackgroundItem {
        let definition = task.object("Definition")
        let author = definition?.object("RegistrationInfo")?.string("Author")
        // The first action names what the task runs: a program (type 0) or a COM handler (type 5) by its class.
        var program: String?, handler = false
        if let action = definition?.object("Actions")?.item(1), let type = action.int("Type") {
            if type == 0, let line = action.string("Path") {
                program = executable(Registry.expanded(line.replacingOccurrences(of: "\"", with: "")), windowsFolder: windowsFolder)
            } else if type == 5, let clsid = action.string("ClassId"),
                      let server = Registry.text(HKEY_CLASSES_ROOT, #"CLSID\"# + clsid + #"\InprocServer32"#, "") {
                program = Registry.expanded(server.replacingOccurrences(of: "\"", with: ""))
                handler = true
            }
        }
        let state = task.int("State")  // TASK_STATE: 1 disabled, 2 queued, 3 ready, 4 running
        return WinBackgroundItem(
            kind: .task, key: path, name: WinBackground.taskName(path: path), program: program,
            isMicrosoft: WinBackground.taskIsMicrosoft(path: path, author: author, program: program, company: company(program),
                                                       isHandler: handler, windowsFolder: windowsFolder),
            running: state == 4, start: nil, enabled: task.bool("Enabled") ?? (state != 1), canStop: state == 4)
    }

    /// A task's program as Windows finds it: a bare name ("conhost.exe") from System32 when it is there.
    static func executable(_ name: String, windowsFolder: String) -> String {
        guard !name.contains("\\") else { return name }
        let inSystem = windowsFolder + "\\System32\\" + name
        return StartupItems.exists(inSystem) ? inSystem : name
    }

    // MARK: Actions

    /// Carries out one action; nil when it is done. Steinra's own rights first; `elevated` (sc.exe's or schtasks.exe's
    /// parameters, quoted by the caller) only when Windows refuses those. Waits up to 15 s for a stopping service to
    /// stop. Run on a worker thread: Windows' permission prompt holds it.
    public static func perform(_ action: WinBackgroundAction, on item: WinBackgroundItem, before: WinServiceStart?,
                               elevated: (tool: String, parameters: String)?, owner: UInt) -> Refusal? {
        let own = item.kind == .service ? serviceAction(action, item, before: before) : taskAction(action, item)
        guard let own else { return waitForStop(action, item) }
        guard own == .notPermitted, let elevated else { return own }
        if let refused = runElevated(elevated.tool, elevated.parameters, owner: owner) { return refused }
        return waitForStop(action, item)
    }

    /// The service change with the owner's rights: `.notPermitted` when Windows says only an administrator may.
    static func serviceAction(_ action: WinBackgroundAction, _ item: WinBackgroundItem, before: WinServiceStart?) -> Refusal? {
        guard let manager = OpenSCManagerW(nil, nil, DWORD(SC_MANAGER_CONNECT)) else { return refusal(GetLastError()) }
        defer { CloseServiceHandle(manager) }
        let access = action == .stop ? DWORD(SERVICE_STOP | SERVICE_QUERY_STATUS) : DWORD(SERVICE_CHANGE_CONFIG)
        guard let service = withWide(item.key, { OpenServiceW(manager, $0, access) }) else { return refusal(GetLastError()) }
        defer { CloseServiceHandle(service) }
        switch action {
        case .stop:
            var status = SERVICE_STATUS()
            return ControlService(service, DWORD(SERVICE_CONTROL_STOP), &status) ? nil : refusal(GetLastError())
        case .disable, .enable:
            let start = action == .disable ? WinServiceStart.disabled : WinBackground.enableStart(before: before)
            let type: DWORD = start == .disabled ? 4 : start == .manual ? 3 : 2
            guard ChangeServiceConfigW(service, DWORD(SERVICE_NO_CHANGE), type, DWORD(SERVICE_NO_CHANGE),
                                       nil, nil, nil, nil, nil, nil, nil) else { return refusal(GetLastError()) }
            if start == .delayed || start == .automatic {
                var delayed = SERVICE_DELAYED_AUTO_START_INFO(fDelayedAutostart: WindowsBool(start == .delayed))
                _ = withUnsafeMutableBytes(of: &delayed) { ChangeServiceConfig2W(service, DWORD(SERVICE_CONFIG_DELAYED_AUTO_START_INFO), $0.baseAddress) }
            }
            return nil
        }
    }

    /// The task change with the owner's rights, through the Task Scheduler: the owner's own tasks take it; a task an
    /// administrator registered refuses, which reads as `.notPermitted` (the late-bound call keeps no reason).
    static func taskAction(_ action: WinBackgroundAction, _ item: WinBackgroundItem) -> Refusal? {
        withCOM { taskChange(action, item) }
    }

    static func taskChange(_ action: WinBackgroundAction, _ item: WinBackgroundItem) -> Refusal? {
        guard let scheduler = Automation("Schedule.Service"), scheduler.perform("Connect"),
              let root = scheduler.call("GetFolder", "\\") else { return .couldNotStart(tool: "Task Scheduler") }  // not words: the tool by its name, as "PowerShell"
        guard let task = root.call("GetTask", item.key) else { return .gone }
        let done = switch action {
        case .stop: task.perform("Stop", 0)
        case .disable: task.put("Enabled", false)
        case .enable: task.put("Enabled", true)
        }
        return done ? nil : .notPermitted
    }

    /// Windows' own tool, run as administrator through the shell, hidden (both print only a status line); waits up to
    /// 30 s for it after the owner answers the prompt. sc.exe ends with Windows' error code; schtasks.exe with 1.
    static func runElevated(_ tool: String, _ parameters: String, owner: UInt) -> Refusal? {
        var system = [WCHAR](repeating: 0, count: Int(MAX_PATH))
        let length = GetSystemDirectoryW(&system, UINT(system.count))
        guard length > 0 else { return .couldNotStart(tool: tool) }
        let file = String(decoding: system.prefix(Int(length)), as: UTF16.self) + "\\" + tool
        switch Elevated.run(file, parameters, owner: owner, seconds: 30) {
        case .exited(0): return nil
        case .exited(let code): return tool == "sc.exe" ? refusal(code) : .exitedSilently(tool: tool, code: Int32(bitPattern: code))
        case .cancelled: return .cancelled
        case .couldNotStart: return .couldNotStart(tool: tool)
        case .unwatched: return .outputUnread(tool: tool)
        case .timedOut: return .timedOut(tool: tool, seconds: 30)
        }
    }

    /// After a Stop, the service's own stop may take a moment: up to 15 s for it to read stopped, so the list read
    /// next shows the end and not "stopping". A task's Stop ends at once.
    static func waitForStop(_ action: WinBackgroundAction, _ item: WinBackgroundItem) -> Refusal? {
        guard action == .stop, item.kind == .service,
              let manager = OpenSCManagerW(nil, nil, DWORD(SC_MANAGER_CONNECT)) else { return nil }
        defer { CloseServiceHandle(manager) }
        guard let service = withWide(item.key, { OpenServiceW(manager, $0, DWORD(SERVICE_QUERY_STATUS)) }) else { return nil }
        defer { CloseServiceHandle(service) }
        for _ in 0..<60 {
            var status = SERVICE_STATUS()
            guard QueryServiceStatus(service, &status), status.dwCurrentState != DWORD(SERVICE_STOPPED) else { return nil }
            Sleep(250)
        }
        return nil  // still stopping: the list says so
    }

    static func refusal(_ code: DWORD) -> Refusal {
        code == DWORD(ERROR_ACCESS_DENIED) ? .notPermitted : code == DWORD(ERROR_CANCELLED) ? .cancelled : .systemCode(Int(code))
    }
}
