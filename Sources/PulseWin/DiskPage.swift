// Clean up disk, the Mac's disk page on Windows (T51), drawn in the Mac's look: nothing is read until Scan is pressed,
// then the Mac's two columns (T180, the Mac's T139): the categories on the left, the chosen one's rows to tick on
// the right, the selection pinned below. Clean up selected… asks once for
// what goes to the Recycle Bin and a second time before the Recycle Bin itself is emptied (owner, 2026-11-12: nothing
// without a confirmation, to the bin where Windows allows it). What may go is `WinDiskRules`'; the folders are read
// and moved by `DiskFolders`, on a worker thread, as a full scan took 56.5 s cold on the laptop.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// The page's state; touched only on the window's thread. The worker hands its results over through `diskInbox`.
nonisolated(unsafe) var diskGroups: [WinDiskGroup] = []
nonisolated(unsafe) var diskScanned = false
/// The category being read now, or nil when no scan runs.
nonisolated(unsafe) var diskScanning: WinDiskCategory?
nonisolated(unsafe) var diskCleaning = false
/// The ticked rows by `diskKey`, and each row as it was last read (`WinDiskRules.ticks`).
nonisolated(unsafe) var diskTicked: Set<String> = []
nonisolated(unsafe) var diskSeen: [String: WinDiskItem] = [:]
/// When each section was read: the page keeps a list for days, and its sizes with it (T251).
nonisolated(unsafe) var diskReadAt: [WinDiskCategory: Date] = [:]
nonisolated(unsafe) var diskMessage: String?
/// Which large-files scan the page holds (T97): Scan and Scan again run the quick one, Deep scan replaces it.
nonisolated(unsafe) var diskLargeDepth = OldFiles.Depth.quick
/// The large files' In use part is folded until Show is pressed; a new scan folds it again.
nonisolated(unsafe) var diskInUseShown = false
/// The large files' rows that offer Uninstall…, by their place in the drawn list, with the program's name.
nonisolated(unsafe) var drawnDiskApps: [String] = []
/// The rows as last drawn: a tick pressed on the screen acts on the row it was drawn as.
nonisolated(unsafe) var drawnDiskItems: [WinDiskItem] = []

/// The message the worker posts to the main window when it has news.
let diskWorkMessage = UINT(WM_APP) + 10

func diskKey(_ item: WinDiskItem) -> String { item.tickKey }

/// What the worker found, waiting for the window's thread.
final class DiskInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var groups: [WinDiskGroup] = []
    private var reading: WinDiskCategory?
    private var finished = false
    private var full = false
    private var cleaned: (failures: [DiskFailure], bin: Refusal?, binAsked: Bool)?
    /// Add folder…: what he picked, with the rules read for it.
    var picked: (folders: [String], rules: WinOwnFolders.Places)?

    func post(_ change: (DiskInbox) -> Void, to window: UInt) {
        lock.lock(); change(self); lock.unlock()
        PostMessageW(HWND(bitPattern: window), diskWorkMessage, 0, 0)
    }
    func found(_ g: WinDiskGroup) { groups.append(g) }
    func reads(_ c: WinDiskCategory?) { reading = c }
    /// `full`: every category was read, so the scan is kept for the weekly report.
    func finish(full: Bool) { finished = true; self.full = full }
    func clean(_ failures: [DiskFailure], bin: Refusal?, binAsked: Bool) { cleaned = (failures, bin, binAsked) }

    /// Everything since the last take.
    func take() -> (groups: [WinDiskGroup], reading: WinDiskCategory?, finished: Bool, full: Bool,
                    cleaned: (failures: [DiskFailure], bin: Refusal?, binAsked: Bool)?, picked: (folders: [String], rules: WinOwnFolders.Places)?) {
        lock.lock(); defer { lock.unlock() }
        let out = (groups, reading, finished, full, cleaned, picked)
        groups = []; finished = false; full = false; cleaned = nil; picked = nil
        return out
    }
}
let diskInbox = DiskInbox()

/// Scan / Scan again: every category, large files by the quick scan (`keepDepth`: after a clean-up, by the scan the
/// page held, so a deep list is not swapped for a quick one under the owner's eyes).
func startDiskScan(keepDepth: Bool = false) {
    if !keepDepth { diskLargeDepth = .quick }
    scanDisk(WinDiskCategory.allCases)
}

/// `--scan --deep`: the full scan, then the deep one as soon as it ends.
nonisolated(unsafe) var diskDeepAfterScan = false
func startDiskScanThenDeep() {
    diskDeepAfterScan = true
    startDiskScan()
}

/// `--large-scan-log <file> [--deep]`: the scan as lines (section, size, path, reason) and its time, for a check.
func largeScanLog(_ file: String, depth: OldFiles.Depth) -> Int32 {
    guard let places = InstalledApps.places() else { return 2 }
    let started = Date()
    let scan = LargeFiles.scan(depth, places: places, offered: DiskFolders.Places.current().map(DiskFolders.keptOffLargeFiles) ?? [],
                               noEmulators: DiskFolders.Places.current().map(DiskFolders.mayMissAnEmulator) ?? true)
    let now = Date()
    var lines = scan.files.map { f in
        "\(WinLargeFiles.section(f, depth: depth, now: now)) | \(f.bytes) | \(f.path) | \(WinDiskWords.largeReason(f))"  // not words: a check's line
    }
    lines.append(String(format: "files %d unread %@ seconds %.2f", scan.files.count, scan.unread ? "yes" : "no",  // not words: a check's line
                        Date().timeIntervalSince(started)))
    do { try (lines.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8) } catch { return 1 }
    return 0
}

/// `--drive-log <file>`: the whole-drive walk (T181) as lines for a check; its last line is the sum check, rows and free
/// space against the drive's size.
func driveLog(_ file: String) -> Int32 {
    guard let places = WholeDriveWalk.places(), let volume = WholeDriveWalk.volume(places.drive) else { return 2 }
    let m = WholeDriveWalk.measure(drive: places.drive, profile: places.profile)
    let sections = WinDriveRules.sections(capacity: volume.capacity, free: volume.free, measure: m, drive: places.drive,
                                          profile: places.profile)
    var lines = sections.flatMap { s in s.lines.map { "\(s.group.rawValue) | \($0.row) | \($0.bytes) | \($0.partly ? "floor" : "whole")" } }  // not words: a check's line
    let rows = sections.reduce(UInt64(0)) { $0 + $1.bytes }
    lines.append("files \(m.files) seconds \(String(format: "%.1f", m.seconds)) rows \(rows) free \(volume.free) size \(volume.capacity) "  // not words: a check's line
                 + (rows + volume.free == volume.capacity ? "sum ok" : "sum off"))  // not words: a check's line
    do { try (lines.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8) } catch { return 1 }
    return 0
}

