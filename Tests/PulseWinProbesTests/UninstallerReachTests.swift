import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T202 (G1-5, G1-4): what removes a program's registry pieces judges only what it can see.
@Suite struct UninstallerReachTests {
    /// An uninstaller on a drive that is not there (unplugged) may still be there; only a file missing from a drive that
    /// is there is gone. Read as gone, the program's machine Uninstall key was deleted.
    @Test func anUninstallerOnAMissingDriveMayStillBeThere() throws {
        let drives = GetLogicalDrives()
        let free = try #require((0..<26).reversed().first { drives & (1 << DWORD($0)) == 0 }, "every drive letter is taken")
        let letter = String(UnicodeScalar(UInt8(65 + free)))
        #expect(StartupItems.mayBeProgram(letter + ":\\Programs\\Tool\\uninstall.exe"), "an unplugged drive read as gone")
        let temp = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\")
        #expect(!StartupItems.mayBeProgram(temp) && !StartupItems.mayBeProgram(temp + "steinra-gone-\(UUID().uuidString)\\uninstall.exe"))
        #expect(StartupItems.mayBeProgram(RunningPrograms.windowsFolder() + "\\System32\\cmd.exe"))
        // T223: what starts there is unknown, and as a leftover it is shown with its drive, never as gone.
        let away = letter + ":\\Programs\\Tool\\tool.exe", places = try #require(InstalledApps.places())
        #expect(StartupItems.look(away) == nil && GoneLeftovers.missingDrive(away) == letter + ":" && GoneLeftovers.found(away, kind: .task) == nil)
        #expect(GoneLeftovers.stillGoneRefusal(WinGonePiece(kind: .task, path: "\\Tool", program: away), places) == nil, "his tick on a row that names the drive")
        let all: (String) -> Bool = StartupItems.mayBeProgram
        let command = "\"" + letter + ":\\Programs\\Tool\\uninstall.exe\" /S"
        #expect(WinUninstallRules.uninstallKeyRefusal(uninstallCommand: command, name: "Tool", exists: all) == .stillInstalled("Tool"))
    }

    /// T223: a program in a folder this account may not read may be there: its startup entry is no leftover, and the folder is not known to be empty.
    @Test func aProgramInAFolderHeMayNotReadIsNotGone() throws {
        let places = try #require(InstalledApps.places())
        let folder = places.programData + "\\ZzClosed" + String(UUID().uuidString.prefix(8)), closed = folder + "\\bin", user = environmentValue("USERNAME") ?? ""
        try FileManager.default.createDirectory(atPath: closed, withIntermediateDirectories: true)
        try Data([1]).write(to: URL(fileURLWithPath: closed + "\\app.exe"))
        let icacls = WholeDriveWalkTests().icacls
        defer { _ = try? icacls([closed, "/remove:d", user]); try? FileManager.default.removeItem(atPath: folder) }
        try #require(try icacls([closed, "/deny", user + ":(OI)(CI)(RX)"]) == 0)
        let program = closed + "\\app.exe"
        #expect(StartupItems.look(program) == nil, "the setup: Windows refuses the look")
        #expect(GoneLeftovers.stillGoneRefusal(WinGonePiece(kind: .runValue, path: "HKEY_CURRENT_USER\\Run", value: "x", program: program), places) == .stillInstalled("app.exe"))
        let walk = InstalledApps.measure(folder)
        #expect(walk.unread && !walk.programs, "no program was seen in it, and that says nothing")
    }

    /// A key with a line break in a value's name is not removed: its `.reg` copy could not hold it, and the line would
    /// end up as lines of their own in the copy the owner restores with regedit.
    @Test func aKeyWhoseValueNameHoldsALineBreakIsNotRemoved() throws {
        #expect(!WinRegFile.canHold("a\r\n[HKEY_LOCAL_MACHINE\\SOFTWARE\\X]") && WinRegFile.canHold("DisplayName") && WinRegFile.canHold(""))
        let key = "Software\\SteinraT202Probe" + String(UUID().uuidString.prefix(8))
        var handle: HKEY?
        try #require(withWide(key) { RegCreateKeyExW(HKEY_CURRENT_USER, $0, 0, nil, 0, DWORD(0xF003F), nil, &handle, nil) } == ERROR_SUCCESS)
        // With the rule broken the key goes and its .reg copy to the real Recycle Bin: both taken back by the unique name.
        defer {
            _ = withWide(key) { RegDeleteTreeW(HKEY_CURRENT_USER, $0) }
            TestRecycleBin.purge(containing: String(key.split(separator: "\\").last ?? ""))
        }
        let data = Array("x\0".utf16).flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        _ = withWide("a\r\n[HKEY_LOCAL_MACHINE\\SOFTWARE\\X]") { name in
            data.withUnsafeBufferPointer { RegSetValueExW(handle, name, 0, DWORD(REG_SZ), $0.baseAddress, DWORD($0.count)) }
        }
        RegCloseKey(handle)
        var keys: [WinRegFile.Key] = []
        #expect(!InstalledApps.collect(key, into: &keys), "a copy that cannot hold the key was made")
        let places = try #require(InstalledApps.places())
        #expect(InstalledApps.removeKey(key, places: places, now: Date()) == .notPermitted)
        #expect(InstalledApps.keyExists(key, root: HKEY_CURRENT_USER), "the key went without its whole copy")
    }
}
