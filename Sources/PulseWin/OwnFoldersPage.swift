// Clean up disk's Your folders on Windows (T178, the Mac's T137): the owner's list of folders, kept in the app's
// settings folder in the order added, Windows' folder picker behind Add folder…, and taking a folder off the list.
// What may be added and what may go is `WinOwnFolders`'; the rows are read and moved by `DiskFolders`.
import Foundation
import PulseCore
import PulseStore
import PulseText
import PulseWinProbes
import WinSDK

/// The list, `%LOCALAPPDATA%\Steinra\disk-own-folders.json`; nil when Windows gives no `LOCALAPPDATA`.
var ownFolderFile: StoredJSON<[String]>? {
    Settings.folder.map { StoredJSON(url: URL(fileURLWithPath: $0 + "\\disk-own-folders.json"), fresh: []) }  // not words: a file name
}

/// A measuring copy's own list, `--own-folder`'s: it stood in his, where a tick could empty it (T223, B7).
nonisolated(unsafe) private var copysFolders: [String]?

/// The folders as the list holds them now; an unreadable list offers none (nothing of it can be checked).
func ownFolders() -> [String] { copysFolders ?? ownFolderFile?.current() ?? [] }

/// Adds each folder the rules allow, in the order given; says which were not added and why. Returns the lines to show.
/// - rules: `DiskFolders.ownFolderPlaces`, read already.
func addOwnFolders(_ paths: [String], rules read: WinOwnFolders.Places? = nil) -> [String] {
    guard let file = ownFolderFile, let places = DiskFolders.Places.current() else { return [] }
    // A list that cannot be read now is not replaced by one holding only the new folders (T202, G8-4).
    guard var list = file.forUpdate() else { return [Refusal.notPermitted.text] }
    var refused: [String] = []
    let rules = read ?? DiskFolders.ownFolderPlaces(places)
    for path in paths {
        // The picker gives a whole drive as "D:\"; every other folder without a trailing backslash.
        let folder = path.count > 3 && path.hasSuffix("\\") ? String(path.dropLast()) : path
        if let why = DiskFolders.ownFolderRefusal(folder, saved: list, places, rules: rules) {
            refused.append(WinDiskWords.notAdded(DiskFolders.shown(folder, places), why))
        } else {
            list.append(folder)
        }
    }
    if measuringCopy { copysFolders = list; return refused }
    do { try file.save(list) } catch { return [Refusal(error).text] }
    return refused
}

/// Add folder…: Windows' folder picker, then each picked folder through the rules, then Your folders read again.
func pickOwnFolders() {
    guard diskScanning == nil, !diskCleaning, let mainWindow else { return }
    let picked = pickFolders(mainWindow)
    guard !picked.isEmpty, let places = DiskFolders.Places.current() else { return }
    // Read once and by a worker: the window stood still for it, once for each picked folder (T223).
    let window = UInt(bitPattern: mainWindow)
    diskScanning = .ownFolders
    InvalidateRect(mainWindow, nil, false)
    Thread {
        let rules = DiskFolders.ownFolderPlaces(places)
        diskInbox.post({ $0.picked = (picked, rules) }, to: window)
    }.start()
}

/// The picked folders once the rules are read (`takeDiskNews`).
func addPicked(_ picked: [String], _ rules: WinOwnFolders.Places) {
    let refused = addOwnFolders(picked, rules: rules)
    diskMessage = refused.isEmpty ? nil : refused.joined(separator: "\n")
    // A large file inside one of them belongs to that folder's row now: it was counted twice until the next scan (T213).
    if let i = diskGroups.firstIndex(where: { $0.category == .largeFiles }) {
        let mine = ownFolders(), listed = diskGroups[i].items, kept = WinDiskRules.outside(mine + mine.compactMap(DiskFolders.finalPath), listed)
        diskGroups[i].items = kept
        diskTicked.subtract(Set(listed.map(\.tickKey)).subtracting(kept.map(\.tickKey)))
    }
    scanDisk([.ownFolders])
}

/// The minus on a row: the folder comes off the list; nothing on the disk changes.
func removeOwnFolder(_ index: Int) {
    guard diskScanning == nil, !diskCleaning, index < drawnOwnFolders.count, let file = ownFolderFile,
          let list = file.forUpdate() else { return }
    let folder = drawnOwnFolders[index]
    do {
        try file.save(list.filter { $0.lowercased() != folder.lowercased() })
        diskMessage = nil
    } catch {
        diskMessage = Refusal(error).text
    }
    if let places = DiskFolders.Places.current() {
        diskTicked.remove(WinDiskCategory.ownFolders.rawValue + ":" + DiskFolders.shown(folder, places))
    }
    scanDisk([.ownFolders])
}

/// The folders whose minus was drawn, by its place on the page.
nonisolated(unsafe) var drawnOwnFolders: [String] = []

/// Windows' own folder picker (IFileOpenDialog in folder mode, several at once), its button saying Add. The picked
/// folders as file-system paths; none when it was cancelled or could not open.
func pickFolders(_ owner: HWND) -> [String] {
    let started = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
    defer { if started >= 0 { CoUninitialize() } }
    var clsid = CLSID(), iid = IID()
    // CLSID_FileOpenDialog and IID_IFileOpenDialog, from ShObjIdl_core.h.
    guard withWide("{DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7}", { CLSIDFromString($0, &clsid) }) >= 0,  // not words: a class id
          withWide("{d57c7288-d4ad-4768-be02-9d969532d960}", { IIDFromString($0, &iid) }) >= 0 else { return [] }  // not words: an interface id
    var out: UnsafeMutableRawPointer?
    guard CoCreateInstance(&clsid, nil, DWORD(CLSCTX_INPROC_SERVER.rawValue), &iid, &out) >= 0, let out else { return [] }
    let dialog = out.assumingMemoryBound(to: IFileOpenDialog.self)
    defer { _ = dialog.pointee.lpVtbl.pointee.Release(dialog) }
    let calls = dialog.pointee.lpVtbl.pointee
    var options: FILEOPENDIALOGOPTIONS = 0
    _ = calls.GetOptions(dialog, &options)
    // FOS_PICKFOLDERS 0x20, FOS_FORCEFILESYSTEM 0x40, FOS_ALLOWMULTISELECT 0x200.
    _ = calls.SetOptions(dialog, options | 0x20 | 0x40 | 0x200)
    _ = withWide(t(.diskAdd)) { calls.SetOkButtonLabel(dialog, $0) }
    guard calls.Show(dialog, owner) >= 0 else { return [] }
    var results: UnsafeMutablePointer<IShellItemArray>?
    guard calls.GetResults(dialog, &results) >= 0, let results else { return [] }
    defer { _ = results.pointee.lpVtbl.pointee.Release(results) }
    var count: DWORD = 0
    _ = results.pointee.lpVtbl.pointee.GetCount(results, &count)
    var paths: [String] = []
    for i in 0..<count {
        var item: UnsafeMutablePointer<IShellItem>?
        guard results.pointee.lpVtbl.pointee.GetItemAt(results, i, &item) >= 0, let item else { continue }
        defer { _ = item.pointee.lpVtbl.pointee.Release(item) }
        var name: PWSTR?
        guard item.pointee.lpVtbl.pointee.GetDisplayName(item, SIGDN_FILESYSPATH, &name) >= 0, let name else { continue }
        paths.append(String(decodingCString: name, as: UTF16.self))
        CoTaskMemFree(name)
    }
    return paths
}
