// Apps through winget (T94 part 2, DECISIONS "T94"): the list on Check for updates and one app's update on its Install.
// winget is Windows' own app installer (App Installer, Microsoft's); its downloads come from each app's maker and are
// hash-checked by winget. Steinra runs it as the owner, never elevated: an installer that needs administrator rights
// raises Windows' own prompt.
import Foundation
import PulseCore
import WinSDK

public enum WingetApps {
    public enum List: Equatable, Sendable {
        case apps([WinAppUpdate])
        /// winget is not on this PC (App Installer removed).
        case missing
        /// winget ran but its answer could not be read: its exit code, or nil when it did not start or ran too long.
        case unread(code: Int32?)
    }

    public enum Install: Equatable, Sendable {
        case finished(WinAppOutcome)
        case couldNotStart
        /// Still running after the hour; the installer may finish later on its own.
        case timedOut
    }

    /// winget's execution alias, by its full path (never one found on PATH).
    public static func exe() -> String? {
        guard let local = environmentValue("LOCALAPPDATA") else { return nil }
        let path = local + #"\Microsoft\WindowsApps\winget.exe"#  // not words: a path
        return withWide(path) { GetFileAttributesW($0) } == INVALID_FILE_ATTRIBUTES ? nil : path
    }

    /// The apps with a newer version (~4 s on the laptop), each with its installed folder when one Uninstall entry
    /// names it. Runs on a worker thread.
    public static func list() -> List {
        guard let winget = exe() else { return .missing }
        // T110: what tells each app's folder is read beside winget (~2-4 s), not after it: the Store apps (one PowerShell
        // run, 1-2 s) and Windows Installer's component records (~1.8 s), so the list waits for neither.
        let clues = Clues(), reading = DispatchGroup()
        DispatchQueue.global().async(group: reading) { clues.readDesktop() }
        DispatchQueue.global().async(group: reading) { clues.readStore() }
        switch InstalledApps.captured(winget, WinApps.listArguments.joined(separator: " "), tool: "winget", seconds: 120) {  // not words: a tool's name
        case .failure: return .unread(code: nil)
        case .success(let run):
            let code = Int32(bitPattern: run.code)
            let parsed = WinApps.parse(run.output)
            if code == WinApps.nothingToUpgrade && parsed == nil { return .apps([]) }
            guard code == 0, let apps = parsed else { return .unread(code: code) }
            reading.wait()
            return .apps(apps.map { app in
                var app = app
                if let places = clues.places, let found = WinApps.folder(for: app, among: clues.desktop + clues.store,
                                                                         msiExes: clues.msiExes, places: places) {
                    app.folder = found.folder
                    app.othersInside = found.othersInside
                }
                return app
            })
        }
    }

    /// What tells each app's folder, read on two threads while winget runs (one alone outlasted winget: 1.0-1.3 s added,
    /// measured). A part that cannot be read stays empty: its apps get no folder and are not asked about, as before
    /// T110, and winget answers in use if one is open.
    final class Clues: @unchecked Sendable {  // each field written by one reader only, read after the group's wait
        var desktop: [WinInstalled] = [], msiExes: [String: [String]] = [:], places: WinPlaces?
        var store: [WinInstalled] = []
        func readDesktop() {
            places = InstalledApps.places()
            desktop = InstalledApps.desktop()
            let parts = MsiBundles.parts()
            msiExes = WinApps.withBundles(MsiComponents.exes(of: WinApps.msiCodes(desktop, parts: parts)) ?? [:],
                                          installed: desktop, parts: parts)
        }
        /// The Store apps (one PowerShell run): Teams' folder is its package's.
        func readStore() {
            guard let windows = InstalledApps.places()?.windows else { return }
            store = (try? InstalledApps.store(windows: windows).get()) ?? []
        }
    }

    /// For a check (`--update-search-log`, T112): every desktop entry Settings lists with the folder the running check
    /// would use for it, nil when none - the coverage of every installed program, not only of today's updates.
    public static func installedFolders() -> [(entry: WinInstalled, folder: String?)] {
        let clues = Clues()
        clues.readDesktop()
        guard let places = clues.places else { return clues.desktop.map { ($0, nil) } }
        return clues.desktop.map { ($0, WinApps.programFolder($0, msiExes: clues.msiExes, places: places)) }
    }

    /// One app's update, as the owner (up to an hour: a large installer such as Visual Studio's takes long).
    public static func install(_ app: WinAppUpdate) -> Install {
        guard WinApps.isPackageID(app.id), app.source.map(WinApps.isPackageID) ?? true, let winget = exe() else { return .couldNotStart }
        let arguments = WinApps.installArguments(app).joined(separator: " ")  // every word checked above: no quoting needed
        switch InstalledApps.captured(winget, arguments, tool: "winget", seconds: 3600, leavesChildren: true) {  // not words: a tool's name
        case .success(let run): return .finished(WinApps.outcome(exitCode: Int32(bitPattern: run.code)))
        case .failure(.timedOut): return .timedOut
        case .failure: return .couldNotStart
        }
    }
}
