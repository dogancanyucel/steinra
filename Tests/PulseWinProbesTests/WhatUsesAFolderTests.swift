import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T223 (G2): a folder something uses is neither ticked nor taken, by the scan, his own pass, the elevated copy and Uninstall apps alike, and "not read" is
/// never "nobody's". Run against this PC in a made-up set of program places, so a scan sees only what a test put there; the startup entries are real values
/// in his Run key under a fresh name, taken out again.
@Suite(.serialized) struct WhatUsesAFolderTests {
    struct Fixture {
        let id = "ZzG2" + String(UUID().uuidString.prefix(8))
        let base: String
        let places: WinPlaces
        static let run = #"Software\Microsoft\Windows\CurrentVersion\Run"#  // not words: a registry key

        init() throws {
            let real = try #require(InstalledApps.places())
            // Under ProgramData: a folder made below the real AppData lands in Claude's own package (LESSONS 2026-12-05).
            base = real.programData + "\\" + id
            let home = base + "\\Users\\me"
            places = WinPlaces(home: home, roaming: home + "\\Roaming", local: home + "\\Local", programData: base + "\\Data", programFiles: base + "\\PF",
                               programFilesX86: base + "\\PF86", windows: real.windows, startMenus: [], ownFolder: real.ownFolder)
        }

