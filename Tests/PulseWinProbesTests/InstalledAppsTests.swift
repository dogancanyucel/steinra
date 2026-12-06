import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// Uninstall apps' reads and moves, run against this machine (T51). The fixture is a made-up program registered for
/// this user only — its own Uninstall key, install folder, settings folder and registry key, all named with a fresh
/// id — so no real program's entry is read for a decision or touched; whatever a failed run leaves is removed after.
@Suite(.serialized) struct InstalledAppsTests {
    struct Fixture {
        let id = "SteinraProbe" + String(UUID().uuidString.prefix(8))
        let places: WinPlaces
        var folder: String { places.local + "\\" + id }
        var roaming: String { places.roaming + "\\" + id }
        var uninstall: String { WinUninstallRules.uninstallKey + "\\" + id }
        var settings: String { "Software\\" + id }
        /// The uninstaller the Uninstall key names, not written: a leftover key is one whose uninstaller is gone.
        var uninstaller: String { folder + "\\uninst.exe" }

        init() throws {
            places = try #require(InstalledApps.places())
            let fm = FileManager.default
            try fm.createDirectory(atPath: folder + "\\bin", withIntermediateDirectories: true)
            try Data([1, 2, 3]).write(to: URL(fileURLWithPath: folder + "\\bin\\tool.exe"))
            try fm.createDirectory(atPath: roaming, withIntermediateDirectories: true)
            try Data(repeating: 7, count: 100).write(to: URL(fileURLWithPath: roaming + "\\settings.json"))
            set(uninstall, "DisplayName", id)
            set(uninstall, "InstallLocation", folder)
            set(uninstall, "UninstallString", "\"" + uninstaller + "\"")
            set(settings, "Path", "C:\\a \"b\"")
            set(settings + "\\Sub", "", "x")
        }

        func set(_ key: String, _ name: String, _ text: String) {
            let units = Array(text.utf16) + [0]
            _ = withWide(key) { k in withWide(name) { n in
                units.withUnsafeBytes { RegSetKeyValueW(HKEY_CURRENT_USER, k, n, DWORD(REG_SZ), $0.baseAddress, DWORD($0.count)) }
            }}
        }

        func cleanUp() {
            for key in [uninstall, settings] { _ = withWide(key) { RegDeleteTreeW(HKEY_CURRENT_USER, $0) } }
            for path in [folder, roaming] { try? FileManager.default.removeItem(atPath: path) }
            // The moves and the key's .reg copy went to the owner's Recycle Bin: taken out again.
            TestRecycleBin.purge(containing: id)
        }

        var entry: WinInstalled? { InstalledApps.desktop().first { $0.key == id && $0.source == .user } }
    }

    @Test func settingsListIsReadAndHoldsOnlyListedEntries() throws {
        let all = InstalledApps.desktop()
        #expect(all.count >= 1)
        #expect(all.allSatisfy { !$0.name.isEmpty })
        // Setup.exe (T84) writes Steinra's own Uninstall key, so a PC that ran it lists Steinra (laptop, 2026-12-06):
        // listed like any program, as Windows Settings does, but locked - Steinra never removes itself.
        #expect(all.filter { $0.name == ThisApp.name }.allSatisfy { !WinUninstallRules.canUninstall($0) })
    }

