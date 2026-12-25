// What the strip, the preview and the main window share. Globals outside main.swift are initialised lazily on first
// use, so the windows' procedures can reach them in any order. Everything runs on the one UI thread (the message loop),
// which is why plain globals are safe here.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

nonisolated(unsafe) var strip: HWND?
nonisolated(unsafe) var mainWindow: HWND?
nonisolated(unsafe) var preview: HWND?
nonisolated(unsafe) var theme: HTHEME?
nonisolated(unsafe) var meter: WinMeter?
/// The Mac's alert rule; the strip turns red on what it holds, as the Mac's menu bar warning does. Each alert it returns
/// is logged (Weekly report's list and the report) and shown as a toast (Toasts.swift), as the Mac notifies.
nonisolated(unsafe) var alertEngine = AlertEngine()
/// When memory last read red; nil for not since the start (`WinWarnings.takesSmall`).
nonisolated(unsafe) var memoryShortAt: Date?
/// Every new reading goes through the alert rule, wherever it was read (strip timer, preview, `--log`), so the red
/// memory streak counts real time between readings.
nonisolated(unsafe) var readings = WinReadings() {
    didSet {
        var input = WinWarnings.input(readings)
        input.biggestGroup = biggestGroup
        (input.filling, input.writer) = (diskFilling?.fall, diskFilling?.writer)
        if input.pressure == .critical { memoryShortAt = Date() }
        for alert in alertEngine.evaluate(input, now: Date()) {
            raise(alert)
            if alert.kind == .pressure { tellOfCompression() }
        }
    }
}
nonisolated(unsafe) var history = WinHistory()
nonisolated(unsafe) var labelItems = LabelItems(stored: Settings.read(LabelItems.storageKey))

let arguments = CommandLine.arguments
/// `--force-warning` shows the red look on a healthy machine (a check, never a setting); `--fit-check` sets each reason in turn (FitStates.swift).
nonisolated(unsafe) var forcedWarnings: Set<AlertKind> = arguments.contains("--force-warning") ? [.disk] : []

func argument(_ name: String) -> String? {
    arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
}

/// A measuring copy (`--measuring-copy`; `--fit-check` and `--paint-bench` are one too) runs beside the owner's Steinra
/// for a script's texts, pictures or cost: it reads and draws as his does and acts on nothing - no one-Steinra claim,
/// no job woken, paused, slowed or let in by the gate, nothing written to the laptop, the history, the alert log, the
/// report or the job files, no toast, no screen band, and its strip has a class of its own, so nothing that finds
/// Steinra by its strip (quit.ps1, a second launch, the installer) takes the copy for his. Scripts once quit his for
/// minutes, and an agent's job that came then found Steinra "could not be opened" (2026-12-20, a Cairn job, exit 75).
let measuringCopy = ["--measuring-copy", "--fit-check", "--paint-bench"].contains { arguments.contains($0) }  // not words: flags

/// The reasons the label is red now, most urgent first: the Mac's T24 rule fed Windows' readings. Windows reports no
/// thermal state an app can read, so heat is never a reason here (the Mac's `isHot` is Apple-only).
var warnings: [WarningReason] {
    WarningReason.current(holding: alertEngine.holding.union(forcedWarnings), hot: false)
}

/// The Mac's label, in the app's language, from Windows' readings.
var menuLabel: MenuLabel {
    MenuLabel(usedBytes: readings.used, totalBytes: readings.total, level: .unknown, cpuPercent: readings.cpu,
              hottest: readings.celsius, gpuPercent: readings.gpu, diskFree: readings.diskFree, warnings: warnings,
              items: labelItems)
}

/// Pixels per point at the window's screen (the main window's scale; the preview has its own, `previewScale`).
func windowScale(_ window: HWND?) -> Double { window.map { Double(GetDpiForWindow($0)) / 96 } ?? 1 }

/// A length in pixels at the window's scale, from points at 100 %.
func scaled(_ value: Int32, for window: HWND?) -> Int32 {
    guard let window else { return value }
    return MulDiv(value, Int32(GetDpiForWindow(window)), 96)
}

