import Foundation
import Testing
@testable import PulseCore

/// T94 part 1: Windows Update's drivers and firmware on the Updates page - the firmware guard, the order, the elevated
/// copy's command line and its report.
@Suite struct WinUpdatesTests {
    let bios = WinDriverUpdate(id: "0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0", title: "ASUSTeK COMPUTER INC. Driver Update (10.1.2.317)",
                               driverClass: "Firmware", date: Date(timeIntervalSince1970: 1_750_000_000))
    let apple = WinDriverUpdate(id: "11111111-2222-3333-4444-555555555555", title: "Apple, Inc. USBDevice Driver Update (552.0.0.0)",
                                driverClass: "OtherHardware", date: Date(timeIntervalSince1970: 1_745_000_000))
    let voice = WinDriverUpdate(id: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee", title: "Microsoft Corporation AudioProcessingObject Driver Update",
                                driverClass: "OtherHardware", date: Date(timeIntervalSince1970: 1_790_000_000))

    @Test func firmwareIsTheClassWindowsNamesFirmware() {
        #expect(bios.isFirmware)
        #expect(WinDriverUpdate(id: bios.id, title: "x", driverClass: "firmware").isFirmware)
        #expect(!apple.isFirmware)
        #expect(!WinDriverUpdate(id: bios.id, title: "x").isFirmware)
    }

    /// 2026-12-06: Windows Update's search (10 min under a Defender scan) no longer holds an app's Install; one install
    /// at a time still holds every Install, and Check waits for both searches.
    @Test func eachInstallWaitsOnlyForTheSearchItActsOn() {
        let askingWindowsUpdate = WinUpdates.Activity(searchingDrivers: true)
        #expect(!askingWindowsUpdate.appInstallWaits)
        #expect(askingWindowsUpdate.driverInstallWaits)
        #expect(askingWindowsUpdate.checkWaits)

        let askingWinget = WinUpdates.Activity(searchingApps: true)
        #expect(askingWinget.appInstallWaits)
        #expect(!askingWinget.driverInstallWaits)
        #expect(askingWinget.checkWaits)

        let installing = WinUpdates.Activity(installing: true)
        #expect(installing.appInstallWaits && installing.driverInstallWaits && installing.checkWaits)

        let idle = WinUpdates.Activity()
        #expect(!idle.appInstallWaits && !idle.driverInstallWaits && !idle.checkWaits)
    }

    /// Mains power and at least 30 %; on battery, low or unknown, the firmware waits.
    @Test func firmwareInstallsOnlyOnMainsWithEnoughBattery() {
        #expect(WinUpdates.firmwareBlock(pluggedIn: true, battery: 30, hasBattery: true) == nil)
        #expect(WinUpdates.firmwareBlock(pluggedIn: true, battery: 29, hasBattery: true) == .lowBattery(29))
        #expect(WinUpdates.firmwareBlock(pluggedIn: false, battery: 100, hasBattery: true) == .onBattery)
        #expect(WinUpdates.firmwareBlock(pluggedIn: nil, battery: 100, hasBattery: true) == .powerUnknown)
        #expect(WinUpdates.firmwareBlock(pluggedIn: true, battery: nil, hasBattery: true) == .powerUnknown)
        #expect(WinUpdates.firmwareBlock(pluggedIn: true, battery: nil, hasBattery: false) == nil)
    }

    @Test func firmwareComesFirstThenTheNewest() {
        #expect(WinUpdates.sorted([apple, voice, bios]).map(\.id) == [bios.id, voice.id, apple.id])
        let undated = WinDriverUpdate(id: apple.id, title: "y")
        #expect(WinUpdates.sorted([undated, voice]).map(\.title) == [voice.title, "y"])
    }

    @Test func onlyAGUIDIsAnUpdateID() {
        #expect(WinUpdates.isUpdateID("0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0"))
        #expect(WinUpdates.isUpdateID("0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0"))
        #expect(!WinUpdates.isUpdateID("0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f"))
        #expect(!WinUpdates.isUpdateID("0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1fg"))
        #expect(!WinUpdates.isUpdateID("0f1e2d3c4b5a69788796a5b4c3d2e1f0"))
        #expect(!WinUpdates.isUpdateID("' or 1=1 --"))
    }

