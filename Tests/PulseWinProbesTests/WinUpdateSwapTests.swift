import Foundation
import TestSupport
import Testing
import WinSDK
@testable import PulseCore
@testable import PulseWinProbes

/// T204 on Windows: the program's files changed on a throwaway folder, with hands that only note what they were asked. The whole
/// way with a real Setup, processes and a signature is scripts/windows/update-test.ps1.
@Suite struct WinUpdateSwapTests {
    /// T243 (the Mac's T235): a scanner that held the probe file for a moment threw a waiting version away for a day.
    @Test func aFolderThatRefusesForAMomentIsAskedAgain() throws {
        var asked = 0
        #expect(WinUpdateSwap.mayReplace("x", asks: { _ in asked += 1; return asked == 3 }) && asked == 3)
        #expect(!WinUpdateSwap.mayReplace("x", asks: { _ in asked += 1; return false }) && asked == 6)
        // Asked right before an install too, not only when GitHub answers.
        #expect(try MeasuringCopyTests.source("SelfUpdate.swift").contains("guard WinUpdateSwap.mayReplace(app) else { return updateInbox.put(.fixed) }"))
    }

    let folder = TestFolder("win-swap")
    let fm = FileManager.default
    var base: String { folder.url.withUnsafeFileSystemRepresentation { String(cString: $0!) }.replacingOccurrences(of: "/", with: "\\") }
    var app: String { base + "\\app" }
    var swap: WinUpdateSwap { WinUpdateSwap(folder: base + "\\update") }
    var plan: WinUpdate.Plan { WinUpdate.Plan(from: "0.1.3", to: "0.1.4", bytes: 5, app: app) }

    static let program = ["Steinra.exe", "swiftCore.dll", "bin\\steinra.exe", "bin\\swiftCore.dll"]
    static let rest = ["version.txt", "unins000.exe", "unins000.dat", "Strings\\en.json"]

    init() throws { for file in Self.program + Self.rest { try write(app + "\\" + file, "old " + file) } }

