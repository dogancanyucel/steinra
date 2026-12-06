// Clean up disk, the Mac's disk page on Windows (T51), drawn in the Mac's look: nothing is read until Scan is pressed,
// then each category with what it is, what deleting it costs and its rows to tick. Clean up selected… asks once for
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
/// The ticked rows by `diskKey`; a row seen before keeps the owner's tick after a scan again (the Mac's `DiskRules.ticks`:
/// re-ticking by default once put an unticked folder back into the next clean-up).
nonisolated(unsafe) var diskTicked: Set<String> = []
nonisolated(unsafe) var diskSeen: Set<String> = []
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
                    cleaned: (failures: [DiskFailure], bin: Refusal?, binAsked: Bool)?) {
        lock.lock(); defer { lock.unlock() }
        let out = (groups, reading, finished, full, cleaned)
        groups = []; finished = false; full = false; cleaned = nil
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
    let scan = LargeFiles.scan(depth, places: places)
    let now = Date()
    var lines = scan.files.map { f in
        "\(WinLargeFiles.section(f, depth: depth, now: now)) | \(f.bytes) | \(f.path) | \(WinDiskWords.largeReason(f))"  // not words: a check's line
    }
    lines.append(String(format: "files %d unread %@ seconds %.2f", scan.files.count, scan.unread ? "yes" : "no",  // not words: a check's line
                        Date().timeIntervalSince(started)))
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
    let window = UInt(bitPattern: mainWindow), depth = diskLargeDepth
    diskScanning = categories.first
    diskInUseShown = false
    if categories.count > 1 { diskGroups = [] }
    InvalidateRect(mainWindow, nil, false)
    Thread {
        // No process list from Windows (T108): no cache is tagged Running, and each one's write date decides alone - a
        // program that runs writes its cache, which keeps it In use for `WinDiskRules`' quiet days.
        let running = Set((RunningPrograms.read() ?? []).map(\.plainName))
        for category in categories {
            diskInbox.post({ $0.reads(category) }, to: window)
            let found: [WinDiskGroup]
            if category == .largeFiles {
                if let winPlaces = InstalledApps.places() {
                    let scan = LargeFiles.scan(depth, places: winPlaces)
                    found = [WinLargeFiles.group(scan.files, depth: depth, unread: scan.unread, now: Date())]
                } else {
                    found = [WinDiskGroup(category: .largeFiles, items: [], note: .folderUnread)]
                }
            } else {
                found = DiskFolders.scan(places, running: running, categories: [category])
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
    for g in news.groups {
        // A deep scan's large files take the quick list's place.
        if let i = diskGroups.firstIndex(where: { $0.category == g.category }) { diskGroups[i] = g } else { diskGroups.append(g) }
        for item in g.items {
            let key = diskKey(item)
            if !diskSeen.contains(key) {
                diskSeen.insert(key)
                if item.ticked { diskTicked.insert(key) }
            }
        }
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
            if let store = activityStore { Task { await store.append(record) } }
            deepNext = diskDeepAfterScan
            diskDeepAfterScan = false
        }
    }
    if let cleaned = news.cleaned {
        diskCleaning = false
        diskMessage = cleanResult(cleaned.failures, bin: cleaned.bin, binAsked: cleaned.binAsked)
        startDiskScan(keepDepth: true)
    }
    if deepNext { startDeepScan() }
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

func ticked(_ items: [WinDiskItem]) -> [WinDiskItem] { WinDiskRules.selected(items, ticked: diskTicked) }

/// The items moved and the bin emptied, as the result line says them; the failures after, each with its reason.
nonisolated(unsafe) var lastCleanSelection: [WinDiskItem] = []

func cleanResult(_ failures: [DiskFailure], bin: Refusal?, binAsked: Bool) -> String {
    let failed = Set(failures.map(\.label))
    let moved = lastCleanSelection.filter { $0.category != .recycleBin && !failed.contains($0.label) }
    var parts: [String] = []
    if !moved.isEmpty { parts.append(tf(.diskResultMovedWindows, ["size": DiskWords.total(moved.map(\.bytes))])) }
    if binAsked, bin == nil, let binItem = lastCleanSelection.first(where: { $0.category == .recycleBin }) {
        parts.append(tf(.diskResultFreed, ["size": DiskWords.total([binItem.bytes])]))
    }
    var problems = failures.map(\.text)
    if let bin { problems.append(labelledText(t(.diskTitleRecycleBinWindows), bin.text)) }
    if !problems.isEmpty { parts.append(t(.diskResultNotRemoved) + " " + problems.joined(separator: "; ")) }
    return parts.joined(separator: " ")
}

func cleanUpSelected() {
    guard diskScanning == nil, !diskCleaning, let places = DiskFolders.Places.current(), let mainWindow else { return }
    let selection = ticked(diskGroups.flatMap(\.items))
    guard !selection.isEmpty else { return }
    let toBin = selection.filter { $0.category != .recycleBin }
    var bin = selection.first { $0.category == .recycleBin }
    if !toBin.isEmpty {
        var body = tf(.diskConfirmToRecycleBinWindows, ["size": DiskWords.total(toBin.map(\.bytes))])
        if let programs = WinDiskWords.confirmProgramFiles(toBin) { body += "\n\n" + programs }
        if bin != nil { body += "\n\n" + t(.diskConfirmEmptyRecycleBinWindows) }
        body += "\n\n" + DiskWords.permanentList(toBin.map { $0.category.title + " · " + WinDiskWords.label($0) })
        guard confirm(title: tf(.diskConfirmTitle, ["size": DiskWords.total(selection.map(\.bytes))]), body: body,
                      action: t(.diskMoveToRecycleBinWindows)) else { return }
    }
    if let item = bin {
        let body = DiskWords.permanentList([WinDiskWords.label(item) + " · " + DiskWords.total([item.bytes])])
            + "\n\n" + t(.diskCannotBeUndone)
        if !confirm(title: t(.diskPermanentTitle), body: body, action: t(.diskDeleteForGood)) { bin = nil }
    }
    guard !toBin.isEmpty || bin != nil else { return }
    lastCleanSelection = toBin + (bin.map { [$0] } ?? [])
    diskCleaning = true
    diskMessage = nil
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow), emptyBin = bin != nil, depth = diskLargeDepth
    let large = toBin.compactMap(\.large), caches = toBin.filter { $0.large == nil }
    Thread {
        // The shell's file operations use COM, which wants its own apartment on this thread.
        CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        defer { CoUninitialize() }
        var failures = DiskFolders.moveToRecycleBin(caches, places)
        if !large.isEmpty, let winPlaces = InstalledApps.places() {
            failures += LargeFiles.moveToRecycleBin(large, depth: depth, places: winPlaces)
        }
        let refusal = emptyBin ? DiskFolders.emptyRecycleBin() : nil
        diskInbox.post({ $0.clean(failures, bin: refusal, binAsked: emptyBin) }, to: window)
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

func drawDisk(_ p: Painter, width: Double) -> (Double, [Drawn]) {
    var parts: [Drawn] = []
    let pad = 24.0, inner = width - 2 * pad
    var y = pad
    p.pageTitle(RailPage.disk.title, p.box(pad, y, inner, 34))
    y += 38 + Painter.titleSlash
    y += p.wrapped(tf(.diskPageSubtitleWindows, ["app": ThisApp.name]), x: pad, y: y, w: inner, 12, FW_NORMAL, Ink.dim) + 18

    let items = diskGroups.flatMap(\.items)
    let selected = ticked(items)
    let busy = diskScanning != nil || diskCleaning

    if !diskScanned && diskScanning == nil {
        // The Mac's intro card: nothing is read until Scan.
        let textW = inner - 48
        let titleH = wrappedHeight(p.context, t(.diskIntroTitle), p.f(15, FW_SEMIBOLD), width: textW * p.k) / p.k
        let bodyH = wrappedHeight(p.context, t(.diskIntroBody), p.f(12, FW_NORMAL), width: textW * p.k) / p.k
        let h = 24 + titleH + 8 + bodyH + 18 + 28 + 24
        p.card(p.box(pad, y, inner, h))
        drawWrapped(p.context, t(.diskIntroTitle), p.f(15, FW_SEMIBOLD), p.box(pad + 24, y + 24, textW, titleH + 2), Ink.white, centred: false)
        drawWrapped(p.context, t(.diskIntroBody), p.f(12, FW_NORMAL), p.box(pad + 24, y + 24 + titleH + 8, textW, bodyH + 2), Ink.dim, centred: false)
        parts.append(Drawn(box: p.box(pad, y, inner, h - 28 - 24), target: .message) { t(.diskIntroTitle) + ". " + t(.diskIntroBody) })
        // The Mac's header buttons (T75, b24cdc2): Deep scan beside Scan from the first look, not only after a scan.
        var x = pad + 24
        for button in DiskHeader.buttons(scanned: false) {
            let title = button == .deepScan ? t(.diskDeepScan) : t(.diskScan)
            let b = p.pill(title, x: x, y: y + h - 24 - 28, kind: button == .deepScan ? .plain : .prominent)
            parts.append(Drawn(box: b, target: button == .deepScan ? .diskDeepScan : .diskScan) { title })
            x = b.right / p.k - p.originX + 10
        }
        return (y + h + pad, parts)
    }

    // Selected and items, the Mac's tiles, then what they leave on the disk.
    let tiles: [(String, String, UInt32)] = [
        (DiskWords.total(selected.map(\.bytes)), t(.diskSelected), Rog.warm),
        (numberText(selected.count) + " / " + numberText(items.count), t(.diskItems), Ink.white),
    ]
    let tileGap = 12.0, tileWidth = (inner - tileGap) / 2, tileHeight = 74.0
    for (index, tile) in tiles.enumerated() {
        let x = pad + Double(index) * (tileWidth + tileGap)
        let b = p.box(x, y, tileWidth, tileHeight)
        p.card(b)
        p.text(tile.0, p.box(x + 14, y + 12, tileWidth - 28, 28), 22, FW_BOLD, tile.2)
        p.eyebrow(tile.1, x: x + 14, y: y + 46)
        parts.append(Drawn(box: b, target: .card(index)) { labelledText(tile.1, tile.0) })
    }
    y += tileHeight + 10
    let found = DiskWords.total(diskGroups.filter { $0.category != .recycleBin }.map(\.bytes))
    y += p.wrapped(tf(.diskSelectedNoteWindows, ["found": found]), x: pad, y: y, w: inner, 11, FW_NORMAL, Ink.dim) + 6
    // T103 (the Mac's T73): what was found, split into not in use, in use and unknown.
    let split = WinDiskWords.split(items.filter { $0.category != .recycleBin })
    if !split.isEmpty {
        let top = y
        y += p.wrapped(split, x: pad, y: y, w: inner, 11, FW_SEMIBOLD, Ink.dim)
        parts.append(Drawn(box: p.box(pad, top, inner, y - top), target: .message) { split })
    }
    y += 14

    // Clean up selected, then the Mac's header buttons (T75): Deep scan beside Scan again, always there; all wait while
    // a scan or a clean-up runs.
    let cleanTitle = t(.diskCleanUpSelected)
    let clean = p.pill(cleanTitle, x: pad, y: y, kind: busy || selected.isEmpty ? .plain : .destructive)
    parts.append(Drawn(box: clean, target: .diskClean) { cleanTitle })
    var x = clean.right / p.k - p.originX + 10
    for button in DiskHeader.buttons(scanned: true) {
        let title = button == .deepScan ? t(.diskDeepScan) : t(.diskScanAgain)
        let b = p.pill(title, x: x, y: y, kind: .plain)
        parts.append(Drawn(box: b, target: button == .deepScan ? .diskDeepScan : .diskScan) { title })
        x = b.right / p.k - p.originX + 10
    }
    y += 28 + 18

    let status: String? = diskCleaning ? t(.diskCleanUpSelected)
        : diskScanning.map { tf(.diskScanning, ["category": $0.title]) } ?? diskMessage
    if let status {
        let textW = inner - 28
        let h = max(44, wrappedHeight(p.context, status, p.f(12, FW_NORMAL), width: textW * p.k) / p.k + 24)
        p.card(p.box(pad, y, inner, h))
        drawWrapped(p.context, status, p.f(12, FW_NORMAL), p.box(pad + 14, y, textW, h), busy ? Rog.warm : Ink.white)
        parts.append(Drawn(box: p.box(pad, y, inner, h), target: .message) { status })
        y += h + 18
    }

    // Each category: its name and size, what it is and costs, its note, then its rows to tick.
    var drawnItems: [WinDiskItem] = []
    for (index, g) in diskGroups.enumerated() {
        let size = g.note?.unread == true ? t(.diskSizeUnknown) : DiskWords.total(g.items.map(\.bytes))
        p.eyebrow(g.category.title, x: pad, y: y)
        p.text(size, p.box(pad, y - 2, inner, 18), 12, FW_SEMIBOLD, Rog.warm, DT_RIGHT | DT_VCENTER)
        let headerY = y
        y += 14 + 6
        y += p.wrapped(g.category.what + " " + g.category.consequence, x: pad, y: y, w: inner, 11, FW_NORMAL, Ink.dim) + 6
        if let note = g.note {
            // Amber only for what to know before ticking (a program open, a folder unread); "nothing cached" is calm.
            y += p.wrapped(note.text, x: pad, y: y, w: inner, 11, FW_SEMIBOLD, note.isWarning ? Ink.amber : Ink.dim) + 6
        }
        parts.append(Drawn(box: p.box(pad, headerY, inner, y - headerY), target: .group(index)) {
            [labelledText(g.category.title, size), g.category.what, g.category.consequence, g.note?.text].compactMap { $0 }.joined(separator: " ")
        })
        y += 4
        if g.category == .largeFiles {
            y = drawLargeRows(p, g.items, x: pad, y: y, w: inner, drawn: &drawnItems, parts: &parts)
            y += 14
            continue
        }
        for item in g.items {
            let h = 56.0, row = drawnItems.count
            drawnItems.append(item)
            let on = diskTicked.contains(diskKey(item))
            let b = p.box(pad, y, inner, h)
            // T103 (the Mac's T73): the state on a chip beside the size, the fact behind it under the name.
            let stateWord = item.use.state.text, fact = WinDiskWords.useLine(item)
            let stateInk: UInt32 = switch DiskUseRules.side(item.use.state) {
            case .notInUse: Rog.charge
            case .inUse: Ink.amber
            case .unknown: Ink.dim
            }
            if p.isVisible(b) {
                p.card(b)
                let tick = p.box(pad + 14, y + (h - 18) / 2, 18, 18)
                if on {
                    p.canvas.fillCut(tick, cut: 4 * p.k, Rog.accent) { _ in 0.9 }
                    drawText(p.context, "\u{E73E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, 0x000000)
                } else {
                    p.canvas.strokeCut(tick, cut: 4 * p.k, Ink.white, alpha: 0.45, lineWidth: 1.5 * p.k)
                }
                let rowSize = item.bytes.map { Format.diskBytes($0) } ?? t(.diskSizeUnknown)
                p.text(rowSize, p.box(pad + inner - 14 - 110, y, 110, h), 12, FW_SEMIBOLD, Rog.warm, DT_RIGHT | DT_VCENTER)
                let chipLeft = chip(p, stateWord, right: pad + inner - 14 - 110 - 8, y: y + (h - 22) / 2, stateInk, draw: true)
                let textW = chipLeft - 8 - (pad + 44)
                let label = WinDiskWords.label(item), labelBox = p.box(pad + 44, y + 9, textW, 20)
                if item.category == .aiModels, label.contains("\\") {
                    // A moved store's folder ends the label (T109): cut its middle, never the folder's last name, which
                    // tells the old store from the new one.
                    drawText(p.context, label, p.f(13, FW_SEMIBOLD), labelBox, DT_LEFT | DT_VCENTER | DT_PATH_ELLIPSIS, Ink.white)
                } else {
                    p.text(label, labelBox, 13, FW_SEMIBOLD, Ink.white)
                }
                p.text(fact, p.box(pad + 44, y + 30, textW, 16), 11, FW_NORMAL, Ink.dim)
            }
            let spoken = [WinDiskWords.label(item), item.bytes.map { Format.diskBytes($0) } ?? t(.diskSizeUnknown), stateWord, fact]
                .joined(separator: ", ")
            parts.append(Drawn(box: b, target: .diskRow(row)) {
                tf(on ? .diskRowSelected : .diskRowNotSelected, ["item": spoken])
            })
            y += h + 8
        }
        y += 14
    }
    drawnDiskItems = drawnItems
    return (y + pad, parts)
}

/// The large files (T97) in the Mac's three sections: Not used, Check first, then In use folded until Show. Each row
/// is its path, then what uses it and when it was last opened; a program's file offers Uninstall… for that program.
func drawLargeRows(_ p: Painter, _ items: [WinDiskItem], x pad: Double, y top: Double, w inner: Double,
                   drawn: inout [WinDiskItem], parts: inout [Drawn]) -> Double {
    var y = top
    let now = Date()
    drawnDiskApps = []
    for section in Orphan.Section.allCases {
        let rows = items.filter { $0.large.map { WinLargeFiles.section($0, depth: diskLargeDepth, now: now) } == section }
        guard !rows.isEmpty else { continue }
        p.eyebrow(WinGoneWords.sectionTitle(section), x: pad, y: y)
        y += 14 + 8
        if section == .inUse, !diskInUseShown {
            let line = WinDiskWords.largeInUse(count: rows.count, bytes: rows.compactMap(\.bytes).reduce(0, +))
            let textW = inner - 100
            let h = p.wrapped(line, x: pad, y: y, w: textW, 11, FW_NORMAL, Ink.dim)
            parts.append(Drawn(box: p.box(pad, y, textW, h), target: .message) { line })
            let show = p.pill(t(.bgShow), x: pad + inner, y: y - 4, fromRight: true, kind: .plain)
            parts.append(Drawn(box: show, target: .diskShowInUse) { t(.bgShow) })
            y += max(h, 24) + 12
            continue
        }
        for item in rows {
            guard let file = item.large else { continue }
            let h = 60.0, row = drawn.count
            drawn.append(item)
            let canTick = item.canTick
            let on = canTick && diskTicked.contains(diskKey(item))
            let app = file.owner?.app ?? ""
            let b = p.box(pad, y, inner, h)
            let reason = WinDiskWords.largeReason(file)
            if p.isVisible(b) {
                p.card(b)
                let tick = p.box(pad + 14, y + 12, 18, 18)
                if on {
                    p.canvas.fillCut(tick, cut: 4 * p.k, Rog.accent) { _ in 0.9 }
                    drawText(p.context, "\u{E73E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, 0x000000)
                } else if canTick {
                    p.canvas.strokeCut(tick, cut: 4 * p.k, Ink.white, alpha: 0.45, lineWidth: 1.5 * p.k)
                } else {
                    drawText(p.context, "\u{E72E}", p.f(12, FW_NORMAL, Face.icons), tick, DT_CENTER | DT_VCENTER, Ink.dim)  // lock
                }
                let textW = inner - 44 - 14 - 110 - 8
                p.text(Format.diskBytes(file.bytes), p.box(pad + inner - 14 - 110, y + 6, 110, 24), 12, FW_SEMIBOLD, Rog.warm, DT_RIGHT | DT_VCENTER)
                p.text(file.path, p.box(pad + 44, y + 6, textW, 24), 13, FW_SEMIBOLD, Ink.white, DT_LEFT | DT_VCENTER)
                p.text(reason, p.box(pad + 44, y + 30, textW, 22), 11, FW_NORMAL, section == .inUse ? Ink.amber : Ink.dim,
                       DT_LEFT | DT_VCENTER | DT_END_ELLIPSIS)
            }
            parts.append(Drawn(box: b, target: .diskRow(row)) {
                let spoken = file.path + ", " + Format.diskBytes(file.bytes) + ", " + reason
                return canTick ? tf(on ? .diskRowSelected : .diskRowNotSelected, ["item": spoken]) : spoken
            })
            if !app.isEmpty {
                let index = drawnDiskApps.count
                drawnDiskApps.append(app)
                let uninstall = p.pill(t(.unUninstall), x: pad + inner - 14, y: y + 32, fromRight: true, kind: .plain, height: 22)
                parts.append(Drawn(box: uninstall, target: .diskUninstallApp(index)) { t(.unUninstall) + " " + app })
            }
            y += h + 8
        }
        y += 6
    }
    return y
}

/// A large file's Uninstall… (T97, owner 2026-12-05: a program goes whole, with the data it saved and its keys): Uninstall
/// apps opens with the program's name searched, where its own uninstaller and the leftovers step remove it.
func openUninstall(forDrawnApp index: Int) {
    guard index < drawnDiskApps.count else { return }
    let app = drawnDiskApps[index]
    goneOpen = false
    uninstallChosen = nil
    uninstallSearch = app
    if let field = searchField { withWide(app) { _ = SetWindowTextW(field, $0) } }
    showPage(.uninstall)
}
