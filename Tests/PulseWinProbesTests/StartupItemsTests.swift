import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// Open at login's reads and its one write, run against this machine's registry (T51).
@Suite struct StartupItemsTests {
    /// The switch is written where Settings writes it and reads back off. The probe uses a value name no program has,
    /// so no real entry changes, and removes it after; a StartupApproved value without its Run value is ignored by
    /// Windows, so even a crash in between leaves nothing that starts or stops anything.
    @Test func turningOffWritesSettingsSwitchAndReadsItBack() throws {
        let name = "SteinraProbe-" + UUID().uuidString
        let key = StartupItems.approved + "Run"
        defer { _ = withWide(key) { k in withWide(name) { RegDeleteKeyValueW(HKEY_CURRENT_USER, k, $0) } } }
        let item = WinStartupItem(source: .userRun, key: name, name: name, command: "", program: nil, state: .on, fileFound: nil)
        #expect(StartupItems.turnOff(item) == nil)
        let written = try #require(Registry.values(HKEY_CURRENT_USER, key)?.first { $0.name == name }?.bytes)
        #expect(written.count == 12)
        #expect(Array(written.prefix(4)) == [3, 0, 0, 0])
        #expect(WinStartup.state(approved: written) == .off)
    }

    /// Every-user entries are never written: they need an admin's rights, which Steinra never asks for.
    @Test func everyUserAndStoreEntriesAreRefusedWithoutWriting() {
        for source in [WinStartupSource.machineRun, .machineRun32, .commonFolder, .storeApp] {
            let item = WinStartupItem(source: source, key: "x", name: "x", command: "", program: nil, state: .on, fileFound: nil)
            #expect(StartupItems.turnOff(item) == .notPermitted, "\(source)")
        }
    }

    /// The places Settings reads all read on this machine, and each Run value of the user's comes back once.
    @Test func everyPlaceReadsAndTheUsersRunValuesAreAllListed() throws {
        let (result, read) = RunKeyLock.held { (StartupItems.read(), Registry.values(HKEY_CURRENT_USER, StartupItems.run)) }
        #expect(result.unread.isEmpty)
        let values = try #require(read).filter { $0.text != nil }
        let listed = result.items.filter { $0.source == .userRun }
        #expect(Set(listed.map(\.key)) == Set(values.map(\.name)))
        #expect(listed.count == values.count)
    }

    /// A Run command naming its program without a folder ("ctfmon.exe") is started from where Windows searches, so the
    /// row's program is that file, found; a name found nowhere Steinra can search is unknown, never "its file is gone".
    /// The probe values start `cmd.exe /c exit` and a name no program has, and are removed while the lock is held.
    @Test func aBareProgramNameIsFoundWhereWindowsSearches() throws {
        let found = "SteinraProbe-" + UUID().uuidString, unknown = "SteinraProbe-" + UUID().uuidString
        let items: [WinStartupItem] = RunKeyLock.held {
            func put(_ name: String, _ command: String) {
                let bytes = Array(command.utf16) + [0]
                _ = withWide(StartupItems.run) { k in withWide(name) { v in bytes.withUnsafeBufferPointer {
                    RegSetKeyValueW(HKEY_CURRENT_USER, k, v, DWORD(REG_SZ), $0.baseAddress, DWORD($0.count * 2)) } } }
            }
            defer { for name in [found, unknown] { _ = withWide(StartupItems.run) { k in withWide(name) { RegDeleteKeyValueW(HKEY_CURRENT_USER, k, $0) } } } }
            put(found, "cmd.exe /c exit")
            put(unknown, "SteinraProbeNoSuchProgram.exe --x")
            return StartupItems.read().items
        }
        let cmd = try #require(items.first { $0.key == found })
        #expect(cmd.fileFound == true)
        #expect(cmd.program?.lowercased().hasSuffix(#"\system32\cmd.exe"#) == true, "\(cmd.program ?? "nil")")
        let nowhere = try #require(items.first { $0.key == unknown })
        #expect(nowhere.fileFound == nil)
    }

    /// Steinra's own task is switched off and back on through Task Scheduler and read back each time (T98). A probe
    /// task that runs once at 23:59 a harmless `cmd /c exit` stands in, so the real one never changes; it is deleted
    /// after, and is created off before 23:59 matters.
    @Test func steinrasTaskTurnsOffAndOnAndReadsBack() throws {
        let name = "SteinraProbe-" + UUID().uuidString
        let created = try StartupItems.schtasks("/create /tn \"\(name)\" /tr \"cmd.exe /c exit\" /sc once /st 23:59 /f").get()
        defer { _ = StartupItems.schtasks("/delete /tn \"\(name)\" /f") }
        #expect(created.code == 0)
        let item = try #require(try StartupItems.steinraTask(named: name).get())
        #expect(item.source == .steinraTask && item.state == .on && item.name == "Steinra")
        #expect(item.command == "\"cmd.exe\" /c exit")
        // The task's bare "cmd.exe" is Task Scheduler's to find, as a Run value's is: found, never gone.
        #expect(item.fileFound == true)
        #expect(StartupItems.turnOff(item) == nil)
        #expect(try StartupItems.steinraTask(named: name).get()?.state == .off)
        #expect(StartupItems.turnOn(item) == nil)
        #expect(try StartupItems.steinraTask(named: name).get()?.state == .on)
    }

