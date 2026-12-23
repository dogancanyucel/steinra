import Testing
@testable import PulseCore

/// Background items ticked and disabled together on Windows (T103, the Mac's T76).
@Suite struct WinBackgroundBulkTests {
    func item(_ key: String, kind: WinBackgroundKind = .service, microsoft: Bool = false, enabled: Bool = true,
              start: WinServiceStart? = .automatic) -> WinBackgroundItem {
        WinBackgroundItem(kind: kind, key: key, name: key, program: nil, isMicrosoft: microsoft, running: true,
                          start: kind == .service ? start : nil, enabled: enabled, canStop: true)
    }

    /// Only a third-party row that offers Disable gets a tick box: Microsoft's, a disabled one and a protected one
    /// (an untouchable service, a boot driver) do not, so Tick all never reaches them.
    @Test func onlyThirdPartyRowsThatOfferDisableAreTickable() {
        #expect(WinBackgroundBulk.isTickable(item("SteamClientService")))
        #expect(WinBackgroundBulk.isTickable(item("\\Updater", kind: .task)))
        #expect(!WinBackgroundBulk.isTickable(item("SysMain", microsoft: true)))
        #expect(!WinBackgroundBulk.isTickable(item("SteamClientService", enabled: false, start: .disabled)))
        #expect(!WinBackgroundBulk.isTickable(item("RpcSs")))
        #expect(!WinBackgroundBulk.isTickable(item("SomeDriver", start: .boot)))
    }

    /// Tick all ticks the tickable rows shown; a read afterwards drops ticks of rows now disabled or gone.
    @Test func tickAllThenAReadKeepsOnlyRowsStillTickable() {
        let steam = item("Steam"), updater = item("\\Updater", kind: .task), windows = item("SysMain", microsoft: true)
        let all = WinBackgroundBulk.tickAll(shown: [steam, updater, windows])
        #expect(all == ["service:Steam", "task:\\Updater"])
        let after = WinBackgroundBulk.ticks(all, after: [item("Steam", enabled: false, start: .disabled), windows])
        #expect(after.isEmpty)
    }

    /// A service and a task of one name are two rows.
    @Test func aServiceAndATaskOfOneNameAreTwoIds() {
        #expect(WinBackgroundBulk.id(item("Adobe")) != WinBackgroundBulk.id(item("Adobe", kind: .task)))
    }

    /// The request goes one id a line and comes back each once; the elevated copy resolves each against its own read.
    @Test func theElevatedCopyResolvesEachIdAgainstItsOwnRead() {
        let steam = item("Steam"), windows = item("SysMain", microsoft: true)
        let text = WinBackgroundBulk.request([steam, windows, steam])
        #expect(WinBackgroundBulk.asked(text) == ["service:Steam", "service:SysMain"])
        #expect(WinBackgroundBulk.resolve("service:Steam", in: [steam]) == .success(steam))
        #expect(WinBackgroundBulk.resolve("service:SysMain", in: [windows]) == .failure(.notPermitted))
        #expect(WinBackgroundBulk.resolve("service:Gone", in: [steam]) == .failure(.gone))
    }

    /// The copy's files are read back only as absolute paths ending in their own names in one folder.
    @Test func theElevatedFilesMustSitInOneFolderUnderTheirNames() {
        let folder = #"C:\Users\x\AppData\Local\Steinra\"#
        let sha = Sha256.hex([]), id = "0a1b2c3d-00000000000012ab"
        let good = WinBackgroundBulk.elevatedArguments(request: folder + WinBackgroundBulk.requestName,
                                                       report: folder + WinBackgroundBulk.reportName, sha: sha, reportID: id)
        #expect(WinBackgroundBulk.elevatedFiles(good)?.sha == sha)
        let elsewhere = WinBackgroundBulk.elevatedArguments(request: folder + WinBackgroundBulk.requestName,
                                                            report: #"C:\Temp\"# + WinBackgroundBulk.reportName, sha: sha, reportID: id)
        #expect(WinBackgroundBulk.elevatedFiles(elsewhere) == nil)
        #expect(WinGoneRules.elevatedFiles(good) == nil)
    }
}