/// Deep scan: the large files alone, by the deep scan, in place of the quick list (the Mac's T45 button).
func startDeepScan() {
    diskLargeDepth = .deep
    scanDisk([.largeFiles])
}

func scanDisk(_ categories: [WinDiskCategory]) {
    guard diskScanning == nil, !diskCleaning, let places = DiskFolders.Places.current(), let mainWindow else { return }
    let window = UInt(bitPattern: mainWindow), depth = diskLargeDepth, mine = ownFolders()
    diskScanning = categories.first
    diskInUseShown = false
    if categories.count > 1 { diskGroups = [] }
    InvalidateRect(mainWindow, nil, false)
    Thread {
        // No process list from Windows (T108): no cache is tagged Running, and each one's write date decides alone - a
        // program that runs writes its cache, which keeps it In use for `WinDiskRules`' quiet days.
        let programs = RunningPrograms.read()
        let running = Set((programs ?? []).map(\.plainName))
        for category in categories {
            diskInbox.post({ $0.reads(category) }, to: window)
            let found: [WinDiskGroup]
            if category == .largeFiles {
                if let winPlaces = InstalledApps.places() {
                    let scan = LargeFiles.scan(depth, places: winPlaces, own: mine, offered: DiskFolders.keptOffLargeFiles(places), noEmulators: DiskFolders.mayMissAnEmulator(places))
                    found = [WinLargeFiles.group(scan.files, depth: depth, unread: scan.unread, now: Date())]
                } else {
                    found = [WinDiskGroup(category: .largeFiles, items: [], note: .folderUnread)]
                }
            } else {
                found = DiskFolders.scan(places, running: running, programPaths: programs.map { $0.flatMap(\.places) }, categories: [category],
                                         ownFolders: mine)
            }
            diskInbox.post({ inbox in found.forEach(inbox.found) }, to: window)
        }
        diskInbox.post({ $0.reads(nil); $0.finish(full: categories.count > 1) }, to: window)
    }.start()
}

/// The window's thread takes the worker's news.
func takeDiskNews() {
    let news = diskInbox.take()
    diskScanning = news.reading
    if let picked = news.picked { addPicked(picked.folders, picked.rules) }
    for g in news.groups {
        diskReadAt[g.category] = Date()
        // A deep scan's large files take the quick list's place; Your folders, read alone after an add, stay first.
        if let i = diskGroups.firstIndex(where: { $0.category == g.category }) {
            diskGroups[i] = g
        } else if g.category == .ownFolders {
            diskGroups.insert(g, at: 0)
        } else {
            diskGroups.append(g)
        }
        diskTicked = WinDiskRules.ticks(diskTicked, rescanned: g, seen: diskSeen)
        diskSeen = WinDiskRules.seen(diskSeen, rescanned: g)
    }
    var deepNext = false
    if news.finished {
        diskScanned = true
        let present = Set(diskGroups.flatMap(\.items).map(diskKey))
        diskTicked.formIntersection(present)
        // A full scan reads every category (a clean-up scans again in full), so each is kept for the weekly report, as
        // the Mac keeps its full scans; a deep scan alone is not a full one.
        if news.full {
            let record = DiskScanRecord(windows: diskGroups, isTicked: { diskTicked.contains(diskKey($0)) },
                                        at: Date().timeIntervalSince1970)
            // A measuring copy's scan (lang-shots with `--scan`) is his Steinra's to record, not a second line of it.
            if !measuringCopy, let store = activityStore { Task { await store.append(record) } }
            deepNext = diskDeepAfterScan
            diskDeepAfterScan = false
            // T180 (the Mac's T139): a full scan lands on what it ticked, or the largest category; a pane the owner
            // picked stays.
            diskPane = WinDiskSideRules.paneAfterScan(diskPane, tickedAny: !ticked(diskGroups.flatMap(\.items)).isEmpty,
                                                      listed: WinDiskSideRules.order(diskGroupsByCategory(), scanning: false))
        }
    }
    if let cleaned = news.cleaned {
        diskCleaning = false
        diskMessage = WinDiskWords.result(lastCleanSelection, cleaned.failures, emptied: cleaned.binAsked && cleaned.bin == nil, bin: cleaned.bin)
        // A clean-up uses up its ticks (T202, G2-4); the bin's only when it was emptied.
        let binWent = cleaned.binAsked && cleaned.bin == nil, took = lastCleanSelection.filter { $0.category != .recycleBin || binWent }
        let stayed = Set(cleaned.failures.filter { !$0.problems.isEmpty }.compactMap(\.key))
        diskTicked = WinDiskRules.ticksAfterCleanUp(diskTicked, cleaned: took, failed: stayed)
        diskSeen = WinDiskRules.seenAfterCleanUp(diskSeen, cleaned: took, failed: stayed)
        startDiskScan(keepDepth: true)
    }
    if deepNext { startDeepScan() }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func ticked(_ items: [WinDiskItem]) -> [WinDiskItem] { WinDiskRules.selected(items, ticked: diskTicked) }

/// The rows the last clean-up took (`WinDiskWords.result`).
nonisolated(unsafe) var lastCleanSelection: [WinDiskItem] = []

func cleanUpSelected() {
    guard diskScanning == nil, !diskCleaning, let places = DiskFolders.Places.current(), let mainWindow else { return }
    let selection = ticked(diskGroups.flatMap(\.items))
    guard !selection.isEmpty else { return }
    let toBin = selection.filter { !$0.category.permanent }
    // T179 (the Mac's T140): emulators are deleted for good, after the question the Recycle Bin's emptying gets.
    var forGood = selection.filter { $0.category == .androidEmulators }
    var bin = selection.first { $0.category == .recycleBin }
    // T177 (the Mac's T136): a ticked row still in use goes only after a second question naming why each is in use;
    // a no there removes nothing, so the first question's button only continues.
    let inUse = !WinDiskRules.inUse(toBin + forGood).isEmpty
    if !toBin.isEmpty {
        var body = tf(.diskConfirmToRecycleBinWindows, ["size": DiskWords.total(toBin.map(\.bytes))])
        if let room = BinRoom.short(toBin.compactMap { item in item.paths.first.map { ($0, item.bytes ?? 0) } }, emptied: bin != nil) { body += "\n\n" + Refusal.recycleBinFull(room: room).text }
        if let programs = WinDiskWords.confirmProgramFiles(toBin) { body += "\n\n" + programs }
        // The Mac's line (T45, T137) for the owner's own files: a folder he added (T178), or a large file no installed
        // program owns (a program's own file is named by the line above).
        if toBin.contains(where: { $0.category == .ownFolders || ($0.category == .largeFiles && $0.large?.owner == nil) }) {
            body += "\n\n" + t(.diskConfirmOwnFilesWindows)
        }
        if !forGood.isEmpty { body += "\n\n" + t(.diskConfirmSomePermanentWindows) }
        if bin != nil { body += "\n\n" + t(.diskConfirmEmptyRecycleBinWindows) }
        if inUse { body += "\n\n" + t(.diskConfirmSomeInUse) }
        body += "\n\n" + DiskWords.permanentList(toBin.map { factLine([$0.category.title, WinDiskWords.label($0)]) })
        guard confirm(title: tf(.diskConfirmTitle, ["size": DiskWords.total(selection.map(\.bytes))]), body: body,
                      action: inUse ? t(.commonContinue) : t(.diskMoveToRecycleBinWindows)) else { return }
    }
    if inUse {
        guard confirm(title: t(.diskInUseTitle), body: WinDiskWords.inUseList(toBin + forGood) + "\n\n" + t(.diskInUseBody),
                      action: t(.diskRemoveAnyway)) else { return }
    }
    let permanent = forGood + (bin.map { [$0] } ?? [])
    if !permanent.isEmpty {
        let body = DiskWords.permanentList(permanent.map { factLine([WinDiskWords.label($0), DiskWords.total([$0.bytes])]) })
            + "\n\n" + t(.diskCannotBeUndone)
        if !confirm(title: t(.diskPermanentTitle), body: body, action: t(.diskDeleteForGood)) { forGood = []; bin = nil }
    }
    guard !toBin.isEmpty || !forGood.isEmpty || bin != nil else { return }
    lastCleanSelection = toBin + forGood + (bin.map { [$0] } ?? [])
    diskCleaning = true
    diskMessage = nil
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow), binRow = bin, emptyBin = bin != nil, depth = diskLargeDepth
    let binName = t(.diskTitleRecycleBinWindows)
    let readAt = diskReadAt, large = toBin.compactMap(\.large), caches = (toBin + forGood).filter { $0.large == nil }
    Thread {
        // The shell's file operations use COM, which wants its own apartment on this thread.
        CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        defer { CoUninitialize() }
        // The bin first, then the moves into it (T202): never this clean-up's own moves emptied for good.
        let done = DiskFolders.cleanUp(bin: binRow, binName: binName, readBin: DiskFolders.recycleBinNow,
                                       emptyBin: DiskFolders.emptyRecycleBin) {
            var failures = DiskFolders.moveToRecycleBin(caches, places, readAt: readAt, ownFolders: ownFolders)
            if !large.isEmpty, let winPlaces = InstalledApps.places() {
                failures += LargeFiles.moveToRecycleBin(large, depth: depth, places: winPlaces, offered: DiskFolders.keptOffLargeFiles(places),
                                                              noEmulators: DiskFolders.mayMissAnEmulator(places))
            }
            return failures
        }
        diskInbox.post({ $0.clean(done.failures, bin: done.bin, binAsked: emptyBin) }, to: window)
    }.start()
}

