import Foundation
import Testing
@testable import PulseCore

/// The health check on Windows (T51): each row judged from Windows' own facts, an unread fact never folded into good.
@Suite struct WinHealthTests {
    /// The laptop's Micron 2400 log, 2026-11-28: critical 0, temperature 302 K, spare 100 % (threshold 5), used 8 %.
    let laptopLog: [UInt8] = [0, 0x2E, 0x01, 100, 5, 8] + [UInt8](repeating: 0, count: 506)

    @Test func nvmeLogReadsTheDisksOwnVerdictAndLifeLeft() {
        #expect(WinHealth.disk(nvmeLog: laptopLog) == WinHealth.Disk(smart: .verified, lifeLeft: 92))
        // Any Critical Warning bit is the disk reporting a fault: spare under its threshold (bit 0), read-only (bit 3).
        var spare = laptopLog
        spare[0] = 0x01
        #expect(WinHealth.disk(nvmeLog: spare)?.smart == .failing)
        var readOnly = laptopLog
        readOnly[0] = 0x08
        #expect(WinHealth.disk(nvmeLog: readOnly)?.smart == .failing)
        // Percentage Used passes 100 once the rated life is spent; life left stops at 0.
        var spent = laptopLog
        spent[5] = 130
        #expect(WinHealth.disk(nvmeLog: spent)?.lifeLeft == 0)
        // A short answer is not a log.
        #expect(WinHealth.disk(nvmeLog: [0, 0, 0]) == nil)
        #expect(HealthCheck.status(WinHealth.disk(nvmeLog: laptopLog)?.smart) == .good)
        #expect(HealthCheck.status(WinHealth.disk(nvmeLog: spare)?.smart) == .attention)
    }

    @Test func sataPredictionIsTheDisksVerdict() {
        #expect(WinHealth.disk(predictFailure: 0) == WinHealth.Disk(smart: .verified, lifeLeft: nil))
        #expect(WinHealth.disk(predictFailure: 1).smart == .failing)
    }

    @Test func batteryIsJudgedByItsShareOfDesignCapacity() throws {
        // The laptop, 2026-11-28: 33,434 of 47,997 mWh.
        let laptop = try #require(WinHealth.batteryPercent(designed: 47_997, fullCharged: 33_434, relative: false))
        #expect(abs(laptop - 69.66) < 0.01)
        #expect(WinHealth.batteryStatus(percent: laptop) == .attention)
        #expect(WinHealth.batteryStatus(percent: 80) == .good)
        #expect(WinHealth.batteryStatus(percent: 79.9) == .attention)
        // Above design capacity reads 100, as the Mac's card caps it.
        #expect(WinHealth.batteryPercent(designed: 40_000, fullCharged: 41_000, relative: false) == 100)
        // Unknown capacities and relative scales are no reading, and no reading is not a good battery.
        #expect(WinHealth.batteryPercent(designed: 0, fullCharged: 33_434, relative: false) == nil)
        #expect(WinHealth.batteryPercent(designed: 47_997, fullCharged: 0, relative: false) == nil)
        #expect(WinHealth.batteryPercent(designed: 100, fullCharged: 90, relative: true) == nil)
        #expect(WinHealth.batteryStatus(percent: nil) == .unknown)
        // A cycle count of 0 is "not counted" (the laptop's battery), never "no cycles".
        #expect(WinHealth.cycles(0) == nil)
        #expect(WinHealth.cycles(312) == 312)
    }

