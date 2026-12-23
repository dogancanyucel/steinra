import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// Uninstall apps as deep as IObit (T83), run against this machine with a made-up program registered for this user: its
/// Uninstall key names an install folder in ProgramData that is already gone, and its startup entry and scheduled task
/// still start a program there - what a real uninstaller leaves behind. ProgramData, not AppData: a fixture an agent
/// writes under AppData from the Claude app lands in Claude's own package folder (LESSONS 2026-12-05). The task never
/// runs (its one start is a year away); everything is removed after.
@Suite(.serialized) struct UninstallDeepTests {
    struct Fixture {
        let id = "ZzT83Probe" + String(UUID().uuidString.prefix(8))
        let places: WinPlaces
        var folder: String { places.programData + "\\" + id }
        var program: String { folder + "\\app.exe" }
        var uninstall: String { WinUninstallRules.uninstallKey + "\\" + id }
        var run: String { #"Software\Microsoft\Windows\CurrentVersion\Run"# }  // not words: a registry key
        var task: String { "\\" + id }

        init() throws {
            places = try #require(InstalledApps.places())
            set(uninstall, "DisplayName", id)
            set(uninstall, "InstallLocation", folder)
            set(uninstall, "UninstallString", "cmd.exe /c exit 0")
            // Held until cleanUp: other suites compare two reads of the Run key (RunKeyLock).
            RunKeyLock.lock.lock()
            set(run, id, "\"" + program + "\" --background")
            #expect(TaskFixture.schtasks(["/Create", "/TN", id, "/TR", program, "/SC", "ONCE", "/ST", "23:59",
                                          "/SD", TaskFixture.yearAway(), "/F"]) == 0)
        }

        func set(_ key: String, _ name: String, _ text: String) {
            let units = Array(text.utf16) + [0]
            _ = withWide(key) { k in withWide(name) { n in
                units.withUnsafeBytes { RegSetKeyValueW(HKEY_CURRENT_USER, k, n, DWORD(REG_SZ), $0.baseAddress, DWORD($0.count)) }
            }}
        }

        func cleanUp() {
            _ = withWide(uninstall) { RegDeleteTreeW(HKEY_CURRENT_USER, $0) }
            _ = withWide(run) { k in withWide(id) { RegDeleteKeyValueW(HKEY_CURRENT_USER, k, $0) } }
            RunKeyLock.lock.unlock()
            _ = TaskFixture.schtasks(["/Delete", "/TN", id, "/F"])
            for path in [folder, folder + "Owned"] { try? FileManager.default.removeItem(atPath: path) }
            // The .reg and .xml copies of the removed entry and task went to the owner's Recycle Bin: taken out again.
            TestRecycleBin.purge(containing: id)
        }

        var entry: WinInstalled? { InstalledApps.desktop().first { $0.key == id && $0.source == .user } }
        var runPiece: WinGonePiece {
            WinGonePiece(kind: .runValue, path: "HKEY_CURRENT_USER\\" + run, value: id, program: program)
        }
    }

    /// The startup entry and the task whose program lay in the gone install folder are the program's own: listed by
    /// T83's kinds, unticked, and removed in the user's own pass (no administrator).
    @Test func registrationsWhoseProgramWasInTheInstallFolderAreListedUnticked() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let entry = try #require(f.entry)
        let found = InstalledApps.pieces(entry, all: InstalledApps.desktop(), places: f.places)
        let startup = try #require(found.first { $0.piece.kind == .startup })
        #expect(startup.piece.value == f.id && startup.piece.match == .exact)
        #expect(startup.piece.program?.lowercased() == f.program.lowercased())
        #expect(!startup.tickedByDefault && !startup.needsAdmin && !startup.elevated)
        let task = try #require(found.first { $0.piece.kind == .task })
        #expect(task.piece.path == f.task && !task.tickedByDefault)
        #expect(!found.contains { $0.piece.kind == .machineRegistry }, "nothing below HKLM goes by a fresh id")
    }

    /// The user's own pass removes both, each saved to the Recycle Bin first, and leaves nothing for the elevated copy.
    @Test func theUsersOwnPassRemovesTheEntryAndTheTask() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let entry = try #require(f.entry)
        let found = InstalledApps.pieces(entry, all: InstalledApps.desktop(), places: f.places)
        let gone = found.filter { [.startup, .task].contains($0.piece.kind) }.compactMap(WinUninstallRules.gonePiece)
        #expect(gone.count == 2)
        let own = GoneLeftovers.removeOwn(gone, places: f.places)
        #expect(own.failures.isEmpty, "\(own.failures)")
        #expect(own.elevate.isEmpty)
        #expect(Registry.text(HKEY_CURRENT_USER, f.run, f.id) == nil)
        #expect(!BackgroundItems.read(windowsFolder: f.places.windows).items.contains { $0.key == f.task })
    }

    /// A startup entry whose program is there again stays, and says whose program it is - not launchd's words.
    @Test func aRegistrationWhoseProgramIsBackStays() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        try FileManager.default.createDirectory(atPath: f.folder, withIntermediateDirectories: true)
        try Data([1]).write(to: URL(fileURLWithPath: f.program))
        let own = GoneLeftovers.removeOwn([f.runPiece], places: f.places)
        #expect(own.failures.map(\.why) == [.stillInstalled("app.exe")])
        #expect(Registry.text(HKEY_CURRENT_USER, f.run, f.id) != nil)
        // T223: the elevated copy, whose own scan does not offer it, said it was no longer there.
        #expect(GoneLeftovers.removeElevated(asked: [f.runPiece], places: f.places).map(\.why) == [.stillInstalled(f.id)])
    }

    /// T223: a startup entry whose name a `.reg` file cannot hold: its copy held the lines after the break as lines of their own, which regedit
    /// writes as administrator when he restores it.
    @Test func anEntryItsCopyCannotHoldStays() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let name = f.id + "\"=\"b\"\r\n[HKEY_LOCAL_MACHINE\\SOFTWARE\\" + f.id + "]"
        f.set(f.run, name, "\"" + f.program + "\"")
        defer { _ = withWide(f.run) { k in withWide(name) { RegDeleteKeyValueW(HKEY_CURRENT_USER, k, $0) } } }
        var piece = f.runPiece
        piece.value = name
        #expect(GoneLeftovers.removeOwn([piece], places: f.places).failures.map(\.why) == [.notPermitted])
        #expect(Registry.text(HKEY_CURRENT_USER, f.run, name) != nil)
    }

    /// A startup entry or task re-pointed since the look at a program that is there now is that program's: it stays,
    /// though the program the owner was shown is still gone.
    @Test func aRegistrationRepointedAtAProgramThatIsThereStays() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        let other = f.folder + "\\other.exe"
        try FileManager.default.createDirectory(atPath: f.folder, withIntermediateDirectories: true)
        try Data([1]).write(to: URL(fileURLWithPath: other))
        f.set(f.run, f.id, "\"" + other + "\" --background")
        #expect(TaskFixture.schtasks(["/Create", "/TN", f.id, "/TR", other, "/SC", "ONCE", "/ST", "23:59",
                                      "/SD", TaskFixture.yearAway(), "/F"]) == 0)
        let task = WinGonePiece(kind: .task, path: f.task, program: f.program)
        let own = GoneLeftovers.removeOwn([f.runPiece, task], places: f.places)
        #expect(own.failures.map(\.why) == [.stillInstalled("other.exe"), .stillInstalled("other.exe")])
        #expect(Registry.text(HKEY_CURRENT_USER, f.run, f.id) != nil)
        #expect(BackgroundItems.read(windowsFolder: f.places.windows).items.contains { $0.key == f.task })
    }

    /// The elevated copy's own checks, run here with the owner's rights: a ProgramData folder nothing owns goes; one an
    /// installed program lives in stays and names it; a Microsoft key is refused; an unknown piece answers gone.
    @Test func theElevatedCopyChecksEveryPieceItself() throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        // The free folder's name must not start with the made-up program's: a name a program goes by owns it.
        let freeID = "ZzT83Free" + String(UUID().uuidString.prefix(8))
        let free = f.places.programData + "\\" + freeID, owned = f.folder + "Owned"
        for path in [free, owned] {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            try Data([1]).write(to: URL(fileURLWithPath: path + "\\x.txt"))
        }
        f.set(f.uninstall, "InstallLocation", owned)
        // T223: an entry Settings does not show owns its folder too. Four bytes 01 00 00 00 read as the number 1.
        f.set(f.uninstall, "SystemComponent", "\u{1}")
        #expect(f.entry == nil && InstalledApps.registered().all.contains { $0.key == f.id }, "the setup: hidden from Settings' list")
        let asked = [WinGonePiece(kind: .folder, path: free), WinGonePiece(kind: .folder, path: owned),
                     WinGonePiece(kind: .machineKey, path: "SOFTWARE\\Microsoft\\Edge"),
                     WinGonePiece(kind: .folder, path: f.folder + "Missing")]
        let answers = Dictionary(uniqueKeysWithValues: GoneLeftovers.removeElevated(asked: asked, places: f.places).map { ($0.id, $0.why) })
        #expect(answers.count == 4)
        defer {
            try? FileManager.default.removeItem(atPath: free)
            TestRecycleBin.purge(containing: freeID)
        }
        #expect(answers[asked[0].id] == .some(nil))
        #expect(!FileManager.default.fileExists(atPath: free))
        #expect(answers[asked[1].id] == .some(.stillInstalled(f.id)))
        #expect(FileManager.default.fileExists(atPath: owned))
        #expect(answers[asked[2].id] == .some(.unsafeLabel))
        #expect(answers[asked[3].id] == .some(.gone))
    }
}