/// Who is closing Steinra, written into the gate's last state as the strip goes (T90): a waiting job ends after the
/// owner's Quit, holds after a script's, and opens Steinra again when nothing was written (a crash, End task).
nonisolated(unsafe) var closingBy: GateState.ClosedBy?

/// The question is open: a second Quit (the strip's menu while the preview's question waits) opens no second one.
nonisolated(unsafe) var quitQuestionOpen = false

/// The owner's Quit (the preview's power button, the strip's menu). While an agent's job waits it asks first (owner,
/// 2026-11-29, T90), since quitting ends those waits without starting them; Cancel keeps Steinra running. Which waits
/// count is the Mac's rule too (`GateState.endedByOwnerQuit`): not a timed job before its time, nor a cancelled one.
func ownerQuits() {
    guard !quitQuestionOpen else { return }
    // A measuring copy's quit ends the copy: the waits it reads of are his Steinra's and go on (T223).
    let waiting = measuringCopy ? 0 : gateState?.endedByOwnerQuit(cancelled: gateCancels.ids) ?? 0
    if waiting > 0 {
        let shown = mainWindow.flatMap { IsWindowVisible($0) ? $0 : nil }
        quitQuestionOpen = true
        defer { quitQuestionOpen = false }
        guard confirm(title: tf(.jobsQuitTitle, ["app": ThisApp.name]),
                      body: tf(.quitJobsWaiting, ["app": ThisApp.name, "count": "\(waiting)"]),
                      action: t(.commonQuit), parent: shown) else { return }
    }
    quitEverything(.owner)
}

func quitEverything(_ by: GateState.ClosedBy) {
    closingBy = by
    for window in [preview, mainWindow, strip] { if let window { DestroyWindow(window) } }
}

func showMain() {
    if let preview { ShowWindow(preview, SW_HIDE) }
    guard let main = mainWindow else { return }
    // A minimised window is restored: a click on the taskbar pin or on Open means "show it", and SW_SHOW leaves it down.
    ShowWindow(main, IsIconic(main) ? SW_RESTORE : SW_SHOW)
    SetForegroundWindow(main)
}

/// Steinra's own settings on Windows: one small file per value under `%LOCALAPPDATA%\Steinra` (the Mac keeps the same
/// keys in UserDefaults). Wide calls throughout: a user folder with non-ASCII letters breaks the narrow ones.
enum Settings {
    static var folder: String? { environmentValue("LOCALAPPDATA").map { $0 + "\\" + ThisApp.name } }

    /// The first line of the value's file; nil when it was never written.
    static func read(_ key: String) -> String? {
        guard let folder else { return nil }
        var file: UnsafeMutablePointer<FILE>?
        let opened = withWide(folder + "\\" + key + ".txt") { path in withWide("r") { _wfopen_s(&file, path, $0) } }
        guard opened == 0, let file else { return nil }
        defer { fclose(file) }
        var buffer = [CChar](repeating: 0, count: 512)
        guard fgets(&buffer, Int32(buffer.count), file) != nil else { return nil }
        let line = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return line.trimmingSuffix { $0 == "\n" || $0 == "\r" }
    }

    static func write(_ key: String, _ value: String) {
        // A copy beside his Steinra reads his settings and writes none: a press on a copy's chip or pill changed his
        // (T202, G6-6).
        guard !measuringCopy, let folder else { return }
        _ = withWide(folder) { CreateDirectoryW($0, nil) }  // fails harmlessly when the folder is already there
        var file: UnsafeMutablePointer<FILE>?
        let opened = withWide(folder + "\\" + key + ".txt") { path in withWide("w") { _wfopen_s(&file, path, $0) } }
        guard opened == 0, let file else { return }
        fputs(value + "\n", file)
        fclose(file)
    }
}

extension String {
    func trimmingSuffix(while drop: (Character) -> Bool) -> String {
        var text = self
        while let last = text.last, drop(last) { text.removeLast() }
        return text
    }
}
