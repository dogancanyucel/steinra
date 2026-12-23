import Foundation
import Testing
@testable import PulseCore

/// Background items on Windows (T51): which services and tasks get Stop / Disable / Enable, the elevated command line
/// each becomes, which are Microsoft's, and the program a stopped item belongs to.
@Suite struct WinBackgroundTests {
    let windows = "C:\\WINDOWS"

    func service(_ key: String, running: Bool = true, start: WinServiceStart = .automatic, canStop: Bool = true,
                 microsoft: Bool = false, program: String? = nil, user: Bool = false) -> WinBackgroundItem {
        WinBackgroundItem(kind: .service, key: key, name: key, program: program, isMicrosoft: microsoft, running: running,
                          start: start, enabled: start != .disabled, canStop: canStop, isUserService: user)
    }

    func task(_ path: String, running: Bool = false, enabled: Bool = true, microsoft: Bool = false) -> WinBackgroundItem {
        WinBackgroundItem(kind: .task, key: path, name: WinBackground.taskName(path: path), program: nil, isMicrosoft: microsoft,
                          running: running, start: nil, enabled: enabled, canStop: running)
    }

    func program(_ path: String) -> WinProgram {
        WinProgram(name: String(path.split(separator: "\\").last ?? ""), path: path, pids: [9], bytes: 1, hasWindow: true, isForeground: false)
    }

    @Test func actionsFollowStateAsTheMacsDo() {
        #expect(WinBackground.actions(for: service("WSLService")) == [.stop, .disable])
        #expect(WinBackground.actions(for: service("edgeupdate", running: false)) == [.disable])
        #expect(WinBackground.actions(for: service("IObitUnSvr", running: false, start: .disabled)) == [.enable])
        // Running but not accepting a stop (SERVICE_ACCEPT_STOP clear): no Stop.
        #expect(WinBackground.actions(for: service("NvContainerLocalSystem", canStop: false)) == [.disable])
        #expect(WinBackground.actions(for: task("\\GHelper_S-1", running: true)) == [.stop, .disable])
        #expect(WinBackground.actions(for: task("\\NVIDIA App SelfUpdate_{B2FE}", enabled: false)) == [.enable])
        // T223: Steinra's own task: its Stop ended Steinra as it drew the page, and Tick all took its start at sign-in away.
        let own = task("\\Steinra", running: true)
        #expect(WinBackground.actions(for: own).isEmpty && !WinBackgroundBulk.isTickable(own) && WinBackground.isProtected(task("\\steinra")))
        #expect(WinBackground.actions(for: task("\\Steinra2", running: true)) == [.stop, .disable])
    }

    @Test func breakingWindowsServicesAndUserCopiesGetNothing() {
        // Case does not matter: Windows' names ignore it.
        #expect(WinBackground.actions(for: service("RpcSs", microsoft: true)).isEmpty)
        #expect(WinBackground.actions(for: service("WinDefend", microsoft: true)).isEmpty)
        #expect(WinBackground.actions(for: service("CDPUserSvc_1a2b3", microsoft: true, user: true)).isEmpty)
        #expect(WinBackground.actions(for: service("disk", start: .boot)).isEmpty)
        // A Microsoft service off the list keeps its buttons, behind two confirmations.
        let fax = service("Fax", microsoft: true)
        #expect(WinBackground.actions(for: fax) == [.stop, .disable])
        #expect(WinBackground.needsSecondConfirmation(fax, .disable) && WinBackground.needsSecondConfirmation(fax, .stop))
        #expect(!WinBackground.needsSecondConfirmation(fax, .enable), "its words speak of what Disable breaks")
        #expect(!WinBackground.needsSecondConfirmation(service("WSLService"), .disable))
    }

    /// T213: without Application Information Windows shows no permission prompt, and Enable itself needs one.
    @Test func whatTheWayBackNeedsGetsNothing() {
        for key in ["Appinfo", "Wcmsvc", "NgcSvc", "NgcCtnrSvc", "wlidsvc", "SCardSvr"] {
            #expect(WinBackground.actions(for: service(key, start: .manual, microsoft: true)).isEmpty, "\(key)")
            #expect(WinBackground.isProtected(service(key)), "\(key)")
            // T214: disabled here before it stood on the list, it has its way back; disabled elsewhere, that is not Steinra's to undo.
            let off = service(key, running: false, start: .disabled, microsoft: true)
            #expect(WinBackground.actions(for: off, before: .manual) == [.enable] && WinBackground.actions(for: off).isEmpty, "\(key)")
            #expect(WinBackground.actions(for: service(key, microsoft: true), before: .manual).isEmpty, "\(key): only Enable")
        }
        #expect(WinBackground.actions(for: service("x\"y", running: false, start: .disabled), before: .manual).isEmpty)
    }