    func write(_ path: String, _ text: String) throws {
        try fm.createDirectory(atPath: WinUpdateSwap.parent(path), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }
    func read(_ path: String) -> String? { fm.contents(atPath: path).map { String(decoding: $0, as: UTF8.self) } }
    func isOld() -> Bool { (Self.program + Self.rest).allSatisfy { read(app + "\\" + $0) == "old " + $0 } }

    final class Notes { var all: [String] = [] }
    func hands(_ notes: Notes, check: Bool = true, close: Bool = true, code: Int32? = 0, stays: Bool = true) -> WinUpdateSwap.Hands {
        WinUpdateSwap.Hands(
            check: { notes.all.append("check"); return check }, close: { notes.all.append("close"); return close },
            remember: { notes.all.append($0 ? "remember" : "forget") },
            setup: {
                notes.all.append(Self.program.contains { fm.fileExists(atPath: app + "\\" + $0) } ? "setup over the old files" : "setup")
                for file in Self.program + ["version.txt"] { try? write(app + "\\" + file, "new " + file) }
                return code
            },
            stays: { notes.all.append("stays"); return stays }, endNew: { notes.all.append("end") }, open: { notes.all.append("open") })
    }

    @Test func aSetupThatWorksReplacesTheProgramAndKeepsTheRest() throws {
        try FileManager.default.createDirectory(atPath: swap.folder, withIntermediateDirectories: true)
        #expect(swap.write(plan) && swap.plan() == plan)
        #expect(swap.keep(plan) == .whole)
        let notes = Notes()
        #expect(swap.finish(plan, hands(notes)) == .installed)
        #expect(notes.all == ["check", "close", "remember", "setup", "stays", "forget"])
        #expect(Self.program.allSatisfy { read(app + "\\" + $0) == "new " + $0 } && read(app + "\\unins000.dat") == "old unins000.dat")
    }

    /// Whatever goes wrong, the Steinra before runs again with its own files.
    @Test func whateverFailsTheOldOneIsBackAndOpened() throws {
        for (code, stays, outcome): (Int32?, Bool, WinUpdate.Outcome) in [(0, false, .putBack), (4, true, .putBack), (nil, true, .putBack), (7, true, .busy)] {
            #expect(swap.keep(plan) == .whole)
            let notes = Notes()
            #expect(swap.finish(plan, hands(notes, code: code, stays: stays)) == outcome)
            #expect(isOld(), "\(String(describing: code))")
            #expect(notes.all.suffix(3) == ["end", "open", "forget"] && !notes.all.contains("setup over the old files"))
        }
    }

    /// The power goes while the Setup writes: some files are new, some gone. At the next sign-in the old one is whole again; one that was
    /// finished is not touched.
    @Test func aPowerCutOnTheWayIsUndone() throws {
        #expect(swap.keep(plan) == .whole && swap.moveAside(app) != nil)
        try write(app + "\\Steinra.exe", "half")
        try write(app + "\\version.txt", "new version.txt")
        let notes = Notes()
        #expect(swap.recover(plan, hands(notes)) && isOld() && swap.outcome() == .busy)
        #expect(notes.all == ["end", "open"])
        try write(app + "\\version.txt", "new version.txt")
        swap.write(.installed)
        #expect(swap.recover(plan, hands(notes)) && notes.all.count == 2 && read(app + "\\version.txt") == "new version.txt")
    }

    /// T223: the way was cut short, he found no Steinra and installed one himself: at the next sign-in the older one went over it.
    @Test func aSteinraPutThereAfterACutStays() throws {
        #expect(swap.keep(plan) == .whole && swap.moveAside(app) != nil)
        let his = AppVersion.shortKey + "=0.1.5\r\n", notes = Notes()
        try write(app + "\\Steinra.exe", "his own")
        try write(app + "\\version.txt", his)
        #expect(swap.recover(plan, hands(notes)) && swap.outcome() == .busy)
        #expect(notes.all == ["open"] && read(app + "\\Steinra.exe") == "his own" && read(app + "\\version.txt") == his)
    }

    /// T224: what a sign-in after a power cut needs is on the disk before anything moves, and what was put back before the way back is forgotten.
    @Test func theWayBackIsOnTheDiskBeforeAnythingMoves() throws {
        final class Seen: @unchecked Sendable { var files: [[String]] = []; var there = true }
        let seen = Seen(), names = (Self.program + Self.rest).sorted()
        var one = swap
        one.flush = { files in
            seen.files.append(files)
            seen.there = seen.there && files.allSatisfy(DiskFolders.exists)
        }
        // The plan is written before the copy is made (SelfUpdate): the way back reads it.
        try FileManager.default.createDirectory(atPath: swap.folder, withIntermediateDirectories: true)
        #expect(swap.write(plan))
        #expect(one.keep(plan) == .whole && seen.there)
        #expect(seen.files.count == 1 && Set(seen.files[0]) == Set(names.map { swap.folder + "\\run\\" + $0 } + [swap.folder + "\\plan.json"]))
        let notes = Notes()
        var made = hands(notes, code: 4)
        let forget = made.remember
        made.remember = { on in if !on { notes.all.append("\(seen.files.count)") }; forget(on) }
        #expect(one.finish(plan, made) == .putBack && isOld())
        #expect(notes.all.suffix(3) == ["open", "2", "forget"] && Set(seen.files[1]) == Set(names.map { app + "\\" + $0 }))
        // For real, on files as they are: read-only and missing ones are left alone.
        WinUpdateSwap.flushed([app + "\\Steinra.exe", app + "\\none", app])
        #expect(isOld())
        let code = try MeasuringCopyTests.source("../PulseWinProbes/WinUpdateSwap.swift")
        #expect(try MeasuringCopyTests.window(code, from: "remember: { on in", to: "setup: {").contains("RegFlushKey(HKEY_CURRENT_USER)"))
    }

    /// T224: he ran a Setup of his own while the new one was watched: the old one went over it, and brought its faults back.
    @Test func aSteinraPutThereByHandMeanwhileStays() throws {
        for (byHand, outcome): (String, WinUpdate.Outcome) in [("0.1.5", .busy), ("0.1.4", .putBack), ("0.1.3", .putBack)] {
            #expect(swap.keep(plan) == .whole)
            let notes = Notes()
            var made = hands(notes, stays: false)
            made.stays = { try? write(app + "\\version.txt", AppVersion.shortKey + "=" + byHand + "\r\n"); return false }
            #expect(swap.finish(plan, made) == outcome, "\(byHand)")
            #expect(isOld() == (outcome == .putBack) && notes.all.contains("end") == (outcome == .putBack) && notes.all.suffix(2) == ["open", "forget"], "\(byHand): \(notes.all)")
            for file in Self.program + Self.rest { try write(app + "\\" + file, "old " + file) }
        }
    }

    /// Not the maker's file: Steinra is not even closed. Steinra does not close: nothing is touched.
    @Test func nothingIsTouchedBeforeTheFileIsCheckedAndSteinraHasClosed() throws {
        #expect(swap.keep(plan) == .whole)
        var notes = Notes()
        #expect(swap.finish(plan, hands(notes, check: false)) == .refused && notes.all == ["check"] && isOld())
        notes = Notes()
        #expect(swap.finish(plan, hands(notes, close: false)) == .busy && notes.all == ["check", "close"] && isOld())
    }

    /// One file somebody keeps from being renamed: every file already moved comes back, and the old Steinra opens again.
    @Test func aFileThatCannotBeMovedLeavesAllOfThemInPlace() throws {
        #expect(swap.keep(plan) == .whole)
        let handle = withWide(app + "\\bin\\swiftCore.dll") { CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), 0, nil) }
        #expect(handle != INVALID_HANDLE_VALUE)
        let notes = Notes()
        #expect(swap.finish(plan, hands(notes)) == .busy)
        CloseHandle(handle)
        #expect(notes.all == ["check", "close", "remember", "open", "forget"] && isOld())
    }

    /// A scanner holds the new exe and the outcome's file for a moment, as it does after every write: nothing is left half done.
    @Test func aFileHeldForAMomentIsWaitedFor() throws {
        func hold(_ path: String, _ milliseconds: DWORD) throws {
            let handle = withWide(path) { CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), 0, nil) }
            let held = try #require(handle == INVALID_HANDLE_VALUE ? nil : handle), address = UInt(bitPattern: held)
            Thread { Sleep(milliseconds); CloseHandle(HANDLE(bitPattern: address)) }.start()
        }
        #expect(swap.keep(plan) == .whole)
        try write(app + "\\Steinra.exe", "new")
        try hold(app + "\\Steinra.exe", 500)
        #expect(swap.putBack(app) && isOld())
        swap.write(.busy)
        try hold(swap.folder + "\\outcome.txt", 500)
        swap.write(.putBack)
        #expect(swap.outcome() == .putBack)
    }

    @Test func onlyAConnectionWithoutALimitIsUsedByItself() {
        for free: DWORD in [0, 1] { #expect(!MeteredConnection.isMetered(free)) }
        for costly: DWORD in [2, 4, 0x1_0002, 0x1_0000, 0x4_0004] { #expect(MeteredConnection.isMetered(costly), "\(costly)") }
    }

    @Test func theOutcomeIsKnownOnlyOnceItIsWritten() throws {
        #expect(swap.keep(plan) == .whole && swap.outcome() == nil)
        for outcome in WinUpdate.Outcome.allCases { swap.write(outcome); #expect(swap.outcome() == outcome) }
        #expect(swap.keep(plan) == .whole && swap.outcome() == nil, "the last one is not this one's")
    }

    /// Cleaning takes the update's own folder and nothing a link in it leads to.
    @Test func cleaningFollowsNoLink() throws {
        #expect(swap.write(plan) == false)
        try write(base + "\\precious\\thesis.txt", "mine")
        try write(swap.folder + "\\run\\x\\y.txt", "")
        #expect(swap.write(plan) && swap.plan() == plan)
        let made = CommandLine.run("cmd.exe /c mklink /J \"\(swap.folder)\\old\" \"\(base)\\precious\"")
        #expect(made)
        swap.clean()
        #expect(!fm.fileExists(atPath: swap.folder) && read(base + "\\precious\\thesis.txt") == "mine")
        #expect(CommandLine.run("cmd.exe /c mklink /J \"\(swap.folder)\" \"\(base)\\precious\""), "the folder itself a link")
        swap.clean()
        #expect(!fm.fileExists(atPath: swap.folder) && read(base + "\\precious\\thesis.txt") == "mine")
    }

    /// A folder that cannot be listed is not an empty one (T223): a copy without the gate's folder was called whole, "none there" left the
    /// agents' command under the Setup, and a copy without the languages was called put back.
    @Test func aFolderThatCannotBeListedIsNotAnEmptyOne() throws {
        let user = environmentValue("USERNAME") ?? ""
        func closed(_ path: String, _ act: () throws -> Void) throws {
            #expect(CommandLine.run("cmd.exe /c icacls \"\(path)\" /deny \"\(user):(RD)\""))
            defer { #expect(CommandLine.run("cmd.exe /c icacls \"\(path)\" /remove:d \"\(user)\"")) }
            try act()
        }
        try closed(app + "\\bin") {
            #expect(swap.keep(plan) == .failed && !fm.fileExists(atPath: swap.folder + "\\run"))
            #expect(swap.moveAside(app) == nil && read(app + "\\Steinra.exe") == "old Steinra.exe")
        }
        #expect(swap.keep(plan) == .whole && isOld())
        try write(app + "\\version.txt", "new version.txt")
        try closed(swap.folder + "\\run\\Strings") { #expect(!swap.putBack(app)) }
        #expect(swap.putBack(app) && isOld())
        // Shut in the middle of the way: the program's own files come back from where they were moved to, or nothing there starts.
        #expect(swap.keep(plan) == .whole)
        var hands = hands(Notes(), code: 4)
        let setup = hands.setup
        hands.setup = { _ = CommandLine.run("cmd.exe /c icacls \"\(swap.folder)\\run\\Strings\" /deny \"\(user):(RD)\""); return setup() }
        #expect(swap.finish(plan, hands) == .putBack)
        #expect(CommandLine.run("cmd.exe /c icacls \"\(swap.folder)\\run\\Strings\" /remove:d \"\(user)\""))
        #expect(Self.program.allSatisfy { read(app + "\\" + $0) == "old " + $0 })
    }

    /// Without room for the whole way, the way back included, nothing is begun (T223): the put-back needs as much again as the copy.
    @Test func aDiskWithoutRoomStopsItBeforeAnythingIsTouched() throws {
        let bytes = DiskFolders.measure(app, isFolder: true).bytes, need = WinUpdate.room(for: bytes)
        #expect(bytes > 0 && need > 3 * bytes)
        var full = swap
        for free: UInt64? in [need - 1, 0, nil] {
            full.free = { _ in free }
            #expect(full.keep(plan) == (free == nil ? .failed : .noRoom) && !fm.fileExists(atPath: swap.folder + "\\run"), "\(String(describing: free))")
        }
        full.free = { _ in need }
        #expect(full.hasRoom(for: plan) == true && full.keep(plan) == .whole && isOld())
        #expect(WinUpdateSwap.freeSpace(base + "\\none\\yet") ?? 0 > 0, "asked of the nearest folder that is there")
        // The program on another disk than the copy: that one has to hold it too.
        let program = app
        full.free = { $0 == program ? need - 1 : need }
        #expect(full.hasRoom(for: plan) == false)
    }

    /// The gate's DLLs are links to the ones beside Steinra.exe, in the copy and after a put-back too: as copies the install grew by 57 MB.
    @Test func theGatesLibrariesStayLinks() throws {
        let one = "\\swiftCore.dll", two = "\\bin\\swiftCore.dll"
        func isOneFile(_ root: String) -> Bool { WinUpdateSwap.fileID(root + one).map { $0 == WinUpdateSwap.fileID(root + two) } ?? false }
        #expect(DeleteFileW(Array((app + two + "\0").utf16)) && CreateHardLinkW(Array((app + two + "\0").utf16), Array((app + one + "\0").utf16), nil))
        #expect(isOneFile(app) && swap.keep(plan) == .whole && isOneFile(swap.folder + "\\run"))
        #expect(WinUpdateSwap.fileID(app + one) != WinUpdateSwap.fileID(swap.folder + "\\run" + one), "the copy stands on its own")
        #expect(swap.moveAside(app) != nil)
        for file in Self.program { try write(app + "\\" + file, "new " + file) }
        #expect(swap.putBack(app) && isOneFile(app) && read(app + two) == "old swiftCore.dll")
    }

    /// Past its deadline the Setup goes with the child that writes its files (T223). The size is this run's own mark in ping's
    /// arguments; it ends by itself after 25 s, so a broken rule leaves nothing behind (one with 727,564 to go held the red run open).
    @Test func aSetupPastItsTimeEndsWithWhatItStarted() {
        let mark = "\(Int.random(in: 10_000...60_000))", cmd = "C:\\Windows\\System32\\cmd.exe"
        func pings() -> Int {
            (WorkProbe.read() ?? []).filter { $0.path.lowercased().hasSuffix("\\ping.exe") && WorkProbe.arguments($0.pid)?.contains(mark) == true }.count
        }
        #expect(WinUpdateSwap.runSetup(cmd, ["/c", "ping -n 25 -l \(mark) 127.0.0.1 >nul"], within: 1500) == nil)
        for _ in 0..<40 where pings() > 0 { Sleep(100) }
        #expect(pings() == 0, "the child went on")
        // Red once in a whole run on a full PC, and the line did not say with what (2026-12-26): nil and the error is a program Windows did not start.
        let asked = GetTickCount64(), code = WinUpdateSwap.runSetup(cmd, ["/c", "exit 7"], within: 20_000), error = GetLastError()
        #expect(code == 7, "\(code.map { String($0) } ?? "nil") after \(GetTickCount64() - asked) ms, error \(error)")
        #expect(WinUpdateSwap.runSetup(base + "\\none.exe", [], within: 1000) == nil)
    }

    /// A folder Steinra may not write in is said before 20 MB are fetched for it; the look leaves nothing there.
    @Test func aFolderThatMayNotBeChangedIsKnownBefore() throws {
        try fm.createDirectory(atPath: app, withIntermediateDirectories: true)
        let before = try fm.contentsOfDirectory(atPath: app)
        #expect(WinUpdateSwap.mayReplace(app))
        #expect(try fm.contentsOfDirectory(atPath: app) == before)
        #expect(!WinUpdateSwap.mayReplace("C:\\Windows\\System32\\config") && !WinUpdateSwap.mayReplace(app + "\\none"))
    }
}

private enum CommandLine {
    static func run(_ line: String) -> Bool {
        guard case .success(let run) = InstalledApps.captured("C:\\Windows\\System32\\cmd.exe", String(line.dropFirst("cmd.exe ".count)), tool: "cmd", seconds: 20) else { return false }
        return run.code == 0
    }
}
