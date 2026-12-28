// Clean up disk's Disk pane on Windows (T181, the Mac's T138 Whole SSD): the system drive's used and free space at once,
// and on the owner's press every folder of it sized in `WinDriveRules`' sections, each row saying what frees it. It
// only reads (`WholeDriveWalk`); nothing is removed here.
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

/// The last measurement and the drive's numbers when it ended; touched only on the window's thread.
nonisolated(unsafe) var driveSections: [WinDriveSection] = []
nonisolated(unsafe) var driveMeasured: WinDriveMeasure?
nonisolated(unsafe) var driveMeasuring = false

/// The message the walk posts to the main window when it ends.
let driveWorkMessage = UINT(WM_APP) + 21

/// The walk's result, waiting for the window's thread.
final class DriveInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var result: (WinDriveMeasure, [WinDriveSection])?
    func post(_ m: WinDriveMeasure, _ s: [WinDriveSection], to window: UInt) {
        lock.lock(); result = (m, s); lock.unlock()
        PostMessageW(HWND(bitPattern: window), driveWorkMessage, 0, 0)
    }
    func take() -> (WinDriveMeasure, [WinDriveSection])? {
        lock.lock(); defer { lock.unlock() }
        let out = result
        result = nil
        return out
    }
}
let driveInbox = DriveInbox()

/// Measure whole drive / Measure again: one walk at a time, on its own thread (47 s on the laptop).
func startDriveMeasure() {
    guard !driveMeasuring, let mainWindow, let places = WholeDriveWalk.places() else { return }
    driveMeasuring = true
    InvalidateRect(mainWindow, nil, false)
    let window = UInt(bitPattern: mainWindow)
    Thread {
        let m = WholeDriveWalk.measure(drive: places.drive, profile: places.profile)
        // The drive's numbers when the walk ends, so the not-attributed row is what this walk left unmeasured.
        let volume = WholeDriveWalk.volume(places.drive) ?? (0, 0)
        let sections = WinDriveRules.sections(capacity: volume.capacity, free: volume.free, measure: m, drive: places.drive,
                                              profile: places.profile)
        driveInbox.post(m, sections, to: window)
    }.start()
}

func takeDriveNews() {
    guard let (m, sections) = driveInbox.take() else { return }
    driveMeasured = m
    driveSections = sections
    driveMeasuring = false
    if let mainWindow { InvalidateRect(mainWindow, nil, false) }
}

extension WinDriveGroup {
    var title: String {
        switch self {
        case .windows: t(.driveGroupWindows)
        case .programs: t(.driveGroupPrograms)
        case .home: t(.driveGroupUserFolder)
        case .appData: t(.driveGroupAppData)
        case .rootFolders: t(.driveGroupRootFolders)
        case .otherAccounts: t(.driveGroupOtherAccounts)
        case .systemFiles: t(.driveGroupSystemFiles)
        }
    }

    /// What the section holds and what frees it; the programs' and user folder's are the Mac's own sentences
    /// for its Applications and home, which name nothing of the Mac's (its Library's says "below": not so in two columns).
    var note: String {
        switch self {
        case .windows: tf(.driveNoteWindows, ["app": ThisApp.name])
        case .programs: t(.ssdNoteApplications)
        case .home: tf(.ssdNoteHome, ["app": ThisApp.name])
        case .appData: t(.driveNoteAppData)
        case .rootFolders: t(.driveNoteRootFolders)
        case .otherAccounts: t(.driveNoteOtherAccounts)
        case .systemFiles: t(.driveNoteSystemFiles)
        }
    }
}

/// A row's name: a folder or file by its own name (Windows' names, never translated), a system part by its words.
func driveRowTitle(_ l: WinDriveLine) -> String {
    switch l.row {
    case .windows: "Windows"  // not words: the folder's name
    case .programFiles, .programFilesX86, .programData, .otherAccounts:
        (l.path.map { ($0 as NSString).lastPathComponent }) ?? ""
    case .home(let n): n
    case .appData(let n): n
    case .root(let n): n
    case .system(.pagefile): "pagefile.sys"  // not words: the file's name
    case .system(.hiberfil): "hiberfil.sys"  // not words: the file's name
    case .system(.swapfile): "swapfile.sys"  // not words: the file's name
    case .system(.recycleBin): t(.diskTitleRecycleBinWindows)
    case .system(.otherFiles): t(.ssdOtherSystem)
    case .system(.unattributed): t(.ssdUnattributed)
    case .otherHome, .otherAppData, .otherRoot: tf(.ssdOthersUnder, ["size": Format.diskBytes(WinDriveRules.minimumRow)])
    }
}