    /// T213: Windows ships these two off, and one of them on opens the PC to the network.
    @Test func aServiceWindowsShipsOffIsEnabledOnlyWhenSteinraDisabledIt() {
        for key in ["RemoteRegistry", "RemoteAccess"] {
            let off = service(key, running: false, start: .disabled, microsoft: true), on = service(key, running: false, start: .manual, microsoft: true)
            #expect(WinBackground.actions(for: off).isEmpty && !WinBackground.isProtected(off), "\(key)")
            #expect(WinBackground.elevated(.enable, off, before: nil) == nil)
            #expect(WinBackground.actions(for: off, before: .manual) == [.enable] && WinBackground.actions(for: on) == [.disable])
        }
        #expect(WinBackground.actions(for: service("ssh-agent", running: false, start: .disabled, microsoft: true)) == [.enable])
        #expect(WinBackground.actions(for: task("\\RemoteAccess", enabled: false)) == [.enable])
    }

    @Test func namesThatCouldCarryACommandAreRefused() {
        #expect(WinBackground.isSafeServiceName("Steam Client Service"))
        #expect(WinBackground.isSafeServiceName("GoogleUpdaterService159.0.8140.0"))
        #expect(WinBackground.isSafeServiceName("CodexSandboxService.OpenAI.Codex"))
        #expect(WinBackground.isSafeServiceName("Intel(R) TPM Provisioning Service"))
        #expect(!WinBackground.isSafeServiceName("x\" & del C:\\ & \""))
        #expect(!WinBackground.isSafeServiceName(""))
        #expect(WinBackground.actions(for: service("bad\"name")).isEmpty)
        #expect(WinBackground.isSafeTaskPath("\\SoftLanding\\S-1-5-21\\ActionCenterDeferralTask-{904671fe}"))
        #expect(WinBackground.isSafeTaskPath("\\Clips upload"))
        #expect(!WinBackground.isSafeTaskPath("\\a\" /F & calc"))
        #expect(!WinBackground.isSafeTaskPath("\\a%PATH%"))
        #expect(!WinBackground.isSafeTaskPath("no root"))
        #expect(WinBackground.actions(for: task("\\a|b")).isEmpty)
    }

    @Test func elevatedLinesAreTheToolsOwn() {
        let steam = service("Steam Client Service", running: true, start: .manual)
        #expect(WinBackground.elevated(.stop, steam, before: nil)! == ("sc.exe", ["stop", "Steam Client Service"]))
        #expect(WinBackground.elevated(.disable, steam, before: nil)! == ("sc.exe", ["config", "Steam Client Service", "start=", "disabled"]))
        let off = service("IObitUnSvr", running: false, start: .disabled)
        #expect(WinBackground.elevated(.enable, off, before: .delayed)! == ("sc.exe", ["config", "IObitUnSvr", "start=", "delayed-auto"]))
        #expect(WinBackground.elevated(.enable, off, before: .automatic)!.arguments.last == "auto")
        // Disabled before Steinra saw it, or never seen: Manual, never Automatic.
        #expect(WinBackground.elevated(.enable, off, before: nil)!.arguments.last == "demand")
        #expect(WinBackground.elevated(.enable, off, before: .disabled)!.arguments.last == "demand")
        let t = task("\\NVIDIA App SelfUpdate_{B2FE}", running: true)
        #expect(WinBackground.elevated(.disable, t, before: nil)! == ("schtasks.exe", ["/Change", "/TN", "\\NVIDIA App SelfUpdate_{B2FE}", "/DISABLE"]))
        #expect(WinBackground.elevated(.stop, t, before: nil)! == ("schtasks.exe", ["/End", "/TN", "\\NVIDIA App SelfUpdate_{B2FE}"]))
        // An action the item does not have, or a protected item: no line.
        #expect(WinBackground.elevated(.enable, steam, before: nil) == nil)
        #expect(WinBackground.elevated(.stop, service("RpcSs"), before: nil) == nil)
    }

    @Test func startTypesReadAsServicesMscNamesThem() {
        #expect(WinServiceStart(type: 2, delayed: false) == .automatic)
        #expect(WinServiceStart(type: 2, delayed: true) == .delayed)
        #expect(WinServiceStart(type: 3, delayed: false) == .manual)
        #expect(WinServiceStart(type: 4, delayed: false) == .disabled)
        #expect(WinServiceStart(type: 9, delayed: false) == nil)
        #expect(WinBackground.isUserServiceInstance(type: 0xE0))
        #expect(!WinBackground.isUserServiceInstance(type: 0x50))  // the template itself
        #expect(!WinBackground.isUserServiceInstance(type: 0x10))
    }