    @Test func oneDriveFoldersAreCountedByTheirPlace() {
        let roots = [#"C:\Users\you\OneDrive"#]
        let moved = [#"C:\Users\you\OneDrive\Desktop"#, #"c:\users\you\onedrive\Documents\"#, #"C:\Users\you\OneDrive\Pictures"#]
        #expect(WinHealth.foldersInOneDrive(moved, oneDriveRoots: roots) == 3)
        // The laptop's: nothing moved, no account.
        let home = [#"C:\Users\me\Desktop"#, #"C:\Users\me\Documents"#, #"C:\Users\me\Pictures"#]
        #expect(WinHealth.foldersInOneDrive(home, oneDriveRoots: []) == 0)
        // A sibling folder that only starts with the root's name is not inside it.
        #expect(WinHealth.foldersInOneDrive([#"C:\Users\you\OneDrive - Work\Desktop"#], oneDriveRoots: roots) == 0)
        // An account with an empty folder value matches nothing.
        #expect(WinHealth.foldersInOneDrive(home, oneDriveRoots: [""]) == 0)
    }

    @Test func backupStates() {
        #expect(WinHealth.backup(foldersInOneDrive: 3, fileHistory: false) == .oneDrive(folders: 3))
        #expect(WinHealth.backup(foldersInOneDrive: 3, fileHistory: true) == .oneDrive(folders: 3))
        #expect(WinHealth.backup(foldersInOneDrive: 1, fileHistory: true) == .fileHistory)
        #expect(WinHealth.backup(foldersInOneDrive: 1, fileHistory: false) == .oneDrive(folders: 1))
        #expect(WinHealth.backup(foldersInOneDrive: 0, fileHistory: false) == .notSetUp)
        #expect(WinHealth.status(.oneDrive(folders: 3)) == .good)
        #expect(WinHealth.status(.oneDrive(folders: 2)) == .attention)
        #expect(WinHealth.status(.notSetUp) == .attention)
        // Set up but its date unread: unknown, never "backed up".
        #expect(WinHealth.status(.fileHistory) == .unknown)
        #expect(WinHealth.status(nil as WinHealth.Backup?) == .unknown)
    }

    @Test func updatesSplitAsSettingsListsThem() {
        // The laptop's local search, 2026-11-28: a Defender definition update and two optional drivers.
        let found = [
            WinHealth.Update(title: "Security Intelligence Update for Microsoft Defender Antivirus - KB2267602", automatic: true,
                             categories: ["E0789628-CE08-4437-BE74-2495B842F43B", "8c3fcc84-7410-4a95-8b89-a166a0190486"]),
            WinHealth.Update(title: "Apple, Inc. USBDevice Driver Update (552.0.0.0)", automatic: false, categories: ["ebfc1fc5-71a4-4f7b-9aca-3b9a503104a0"]),
            WinHealth.Update(title: "2026-11 Cumulative Update for Windows 11", automatic: true, categories: ["0fa1201d-4330-4fa8-8ae9-b877473b6441"]),
        ]
        let day = Date(timeIntervalSince1970: 1_795_800_000)
        let u = WinHealth.updates(found, checked: day, restart: false)
        #expect(u.waiting == ["2026-11 Cumulative Update for Windows 11"])
        #expect(u.optional == ["Apple, Inc. USBDevice Driver Update (552.0.0.0)"])
        #expect(u.checked == day)
        #expect(WinHealth.status(u) == .attention)
        // Definitions and optional drivers alone need nothing.
        let quiet = WinHealth.updates(Array(found.prefix(2)), checked: day, restart: false)
        #expect(quiet.waiting.isEmpty)
        #expect(WinHealth.status(quiet, now: day.addingTimeInterval(29 * 86_400)) == .good)
        #expect(WinHealth.status(quiet, now: day.addingTimeInterval(31 * 86_400)) == .unknown, "an old answer says nothing about today")
        #expect(WinHealth.status(u, now: day.addingTimeInterval(400 * 86_400)) == .attention)
        // A pending restart needs attention even with nothing waiting; an unread one is neither that nor "all is well" (T223).
        #expect(WinHealth.status(WinHealth.updates([], checked: day, restart: true)) == .attention)
        #expect(WinHealth.status(WinHealth.updates([], checked: nil, restart: false)) == .unknown, "Windows never looked")
        #expect(WinHealth.status(WinHealth.updates([], checked: day, restart: false), now: day) == .good)
        #expect(WinHealth.status(WinHealth.updates([], checked: day, restart: nil), now: day) == .unknown)
        #expect(WinHealth.status(WinHealth.updates([], checked: day, restart: false, partly: true), now: day) == .unknown, "some of the updates unread")
        #expect(WinHealth.status(WinHealth.updates(found, checked: day, restart: nil, partly: true), now: day) == .attention, "what was read waits")
        #expect(WinHealth.status(nil as WinHealth.Updates?) == .unknown)
    }

    @Test func oleDatesAreReadAsUTC() throws {
        // 45658.5 = 2025-01-01 12:00 UTC.
        let date = try #require(WinHealth.date(oleAutomation: 45_658.5))
        #expect(date == Date(timeIntervalSince1970: 1_735_732_800))
        #expect(WinHealth.date(oleAutomation: 0) == nil)
        #expect(WinHealth.date(oleAutomation: .nan) == nil)
    }
}

/// T202 (G5-6): the temperature bit of the NVMe warning byte is no fault; any other bit is, with or without it.
@Suite struct WarmDiskTests {
    @Test func aWarmDiskIsNotFailing() {
        #expect(WinHealth.disk(nvmeLog: [0x02, 0, 0, 0, 0, 8])?.smart == .verified)
        for fault: UInt8 in [0x01, 0x04, 0x08, 0x10, 0x20, 0x06] {
            #expect(WinHealth.disk(nvmeLog: [fault, 0, 0, 0, 0, 8])?.smart == .failing, "\(fault)")
        }
    }
}
