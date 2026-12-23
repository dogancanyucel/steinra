import Foundation
import PulseCore
import Testing
import WinSDK
@testable import PulseWinProbes

/// A start outside this process's job (laptop 2026-12-05: Steinra opened by a waiting `steinra run` inside an agent's
/// job ended with that job). Run against this machine: a hidden PowerShell that writes its own id and sleeps is started
/// through Task Scheduler; its parent is not this test nor anything this test started, the one-run task is gone after,
/// and so is its definition file. The sleeper is ended at the end.
@Suite(.serialized) struct OutsideJobTests {
    @Test func aProgramStartedOutsideTheJobHasTaskSchedulersParentAndLeavesNoTask() throws {
        let pidFile = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: pidFile) }
        let native = pidFile.withUnsafeFileSystemRepresentation { String(cString: $0!) }.replacingOccurrences(of: "/", with: "\\")
        let powershell = RunningPrograms.windowsFolder() + #"\System32\WindowsPowerShell\v1.0\powershell.exe"#
        let started = OutsideJob.start(program: powershell, arguments:
            "-NoProfile -WindowStyle Hidden -Command \"$PID | Set-Content -Encoding ascii '\(native)'; Start-Sleep 20\"")
        #expect(started == nil, "\(started ?? "")")
        var pid: DWORD = 0
        // Up to 45 s, ended as soon as it ran: with the machine at 88 % one start took longer than the 10 s allowed here, while six
        // tried at 80 % ran in 1.5 to 2.2 s, task deleted at once or not (2026-12-22). Never run at all is still a failure.
        for _ in 0..<180 where pid == 0 {
            Sleep(250)
            pid = (try? String(contentsOf: pidFile, encoding: .ascii)).flatMap { DWORD($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
        }
        defer {
            if pid != 0, let h = OpenProcess(DWORD(PROCESS_TERMINATE), false, pid) { TerminateProcess(h, 0); CloseHandle(h) }
        }
        #expect(pid != 0, "the task's program never ran")
        // Its ancestors, walked up the process list: never this test.
        let tree = try #require(InstalledApps.snapshot())
        let parents = Dictionary(tree.map { ($0.pid, $0.parent) }, uniquingKeysWith: { a, _ in a })
        var line: [DWORD] = []
        var at = pid
        while let up = parents[at], up != 0, !line.contains(up), line.count < 32 { line.append(up); at = up }
        #expect(!line.isEmpty && !line.contains(GetCurrentProcessId()), "started from this test: \(line)")
        let name = WinOutsideJob.taskName(pid: GetCurrentProcessId())
        guard case .success(let query) = StartupItems.schtasks("/Query /TN \"" + name + "\"") else { Issue.record("schtasks did not run"); return }  // not words: schtasks switches
        #expect(query.code != 0, "the one-run task is deleted after its run")
        let temp = ProcessInfo.processInfo.environment["TEMP"] ?? ""
        #expect(!FileManager.default.fileExists(atPath: temp + "\\" + name.replacingOccurrences(of: " ", with: "-") + ".xml"))
    }
}