    @Test func microsoftIsDecidedByTheFileAndTheTasksPlace() {
        #expect(WinBackground.isMicrosoft(company: "Microsoft Corporation"))
        #expect(!WinBackground.isMicrosoft(company: "NVIDIA Corporation"))
        #expect(!WinBackground.isMicrosoft(company: nil))
        // A file without a company: Windows' own only in its folder, outside the DriverStore.
        #expect(WinBackground.serviceIsMicrosoft(program: "C:\\WINDOWS\\System32\\OpenSSH\\ssh-agent.exe", company: nil, windowsFolder: windows))
        #expect(WinBackground.serviceIsMicrosoft(program: "C:\\WINDOWS\\System32\\x.exe", company: " ", windowsFolder: windows))
        #expect(!WinBackground.serviceIsMicrosoft(program: "C:\\WINDOWS\\System32\\DriverStore\\FileRepository\\a\\b.exe", company: nil, windowsFolder: windows))
        #expect(!WinBackground.serviceIsMicrosoft(program: "C:\\Program Files\\x\\y.exe", company: nil, windowsFolder: windows))
        #expect(!WinBackground.serviceIsMicrosoft(program: "C:\\WINDOWS\\SysWOW64\\XtuService.exe", company: "Intel(R) Corporation", windowsFolder: windows))
        // A program that could not be read is unknown, never third-party: two confirmations and no tick box.
        #expect(WinBackground.serviceIsMicrosoft(program: nil, company: nil, windowsFolder: windows))
        #expect(WinBackground.taskIsMicrosoft(path: "\\Microsoft\\Windows\\Defrag\\ScheduledDefrag", author: nil, program: nil,
                                              company: nil, windowsFolder: windows))
        // The owner's own task runs conhost.exe, a Microsoft file in Windows' folder: still the owner's.
        #expect(!WinBackground.taskIsMicrosoft(path: "\\Clips upload", author: nil, program: "C:\\WINDOWS\\system32\\conhost.exe",
                                               company: "Microsoft Corporation", windowsFolder: windows))
        // Realtek's program sits in the DriverStore under Windows' folder: its file says whose it is.
        #expect(!WinBackground.taskIsMicrosoft(path: "\\RtkAudUService64_BG", author: "Realtek",
                                               program: "C:\\WINDOWS\\System32\\DriverStore\\FileRepository\\r\\RtkAudUService64.exe",
                                               company: "Realtek Semiconductor", windowsFolder: windows))
        #expect(WinBackground.taskIsMicrosoft(path: "\\OneDrive Standalone Update Task-S-1", author: nil,
                                              program: "C:\\Users\\y\\AppData\\Local\\Microsoft\\OneDrive\\OneDriveStandaloneUpdater.exe",
                                              company: "Microsoft Corporation", windowsFolder: windows))
        // Windows' tips: no author, a COM class registered nowhere - the folder says whose it is.
        #expect(WinBackground.taskIsMicrosoft(path: "\\SoftLanding\\S-1-5-21\\ActionCenterDeferralTask-{904671fe}", author: nil,
                                              program: nil, company: nil, isHandler: true, windowsFolder: windows))
        #expect(!WinBackground.taskIsMicrosoft(path: "\\GoogleSystem\\GoogleUpdater\\x", author: nil, program: nil, company: nil,
                                               isHandler: true, windowsFolder: windows))
        // A COM handler task elsewhere: the handler's file decides.
        #expect(WinBackground.taskIsMicrosoft(path: "\\SoftLanding\\S-1\\SoftLandingCreativeManagementTask", author: nil,
                                              program: "C:\\WINDOWS\\System32\\SoftLandingTask.dll", company: "Microsoft Corporation",
                                              isHandler: true, windowsFolder: windows))
    }

    @Test func imagePathsBecomeTheirProgram() {
        func program(_ image: String) -> String? { WinStartup.program(fromCommand: WinBackground.commandLine(imagePath: image, windowsFolder: windows)) }
        #expect(program("C:\\WINDOWS\\system32\\svchost.exe -k netsvcs -p") == "C:\\WINDOWS\\system32\\svchost.exe")
        #expect(program("\"C:\\Program Files\\WSL\\wslservice.exe\"") == "C:\\Program Files\\WSL\\wslservice.exe")
        #expect(program("\\SystemRoot\\System32\\x.exe") == "C:\\WINDOWS\\System32\\x.exe")
        #expect(program("system32\\DRIVERS\\y.exe") == "C:\\WINDOWS\\system32\\DRIVERS\\y.exe")
        #expect(program("\\??\\C:\\z.exe") == "C:\\z.exe")
        #expect(WinBackground.taskName(path: "\\NVIDIA\\Update") == "Update")
        #expect(WinBackground.taskFolder(path: "\\NVIDIA\\Update") == "\\NVIDIA\\")
        #expect(WinBackground.taskFolder(path: "\\Update") == "\\")
    }

    @Test func thirdPartyComesFirstThenByName() {
        let out = WinBackground.sorted([service("b", microsoft: true), service("Zeta"), task("\\alpha"), service("A", microsoft: true)])
        #expect(out.map(\.name) == ["alpha", "Zeta", "A", "b"])
    }

    @Test func aStoppedHelpersAppIsFoundByItsVendorFolder() {
        let docker = service("com.docker.service", program: "C:\\Program Files\\Docker\\Docker\\com.docker.service")
        let app = program("C:\\Program Files\\Docker\\Docker\\frontend\\Docker Desktop.exe")
        let other = program("C:\\Program Files\\Git\\git-bash.exe")
        #expect(WinBackground.related(docker, among: [other, app], windowsFolder: windows) == [app])
        // T223: the backend, which has no window to close, comes first in Windows' list.
        var backend = program("C:\\Program Files\\Docker\\Docker\\resources\\com.docker.backend.exe")
        backend.hasWindow = false
        #expect(WinBackground.related(docker, among: [backend, app], windowsFolder: windows) == [backend, app])
        #expect(WinBackground.stillOpen(docker, among: [backend, app], windowsFolder: windows, ownName: "Steinra.exe")?.program == app)
        // Store apps, and what lies in Common Files, share a folder and not a maker.
        let packaged = service("A", program: "C:\\Program Files\\WindowsApps\\A_1\\svc.exe")
        #expect(WinBackground.related(packaged, among: [program("C:\\Program Files\\WindowsApps\\B_1\\b.exe")], windowsFolder: windows).isEmpty)
        #expect(WinBackground.related(packaged, among: [program("C:\\Program Files\\WindowsApps\\A_1\\a.exe")], windowsFolder: windows).count == 1)
        #expect(WinBackground.vendorFolder("C:\\Program Files\\Common Files\\x.exe") == nil)
        // Steam's service lives in Common Files: another vendor folder than Steam's own.
        let steam = service("Steam Client Service", program: "C:\\Program Files (x86)\\Common Files\\Steam\\steamservice.exe")
        #expect(WinBackground.related(steam, among: [program("C:\\Program Files (x86)\\Steam\\steam.exe")], windowsFolder: windows).isEmpty)
        // A file straight in Program Files, or anything in Windows' folder, belongs to no vendor.
        #expect(WinBackground.vendorFolder("C:\\Program Files\\x.exe") == nil)
        #expect(WinBackground.vendorFolder("C:\\Users\\y\\AppData\\Local\\Programs\\Claude\\claude.exe") == "c:\\users\\y\\appdata\\local\\programs\\claude")
        let svchost = service("Fax", program: "C:\\WINDOWS\\system32\\svchost.exe")
        #expect(WinBackground.related(svchost, among: [program("C:\\WINDOWS\\explorer.exe")], windowsFolder: windows).isEmpty)
    }

    /// Disable remembers a service's start type; Enable uses its entry up, so a later Enable after the owner changed the
    /// service elsewhere never brings back an old one. Tasks and Stop leave the file alone.
    @Test func enableUsesTheRememberedStartUp() {
        let wsl = service("WSLService", start: .delayed), steam = service("Steam", start: .manual)
        var map = WinBackground.remembered([:], after: .disable, on: [wsl, steam, task("\\Updater")])
        #expect(map == ["WSLService": .delayed, "Steam": .manual])
        // Already disabled when Steinra disabled it again: nothing to give back, the entry stays as it was.
        map = WinBackground.remembered(map, after: .disable, on: [service("Steam", start: .disabled)])
        #expect(map["Steam"] == .manual)
        #expect(WinBackground.remembered(map, after: .stop, on: [wsl]) == map)
        map = WinBackground.remembered(map, after: .enable, on: [service("WSLService", start: .disabled)])
        #expect(map == ["Steam": .manual])
        // T223: written down before the act; surely refused, it goes again and what stood there stays.
        let written = WinBackground.remembered(map, after: .disable, on: [wsl, steam])
        #expect(written["WSLService"] == .delayed && WinBackground.takenBack(written, [wsl, steam, task("\\Updater")], before: map) == map)
        #expect(WinBackground.isSurelyRefused(.cancelled) && WinBackground.isSurelyRefused(.systemCode(5)))
        #expect(!WinBackground.isSurelyRefused(.timedOut(tool: "sc.exe", seconds: 30)), "it may have gone through: its way back stays")
    }
}
