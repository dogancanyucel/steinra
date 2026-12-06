import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// T95: what holds a leftover folder, read from Windows itself.
@Suite struct HeldFilesTests {
    /// A REG_MULTI_SZ as RegGetValueW returns it: each string ends in a terminator, an empty target is one more, and
    /// the list closes with another.
    @Test func aMultiStringKeepsItsEmptyTargets() {
        let units = Array("\\??\\C:\\a".utf16) + [0, 0] + Array("\\??\\C:\\b".utf16) + [0] + Array("!\\??\\C:\\c".utf16) + [0, 0]
        let strings = HeldFiles.multiString(units)
        #expect(Array(strings.prefix(4)) == ["\\??\\C:\\a", "", "\\??\\C:\\b", "!\\??\\C:\\c"])
        #expect(WinRestartDeletes.deletes(strings) == ["C:\\a"])
    }

    /// A program running from a folder is found as holding it: a copy of Windows' ping.exe runs from a fresh folder
    /// (ended by the test); the walk names it, and a sibling folder is not held. Waited for, not slept on: Defender scans
    /// the fresh copy before it starts, which took past a fixed 300 ms under a full Defender scan (failed once in 1156,
    /// 2026-12-06).
    @Test func aProgramRunningFromAFolderHoldsIt() throws {
        let folder = NSTemporaryDirectory().replacingOccurrences(of: "/", with: "\\") + "steinra-held-" + UUID().uuidString
        let sibling = folder + "x"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let copy = folder + "\\ping.exe"
        try FileManager.default.copyItem(atPath: "C:\\Windows\\System32\\PING.EXE", toPath: copy)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: copy)
        process.arguments = ["-n", "60", "127.0.0.1"]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        defer { process.terminate(); process.waitUntilExit() }
        let named = { (files: [(program: String, path: String)]) in
            files.contains { $0.program.lowercased() == "ping.exe" && WinUninstallRules.isInside($0.path, folder) }
        }
        var open: [(program: String, path: String)] = []
        let deadline = Date().addingTimeInterval(20)
        repeat {
            Sleep(250)
            open = try #require(HeldFiles.openFiles(under: [folder, sibling]))
        } while !named(open) && Date() < deadline
        #expect(named(open))
        #expect(!open.contains { WinUninstallRules.isInside($0.path, sibling) })
        let hold = WinUninstallRules.hold(folder, restartDeletes: [], openFiles: open)
        #expect(hold?.openIn.map { $0.lowercased() } == ["ping.exe"])
    }

    @Test func noFolderMeansNoWalk() {
        #expect(HeldFiles.openFiles(under: [])?.isEmpty == true)
        #expect(HeldFiles.holds([WinPiece(kind: .registry, path: "Software\\x", match: .name)]).isEmpty)
    }

    /// T108: a snapshot Windows refuses three times is unknown (nil), never an empty list; the pause sits between tries.
    @Test func aRefusedProcessListIsUnknown() {
        var tries = 0
        #expect(ProcessList.read(take: { tries += 1; return INVALID_HANDLE_VALUE }) == nil)
        #expect(tries == ProcessList.retries + 1)
        tries = 0
        #expect(ProcessList.read(take: { tries += 1; return nil }) == nil)
        #expect(tries == ProcessList.retries + 1)
    }

    /// One refusal then an answer: the retry reads the real list, which holds this process.
    @Test func aRefusalThenAnAnswerReadsTheList() throws {
        var tries = 0
        let list = try #require(ProcessList.read(take: {
            tries += 1
            return tries == 1 ? INVALID_HANDLE_VALUE : CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPPROCESS), 0)
        }))
        #expect(tries == 2)
        #expect(list.contains { $0.pid == GetCurrentProcessId() })
    }
}
