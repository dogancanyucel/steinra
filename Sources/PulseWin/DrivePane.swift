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

/// The Disk pane's part under the drive's card: the intro and Measure whole drive, the walk's status, or its sections.
/// Returns where it ends.
func drawDriveSections(_ p: Painter, x: Double, y top: Double, w: Double, parts: inout [Drawn]) -> Double {
    var y = top
    let button = driveMeasured == nil ? t(.ssdMeasureWindows) : t(.ssdMeasureAgain)
    let buttonWidth = p.width(button, 12, FW_SEMIBOLD) + 28
    let line: String = driveMeasuring ? t(.ssdMeasuringWindows)
        : driveMeasured.map { labelledText(t(.ssdFiles), numberText($0.files)) + " \u{00B7} " + tf(.ssdMeasuredIn, ["time": Format.duration($0.seconds)]) }
        ?? t(.ssdIntroWindows)
    let textW = w - 8 - buttonWidth - 12
    let lineTop = y
    let h = max(28, p.wrapped(line, x: x + 4, y: y, w: textW, 12, FW_NORMAL, driveMeasuring ? Graphite.accent : Graphite.dim))
    parts.append(Drawn(box: p.box(x, lineTop, textW, h), target: .message, region: diskDetailRegion) { line })
    let pill = p.pill(button, x: x + w, y: y, fromRight: true, kind: driveMeasured == nil && !driveMeasuring ? .prominent : .plain,
                      draw: p.isVisible(p.box(x, y, w, 28)))
    parts.append(Drawn(box: pill, target: .driveMeasure, region: diskDetailRegion) { button })
    y += h + 14
    guard !driveMeasuring else { return y }
    for section in driveSections {
        // A section holding a row that is a floor is one too.
        let size = (section.lines.contains { $0.partly } ? "\u{2265} " : "") + Format.diskBytes(section.bytes)
        let headTop = y
        let titleHeight = p.eyebrow(section.group.title, x: x + 4, y: y, room: w - 8 - p.width(size, 12, FW_SEMIBOLD) - 12)
        p.text(size, p.box(x, y - 2, w - 4, 18), 12, FW_SEMIBOLD, Graphite.accent, DT_RIGHT | DT_VCENTER)
        y += max(titleHeight, 16) + 4
        let note = section.group.note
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
            case .system, .otherHome, .otherAppData, .otherRoot: p.fitted(title, p.box(x + 14, y + 10, textW, 20), 13, FW_SEMIBOLD, Ink.white)
            default: p.pathText(title, p.box(x + 14, y + 10, textW, 20), 13, FW_SEMIBOLD, Ink.white)
            }
            p.text((l.partly ? "\u{2265} " : "") + size, p.box(x + w - 14 - 120, y + 10, 120, 20), 12, FW_SEMIBOLD, Graphite.accent,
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
