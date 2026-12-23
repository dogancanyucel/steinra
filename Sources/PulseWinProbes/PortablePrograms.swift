// Portable programs for Uninstall apps on Windows (T85, DECISIONS "T85"): folders of programs that were never installed,
// found through what starts them and through the folders right below the home folder, Downloads, Desktop, Documents and
// each fixed drive's root. `WinPortableRules` decides; this file reads processes, startup entries, tasks, folders and
// each program's version resource.
import Foundation
import PulseCore
import WinSDK

public enum PortablePrograms {
    /// Every portable program found now, by name, on a worker thread with COM set up (the task read uses it).
    /// `installed`: every Uninstall entry of Windows'; with this user's Store packages they decide what is owned.
    public static func find(places: WinPlaces, installed: InstalledApps.Registered) -> [WinInstalled] {
        let bases = WinPortableRules.bases(home: places.home, known: knownFolders(), drives: LargeFiles.fixedDrives())
        let owners = GoneLeftovers.owners(installed)
        // With a part of the list unread an installed program stood here as one never installed, whose Uninstall… does not run its uninstaller (T223).
        guard owners.isWhole else { return [] }
        // No process list from Windows (T108): a running program only adds a folder to look in, so unknown finds fewer
        // and offers nothing wrong.
        var started: [String] = (RunningPrograms.read() ?? []).flatMap(\.places)
        started += StartupItems.read().items.compactMap(\.program)
        started += BackgroundItems.read(windowsFolder: places.windows).items.filter { $0.kind == .task && !$0.isMicrosoft }.compactMap(\.program)
        started = started.filter { StartupItems.exists($0) }

        var folders: [String] = []
        func add(_ folder: String) {
            guard !folders.contains(where: { $0.lowercased() == folder.lowercased() }), !WinPortableRules.isOwned(folder, owners: owners),
                  let real = DiskFolders.finalPath(folder), real.lowercased() == folder.lowercased() else { return }   // never through a junction
            folders.append(folder)
        }
        for program in started { if let folder = WinPortableRules.programFolder(of: program, bases: bases, places: places) { add(folder) } }
        for base in bases {
            for name in GoneLeftovers.folders(in: base.hasSuffix("\\") ? String(base.dropLast()) : base) {
                let folder = (base.hasSuffix("\\") ? base : base + "\\") + name
                guard WinPortableRules.mayBeProgramFolder(folder, below: base, bases: bases, places: places),
                      !programs(at: folder).isEmpty else { continue }
                add(folder)
            }
        }
        return folders.map { folder in
            let top = programs(at: folder)
            let ownStarted = started.filter { WinUninstallRules.isInside($0, folder) }
            let main = WinPortableRules.mainProgram(folder: folder, programs: top, started: ownStarted)
            let name = WinPortableRules.displayName(description: main.flatMap(StartupItems.fileDescription),
                                                    product: main.flatMap { StartupItems.versionText($0, "ProductName") },  // not words: a version resource field
                                                    folder: folder)
            let walk = InstalledApps.measure(folder)
            return WinPortableRules.entry(folder: folder, name: name,
                                          publisher: main.flatMap { StartupItems.versionText($0, "CompanyName") },  // not words: a version resource field
                                          version: main.flatMap { StartupItems.versionText($0, "FileVersion") },  // not words: a version resource field
                                          bytes: walk.unread ? nil : walk.bytes)
        }
    }

    /// The `.exe` files right inside a folder, never through a junction.
    static func programs(at folder: String) -> [String] {
        var out: [String] = []
        var data = WIN32_FIND_DATAW()
        let handle = withWide(folder + "\\*.exe") { FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, 0) }
        guard handle != INVALID_HANDLE_VALUE else { return [] }
        repeat {
            let name = DiskFolders.fileName(data)
            if data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) == 0, !DiskFolders.isLink(data),
               name.lowercased().hasSuffix(".exe") { out.append(folder + "\\" + name) }
        } while FindNextFileW(handle, &data)  // cut short: fewer are listed
        FindClose(handle)
        return out
    }

    /// Downloads, Desktop and Documents as Windows names them (a OneDrive-redirected Desktop included).
    static func knownFolders() -> [String] {
        [FOLDERID_Downloads, FOLDERID_Desktop, FOLDERID_Documents].compactMap { id -> String? in
            var id = id
            return HealthReadings.knownFolder(&id).map { $0.hasSuffix("\\") ? String($0.dropLast()) : $0 }
        }
    }
}