    /// T223: a folder with letters the console's code page lacks: read through schtasks it came back as another path, so the row said its file was gone.
    @Test func aTasksProgramKeepsItsLetters() throws {
        let places = try #require(InstalledApps.places()), id = "ZzLetters" + String(UUID().uuidString.prefix(8))
        let folder = places.programData + "\\" + id + "\u{11F}\u{F6}\u{131}", program = folder + "\\app.exe"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        try Data([1]).write(to: URL(fileURLWithPath: program))
        #expect(TaskFixture.schtasks(["/Create", "/TN", id, "/TR", program, "/SC", "ONCE", "/ST", "23:59", "/SD", TaskFixture.yearAway(), "/F"]) == 0)
        defer { _ = TaskFixture.schtasks(["/Delete", "/TN", id, "/F"]) }
        let item = try #require(try StartupItems.steinraTask(named: id).get())
        #expect(item.program == program && item.fileFound == true, "\(item.program ?? "nil")")
    }

    /// T223 (G3-7): only "not there" and "not yours to see" are no task; a call that failed for another reason is no answer.
    @Test func aTaskThatDidNotComeIsNoneOnlyWhenWindowsSaysSo() {
        func code(_ number: UInt32) -> Refusal? { BackgroundItems.noTask(Int32(bitPattern: number)) }
        #expect(code(0x8007_0002) == nil && code(0x8007_0005) == nil)
        #expect(code(0x8007_06BA) == .systemCode(0x8007_06BA) && code(0) == .outputUnread(tool: "Task Scheduler"))
    }

    /// T223: the way back is written down before the act, and the still-running card goes only with a Quit he confirmed.
    @Test func theWayBackIsWrittenBeforeTheAct() throws {
        let page = try MeasuringCopyTests.source("BackgroundPage.swift")
        let one = try MeasuringCopyTests.window(page, from: "func actOnDrawnBackground(", to: "\n}\n")
        let many = try MeasuringCopyTests.window(page, from: "func disableTickedBackground(", to: "\n}\n")
        #expect(MeasuringCopyTests.before("rememberStarts(after: .disable, on: [item])", "BackgroundItems.perform(", in: one))
        #expect(MeasuringCopyTests.before("rememberStarts(after: .disable, on: items)", "BackgroundItems.perform(", in: many))
        #expect(one.contains("WinBackground.disabled(write: {") && one.contains("takeBack: { takeBackStarts([item], before: kept) }"))
        #expect(many.contains("if item.kind == .service, let unwritten { failures.append((item, unwritten)); continue }")
                && many.contains("if unwritten == nil { takeBackStarts(failures.filter { WinBackground.isSurelyRefused($0.1) }.map(\\.0), before: kept) }"))
        #expect(page.contains("if read.servicesUnread == nil { forgetStarts(after: read.items) }") && page.contains("guard !measuringCopy, !bgActing, !bgReadAgain, WinBackground.kept("))
        #expect(page.contains("running.isDisjoint(with: open.program.pids) { bgStillOpen = nil }"), "he closed it himself")
        #expect(try MeasuringCopyTests.source("LoginPage.swift").contains("WinFreeUp.answerRows(asked: quitPIDs"), "two programs of one name, each its own answer")
        #expect(try MeasuringCopyTests.source("FreeUpMemoryPage.swift").contains("didSet { if quitName == nil { quitPIDs = [] } }"))
        #expect(try MeasuringCopyTests.source("UpdatesPage.swift").contains("if run == .couldNotStart { return (Refusal.couldNotStart(tool: ThisApp.name).text, false, false) }"))
        #expect(page.contains("guard let row = bgStillOpen, quit(row) else { return }\n    bgStillOpen = nil"))
        // The copy that came back has other processes: its answer stays with its row.
        let settle = try MeasuringCopyTests.window(try MeasuringCopyTests.source("FreeUpMemoryPage.swift"), from: "func settleQuit(", to: "\n}\n")
        #expect(settle.contains("pageMessage = tf(.quitCameBack, [\"app\": name])\n        quitPIDs = Set(now)"))
    }

    /// No task: Steinra was not installed to start at sign-in, which reads as no row, not as a place that failed.
    @Test func aMissingTaskReadsNoneAndOnlyTheTaskTurnsOn() throws {
        #expect(try StartupItems.steinraTask(named: "SteinraProbe-none-" + UUID().uuidString).get() == nil)
        let run = WinStartupItem(source: .userRun, key: "x", name: "x", command: "", program: nil, state: .off, fileFound: nil)
        #expect(StartupItems.turnOn(run) == .notPermitted)
    }

    @Test func aMissingKeyReadsEmptyNotUnread() {
        #expect(Registry.values(HKEY_CURRENT_USER, #"Software\SteinraProbe\NoSuchKey"#)?.isEmpty == true)
        #expect(Registry.subkeys(HKEY_CURRENT_USER, #"Software\SteinraProbe\NoSuchKey"#)?.isEmpty == true)
        #expect((try? StartupItems.listing(#"C:\SteinraProbe\no such folder"#).get())?.isEmpty == true)
    }
}