    @Test func theProgramsOwnPiecesAreFoundAndAFolderWithProgramsIsNotTicked() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let entry = try #require(f.entry)
        #expect(entry.installLocation == f.folder)
        #expect(WinUninstallRules.launch(entry.uninstallCommand ?? "") == WinLaunch(file: f.uninstaller, arguments: ""))
        let found = InstalledApps.pieces(entry, all: InstalledApps.desktop(), places: f.places)
        let folder = try #require(found.first { $0.piece.path == f.folder })
        #expect(folder.piece.match == .exact)
        #expect(folder.holdsPrograms)
        #expect(!folder.tickedByDefault, "an .exe is still inside")
        #expect(folder.bytes == 3)
        let roaming = try #require(found.first { $0.piece.path == f.roaming })
        #expect(roaming.piece.match == .name && !roaming.tickedByDefault && roaming.bytes == 100)
        #expect(found.contains { $0.piece == WinPiece(kind: .registry, path: f.uninstall, match: .exact) && $0.tickedByDefault })
        #expect(found.contains { $0.piece == WinPiece(kind: .registry, path: f.settings, match: .name) })
        #expect(found.allSatisfy { $0.stillInstalled == nil }, "listed, but its uninstaller is gone: a leftover entry")
    }

    @Test func movedPiecesLeaveAndAKeyGoesOnlyAfterItsCopy() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let entry = try #require(f.entry)
        let found = InstalledApps.pieces(entry, all: InstalledApps.desktop(), places: f.places)
        #expect(found.count == 4)
        let failures = InstalledApps.remove(found.map(\.piece), entry: entry, all: InstalledApps.desktop(), places: f.places, owner: 0)
        #expect(failures.isEmpty, "\(failures)")
        #expect(!FileManager.default.fileExists(atPath: f.folder))
        #expect(!FileManager.default.fileExists(atPath: f.roaming))
        #expect(!InstalledApps.keyExists(f.settings))
        #expect(!InstalledApps.keyExists(f.uninstall))
        // The copies went on to the Recycle Bin: none stays in Steinra's folder.
        let backups = (try? FileManager.default.contentsOfDirectory(atPath: f.places.local + "\\" + ThisApp.name)) ?? []
        #expect(!backups.contains { $0.hasPrefix(f.id) })
    }

    /// An uninstaller the owner cancelled leaves the program installed: its own Uninstall key, whose uninstaller is still
    /// there, is no leftover - neither offered nor removed when asked, so Settings keeps listing the program.
    @Test func anUninstallKeyWhoseUninstallerIsThereIsNoLeftover() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        try Data([1]).write(to: URL(fileURLWithPath: f.uninstaller))
        let entry = try #require(f.entry)
        let found = InstalledApps.pieces(entry, all: InstalledApps.desktop(), places: f.places)
        #expect(!found.contains { $0.piece.path == f.uninstall })
        #expect(found.contains { $0.piece.path == f.settings }, "the other keys are still read")
        #expect(!found.isEmpty && found.allSatisfy { $0.stillInstalled == f.id && !$0.tickedByDefault },
                "Windows still lists it with its uninstaller: nothing of it starts ticked")
        let key = WinPiece(kind: .registry, path: f.uninstall, match: .exact)
        let failures = InstalledApps.remove([key], entry: entry, all: InstalledApps.desktop(), places: f.places, owner: 0)
        #expect(failures == [InstalledApps.Failure(piece: key, why: .stillInstalled(f.id))])
        #expect(InstalledApps.keyExists(f.uninstall))
    }

    @Test func theCopyOfAKeyHoldsEveryValueAndSubkey() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        var keys: [WinRegFile.Key] = []
        #expect(InstalledApps.collect(f.settings, into: &keys))
        let text = WinRegFile.text(keys)
        #expect(text.contains("[HKEY_CURRENT_USER\\" + f.settings + "]\r\n\"Path\"=\"C:\\\\a \\\"b\\\"\"\r\n"))
        #expect(text.contains("[HKEY_CURRENT_USER\\" + f.settings + "\\Sub]\r\n@=\"x\"\r\n"))
        var none: [WinRegFile.Key] = []
        #expect(!InstalledApps.collect("Software\\" + f.id + "Missing", into: &none), "a key that is not there is no copy")
    }

    @Test func aFolderHoldingAnotherProgramIsNotMovedEvenWhenAsked() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let entry = try #require(f.entry)
        var other = entry; other.key = "other"; other.installLocation = f.folder + "\\bin"
        let piece = WinPiece(kind: .installFolder, path: f.folder, match: .exact)
        let failures = InstalledApps.remove([piece], entry: entry, all: [entry, other], places: f.places, owner: 0)
        #expect(failures.map(\.piece) == [piece])
        #expect(FileManager.default.fileExists(atPath: f.folder + "\\bin\\tool.exe"))
    }

    /// Inno Setup's and NSIS's uninstallers start a copy and quit: the wait follows the child. `cmd /c start /b` quits
    /// at once and leaves ping running about two seconds.
    @Test func theWaitFollowsWhatTheUninstallerStarted() throws {
        var info = STARTUPINFOW()
        info.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        var started = PROCESS_INFORMATION()
        var line = Array("cmd.exe /c start /b ping -n 3 127.0.0.1 >nul".utf16) + [0]
        #expect(CreateProcessW(nil, &line, nil, nil, false, DWORD(CREATE_NO_WINDOW), nil, nil, &info, &started))
        CloseHandle(started.hThread)
        let begun = Date()
        InstalledApps.waitForUninstaller(InstalledApps.Running(process: started.hProcess, pid: started.dwProcessId))
        #expect(Date().timeIntervalSince(begun) > 1.5, "ended with cmd, not with ping")
    }

    /// A tool's run ends with the tool, or at its time limit: a program it started that keeps the output pipe open
    /// (`start /b`, or a child left running when the tool is ended) never holds the caller until that program ends.
    /// Each ping runs about eight seconds and ends by itself.
    @Test func aToolsRunEndsWithTheToolNotWithWhatItStarted() throws {
        let cmd = RunningPrograms.windowsFolder() + "\\System32\\cmd.exe"
        var begun = Date()
        let detached = InstalledApps.captured(cmd, "/c start /b ping -n 9 127.0.0.1 >nul & echo done", tool: "cmd", seconds: 30)
        #expect(Date().timeIntervalSince(begun) < 4, "waited for the program cmd left running")
        #expect(try detached.get().output.contains("done"), "what the tool printed is kept")
        begun = Date()
        let ended = InstalledApps.captured(cmd, "/c ping -n 9 127.0.0.1 >nul", tool: "cmd", seconds: 1)
        #expect(Date().timeIntervalSince(begun) < 4, "the time limit held only until the tool was ended")
        guard case .failure(let why) = ended else { Issue.record("cmd ended before its time limit"); return }
        #expect(why == .timedOut(tool: "cmd", seconds: 1))
    }

    @Test func storeAppsReadWithSafeNamesAndAnUnsafeNameNeverRuns() throws {
        let places = try #require(InstalledApps.places())
        let apps = try InstalledApps.store(windows: places.windows).get()
        #expect(apps.count >= 1)
        #expect(apps.allSatisfy { WinUninstallRules.isSafePackageName($0.key) && $0.packageFamily != nil && !$0.name.isEmpty })
        #expect(InstalledApps.removeStoreApp("x'; Get-Process", windows: places.windows) == .unsafeLabel)
    }
}
