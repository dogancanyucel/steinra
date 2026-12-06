// Starts a program outside this process's job object through Task Scheduler (WinOutsideJob's why). Used by the gate's
// client when CreateProcess may not break away from the agent's job.
import Foundation
import PulseCore
import WinSDK

public enum OutsideJob {
    /// Registers a one-run task for `program`, runs it, deletes it. The task's
    /// definition goes through a temporary file (schtasks /Create /XML), removed after; a task left by a failed
    /// delete is named by this process's id, never run again (it has no trigger). nil when started, else the step that
    /// failed with schtasks' code and words, for the caller's log and a test's message.
    public static func start(program: String, arguments: String) -> String? {
        let name = WinOutsideJob.taskName(pid: GetCurrentProcessId())
        let env = ProcessInfo.processInfo.environment
        guard let user = env["USERNAME"], !user.isEmpty, let temp = env["TEMP"] ?? env["TMP"] else { return "no USERNAME or TEMP" }  // not words: a test's message
        let domain = env["USERDOMAIN"] ?? ""
        let xml = WinOutsideJob.taskXML(program: program, arguments: arguments,
                                        user: domain.isEmpty ? user : domain + "\\" + user)
        let file = temp + "\\" + name.replacingOccurrences(of: " ", with: "-") + ".xml"
        // Written in place, not atomically: FileManager.createFile writes a temporary file and renames it, and Windows
        // refuses the rename while a scanner holds the new file - 2 of 3 full suite runs failed so (2026-12-05, T106;
        // LESSONS, the gate state's same fault). schtasks reads the file only after it is closed.
        do { try Data(WinTaskFile.bytes(xml)).write(to: URL(fileURLWithPath: file)) } catch {
            return "task file not written: \(error)"  // not words: a test's message
        }
        defer { try? FileManager.default.removeItem(atPath: file) }
        let quoted = "\"" + name + "\""
        if let why = step("create", StartupItems.schtasks("/Create /TN " + quoted + " /XML \"" + file + "\" /F")) { return why }  // not words: schtasks switches
        defer { _ = StartupItems.schtasks("/Delete /TN " + quoted + " /F") }  // not words: schtasks switches
        return step("run", StartupItems.schtasks("/Run /TN " + quoted))  // not words: schtasks switches
    }

    private static func step(_ name: String, _ result: Result<(code: UInt32, output: String), Refusal>) -> String? {
        switch result {
        case .failure(let why): return name + ": " + String(describing: why)
        case .success(let run):
            return run.code == 0 ? nil : name + ": exit \(run.code) " + run.output.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