func toggleDiskRow(_ index: Int) {
    guard index < drawnDiskItems.count, !diskCleaning else { return }
    // A file open in a running program cannot be moved now: its row has no tick.
    guard drawnDiskItems[index].canTick else { return }
    let key = diskKey(drawnDiskItems[index])
    if diskTicked.contains(key) { diskTicked.remove(key) } else { diskTicked.insert(key) }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

// MARK: - The page

/// A header button's words and what it does. Every button the Mac's header names is spelt out: Add folder… once fell
/// through to Scan and drew a second Scan again (seen live 2026-12-20).
func headerButton(_ button: DiskHeaderButton) -> (String, MainTarget) {
    switch button {
    case .addFolder: (t(.diskAddFolder), .diskAddFolder)
    case .deepScan: (t(.diskDeepScan), .diskDeepScan)
    case .scan: (t(.diskScan), .diskScan)
    case .scanAgain: (t(.diskScanAgain), .diskScan)
    }
}

// MARK: - The two columns (T180, the Mac's T139 635adbbd)

/// What the right column shows; it outlives the page, as the Mac's `DiskStore.pane`, so a look at another page comes
/// back to the same pane.
nonisolated(unsafe) var diskPane = WinDiskPane.wholeSSD
/// The left column's rows as last drawn, by their place: the pane each shows.
nonisolated(unsafe) var drawnDiskPanes: [WinDiskPane] = []
/// The two columns scroll on their own between the page's header and its pinned selection (`ScrollRegion`).
let diskSideRegion = 1, diskDetailRegion = 2
/// The left column's width: the Mac's 250 pt less its 10 pt of inner padding, so the right column keeps 468 pt at 820.
let diskSideWidth = 240.0

func showDiskPane(_ index: Int) {
    guard index < drawnDiskPanes.count else { return }
    if diskPane != drawnDiskPanes[index] { regionScroll[diskDetailRegion] = 0 }
    diskPane = drawnDiskPanes[index]
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

/// The scan's groups by category, as the shared side rules take them.
func diskGroupsByCategory() -> [WinDiskCategory: WinDiskGroup] {
    Dictionary(diskGroups.map { ($0.category, $0) }, uniquingKeysWith: { _, last in last })
}

/// The page's height between the title band and the window's bottom, in points.
func pageViewHeight(_ p: Painter) -> Double {
    var area = RECT()
    GetClientRect(p.window, &area)
    return Double(area.bottom) / p.k - titleBand
}

/// One row of the left column as it will be drawn.
struct DiskSideRow {
    let pane: WinDiskPane
    let title: String
    /// Its size in words; nil when not scanned yet (the row is dimmed, as the Mac's).
    let size: String?
    let fraction: Double?
    let ticks: Int
    let busy: Bool
}

func diskSideRows(_ groups: [WinDiskCategory: WinDiskGroup], listed: [WinDiskCategory], selected: [WinDiskItem]) -> [DiskSideRow] {
    var rows: [DiskSideRow] = []
    // The system drive's own bar: used against its size (T181 adds what fills it). Named as Overview's card names the
    // same drive: the Mac's "Whole SSD" names a Mac's disk, and a Windows drive may not be one.
    if let total = readings.diskTotal, let free = readings.diskFree {
        let used = total > free ? total - free : 0
        rows.append(DiskSideRow(pane: .wholeSSD, title: t(.cardDisk), size: Format.diskBytes(used),
                                fraction: total == 0 ? 0 : Double(used) / Double(total), ticks: 0, busy: false))
    } else {
        rows.append(DiskSideRow(pane: .wholeSSD, title: t(.cardDisk), size: t(.diskSizeUnknown), fraction: nil, ticks: 0, busy: false))
    }
    if !selected.isEmpty {
        rows.append(DiskSideRow(pane: .selected, title: t(.diskSelected), size: DiskWords.total(selected.map(\.bytes)),
                                fraction: nil, ticks: selected.count, busy: false))
    }
    for c in listed {
        let g = groups[c]
        let size = g.map { $0.bytes.map { Format.diskBytes($0) } ?? t(.diskSizeUnknown) }
        let ticks = g?.items.filter { diskTicked.contains(diskKey($0)) }.count ?? 0
        rows.append(DiskSideRow(pane: .category(c), title: c.title, size: size, fraction: WinDiskSideRules.fraction(c, groups),
                                ticks: ticks, busy: diskScanning == c))
    }
    return rows
}

func drawDisk(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad
    p.pageTitle(RailPage.disk.title, p.box(pad, y, inner, 34))
    y += 38
    y += p.wrapped(tf(.diskPageSubtitleWindows, ["app": ThisApp.name]), x: pad, y: y, w: inner, 12, FW_NORMAL, Graphite.dim) + 14

    // The Mac's header buttons (T75, T137): Add folder…, Deep scan and Scan (Scan again once scanned), always there.
    var x = pad
    for button in DiskHeader.buttons(scanned: diskScanned) {
        let (title, target) = headerButton(button)
        let b = p.pill(title, x: x, y: y, kind: button == .scan ? .prominent : .plain)
        parts.append(Drawn(box: b, target: target) { title })
        x = b.right / p.k - p.originX + 10
    }
    y += 28 + 12

    // What runs now, or the last clean-up's result: under the buttons, outside both columns, so it never scrolls away.
    let busy = diskScanning != nil || diskCleaning
    let status: String? = diskCleaning ? t(.diskCleanUpSelected)
        : diskScanning.map { tf(.diskScanning, ["category": $0.title]) } ?? diskMessage
    if let status {
        let top = y
        y += p.wrapped(status, x: pad, y: y, w: inner, 12, FW_NORMAL, busy ? Graphite.accent : Ink.white)
        parts.append(Drawn(box: p.box(pad, top, inner, y - top), target: .message) { status })
        y += 12
    }

    let groups = diskGroupsByCategory()
    let items = diskGroups.flatMap(\.items)
    let selected = ticked(items)
    let listed = WinDiskSideRules.order(groups, scanning: diskScanning != nil)
    let shown = WinDiskSideRules.pane(diskPane, listed: listed, tickedAny: !selected.isEmpty)

    // The selection, pinned under both columns (the Mac's selection bar): laid out first, as the columns end above it.
    let cleanTitle = t(.diskCleanUpSelected)
    let cleanWidth = p.width(cleanTitle, 12, FW_SEMIBOLD) + 28
    let headline = labelledText(t(.diskItems), numberText(selected.count)) + " \u{00B7} " + DiskWords.total(selected.map(\.bytes))
    let found = DiskWords.total(diskGroups.filter { $0.category != .recycleBin }.map(\.bytes))
    // T103 (the Mac's T73): what of the found total is still used, so the headline is not one number.
    let split = WinDiskWords.split(items.filter { $0.category != .recycleBin })
    let note = tf(.diskSelectedNoteWindows, ["found": found]) + (split.isEmpty ? "" : " " + split)
    let barText = inner - 28 - cleanWidth - 14
    let headlineHeight = p.fittedHeight(headline, w: barText, h: 24, 17, FW_BOLD)
    let noteHeight = wrappedHeight(p.context, note, p.f(11, FW_NORMAL), width: barText * p.k) / p.k
    let barHeight = diskGroups.isEmpty ? 0 : max(56, 12 + headlineHeight + 2 + noteHeight + 12)

    let view = pageViewHeight(p)
    let columnsTop = y
    let columnsBottom = max(columnsTop + 220, view - pad - (barHeight > 0 ? barHeight + 12 : 0))

    // Left column: one panel, its rows scrolling inside it.
    p.card(p.box(pad, columnsTop, diskSideWidth, columnsBottom - columnsTop))
    let sideTop = columnsTop + 6, sideBottom = columnsBottom - 6
    let sideOffset = regionScroll[diskSideRegion] ?? 0
    let sideContent = p.clipped(top: sideTop, bottom: sideBottom, scrolled: sideOffset) { lp in
        drawDiskSide(lp, diskSideRows(groups, listed: listed, selected: selected), shown: shown, x: pad + 6, y: sideTop,
                     w: diskSideWidth - 12, parts: &parts)
    }
    scrollRegions.append(ScrollRegion(id: diskSideRegion, box: p.box(pad, sideTop, diskSideWidth, sideBottom - sideTop), content: sideContent))

    // Right column: the chosen pane.
    let detailX = pad + diskSideWidth + 16, detailW = inner - diskSideWidth - 16
    let detailOffset = regionScroll[diskDetailRegion] ?? 0
    var drawnItems: [WinDiskItem] = [], drawnFolders: [String] = []
    let detailContent = p.clipped(top: columnsTop, bottom: columnsBottom, scrolled: detailOffset) { dp in
        drawDiskDetail(dp, shown, groups: groups, listed: listed, x: detailX, y: columnsTop, w: detailW,
                       items: &drawnItems, folders: &drawnFolders, parts: &parts)
    }
    scrollRegions.append(ScrollRegion(id: diskDetailRegion, box: p.box(detailX, columnsTop, detailW, columnsBottom - columnsTop),
                                      content: detailContent, takesKeys: true))
    drawnDiskItems = drawnItems
    drawnOwnFolders = drawnFolders
    // A column that grew shorter while scrolled is scrolled back, and painted once more at its new place.
    let sideFitted = regionOffset(diskSideRegion, content: sideContent, view: sideBottom - sideTop)
    let detailFitted = regionOffset(diskDetailRegion, content: detailContent, view: columnsBottom - columnsTop)
    if sideFitted != sideOffset || detailFitted != detailOffset, let mainWindow { InvalidateRect(mainWindow, nil, false) }

    var end = columnsBottom
    if barHeight > 0 {
        let top = columnsBottom + 12
        p.card(p.box(pad, top, inner, barHeight))
        p.fittedOrWrapped(headline, x: pad + 14, y: top + 12, w: barText, h: 24, 17, FW_BOLD, Ink.white)
        drawWrapped(p.context, note, p.f(11, FW_NORMAL), p.box(pad + 14, top + 12 + headlineHeight + 2, barText, noteHeight + 2), Graphite.dim,
                    centred: false)
        parts.append(Drawn(box: p.box(pad, top, inner - cleanWidth - 14, barHeight), target: .message) { headline + ". " + note })
        let clean = p.pill(cleanTitle, x: pad + inner - 14, y: top + (barHeight - 28) / 2, fromRight: true,
                           kind: busy || selected.isEmpty ? .plain : .destructive)
        parts.append(Drawn(box: clean, target: .diskClean) { cleanTitle })
        end = top + barHeight
    }
    return (end + pad, parts)
}

/// The left column's rows from `y`: each name on its own line (wrapped, never cut), then its bar and size, a ticked
/// count beside the name; the chosen row on the accent's wash. Returns the rows' height.
func drawDiskSide(_ p: Painter, _ rows: [DiskSideRow], shown: WinDiskPane, x: Double, y top: Double, w: Double,
                  parts: inout [Drawn]) -> Double {
    var y = top
    drawnDiskPanes = []
    for (index, row) in rows.enumerated() {
        if index > 0, rows[index - 1].pane == .selected || (rows[index - 1].pane == .wholeSSD && row.pane != .selected) {
            // A hairline between the drive's rows and the categories, as the Mac's.
            if p.isVisible(p.box(x, y + 6, w, 1)) { p.canvas.fillRounded(p.box(x + 10, y + 6, w - 20, 1), radius: 0, Graphite.line, alpha: 1) }
            y += 13
        }
        let on = shown == row.pane
        let unscanned = row.size == nil && !row.busy
        let size = row.busy ? "\u{2026}" : row.size ?? "\u{2014}"
        let sizeWidth = p.width(size, 11, FW_SEMIBOLD)
        let count = row.ticks > 0 && row.pane != .selected ? numberText(row.ticks) : nil
        let countWidth = count.map { p.width($0, 10, FW_SEMIBOLD) + 12 } ?? 0
        let weight = on ? FW_SEMIBOLD : FW_NORMAL, whole = w - 20 - (count == nil ? 0 : countWidth + 6), beside = max(1, whole - sizeWidth - 8)
        // "Size unknown" is up to 170 pt, and left a name 14 of its 184: where the name's longest word has no room beside it, it stands under the name (T261).
        let isBeside = row.fraction == nil && wrappedSize(p.context, row.title, p.f(12, weight), width: beside * p.k).w <= beside * p.k
        let nameRoom = isBeside ? beside : whole
        let nameHeight = max(16, wrappedHeight(p.context, row.title, p.f(12, weight), width: nameRoom * p.k) / p.k)
        let h = 8 + nameHeight + (isBeside ? 0 : 14) + 8
        let b = p.box(x, y, w, h)
        if p.isVisible(b) {
            if on { p.canvas.fillRounded(b, radius: Graphite.control * p.k, Graphite.accent, alpha: 0.14) }
            drawWrapped(p.context, row.title, p.f(12, weight), p.box(x + 10, y + 8, nameRoom, nameHeight + 2),
                        unscanned ? Graphite.dim : Ink.white, centred: false)
            if let count {
                let chipBox = p.box(x + w - 10 - (isBeside ? sizeWidth + 8 : 0) - countWidth, y + 8, countWidth, 16)
                p.canvas.fillRounded(chipBox, radius: chipBox.h / 2, Graphite.accent, alpha: 0.18)
                drawText(p.context, count, p.f(10, FW_SEMIBOLD), chipBox, DT_CENTER | DT_VCENTER, Graphite.accent)
            }
            if let fraction = row.fraction {
                let barY = y + 8 + nameHeight + 6
                p.bar(p.box(x + 10, barY + 2, w - 20 - sizeWidth - 8, 3), fraction: fraction, on ? Graphite.accent : Graphite.dim)
                p.text(size, p.box(x + w - 10 - sizeWidth, barY - 3, sizeWidth, 14), 11, FW_SEMIBOLD, Graphite.dim, DT_RIGHT | DT_VCENTER)
            } else {
                p.text(size, p.box(x + w - 10 - sizeWidth, y + 8 + (isBeside ? 0 : nameHeight), sizeWidth, 16), 11, FW_SEMIBOLD, Graphite.dim, DT_RIGHT | DT_VCENTER)
            }
        }
        let spoken = [row.title, row.busy ? nil : size, row.ticks > 0 ? labelledText(t(.diskSelected), numberText(row.ticks)) : nil]
            .compactMap { $0 }.joined(separator: ", ")
        parts.append(Drawn(box: b, target: .diskPane(drawnDiskPanes.count), region: diskSideRegion) { spoken })
        drawnDiskPanes.append(row.pane)
        y += h + 2
    }
    return y - top
}

/// The right column: the drive, every ticked row, or one category with its rows. Returns its height from `y`.
func drawDiskDetail(_ p: Painter, _ shown: WinDiskPane, groups: [WinDiskCategory: WinDiskGroup], listed: [WinDiskCategory],
                    x: Double, y top: Double, w: Double, items: inout [WinDiskItem], folders: inout [String],
                    parts: inout [Drawn]) -> Double {
    var y = top
    switch shown {
    case .wholeSSD:
        if let total = readings.diskTotal, let free = readings.diskFree {
            let volume = SSDVolume(capacity: total, free: free, dataUsed: 0, swapUsed: 0, purgeable: nil)
            let usage = SSDWords.usage(volume)
            let textW = w - 28
            let usageHeight = p.fittedHeight(usage, w: textW, h: 26, 18, FW_BOLD)
            let h = 14 + 14 + 6 + usageHeight + 10 + 4 + 16
            let b = p.box(x, y, w, h)
            p.card(b)
            p.eyebrow(t(.cardDisk), x: x + 14, y: y + 14, room: textW)
            p.fittedOrWrapped(usage, x: x + 14, y: y + 34, w: textW, h: 26, 18, FW_BOLD, Ink.white)
            p.bar(p.box(x + 14, y + 34 + usageHeight + 10, textW, 4), fraction: Double(volume.used) / Double(max(total, 1)), Graphite.accent)
            parts.append(Drawn(box: b, target: .message, region: diskDetailRegion) { labelledText(t(.cardDisk), usage) })
            y += h + 12
        }
        // T181: every folder of the drive, on the owner's press.
        y = drawDriveSections(p, x: x, y: y, w: w, parts: &parts) + 4
        if !diskScanned && diskScanning == nil {
            // The Mac's intro: nothing is read until Scan, which sits in the header.
            let textW = w - 48
            let titleH = wrappedHeight(p.context, t(.diskIntroTitle), p.f(15, FW_SEMIBOLD), width: textW * p.k) / p.k
            let bodyH = wrappedHeight(p.context, t(.diskIntroBody), p.f(12, FW_NORMAL), width: textW * p.k) / p.k
            let h = 24 + titleH + 8 + bodyH + 24
            p.card(p.box(x, y, w, h))
            drawWrapped(p.context, t(.diskIntroTitle), p.f(15, FW_SEMIBOLD), p.box(x + 24, y + 24, textW, titleH + 2), Ink.white, centred: false)
            drawWrapped(p.context, t(.diskIntroBody), p.f(12, FW_NORMAL), p.box(x + 24, y + 24 + titleH + 8, textW, bodyH + 2), Graphite.dim, centred: false)
            parts.append(Drawn(box: p.box(x, y, w, h), target: .message, region: diskDetailRegion) { t(.diskIntroTitle) + ". " + t(.diskIntroBody) })
            y += h + 12
        }
    case .selected:
        // Every ticked row under its category's name, in the left column's order: what Clean up would remove.
        for c in listed {
            guard let g = groups[c] else { continue }
            let rows = ticked(g.items)
            guard !rows.isEmpty else { continue }
            let total = DiskWords.total(rows.map(\.bytes))
            let permanent = c.permanent ? t(.diskDeletedForGood) : nil
            let right = p.width(total, 11, FW_SEMIBOLD) + (permanent.map { p.width($0, 11, FW_SEMIBOLD) + 18 + 8 } ?? 0)
            let headTop = y
            let titleHeight = p.eyebrow(c.title, x: x + 4, y: y, room: w - 8 - right - 12)
            p.text(total, p.box(x, y - 2, w - 4, 18), 11, FW_SEMIBOLD, Graphite.dim, DT_RIGHT | DT_VCENTER)
            if let permanent {
                _ = chip(p, permanent, right: x + w - 4 - p.width(total, 11, FW_SEMIBOLD) - 8, y: y - 4, Ink.amber, draw: p.isVisible(p.box(x, y - 4, w, 22)))
            }
            y += max(titleHeight, 16) + 8
            parts.append(Drawn(box: p.box(x, headTop, w, y - headTop), target: .message, region: diskDetailRegion) {
                [labelledText(c.title, total), permanent].compactMap { $0 }.joined(separator: ", ")
            })
            y = c == .largeFiles
                ? drawLargeRows(p, rows, x: x, y: y, w: w, drawn: &items, parts: &parts)
                : drawDiskRows(p, rows, x: x, y: y, w: w, drawn: &items, folders: &folders, parts: &parts)
            y += 14
        }
    case .category(let c):
        if let index = diskGroups.firstIndex(where: { $0.category == c }) {
            let g = diskGroups[index]
            let size = g.note?.unread == true ? t(.diskSizeUnknown) : DiskWords.total(g.items.map(\.bytes))
            let headerY = y
            let titleHeight = p.eyebrow(g.category.title, x: x + 4, y: y, room: w - 8 - p.width(size, 12, FW_SEMIBOLD) - 12)
            p.text(size, p.box(x, y - 2, w - 4, 18), 12, FW_SEMIBOLD, Graphite.accent, DT_RIGHT | DT_VCENTER)
            y += titleHeight + 6
            y += p.wrapped(g.category.what + " " + g.category.consequence, x: x + 4, y: y, w: w - 8, 11, FW_NORMAL, Graphite.dim) + 6
            if let note = g.note {
                // Amber only for what to know before ticking (a program open, a folder unread); "nothing cached" is calm.
                y += p.wrapped(note.text, x: x + 4, y: y, w: w - 8, 11, FW_SEMIBOLD, note.isWarning ? Ink.amber : Graphite.dim) + 6
            }
            parts.append(Drawn(box: p.box(x, headerY, w, y - headerY), target: .group(index), region: diskDetailRegion) {
                [labelledText(g.category.title, size), g.category.what, g.category.consequence, g.note?.text].compactMap { $0 }.joined(separator: " ")
            })
            y += 6
            if !g.items.isEmpty {
                y = c == .largeFiles
                    ? drawLargeRows(p, g.items, x: x, y: y, w: w, drawn: &items, parts: &parts)
                    : drawDiskRows(p, g.items, x: x, y: y, w: w, drawn: &items, folders: &folders, parts: &parts)
            }
        } else {
            // Not read yet: its place in the scan, or why nothing shows.
            let words = diskScanning.map { tf(.diskScanning, ["category": $0.title]) } ?? t(.diskIntroBody)
            let height = p.state(words, x: x + 4, y: y, w: w - 8)
            parts.append(Drawn(box: p.box(x, y, w, height), target: .message, region: diskDetailRegion) { words })
            y += height
        }
    }
    return y - top
}

/// A folder of his own has its minus at the row's end, what closed chats left a look in File Explorer (T256): only he can tell whether something of it is still wanted.
private func hasEndButton(_ item: WinDiskItem) -> Bool { item.folder != nil || item.category == .claudeChats }

func showDrawnDiskFiles(_ index: Int) {
    guard index < drawnDiskItems.count else { return }
    selectInExplorer(drawnDiskItems[index].paths)
}

/// Rows as one grouped list (the Mac's inset grouped list, T139): one panel, hairlines inset past the tick, instead of a
/// card per row. Returns where the list ends.
func drawDiskRows(_ p: Painter, _ rows: [WinDiskItem], x: Double, y top: Double, w: Double, drawn: inout [WinDiskItem],
                  folders: inout [String], parts: inout [Drawn]) -> Double {
    // Two lines a row (F6): the name and its size, then the state chip and the fact behind it, wrapped. One line held
    // all four until T180's right column left the fact 7 to 120 pt in long languages (fit-check, 4595 cuts in 106).
    func layout(_ item: WinDiskItem) -> (chipWidth: Double, factX: Double, factWidth: Double, factSize: Int32, height: Double) {
        let minus = hasEndButton(item) ? 34.0 : 0.0
        let chipWidth = p.width(item.use.state.text, 11, FW_SEMIBOLD) + 18
        let fact = WinDiskWords.useLine(item)
        let room = w - 44 - 14 - minus
        // Beside the chip while at least 120 pt remain, else on its own line under it.
        let beside = room - chipWidth - 8 >= 120
        let factX = beside ? 44 + chipWidth + 8 : 44.0, factWidth = beside ? room - chipWidth - 8 : room
        let size = noteSize(p, fact, factWidth)
        let factHeight = fact.isEmpty ? 0 : wrappedHeight(p.context, fact, p.f(size, FW_NORMAL), width: factWidth * p.k) / p.k
        let second = beside ? max(22, factHeight) : 22 + 4 + factHeight
        return (chipWidth, factX, factWidth, size, 9 + 20 + 4 + second + 9)
    }
    let layouts = rows.map(layout)
    var y = top
    p.card(p.box(x, y, w, layouts.reduce(0) { $0 + $1.height }))
    for (n, item) in rows.enumerated() {
        let row = drawn.count, l = layouts[n], h = l.height
        drawn.append(item)
        // T178: a folder of the owner's comes off the list by the minus at its row's end; nothing on the disk changes.
        let minus = hasEndButton(item) ? 34.0 : 0.0
        let on = diskTicked.contains(diskKey(item))
        let b = p.box(x, y, w, h)
        // T103 (the Mac's T73): the state on a chip, the fact behind it beside or under it.
        let stateWord = item.use.state.text, fact = WinDiskWords.useLine(item)
        let stateInk: UInt32 = switch DiskUseRules.side(item.use.state) {
        case .notInUse: Graphite.accent
        case .inUse: Ink.amber
        case .unknown: Graphite.dim
        }
        if p.isVisible(b) {
            if n > 0 { p.canvas.fillRounded(p.box(x + 44, y, w - 44 - 14, 1), radius: 0, Graphite.line, alpha: 1) }
            let tick = p.box(x + 14, y + 10, 18, 18)
            if on {
                p.canvas.fillRounded(tick, radius: Graphite.tick * p.k, Graphite.accent, alpha: 0.9)
                drawText(p.context, "\u{E73E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, 0x000000)
            } else {
                p.canvas.strokeRounded(tick, radius: Graphite.tick * p.k, Ink.white, alpha: 0.45, lineWidth: 1.5 * p.k)
            }
            let rowSize = item.bytes.map { Format.diskBytes($0) } ?? t(.diskSizeUnknown)
            let sizeWidth = max(64, p.width(rowSize, 12, FW_SEMIBOLD))
            p.text(rowSize, p.box(x + w - 14 - sizeWidth - minus, y + 9, sizeWidth, 20), 12, FW_SEMIBOLD, Graphite.accent, DT_RIGHT | DT_VCENTER)
            let label = WinDiskWords.label(item), labelBox = p.box(x + 44, y + 9, w - 44 - 14 - sizeWidth - 8 - minus, 20)
            if label.contains("\\") {
                // A folder ends the label - a moved model store's (T109), a tool cache's after its tool's name (T176:
                // the vault's ran under its state chip): cut its middle, never the folder's last name, which tells
                // one folder from another.
                p.pathText(label, labelBox, 13, FW_SEMIBOLD, Ink.white)
            } else if case .plain = item.label {
                // A folder's or model's own name, which only the machine writes: cut at its end like a path.
                p.text(label, labelBox, 13, FW_SEMIBOLD, Ink.white, mayCut: true)
            } else {
                // Words of Steinra's (the Recycle Bin's count): smaller before cut, Tamil's ran 55 pt past (F6).
                p.fitted(label, labelBox, 13, FW_SEMIBOLD, Ink.white)
            }
            _ = chip(p, stateWord, right: x + 44 + l.chipWidth, y: y + 33, stateInk, draw: true)
            if !fact.isEmpty {
                let factY = l.factX == 44 ? y + 33 + 22 + 4 : y + 33 + 3
                drawWrapped(p.context, fact, p.f(l.factSize, FW_NORMAL), p.box(x + l.factX, factY, l.factWidth, h - (factY - y) - 6), Graphite.dim,
                            centred: false)
            }
        }
        let spoken = [WinDiskWords.label(item), item.bytes.map { Format.diskBytes($0) } ?? t(.diskSizeUnknown), stateWord, fact]
            .joined(separator: ", ")
        parts.append(Drawn(box: b, target: .diskRow(row), region: diskDetailRegion) {
            tf(on ? .diskRowSelected : .diskRowNotSelected, ["item": spoken])
        })
        if let folder = item.folder {
            let box = p.box(x + w - 14 - 26, y + 6, 26, 26)
            if p.isVisible(b) {
                drawText(p.context, "\u{E738}", p.f(12, FW_NORMAL, Face.icons), box, DT_CENTER | DT_VCENTER, Graphite.dim)  // minus
            }
            let help = tf(.diskRemoveFromList, ["item": WinDiskWords.label(item)])
            parts.append(Drawn(box: box, target: .diskRemoveFromList(folders.count), region: diskDetailRegion) { help })
            folders.append(folder)
        } else if item.category == .claudeChats {
            let box = p.box(x + w - 14 - 26, y + 6, 26, 26)
            if p.isVisible(b) { drawText(p.context, "\u{E838}", p.f(12, FW_NORMAL, Face.icons), box, DT_CENTER | DT_VCENTER, Graphite.dim) }  // an open folder
            let help = t(.commonShowInExplorerWindows) + ", " + WinDiskWords.label(item)
            parts.append(Drawn(box: box, target: .diskShowFiles(row), region: diskDetailRegion) { help })
        }
        y += h
    }
    return y
}

/// The large files (T97) in the Mac's three sections: Not used, Check first, then In use folded until Show, each a
/// grouped list. Each row is its path, then what uses it and when it was last opened; a program's file offers
/// Uninstall… for that program.
func drawLargeRows(_ p: Painter, _ items: [WinDiskItem], x pad: Double, y top: Double, w inner: Double,
                   drawn: inout [WinDiskItem], parts: inout [Drawn]) -> Double {
    var y = top
    let now = Date()
    drawnDiskApps = []
    for section in Orphan.Section.allCases {
        let rows = items.filter { $0.large.map { WinLargeFiles.section($0, depth: diskLargeDepth, now: now) } == section }
        guard !rows.isEmpty else { continue }
        y += p.eyebrow(WinGoneWords.sectionTitle(section), x: pad + 4, y: y, room: inner - 8) + 8
        if section == .inUse, !diskInUseShown {
            let line = WinDiskWords.largeInUse(count: rows.count, bytes: rows.compactMap(\.bytes).reduce(0, +))
            let showWidth = p.width(t(.bgShow), 12, FW_SEMIBOLD) + 28
            let textW = inner - 8 - showWidth - 12
            let h = p.wrapped(line, x: pad + 4, y: y, w: textW, 11, FW_NORMAL, Graphite.dim)
            parts.append(Drawn(box: p.box(pad, y, textW, h), target: .message, region: diskDetailRegion) { line })
            let show = p.pill(t(.bgShow), x: pad + inner, y: y - 4, fromRight: true, kind: .plain)
            parts.append(Drawn(box: show, target: .diskShowInUse, region: diskDetailRegion) { t(.bgShow) })
            y += max(h, 24) + 12
            continue
        }
        // The reason wraps under the path, shrinking to fit a run with no space (F6: it ran cut at one line).
        func reasonLayout(_ item: WinDiskItem) -> (width: Double, size: Int32, height: Double) {
            guard let file = item.large else { return (0, 11, 0) }
            let app = uninstallable(file)
            let width = inner - 44 - 14 - (app.isEmpty ? 0 : p.width(t(.unUninstall), 12, FW_SEMIBOLD) + 28 + 8)
            let reason = WinDiskWords.largeReason(file), size = noteSize(p, reason, width)
            return (width, size, max(22, wrappedHeight(p.context, reason, p.f(size, FW_NORMAL), width: width * p.k) / p.k))
        }
        let reasons = rows.map(reasonLayout)
        p.card(p.box(pad, y, inner, reasons.reduce(0) { $0 + 30 + $1.height + 8 }))
        for (n, item) in rows.enumerated() {
            guard let file = item.large else { continue }
            let h = 30 + reasons[n].height + 8
            let row = drawn.count
            drawn.append(item)
            let canTick = item.canTick
            let on = canTick && diskTicked.contains(diskKey(item))
            let app = uninstallable(file)
            let b = p.box(pad, y, inner, h)
            let reason = WinDiskWords.largeReason(file)
            if p.isVisible(b) {
                if n > 0 { p.canvas.fillRounded(p.box(pad + 44, y, inner - 44 - 14, 1), radius: 0, Graphite.line, alpha: 1) }
                let tick = p.box(pad + 14, y + 12, 18, 18)
                if on {
                    p.canvas.fillRounded(tick, radius: Graphite.tick * p.k, Graphite.accent, alpha: 0.9)
                    drawText(p.context, "\u{E73E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, 0x000000)
                } else if canTick {
                    p.canvas.strokeRounded(tick, radius: Graphite.tick * p.k, Ink.white, alpha: 0.45, lineWidth: 1.5 * p.k)
                } else {
                    drawText(p.context, "\u{E72E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, Graphite.dim)  // lock
                }
                let size = Format.diskBytes(file.bytes)
                let sizeWidth = max(64, p.width(size, 12, FW_SEMIBOLD))
                p.text(size, p.box(pad + inner - 14 - sizeWidth, y + 6, sizeWidth, 24), 12, FW_SEMIBOLD, Graphite.accent, DT_RIGHT | DT_VCENTER)
                // A machine's path: cut in its middle, so the file's own name stays whole.
                p.pathText(file.path, p.box(pad + 44, y + 6, inner - 44 - 14 - sizeWidth - 8, 24), 13, FW_SEMIBOLD, Ink.white)
                drawWrapped(p.context, reason, p.f(reasons[n].size, FW_NORMAL), p.box(pad + 44, y + 30, reasons[n].width, reasons[n].height + 2),
                            section == .inUse ? Ink.amber : Graphite.dim, centred: false)
            }
            parts.append(Drawn(box: b, target: .diskRow(row), region: diskDetailRegion) {
                let spoken = file.path + ", " + Format.diskBytes(file.bytes) + ", " + reason
                return canTick ? tf(on ? .diskRowSelected : .diskRowNotSelected, ["item": spoken]) : spoken
            })
            if !app.isEmpty {
                let index = drawnDiskApps.count
                drawnDiskApps.append(app)
                let uninstall = p.pill(t(.unUninstall), x: pad + inner - 14, y: y + 32, fromRight: true, kind: .plain, height: 22,
                                       draw: p.isVisible(b))
                parts.append(Drawn(box: uninstall, target: .diskUninstallApp(index), region: diskDetailRegion) { t(.unUninstall) + " " + app })
            }
            y += h
        }
        y += 12
    }
    return y
}

/// The program whose Uninstall… a large file's row offers; "" when Uninstall apps lists none of that name, where the button showed an empty page (T223).
func uninstallable(_ file: WinLargeFile) -> String { file.owner.flatMap { $0.isListed ? $0.app : nil } ?? "" }

/// A large file's Uninstall… (T97, owner 2026-12-05: a program goes whole, with the data it saved and its keys): Uninstall
/// apps opens with the program's name searched, where its own uninstaller and the leftovers step remove it.
func openUninstall(forDrawnApp index: Int) {
    guard index < drawnDiskApps.count else { return }
    // An uninstaller or a move under way keeps its page, as Back does (`backToPrograms`): what did not go was told to nobody (T223).
    guard uninstallStage != .running, uninstallStage != .moving, !goneMoving else { return showPage(.uninstall) }
    let app = drawnDiskApps[index]
    goneOpen = false
    uninstallChosen = nil
    uninstallSearch = app
    if let field = searchField { withWide(app) { _ = SetWindowTextW(field, $0) } }
    showPage(.uninstall)
}