/// What frees a row, where it is no folder of the owner's.
func driveRowNote(_ l: WinDriveLine) -> String? {
    switch l.row {
    case .programData: t(.driveProgramDataNote)
    case .system(.pagefile): t(.drivePagefileNote)
    case .system(.hiberfil): t(.driveHiberfilNote)
    case .system(.swapfile): t(.driveSwapfileNote)
    case .system(.recycleBin): t(.driveRecycleBinNote)
    case .system(.unattributed): tf(.driveUnattributedNote, ["app": ThisApp.name])
    default: nil
    }
}

extension WinDriveGroup {
    /// Its colour in the bar, its legend and before its heading, the Mac's for the same kind of folder.
    var colour: UInt32 {
        switch self {
        case .windows: 0x8E_8E93
        case .programs: Graphite.accent
        case .home: 0x0A_84FF
        case .appData: 0xBF_5AF2
        case .rootFolders: 0xFF_9F0A
        case .otherAccounts: Ink.green
        case .systemFiles: 0xFF_375F
        }
    }
}

/// What the drive's bar shows: used and free, and once it is measured each section's share in its own colour.
private func driveParts(_ v: SSDVolume) -> [BarPart] {
    let free = BarPart(title: t(.ssdFreeLegend), bytes: v.free, colour: Graphite.line)
    guard driveMeasured != nil, !driveSections.isEmpty else { return [BarPart(title: "", bytes: v.used, colour: Graphite.accent), free] }
    return driveSections.map { BarPart(title: $0.group.title, bytes: $0.bytes, colour: $0.group.colour) } + [free]
}

/// The drive's card, the Mac's: how much of it is used, the bar of what uses it with its legend, and Measure with what it found or what it does. Returns its height.
private func drawDriveCard(_ p: Painter, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let left = x + 16, room = w - 32, title = t(.cardDisk)
    let volume = readings.diskTotal.flatMap { total in readings.diskFree.map { SSDVolume(capacity: total, free: $0, dataUsed: 0, swapUsed: 0, purgeable: nil) } }
    let bar = volume.map(driveParts) ?? [], usage = volume.map { SSDWords.usage($0) } ?? t(.diskSizeUnknown)
    let button = driveMeasured == nil ? t(.ssdMeasureWindows) : t(.ssdMeasureAgain), buttonW = driveMeasuring ? 0 : p.width(button, 12, FW_SEMIBOLD) + 28 + 10
    let facts = driveMeasuring ? t(.ssdMeasuringWindows) : driveMeasured.map { factLine([labelledText(t(.ssdFiles), numberText($0.files)), tf(.ssdMeasuredIn, ["time": Format.duration($0.seconds)])]) }
    let intro = driveMeasured == nil && !driveMeasuring ? t(.ssdIntroWindows) : nil
    // Beside the button while at least 140 pt remain there, else under it.
    let beside = room - buttonW >= 140, factsX = beside ? left + buttonW : left, factsRoom = beside ? room - buttonW : room
    func tall(_ words: String?, _ width: Double) -> Double { words.map { wrappedHeight(p.context, $0, p.f(11, FW_NORMAL), width: width * p.k) / p.k } ?? 0 }
    let titleH = p.eyebrowHeight(title, room: room), usageH = p.fittedHeight(usage, w: room, h: 28, 20, FW_BOLD), legendH = bar.isEmpty ? 0 : drawPartsLegend(p, bar, x: left, y: 0, w: room, draw: false)
    let factsH = tall(facts, factsRoom), introH = tall(intro, room)
    let pressH = driveMeasuring ? factsH : beside ? max(28, factsH) : 28 + (facts == nil ? 0 : 6 + factsH)
    let h = 16 + titleH + 8 + usageH + (bar.isEmpty ? 0 : 10 + 10 + 8 + legendH) + 12 + pressH + (intro == nil ? 0 : 10 + introH) + 16
    p.card(p.box(x, y, w, h))
    var at = y + 16
    p.eyebrow(title, x: left, y: at, room: room)
    at += titleH + 8
    p.fittedOrWrapped(usage, x: left, y: at, w: room, h: 28, 20, FW_BOLD, Ink.white)
    at += usageH
    if !bar.isEmpty {
        drawPartsBar(p, bar, x: left, y: at + 10, w: room)
        at += 10 + 10 + 8
        at += drawPartsLegend(p, bar, x: left, y: at, w: room)
    }
    let spoken = [labelledText(title, usage)] + bar.filter { !$0.title.isEmpty }.map { $0.title + " " + Format.diskBytes($0.bytes) }
    parts.append(Drawn(box: p.box(x, y, w, at - y), target: .message, region: diskDetailRegion) { spoken.joined(separator: ", ") })
    at += 12
    if !driveMeasuring {
        let pill = p.pill(button, x: left, y: at, kind: driveMeasured == nil ? .prominent : .plain, draw: p.isVisible(p.box(x, at, w, 28)))
        parts.append(Drawn(box: pill, target: .driveMeasure, region: diskDetailRegion) { button })
    }
    if let facts {
        let top = driveMeasuring ? at : beside ? at + max(0, (28 - factsH) / 2) : at + 34
        p.wrapped(facts, x: factsX, y: top, w: factsRoom, 11, FW_NORMAL, driveMeasuring ? Graphite.accent : Graphite.dim)
        parts.append(Drawn(box: p.box(factsX, top, factsRoom, factsH), target: .message, region: diskDetailRegion) { facts })
    }
    if let intro {
        p.wrapped(intro, x: left, y: at + pressH + 10, w: room, 11, FW_NORMAL, Graphite.dim)
        parts.append(Drawn(box: p.box(left, at + pressH + 10, room, introH), target: .message, region: diskDetailRegion) { intro })
    }
    return h
}

