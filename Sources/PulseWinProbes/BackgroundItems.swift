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
    }

    /// Both lists, on a worker thread (COM is set up here for the Task Scheduler).
    public static func read(windowsFolder: String) -> Read {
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
        switch tasks(windowsFolder: windowsFolder, company: company) {
        case .success(let list): out.items += list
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
                var program = config.image.flatMap { WinBackground.program(imagePath: $0, windowsFolder: windowsFolder) }
                // A shared svchost runs the service's DLL: that file says whose service it is.
                if let p = program, p.lowercased().hasSuffix("\\svchost.exe"),
                   let dll = Registry.text(HKEY_LOCAL_MACHINE, #"SYSTEM\CurrentControlSet\Services\"# + key + #"\Parameters"#, "ServiceDll") {
                    program = Registry.expanded(dll)
                }
                let state = status.dwCurrentState
                let start = config.start
                items.append(WinBackgroundItem(
                    kind: .service, key: key, name: shown.isEmpty ? key : shown, program: program,
                    isMicrosoft: WinBackground.serviceIsMicrosoft(program: program, company: company(program), windowsFolder: windowsFolder),
                    running: state != DWORD(SERVICE_STOPPED),
                    start: start, enabled: start != .disabled,
                    canStop: state == DWORD(SERVICE_RUNNING) && status.dwControlsAccepted & DWORD(SERVICE_ACCEPT_STOP) != 0,
                    isUserService: WinBackground.isUserServiceInstance(type: status.dwServiceType),
                    stopping: state == DWORD(SERVICE_STOP_PENDING)))
            }
        }
        return .success(items)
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

    static func tasks(windowsFolder: String, company: (String?) -> String?) -> Result<[WinBackgroundItem], Refusal> {
        withCOM { taskList(windowsFolder: windowsFolder, company: company) }
    }

    static func taskList(windowsFolder: String, company: (String?) -> String?) -> Result<[WinBackgroundItem], Refusal> {
        guard let scheduler = Automation("Schedule.Service"), scheduler.perform("Connect"),  // not words: COM names
              let root = scheduler.call("GetFolder", "\\") else { return .failure(.couldNotStart(tool: "Task Scheduler")) }  // not words: the tool by its name, as "PowerShell"
        var items: [WinBackgroundItem] = []
        var folders = [root]
        // Breadth first over the folders; a folder or task the owner may not read is left out by the Task Scheduler.
        while !folders.isEmpty {
            let folder = folders.removeFirst()
            if let list = folder.call("GetTasks", 1), let n = list.int("Count") {  // TASK_ENUM_HIDDEN: Task Scheduler's own view
                for index in 1...max(n, 1) where n > 0 {
                    guard let task = list.item(index), let path = task.string("Path") else { continue }
                    items.append(item(task, path: path, windowsFolder: windowsFolder, company: company))
                }
            }
            if let children = folder.call("GetFolders", 0), let n = children.int("Count"), n > 0 {
                for index in 1...n { if let child = children.item(index) { folders.append(child) } }
            }
        }
        return .success(items)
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