    /// The elevated copy reads back what the page wrote, and refuses anything else, so a copy started by hand with odd
    /// flags installs nothing.
    @Test func theElevatedRequestRoundTripsAndRefusesOddInput() throws {
        let report = "C:\\Users\\me\\AppData\\Local\\Steinra\\update-install.txt"
        let id = "0a1b2c3d-00000000000012ab"
        let args = ["Steinra.exe"] + WinUpdates.installArguments(ids: [bios.id.uppercased(), apple.id], report: report, reportID: id)
        let request = try #require(WinUpdates.installRequest(args))
        #expect(request.ids == [bios.id, apple.id])
        #expect(request.report == report && request.reportID == id)
        // The report's id is right in every case below, so each refusal is its own rule's.
        let tie = [ElevatedFiles.reportIDFlag, id]
        #expect(WinUpdates.installRequest(["--install-updates", "notanid", "--install-report", report] + tie) == nil)
        #expect(WinUpdates.installRequest(["--install-updates", "", "--install-report", report] + tie) == nil)
        #expect(WinUpdates.installRequest(["--install-updates", bios.id, "--install-report", "report.txt"] + tie) == nil)
        #expect(WinUpdates.installRequest(["--install-updates", bios.id, "--install-report", "C:\\x\\..\\y.txt"] + tie) == nil)
        #expect(WinUpdates.installRequest(["--install-updates", bios.id, "--install-report", "C:\\x\\y.exe"] + tie) == nil)
        // Only the page's own report file: an approved prompt never overwrites another file as administrator.
        #expect(WinUpdates.installRequest(["--install-updates", bios.id, "--install-report", "C:\\Windows\\win.txt"] + tie) == nil)
        #expect(WinUpdates.installRequest(["--install-updates", bios.id, "--install-report", "C:\\x\\not-update-install.txt"] + tie) == nil)
        #expect(WinUpdates.installRequest(["--install-updates", bios.id] + tie) == nil)
        #expect(WinUpdates.installRequest(["--install-updates", bios.id, "--install-report", report]) == nil, "no report id, no install")
    }

    @Test func theReportRoundTrips() {
        let outcomes: WinUpdates.Report = .outcomes([
            bios.id: .needsRestart, apple.id: .installed, voice.id: .failed(hresult: Int32(bitPattern: 0x8024_0044)),
            "22222222-2222-3333-4444-555555555555": .needsTerms, "33333333-2222-3333-4444-555555555555": .notOffered,
            "44444444-2222-3333-4444-555555555555": .powerBlocked,
        ])
        for report in [outcomes, .searchFailed(hresult: Int32(bitPattern: 0x8024_402C)), .downloadFailed(hresult: nil)] {
            #expect(WinUpdates.decode(WinUpdates.encode(report)) == report)
        }
        #expect(WinUpdates.encode(.searchFailed(hresult: Int32(bitPattern: 0x8024_402C))) == "search-failed 8024402c\n")
    }

    /// An empty or garbled report is unknown, never a success.
    @Test func aGarbledReportIsUnknown() {
        #expect(WinUpdates.decode("") == nil)
        #expect(WinUpdates.decode("\(bios.id) installed extra\n") == nil)
        #expect(WinUpdates.decode("notanid installed\n") == nil)
        #expect(WinUpdates.decode("\(bios.id) failed\n") == nil)
        #expect(WinUpdates.decode("\(bios.id) failed zz\n") == nil)
        #expect(WinUpdates.decode("\(bios.id) maybe\n") == nil)
        #expect(WinUpdates.decode("search-failed\n") == nil)
    }

    @Test func wuaResultCodesBecomeOutcomes() {
        #expect(WinUpdates.outcome(resultCode: 2, hresult: 0, rebootRequired: false) == .installed)
        #expect(WinUpdates.outcome(resultCode: 3, hresult: 0, rebootRequired: true) == .needsRestart)
        #expect(WinUpdates.outcome(resultCode: 4, hresult: Int(Int32(bitPattern: 0x8024_0044)), rebootRequired: false)
                == .failed(hresult: Int32(bitPattern: 0x8024_0044)))
        #expect(WinUpdates.outcome(resultCode: 5, hresult: nil, rebootRequired: nil) == .failed(hresult: 0))
        #expect(WinUpdates.outcome(resultCode: nil, hresult: 7, rebootRequired: nil) == .failed(hresult: 7))
    }
    /// The page's answer after an install: No to Windows' prompt wins; no report, or one that leaves this update
    /// out, is unknown - never a success.
    @Test func anInstallWithoutItsOwnAnswerIsUnknown() {
        let installed: WinUpdates.Report = .outcomes([bios.id: .installed])
        #expect(WinUpdates.verdict(for: bios.id, cancelled: true, report: installed) == .cancelled)
        #expect(WinUpdates.verdict(for: bios.id, cancelled: false, report: installed) == .outcome(.installed))
        #expect(WinUpdates.verdict(for: apple.id, cancelled: false, report: installed) == .unknown)
        #expect(WinUpdates.verdict(for: bios.id, cancelled: false, report: nil) == .unknown)
        #expect(WinUpdates.verdict(for: bios.id, cancelled: false, report: .downloadFailed(hresult: nil)) == .unknown)
        #expect(WinUpdates.verdict(for: bios.id, cancelled: false, report: .downloadFailed(hresult: 5)) == .outcome(.failed(hresult: 5)))
        #expect(WinUpdates.verdict(for: bios.id, cancelled: false, report: .searchFailed(hresult: 7)) == .searchFailed(hresult: 7))
    }
}