/// The Disk pane, the Mac's Whole SSD: the drive's card, and once it is measured its sections. Returns where it ends.
func drawDriveSections(_ p: Painter, x: Double, y top: Double, w: Double, parts: inout [Drawn]) -> Double {
    var y = top + drawDriveCard(p, x: x, y: top, w: w, parts: &parts) + 14
    guard !driveMeasuring else { return y }
    for section in driveSections {
        // A section holding a row that is a floor is one too.
        let size = (section.lines.contains { $0.partly } ? "\u{2265} " : "") + Format.diskBytes(section.bytes), note = section.group.note
        let headTop = y + 6
        y = headTop + drawListHeading(p, section.group.title, total: size, dot: section.group.colour, x: x, y: headTop, w: w) + 4
        y += p.wrapped(note, x: x + 4, y: y, w: w - 8, 11, FW_NORMAL, Graphite.dim, shrinks: true) + 8
        parts.append(Drawn(box: p.box(x, headTop, w, y - headTop), target: .message, region: diskDetailRegion) {
            labelledText(section.group.title, size) + ". " + note
        })
        y = drawDriveRows(p, section.lines, x: x, y: y, w: w, parts: &parts) + 14
    }
    return y
}

/// A section's rows as one panel with hairlines: name and size, then what frees it, or that some folders were closed.
func drawDriveRows(_ p: Painter, _ lines: [WinDriveLine], x: Double, y top: Double, w: Double, parts: inout [Drawn]) -> Double {
    let textW = w - 28 - 120
    let heights = lines.map { l -> Double in
        let under = [driveRowNote(l), l.partly ? t(.ssdPartly) : nil].compactMap { $0 }.joined(separator: " ")
        let underH = under.isEmpty ? 0 : wrappedHeight(p.context, under, p.f(noteSize(p, under, textW), FW_NORMAL), width: textW * p.k) / p.k + 2
        return 10 + 20 + underH + 10
    }
    p.card(p.box(x, top, w, heights.reduce(0, +)))
    var y = top
    for (n, l) in lines.enumerated() {
        let h = heights[n], b = p.box(x, y, w, h)
        let title = driveRowTitle(l), size = Format.diskBytes(l.bytes)
        let under = [driveRowNote(l), l.partly ? t(.ssdPartly) : nil].compactMap { $0 }.joined(separator: " ")
        if p.isVisible(b) {
            if n > 0 { p.canvas.fillRounded(p.box(x + 14, y, w - 28, 1), radius: 0, Graphite.line, alpha: 1) }
            // A folder's or file's own name, possibly long: cut in its middle (`pathText`), never the words of a part.
            switch l.row {
            case .system, .otherHome, .otherAppData, .otherRoot: p.fitted(title, p.box(x + 14, y + 10, textW, 20), 12, FW_NORMAL, Ink.white)
            default: p.pathText(title, p.box(x + 14, y + 10, textW, 20), 12, FW_NORMAL, Ink.white)
            }
            p.text((l.partly ? "\u{2265} " : "") + size, p.box(x + w - 14 - 120, y + 10, 120, 20), 11, FW_SEMIBOLD, Graphite.dim,
                   DT_RIGHT | DT_VCENTER)
            if !under.isEmpty {
                drawWrapped(p.context, under, p.f(noteSize(p, under, textW), FW_NORMAL), p.box(x + 14, y + 32, textW, h - 40), l.partly ? Ink.amber : Graphite.dim,
                            centred: false)
            }
        }
        parts.append(Drawn(box: b, target: .message, region: diskDetailRegion) {
            [labelledText(title, size), under.isEmpty ? nil : under].compactMap { $0 }.joined(separator: ". ")
        })
        y += h
    }
    return y
}

/// A row note's size: 11 pt, or smaller down to 0.7 of it until its longest run fits, as `Painter.wrapped(shrinks:)`.
/// GDI breaks only at spaces, and Lao writes a sentence without one: ProgramData's note ran 8 pt past its 304 (F5).
func noteSize(_ p: Painter, _ words: String, _ w: Double) -> Int32 {
    FontFit.size(11, smallest: FontFit.smallest(of: 11)) { wrappedSize(p.context, words, p.f($0, FW_NORMAL), width: w * p.k).w <= w * p.k }
}
