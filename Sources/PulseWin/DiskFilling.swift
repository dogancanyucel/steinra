// The disk on its way to full (T308, the Mac's T299): how soon nothing is left and who writes, told once by a toast, and on My jobs and in the preview for as long as it lasts. Steinra
// holds no job back for it and pauses none (owner, 2026-12-25).
import Foundation
import PulseCore
import PulseText
import PulseWinProbes
import WinSDK

nonisolated(unsafe) private var diskFall = DiskFall()
/// How much memory Windows moves to the page file (T318, the Mac's T316): while it is a gigabyte and more in a minute, nothing new starts.
nonisolated(unsafe) private(set) var pageFileWatch = SwapWatch()
/// How much bigger Windows makes that file: only this takes room on the disk, for what is moved goes into a file that is there already.
nonisolated(unsafe) private var pageFileGrowth = SwapWatch()
nonisolated(unsafe) private var diskWriters = WinDiskWriters()
/// The fall as the alert rule hears of it, and who writes; the second nil while nobody can say.
nonisolated(unsafe) private(set) var diskFilling: (fall: DiskFall.Filling, writer: DiskWriter?)?
/// Who writes is asked of the whole process list: not at each look, which comes every 2 s.
nonisolated(unsafe) private var writerAskedAt: Date?
private let writerPace: TimeInterval = 5
/// As My jobs and the preview say it.
nonisolated(unsafe) var fillingWords: FillingWords?

/// Each reading of the strip's timer, before the alert rule judges it.
func lookAtDisk(_ r: WinReadings, now: Date = Date()) {
    pageFileWatch.take(r.pageFileUsed, at: now)
    pageFileGrowth.take(r.pageFileSize, at: now)
    diskFall.take(r.diskFree, at: now)
    guard let fall = diskFall.filling else {
        (diskFilling, writerAskedAt) = (nil, nil)
        return sayFilling(nil)
    }
    let pageFile = DiskWriter.swap(pageFileGrowth.grown, filling: fall)
    var writer = pageFile ?? diskFilling?.writer
    var closed: [WinProcess] = []
    if pageFile == nil, !(writerAskedAt?.isWithin(writerPace, of: now) ?? false), let list = WorkProbe.read(closed: { closed.append($0) }) {
        writer = diskWriters.biggest(list + closed, now: now, filling: fall) { chats(of: $0, in: list) }
        rememberWritten(list + closed, at: now)
        writerAskedAt = now
    }
    diskFilling = (fall, writer)
    sayFilling(FillingWords(fall, total: r.diskTotal ?? 0, writer: writer))
}

/// What each program had written by then, one run as administrator too, for whom a later fall is held against: the minute's walk brings it too.
func rememberWritten(_ list: [WinProcess], at: Date) { diskWriters.take(list, at: at) }

private func sayFilling(_ words: FillingWords?) {
    guard words != fillingWords else { return }
    fillingWords = words
    if currentPage == .jobs, let mainWindow, IsWindowVisible(mainWindow) { InvalidateRect(mainWindow, nil, false) }
}

/// My jobs' first band while it lasts. Returns where the next part of the page starts.
func drawFillingBand(_ p: Painter, _ words: FillingWords, x: Double, y: Double, w: Double, parts: inout [Drawn]) -> Double {
    let left = x + 46, room = w - 60
    let titleH = wrappedHeight(p.context, words.title, p.f(13, FW_SEMIBOLD), width: room * p.k) / p.k
    let bodyH = wrappedHeight(p.context, words.body, p.f(12, FW_NORMAL), width: room * p.k) / p.k
    let h = 12 + titleH + 4 + bodyH + 14, b = p.box(x, y, w, h)
    if p.isVisible(b) {
        p.card(b, corner: Graphite.row)
        p.canvas.fillRounded(b, radius: min(Graphite.row * p.k, b.h / 2), Ink.red, alpha: 0.10)
        p.canvas.strokeRounded(b, radius: min(Graphite.row * p.k, b.h / 2), Ink.red, alpha: 0.45, lineWidth: 1 * p.k)
        drawText(p.context, "\u{E7BA}", p.f(14, FW_NORMAL, Face.icons), p.box(x + 12, y + 12, 24, titleH), DT_CENTER | DT_VCENTER, Ink.red)
        p.wrapped(words.title, x: left, y: y + 12, w: room, 13, FW_SEMIBOLD, Ink.white)
        p.wrapped(words.body, x: left, y: y + 12 + titleH + 4, w: room, 12, FW_NORMAL, Graphite.dim)
    }
    parts.append(Drawn(box: b, target: .message) { words.title + ". " + words.body })
    return y + h + 18
}