        /// A folder with a script in it that nothing wrote to for 40 days.
        func make(_ folder: String, _ file: String = "run.cmd") throws {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try Data("echo".utf8).write(to: URL(fileURLWithPath: folder + "\\" + file))
            for path in [folder + "\\" + file, folder] {
                try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-40 * 86_400)], ofItemAtPath: path)
            }
        }

        static func set(_ key: String, _ name: String, _ text: String) {
            let units = Array(text.utf16) + [0]
            _ = withWide(key) { k in withWide(name) { n in
                units.withUnsafeBytes { RegSetKeyValueW(HKEY_CURRENT_USER, k, n, DWORD(REG_SZ), $0.baseAddress, DWORD($0.count)) }
            }}
        }

        /// The value stands in his real Run key while `body` runs.
        func withRun<T>(_ command: String, _ body: () throws -> T) rethrows -> T {
            RunKeyLock.lock.lock()
            Self.set(Self.run, id, command)
            defer {
                _ = withWide(Self.run) { k in withWide(id) { RegDeleteKeyValueW(HKEY_CURRENT_USER, k, $0) } }
                RunKeyLock.lock.unlock()
            }
            return try body()
        }

        func cleanUp() { try? FileManager.default.removeItem(atPath: base); TestRecycleBin.purge(containing: id) }
        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
        /// The groups of the folders made here: this PC's own broken entries stand in every scan.
        func mine(_ groups: [WinGoneGroup]) -> [WinGoneGroup] { groups.filter { $0.pieces.contains { $0.piece.kind == .folder } } }
    }

    /// Task Scheduler gave no answer; the rest reads as it is.
    static var silentTasks: GoneLeftovers.Readers {
        var readers = GoneLeftovers.Readers()
        readers.background = { _ in BackgroundItems.Read(items: [], servicesUnread: nil, tasksUnread: .couldNotStart(tool: "Task Scheduler")) }
        return readers
    }

    /// His own startup entry `cmd /c ...\run.cmd`: the program is cmd.exe, and the script's folder stood as nobody's, ticked.
    @Test func aScriptThatStartsByItselfKeepsItsFolder() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let mine = f.places.roaming + "\\" + f.id, machines = f.places.programData + "\\" + f.id, nobodys = f.places.roaming + "\\Zq" + f.id
        for folder in [mine, machines, nobodys] { try f.make(folder) }
        try f.withRun("cmd /c \"" + mine + "\\run.cmd\" " + machines + " -quiet") {
            let scan = GoneLeftovers.scan(places: f.places)
            let groups = f.mine(scan.groups)
            #expect(scan.isWhole && groups.map(\.reason) == [.nothingOwns, .started(by: f.id)], "\(groups.map { ($0.name, $0.reason) })")
            #expect(groups.first?.name == "Zq" + f.id && groups.first?.tickedByDefault == true)
            let pieces = [mine, nobodys].map { WinGonePiece(kind: .folder, path: $0) }
            let own = GoneLeftovers.removeOwn(pieces, places: f.places, owners: { WinGoneRules.owners([], packages: []) })
            #expect(own.failures.map(\.why) == [.stillInstalled(f.id)] && f.exists(mine) && !f.exists(nobodys))
            let asked = WinGonePiece(kind: .folder, path: machines, byHand: true)
            #expect(GoneLeftovers.removeElevated(asked: [asked], places: f.places).map(\.why) == [.stillInstalled(f.id)] && f.exists(machines))
        }
    }

    /// Part of what starts by itself could not be read: no folder is ticked, and one the look had ticked stays; his own tick, put on a row that said so, stands.
    @Test func whatCouldNotBeReadTicksNothing() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let mine = f.places.roaming + "\\" + f.id, machines = f.places.programData + "\\Zq" + f.id
        for folder in [mine, machines] { try f.make(folder) }
        let groups = f.mine(GoneLeftovers.scan(places: f.places, readers: Self.silentTasks).groups)
        #expect(groups.map(\.reason) == [.unread, .unread] && groups.allSatisfy { !$0.tickedByDefault && $0.canTick })
        func own(_ piece: WinGonePiece) -> [Refusal] {
            GoneLeftovers.removeOwn([piece], places: f.places, owners: { WinGoneRules.owners([], packages: []) }, starts: { GoneLeftovers.Registrations(isWhole: false) }).failures.map(\.why)
        }
        #expect(own(WinGonePiece(kind: .folder, path: mine)) == [.processesUnread] && f.exists(mine))
        #expect(own(WinGonePiece(kind: .folder, path: mine, byHand: true)).isEmpty && !f.exists(mine))
        func elevated(_ piece: WinGonePiece) -> [Refusal?] { GoneLeftovers.removeElevated(asked: [piece], places: f.places, readers: Self.silentTasks).map(\.why) }
        #expect(elevated(WinGonePiece(kind: .folder, path: machines)) == [.processesUnread] && f.exists(machines))
        #expect(elevated(WinGonePiece(kind: .folder, path: machines, byHand: true)) == [nil] && !f.exists(machines))
    }

    /// Every list that can fail makes the whole "not whole"; a Store app's starts use no folder shown here.
    @Test func eachUnreadListIsNoticed() throws {
        let places = try Fixture().places
        func whole(_ change: (inout GoneLeftovers.Readers) -> Void) -> Bool {
            var readers = GoneLeftovers.Readers()
            readers.startup = { ([], []) }; readers.unlisted = { ([], true) }; readers.drivers = { [] }
            readers.background = { _ in BackgroundItems.Read(items: [], servicesUnread: nil, tasksUnread: nil) }
            change(&readers)
            return GoneLeftovers.registrations(places: places, readers: readers).isWhole
        }
        #expect(whole { _ in } && whole { $0.startup = { ([], [(.storeApp, .notPermitted)]) } })
        #expect(!whole { $0.startup = { ([], [(.machineRun, .notPermitted)]) } } && !whole { $0.unlisted = { ([], false) } } && !whole { $0.drivers = { nil } })
        #expect(!whole { $0.background = { _ in BackgroundItems.Read(items: [], servicesUnread: .notPermitted, tasksUnread: nil) } })
        #expect(!whole { $0.background = { _ in BackgroundItems.Read(items: [], servicesUnread: nil, tasksUnread: nil, tasksMissing: 1) } })
        let real = BackgroundItems.read(windowsFolder: places.windows, starts: true)
        #expect(real.isWhole && real.items.count > 50 && real.items.allSatisfy { $0.starts != nil }, "this PC's own: \(real.tasksMissing) gave no answer")
        #expect((BackgroundItems.drivers()?.count ?? 0) > 20)
    }

    /// What a live entry names counts when it is there; what it names and is gone is looked at first; a broken entry starts nothing, so it holds nothing.
    @Test func onlyAnEntryThatStartsHoldsWhatItNames() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let folder = f.places.programData + "\\" + f.id
        try f.make(folder)
        func registered(_ command: String) throws -> GoneLeftovers.Registrations {
            try f.withRun(command) {
                var readers = Self.silentTasks
                readers.drivers = { [] }
                return GoneLeftovers.registrations(places: f.places, readers: readers)
            }
        }
        func holds(_ list: [(name: String, program: String)]) -> Bool { list.contains { $0.name == f.id && WinUninstallRules.isInside($0.program, folder) } }
        let live = try registered("rundll32.exe " + folder + "\\run.cmd,Start")
        #expect(holds(live.uses) && !holds(live.mentions))
        let stale = try registered("cmd /c " + folder + "\\gone.cmd")
        #expect(holds(stale.mentions) && !holds(stale.uses), "the folder is there and the script is not")
        let broken = try registered("\"" + f.base + "\\gone.exe\" --data " + folder)
        #expect(!holds(broken.starters) && !holds(broken.mentions) && broken.broken.contains { $0.found.piece.value == f.id })
        // T223 (G2-10): a program in a folder he may not read may be there: the entry is live and never offered.
        let closed = folder + "\\bin", user = environmentValue("USERNAME") ?? "", icacls = WholeDriveWalkTests().icacls
        try f.make(closed, "app.exe")
        defer { _ = try? icacls([closed, "/remove:d", user]) }
        try #require(try icacls([closed, "/deny", user + ":(OI)(CI)(RX)"]) == 0)
        let hidden = try registered("\"" + closed + "\\app.exe\"")
        #expect(hidden.live.contains { $0.name == f.id } && !hidden.broken.contains { $0.found.piece.value == f.id } && holds(hidden.uses))
    }

    /// `...\Booking.com App\app.exe --min` without quotes: by its text cut after ".com" the program was gone, and the last look before the removal cut it the same way.
    @Test func theLastLookReadsTheWholeLine() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let folder = f.places.programData + "\\Booking.com App", program = folder + "\\app.exe"
        try f.make(folder, "app.exe")
        try f.withRun(program + " --min") {
            let item = try #require(StartupItems.read().items.first { $0.key == f.id })
            #expect(item.program == program && item.fileFound == true)
            let shown = WinGonePiece(kind: .runValue, path: "HKEY_CURRENT_USER\\" + Fixture.run, value: f.id, program: f.places.programData + "\\Booking.com")
            #expect(GoneLeftovers.removeOwn([shown], places: f.places).failures.map(\.why) == [.stillInstalled("app.exe")])
            #expect(Registry.text(HKEY_CURRENT_USER, Fixture.run, f.id) != nil)
        }
        let service = BackgroundItems.startsNow(service: "Schedule", windowsFolder: f.places.windows)
        #expect(service.found == true && service.program?.lowercased().hasSuffix(".dll") == true && service.words.lowercased().contains(".dll"), "a shared svchost runs the service's library")
    }

    /// The first program of a task is gone and the second is there: the task still works, and stood as a leftover.
    @Test func aTaskIsGoneWithTheLastOfItsPrograms() throws {
        let places = try #require(InstalledApps.places())
        func starts(_ programs: [String]) -> WinBackgroundItem.Starts {
            let xml = "<Task><Actions>" + programs.map { "<Exec><Command>" + $0 + "</Command></Exec>" }.joined() + "</Actions></Task>"
            return BackgroundItems.starts(taskXML: xml, windowsFolder: places.windows)
        }
        let gone = places.programData + "\\ZzNoSuch\\a.exe", there = places.windows + "\\explorer.exe"
        #expect(starts([gone, there]).found == true && starts([gone, there]).program == there)
        #expect(starts([gone]).found == false && starts([gone]).program == gone && starts([]).found == nil)
        #expect(starts([gone, "zz-no-such-tool"]).found == nil, "a bare name Windows may still find")
    }

    /// Uninstall apps: a hidden component in the program's folder, a script there that starts by itself, and a list that could not be read.
    @Test func uninstallAppsKeepsWhatAnotherProgramUses() throws {
        let f = try Fixture()
        let key = WinUninstallRules.uninstallKey + "\\" + f.id, hidden = key + "Runtime", folder = f.places.local + "\\" + f.id
        defer { f.cleanUp(); for k in [key, hidden] { _ = withWide(k) { RegDeleteTreeW(HKEY_CURRENT_USER, $0) } } }
        try f.make(folder)
        Fixture.set(key, "DisplayName", f.id)
        Fixture.set(key, "InstallLocation", folder)
        let entry = try #require(InstalledApps.desktop().first { $0.key == f.id })
        func look() -> WinFoundPiece? { InstalledApps.pieces(entry, all: [entry], places: f.places).first { $0.piece.kind == .installFolder } }
        let piece = try #require(look())
        #expect(piece.tickedByDefault && piece.startedBy == nil)
        // One that starts by itself and works in it: not ticked, and taken only by his own tick.
        try f.withRun("cmd /c " + folder + "\\run.cmd") {
            let used = try #require(look())
            #expect(used.startedBy == f.id && !used.tickedByDefault)
            let kept = InstalledApps.remove([piece.piece], entry: entry, all: [entry], places: f.places, owner: 0)
            #expect(kept == [InstalledApps.Failure(piece: piece.piece, why: .stillInstalled(f.id))] && f.exists(folder))
            // T223: his own tick, on a row that named nobody: it was never the answer to this.
            func his(saidUsed: Set<String>) -> [InstalledApps.Failure] {
                InstalledApps.remove([piece.piece], entry: entry, all: [entry], places: f.places, owner: 0, byHand: [piece.piece.id], saidUsed: saidUsed)
            }
            #expect(his(saidUsed: []) == kept && f.exists(folder))
            #expect(his(saidUsed: [piece.piece.id]).isEmpty && !f.exists(folder), "the row had named it, and he ticked it all the same")
            try f.make(folder)
        }
        // Not listed by Settings, and its folder is inside: by the page's list the whole went. Four bytes 01 00 00 00 read as the number 1.
        Fixture.set(hidden, "DisplayName", f.id + "Runtime")
        Fixture.set(hidden, "InstallLocation", folder + "\\Runtime")
        Fixture.set(hidden, "SystemComponent", "\u{1}")
        #expect(!InstalledApps.desktop().contains { $0.key == f.id + "Runtime" } && look() == nil)
        let kept = InstalledApps.remove([piece.piece], entry: entry, all: [entry], places: f.places, owner: 0, byHand: [piece.piece.id])
        #expect(kept == [InstalledApps.Failure(piece: piece.piece, why: .fileStillInPlace(folder))] && f.exists(folder))
    }

    @Test func aListNotReadWholeSaysNothingIsGone() throws {
        let places = try #require(InstalledApps.places()), unread = InstalledApps.Registered(isWhole: false)
        let entry = WinInstalled(source: .machine, key: "ZzNoSuch", name: "ZzNoSuch")
        #expect(InstalledApps.isBack(entry, shownInstalled: false, now: unread) && !InstalledApps.isBack(entry, shownInstalled: false, now: InstalledApps.Registered()))
        #expect(PortablePrograms.find(places: places, installed: unread).isEmpty, "an installed program would stand there as one never installed")
        #expect(InstalledApps.registered().isWhole, "this PC's own list")
    }

    /// Steinra runs from sign-in: a OneDrive set up since has its folder in its account's key alone.
    @Test func oneDrivesFolderIsReadFromItsAccountNow() throws {
        let key = #"Software\SteinraProbeG2"# + String(UUID().uuidString.prefix(8))
        defer { _ = withWide(key) { RegDeleteTreeW(HKEY_CURRENT_USER, $0) } }
        Fixture.set(key + #"\Business1"#, "UserFolder", #"D:\Cloud"#)
        Fixture.set(key + #"\Personal"#, "Other", "x")
        #expect(HealthReadings.oneDriveFolders(accounts: key) == [#"D:\Cloud"#])
        let source = try String(contentsOf: Self.probes.appendingPathComponent("InstalledApps.swift"), encoding: .utf8)
        #expect(source.contains(".compactMap(environmentValue) + (HealthReadings.oneDriveFolders() ?? [])"))
    }

    @Test func shortNamesAndVariablesAreWrittenOut() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let folder = f.base + "\\A Long Folder Name"
        try f.make(folder)
        var buffer = [WCHAR](repeating: 0, count: 1024)
        let length = withWide(folder) { GetShortPathNameW($0, &buffer, DWORD(buffer.count)) }
        let short = String(decoding: buffer.prefix(Int(length)), as: UTF16.self)
        #expect(StartupItems.long(short + "\\gone.cmd").lowercased() == (folder + "\\gone.cmd").lowercased(), "\(short)")
        #expect(StartupItems.long(#"C:\x\y.exe"#) == #"C:\x\y.exe"# && StartupItems.long(#"C:\NOSUCH~1\y.exe"#) == #"C:\NOSUCH~1\y.exe"#)
        let data = environmentValue("ProgramData") ?? ""
        #expect(StartupItems.withVariables(#"-File $env:ProgramData\a.ps1 ${env:ProgramData}\b %ProgramData%\c"#) == "-File " + data + #"\a.ps1 "# + data + #"\b "# + data + #"\c"#)
        let long = String(repeating: "x", count: 40_000)
        #expect(Registry.expanded(long + "%ProgramData%") == long + data, "past the first room given")
    }

    static let probes = MainWindowTimerTests.sources.deletingLastPathComponent().appendingPathComponent("PulseWinProbes")

    /// A folder listing that breaks off is not its end (G2-11): every loop here asks, or says what a short list does.
    @Test func everyListingAsksHowItEnded() throws {
        for file in try FileManager.default.contentsOfDirectory(at: Self.probes, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (n, line) in lines.enumerated() where line.contains("while FindNextFileW(") {
                let next = lines[(n + 1)..<min(n + 4, lines.count)].joined()
                #expect(next.contains("listedToTheEnd()") || next.contains("ERROR_NO_MORE_FILES") || line.contains("// cut short: "), "\(file.lastPathComponent):\(n + 1)")
            }
        }
    }

    /// The app target has no test module: that its pages hand the rules what they need is read from their sources.
    @Test func thePagesHandOnWhatWasReadAndWhatHeTicked() throws {
        let page = try MeasuringCopyTests.source("UninstallPage.swift"), gone = try MeasuringCopyTests.source("GonePage.swift"), disk = try MeasuringCopyTests.source("DiskPage.swift")
        #expect(page.contains("InstalledApps.startUninstaller(entry.uninstallCommand ?? \"\", owner: window)"))
        #expect(page.contains("byHand: Set(chosen.filter { !$0.tickedByDefault }.map(\\.id))"))
        #expect(gone.contains("p.byHand = !g.tickedByDefault") && gone.contains("t(goneUnread ? .healthNotRead : .lfNone)"))
        #expect(disk.components(separatedBy: "let app = uninstallable(file)").count == 3)
        let files = try String(contentsOf: Self.probes.appendingPathComponent("LargeFiles.swift"), encoding: .utf8)
        #expect(files.contains("owners = GoneLeftovers.owners(registered)") && files.contains("file.ownerUnread = !owners.isWhole"))
    }
}
