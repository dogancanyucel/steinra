import Foundation
import WinSDK
@testable import PulseWinProbes

/// A throwaway Task Scheduler task for a test: made with the owner's own rights through schtasks, its one start a year
/// away so it never runs, deleted by the test after (Background items T51, Uninstall apps T83).
enum TaskFixture {
    static func yearAway() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // schtasks reads /SD in the machine's short date order; MM/dd/yyyy holds for the laptop's en-US format.
        formatter.dateFormat = shortDateOrder()
        return formatter.string(from: Date().addingTimeInterval(360 * 86_400))
    }

    /// The machine's short date pattern as schtasks reads it (the user's locale, LOCALE_SSHORTDATE).
    static func shortDateOrder() -> String {
        var buffer = [WCHAR](repeating: 0, count: 80)
        let n = GetLocaleInfoEx(nil, LCTYPE(LOCALE_SSHORTDATE), &buffer, Int32(buffer.count))
        let pattern = n > 0 ? String(decoding: buffer.prefix(Int(n) - 1), as: UTF16.self) : "MM/dd/yyyy"
        // schtasks wants a four-digit year and two-digit day and month.
        return pattern.replacingOccurrences(of: "yyyy", with: "Y").replacingOccurrences(of: "yy", with: "Y")
            .replacingOccurrences(of: "Y", with: "yyyy").replacingOccurrences(of: "M+", with: "MM", options: .regularExpression)
            .replacingOccurrences(of: "d+", with: "dd", options: .regularExpression)
    }

    /// -1 when schtasks did not start or gave no answer in 30 s: a stuck Task Scheduler held the whole suite (T202, G8-10).
    static func schtasks(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: RunningPrograms.windowsFolder() + "\\System32\\schtasks.exe")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        let deadline = Date().addingTimeInterval(30)
        while process.isRunning, Date() < deadline { Sleep(10) }
        guard !process.isRunning else { process.terminate(); return -1 }
        return process.terminationStatus
    }
}
