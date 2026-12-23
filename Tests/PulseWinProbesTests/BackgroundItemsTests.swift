import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// Background items' reads and actions, run against this machine's Service Control Manager and Task Scheduler (T51).
@Suite(.serialized) struct BackgroundItemsTests {
    let windows = RunningPrograms.windowsFolder()
    func schtasks(_ arguments: [String]) -> Int32 { TaskFixture.schtasks(arguments) }
    func yearAway() -> String { TaskFixture.yearAway() }

    /// Both lists read without admin rights, and what services.msc and Task Scheduler hold comes back: Windows' own
    /// Task Scheduler service is listed, Microsoft's and protected; the Defrag task is Microsoft's.
    @Test func bothListsReadWithTheOwnersRights() throws {
        let read = BackgroundItems.read(windowsFolder: windows)
        #expect(read.servicesUnread == nil)
        #expect(read.tasksUnread == nil)
        let services = read.items.filter { $0.kind == .service }
        #expect(services.count >= 100)
        let schedule = try #require(services.first { $0.key.lowercased() == "schedule" })
        #expect(schedule.isMicrosoft)
        #expect(schedule.running)
        #expect(WinBackground.actions(for: schedule).isEmpty)
        // A shared svchost's service is judged by its DLL, not svchost.exe.
        #expect(schedule.program?.lowercased().hasSuffix(".dll") == true)
        let tasks = read.items.filter { $0.kind == .task }
        #expect(tasks.count >= 20)
        #expect(tasks.contains { $0.key.lowercased().hasPrefix("\\microsoft\\windows\\") && $0.isMicrosoft })
        // Third-party first: no Microsoft item before the last third-party one.
        if let firstMicrosoft = read.items.firstIndex(where: \.isMicrosoft) {
            #expect(!read.items[firstMicrosoft...].contains { !$0.isMicrosoft })
        }
    }

    /// A service whose own permissions refuse the owner its configuration (Windows' McmSvc on the laptop, 2026-12-06)
    /// is read from its registry key: every listed service has its program and start type, so none reads as third-party
    /// for not being known.
    @Test func everyServiceHasItsProgramAndStartType() {
        let services = BackgroundItems.read(windowsFolder: windows).items.filter { $0.kind == .service }
        #expect(services.filter { $0.program == nil }.map(\.key) == [])
        #expect(services.filter { $0.start == nil }.map(\.key) == [])
        if let mcm = services.first(where: { $0.key.lowercased() == "mcmsvc" }) {
            #expect(mcm.isMicrosoft)
            #expect(!WinBackgroundBulk.isTickable(mcm))
        }
    }

    /// Disable and Enable on a task of the owner's own, through the Task Scheduler with the owner's rights: no
    /// permission prompt, read back each time. The task is made for this test (it never runs: its one start is a year
    /// away) and deleted after.
    @Test func ownTaskIsDisabledAndEnabledWithoutAPrompt() throws {
        let name = "SteinraProbe-" + UUID().uuidString
        let path = "\\" + name
        #expect(schtasks(["/Create", "/TN", name, "/TR", "cmd.exe /c exit 0", "/SC", "ONCE", "/ST", "23:59",
                          "/SD", yearAway(), "/F"]) == 0)
        defer { _ = schtasks(["/Delete", "/TN", name, "/F"]) }
        func listed() -> WinBackgroundItem? {
            BackgroundItems.read(windowsFolder: windows).items.first { $0.key == path }
        }
        let made = try #require(listed())
        #expect(made.enabled)
        #expect(!made.isMicrosoft)
        #expect(WinBackground.actions(for: made) == [.disable])
        #expect(BackgroundItems.perform(.disable, on: made, before: nil, elevated: nil, owner: 0) == nil)
        let off = try #require(listed())
        #expect(!off.enabled)
        #expect(BackgroundItems.perform(.enable, on: off, before: nil, elevated: nil, owner: 0) == nil)
        #expect(try #require(listed()).enabled)
    }

    /// A service only an administrator may change refuses Steinra's own try as "not permitted" - the answer that
    /// sends the action to Windows' prompt - and with no elevated line it stops there, changing nothing.
    @Test func adminOnlyServiceRefusesTheOwnersRights() throws {
        // From an administrator's terminal the call would succeed and turn Windows Update off for real (T202, G6-3).
        var token: HANDLE?, elevation = TOKEN_ELEVATION(), length: DWORD = 0
        try #require(OpenProcessToken(GetCurrentProcess(), DWORD(TOKEN_QUERY), &token))
        defer { CloseHandle(token) }
        try #require(GetTokenInformation(token, TokenElevation, &elevation, DWORD(MemoryLayout<TOKEN_ELEVATION>.size), &length))
        try #require(elevation.TokenIsElevated == 0, "run the suite without administrator rights")
        let read = BackgroundItems.read(windowsFolder: windows)
        // Windows Update's service: Microsoft's, every machine has it, no user may reconfigure it.
        let item = try #require(read.items.first { $0.kind == .service && $0.key.lowercased() == "wuauserv" })
        let before = item.start
        // The page never offers it (protected); the probe is asked directly.
        #expect(BackgroundItems.serviceAction(.disable, item, before: nil) == .notPermitted)
        #expect(BackgroundItems.read(windowsFolder: windows).items.first { $0.id == item.id }?.start == before)
    }
}
